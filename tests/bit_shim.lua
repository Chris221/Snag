-- Test-only stand-in for WoW's `bit` library. Built from a string with load() so the
-- Lua 5.4-only operators never appear in a file the addon ships. Like WoW, results
-- are SIGNED 32-bit integers.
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
return assert(load(src, "=bit_shim"))()
