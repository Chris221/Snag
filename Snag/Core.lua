-- Pure helpers that turn an addon error into a pasteable "!Snag:1:" report string.
-- No WoW API calls here; `bit` is passed in so this also runs under plain Lua in tests.
local ADDON, ns = ...
local Core = {}
ns.Core = Core

-- Every report string starts with this; the site splits pastes on "!Snag:".
Core.PREFIX = "!Snag:1:"

local MAX_MESSAGE = 1000
local MAX_STACK = 4000
local MAX_TAIL = 2000 -- of it, when the middle is cut (fitStack)
local MAX_COUNT = 999999 -- the server takes 1..6 digits
local EMPTY_MESSAGE = "(no message)" -- the server needs at least one character

local crcTable

local function buildCrcTable(bit)
  local t = {}
  for i = 0, 255 do
    local c = i
    for _ = 1, 8 do
      if bit.band(c, 1) == 1 then
        c = bit.bxor(bit.rshift(c, 1), 0xEDB88320)
      else
        c = bit.rshift(c, 1)
      end
    end
    t[i] = c
  end
  return t
end

-- CRC32 (IEEE) as 8 lowercase hex chars. WoW's bit ops return signed values, hence the modulo.
function Core.crc32(s, bit)
  if not crcTable then crcTable = buildCrcTable(bit) end
  local c = 0xFFFFFFFF
  for i = 1, #s do
    local idx = bit.band(bit.bxor(c, s:byte(i)), 0xFF)
    c = bit.bxor(crcTable[idx], bit.rshift(c, 8))
  end
  c = bit.bxor(c, 0xFFFFFFFF)
  return string.format("%08x", c % 4294967296)
end

local B64 = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"

function Core.base64(s)
  local out = {}
  for i = 1, #s, 3 do
    local a, b, c = s:byte(i, i + 2)
    local n = a * 65536 + (b or 0) * 256 + (c or 0)
    local c1 = math.floor(n / 262144) % 64
    local c2 = math.floor(n / 4096) % 64
    local c3 = math.floor(n / 64) % 64
    local c4 = n % 64
    out[#out + 1] = B64:sub(c1 + 1, c1 + 1) .. B64:sub(c2 + 1, c2 + 1)
      .. (b and B64:sub(c3 + 1, c3 + 1) or "=")
      .. (c and B64:sub(c4 + 1, c4 + 1) or "=")
  end
  return table.concat(out)
end

-- Cut to at most maxBytes without leaving a partial UTF-8 sequence at the end.
local B64_VALUE = {}
for i = 1, #B64 do B64_VALUE[B64:byte(i)] = i - 1 end

-- Inverse of Core.base64; characters outside the alphabet (padding included) are skipped.
local function unbase64(s)
  local out, bits, nbits = {}, 0, 0
  for i = 1, #s do
    local v = B64_VALUE[s:byte(i)]
    if v then
      bits = bits * 64 + v
      nbits = nbits + 6
      if nbits >= 8 then
        nbits = nbits - 8
        local scale = 2 ^ nbits
        local byte = math.floor(bits / scale)
        out[#out + 1] = string.char(byte)
        bits = bits - byte * scale
      end
    end
  end
  return table.concat(out)
end

-- A report string's header and stack, or nil when it isn't one.
local function decodeReport(report)
  if type(report) ~= "string" then return nil end
  local b64 = report:match("^!Snag:1:([A-Za-z0-9+/]+=*):%x+$")
  if not b64 then return nil end
  return unbase64(b64):match("^(.-)\n\n(.*)$")
end

-- Which bug on the site a report belongs to. A copy of the site's grouping rule (addon-bugs
-- src/Report/Fingerprint.php), unhashed: the addon, the message without addresses, line numbers and
-- long numbers, and the first 3 stack frames from the addon's own files without line numbers.
-- tests/fixtures/bug-groups.txt is shared with the site's tests to keep the two in step.
local GROUP_FRAMES = 3

local function groupMessage(message)
  message = message:gsub("table: 0x%x+", "table: <addr>")
  message = message:gsub("%f[%w_]%x%x%x%x%x%x%x%x+%f[^%w_]", "<addr>")
  message = message:gsub(":%d+:", "::")
  return (message:gsub("%d%d%d%d+", "<n>"))
end

local function stripLineNumbers(s)
  return (s:gsub(":%d+", ""))
end

-- [string "@path"]:88: in function 'X'   or   [path]:88: in function 'X'  ->  "path:in function 'X'"
local function groupFrame(line)
  local path, rest = line:match("^%s*%[string \"@([^\"%]]*)\"?%]:%d*:?%s*(.*)$")
  if not path then path, rest = line:match("^%s*%[([^\"%]]*)\"?%]:%d*:?%s*(.*)$") end
  if path then return stripLineNumbers(path) .. ":" .. stripLineNumbers(rest) end
  return stripLineNumbers(line:match("^%s*(.-)%s*$"))
end

function Core.reportGroup(report)
  local header, stack = decodeReport(report)
  if not header then return nil end
  local addon = header:match("^addon=([^\n]*)")
  local message = header:match("\nmessage=([^\n]*)$")
  if not addon or not message then return nil end
  local frames = {}
  -- Blocked actions: the message already names the event and function; the stack is BugGrabber's.
  if not (message:find("^%[ADDON_ACTION_BLOCKED%]") or message:find("^%[ADDON_ACTION_FORBIDDEN%]")) then
    local own = "AddOns/" .. addon .. "/"
    for line in (stack:gsub("\r\n?", "\n")):gmatch("[^\n]+") do
      line = line:gsub("\\", "/")
      if line:find(own, 1, true) then
        frames[#frames + 1] = groupFrame(line)
        if #frames == GROUP_FRAMES then break end
      end
    end
  end
  return addon .. "\n" .. groupMessage(message) .. "\n" .. table.concat(frames, "\n")
end

function Core.truncateUtf8(s, maxBytes)
  if #s <= maxBytes then return s end
  local cut = maxBytes
  -- While the first dropped byte is a continuation byte, we are mid-character: back off.
  while cut > 0 do
    local nextByte = s:byte(cut + 1)
    if nextByte and nextByte >= 0x80 and nextByte <= 0xBF then
      cut = cut - 1
    else
      break
    end
  end
  return s:sub(1, cut)
end

-- Addon paths ("Interface/AddOns/Drink/Logic.lua", also with backslashes) and addon names in
-- blocked-action messages ("AddOn 'Drink'") are never personal, and the server needs them intact
-- to see whose error it is. A character named "Zelda" or "Drink" must not rewrite them.
local PATH_TOKEN = "[%w_%.]*[/\\]?AddOns[/\\][^%s\"'%[%]<>:(),]+"
local ADDON_TOKEN = "AddOn '[^'\n]*'"

-- Swap protected tokens for "\1<n>\2" (character and realm names never hold those bytes).
local function protect(s)
  local saved = {}
  local function swap(token)
    saved[#saved + 1] = token
    return "\1" .. #saved .. "\2"
  end
  s = s:gsub(ADDON_TOKEN, swap)
  s = s:gsub(PATH_TOKEN, swap)
  return s, saved
end

local function restore(s, saved)
  return (s:gsub("\1(%d+)\2", function(i) return saved[tonumber(i)] end))
end

local function isLetter(c) return c:find("^[A-Za-z]") ~= nil end

-- Whether s[i..j] is only a piece of a longer word: "On" in "SetOnEvent". Only ASCII letters join:
-- Chinese writes names with no spaces around them, and missing a name is worse than one too many.
-- The letters that end a color code or other escape ("|cffffffff", "|n", "|h") are not part of a word.
local function insideWord(s, i, j)
  if isLetter(s:sub(j, j)) and isLetter(s:sub(j + 1, j + 1)) then return true end
  if not (isLetter(s:sub(i, i)) and isLetter(s:sub(i - 1, i - 1))) then return false end
  local before = s:sub(math.max(1, i - 10), i - 1)
  return not (before:find("|%a$") or before:find("|c%x%x%x%x%x%x%x%x$"))
end

-- pairs is a flat list {find1, repl1, find2, repl2, ...}. Empty/nil finds are skipped,
-- longest find goes first, matching and replacement are plain text. Addon paths are kept, and so
-- is a find that is only a piece of a longer word.
function Core.scrub(s, pairs)
  local list = {}
  if pairs then
    for i = 1, #pairs, 2 do
      local find, repl = pairs[i], pairs[i + 1]
      if find and find ~= "" then list[#list + 1] = { find, repl or "" } end
    end
  end
  if #list == 0 then return s end
  table.sort(list, function(a, b) return #a[1] > #b[1] end)
  local saved
  s, saved = protect(s)
  for _, p in ipairs(list) do
    local find, repl = p[1], p[2]
    local out, pos = {}, 1
    while true do
      local i, j = s:find(find, pos, true)
      if not i then break end
      out[#out + 1] = s:sub(pos, i - 1)
      out[#out + 1] = insideWord(s, i, j) and find or repl
      pos = j + 1
    end
    out[#out + 1] = s:sub(pos)
    s = table.concat(out)
  end
  return restore(s, saved)
end

-- Where the needle first appears in text other than in front of "Libs/" or "Libs\", or nil.
-- LibStub keeps the first-loaded copy of a library, so an addon's embedded Ace/CallbackHandler
-- copies often run every other addon's callbacks: their frames say nothing about whose error it is.
local function ownPathAt(text, needle)
  local pos = 1
  while true do
    local i, j = text:find(needle, pos, true)
    if not i then return nil end
    local after = string.lower(text:sub(j + 1, j + 5))
    if after ~= "libs/" and after ~= "libs\\" then return i end
    pos = j + 1
  end
end

-- The folder whose own path comes first in text, or nil.
local function firstFolder(folders, text)
  local best, bestAt
  for _, folder in ipairs(folders) do
    for _, needle in ipairs({ "AddOns/" .. folder .. "/", "AddOns\\" .. folder .. "\\" }) do
      local at = ownPathAt(text, needle)
      if at and (not bestAt or at < bestAt) then best, bestAt = folder, at end
    end
  end
  return best
end

local function namedFolder(folders, text)
  for _, folder in ipairs(folders) do
    if text:find("AddOn '" .. folder .. "'", 1, true) then return folder end
  end
end

-- Which participating addon an error belongs to, or nil: the message names it (by path, or as
-- "AddOn 'X'" in a blocked action), else the first stack line that holds one of their paths.
function Core.owner(folders, message, stack)
  message, stack = message or "", stack or ""
  local folder = firstFolder(folders, message) or namedFolder(folders, message)
  if folder then return folder end
  for line in stack:gmatch("[^\n]+") do
    folder = firstFolder(folders, line)
    if folder then return folder end
  end
  return namedFolder(folders, stack)
end

-- Session dedupe key: the same bug, even when its message carries per-occurrence numbers or
-- table addresses. A leading "file:line:" is kept, so two bugs in one file stay apart.
function Core.dedupeKey(message)
  local head, rest = message:match("^([^:\n]*:%d+:)(.*)$")
  if not head then head, rest = "", message end
  rest = rest:gsub("0[xX]%x+", "<addr>")
  rest = rest:gsub("%f[%w]%x%x%x%x%x%x%x%x%x*%f[%W]", "<addr>")
  rest = rest:gsub("%d+", "<n>")
  return head .. rest
end

local FLAVORS = { [1] = "retail", [2] = "classic_era", [5] = "tbc", [11] = "wrath", [14] = "cata",
  [18] = "forever", [19] = "mists" }

function Core.flavorName(projectId)
  return FLAVORS[projectId or 0] or ("p" .. tostring(projectId or 0))
end

-- The site's version rule (addon-bugs ReportParser::validVersion): it refuses a report whose
-- version doesn't fit, such as "r45", "1.2a" or a checkout's "@project-version@".
local function validVersion(v)
  if #v > 32 then return false end
  local rest = v:match("^v?%d+(.*)$")
  if not rest then return false end
  for _ = 1, 3 do rest = rest:match("^%.%d+(.*)$") or rest end
  return rest == "" or rest:find("^[-+][%w.%-]+$") ~= nil
end

-- The version as it is when the site takes it, else the number in it, else "0".
function Core.siteVersion(version)
  version = tostring(version or "0")
  if validVersion(version) then return version end
  local number, rest = version:match("^[%a%s.]*(%d+)(.*)$")
  if not number then return "0" end
  for _ = 1, 3 do
    local part, after = rest:match("^(%.%d+)(.*)$")
    if not part then break end
    number, rest = number .. part, after
  end
  return validVersion(number) and number or "0"
end

-- Where text shows the site that the report is the addon's (ReportParser::ownsText), or nil. The
-- addon's own files count before its Libs/.
local function ownedAt(addon, text)
  return ownPathAt(text, "AddOns/" .. addon .. "/") or ownPathAt(text, "AddOns\\" .. addon .. "\\")
    or text:find("AddOns/" .. addon .. "/", 1, true) or text:find("AddOns\\" .. addon .. "\\", 1, true)
end

-- The stack cut to MAX_STACK. When the cut would drop the only sign of whose error it is, the site
-- would refuse the report: then the middle goes instead, and the addon's first line is kept.
local CUT = "\n...\n"
local function fitStack(addon, message, stack)
  local head = Core.truncateUtf8(stack, MAX_STACK)
  if head == stack or ownedAt(addon, message) or message:find("AddOn '" .. addon .. "'", 1, true)
    or ownedAt(addon, head) then
    return head
  end
  local at = ownedAt(addon, stack)
  if not at then return head end
  while at > 1 and stack:sub(at - 1, at - 1) ~= "\n" do at = at - 1 end
  local tail = Core.truncateUtf8(stack:sub(at), MAX_TAIL)
  return Core.truncateUtf8(stack, MAX_STACK - #CUT - #tail) .. CUT .. tail
end

function Core.encode(f, bit)
  local message = (tostring(f.message or ""):gsub("\r?\n", " "))
  message = Core.truncateUtf8(message, MAX_MESSAGE)
  if message == "" then message = EMPTY_MESSAGE end
  local stack = fitStack(tostring(f.addon), message, tostring(f.stack or ""))
  local count = f.count
  if type(count) == "number" and count > MAX_COUNT then count = MAX_COUNT end
  local header = {
    "addon=" .. tostring(f.addon),
    "version=" .. tostring(f.version),
    "interface=" .. tostring(f.interface),
    "build=" .. tostring(f.build),
    "flavor=" .. tostring(f.flavor),
    "locale=" .. tostring(f.locale),
    "count=" .. tostring(count),
    "time=" .. tostring(f.time),
    "dev=" .. (f.dev and "1" or "0"),
    "message=" .. message,
  }
  local payload = table.concat(header, "\n") .. "\n\n" .. stack
  return Core.PREFIX .. Core.base64(payload) .. ":" .. Core.crc32(payload, bit)
end

-- The copy box's Details view: saved reports as colored text to read in game. The addon in gold,
-- version, count and time in grey, the message in red and the first stack lines in grey.
local GOLD, GREY, RED = "|cffffd100", "|cff9d9d9d", "|cffff6b6b"
local DETAIL_FRAMES = 6

-- "Interface/AddOns/" says nothing in game; a "|" would start a color code or texture.
local function readable(s)
  s = s:gsub('%[string "@Interface[/\\]AddOns[/\\]([^"]*)"%]', "%1")
  s = s:gsub("Interface[/\\]AddOns[/\\]", "")
  return (s:gsub("|", "||"))
end

local function detailOf(report, when)
  local header, stack = decodeReport(report)
  if not header then return GREY .. "(unreadable report)|r" end
  local f = {}
  for line in (header .. "\n"):gmatch("(.-)\n") do
    local k, v = line:match("^(%w+)=(.*)$")
    if k then f[k] = v end
  end
  local meta = { readable(f.version or "?") }
  local count = tonumber(f.count)
  if count and count > 1 then meta[#meta + 1] = "×" .. count end
  local at = when and tonumber(f.time) and when(tonumber(f.time))
  if at then meta[#meta + 1] = at end
  if f.dev == "1" then meta[#meta + 1] = "test" end
  local lines = {
    GOLD .. readable(f.addon or "?") .. "|r " .. GREY .. table.concat(meta, " · ") .. "|r",
    RED .. readable(f.message or "") .. "|r",
  }
  local frames = {}
  for line in (stack .. "\n"):gmatch("(.-)\n") do
    if line ~= "" then frames[#frames + 1] = line end
  end
  for i = 1, math.min(#frames, DETAIL_FRAMES) do
    lines[#lines + 1] = GREY .. "   " .. readable(frames[i]) .. "|r"
  end
  if #frames > DETAIL_FRAMES then
    lines[#lines + 1] = GREY .. "   ...and " .. (#frames - DETAIL_FRAMES) .. " more|r"
  end
  return table.concat(lines, "\n")
end

-- when(t) turns a report's unix time into local text, or nil to leave the time out.
function Core.details(reports, when)
  local out = {}
  for i, report in ipairs(reports) do out[i] = detailOf(report, when) end
  return table.concat(out, "\n\n")
end
