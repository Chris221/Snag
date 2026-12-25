local bit = dofile("tests/bit_shim.lua")
local ns = {}
load_addon(ns, "Snag/Core.lua")
local C = ns.Core

local GOLDEN_DRINK = "!Snag:1:YWRkb249RHJpbmsKdmVyc2lvbj0xLjIuMAppbnRlcmZhY2U9MTIwMTA3CmJ1aWxkPTEyLjAuNy42NTAwMApmbGF2b3I9cmV0YWlsCmxvY2FsZT1lblVTCmNvdW50PTEKdGltZT0xNzY0NjUwMDAwCmRldj0wCm1lc3NhZ2U9SW50ZXJmYWNlL0FkZE9ucy9Ecmluay9Mb2dpYy5sdWE6ODg6IGF0dGVtcHQgdG8gaW5kZXggYSBuaWwgdmFsdWUgKGxvY2FsICd4JykKCltzdHJpbmcgIkBJbnRlcmZhY2UvQWRkT25zL0RyaW5rL0xvZ2ljLmx1YSJdOjg4OiBpbiBmdW5jdGlvbiAnTWFuYVBlcmNlbnQnCltzdHJpbmcgIkBJbnRlcmZhY2UvQWRkT25zL0RyaW5rL0NvbnRyb2xsZXIubHVhIl06MTIwOiBpbiBmdW5jdGlvbiA8SW50ZXJmYWNlL0FkZE9ucy9Ecmluay9Db250cm9sbGVyLmx1YToxMTA+:0d557223"
local GOLDEN_ZL_BLOCKED = "!Snag:1:YWRkb249WmVsZGFMb290X0NsYXNzaWMKdmVyc2lvbj0yLjQuMAppbnRlcmZhY2U9MTE1MDgKYnVpbGQ9MS4xNS44LjY0MDAwCmZsYXZvcj1jbGFzc2ljX2VyYQpsb2NhbGU9ZGVERQpjb3VudD0yCnRpbWU9MTc2NDY1MDAwMApkZXY9MAptZXNzYWdlPVtBRERPTl9BQ1RJT05fQkxPQ0tFRF0gQWRkT24gJ1plbGRhTG9vdF9DbGFzc2ljJyB0cmllZCB0byBjYWxsIHRoZSBwcm90ZWN0ZWQgZnVuY3Rpb24gJ0Nhc3RTcGVsbEJ5TmFtZScuCgo=:29432f04"

test("crc32 check value", function()
  eq(C.crc32("123456789", bit), "cbf43926")
end)

test("crc32 empty input", function()
  eq(C.crc32("", bit), "00000000")
end)

test("base64 padding", function()
  eq(C.base64("f"), "Zg==")
  eq(C.base64("fo"), "Zm8=")
  eq(C.base64("foo"), "Zm9v")
  eq(C.base64(""), "")
end)

test("golden drink", function()
  eq(C.encode({
    addon = "Drink", version = "1.2.0", interface = 120107, build = "12.0.7.65000",
    flavor = "retail", locale = "enUS", count = 1, time = 1764650000, dev = false,
    message = "Interface/AddOns/Drink/Logic.lua:88: attempt to index a nil value (local 'x')",
    stack = "[string \"@Interface/AddOns/Drink/Logic.lua\"]:88: in function 'ManaPercent'\n"
      .. "[string \"@Interface/AddOns/Drink/Controller.lua\"]:120: in function <Interface/AddOns/Drink/Controller.lua:110>",
  }, bit), GOLDEN_DRINK)
end)

test("golden blocked", function()
  eq(C.encode({
    addon = "ZeldaLoot_Classic", version = "2.4.0", interface = 11508, build = "1.15.8.64000",
    flavor = "classic_era", locale = "deDE", count = 2, time = 1764650000, dev = false,
    message = "[ADDON_ACTION_BLOCKED] AddOn 'ZeldaLoot_Classic' tried to call the protected function 'CastSpellByName'.",
    stack = "",
  }, bit), GOLDEN_ZL_BLOCKED)
end)

-- Test-only base64 decode, to inspect what encode() produced.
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

local function base(over)
  local f = { addon = "A", version = "1", interface = 1, build = "b", flavor = "retail",
    locale = "enUS", count = 1, time = 1, dev = true, message = "m", stack = "" }
  for k, v in pairs(over or {}) do f[k] = v end
  return f
end

test("newline in message flattened", function()
  local p = payloadOf(C.encode(base({ message = "a\nb" }), bit))
  truthy(p:find("message=a b\n\n", 1, true), p)
end)

test("dev true encodes as 1", function()
  truthy(payloadOf(C.encode(base(), bit)):find("dev=1\n", 1, true))
end)

test("message and stack are capped", function()
  local p = payloadOf(C.encode(base({ message = string.rep("x", 1500), stack = string.rep("y", 5000) }), bit))
  local msg, stack = p:match("message=(x+)\n\n(y*)$")
  eq(#msg, 1000)
  eq(#stack, 4000)
end)

test("utf8 truncation", function()
  eq(C.truncateUtf8("ab" .. "\208\175", 3), "ab")
  eq(C.truncateUtf8("абв", 4), "аб")
  eq(C.truncateUtf8("абв", 3), "а")
  eq(C.truncateUtf8("abc", 3), "abc")
  eq(C.truncateUtf8("abc", 2), "ab")
end)

test("scrub realms", function()
  eq(C.scrub("Kel'Thuzad-Azjol-Nerub hit Die Aldor",
    { "Kel'Thuzad", "<player>", "Azjol-Nerub", "<realm>", "Die Aldor", "<realm>" }),
    "<player>-<realm> hit <realm>")
  eq(C.scrub("Rén-Foo hit Rén", { "Rén", "<player>", "Foo", "<realm>" }), "<player>-<realm> hit <player>")
end)

test("scrub is plain text and skips empty names", function()
  eq(C.scrub("a.b a%b", { "a.b", "x%1", "", "BAD" }), "x%1 a%b")
  eq(C.scrub("abc", nil), "abc")
end)

test("scrub applies longest find first", function()
  eq(C.scrub("Azjol-Nerub", { "Azjol", "<a>", "Azjol-Nerub", "<realm>" }), "<realm>")
end)

local F = { "Drink", "ZeldaLoot_Classic", "Snag" }

test("owner: own paths, blocked names, and strangers", function()
  eq(C.owner(F, "Interface\\AddOns\\Drink\\Logic.lua:1: boom", ""), "Drink")
  eq(C.owner(F, "Interface/AddOns/Drink/Logic.lua:1: boom", nil), "Drink")
  eq(C.owner(F, "[ADDON_ACTION_BLOCKED] AddOn 'Drink' tried", nil), "Drink")
  eq(C.owner(F, "boom", "x\nInterface/AddOns/Drink/Logic.lua:2: in f"), "Drink")
  eq(C.owner(F, "AddOns/DrinkMore/x.lua:1: boom", ""), nil)
  eq(C.owner(F, "AddOns/Other/x.lua:1: boom", nil), nil)
  eq(C.owner({}, "Interface/AddOns/Drink/Logic.lua:1: boom", ""), nil)
end)

test("owner: the message's addon wins over the stack's", function()
  eq(C.owner(F, "Interface/AddOns/Drink/Logic.lua:88: x",
    "[Interface/AddOns/ZeldaLoot_Classic/Z.lua]:5: in function 'Z'"), "Drink")
  eq(C.owner(F, "attempt to call a nil value",
    "[Interface/AddOns/Other/O.lua]:1: in function 'O'\n[string \"@Interface\\AddOns\\ZeldaLoot_Classic\\Z.lua\"]:5: in function 'Z'"),
    "ZeldaLoot_Classic")
  eq(C.owner(F, "[ADDON_ACTION_BLOCKED] AddOn 'Drink' tried to call the protected function 'X'.", ""), "Drink")
  eq(C.owner(F, "Interface/AddOns/Other/O.lua:1: x", "[Interface/AddOns/Other/O.lua]:1: in function 'O'"), nil)
  -- A participating addon's embedded Libs/ don't make an error theirs.
  eq(C.owner(F, "Interface/AddOns/Drink/Libs/AceDB-3.0/AceDB-3.0.lua:1: x", ""), nil)
  -- Earliest path in the message wins when it names two.
  eq(C.owner(F, "Interface/AddOns/ZeldaLoot_Classic/Z.lua:5: bad arg from Interface/AddOns/Drink/D.lua", ""), "ZeldaLoot_Classic")
  -- The first stack line holding a participating path wins.
  eq(C.owner(F, "boom", "[Interface/AddOns/ZeldaLoot_Classic/Z.lua]:5: in Z\n[Interface/AddOns/Drink/D.lua]:1: in D"),
    "ZeldaLoot_Classic")
end)

test("flavorName", function()
  eq(C.flavorName(1), "retail")
  eq(C.flavorName(2), "classic_era")
  eq(C.flavorName(5), "tbc")
  eq(C.flavorName(11), "wrath")
  eq(C.flavorName(14), "cata")
  eq(C.flavorName(19), "mists")
  eq(C.flavorName(18), "forever")
  eq(C.flavorName(99), "p99")
  eq(C.flavorName(nil), "p0")
end)

-- Final-review fix wave -------------------------------------------------------------------

-- C1: LibStub keeps the first-loaded copy of a library, so Drink's embedded Ace/CallbackHandler
-- copies often run every other addon's callbacks. Frames in <folder>/Libs/ never make it ours.
test("owner ignores a folder's embedded libs", function()
  local libFrame = "[string \"@Interface/AddOns/Drink/Libs/CallbackHandler-1.0/CallbackHandler-1.0.lua\"]:19: in function <x>"
  eq(C.owner(F, "Interface/AddOns/ElvUI/Core/Misc.lua:44: attempt to index a nil value",
    "[string \"@Interface/AddOns/ElvUI/Core/Misc.lua\"]:44: in function <x>\n" .. libFrame), nil)
  eq(C.owner(F, "Interface/AddOns/Drink/Libs/AceEvent-3.0/AceEvent-3.0.lua:1: Usage: bad", libFrame), nil)
  eq(C.owner(F, "boom", "Interface\\AddOns\\Drink\\libs\\AceGUI-3.0\\AceGUI-3.0.lua:3: in f"), nil)
  eq(C.owner(F, "boom", "Interface/AddOns/Drink/LIBS/x.lua:3: in f"), nil)
  -- A Drink error that passes through a lib is still Drink's.
  eq(C.owner(F, "Interface/AddOns/Drink/Libs/AceDB-3.0/AceDB-3.0.lua:9: bad usage",
    libFrame .. "\n[string \"@Interface/AddOns/Drink/Drink.lua\"]:110: in function 'OnInitialize'"), "Drink")
  -- Same line, one lib path and one own path: the own path still counts.
  eq(C.owner(F, "boom", "[Interface/AddOns/Drink/Libs/x.lua]:1: in <Interface/AddOns/Drink/Logic.lua:5>"), "Drink")
  -- A folder file merely starting with "Libs" is not the Libs folder.
  eq(C.owner(F, "Interface/AddOns/Drink/LibsHelper.lua:1: boom", ""), "Drink")
end)

-- C2: a character named like part of the folder must not break the ownership needle.
test("scrub keeps addon paths and AddOn names intact", function()
  eq(C.scrub("Interface/AddOns/ZeldaLoot_Classic/X.lua:1: Zelda hit Zelda",
    { "Zelda", "<player>" }), "Interface/AddOns/ZeldaLoot_Classic/X.lua:1: <player> hit <player>")
  eq(C.scrub("Interface\\AddOns\\ZeldaLoot_Classic\\X.lua:1: Loot", { "Loot", "<player>" }),
    "Interface\\AddOns\\ZeldaLoot_Classic\\X.lua:1: <player>")
  eq(C.scrub("[string \"@Interface/AddOns/Drink/Logic.lua\"]:9: in function <Interface/AddOns/Drink/Logic.lua:1> Drink",
    { "Drink", "<player>" }),
    "[string \"@Interface/AddOns/Drink/Logic.lua\"]:9: in function <Interface/AddOns/Drink/Logic.lua:1> <player>")
  eq(C.scrub("[ADDON_ACTION_BLOCKED] AddOn 'Drink' tried to call the protected function 'X'.", { "Drink", "<player>" }),
    "[ADDON_ACTION_BLOCKED] AddOn 'Drink' tried to call the protected function 'X'.")
  -- "Interface" is a legal character name; "Logic" too.
  eq(C.scrub("Interface/AddOns/Drink/Logic.lua:1: Interface Logic", { "Interface", "<player>", "Logic", "<realm>" }),
    "Interface/AddOns/Drink/Logic.lua:1: <player> <realm>")
  -- Names outside paths are still scrubbed, next to a path too.
  eq(C.scrub("Rén Interface/AddOns/Drink/A.lua:1: Rén-Azjol-Nerub", { "Rén", "<player>", "Azjol-Nerub", "<realm>" }),
    "<player> Interface/AddOns/Drink/A.lua:1: <player>-<realm>")
end)

-- I1 (Ruling A10): the server allows 1..6 digits.
test("encode clamps count at 999999", function()
  truthy(payloadOf(C.encode(base({ count = 1000000 }), bit)):find("\ncount=999999\n", 1, true))
  truthy(payloadOf(C.encode(base({ count = 999999 }), bit)):find("\ncount=999999\n", 1, true))
  truthy(payloadOf(C.encode(base({ count = 5 }), bit)):find("\ncount=5\n", 1, true))
end)

-- M1: the server needs 1..1000 message characters.
test("encode substitutes an empty message", function()
  truthy(payloadOf(C.encode(base({ message = "" }), bit)):find("\nmessage=(no message)\n\n", 1, true))
  local f = base()
  f.message = nil
  truthy(payloadOf(C.encode(f, bit)):find("\nmessage=(no message)\n\n", 1, true))
end)

-- I3 (Ruling A8): per-occurrence numbers and addresses must not make a "new" error.
test("dedupeKey strips numbers and addresses but keeps the file:line", function()
  local K = C.dedupeKey
  eq(K("Interface/AddOns/Drink/Logic.lua:88: bad 12 at table: 0x0000021A3F2B"),
    K("Interface/AddOns/Drink/Logic.lua:88: bad 345 at table: 0x7FFAB0011223"))
  eq(K("Interface/AddOns/Drink/Logic.lua:88: table: 000001F2ABCD1234 x"),
    K("Interface/AddOns/Drink/Logic.lua:88: table: 000001F2ABCD9999 x"))
  eq(K("x: table: 0x0000021A3F2B and 123456 and 000001F2ABCD1234"), "x: table: <addr> and <n> and <addr>")
  -- Different lines in the same file are different bugs.
  truthy(K("Interface/AddOns/Drink/Logic.lua:88: attempt to index a nil value")
    ~= K("Interface/AddOns/Drink/Logic.lua:150: attempt to index a nil value"))
  eq(K("[string \"@Interface/AddOns/Drink/Logic.lua\"]:88: n=1"), "[string \"@Interface/AddOns/Drink/Logic.lua\"]:88: n=<n>")
  -- Ordinary words made of hex letters stay.
  eq(K("bad face"), "bad face")
end)

-- The saved recent list holds only report strings: each is read back to tell which bug it is for,
-- so a newer report can replace an older one of the same bug.
test("reportGroup reads a report back, whatever its message holds", function()
  eq(C.reportGroup(GOLDEN_DRINK), "Drink\nInterface/AddOns/Drink/Logic.lua:: attempt to index a nil value (local 'x')\n"
    .. "Interface/AddOns/Drink/Logic.lua:in function 'ManaPercent'\n"
    .. "Interface/AddOns/Drink/Controller.lua:in function <Interface/AddOns/Drink/Controller.lua>")
  eq(C.reportGroup(GOLDEN_ZL_BLOCKED), "ZeldaLoot_Classic\n[ADDON_ACTION_BLOCKED] AddOn 'ZeldaLoot_Classic' tried to call "
    .. "the protected function 'CastSpellByName'.\n")
  -- Control bytes like scrub's placeholders, and an empty stack.
  local r = C.encode({ addon = "Drink", version = "1", interface = 1, build = "", flavor = "retail", locale = "enUS",
    count = 1, time = 1, dev = false, message = "Interface/AddOns/Drink/A.lua:1: \0019\002 = done", stack = "" }, bit)
  eq(C.reportGroup(r), "Drink\nInterface/AddOns/Drink/A.lua:: \0019\002 = done\n")
  eq(C.reportGroup("not a report"), nil)
  eq(C.reportGroup(nil), nil)
end)

-- The copy box keeps one report per bug on the site, so it groups saved reports by the site's rule
-- (addon-bugs src/Report/Fingerprint.php). The same fixture file sits in addon-bugs' tests: a change
-- to either side that splits or merges a group fails a test.
test("reportGroup groups the shared fixture exactly as the site does", function()
  local cases = {}
  for line in io.lines("tests/fixtures/bug-groups.txt") do
    local label, report = line:match("^([^#%s]%S*) (%S+)$")
    if label then cases[#cases + 1] = { label, C.reportGroup(report), report } end
  end
  truthy(#cases > 10, "fixture read")
  for i, a in ipairs(cases) do
    truthy(type(a[2]) == "string", "line " .. i .. " has a group")
    for j = i + 1, #cases do
      local b = cases[j]
      eq(a[2] == b[2], a[1] == b[1], ("lines %d (%s) and %d (%s)"):format(i, a[1], j, b[1]))
    end
  end
  eq(C.reportGroup("not a report"), nil)
  eq(C.reportGroup(nil), nil)
end)

-- The copy box's Details view: each saved report as colored text a player can read.
local GOLD, GREY, RED = "|cffffd100", "|cff9d9d9d", "|cffff6b6b"
local function when(t) return t == 1764650000 and "2025-12-02 04:33" or nil end

test("details: a report reads as addon, version, time, message and stack, paths trimmed", function()
  eq(C.details({ GOLDEN_DRINK }, when), table.concat({
    GOLD .. "Drink|r " .. GREY .. "1.2.0 · 2025-12-02 04:33|r",
    RED .. "Drink/Logic.lua:88: attempt to index a nil value (local 'x')|r",
    GREY .. "   Drink/Logic.lua:88: in function 'ManaPercent'|r",
    GREY .. "   Drink/Controller.lua:120: in function <Drink/Controller.lua:110>|r",
  }, "\n"))
end)

test("details: several reports, a count, no stack, no clock", function()
  eq(C.details({ GOLDEN_DRINK, GOLDEN_ZL_BLOCKED }, nil), table.concat({
    GOLD .. "Drink|r " .. GREY .. "1.2.0|r",
    RED .. "Drink/Logic.lua:88: attempt to index a nil value (local 'x')|r",
    GREY .. "   Drink/Logic.lua:88: in function 'ManaPercent'|r",
    GREY .. "   Drink/Controller.lua:120: in function <Drink/Controller.lua:110>|r",
    "",
    GOLD .. "ZeldaLoot_Classic|r " .. GREY .. "2.4.0 · ×2|r",
    RED .. "[ADDON_ACTION_BLOCKED] AddOn 'ZeldaLoot_Classic' tried to call the protected function 'CastSpellByName'.|r",
  }, "\n"))
end)

test("details: pipes can't start a color code, dev reports say test, long stacks are cut", function()
  local frames = {}
  for i = 1, 9 do frames[i] = "Interface/AddOns/Drink/A.lua:" .. i .. ": in function 'f'" end
  local report = C.encode({
    addon = "Drink", version = "1|r", interface = 1, build = "1", flavor = "retail", locale = "enUS",
    count = 1, time = 0, dev = true, message = "bad |cffff0000value|r", stack = table.concat(frames, "\n"),
  }, bit)
  local lines = {}
  for line in (C.details({ report }, when) .. "\n"):gmatch("(.-)\n") do lines[#lines + 1] = line end
  eq(lines[1], GOLD .. "Drink|r " .. GREY .. "1||r · test|r")
  eq(lines[2], RED .. "bad ||cffff0000value||r|r")
  eq(#lines, 2 + 6 + 1)
  eq(lines[8], GREY .. "   Drink/A.lua:6: in function 'f'|r")
  eq(lines[9], GREY .. "   ...and 3 more|r")
end)

test("details: something that isn't a report says so", function()
  eq(C.details({ "not a report" }, when), GREY .. "(unreadable report)|r")
end)

test("scrub leaves a name inside a longer word alone", function()
  eq(C.scrub("SetOnEvent Only On", { "On", "<player>" }), "SetOnEvent Only <player>")
end)

test("scrub takes a name next to digits, punctuation, or letters of other scripts", function()
  eq(C.scrub("Bob_1 2Bob3 [Bob] Bob-Bob 玩家Bob死亡", { "Bob", "<player>" }),
    "<player>_1 2<player>3 [<player>] <player>-<player> 玩家<player>死亡")
  eq(C.scrub("玩家张三死亡", { "张三", "<player>" }), "玩家<player>死亡")
end)

test("scrub takes a name right after a color code or other escape", function()
  eq(C.scrub("|cffffffffBob|r |cnRED:Bob|r |nBob |Hplayer:Bob|hBob|h", { "Bob", "<player>" }),
    "|cffffffff<player>|r |cnRED:<player>|r |n<player> |Hplayer:<player>|h<player>|h")
end)

-- The site's rule: ReportParser::validVersion in addon-bugs.
test("siteVersion keeps a version the site takes", function()
  for _, v in ipairs({ "0", "1.2.0", "v1.2.0", "1.2.3.4", "1.2.0-beta1", "1.0+build.5", "2026-12-01" }) do
    eq(C.siteVersion(v), v)
  end
end)

test("siteVersion turns any other version into its number, or 0", function()
  for v, want in pairs({ ["r45"] = "45", ["1.2a"] = "1.2", ["1.2.3.4.5"] = "1.2.3.4", ["Version 2.1"] = "2.1", ["1.2 beta"] = "1.2",
    ["1."] = "1", ["@project-version@"] = "0", [""] = "0", ["beta"] = "0", ["1.2\nx"] = "1.2",
    [("9"):rep(40)] = "0", ["1.2-" .. ("x"):rep(40)] = "1.2" }) do
    eq(C.siteVersion(v), want, v)
  end
  eq(C.siteVersion(nil), "0")
end)
