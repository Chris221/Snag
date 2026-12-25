-- Snag's reporter: capture paths, ownership across addons, dedupe, chat line and slash, against a fake env.
local bit = dofile("tests/bit_shim.lua")

local HINT = "Press Ctrl+C, then paste it at bugs.chrissiena.com"
local OWN = "Interface/AddOns/Drink/Logic.lua:88: attempt to index a nil value"
local FOREIGN = "Interface/AddOns/Other/Thing.lua:12: boom"

-- Test-only base64 decode of a report's payload.
local function payloadOf(s)
  local b64 = s:match("^!Snag:1:([^:]*):")
  local alphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
  local out, bits, nbits = {}, 0, 0
  for ch in b64:gmatch("[^=]") do
    bits = bits * 64 + (alphabet:find(ch, 1, true) - 1)
    nbits = nbits + 6
    if nbits >= 8 then
      nbits = nbits - 8
      out[#out + 1] = string.char(math.floor(bits / 2 ^ nbits))
      bits = bits % 2 ^ nbits
    end
  end
  return table.concat(out)
end

local function field(report, key)
  return payloadOf(report):match("\n?" .. key .. "=([^\n]*)")
end

local function stackOf(report)
  return payloadOf(report):match("\n\n(.*)$")
end

-- The server's ReportParser rules (addon-bugs/src/Report/ReportParser.php), as far as Lua
-- patterns can say them. Returns true, or false and the first rule broken.
local KEYS = { "addon", "version", "interface", "build", "flavor", "locale", "count", "time", "dev", "message" }
local function accepted(report, folder)
  local p = payloadOf(report)
  local sep = p:find("\n\n", 1, true)
  if not sep then return false, "no blank line" end
  local f, i = {}, 0
  for line in (p:sub(1, sep - 1) .. "\n"):gmatch("([^\n]*)\n") do
    i = i + 1
    local k, v = line:match("^([^=]*)=(.*)$")
    if k ~= KEYS[i] then return false, "key " .. i end
    f[k] = v
  end
  if i ~= #KEYS then return false, "key count" end
  local message, stack = f.message, p:sub(sep + 2)
  local chars = select(2, message:gsub("[^\128-\191]", ""))
  if f.addon ~= folder then return false, "addon" end
  if not (f.version:match("^v?%d+[%.%d]*$") and #f.version <= 32) then return false, "version " .. f.version end
  if not f.interface:match("^%d%d%d%d%d?%d?$") then return false, "interface" end
  if not f.count:match("^%d%d?%d?%d?%d?%d?$") then return false, "count " .. f.count end
  if not f.time:match("^%d+$") then return false, "time" end
  if f.dev ~= "0" and f.dev ~= "1" then return false, "dev" end
  if chars < 1 or chars > 1000 then return false, "message length" end
  local owned = false
  for _, needle in ipairs({ "AddOns/" .. folder .. "/", "AddOns\\" .. folder .. "\\" }) do
    if message:find(needle, 1, true) or stack:find(needle, 1, true) then owned = true end
  end
  if message:find("AddOn '" .. folder .. "'", 1, true) then owned = true end
  if not owned then return false, "ownership: " .. message end
  return true
end

local function acceptedOK(report, folder)
  local ok, why = accepted(report, folder or "Drink")
  truthy(ok, "server would reject: " .. tostring(why))
end

-- Blizzard's EventRegistry: callbacks registered with a table owner get (owner, ...).
local function fakeEventRegistry()
  local er = { cbs = {} }
  function er:RegisterCallback(event, fn, owner) self.cbs[#self.cbs + 1] = { event, fn, owner } end
  function er:TriggerEvent(event, ...)
    for _, c in ipairs(self.cbs) do if c[1] == event then c[2](c[3], ...) end end
  end
  return er
end

-- BugGrabber stand-in. o.byId: has GetErrorByID. o.callbacks: v11 with CallbackHandler
-- loadable. v11 runs setupCallbacks itself on ADDON_LOADED / PLAYER_LOGIN, so RegisterCallback
-- already exists when Start runs. The reporter must never register on it nor call setupCallbacks.
local function fakeBugGrabber(o)
  o = o or {}
  local bg = { db = {}, session = 7, setupCalls = 0, registers = 0 }
  function bg:GetDB() return self.db end
  function bg:GetSessionId() return self.session end
  if o.byId then
    function bg:GetErrorByID(id)
      for i = #self.db, 1, -1 do if tostring(self.db[i]) == id then return self.db[i] end end
    end
  end
  if o.callbacks then
    bg.cbs = {}
    function bg.setupCallbacks() bg.setupCalls = bg.setupCalls + 1 end
    function bg.RegisterCallback(owner, event, method)
      bg.registers = bg.registers + 1
      bg.cbs[#bg.cbs + 1] = { owner, event, method }
    end
  end
  -- CallbackHandler calls a function method as method(eventname, ...).
  function bg.fire(event, ...)
    for _, c in ipairs(bg.cbs or {}) do if c[2] == event then c[3](event, ...) end end
  end
  -- Like BugGrabber: a repeat bumps the counter on the existing entry.
  -- counter: start value for a new entry (BugGrabber carries counters across sessions).
  function bg:grab(message, stack, session, counter)
    for _, e in ipairs(self.db) do
      if e.message == message then e.counter = e.counter + 1; return e end
    end
    local e = { message = message, stack = stack or "", locals = "LOCALS-SECRET", session = session or self.session,
      time = 0, counter = counter or 1 }
    self.db[#self.db + 1] = e
    return e
  end
  return bg
end

local function fakeEnv(o)
  local env = { copies = {}, asks = {}, printed = {}, handlers = {}, tickers = {}, prevCalls = {}, setCalls = 0,
    combat = false, secret = false, stack = "", clock = 1764650000, promptHides = 0, copyHides = 0, noteHides = 0,
    player = "Rénhild" }
  for k, v in pairs(o or {}) do env[k] = v end
  function env.geterrorhandler()
    return function(msg, ...) env.prevCalls[#env.prevCalls + 1] = { msg, ... }; return "prev" end
  end
  function env.seterrorhandler(fn) env.setCalls = env.setCalls + 1; env.handler = fn end
  function env.debugstack(level) env.stackLevel = level; return env.stack end
  function env.inCombat()
    if env.combatThrows then error("frame API missing") end
    return env.combat
  end
  function env.registerEvent(event, fn) env.handlers[event] = fn end
  function env.fire(event, ...) local h = env.handlers[event]; if h then h(event, ...) end end
  function env.bugGrabber() return env.bg end
  function env.eventRegistry() return env.er end
  function env.issecret() return env.secret end
  function env.playerNames() return { { env.player, env.surname } } end
  function env.realmNames() return { "Azjol-Nerub", "AzjolNerub" } end
  function env.addons()
    return env.addonList or { { folder = "Drink", version = "1.2.0" }, { folder = "ZeldaLoot_Classic", version = "2.4.0" },
      { folder = "Snag", version = "1.0.0" } }
  end
  function env.loaded(folder) return not (env.notLoaded and env.notLoaded[folder]) end
  function env.interface() return 120107 end
  function env.build() return "12.0.7.65000" end
  function env.projectId() return 1 end
  function env.locale() return "enUS" end
  function env.time() return env.clock end
  function env.companion() return env.helper end
  function env.isLoggedIn() return env.loggedIn ~= false end
  function env.isMac() return env.mac end
  function env.showCopy(text, hint, onClear, details, tip)
    env.copies[#env.copies + 1] = { text = text, hint = hint, onClear = onClear, details = details, tip = tip }
  end
  function env.askNote(folders, chosen, onSubmit)
    env.asks[#env.asks + 1] = { folders = folders, chosen = chosen, onSubmit = onSubmit }
  end
  function env.date(t) return "at " .. t end
  function env.hideCopy() env.copyHides = env.copyHides + 1 end
  function env.hideNote() env.noteHides = env.noteHides + 1 end
  function env.print(msg) env.printed[#env.printed + 1] = msg end
  function env.ticker(seconds, fn) env.tickers[#env.tickers + 1] = { seconds = seconds, fn = fn } end
  function env.tick() for _, t in ipairs(env.tickers) do t.fn() end end
  env.bit = bit
  return env
end

local function start(o)
  o = o or {}
  local ns = {}
  load_addon(ns, "Snag/Core.lua")
  load_addon(ns, "Snag/Snag.lua")
  local env = fakeEnv(o.env)
  local st = o.state or { dev = false, quiet = false, recent = {} }
  local r = ns.Snag.Start({ state = function() return st end, env = env })
  return r, env, st, ns
end

-- The chat lines announcing a bug (other printed lines are left out).
local function announced(env)
  local lines = {}
  for _, m in ipairs(env.printed) do
    if m:find(" hit an error. Type /snag to copy the report.", 1, true) then lines[#lines + 1] = m end
  end
  return lines
end

-- "[Snag]" in Snag's color (the ember of its icon), the way Drink colors its name in chat.
local TAG = "|cffff7a3c[Snag]|r"
local function LINE(folder) return TAG .. " " .. folder .. " hit an error. Type /snag to copy the report." end

local function sayer()
  local said = {}
  return said, function(msg) said[#said + 1] = msg end
end

-- What the player gets from /snag: the newest report, brought up to date first.
local function shown(r, env)
  r:HandleSlash("show", function() end)
  return env.copies[#env.copies].text
end

test("snag: no buggrabber chains handler", function()
  local _, env, st = start()
  eq(env.setCalls, 1)
  local ret = env.handler(OWN, "extra")
  eq(ret, "prev")
  eq(env.prevCalls, { { OWN, "extra" } })
  eq(#st.recent, 1)
  eq(field(st.recent[1], "message"), OWN)
  eq(announced(env), { LINE("Drink") })
end)

test("snag: foreign error ignored", function()
  local _, env, st = start()
  env.handler(FOREIGN)
  eq(#st.recent, 0)
  eq(#announced(env), 0)
  eq(env.prevCalls, { { FOREIGN } })
end)

test("snag: own frame in stack counts", function()
  local _, env, st = start({ env = { stack = "[string \"@Interface/AddOns/Drink/Logic.lua\"]:9: in function 'f'" } })
  env.handler("bad argument #1 to 'pairs'")
  eq(#st.recent, 1)
end)

test("snag: handler's own frame does not claim foreign errors", function()
  local _, env, st = start({ env = { stack = "[Interface/AddOns/Snag/Snag.lua]:180: in function <x>\n"
    .. "[Interface\\AddOns\\Snag\\Snag.lua]:180: in function <x>\n"
    .. "[Interface/AddOns/Other/Thing.lua]:12: in function 'f'" } })
  env.handler(FOREIGN)
  eq(#st.recent, 0)
  eq(env.prevCalls, { { FOREIGN } })
end)

-- With the game's call-stack heights the handler takes the stack the way BugGrabber does: from
-- the frame that raised the error, nothing above it. The same bug then gives the same stack (and
-- the same server fingerprint) with or without BugGrabber, and nothing is dropped from it.
test("snag: handler takes the stack from the error frame when heights are known", function()
  local crash = "[Interface/AddOns/Snag/Snag.lua]:350: in function 'HandleSlash'\n"
    .. "[Interface/AddOns/Snag/Init.lua]:30: in function <x>"
  local _, env, st = start({ env = {
    stack = crash,
    callstackHeight = function() return 9 end,
    errorCallstackHeight = function() return 4 end,
  } })
  env.handler("Interface/AddOns/Snag/Snag.lua:350: Snag test error")
  eq(env.stackLevel, 9 - (4 - 1))
  eq(stackOf(st.recent[1]), crash)
  eq(field(st.recent[1], "addon"), "Snag")
  eq(#env.prevCalls, 1)
end)

test("snag: without heights the handler falls back to debugstack(3) and drops its own frames", function()
  local _, env, st = start({ env = {
    stack = "[C]: in function 'pcall'\n[Interface/AddOns/Snag/Snag.lua]:283: in function <x>\n"
      .. "[Interface/AddOns/Drink/Logic.lua]:88: in function 'ManaPercent'",
    errorCallstackHeight = function() return nil end,
  } })
  env.handler(OWN)
  eq(env.stackLevel, 3)
  eq(stackOf(st.recent[1]), "[C]: in function 'pcall'\n[Interface/AddOns/Drink/Logic.lua]:88: in function 'ManaPercent'")
end)

test("snag: a throwing height lookup still captures and calls prev", function()
  local _, env, st = start({ env = { stack = "", callstackHeight = function() error("nope") end,
    errorCallstackHeight = function() return 4 end } })
  eq(env.handler(OWN), "prev")
  eq(#st.recent, 1)
end)

test("snag: buggrabber v12 path", function()
  local bg = fakeBugGrabber({ byId = true })
  local er = fakeEventRegistry()
  local _, env, st = start({ env = { bg = bg, er = er } })
  local e = bg:grab(OWN, "stack line")
  er:TriggerEvent("BugGrabber.BugGrabbed", tostring(e))
  eq(#st.recent, 1)
  eq(#announced(env), 1)
  eq(env.setCalls, 0)
  eq(stackOf(st.recent[1]), "stack line")
  eq(payloadOf(st.recent[1]):find("LOCALS-SECRET", 1, true), nil)
  -- The poller always runs alongside (Ruling A5).
  eq(#env.tickers, 1)
end)

test("snag: buggrabber v11 path (realistic) polls, never registers", function()
  -- v11.2.7 on modern Classic: EventRegistry and GetErrorByID exist but never fire, and
  -- RegisterCallback already exists (BugGrabber ran setupCallbacks itself). Registering would
  -- silence BugGrabber's chat notice for every addon, so the reporter only polls.
  local bg = fakeBugGrabber({ byId = true, callbacks = true })
  local er = fakeEventRegistry()
  local _, env, st = start({ env = { bg = bg, er = er } })
  eq(bg.setupCalls, 0)
  eq(bg.registers, 0)
  eq(#env.tickers, 1)
  eq(env.tickers[1].seconds, 5)
  local e = bg:grab(OWN, "s")
  bg.fire("BugGrabber_BugGrabbed", e)
  eq(#st.recent, 0)
  env.tick()
  eq(#st.recent, 1)
  eq(#announced(env), 1)
  eq(env.setCalls, 0)
end)

test("snag: event then poll of the same occurrence gives one capture", function()
  local bg = fakeBugGrabber({ byId = true, callbacks = true })
  local er = fakeEventRegistry()
  local _, env, st = start({ env = { bg = bg, er = er } })
  local e = bg:grab(OWN, "s")
  er:TriggerEvent("BugGrabber.BugGrabbed", tostring(e))
  env.tick()
  eq(#announced(env), 1)
  eq(#st.recent, 1)
  eq(field(st.recent[1], "count"), "1")
end)

test("snag: N repeats between ticks raise count by N", function()
  local bg = fakeBugGrabber({ callbacks = true })
  local r, env, st = start({ env = { bg = bg } })
  bg:grab(OWN, "s")
  env.tick()
  eq(field(st.recent[1], "count"), "1")
  for _ = 1, 4 do bg:grab(OWN) end
  env.tick()
  eq(field(shown(r, env), "count"), "5")
  eq(#st.recent, 1)
  eq(#announced(env), 1)
end)

test("snag: carried-over counter counts as one sighting", function()
  local bg = fakeBugGrabber({ callbacks = true })
  bg:grab(OWN, "s", nil, 7) -- counter 7 kept from earlier sessions, seen again this session
  local r, env, st = start({ env = { bg = bg } })
  eq(field(st.recent[1], "count"), "1")
  bg:grab(OWN)
  bg:grab(OWN)
  env.tick()
  eq(field(shown(r, env), "count"), "3")
end)

test("snag: throwing debugstack still calls prev", function()
  local _, env, st = start()
  function env.debugstack() error("no stack today") end
  local ret = env.handler(OWN, "extra")
  eq(ret, "prev")
  eq(env.prevCalls, { { OWN, "extra" } })
  eq(#st.recent, 1)
end)

test("snag: polling fallback", function()
  local bg = fakeBugGrabber({ callbacks = true })
  local r, env, st = start({ env = { bg = bg } })
  eq(bg.setupCalls, 0)
  eq(#env.tickers, 1)
  eq(env.tickers[1].seconds, 5)
  bg:grab(FOREIGN)
  bg:grab(OWN, "s")
  eq(#st.recent, 0)
  env.tick()
  eq(#st.recent, 1)
  eq(field(st.recent[1], "message"), OWN)
  env.tick()
  eq(#st.recent, 1)
  eq(field(st.recent[1], "count"), "1")
  bg:grab(OWN)
  env.tick()
  eq(#announced(env), 1)
  eq(field(shown(r, env), "count"), "2")
end)

test("snag: startup scan", function()
  local bg = fakeBugGrabber({ byId = true })
  bg:grab("Interface/AddOns/Drink/Old.lua:1: last session", "", 6)
  bg:grab(FOREIGN)
  bg:grab(OWN, "s")
  local _, env, st = start({ env = { bg = bg, er = fakeEventRegistry() } })
  eq(#st.recent, 1)
  eq(field(st.recent[1], "message"), OWN)
  eq(#announced(env), 1)
end)

test("snag: real stack format", function()
  local bg = fakeBugGrabber({ byId = true })
  local er = fakeEventRegistry()
  local _, _, st = start({ env = { bg = bg, er = er } })
  local e = bg:grab("attempt to compare number with nil", "[Interface/AddOns/Drink/Logic.lua]:88: in function 'X'")
  er:TriggerEvent("BugGrabber.BugGrabbed", tostring(e))
  eq(#st.recent, 1)
end)

test("snag: GetErrorByID throws", function()
  local bg = fakeBugGrabber()
  function bg:GetErrorByID() error("db gone") end
  local er = fakeEventRegistry()
  local _, env, st = start({ env = { bg = bg, er = er } })
  bg:grab(OWN)
  er:TriggerEvent("BugGrabber.BugGrabbed", "table: 0x1")
  eq(#st.recent, 0)
  eq(#env.printed, 0)
end)

test("snag: show with nothing captured", function()
  local r, env = start()
  local said, say = sayer()
  r:HandleSlash("show", say)
  eq(said, { "No errors captured." })
  eq(#env.copies, 0)
end)

-- 52 distinct errors: letters only, since digits are stripped from the dedupe key.
local function letters(i) return string.rep("x", i) end

test("snag: recent capped at 50, newest first", function()
  local r, _, st = start()
  for i = 1, 52 do r:Capture("Interface/AddOns/Drink/X.lua:1: boom" .. letters(i), "") end
  eq(#st.recent, 50)
  eq(field(st.recent[1], "message"), "Interface/AddOns/Drink/X.lua:1: boom" .. letters(52))
  eq(field(st.recent[50], "message"), "Interface/AddOns/Drink/X.lua:1: boom" .. letters(3))
end)

test("snag: show copies the newest 5 of many and says so", function()
  local r, env, st = start()
  for i = 1, 7 do r:Capture("Interface/AddOns/Drink/X.lua:1: boom" .. letters(i), "") end
  r:HandleSlash("show", function() end)
  local copy = env.copies[#env.copies]
  eq(copy.text, table.concat({ st.recent[1], st.recent[2], st.recent[3], st.recent[4], st.recent[5] }, "\n"))
  eq(copy.hint, "Newest 5 of 7. Press Ctrl+C, then paste these at bugs.chrissiena.com")
  local _, n = copy.details:gsub("boomx", "")
  eq(n, 5, "details cover the same 5")
end)

test("snag: player reports share the 50 cap", function()
  local r, _, st = start()
  for i = 1, 50 do r:Capture("Interface/AddOns/Drink/X.lua:1: boom" .. letters(i), "") end
  r:Report("Drink", "looks wrong")
  eq(#st.recent, 50)
  truthy(field(st.recent[1], "message"):find("[PLAYER_REPORT]", 1, true))
end)

-- Saved reports outlive the session, and every session writes a new string for the same error:
-- a new report replaces the older ones of the same error, so the copy box has one line per error.
test("snag: a new report replaces saved ones of the same error from earlier sessions", function()
  local r1, _, st = start()
  r1:Capture(OWN, "")
  r1:Capture("Interface/AddOns/Drink/B.lua:2: other", "")
  local older = st.recent[2]
  eq(#st.recent, 2)
  st.dev = true -- the next session's string differs (dev flag), as it would by count or time
  local r2 = start({ state = st })
  r2:Capture(OWN, "")
  eq(#st.recent, 2)
  eq(field(st.recent[1], "dev"), "1")
  eq(field(st.recent[1], "message"), OWN)
  eq(field(st.recent[2], "message"), "Interface/AddOns/Drink/B.lua:2: other")
  truthy(st.recent[1] ~= older, "replaced with the new string")
  -- The same error again: still one line.
  r2:Capture("Interface/AddOns/Drink/B.lua:2: other", "")
  eq(#st.recent, 2)
  -- Moved to another line (an update shifted the code): the same error, as the site sees it.
  r2:Capture("Interface/AddOns/Drink/B.lua:3: other", "")
  eq(#st.recent, 2)
  eq(field(st.recent[1], "message"), "Interface/AddOns/Drink/B.lua:3: other")
  -- The same message from another function is a different error.
  r2:Capture("Interface/AddOns/Drink/B.lua:9: other", "[Interface/AddOns/Drink/B.lua]:9: in function 'Other'")
  eq(#st.recent, 3)
  -- Strings that aren't reports are left alone, not matched.
  table.insert(st.recent, "junk")
  r2:Capture("Interface/AddOns/Drink/C.lua:4: new", "")
  eq(st.recent[#st.recent], "junk")
end)

-- The site takes up to 5 reports in one paste, one per line: /<addon> bug hands over all of them.
test("snag: show copies every saved report, one per line", function()
  local r, env, st = start()
  r:Capture("Interface/AddOns/Drink/A.lua:1: first", "")
  r:Capture("Interface/AddOns/Drink/B.lua:2: second", "")
  r:Capture("Interface/AddOns/Drink/C.lua:3: third", "")
  r:HandleSlash("show", function() end)
  local copy = env.copies[#env.copies]
  eq({ text = copy.text, hint = copy.hint }, {
    text = st.recent[1] .. "\n" .. st.recent[2] .. "\n" .. st.recent[3],
    hint = "Press Ctrl+C, then paste them all at bugs.chrissiena.com",
  })
end)

test("snag: dev flag in report", function()
  local r, _, st = start()
  local said, say = sayer()
  r:HandleSlash("dev", say)
  eq(st.dev, true)
  r:Capture(OWN, "")
  eq(field(st.recent[1], "dev"), "1")
  r:HandleSlash("dev", say)
  eq(st.dev, false)
  eq(said, { "Dev mode on.", "Dev mode off." })
end)

test("snag: blocked action without buggrabber", function()
  local _, env, st = start()
  env.fire("ADDON_ACTION_BLOCKED", "Other", "CastSpellByName")
  eq(#st.recent, 0)
  env.fire("ADDON_ACTION_BLOCKED", "Drink", "CastSpellByName")
  eq(#st.recent, 1)
  eq(field(st.recent[1], "message"),
    "[ADDON_ACTION_BLOCKED] AddOn 'Drink' tried to call the protected function 'CastSpellByName'.")
  eq(stackOf(st.recent[1]), "")
  env.fire("ADDON_ACTION_FORBIDDEN", "Drink", "UseAction")
  eq(field(st.recent[1], "message"),
    "[ADDON_ACTION_FORBIDDEN] AddOn 'Drink' tried to call the protected function 'UseAction'.")
end)

-- I4 (Ruling A9): BugGrabber translates its blocked-action text in 7 locales, so the reporter
-- listens to the events itself, BugGrabber or not, and skips BugGrabber's copies.
test("snag: blocked action with buggrabber comes from the event, in English", function()
  local bg = fakeBugGrabber({ byId = true })
  local er = fakeEventRegistry()
  local _, env, st = start({ env = { bg = bg, er = er } })
  truthy(env.handlers.ADDON_ACTION_BLOCKED, "ADDON_ACTION_BLOCKED registered")
  truthy(env.handlers.ADDON_ACTION_FORBIDDEN, "ADDON_ACTION_FORBIDDEN registered")
  for _, m in ipairs({
    "[ADDON_ACTION_BLOCKED] AddOn 'Drink' tried to call the protected function 'X'.",
    "[ADDON_ACTION_BLOCKED] El addon 'Drink' ha intentado llamar a la función protegida 'X'.",
    "[ADDON_ACTION_FORBIDDEN] O Addon 'Drink' tentou chamar a função protegida 'X'.",
  }) do
    local e = bg:grab(m, "[Interface/AddOns/!BugGrabber/BugGrabber.lua]:550: in function <x>\n"
      .. "[Interface/AddOns/Drink/Logic.lua]:3: in function <x>")
    er:TriggerEvent("BugGrabber.BugGrabbed", tostring(e))
  end
  env.tick()
  eq(#st.recent, 0)
  eq(#announced(env), 0)
  env.fire("ADDON_ACTION_BLOCKED", "Drink", "X")
  eq(#st.recent, 1)
  eq(field(st.recent[1], "message"), "[ADDON_ACTION_BLOCKED] AddOn 'Drink' tried to call the protected function 'X'.")
  eq(stackOf(st.recent[1]), "")
  acceptedOK(st.recent[1])
  eq(#announced(env), 1)
  env.fire("ADDON_ACTION_FORBIDDEN", "Other", "X")
  eq(#st.recent, 1)
end)

test("snag: secret message skipped", function()
  local r, env, st = start({ env = { secret = true } })
  local ok = pcall(r.Capture, r, OWN, "")
  eq(ok, true)
  env.handler(OWN)
  eq(#st.recent, 0)
  eq(#announced(env), 0)
  eq(#env.printed, 0)
end)

test("snag: reporter internal error contained", function()
  local r, env, st = start({ env = { combatThrows = true } })
  local ok = pcall(r.Capture, r, OWN, "")
  eq(ok, true)
  eq(#env.printed, 1)
  eq(env.printed[1]:sub(1, #TAG + 17), TAG .. " internal error: ")
  eq(#st.recent, 1)
  ok = pcall(r.Capture, r, "Interface/AddOns/Drink/B.lua:1: second", "")
  eq(ok, true)
  eq(#env.printed, 1)
end)

test("snag: scrubbed", function()
  local r, _, st = start()
  r:Capture("Interface/AddOns/Drink/Chat.lua:5: no target Rénhild-Azjol-Nerub", "in Rénhild AzjolNerub")
  local msg = field(st.recent[1], "message")
  eq(msg, "Interface/AddOns/Drink/Chat.lua:5: no target <player>-<realm>")
  eq(stackOf(st.recent[1]), "in <player> <realm>")
end)

test("snag: report fields", function()
  local r, _, st = start()
  r:Capture(OWN, "")
  local p = payloadOf(st.recent[1])
  truthy(p:find("addon=Drink\nversion=1.2.0\ninterface=120107\nbuild=12.0.7.65000\nflavor=retail\n"
    .. "locale=enUS\ncount=1\ntime=1764650000\ndev=0\n", 1, true), p)
  acceptedOK(st.recent[1])
end)

-- Final-review fix wave -------------------------------------------------------------------

-- C1: Drink's embedded CallbackHandler/AceEvent copies often run other addons' callbacks.
test("snag: foreign error passing through Drink's embedded lib is not ours", function()
  local _, env, st = start({ env = { stack =
    "[string \"@Interface/AddOns/ElvUI/Core/Modules/Misc.lua\"]:44: in function <x>\n"
    .. "[C]: in function `securecallfunction`\n"
    .. "[string \"@Interface/AddOns/Drink/Libs/CallbackHandler-1.0/CallbackHandler-1.0.lua\"]:19: in function <x>" } })
  env.handler("Interface/AddOns/ElvUI/Core/Modules/Misc.lua:44: attempt to index a nil value")
  eq(#st.recent, 0)
  eq(#announced(env), 0)
  eq(#env.prevCalls, 1)
end)

test("snag: Drink's own error passing through a lib is still ours", function()
  local _, env, st = start({ env = { stack =
    "[string \"@Interface/AddOns/Drink/Libs/AceDB-3.0/AceDB-3.0.lua\"]:9: in function <x>\n"
    .. "[string \"@Interface/AddOns/Drink/Drink.lua\"]:110: in function 'OnInitialize'" } })
  env.handler("Interface/AddOns/Drink/Libs/AceDB-3.0/AceDB-3.0.lua:9: bad usage")
  eq(#st.recent, 1)
  acceptedOK(st.recent[1])
end)

-- C2: scrubbing a character name must not eat the ownership needle.
test("snag: a character named like the folder still gets an accepted report", function()
  for _, c in ipairs({ { "Drink", "Drink" }, { "ZeldaLoot_Classic", "Zelda" }, { "ZeldaLoot_Classic", "Loot" },
                       { "ZeldaLoot_Classic", "Classic" }, { "Drink", "Interface" } }) do
    local r, _, st = start({ env = { player = c[2] } })
    r:Capture("Interface/AddOns/" .. c[1] .. "/X.lua:1: " .. c[2] .. " has no target",
      "[string \"@Interface/AddOns/" .. c[1] .. "/X.lua\"]:1: in function <Interface/AddOns/" .. c[1] .. "/X.lua:1>")
    eq(field(st.recent[1], "message"), "Interface/AddOns/" .. c[1] .. "/X.lua:1: <player> has no target", c[2])
    local ok, why = accepted(st.recent[1], c[1])
    truthy(ok, c[2] .. ": server would reject: " .. tostring(why))
  end
  local _, env, st = start({ env = { player = "Drink" } })
  env.fire("ADDON_ACTION_BLOCKED", "Drink", "CastSpellByName")
  eq(field(st.recent[1], "message"),
    "[ADDON_ACTION_BLOCKED] AddOn 'Drink' tried to call the protected function 'CastSpellByName'.")
  acceptedOK(st.recent[1])
end)

-- I1 (Ruling A10): count clamp, lazy encode.
test("snag: count is clamped for the server", function()
  local bg = fakeBugGrabber({ callbacks = true })
  local r, env = start({ env = { bg = bg } })
  local e = bg:grab(OWN, "s")
  env.tick()
  e.counter = e.counter + 5000000
  env.tick()
  local report = shown(r, env)
  eq(field(report, "count"), "999999")
  acceptedOK(report)
end)

test("snag: repeats re-encode at most once a second; what's shown is current", function()
  local r, env, st, ns = start()
  local encodes, real = 0, ns.Core.encode
  ns.Core.encode = function(...) encodes = encodes + 1; return real(...) end
  for _ = 1, 100 do env.handler(OWN) end
  eq(encodes, 1)
  eq(#st.recent, 1)
  eq(field(st.recent[1], "count"), "1") -- not yet re-encoded: same second
  env.clock = env.clock + 1
  env.handler(OWN)
  eq(encodes, 2)
  eq(field(st.recent[1], "count"), "101")
  env.handler(OWN)
  eq(encodes, 2)
  eq(field(shown(r, env), "count"), "102")
  eq(encodes, 3)
  eq(#st.recent, 1)
  shown(r, env) -- nothing new: no re-encode
  eq(encodes, 3)
end)

test("snag: a repeat moves its report to the front; logout saves current counts", function()
  local r, env, st = start()
  local B = "Interface/AddOns/Drink/B.lua:1: other"
  r:Capture(OWN, "")
  r:Capture(B, "")
  r:Capture(OWN, "")
  eq(#st.recent, 2)
  eq(field(st.recent[1], "message"), OWN)
  eq(field(st.recent[2], "message"), B)
  r:Capture(B, "")
  r:Capture(B, "")
  env.fire("PLAYER_LOGOUT")
  eq(field(st.recent[1], "message"), B)
  eq(field(st.recent[1], "count"), "3")
  eq(field(st.recent[2], "count"), "2")
end)

-- I3 (Ruling A8): never nag.
test("snag: messages differing only in numbers or addresses are one error", function()
  local r, env, st = start()
  r:Capture("Interface/AddOns/Drink/Logic.lua:88: bad index 12 (table: 000001F2ABCD1234)", "")
  r:Capture("Interface/AddOns/Drink/Logic.lua:88: bad index 345 (table: 000001F2ABCD9876)", "")
  r:Capture("Interface/AddOns/Drink/Logic.lua:88: bad index 6 (table: 0x7ffab0011223)", "")
  eq(#announced(env), 1)
  eq(#st.recent, 1)
  eq(field(shown(r, env), "count"), "3")
end)

test("snag: seen stops growing at 100 errors; known ones still count", function()
  local r, env, st = start()
  local function msg(i) -- letters only: digits collapse into one key
    return "Interface/AddOns/Drink/X.lua:1: boom " .. string.char(97 + i % 26) .. string.char(97 + math.floor(i / 26) % 26)
  end
  for i = 1, 120 do r:Capture(msg(i), "") end
  eq(field(st.recent[1], "message"), msg(100))
  r:Capture(msg(1), "")
  local report = shown(r, env)
  eq(field(report, "message"), msg(1))
  eq(field(report, "count"), "2")
end)

-- M1: the server needs 1..1000 message characters.
test("snag: an empty message owned through the stack gives an accepted report", function()
  local _, env, st = start({ env = { stack = "[string \"@Interface/AddOns/Drink/Logic.lua\"]:9: in function f" } })
  env.handler("")
  eq(#st.recent, 1)
  eq(field(st.recent[1], "message"), "(no message)")
  acceptedOK(st.recent[1])
end)

-- Many addons, one reporter -----------------------------------------------------------------

test("snag: two addons share one list, each report names its own addon and version", function()
  local r, env, st = start()
  r:Capture("Interface/AddOns/Drink/A.lua:1: a", "")
  r:Capture("Interface/AddOns/ZeldaLoot_Classic/Z.lua:2: z", "")
  eq(#st.recent, 2)
  eq(field(st.recent[1], "addon"), "ZeldaLoot_Classic"); eq(field(st.recent[1], "version"), "2.4.0")
  eq(field(st.recent[2], "addon"), "Drink"); eq(field(st.recent[2], "version"), "1.2.0")
  acceptedOK(st.recent[1], "ZeldaLoot_Classic"); acceptedOK(st.recent[2], "Drink")
end)

test("snag: the same message in two addons is two bugs", function()
  local r, env, st = start()
  r:Capture("Interface/AddOns/Drink/A.lua:1: same", "")
  r:Capture("Interface/AddOns/ZeldaLoot_Classic/A.lua:1: same", "")
  eq(#st.recent, 2)
end)

test("snag: blocked actions are matched to any participating addon", function()
  local r, env, st = start()
  env.fire("ADDON_ACTION_BLOCKED", "ZeldaLoot_Classic", "CastSpellByName")
  env.fire("ADDON_ACTION_BLOCKED", "Other", "CastSpellByName")
  eq(#st.recent, 1); eq(field(st.recent[1], "addon"), "ZeldaLoot_Classic")
end)

test("snag: an addon that didn't opt in is a stranger", function()
  local r, env, st = start({ env = { addonList = { { folder = "Drink", version = "1.2.0" } } } })
  r:Capture("Interface/AddOns/ZeldaLoot_Classic/Z.lua:2: z", "")
  eq(#st.recent, 0)
end)

-- Chat line and /snag -----------------------------------------------------------------------

test("snag: one chat line per bug, even when it moves line", function()
  local r, env = start()
  r:Capture("Interface/AddOns/Drink/A.lua:1: x", "[Interface/AddOns/Drink/A.lua]:1: in function 'F'")
  r:Capture("Interface/AddOns/Drink/A.lua:9: x", "[Interface/AddOns/Drink/A.lua]:9: in function 'F'")
  eq(env.printed, { LINE("Drink") })
end)

test("snag: at most 3 chat lines a session", function()
  local r, env = start()
  for _, s in ipairs({ "a", "b", "c", "d", "e" }) do r:Capture("Interface/AddOns/Drink/A.lua:1: e" .. s, "") end
  eq(#env.printed, 3)
end)

test("snag: no chat line in combat; one after", function()
  local r, env = start({ env = { combat = true } })
  r:Capture("Interface/AddOns/ZeldaLoot_Classic/Z.lua:1: x", "")
  eq(#env.printed, 0)
  env.combat = false; env.fire("PLAYER_REGEN_ENABLED")
  eq(env.printed, { LINE("ZeldaLoot_Classic") })
  env.fire("PLAYER_REGEN_ENABLED")
  eq(#env.printed, 1)
end)

test("snag: quiet stops chat lines; capture goes on", function()
  local r, env, st = start({ state = { dev = false, quiet = true, recent = {} } })
  r:Capture("Interface/AddOns/Drink/A.lua:1: x", "")
  eq(#env.printed, 0); eq(#st.recent, 1)
end)

test("snag: /snag copies every saved report; hints; empty", function()
  local r, env = start()
  local said, say = sayer()
  r:HandleSlash("", say); eq(said, { "No errors captured." })
  r:Capture("Interface/AddOns/Drink/A.lua:1: a", "")
  r:HandleSlash("", say); eq(env.copies[1].hint, "Press Ctrl+C, then paste it at bugs.chrissiena.com")
  r:Capture("Interface/AddOns/ZeldaLoot_Classic/Z.lua:1: z", "")
  r:HandleSlash("show", say)
  eq(env.copies[2].hint, "Press Ctrl+C, then paste them all at bugs.chrissiena.com")
  eq(select(2, env.copies[2].text:gsub("\n", "")), 1)
end)

test("snag: /snag hands the copy box a readable Details view of the same reports", function()
  local r, env, st, ns = start()
  r:Capture("Interface/AddOns/Drink/A.lua:1: a", "")
  r:Capture("Interface/AddOns/ZeldaLoot_Classic/Z.lua:1: z", "")
  r:HandleSlash("", function() end)
  local copy = env.copies[#env.copies]
  local reports = {}
  for line in (copy.text .. "\n"):gmatch("(.-)\n") do reports[#reports + 1] = line end
  eq(copy.details, ns.Core.details(reports, env.date))
  truthy(copy.details:find("at 1764650000", 1, true), "times come from env.date")
  truthy(copy.details:find("Drink/A.lua:1: a", 1, true))
end)

test("snag: quiet, dev, clear, crash, usage", function()
  local r, env, st = start()
  local said, say = sayer()
  r:HandleSlash("quiet", say); eq(st.quiet, true)
  r:HandleSlash("quiet", say); eq(st.quiet, false)
  r:HandleSlash("crash", say); truthy(said[#said]:find("dev", 1, true))
  r:HandleSlash("dev", say); eq(st.dev, true)
  local ok, err = pcall(r.HandleSlash, r, "crash", say)
  truthy(not ok and tostring(err):find("Snag test error", 1, true))
  r:Capture("Interface/AddOns/Drink/A.lua:1: a", "")
  r:HandleSlash("clear", say); eq(#st.recent, 0)
  r:HandleSlash("nope", say); eq(said[#said - 1], "Snag 1.0.0. Usage: /snag [show | report [addon] | addons | quiet | dev | clear | crash | help]")
  r:HandleSlash("help", say); eq(said[#said - 1], "Snag 1.0.0. Usage: /snag [show | report [addon] | addons | quiet | dev | clear | crash | help]")
end)

test("snag: /snag addons lists the addons that use Snag, with versions, not Snag itself", function()
  local r = start()
  local said, say = sayer()
  r:HandleSlash("addons", say)
  eq(said, { "Snag 1.0.0, reporting for 2 addons: Drink 1.2.0, ZeldaLoot_Classic 2.4.0" })
end)

test("snag: /snag addons marks addons that are installed but not loaded", function()
  local r = start({ env = { notLoaded = { ZeldaLoot_Classic = true } } })
  local said, say = sayer()
  r:HandleSlash("addons", say)
  eq(said, { "Snag 1.0.0, reporting for 2 addons: Drink 1.2.0, ZeldaLoot_Classic 2.4.0 (not loaded)" })
end)

test("snag: /snag addons with one addon, and with none", function()
  local r = start({ env = { addonList = { { folder = "Drink", version = "1.2.0" }, { folder = "Snag", version = "1.0.0" } } } })
  local said, say = sayer()
  r:HandleSlash("addons", say)
  eq(said, { "Snag 1.0.0, reporting for 1 addon: Drink 1.2.0" })
  r = start({ env = { addonList = { { folder = "Snag", version = "1.0.0" } } } })
  said, say = sayer()
  r:HandleSlash("addons", say)
  eq(said, { "Snag 1.0.0. No addons use Snag yet." })
end)

test("snag: without its own version (TOC unread), the lines leave it out", function()
  local r = start({ env = { addonList = { { folder = "Drink", version = "1.2.0" } } } })
  local said, say = sayer()
  r:HandleSlash("addons", say)
  r:HandleSlash("help", say)
  table.remove(said) -- help's line about the app
  eq(said, { "Snag, reporting for 1 addon: Drink 1.2.0", "Snag. Usage: /snag [show | report [addon] | addons | quiet | dev | clear | crash | help]" })
end)

test("snag: Clear in the copy box empties the saved reports, closes the box and says so", function()
  local r, env, st = start()
  r:Capture("Interface/AddOns/Drink/A.lua:1: a", "")
  r:Capture("Interface/AddOns/ZeldaLoot_Classic/Z.lua:1: z", "")
  r:HandleSlash("", function() end)
  local onClear = env.copies[1].onClear
  truthy(type(onClear) == "function", "the copy box gets a Clear action")
  onClear()
  eq(#st.recent, 0)
  eq(env.copyHides, 1)
  eq(env.printed[#env.printed], TAG .. " Saved reports cleared.")
  -- The same error coming back afterwards is saved again.
  r:Capture("Interface/AddOns/Drink/A.lua:1: a", "")
  eq(#st.recent, 1)
end)

test("snag: the copy box hides when combat starts", function()
  local r, env = start()
  r:Capture("Interface/AddOns/Drink/A.lua:1: a", "")
  r:HandleSlash("", function() end)
  env.fire("PLAYER_REGEN_DISABLED")
  eq(env.copyHides, 1)
end)

test("snag: slash replies leave the [Snag] prefix to the caller", function()
  local r = start()
  local said, say = sayer()
  r:HandleSlash("quiet", say)
  eq(said, { "Chat lines off: /snag still copies reports." })
  r:HandleSlash("quiet", say)
  eq(said[2], "Chat lines on.")
  r:HandleSlash("clear", say)
  eq(said[3], "Saved reports cleared.")
end)

-- The spec reports bugs in Snag like any other: an internal failure goes to the game's error
-- handler once (Snag's own handler then saves it as a Snag report), besides the one chat line.
test("snag: an internal error goes to the error handler once", function()
  local r, env = start({ env = { combatThrows = true } })
  pcall(r.Capture, r, OWN, "")
  pcall(r.Capture, r, "Interface/AddOns/Drink/B.lua:1: second", "")
  eq(#env.prevCalls, 1)
  truthy(tostring(env.prevCalls[1][1]):find("frame API missing", 1, true), "the internal error")
end)

-- Player reports: made by hand, with a note and the addon's own context string.
test("snag: a player report carries the note and the context", function()
  local r, env, st = start()
  r:SetContext("Drink", function() return "summary\nline" end)
  local report = r:Report("Drink", "herbs under Container")
  eq(field(report, "message"), "[PLAYER_REPORT] AddOn 'Drink': herbs under Container")
  eq(stackOf(report), "summary\nline")
  eq(field(report, "count"), "1")
  acceptedOK(report, "Drink")
  eq(#env.copies, 1)
  eq(env.copies[1].text, report)
  eq(st.recent[1], report)
end)

test("snag: a player report's note is trimmed, flattened and capped", function()
  local r, env, st = start()
  eq(field(r:Report("Drink", "  a\nb\r\nc  "), "message"), "[PLAYER_REPORT] AddOn 'Drink': a b c")
  local long = r:Report("Drink", string.rep("x", 400))
  eq(field(long, "message"), "[PLAYER_REPORT] AddOn 'Drink': " .. string.rep("x", 300))
  local r2, env2, st2 = start()
  eq(r2:Report("Drink", "   "), nil)
  eq(#env2.copies, 0)
  eq(#st2.recent, 0)
end)

test("snag: a broken context still makes the report", function()
  local r = start()
  r:SetContext("Drink", function() error("boom") end)
  eq(stackOf(r:Report("Drink", "one")), "")
  r:SetContext("Drink", function() return 42 end)
  eq(stackOf(r:Report("Drink", "two")), "")
  r:SetContext("Drink", function() return string.rep("y", 5000) end)
  eq(#stackOf(r:Report("Drink", "three")), 4000)
  r:SetContext("Drink", nil)
  eq(stackOf(r:Report("Drink", "four")), "")
end)

test("snag: player reports take their own slots", function()
  local r, env, st = start()
  r:Report("Drink", "herbs 1234 wrong")
  r:Report("Drink", "herbs 5678 wrong")
  eq(#st.recent, 2)
  for i = 3, 51 do r:Report("Drink", "note " .. letters(i)) end
  eq(#st.recent, 50)
  eq(field(st.recent[1], "message"), "[PLAYER_REPORT] AddOn 'Drink': note " .. letters(51))
  eq(field(st.recent[50], "message"), "[PLAYER_REPORT] AddOn 'Drink': herbs 5678 wrong")
  r:Capture(OWN, "")
  eq(#st.recent, 50)
  truthy(field(st.recent[1], "message"):find("attempt to index", 1, true), "the error is newest")
  eq(field(st.recent[2], "message"), "[PLAYER_REPORT] AddOn 'Drink': note " .. letters(51))
end)

test("snag: a player report prints no chat line", function()
  local r, env = start()
  r:Report("Drink", "something")
  eq(announced(env), {})
  eq(r.lines, 0)
end)

test("snag: reporting for an addon that doesn't use Snag", function()
  local r, env, st = start()
  eq(r:Report("Other", "x"), nil)
  eq(env.printed, { TAG .. " Other doesn't use Snag." })
  eq(#env.copies, 0)
  eq(#st.recent, 0)
  truthy(r:Report("Snag", "x"), "Snag itself is allowed")
end)

test("snag: player reports are scrubbed", function()
  local r = start()
  r:SetContext("Drink", function() return "ctx for Rénhild" end)
  local report = r:Report("Drink", "Rénhild saw it")
  eq(field(report, "message"), "[PLAYER_REPORT] AddOn 'Drink': <player> saw it")
  eq(stackOf(report), "ctx for <player>")
end)

test("snag: dev player reports are marked", function()
  local r, env, st = start()
  st.dev = true
  eq(field(r:Report("Drink", "x"), "dev"), "1")
end)

test("snag: /snag report opens the note box for an addon", function()
  local r, env, st = start()
  local said, say = sayer()
  r:HandleSlash("report drink", say)
  eq(#env.asks, 1)
  eq(env.asks[1].chosen, "Drink")
  env.asks[1].onSubmit("Drink", "x")
  eq(#st.recent, 1)
  truthy(field(st.recent[1], "message"):find("[PLAYER_REPORT]", 1, true))
  r:HandleSlash("report", say)
  eq(#env.asks, 2)
  eq(env.asks[2].chosen, nil)
  eq(env.asks[2].folders, r.folders)
  r:HandleSlash("report nope", say)
  eq(#env.asks, 2)
  eq(env.printed[#env.printed], TAG .. " nope doesn't use Snag.")
end)

test("snag: the box after Make report clears only that report", function()
  local r, env, st = start()
  r:Capture("Interface/AddOns/Drink/A.lua:1: a", "")
  r:Capture("Interface/AddOns/Drink/B.lua:1: b", "")
  eq(#st.recent, 2)
  local report = r:Report("Drink", "mine")
  eq(#st.recent, 3)
  env.copies[#env.copies].onClear()
  eq(#st.recent, 2)
  for _, saved in ipairs(st.recent) do truthy(saved ~= report, "the player report is gone") end
  eq(env.copyHides, 1)
  eq(env.printed[#env.printed], TAG .. " Report cleared.")
  -- Clear from /snag still clears everything.
  r:HandleSlash("", function() end)
  env.copies[#env.copies].onClear()
  eq(#st.recent, 0)
end)

test("snag: the note box goes when combat starts", function()
  local r, env = start()
  env.fire("PLAYER_REGEN_DISABLED")
  eq(env.noteHides, 1)
  eq(env.copyHides, 1)
end)

test("snag: a context string that is secret means no context", function()
  local r, env = start()
  r:SetContext("Drink", function() return "SECRET" end)
  env.issecret = function(v) return v == "SECRET" end
  eq(stackOf(r:Report("Drink", "one")), "")
end)

test("snag: the note is capped at 300 characters, not bytes", function()
  local r = start()
  local cyr = string.rep("\208\182", 400) -- 400 x U+0436
  local msg = field(r:Report("Drink", cyr), "message")
  local prefix = "[PLAYER_REPORT] AddOn 'Drink': "
  eq(msg, prefix .. string.rep("\208\182", 300))
  local short = field(r:Report("Drink", string.rep("\208\182", 250)), "message")
  eq(short, prefix .. string.rep("\208\182", 250))
end)

test("snag: SetContext finds the folder without regard to case", function()
  local r = start()
  r:SetContext("drink", function() return "ctx" end)
  eq(stackOf(r:Report("Drink", "x")), "ctx")
  r:SetContext("DRINK", nil)
  eq(stackOf(r:Report("Drink", "y")), "")
end)

local DAY = 24 * 3600
local function helper(o) local h = { app = "0.1.0", seen = 1764650000, sending = true } for k, v in pairs(o or {}) do h[k] = v end return h end

test("snag: companion is on when fresh and sending", function()
  local r = start({ env = { helper = helper() } })
  eq(r:companion(), "on")
end)

test("snag: a repeating error with 50 saved reports does not re-decode them all", function()
  local r, env, st, ns = start()
  for i = 1, 50 do r:Capture("Interface/AddOns/Drink/X.lua:1: boom" .. letters(i), "") end
  eq(#st.recent, 50)
  local calls, real = 0, ns.Core.reportGroup
  ns.Core.reportGroup = function(s) calls = calls + 1 return real(s) end
  for _ = 1, 10 do
    env.clock = env.clock + 1
    for _ = 1, 5 do r:Capture("Interface/AddOns/Drink/X.lua:1: boom" .. letters(50), "") end
  end
  ns.Core.reportGroup = real
  truthy(calls <= 15, "reportGroup calls: " .. calls)
end)

test("snag: companion states", function()
  eq(start():companion(), nil)
  eq(start({ env = { helper = helper({ sending = false }) } }):companion(), "off")
  eq(start({ env = { helper = helper({ seen = 1764650000 - DAY }) } }):companion(), "on")
  eq(start({ env = { helper = helper({ seen = 1764650000 - DAY - 1 }) } }):companion(), "stale")
  eq(start({ env = { helper = helper({ seen = 1764650000 + DAY }) } }):companion(), "on", "clock moved back")
  eq(start({ env = { helper = helper({ seen = 1764650000 + DAY + 1 }) } }):companion(), "stale", "far future")
  eq(start({ env = { helper = helper({ seen = 0 / 0 }) } }):companion(), nil, "NaN")
end)

test("snag: a malformed companion global counts as absent", function()
  for _, bad in ipairs({ "yes", helper({ seen = "1764650000" }), helper({ sending = "true" }), (function() local h = helper(); h.sending = nil; return h end)() }) do
    local r = start({ env = { helper = bad } })
    eq(r:companion(), nil)
  end
end)

test("snag: an env without companion counts as absent", function()
  local r, env = start()
  env.companion = nil
  eq(r:companion(), nil)
end)

local function COMPANION_LINE(folder) return TAG .. " " .. folder .. " hit an error. Snag Companion sends it after you log out or /reload." end

test("snag: companion mode changes the chat line", function()
  local _, env = start({ env = { helper = helper() } })
  env.handler(OWN)
  eq(env.printed, { COMPANION_LINE("Drink") })
end)

test("snag: a stale or non-sending companion keeps today's line", function()
  for _, h in ipairs({ helper({ sending = false }), helper({ seen = 1764650000 - 4 * DAY }) }) do
    local _, env = start({ env = { helper = h } })
    env.handler(OWN)
    eq(env.printed, { LINE("Drink") })
  end
end)

test("snag: lines wait for login and use the helper loaded by then", function()
  local r, env = start({ env = { loggedIn = false } })
  env.handler(OWN)
  eq(env.printed, {})
  env.loggedIn = true
  env.helper = helper()
  r:OnLogin()
  eq(env.printed, { COMPANION_LINE("Drink") })
end)

test("snag: quiet and the 3-line limit hold in companion mode", function()
  local r, env, st = start({ env = { helper = helper() } })
  for _, s in ipairs({ "a", "b", "c", "d" }) do r:Capture("Interface/AddOns/Drink/X.lua:1: boom" .. s, "") end
  eq(#env.printed, 3)
  st.quiet = true
  r:Capture("Interface/AddOns/Drink/Y.lua:1: other", "")
  eq(#env.printed, 3)
end)

local TIP = "Tip: Snag Companion can send your reports for you.\nGet it at bugs.chrissiena.com/app"
local HELP_TIP = "Snag Companion, a free Windows app, sends your reports for you: bugs.chrissiena.com/app"

-- What /snag help says, a line each.
local function helpLines(r)
  local out = {}
  r:HandleSlash("help", function(line) out[#out + 1] = line end)
  return out
end

test("snag: the copy box tells of the app once a session", function()
  local r, env = start({ state = { recent = { "!Snag:1:a:1", "!Snag:1:b:2" } } })
  local say = function() end
  r:HandleSlash("", say)
  eq(env.copies[1].tip, TIP)
  eq(env.copies[1].hint, "Press Ctrl+C, then paste them all at bugs.chrissiena.com", "the hint stays what to do")
  r:HandleSlash("", say)
  eq(env.copies[2].tip, nil)
  eq(r:report("Drink", "It broke") ~= nil, true)
  eq(env.copies[3].tip, nil)
end)

test("snag: a report made by hand can bring the tip too", function()
  local r, env = start()
  r:report("Drink", "It broke")
  eq(env.copies[1].tip, TIP)
end)

test("snag: no reports, no tip, and it is kept for when there are", function()
  local state = { recent = {} }
  local r, env = start({ state = state })
  r:HandleSlash("", function() end)
  eq(#env.copies, 0)
  state.recent[1] = "!Snag:1:a:1"
  r:HandleSlash("", function() end)
  eq(env.copies[1].tip, TIP)
end)

test("snag: a player who has the app, or can't run it, gets no tip", function()
  for name, extra in pairs({
    on = { helper = helper() },
    off = { helper = helper({ sending = false }) },
    stale = { helper = helper({ seen = 1764650000 - 9 * DAY }) },
    mac = { mac = true },
  }) do
    local r, env = start({ env = extra, state = { recent = { "!Snag:1:a:1" } } })
    r:HandleSlash("", function() end)
    eq(env.copies[1].tip, nil, name)
    for _, line in ipairs(helpLines(r)) do eq(line:find("bugs.chrissiena.com/app", 1, true), nil, name) end
  end
end)

test("snag: help has one line about the app, each time", function()
  local r = start()
  for _ = 1, 2 do
    local lines = helpLines(r)
    eq(#lines, 2)
    eq(lines[2], HELP_TIP)
  end
end)

test("snag: an error's chat line never tells of the app", function()
  local r, env = start()
  env.handler(OWN)
  eq(env.printed, { LINE("Drink") })
end)

test("snag: a player report in companion mode says it will be sent", function()
  local r, env = start({ env = { helper = helper() } })
  r:Report("Drink", "looks wrong")
  eq(env.copies[#env.copies].hint, "Saved. Snag Companion sends it after you log out or /reload.")
end)

test("snag: addons and help show Snag Companion's status", function()
  local cases = {
    { helper(), "Snag Companion 0.1.0: on" },
    { helper({ sending = false }), "Snag Companion 0.1.0: sending is off" },
    { helper({ seen = 1764650000 - 4 * DAY }), "Snag Companion: not running (last seen at " .. (1764650000 - 4 * DAY) .. ")" },
  }
  for _, c in ipairs(cases) do
    for _, cmd in ipairs({ "addons", "help" }) do
      local r = start({ env = { helper = c[1] } })
      local said, say = sayer()
      r:HandleSlash(cmd, say)
      eq(said[#said], c[2], cmd)
    end
  end
end)

test("snag: status lines without an app version or a date", function()
  local cases = {
    { helper({ app = false }), nil, "Snag Companion: on" },
    { helper({ app = false, sending = false }), nil, "Snag Companion: sending is off" },
    { helper({ seen = 1764650000 - 4 * DAY }), function() return nil end, "Snag Companion: not running" },
  }
  for _, c in ipairs(cases) do
    local r = start({ env = { helper = c[1] } })
    if c[2] then r.env.date = c[2] end
    eq(r:companionStatus(), c[3])
  end
end)

test("snag: no status line without Snag Companion", function()
  local r = start()
  local said, say = sayer()
  r:HandleSlash("addons", say)
  eq(#said, 1)
  said, say = sayer()
  r:HandleSlash("help", say)
  for _, line in ipairs(said) do eq(line:find("^Snag Companion[ :]") and line:find(": on", 1, true), nil) end
end)

local NOT_RUNNING = TAG .. " Snag Companion isn't running, so error reports and addon updates are waiting. Start it from the Start menu."

test("snag: login says when the app hasn't run for a day, once a day", function()
  local r, env, st = start({ env = { helper = helper({ seen = 1764650000 - DAY - 1 }) } })
  r:OnLogin()
  eq(env.printed, { NOT_RUNNING })
  -- A /reload or another character later that day.
  env.clock = env.clock + DAY - 1
  r:OnLogin()
  eq(#env.printed, 1)
  local r2, env2 = start({ state = st, env = { helper = helper({ seen = 1764650000 - 5 * DAY }), clock = 1764650000 + DAY } })
  r2:OnLogin()
  eq(env2.printed, { NOT_RUNNING }, "the next day, from the saved time")
end)

test("snag: nothing about the app at login while it runs, isn't installed or /snag quiet is on", function()
  local old = helper({ seen = 1764650000 - 2 * DAY })
  for _, o in ipairs({
    { env = { helper = helper() } },
    { env = { helper = helper({ sending = false }) } },
    { env = {} },
    { env = { helper = "yes" } },
    { env = { helper = old }, state = { dev = false, quiet = true, recent = {} } },
  }) do
    local r, env, st = start(o)
    r:OnLogin()
    eq(env.printed, {})
    eq(st.appLine, nil, "said nothing, so nothing is kept")
  end
end)

test("snag: with sending off, only addon updates wait", function()
  local r, env = start({ env = { helper = helper({ seen = 1764650000 - 2 * DAY, sending = false }) } })
  r:OnLogin()
  eq(env.printed, { TAG .. " Snag Companion isn't running, so addon updates are waiting. Start it from the Start menu." })
end)

test("snag: a login in combat says it after the fight", function()
  local r, env = start({ env = { helper = helper({ seen = 1764650000 - 2 * DAY }), combat = true } })
  r:OnLogin()
  eq(env.printed, {})
  env.combat = false; env.fire("PLAYER_REGEN_ENABLED")
  eq(env.printed, { NOT_RUNNING })
  env.fire("PLAYER_REGEN_ENABLED")
  eq(#env.printed, 1)
end)

test("snag: a fight before login, or an app that goes stale mid-session, says nothing", function()
  local r, env = start({ env = { helper = helper({ seen = 1764650000 - 2 * DAY }), loggedIn = false } })
  env.fire("PLAYER_REGEN_ENABLED")
  eq(env.printed, {})
  local r2, env2 = start({ env = { helper = helper() } })
  r2:OnLogin()
  env2.clock = env2.clock + 2 * DAY
  env2.fire("PLAYER_REGEN_ENABLED")
  eq(env2.printed, {})
end)

test("snag: a saved time that is junk or in the future doesn't silence the line", function()
  for _, bad in ipairs({ "soon", 0 / 0, 1764650000 + 9 * DAY }) do
    local r, env, st = start({ state = { dev = false, quiet = false, recent = {}, appLine = bad }, env = { helper = helper({ seen = 1764650000 - 2 * DAY }) } })
    r:OnLogin()
    eq(env.printed, { NOT_RUNNING })
    eq(st.appLine, 1764650000)
  end
end)

test("snag: the line doesn't use up the error lines", function()
  local r, env = start({ env = { helper = helper({ seen = 1764650000 - 2 * DAY }) } })
  r:OnLogin()
  for _, x in ipairs({ "a", "b", "c", "d" }) do r:Capture("Interface/AddOns/Drink/A.lua:1: e" .. x, "") end
  eq(#env.printed, 4)
end)

-- WoW: Forever characters have a surname, which UnitName gives as its second value.
test("snag: a Forever surname is scrubbed, with the name and alone", function()
  local _, env, st = start({ env = { player = "Bram", surname = "Oakfield" } })
  env.handler("Interface/AddOns/Drink/A.lua:1: Bram Oakfield, Oakfield, Bram")
  eq(field(st.recent[1], "message"), "Interface/AddOns/Drink/A.lua:1: <player>, <player>, <player>")
end)

test("snag: a name run together with its realm is scrubbed", function()
  local _, env, st = start({ env = { player = "Bram" } })
  env.handler("Interface/AddOns/Drink/A.lua:1: no key BramAzjolNerub")
  eq(field(st.recent[1], "message"), "Interface/AddOns/Drink/A.lua:1: no key <player><realm>")
end)

test("snag: a realm run together with the name is scrubbed", function()
  local _, env, st = start({ env = { player = "Bram" } })
  env.handler("Interface/AddOns/Drink/A.lua:1: no key AzjolNerubBram")
  eq(field(st.recent[1], "message"), "Interface/AddOns/Drink/A.lua:1: no key <realm><player>")
end)

test("snag: a name run together with its surname is scrubbed", function()
  local _, env, st = start({ env = { player = "Bram", surname = "Oakfield" } })
  env.handler("Interface/AddOns/Drink/A.lua:1: BramOakfield, BramOakfieldAzjolNerub")
  eq(field(st.recent[1], "message"), "Interface/AddOns/Drink/A.lua:1: <player>, <player><realm>")
end)

-- n different bugs in Drink, saved oldest first.
local function raise(env, n)
  for i = 1, n do env.handler("Interface/AddOns/Drink/F" .. string.char(64 + i) .. ".lua:1: boom") end
end

test("snag: Clear in the copy box keeps the saved reports it didn't show", function()
  local r, env, st = start()
  raise(env, 7)
  local older = { st.recent[6], st.recent[7] }
  r:HandleSlash("show", function() end)
  env.copies[1].onClear()
  eq(st.recent, older)
  eq(env.copyHides, 1)
  eq(env.printed[#env.printed], TAG .. " Reports cleared. 2 more are saved: type /snag to copy them.")
  r:HandleSlash("show", function() end)
  eq(env.copies[2].text, table.concat(older, "\n"))
end)

test("snag: Clear keeps an error that arrived while the box was open", function()
  local r, env, st = start()
  raise(env, 1)
  r:HandleSlash("show", function() end)
  env.handler("Interface/AddOns/Drink/New.lua:1: later")
  env.copies[1].onClear()
  eq(#st.recent, 1)
  eq(field(st.recent[1], "message"), "Interface/AddOns/Drink/New.lua:1: later")
  eq(env.printed[#env.printed], TAG .. " Reports cleared. 1 more is saved: type /snag to copy it.")
end)

test("snag: Clear counts only real reports as still saved", function()
  local r, env, st = start({ state = { dev = false, quiet = false, recent = { false } } })
  raise(env, 1)
  r:HandleSlash("show", function() end)
  env.copies[1].onClear()
  eq(env.printed[#env.printed], TAG .. " Saved reports cleared.")
end)

test("snag: Clear removes a shown report that repeated while the box was open", function()
  local r, env, st = start()
  raise(env, 1)
  r:HandleSlash("show", function() end)
  env.clock = env.clock + 5
  raise(env, 1)
  truthy(st.recent[1] ~= env.copies[1].text, "the saved report was updated")
  env.copies[1].onClear()
  eq(#st.recent, 0)
end)

test("snag: Clear keeps a player report with the same note as a shown one", function()
  local r, env, st = start()
  r:Report("Drink", "same")
  r:HandleSlash("show", function() end)
  local clear = env.copies[#env.copies].onClear
  env.clock = env.clock + 5
  local second = r:Report("Drink", "same")
  clear()
  eq(st.recent, { second })
end)

test("snag: a real error stays real when it repeats in dev mode", function()
  local _, env, st = start()
  env.handler(OWN)
  st.dev = true
  env.clock = env.clock + 5
  env.handler(OWN)
  eq(field(st.recent[1], "count"), "2")
  eq(field(st.recent[1], "dev"), "0")
end)

test("snag: a test error stays a test, at its own time, when dev mode goes off", function()
  local r, env, st = start({ state = { dev = true, quiet = false, recent = {} } })
  env.handler(OWN)
  env.handler(OWN) -- same second: its count waits for the next refresh
  st.dev = false
  env.clock = env.clock + 600
  local report = shown(r, env)
  eq(field(report, "count"), "2")
  eq(field(report, "dev"), "1")
  eq(field(report, "time"), "1764650000")
end)

test("snag: a test error that happens for real becomes a real one", function()
  local _, env, st = start({ state = { dev = true, quiet = false, recent = {} } })
  env.handler(OWN)
  st.dev = false
  env.clock = env.clock + 5
  env.handler(OWN)
  eq(field(st.recent[1], "dev"), "0")
end)

test("snag: a version the site refuses is sent as one it takes, and listed as it is", function()
  local r, env, st = start({ env = { addonList = { { folder = "Drink", version = "@project-version@" } } } })
  env.handler(OWN)
  eq(field(st.recent[1], "version"), "0")
  eq(field(r:Report("Drink", "x"), "version"), "0")
  local said, say = sayer()
  r:HandleSlash("addons", say)
  eq(said[1], "Snag, reporting for 1 addon: Drink @project-version@")
end)

-- BugGrabber v11 is only polled: what came in since the last poll must not be missed.
test("snag: /snag shows a BugGrabber error from before the next poll", function()
  local bg = fakeBugGrabber()
  local r, env = start({ env = { bg = bg } })
  bg:grab(OWN, "")
  r:HandleSlash("show", function() end)
  eq(#env.copies, 1)
  eq(field(env.copies[1].text, "message"), OWN)
end)

test("snag: a BugGrabber that can't be read doesn't stop /snag", function()
  local bg = fakeBugGrabber()
  local r, env = start({ env = { bg = bg } })
  r:Capture(OWN, "")
  bg.db = setmetatable({}, { __index = function() error("broken db") end })
  bg.db[1] = setmetatable({}, { __index = function() error("broken entry") end })
  r:HandleSlash("show", function() end)
  eq(#env.copies, 1)
end)

test("snag: logout saves a BugGrabber error from before the next poll", function()
  local bg = fakeBugGrabber()
  local _, env, st = start({ env = { bg = bg } })
  bg:grab(OWN, "")
  env.fire("PLAYER_LOGOUT")
  eq(#st.recent, 1)
end)

test("snag: a long stack with the addon's own line past the cut is still accepted", function()
  local other = "[string \"@Interface/AddOns/Other/Thing.lua\"]:12: in function 'f'\n"
  local own = "[string \"@Interface/AddOns/Drink/Logic.lua\"]:9: in function 'g'"
  local _, env, st = start({ env = { stack = other:rep(80) .. own } })
  env.handler("bad argument #1 to 'pairs'")
  acceptedOK(st.recent[1])
  local stack = stackOf(st.recent[1])
  truthy(#stack <= 4000, "within the site's limit")
  truthy(stack:sub(1, #other) == other, "the top of the stack is kept")
  truthy(stack:sub(-#own) == own, "the addon's own line is kept")
end)

test("snag: the app line waiting for combat to end stays quiet after /snag quiet", function()
  local r, env, st = start({ env = { helper = { app = "1", seen = 1, sending = true }, combat = true } })
  r:OnLogin()
  st.quiet = true
  env.combat = false
  env.fire("PLAYER_REGEN_ENABLED")
  eq(env.printed, {})
end)
