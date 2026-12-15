-- Test-only stand-in for WoW's `bit` library. Like WoW, results are SIGNED 32-bit integers.
-- On Lua 5.3+ it is built from a string with load() so the 5.3+ operators never appear in a
-- file the addon ships. Lua 5.1 (the game's) can't parse those operators, so there the same
-- functions are done with plain arithmetic, one bit at a time.
local src = [[
local function s32(v)
  v = v & 0xFFFFFFFF
  if v >= 0x80000000 then v = v - 0x100000000 end
  return v
end
return {
  band = function(a, b) return s32(a & b) end,
  bor = function(a, b) return s32(a | b) end,
  bxor = function(a, b) return s32(a ~ b) end,
  rshift = function(a, n) return s32((a & 0xFFFFFFFF) >> n) end,
  lshift = function(a, n) return s32((a & 0xFFFFFFFF) << n) end,
}
]]

local native = (loadstring or load)(src, "=bit_shim")
if native then return native() end

local M32, M31 = 2 ^ 32, 2 ^ 31

local function u32(v) return v % M32 end

local function s32(v)
  v = v % M32
  if v >= M31 then v = v - M32 end
  return v
end

local function bitwise(a, b, keep)
  a, b = u32(a), u32(b)
  local r, p = 0, 1
  for _ = 1, 32 do
    local x, y = a % 2, b % 2
    if keep(x, y) then r = r + p end
    a, b, p = (a - x) / 2, (b - y) / 2, p * 2
  end
  return s32(r)
end

return {
  band = function(a, b) return bitwise(a, b, function(x, y) return x == 1 and y == 1 end) end,
  bor = function(a, b) return bitwise(a, b, function(x, y) return x == 1 or y == 1 end) end,
  bxor = function(a, b) return bitwise(a, b, function(x, y) return x ~= y end) end,
  rshift = function(a, n) return s32(math.floor(u32(a) / 2 ^ n)) end,
  lshift = function(a, n) return s32((u32(a) % 2 ^ (32 - n)) * 2 ^ n) end,
}
