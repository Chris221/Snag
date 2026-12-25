-- Snag: catches Lua errors and blocked actions for every installed addon whose TOC says
-- "## X-Snag: 1", and keeps one list of "!Snag:1:" reports for the player to paste at
-- bugs.chrissiena.com. Every WoW call goes through `env`, so the logic runs under plain Lua in
-- tests; the real env (globals and frames) is only built when Start is called without one.
local ADDON, ns = ...
local Core = ns.Core
local Snag = {}
ns.Snag = Snag

-- Snag's name in chat, in the ember of its icon (Drink and ZeldaLoot color theirs too).
local TAG = "|cffff7a3c[Snag]|r"
Snag.TAG = TAG
local HINT = "Press Ctrl+C, then paste it at bugs.chrissiena.com"
local HINT_ALL = "Press Ctrl+C, then paste them all at bugs.chrissiena.com"
local COPIED = "Copied. Paste at bugs.chrissiena.com, then click Clear."
local DETAILS_HINT = "What went wrong. Click Report to copy it."
local LINE = TAG .. " %s hit an error. Type /snag to copy the report."
local LINE_COMPANION = TAG .. " %s hit an error. Snag Companion sends it after you log out or /reload."
local COMPANION_SAVED = "Saved. Snag Companion sends it after you log out or /reload."
local MAX_RECENT = 50 -- saved reports kept
local MAX_PASTE = 5 -- the most the site takes in one paste
local HINT_SOME = "Newest %d of %d. Press Ctrl+C, then paste these at bugs.chrissiena.com"
local DAY = 24 * 3600
local COMPANION_FRESH = DAY -- the app rewrites its helper hourly, so it hasn't run for a day when that is older
local APP_LINE = TAG .. " Snag Companion isn't running, so %s waiting. Start it from the Start menu."
-- Where a player without the app hears of it: in the copy box, while pasting by hand, and in /snag help. Never in an
-- error's chat line, which every player sees.
local APP_TIP = "Tip: Snag Companion can send your reports for you.\nGet it at bugs.chrissiena.com/app"
local APP_HELP = "Snag Companion, a free Windows app, sends your reports for you: bugs.chrissiena.com/app"
local POLL_SECONDS = 5
local MAX_LINES = 3 -- chat lines per session
local MAX_SEEN = 100 -- distinct errors remembered per session
local BLOCKED_PREFIX = "[ADDON_ACTION_"
local BLOCKED_FORMAT = "[%s] AddOn '%s' tried to call the protected function '%s'."
-- This file's own frames, which the error handler's fallback stack holds.
local OWN_FRAMES = { "AddOns/" .. ADDON .. "/Snag.lua", "AddOns\\" .. ADDON .. "\\Snag.lua" }

local Reporter = {}
Reporter.__index = Reporter

local buildRealEnv -- defined at the bottom

-- Print once, then stay quiet: a broken reporter must never spam chat or recurse. The error also
-- goes to the game's error handler once, so a bug in Snag is reported like any other (failed is
-- set first, so a second failure on that path returns here).
function Reporter:fail(err)
  if self.failed then return end
  self.failed = true
  pcall(function() self.env.print(TAG .. " internal error: " .. tostring(err)) end)
  pcall(function()
    local handler = self.env.geterrorhandler()
    if handler then handler(err) end
  end)
end

-- Run self:fn(...) so that nothing it raises escapes.
function Reporter:guard(fn, ...)
  local ok, err = pcall(fn, self, ...)
  if not ok then self:fail(err) end
end

function Reporter:state()
  local st = self.opts.state() or self.spare
  if type(st.recent) ~= "table" then st.recent = {} end
  return st
end

-- Which addons take part: env.addons() lists every installed addon whose TOC opts in.
function Reporter:readAddons()
  local folders, versions = {}, {}
  for _, a in ipairs(self.env.addons() or {}) do
    if type(a) == "table" and type(a.folder) == "string" and a.folder ~= "" and not versions[a.folder] then
      folders[#folders + 1] = a.folder
      versions[a.folder] = tostring(a.version or "0")
    end
  end
  self.folders, self.versions = folders, versions
end

-- Whether Snag Companion sends reports: "on", "off" (fresh, sending turned off), "stale" (not seen
-- lately), or nil (absent or malformed). The second value is the helper's table.
function Reporter:companion()
  local get = self.env.companion
  local info = get and get()
  if type(info) ~= "table" or type(info.seen) ~= "number" or info.seen ~= info.seen or type(info.sending) ~= "boolean" then return nil end
  if math.abs(self.env.time() - info.seen) > COMPANION_FRESH then return "stale", info end
  if not info.sending then return "off", info end
  return "on", info
end

-- The status line for /snag addons and /snag help, or nil without Snag Companion.
function Reporter:companionStatus()
  local state, info = self:companion()
  local app = type(info) == "table" and type(info.app) == "string" and (" " .. info.app) or ""
  if state == "on" then return "Snag Companion" .. app .. ": on" end
  if state == "off" then return "Snag Companion" .. app .. ": sending is off" end
  if state == "stale" then
    local when = self.env.date(info.seen)
    return "Snag Companion: not running" .. (when and (" (last seen " .. tostring(when) .. ")") or "")
  end
  return nil
end

-- Whether to tell of the app: only a player who doesn't have it and could run it.
function Reporter:couldUseApp()
  return self:companion() == nil and not (self.env.isMac and self.env.isMac())
end

function Reporter:discover()
  self:guard(Reporter.readAddons)
end

function Reporter:scrub(s)
  local env, list, names = self.env, {}, {}
  local function add(find, repl)
    list[#list + 1] = find
    list[#list + 1] = repl
  end
  local function usable(v) return type(v) == "string" and not env.issecret(v) and v ~= "" end
  -- { name, surname }: WoW: Forever characters have both, and text holds them together or apart.
  for _, pair in ipairs(env.playerNames() or {}) do
    local name, surname = pair[1], pair[2]
    if usable(name) then
      names[#names + 1] = name
      if usable(surname) then
        names[#names + 1] = name .. " " .. surname
        names[#names + 1] = name .. surname -- run together, neither is a word of its own
      end
    end
    if usable(surname) then names[#names + 1] = surname end
  end
  for _, name in ipairs(names) do add(name, "<player>") end
  for _, realm in ipairs(env.realmNames() or {}) do
    if usable(realm) then
      add(realm, "<realm>")
      for _, name in ipairs(names) do -- run together ("BobStormrage"), likewise
        add(name .. realm, "<player><realm>")
        add(realm .. name, "<realm><player>")
      end
    end
  end
  return Core.scrub(s, list)
end

-- The handler's own frames must never make an error look like Snag's, so those lines are
-- dropped from stacks taken inside the error handler.
local function dropReporterFrames(stack)
  local found = false
  for _, needle in ipairs(OWN_FRAMES) do
    if stack:find(needle, 1, true) then found = true end
  end
  if not found then return stack end
  local kept = {}
  for line in stack:gmatch("[^\n]+") do
    local own = false
    for _, needle in ipairs(OWN_FRAMES) do
      if line:find(needle, 1, true) then own = true end
    end
    if not own then kept[#kept + 1] = line end
  end
  return table.concat(kept, "\n")
end

-- Encode the entry's report now and swap it in for its previous string in recent, in place.
function Reporter:encode(entry)
  local env = self.env
  local old = entry.report
  entry.report = Core.encode({
    addon = entry.folder,
    version = Core.siteVersion(self.versions[entry.folder]),
    interface = env.interface(),
    build = env.build(),
    flavor = Core.flavorName(env.projectId()),
    locale = env.locale(),
    count = entry.count,
    time = entry.time,
    dev = entry.dev,
    message = entry.cleanMessage,
    stack = entry.cleanStack,
  }, env.bit)
  entry.encodedAt = env.time()
  self.dirty[entry] = nil
  local recent = self:state().recent
  for i = 1, #recent do
    if recent[i] == old then
      recent[i] = entry.report
      break
    end
  end
end

-- Which bug a saved report string is for, grouped as the site groups them (line numbers don't
-- count, so a copy saved before an update matches), read back from the string: saved reports from
-- earlier sessions carry nothing else. Cached; false when it isn't a report.
function Reporter:reportKey(report)
  local keys = self.reportKeys
  local key = keys[report]
  if key == nil then
    key = Core.reportGroup(report) or false
    if self.reportKeyCount >= MAX_RECENT * 2 then -- re-encodes add strings; keep only the saved ones
      local kept, count = {}, 0
      for _, r in ipairs(self:state().recent) do
        local k = type(r) == "string" and keys[r]
        if k ~= nil and kept[r] == nil then kept[r] = k; count = count + 1 end
      end
      keys = kept
      self.reportKeys, self.reportKeyCount = keys, count
    end
    keys[report] = key
    self.reportKeyCount = self.reportKeyCount + 1
  end
  return key
end

-- Move the entry's report (current or not) to the front of recent. Saved reports of the same
-- bug, from this session or earlier ones, go: the copy box keeps one line per bug on the site.
function Reporter:promote(entry)
  local recent = self:state().recent
  local key = self:reportKey(entry.report)
  for i = #recent, 1, -1 do
    local r = recent[i]
    if r == entry.report or (key and type(r) == "string" and self:reportKey(r) == key) then
      table.remove(recent, i)
    end
  end
  table.insert(recent, 1, entry.report)
  while #recent > MAX_RECENT do table.remove(recent) end
end

-- Bring every report up to date (before showing, and at logout): fetch what BugGrabber took since
-- the last poll, then count the uncounted repeats.
function Reporter:refresh()
  if self.bg then self:guard(Reporter.scan, self.bg) end
  for entry in pairs(self.dirty) do self:encode(entry) end
end

-- add: occurrences this delivery stands for (default 1).
function Reporter:capture(message, stack, source, add)
  local env = self.env
  if type(message) ~= "string" or env.issecret(message) then return end
  if type(stack) ~= "string" or env.issecret(stack) then stack = "" end
  if source == "handler" then stack = dropReporterFrames(stack) end
  local folder = Core.owner(self.folders, message, stack)
  if not folder then return end

  -- Session dedupe on a normalized message: repeats only bump the count, and re-encode at most
  -- once a second (an every-frame error must stay cheap); showing the report catches up.
  -- When it happened and whether in dev mode are kept now: the report may be encoded later. One
  -- real occurrence makes it a real error, since the site never alerts on a test.
  local key = folder .. "\n" .. Core.dedupeKey(message)
  local entry = self.seen[key]
  local dev = self:state().dev and true or false
  if entry then
    entry.count = entry.count + (add or 1)
    entry.time = env.time()
    entry.dev = entry.dev and dev
    self.dirty[entry] = true
    if env.time() ~= entry.encodedAt then self:encode(entry) end
    self:promote(entry)
    return
  end
  if self.seenCount >= MAX_SEEN then return end
  self.seenCount = self.seenCount + 1
  local blocked = message:sub(1, #BLOCKED_PREFIX) == BLOCKED_PREFIX
  entry = { folder = folder, count = 1, time = env.time(), dev = dev, cleanMessage = self:scrub(message),
    cleanStack = blocked and "" or self:scrub(stack) }
  self.seen[key] = entry
  self:encode(entry) -- before the chat line, so a failing line still leaves a copyable report
  self:promote(entry)
  self.pending[#self.pending + 1] = entry
  self:flush()
end

-- Print the waiting chat lines unless in combat; PLAYER_REGEN_ENABLED calls this again. Never
-- nag: one line per bug on the site, at most MAX_LINES a session, none while quiet.
function Reporter:flush()
  if #self.pending == 0 or self.env.inCombat() then return end
  -- Before login the helper addon (loaded after Snag) may not exist yet; wait for PLAYER_LOGIN.
  if self.env.isLoggedIn and not self.env.isLoggedIn() then return end
  local pending = self.pending
  self.pending = {}
  local line = self:companion() == "on" and LINE_COMPANION or LINE
  for _, entry in ipairs(pending) do
    local group = self:reportKey(entry.report)
    if not self:state().quiet and self.lines < MAX_LINES and not (group and self.announced[group]) then
      if group then self.announced[group] = true end
      self.lines = self.lines + 1
      self.env.print(line:format(entry.folder))
    end
  end
end

-- At login, for a player who has Snag Companion: say when it hasn't run for a day. At most once a
-- day (SnagDB.appLine is when), none while quiet, and after the fight for a login in combat.
function Reporter:checkApp()
  local state, info = self:companion()
  local st, now = self:state(), self.env.time()
  local last = type(st.appLine) == "number" and st.appLine or 0
  if state ~= "stale" or st.quiet or (last <= now and now - last < DAY) then return end
  self.appLine = APP_LINE:format(info.sending and "error reports and addon updates are" or "addon updates are")
  self:sayAppLine()
end

function Reporter:sayAppLine()
  if not self.appLine or self.env.inCombat() then return end
  local line = self.appLine
  self.appLine = nil
  if self:state().quiet then return end -- turned on during the fight
  self:state().appLine = self.env.time()
  self.env.print(line)
end

-- PLAYER_LOGIN: every addon has loaded, so read the addon list again and print waiting lines.
function Reporter:OnLogin()
  self:guard(Reporter.discover)
  self:guard(Reporter.checkApp)
  self:guard(Reporter.flush)
end

-- Combat starts: the copy box and the note box go, so nothing keeps keyboard focus.
function Reporter:onCombat()
  self.env.hideCopy()
  self.env.hideNote()
end

-- onClear(self) is the copy box's Clear button: the player has pasted what the box shows, so that goes.
function Reporter:showCopy(report, hint, details, onClear)
  local tip = nil
  if not self.tipped and self:couldUseApp() then
    self.tipped = true -- once a session
    tip = APP_TIP
  end
  self.env.showCopy(report, hint or HINT, function() self:guard(onClear) end, details, tip)
end

function Reporter:clear()
  local recent = self:state().recent
  for i = #recent, 1, -1 do recent[i] = nil end
end

-- Removes the reports the copy box showed, and keeps the ones it didn't: older ones, and errors that
-- arrived since. A shown error that repeated meanwhile has a new string, so errors go by their bug
-- on the site; two player reports can share a note, so those go by their string alone.
function Reporter:clearShown(reports)
  local shown = {}
  for _, report in ipairs(reports) do
    shown[report] = true
    local key = self:reportKey(report)
    if key and not key:find("\n[PLAYER_REPORT]", 1, true) then shown[key] = true end
  end
  local recent, left = self:state().recent, 0
  for i = #recent, 1, -1 do
    local r = recent[i]
    if type(r) == "string" then
      if shown[r] or shown[self:reportKey(r)] then table.remove(recent, i) else left = left + 1 end
    end
  end
  self.env.hideCopy()
  if left == 0 then
    self.env.print(TAG .. " Saved reports cleared.")
  else
    self.env.print(TAG .. " Reports cleared. " .. left .. (left == 1 and " more is saved: type /snag to copy it."
      or " more are saved: type /snag to copy them."))
  end
end

-- The box after Make report shows one report, so its Clear removes only that one.
function Reporter:clearReport(report)
  local recent = self:state().recent
  for i = #recent, 1, -1 do
    if recent[i] == report then table.remove(recent, i) end
  end
  self.env.hideCopy()
  self.env.print(TAG .. " Report cleared.")
end

-- A BugGrabber error object. The same object comes back on every repeat with a higher counter,
-- from the event and from polling; delivered[obj] remembers the counter last seen.
function Reporter:deliver(obj)
  if type(obj) ~= "table" then return end
  -- Blocked actions come from our own event listener, in English: BugGrabber's copies are
  -- translated in several locales and would no longer name the addon the way the server needs.
  local message = obj.message
  if type(message) == "string" and not self.env.issecret(message)
    and message:sub(1, #BLOCKED_PREFIX) == BLOCKED_PREFIX then
    return
  end
  local counter = obj.counter
  if type(counter) ~= "number" then counter = false end
  local last = self.delivered[obj]
  -- First sighting counts once: BugGrabber keeps counters across sessions.
  local add = 1
  if last ~= nil then
    if not counter or not last or counter <= last then return end
    add = counter - last -- a poll can cover several occurrences
  end
  self.delivered[obj] = counter
  self:capture(obj.message, obj.stack, "buggrabber", add) -- never obj.locals
end

function Reporter:fromID(bg, id)
  local ok, obj = pcall(bg.GetErrorByID, bg, id)
  if ok then self:deliver(obj) end
end

-- Deliver every entry of this BugGrabber session (startup scan and polling).
function Reporter:scan(bg)
  local ok, db = pcall(bg.GetDB, bg)
  if not ok or type(db) ~= "table" then return end
  local session
  if type(bg.GetSessionId) == "function" then
    local ok2, s = pcall(bg.GetSessionId, bg)
    if ok2 then session = s end
  end
  for i = 1, #db do
    local obj = db[i]
    if type(obj) == "table" and (session == nil or obj.session == session) then self:deliver(obj) end
  end
end

function Reporter:fromBlocked(event, addonName, func)
  local env = self.env
  if env.issecret(addonName) or env.issecret(func) or not self.versions[addonName] then return end
  self:capture(string.format(BLOCKED_FORMAT, tostring(event), addonName, tostring(func)), "", "event")
end

-- BugGrabber is present: listen on every channel it might use, then scan what it already holds.
function Reporter:hookBugGrabber(bg)
  local env = self.env
  self.bg = bg
  -- v12 fires this. v11 never does, even on clients where EventRegistry exists.
  local er = env.eventRegistry()
  if type(er) == "table" and type(er.RegisterCallback) == "function" and type(bg.GetErrorByID) == "function" then
    pcall(er.RegisterCallback, er, "BugGrabber.BugGrabbed",
      function(_, id) self:guard(Reporter.fromID, bg, id) end, self)
  end

  -- v11 is covered by polling alone. Never register BugGrabber_BugGrabbed (nor call
  -- setupCallbacks): any listener makes v11 believe a display addon is present, which silences
  -- its own "error detected" chat line for every addon's errors. On v12 the poll is a cheap
  -- backstop: objects already delivered at their current counter are skipped.
  env.ticker(POLL_SECONDS, function() self:guard(Reporter.scan, bg) end)

  self:guard(Reporter.scan, bg) -- errors from before Start
end

-- The stack from the frame that raised the error, the way BugGrabber and Blizzard's own handler
-- take it: the error's height comes from the game, so nothing above it (this handler, pcall, a
-- /run chunk) is included. The heights and debugstack must be read in this same function, as
-- BugGrabber does. Returns nil when the game doesn't give both heights.
local function errorStack(env)
  if not env.callstackHeight or not env.errorCallstackHeight then return nil end
  local height, errorHeight = env.callstackHeight(), env.errorCallstackHeight()
  if type(height) ~= "number" or type(errorHeight) ~= "number" then return nil end
  return env.debugstack(height - (errorHeight - 1))
end

-- Runs inside guard. The stack is taken here so a failing debugstack can't skip prev.
-- Without the heights, debugstack(3) also holds this handler's frames: capture drops every
-- Snag.lua line, so they can't make a foreign error look like Snag's.
function Reporter:fromHandler(msg)
  local env = self.env
  local ok, stack = pcall(errorStack, env)
  if ok and type(stack) == "string" then
    self:capture(msg, stack, "handler_exact")
    return
  end
  ok, stack = pcall(env.debugstack, 3)
  if not ok then stack = "" end
  self:capture(msg, stack, "handler")
end

-- No BugGrabber: chain the error handler (never swallowing errors).
function Reporter:hookHandler()
  local env = self.env
  local prev = env.geterrorhandler()
  env.seterrorhandler(function(msg, ...)
    self:guard(Reporter.fromHandler, msg) -- nothing here can stop prev from running
    if prev then return prev(msg, ...) end
  end)
end

-- Events go to Snag's own frame only; UIParent keeps its blocked-action popup.
function Reporter:hook()
  local env = self.env
  env.registerEvent("PLAYER_REGEN_ENABLED", function()
    self:guard(Reporter.sayAppLine)
    self:guard(Reporter.flush)
  end)
  env.registerEvent("PLAYER_REGEN_DISABLED", function() self:guard(Reporter.onCombat) end)
  env.registerEvent("PLAYER_LOGOUT", function() self:guard(Reporter.refresh) end)
  -- Blocked actions, BugGrabber or not: one canonical English message.
  local function onBlocked(event, addonName, func) self:guard(Reporter.fromBlocked, event, addonName, func) end
  env.registerEvent("ADDON_ACTION_BLOCKED", onBlocked)
  env.registerEvent("ADDON_ACTION_FORBIDDEN", onBlocked)
  local bg = env.bugGrabber()
  if type(bg) == "table" then
    self:hookBugGrabber(bg)
  else
    self:hookHandler()
  end
end

-- For tests (and anything else that wants to report directly).
function Reporter:Capture(message, stack, source)
  self:guard(Reporter.capture, message, stack, source)
end

-- An addon's own summary for player reports (settings, state: whatever helps), called only when a
-- report is made. nil clears it.
function Reporter:SetContext(folder, fn)
  if type(folder) ~= "string" then return end
  folder = self:resolveFolder(folder) or folder
  self.contexts[folder] = type(fn) == "function" and fn or nil
end

local MAX_NOTE = 300 -- characters

-- The first n UTF-8 characters of s (Lua 5.1 has no utf8 library): cut before the lead byte of
-- character n + 1. Continuation bytes are 0x80-0xBF.
local function truncateChars(s, n)
  local count = 0
  for i = 1, #s do
    local b = s:byte(i)
    if b < 0x80 or b > 0xBF then
      count = count + 1
      if count > n then return s:sub(1, i - 1) end
    end
  end
  return s
end

-- The installed folder a name means, matched without regard to case (nil if none).
function Reporter:resolveFolder(folder)
  local want = string.lower(folder)
  for _, f in ipairs(self.folders) do
    if string.lower(f) == want then return f end
  end
  if want == "snag" then return "Snag" end
end

-- A report the player makes by hand: a one-line note plus the addon's context. It takes its own
-- slot in recent (no promote, no group dedupe), prints no chat line and is shown alone.
function Reporter:report(folder, note)
  local env, st = self.env, self:state()
  if type(folder) ~= "string" or not self.versions[folder] then
    env.print(TAG .. " " .. tostring(folder) .. " doesn't use Snag.")
    return nil
  end
  if type(note) ~= "string" then return nil end
  note = note:gsub("%s+", " "):match("^ ?(.-) ?$")
  if note == "" then return nil end
  note = truncateChars(self:scrub(note), MAX_NOTE)
  local stack = ""
  local fn = self.contexts[folder]
  if fn then
    local ok, text = pcall(fn)
    if ok and type(text) == "string" and not env.issecret(text) then stack = self:scrub(text) end
  end
  local report = Core.encode({
    addon = folder,
    version = Core.siteVersion(self.versions[folder]),
    interface = env.interface(),
    build = env.build(),
    flavor = Core.flavorName(env.projectId()),
    locale = env.locale(),
    count = 1,
    time = env.time(),
    dev = st.dev and true or false,
    message = "[PLAYER_REPORT] AddOn '" .. folder .. "': " .. note,
    stack = stack,
  }, env.bit)
  table.insert(st.recent, 1, report)
  while #st.recent > MAX_RECENT do table.remove(st.recent) end
  self:showCopy(report, self:companion() == "on" and COMPANION_SAVED or nil, Core.details({ report }, env.date),
    function(me) me:clearReport(report) end)
  return report
end

-- Guarded like Capture, for the slash command and SnagAPI.
function Reporter:Report(folder, note)
  local ok, report = pcall(self.report, self, folder, note)
  if not ok then self:fail(report) return nil end
  return report
end

-- Asks for the note, then makes the report. A name that isn't a Snag addon is matched without
-- regard to case; nil lets the player pick in the box, and so does anything but a name (an addon may
-- set SnagAPI.ReportProblem as a button's OnClick, which passes the button).
function Reporter:openReport(folder)
  local resolved
  if type(folder) == "string" and folder ~= "" then
    resolved = self:resolveFolder(folder)
    if not resolved then
      self.env.print(TAG .. " " .. folder .. " doesn't use Snag.")
      return
    end
  end
  self.env.askNote(self.folders, resolved, function(f, n) self:Report(f, n) end)
end

-- The newest MAX_PASTE saved reports, one per line: the site takes them in one paste. With more
-- saved, the hint says how many there are; Details covers the same reports as the copy box.
function Reporter:show(say)
  self:refresh()
  local st, reports, saved = self:state(), {}, 0
  for i = 1, #st.recent do
    if type(st.recent[i]) == "string" then
      saved = saved + 1
      if #reports < MAX_PASTE then reports[#reports + 1] = st.recent[i] end
    end
  end
  local details = #reports > 0 and Core.details(reports, self.env.date) or nil
  local function onClear(me) me:clearShown(reports) end
  if #reports > 1 then
    self:showCopy(table.concat(reports, "\n"), saved > MAX_PASTE and HINT_SOME:format(MAX_PASTE, saved) or HINT_ALL, details,
      onClear)
  elseif reports[1] then
    self:showCopy(reports[1], nil, details, onClear)
  else
    say("No errors captured.")
  end
end

-- "Snag 1.0.3", read from Snag's own TOC; plain "Snag" when it has none (readAddons stores "0").
function Reporter:selfName()
  local v = self.versions.Snag
  return (v and v ~= "0") and ("Snag " .. v) or "Snag"
end

-- The addons that use Snag, with their versions. Snag reports its own errors too, but players
-- asking "which addons" mean the others. An installed addon that is turned off is listed as such:
-- its errors can't happen until it loads.
function Reporter:listAddons(say)
  local names = {}
  for _, folder in ipairs(self.folders) do
    if folder ~= "Snag" then
      local loaded = not self.env.loaded or self.env.loaded(folder)
      names[#names + 1] = folder .. " " .. self.versions[folder] .. (loaded and "" or " (not loaded)")
    end
  end
  if #names == 0 then
    say(self:selfName() .. ". No addons use Snag yet.")
  else
    say(string.format("%s, reporting for %d addon%s: %s", self:selfName(), #names, #names == 1 and "" or "s",
      table.concat(names, ", ")))
  end
  local status = self:companionStatus()
  if status then say(status) end
end

-- Replies go through say, which adds the "[Snag] " prefix in game. Returns true when the caller
-- should raise the test error.
function Reporter:runSlash(args, say)
  local cmd = string.lower(string.match(args or "", "^%s*(%S*)") or "")
  local st = self:state()
  if cmd == "" or cmd == "show" then
    self:show(say)
  elseif cmd == "report" then
    self:openReport(string.match(args, "^%s*%S+%s+(%S+)"))
  elseif cmd == "addons" then
    self:listAddons(say)
  elseif cmd == "quiet" then
    st.quiet = not st.quiet
    say(st.quiet and "Chat lines off: /snag still copies reports." or "Chat lines on.")
  elseif cmd == "dev" then
    st.dev = not st.dev
    say("Dev mode " .. (st.dev and "on" or "off") .. ".")
  elseif cmd == "clear" then
    self:clear()
    say("Saved reports cleared.")
  elseif cmd == "crash" then
    if st.dev then return true end
    say("Turn on /snag dev first.")
  else
    -- "help" and anything unknown.
    say(self:selfName() .. ". Usage: /snag [show | report [addon] | addons | quiet | dev | clear | crash | help]")
    local status = self:companionStatus()
    if status then
      say(status)
    elseif self:couldUseApp() then
      say(APP_HELP)
    end
  end
  return false
end

function Reporter:HandleSlash(args, say)
  local crash = false
  local ok, err = pcall(function() crash = self:runSlash(args, say) end)
  if not ok then self:fail(err) end
  -- Raised here, in Snag's own file, so the error is Snag's and gets reported like any other.
  if crash then error("Snag test error") end
end

-- opts = { state = function() return SnagDB end, env = optional }
function Snag.Start(opts)
  local self = setmetatable({
    opts = opts,
    folders = {}, -- participating addons' folder names
    versions = {}, -- folder -> its ## Version
    seen = {}, -- folder .. "\n" .. dedupe key -> entry
    seenCount = 0,
    contexts = {}, -- folder -> function returning its player-report summary
    reportKeys = {}, -- report string -> its site bug (see reportKey)
    reportKeyCount = 0,
    dirty = {}, -- entry -> true while its report lags behind its count
    pending = {}, -- entries whose chat line waits (combat)
    announced = {}, -- site bug -> true once its chat line printed
    lines = 0, -- chat lines printed this session
    delivered = setmetatable({}, { __mode = "k" }),
    spare = { dev = false, quiet = false, recent = {} },
    failed = false,
  }, Reporter)
  local ok, err = pcall(function()
    self.env = opts.env or buildRealEnv()
    self:discover()
    self:hook()
  end)
  if not ok then self:fail(err) end
  return self
end

-- The real env: WoW globals and one small non-modal frame. Not exercised by the desktop tests.
function buildRealEnv()
  local env = {}
  local handlers, eventFrame, copyFrame, noteFrame = {}, nil, nil, nil

  env.geterrorhandler = geterrorhandler
  env.seterrorhandler = seterrorhandler
  env.callstackHeight = GetCallstackHeight -- nil on clients without it: the handler falls back
  env.errorCallstackHeight = GetErrorCallstackHeight
  env.debugstack = debugstack
  env.bit = bit
  env.print = print
  function env.inCombat() return InCombatLockdown() and true or false end
  function env.bugGrabber() return type(BugGrabber) == "table" and BugGrabber or nil end
  function env.eventRegistry() return type(EventRegistry) == "table" and EventRegistry or nil end
  function env.issecret(v) return issecretvalue ~= nil and issecretvalue(v) and true or false end
  -- The player's { name, surname }: only WoW: Forever gives a surname, as the second value.
  -- UnitNameUnmodified is the name as it is, UnitName as a setting may show it.
  function env.playerNames()
    local list = { { UnitName("player") } }
    if UnitNameUnmodified then list[2] = { UnitNameUnmodified("player") } end
    return list
  end
  function env.realmNames()
    local list = {}
    local a = GetRealmName and GetRealmName()
    local b = GetNormalizedRealmName and GetNormalizedRealmName()
    if a and a ~= "" then list[#list + 1] = a end
    if b and b ~= "" then list[#list + 1] = b end
    return list
  end
  -- Installed addons whose TOC says "## X-Snag: 1" (whitespace allowed), with their ## Version.
  function env.addons()
    local A = C_AddOns or {}
    local count = A.GetNumAddOns or GetNumAddOns
    local info = A.GetAddOnInfo or GetAddOnInfo
    local meta = A.GetAddOnMetadata or GetAddOnMetadata
    local list = {}
    if not (count and info and meta) then return list end
    for i = 1, count() do
      local folder = info(i)
      local optIn = folder and meta(folder, "X-Snag")
      if type(optIn) == "string" and optIn:match("^%s*1%s*$") then
        list[#list + 1] = { folder = folder, version = meta(folder, "Version") or "0" } -- "0" passes the site's rule
      end
    end
    return list
  end
  function env.loaded(folder)
    local isLoaded = (C_AddOns and C_AddOns.IsAddOnLoaded) or IsAddOnLoaded
    if not isLoaded then return true end
    return isLoaded(folder) and true or false
  end
  function env.interface() return (select(4, GetBuildInfo())) end
  function env.build()
    local version, build = GetBuildInfo()
    return tostring(version) .. "." .. tostring(build)
  end
  function env.projectId() return WOW_PROJECT_ID end
  function env.locale() return GetLocale() end
  function env.time() return time() end
  function env.companion() return type(SnagCompanion) == "table" and SnagCompanion or nil end
  function env.isMac() return IsMacClient and IsMacClient() and true or false end
  function env.isLoggedIn() return IsLoggedIn() and true or false end
  -- A report's time on the player's own clock, for the Details view.
  function env.date(t) return date and date("%Y-%m-%d %H:%M", t) or nil end
  function env.ticker(seconds, fn) return C_Timer.NewTicker(seconds, fn) end

  function env.registerEvent(event, fn)
    if not eventFrame then
      eventFrame = CreateFrame("Frame")
      eventFrame:SetScript("OnEvent", function(_, e, ...)
        local h = handlers[e]
        if h then h(e, ...) end
      end)
    end
    handlers[event] = fn
    eventFrame:RegisterEvent(event)
  end

  local function panel(width, height, name)
    local f = CreateFrame("Frame", name, UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
    f:Hide()
    f:SetSize(width, height)
    f:SetPoint("CENTER", UIParent, "CENTER", 0, 150)
    f:SetFrameStrata("DIALOG")
    f:SetClampedToScreen(true)
    f:EnableMouse(true)
    f:SetMovable(true)
    f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart", f.StartMoving)
    f:SetScript("OnDragStop", f.StopMovingOrSizing)
    if f.SetBackdrop then
      f:SetBackdrop({
        bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
        edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
        tile = true, tileSize = 32, edgeSize = 32,
        insets = { left = 11, right = 12, top = 12, bottom = 11 },
      })
    end
    return f
  end

  function env.showCopy(text, hint, onClear, details, tip)
    if not copyFrame then
      local f = panel(520, 260, "SnagCopyFrame")
      -- Escape closes it in Details too, where no edit box has the keyboard.
      if UISpecialFrames then table.insert(UISpecialFrames, "SnagCopyFrame") end
      f.hint = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
      f.hint:SetPoint("TOP", f, "TOP", 0, -22)
      local close = CreateFrame("Button", nil, f, "UIPanelCloseButton")
      close:SetPoint("TOPRIGHT", f, "TOPRIGHT", -4, -4)
      local clear = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
      clear:SetSize(96, 22)
      clear:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -16, 16)
      clear:SetText("Clear")
      clear:SetScript("OnClick", function() if f.onClear then f.onClear() end end)
      f.clear = clear
      local scroll = CreateFrame("ScrollFrame", nil, f, "UIPanelScrollFrameTemplate")
      scroll:SetPoint("TOPLEFT", f, "TOPLEFT", 20, -44)
      scroll:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -38, 44)
      local box = CreateFrame("EditBox", nil, scroll)
      box:SetMultiLine(true)
      box:SetMaxLetters(0)
      box:SetAutoFocus(false)
      box:SetFontObject(ChatFontNormal)
      box:SetWidth(456)
      box:SetScript("OnEscapePressed", function() f:Hide() end)
      -- Read-only: typing puts the report back and re-selects it.
      box:SetScript("OnTextChanged", function(b, userInput)
        if userInput then
          b:SetText(f.report or "")
          b:HighlightText()
        end
      end)
      -- Ctrl+C (Cmd+C on a Mac) copies: point the player at Clear for after they paste.
      box:SetScript("OnKeyDown", function(_, key)
        local meta = IsMetaKeyDown and IsMetaKeyDown()
        if key == "C" and (IsControlKeyDown() or meta) then f.hint:SetText(COPIED) end
      end)
      scroll:SetScrollChild(box)
      f:SetScript("OnHide", function() box:ClearFocus() end)
      f.box, f.scroll = box, scroll

      -- Details: the same reports as colored text, in a plain FontString so the colors show and
      -- the copy box keeps the exact report string for Ctrl+C.
      local detailsScroll = CreateFrame("ScrollFrame", nil, f, "UIPanelScrollFrameTemplate")
      detailsScroll:SetPoint("TOPLEFT", f, "TOPLEFT", 20, -44)
      detailsScroll:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -38, 44)
      local holder = CreateFrame("Frame", nil, detailsScroll)
      holder:SetSize(456, 1)
      local detailsText = holder:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
      detailsText:SetPoint("TOPLEFT", holder, "TOPLEFT", 0, 0)
      detailsText:SetWidth(456)
      detailsText:SetJustifyH("LEFT")
      detailsText:SetJustifyV("TOP")
      detailsText:SetSpacing(3)
      detailsScroll:SetScrollChild(holder)
      detailsScroll:Hide()
      f.detailsScroll, f.detailsText, f.detailsHolder = detailsScroll, detailsText, holder

      local detailsButton = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
      detailsButton:SetSize(96, 22)
      detailsButton:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 16, 16)
      detailsButton:SetScript("OnClick", function() f.showDetails(not f.detailsShown) end)
      f.detailsButton = detailsButton
      -- Small and gray, between the two buttons.
      f.tip = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
      f.tip:SetPoint("BOTTOM", f, "BOTTOM", 0, 14)
      f.tip:SetWidth(280)

      -- Details on: read it. Off: the report, selected and ready to copy.
      function f.showDetails(on)
        f.detailsShown = on
        if on then
          box:ClearFocus()
          scroll:Hide()
          holder:SetHeight(math.max(1, detailsText:GetStringHeight() or 0))
          detailsScroll:Show()
          detailsScroll:SetVerticalScroll(0)
          detailsButton:SetText("Report")
          f.hint:SetText(DETAILS_HINT)
        else
          detailsScroll:Hide()
          scroll:Show()
          detailsButton:SetText("Details")
          f.hint:SetText(f.baseHint)
          box:SetFocus()
          box:HighlightText()
        end
      end
      copyFrame = f
    end
    copyFrame.report = text
    copyFrame.onClear = onClear
    copyFrame.baseHint = hint
    copyFrame.detailsText:SetText(details or "")
    if details then copyFrame.detailsButton:Show() else copyFrame.detailsButton:Hide() end
    copyFrame.tip:SetText(tip or "")
    copyFrame:Show()
    copyFrame.box:SetText(text)
    copyFrame.showDetails(false)
  end

  -- The note box: one line for what went wrong, an addon button (click to cycle) only when the
  -- caller didn't choose one, and Make report / Cancel.
  function env.askNote(folders, chosen, onSubmit)
    if not noteFrame then
      local f = panel(380, 150, "SnagNoteFrame")
      f:SetFrameStrata("FULLSCREEN_DIALOG")
      -- Escape closes it even when the box doesn't have the keyboard.
      if UISpecialFrames then table.insert(UISpecialFrames, "SnagNoteFrame") end
      local label = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
      label:SetPoint("TOP", f, "TOP", 0, -22)
      label:SetText("What went wrong?")
      local close = CreateFrame("Button", nil, f, "UIPanelCloseButton")
      close:SetPoint("TOPRIGHT", f, "TOPRIGHT", -4, -4)
      local edit = CreateFrame("EditBox", nil, f, "InputBoxTemplate")
      edit:SetSize(320, 22)
      edit:SetPoint("TOP", f, "TOP", 0, -48)
      edit:SetAutoFocus(false)
      edit:SetMaxLetters(300)
      edit:SetScript("OnEscapePressed", function() f:Hide() end)
      edit:SetScript("OnEnterPressed", function() f.submit() end)
      local pick = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
      pick:SetSize(320, 22)
      pick:SetPoint("TOP", f, "TOP", 0, -76)
      local addon = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
      addon:SetPoint("TOP", f, "TOP", 0, -78)
      local function pickText() return "Addon: " .. (f.folders[f.index] or "") .. " (click to change)" end
      pick:SetScript("OnClick", function()
        f.index = f.index % #f.folders + 1
        pick:SetText(pickText())
      end)
      local make = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
      make:SetSize(110, 22)
      make:SetPoint("BOTTOMRIGHT", f, "BOTTOM", -4, 16)
      make:SetText("Make report")
      make:SetScript("OnClick", function() f.submit() end)
      local cancel = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
      cancel:SetSize(110, 22)
      cancel:SetPoint("BOTTOMLEFT", f, "BOTTOM", 4, 16)
      cancel:SetText("Cancel")
      cancel:SetScript("OnClick", function() f:Hide() end)
      function f.submit()
        local folder = f.chosen or f.folders[f.index]
        local note = edit:GetText()
        if not folder or not note or note:match("^%s*$") then return end
        f:Hide()
        if f.onSubmit then f.onSubmit(folder, note) end
      end
      f:SetScript("OnHide", function() edit:ClearFocus() end)
      f.noteBox, f.pick, f.make, f.addon, f.pickText = edit, pick, make, addon, pickText
      noteFrame = f
    end
    local f = noteFrame
    -- Opened again for the same addon while showing: keep the half-typed note.
    if f:IsShown() and f.chosen == chosen then
      f.onSubmit = onSubmit
      f.noteBox:SetFocus()
      return
    end
    f.chosen, f.onSubmit, f.index = chosen, onSubmit, 1
    f.folders = {}
    for _, name in ipairs(folders) do f.folders[#f.folders + 1] = name end
    f.noteBox:SetText("")
    if chosen then
      f.pick:Hide()
      f.addon:SetText("Addon: " .. chosen)
      f.addon:Show()
      f:SetHeight(130)
    else
      f.pick:SetText(f.pickText())
      f.pick:Show()
      f.addon:Hide()
      f:SetHeight(150)
    end
    f:Show()
    f.noteBox:SetFocus()
  end

  -- Combat: the note box keeps no keyboard either (hiding clears its focus).
  function env.hideNote()
    if noteFrame then
      noteFrame.noteBox:ClearFocus()
      noteFrame:Hide()
    end
  end

  -- Clear focus first: an open EditBox keeps the keyboard and eats keybinds.
  function env.hideCopy()
    if copyFrame then
      copyFrame.box:ClearFocus()
      copyFrame:Hide()
    end
  end

  return env
end
