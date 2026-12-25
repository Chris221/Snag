-- Init.lua and the real env, against stubbed WoW globals: SnagDB, start at Snag's own ADDON_LOADED,
-- discovery from TOC metadata, the slash command, and frames hiding in combat.
local bit = dofile("tests/bit_shim.lua")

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

-- Installed addons and their TOC metadata, in load-list order.
local ADDONS = {
  { "Drink", { ["X-Snag"] = "1", Version = "1.2.0" } },
  { "ZeldaLoot_Classic", { ["X-Snag"] = " 1 ", Version = "2.4.0" } },
  { "Other", { ["X-Snag"] = "true", Version = "9" } },
  { "Plain", { Version = "1" } },
  { "Snag", { ["X-Snag"] = "1" } }, -- no Version: reports say "0"
}

-- Runs fn(world) with WoW's globals stubbed and Snag's three files loaded, then restores _G.
local function withGame(fn, o)
  o = o or {}
  local world = { frames = {}, chat = {}, printed = {}, setHandler = 0 }
  local function stub(kind, parent)
    local f = { kind = kind, parent = parent, shown = false, focus = false, scripts = {}, events = {} }
    function f:Show() self.shown = true end
    function f:Hide()
      self.shown = false
      if self.scripts.OnHide then self.scripts.OnHide(self) end
    end
    function f:IsShown() return self.shown end
    function f:SetScript(name, fn2) self.scripts[name] = fn2 end
    function f:RegisterEvent(e) self.events[e] = true end
    function f:UnregisterEvent(e) self.events[e] = nil end
    function f:SetFocus() self.focus = true end
    function f:ClearFocus() self.focus = false end
    function f:SetText(t) self.textValue = t end
    function f:GetText() return self.textValue or "" end
    function f:CreateFontString() return stub("FontString", self) end
    world.frames[#world.frames + 1] = f
    return setmetatable(f, { __index = function() return function() end end })
  end
  local function meta(folder, key)
    for _, a in ipairs(world.addons) do if a[1] == folder then return a[2][key] end end
  end
  world.addons = o.addons or ADDONS
  local G = {
    geterrorhandler = function() return function() end end,
    seterrorhandler = function(h) world.handler = h; world.setHandler = world.setHandler + 1 end,
    debugstack = function() return "" end,
    bit = bit, print = function(m) world.printed[#world.printed + 1] = m end,
    InCombatLockdown = function() return world.combat end,
    IsLoggedIn = function() return world.loggedIn ~= false end,
    IsControlKeyDown = function() return world.ctrl end, IsMetaKeyDown = false,
    BugGrabber = false, EventRegistry = false, issecretvalue = false,
    UnitName = function() return "Bob" end,
    GetRealmName = function() return "Stormrage" end, GetNormalizedRealmName = function() return "Stormrage" end,
    C_AddOns = {
      GetNumAddOns = function() return #world.addons end,
      GetAddOnInfo = function(i) return world.addons[i][1] end,
      GetAddOnMetadata = meta,
      IsAddOnLoaded = function(folder) return not (world.notLoaded and world.notLoaded[folder]) end,
    },
    GetAddOnMetadata = false, GetNumAddOns = false, GetAddOnInfo = false, IsAddOnLoaded = false,
    GetBuildInfo = function() return "12.0.7", "65000", "x", 120107 end,
    WOW_PROJECT_ID = 1, GetLocale = function() return "enUS" end, time = function() return 1764650000 end,
    date = function(fmt, t) return fmt == "%Y-%m-%d %H:%M" and t == 1764650000 and "2025-12-02 04:33" or "?" end,
    C_Timer = { NewTicker = function() end },
    CreateFrame = function(kind, name, parent) local f = stub(kind, parent); f.name = name; return f end,
    UIParent = {}, BackdropTemplateMixin = false, ChatFontNormal = {},
    DEFAULT_CHAT_FRAME = { AddMessage = function(_, m) world.chat[#world.chat + 1] = m end },
    SlashCmdList = {}, UISpecialFrames = {}, SLASH_SNAG1 = false, SnagDB = o.SnagDB or false, SnagAPI = false,
  }
  for k, v in pairs(o.globals or {}) do G[k] = v end
  local saved = {}
  for k, v in pairs(G) do saved[k] = _G[k]; if v == false then _G[k] = nil else _G[k] = v end end
  local ok, err = pcall(function()
    local ns = {}
    load_addon(ns, "Snag/Core.lua")
    load_addon(ns, "Snag/Snag.lua")
    load_addon(ns, "Snag/Init.lua")
    world.ns = ns
    for _, f in ipairs(world.frames) do if f.events.ADDON_LOADED then world.init = f end end
    function world.fire(event, ...)
      for _, f in ipairs(world.frames) do
        if f.events[event] and f.scripts.OnEvent then f.scripts.OnEvent(f, event, ...) end
      end
    end
    fn(world)
  end)
  for k in pairs(G) do _G[k] = saved[k] end
  if not ok then error(err, 0) end
end

test("init: SnagDB defaults, and an existing SnagDB keeps its values", function()
  withGame(function(w)
    w.fire("ADDON_LOADED", "Snag")
    eq(SnagDB.dev, false); eq(SnagDB.quiet, false); eq(SnagDB.recent, {})
  end)
  withGame(function(w)
    w.fire("ADDON_LOADED", "Snag")
    eq(SnagDB.dev, true); eq(SnagDB.quiet, true); eq(SnagDB.recent, { "x" })
  end, { SnagDB = { dev = true, quiet = true, recent = { "x" } } })
end)

test("init: starts at Snag's own ADDON_LOADED, before PLAYER_LOGIN; other addons' loads do nothing", function()
  withGame(function(w)
    truthy(w.init, "Init registered ADDON_LOADED at load")
    w.fire("ADDON_LOADED", "Drink")
    eq(w.setHandler, 0)
    eq(SnagDB, nil)
    w.fire("ADDON_LOADED", "Snag")
    eq(w.setHandler, 1)
    truthy(w.ns.reporter, "reporter started")
    w.fire("ADDON_LOADED", "Drink")
    eq(w.setHandler, 1)
  end)
end)

test("init: only addons whose X-Snag trims to 1 take part, with their TOC versions", function()
  withGame(function(w)
    w.fire("ADDON_LOADED", "Snag")
    eq(w.ns.reporter.folders, { "Drink", "ZeldaLoot_Classic", "Snag" })
    eq(w.ns.reporter.versions, { Drink = "1.2.0", ZeldaLoot_Classic = "2.4.0", Snag = "0" })
    w.handler("Interface/AddOns/Other/O.lua:1: x")
    w.handler("Interface/AddOns/ZeldaLoot_Classic/Z.lua:1: x")
    eq(#SnagDB.recent, 1)
    eq(field(SnagDB.recent[1], "version"), "2.4.0")
  end)
end)

test("init: /snag addons reads loaded state from the game", function()
  withGame(function(w)
    w.notLoaded = { ZeldaLoot_Classic = true }
    w.fire("ADDON_LOADED", "Snag")
    SlashCmdList.SNAG("addons")
    eq(w.chat[#w.chat], "|cffff7a3c[Snag]|r Snag, reporting for 2 addons: Drink 1.2.0, ZeldaLoot_Classic 2.4.0 (not loaded)")
  end)
end)

test("init: PLAYER_LOGIN reads the addon list again", function()
  withGame(function(w)
    w.fire("ADDON_LOADED", "Snag")
    w.addons[#w.addons + 1] = { "Late", { ["X-Snag"] = "1", Version = "3" } }
    w.fire("PLAYER_LOGIN")
    eq(w.ns.reporter.versions.Late, "3")
  end, { addons = { { "Drink", { ["X-Snag"] = "1", Version = "1.2.0" } } } })
end)

test("init: PLAYER_LOGIN calls OnLogin", function()
  withGame(function(w)
    w.fire("ADDON_LOADED", "Snag")
    local calls = 0
    w.ns.reporter.OnLogin = function() calls = calls + 1 end
    w.fire("PLAYER_LOGIN")
    eq(calls, 1)
  end)
end)

test("init: /snag replies in chat with the [Snag] prefix", function()
  withGame(function(w)
    w.fire("ADDON_LOADED", "Snag")
    eq(SLASH_SNAG1, "/snag")
    SlashCmdList.SNAG("")
    eq(w.chat, { "|cffff7a3c[Snag]|r No errors captured." })
  end)
end)

test("init: the chat line prints, and the copy box hides and lets go of the keyboard in combat", function()
  withGame(function(w)
    w.fire("ADDON_LOADED", "Snag")
    w.handler("Interface/AddOns/Drink/Logic.lua:88: x")
    eq(w.printed, { "|cffff7a3c[Snag]|r Drink hit an error. Type /snag to copy the report." })
    SlashCmdList.SNAG("")
    local copy
    for _, f in ipairs(w.frames) do if rawget(f, "box") then copy = f end end
    truthy(copy and copy.shown and copy.box.focus, "copy box open and focused")
    w.combat = true
    w.fire("PLAYER_REGEN_DISABLED")
    eq(copy.shown, false)
    eq(copy.box.focus, false)
  end)
end)

test("init: Ctrl+C in the copy box points at Clear; Clear empties the reports and closes the box", function()
  withGame(function(w)
    w.fire("ADDON_LOADED", "Snag")
    w.handler("Interface/AddOns/Drink/Logic.lua:88: x")
    SlashCmdList.SNAG("")
    local copy
    for _, f in ipairs(w.frames) do if rawget(f, "box") then copy = f end end
    eq(copy.hint.textValue, "Press Ctrl+C, then paste it at bugs.chrissiena.com")
    copy.box.scripts.OnKeyDown(copy.box, "C") -- a plain C is not a copy
    eq(copy.hint.textValue, "Press Ctrl+C, then paste it at bugs.chrissiena.com")
    w.ctrl = true
    copy.box.scripts.OnKeyDown(copy.box, "C")
    eq(copy.hint.textValue, "Copied. Paste at bugs.chrissiena.com, then click Clear.")
    local clear = rawget(copy, "clear")
    truthy(clear and clear.scripts.OnClick, "the copy box has a Clear button")
    clear.scripts.OnClick(clear)
    eq(SnagDB.recent, {})
    eq(copy.shown, false)
    eq(w.printed[#w.printed], "|cffff7a3c[Snag]|r Saved reports cleared.")
    -- Opening the box again starts from the first hint.
    w.handler("Interface/AddOns/Drink/Logic.lua:90: y")
    SlashCmdList.SNAG("")
    eq(copy.hint.textValue, "Press Ctrl+C, then paste it at bugs.chrissiena.com")
  end)
end)

test("init: the copy box shows the tip about the app the first time only, and none on a Mac", function()
  for _, mac in ipairs({ false, true }) do
    withGame(function(w)
      local old = rawget(_G, "IsMacClient")
      rawset(_G, "IsMacClient", function() return mac end)
      w.fire("ADDON_LOADED", "Snag")
      w.handler("Interface/AddOns/Drink/Logic.lua:88: x")
      SlashCmdList.SNAG("")
      local copy
      for _, f in ipairs(w.frames) do if rawget(f, "box") then copy = f end end
      local first = copy.tip.textValue
      SlashCmdList.SNAG("")
      rawset(_G, "IsMacClient", old)
      eq(first ~= "", not mac)
      eq(copy.tip.textValue, "")
    end)
  end
end)

test("init: Details shows the reports as colored text and Report goes back to the copy box", function()
  withGame(function(w)
    w.fire("ADDON_LOADED", "Snag")
    w.handler("Interface/AddOns/Drink/Logic.lua:88: x")
    SlashCmdList.SNAG("")
    local copy
    for _, f in ipairs(w.frames) do if rawget(f, "box") then copy = f end end
    local button = rawget(copy, "detailsButton")
    truthy(button and button.shown ~= false and button.scripts.OnClick, "the copy box has a Details button")
    eq(button.textValue, "Details")
    button.scripts.OnClick(button)
    truthy(copy.detailsText.textValue:find("|cffffd100Drink|r", 1, true), "the readable text is in the details view")
    truthy(copy.detailsText.textValue:find("Drink/Logic.lua:88: x", 1, true))
    truthy(copy.detailsText.textValue:find("· 2025-12-02 04:33|r", 1, true), "the time is on the player's clock")
    eq(copy.detailsScroll.shown, true)
    eq(copy.scroll.shown, false)
    eq(copy.box.focus, false)
    eq(button.textValue, "Report")
    eq(copy.hint.textValue, "What went wrong. Click Report to copy it.")
    button.scripts.OnClick(button)
    eq(copy.scroll.shown, true)
    eq(copy.detailsScroll.shown, false)
    eq(copy.box.focus, true)
    eq(button.textValue, "Details")
    eq(copy.hint.textValue, "Press Ctrl+C, then paste it at bugs.chrissiena.com")
    -- Opening the box again starts on the report.
    button.scripts.OnClick(button)
    SlashCmdList.SNAG("")
    eq(copy.scroll.shown, true)
    eq(button.textValue, "Details")
  end)
end)

-- Snag's name in the addon list is colored like Drink's and ZeldaLoot's, in the ember of its icon.
test("init: every TOC titles Snag in its color", function()
  for _, s in ipairs({ "", "_Mainline", "_Camelot", "_Mists", "_Cata", "_Wrath", "_TBC", "_Vanilla" }) do
    local f = assert(io.open("Snag/Snag" .. s .. ".toc", "rb"))
    local toc = f:read("*a"); f:close()
    eq(toc:match("\n## Title: ([^\r\n]+)"), "|cffff7a3cSnag|r", "Snag" .. s .. ".toc")
  end
end)

-- The BigWigs packager maps a TOC to a game by its suffix, and reads WoW Forever only from
-- _Camelot (a _Forever file would ship without Forever listed on CurseForge and Wago).
test("init: every TOC carries a suffix the packager reads", function()
  local function exists(p) local f = io.open(p, "rb"); if f then f:close() end; return f ~= nil end
  for _, s in ipairs({ "", "_Mainline", "_Camelot", "_Mists", "_Cata", "_Wrath", "_TBC", "_Vanilla" }) do
    truthy(exists("Snag/Snag" .. s .. ".toc"), "missing Snag/Snag" .. s .. ".toc")
  end
  truthy(not exists("Snag/Snag_Forever.toc"), "Snag_Forever.toc is not a packager suffix; use _Camelot")
end)

test("init: every TOC shows Snag's icon, and the icon ships in the addon folder", function()
  for _, s in ipairs({ "", "_Mainline", "_Camelot", "_Mists", "_Cata", "_Wrath", "_TBC", "_Vanilla" }) do
    local f = assert(io.open("Snag/Snag" .. s .. ".toc", "rb"))
    local toc = f:read("*a"); f:close()
    eq(toc:match("\n## IconTexture: ([^\r\n]+)"), "Interface\\AddOns\\Snag\\Media\\icon", "Snag" .. s .. ".toc")
  end
  local tga = io.open("Snag/Media/icon.tga", "rb")
  truthy(tga, "Snag/Media/icon.tga missing")
  tga:close()
end)

-- The packager uploads to the projects these name (CurseForge 1847560, Wago qKQgEENx, WoWInterface 27339).
test("init: every TOC names Snag's CurseForge, Wago and WoWInterface projects", function()
  for _, s in ipairs({ "", "_Mainline", "_Camelot", "_Mists", "_Cata", "_Wrath", "_TBC", "_Vanilla" }) do
    local f = assert(io.open("Snag/Snag" .. s .. ".toc", "rb"))
    local toc = f:read("*a"); f:close()
    eq(toc:match("\n## X%-Curse%-Project%-ID: ([^\r\n]+)"), "1847560", "Snag" .. s .. ".toc")
    eq(toc:match("\n## X%-Wago%-ID: ([^\r\n]+)"), "qKQgEENx", "Snag" .. s .. ".toc")
    eq(toc:match("\n## X%-WoWI%-ID: ([^\r\n]+)"), "27339", "Snag" .. s .. ".toc")
  end
end)

test("init: the note box makes a report", function()
  withGame(function(w)
    w.fire("ADDON_LOADED", "Snag")
    w.ns.reporter:openReport("Drink")
    local ask
    for _, f in ipairs(w.frames) do if rawget(f, "noteBox") then ask = f end end
    truthy(ask and ask.shown, "the note box is open")
    truthy(ask.noteBox and ask.make and ask.make.scripts.OnClick, "it has an edit box and a Make report button")
    eq(ask.make.textValue, "Make report")
    ask.noteBox:SetText("herbs missing")
    ask.make.scripts.OnClick(ask.make)
    eq(ask.shown, false)
    local copy
    for _, f in ipairs(w.frames) do if rawget(f, "box") then copy = f end end
    truthy(copy and copy.shown, "the copy box is open")
    eq(#SnagDB.recent, 1)
    eq(copy.report, SnagDB.recent[1])
    eq(copy.hint.textValue, "Press Ctrl+C, then paste it at bugs.chrissiena.com")
  end)
end)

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

test("init: SnagAPI reaches the reporter", function()
  withGame(function(w)
    eq(SnagAPI, nil)
    w.fire("ADDON_LOADED", "Snag")
    eq(SnagAPI.API, 1)
    SnagAPI.SetContext("Drink", function() return "gold=12\nzone=Elwynn" end)
    w.ns.reporter:Report("Drink", "x")
    eq(payloadOf(SnagDB.recent[1]):match("\n\n(.*)$"), "gold=12\nzone=Elwynn")
    SnagAPI.ReportProblem("Drink")
    local ask
    for _, f in ipairs(w.frames) do if rawget(f, "noteBox") then ask = f end end
    truthy(ask and ask.shown, "the note box is open")
  end)
end)

test("init: SnagAPI is harmless when Snag failed to start", function()
  withGame(function(w)
    w.fire("ADDON_LOADED", "Snag")
    w.ns.reporter = nil
    SnagAPI.SetContext("Drink", function() return "x" end)
    SnagAPI.ReportProblem("Drink")
    eq(#SnagDB.recent, 0)
  end)
end)

local function noteFrameOf(w)
  local ask
  for _, f in ipairs(w.frames) do if rawget(f, "noteBox") then ask = f end end
  return ask
end

test("init: the note box lets go of the keyboard and hides in combat", function()
  withGame(function(w)
    w.fire("ADDON_LOADED", "Snag")
    w.ns.reporter:openReport("Drink")
    local ask = noteFrameOf(w)
    truthy(ask.shown and ask.noteBox.focus, "open and focused")
    w.combat = true
    w.fire("PLAYER_REGEN_DISABLED")
    eq(ask.shown, false)
    eq(ask.noteBox.focus, false)
  end)
end)

test("init: SnagAPI reports a caught error through the reporter, and raises nothing", function()
  withGame(function(w)
    w.fire("ADDON_LOADED", "Snag")
    w.ns.reporter.env.askNote = function() error("box broke") end
    SnagAPI.ReportProblem("Drink")
    local seen
    for _, m in ipairs(w.chat) do if m:find("internal error", 1, true) and m:find("box broke", 1, true) then seen = true end end
    for _, m in ipairs(w.printed) do if m:find("internal error", 1, true) and m:find("box broke", 1, true) then seen = true end end
    truthy(seen, "an internal error line")
  end)
end)

test("init: ReportProblem as a button's click handler lets the player pick the addon", function()
  withGame(function(w)
    w.fire("ADDON_LOADED", "Snag")
    SnagAPI.ReportProblem({}, "LeftButton") -- OnClick passes the button first
    local ask = noteFrameOf(w)
    truthy(ask and ask.shown, "the note box is open")
    eq(ask.pick.shown, true)
    eq(w.ns.reporter.failed, false)
  end)
end)

test("init: the note box names the addon, and Escape closes it by its frame name", function()
  withGame(function(w)
    w.fire("ADDON_LOADED", "Snag")
    w.ns.reporter:openReport("Drink")
    local ask = noteFrameOf(w)
    eq(ask.addon.textValue, "Addon: Drink")
    eq(ask.addon.shown, true)
    eq(ask.pick.shown, false)
    local named = false
    for _, name in ipairs(UISpecialFrames) do if name == "SnagNoteFrame" then named = true end end
    truthy(named, "registered in UISpecialFrames")
    ask:Hide()
    w.ns.reporter:openReport(nil)
    eq(ask.pick.textValue, "Addon: Drink (click to change)")
    ask.pick.scripts.OnClick(ask.pick)
    eq(ask.pick.textValue, "Addon: ZeldaLoot_Classic (click to change)")
    eq(ask.addon.shown, false)
  end)
end)

test("init: opening the note box again for the same addon keeps the note", function()
  withGame(function(w)
    w.fire("ADDON_LOADED", "Snag")
    w.ns.reporter:openReport("Drink")
    local ask = noteFrameOf(w)
    ask.noteBox:SetText("half typed")
    ask.noteBox.focus = false
    w.ns.reporter:openReport("drink")
    eq(ask.noteBox:GetText(), "half typed")
    eq(ask.noteBox.focus, true)
    w.ns.reporter:openReport("ZeldaLoot_Classic") -- another addon starts over
    eq(ask.noteBox:GetText(), "")
    eq(ask.chosen, "ZeldaLoot_Classic")
  end)
end)

test("init: Escape closes the copy box by its frame name, in Details too", function()
  withGame(function(w)
    w.fire("ADDON_LOADED", "Snag")
    w.handler("Interface/AddOns/Drink/Logic.lua:88: x")
    SlashCmdList.SNAG("")
    local copy
    for _, f in ipairs(w.frames) do if rawget(f, "box") then copy = f end end
    eq(rawget(copy, "name"), "SnagCopyFrame")
    local listed = false
    for _, name in ipairs(UISpecialFrames) do if name == "SnagCopyFrame" then listed = true end end
    truthy(listed, "registered in UISpecialFrames")
  end)
end)

test("init: a Forever character's name and surname are read from the game and scrubbed", function()
  withGame(function(w)
    w.fire("ADDON_LOADED", "Snag")
    w.handler("Interface/AddOns/Drink/Logic.lua:88: Bram Oakfield, Bramble Oakfield")
    eq(field(SnagDB.recent[1], "message"), "Interface/AddOns/Drink/Logic.lua:88: <player>, <player>")
  end, { globals = {
    UnitNameUnmodified = function() return "Bram", "Oakfield" end,
    UnitName = function() return "Bramble", "Oakfield" end, -- shown another way by a setting
    GetRealmName = function() return "" end, GetNormalizedRealmName = function() return nil end,
  } })
end)
