-- Hypothetical stat modifiers ("+2i", "-1d", "+3c") for skill-bonus tools.
--
-- Players plan around temporary stat changes — a 15-minute +3 Con buff, +2
-- Int while holding a Klein bottle — that `skills raw` (always unstatted) and
-- `score stats` (base values, boost stripped) don't reflect. This module lets
-- a command take modifier tokens and recompute bonuses as if the stats were
-- moved by that much.
--
-- The math. A skill's bonus is floor(M * R(level)), with the stat
-- multiplicator M = (1/9.8) * ln(product of the skill's five stat slots)
-- - 0.25. Moving one stat from v to v+d changes M by exactly
--   count * ln((v + d) / v) / 9.8
-- where `count` is how many of the five slots that stat fills (from the
-- skill's 5-letter stat code, e.g. "IIIWW"). That shift is independent of
-- level, so it can be added to the M backed out of an observed (level,
-- bonus) pair — keeping the observed reading's accuracy instead of falling
-- back to the stat table's absolute M.
--
-- This file is deliberately self-contained (no requires) so the identical
-- file can live in discworld-vitals and discworld-magic. Keep the two copies
-- in sync. Pure Lua; unit-tested under tests/stat_mods_test.lua.

local M = {}

local STAT_COEFF = 1 / 9.8

-- Modifier letter → stat name (matching `score stats` keys) and short label.
M.STATS = {
  c = { name = "constitution", label = "Con" },
  d = { name = "dexterity",    label = "Dex" },
  i = { name = "intelligence", label = "Int" },
  s = { name = "strength",     label = "Str" },
  w = { name = "wisdom",       label = "Wis" },
}

-- Canonical display order.
M.ORDER = { "c", "d", "i", "s", "w" }

-- True if `tok` is shaped like a modifier attempt: a sign then a digit. Skill
-- names and plain-number targets never start this way, so anything matching
-- is either a valid modifier or a malformed one worth reporting.
local function looks_like_mod(tok)
  return tok:match("^[+-]%d") ~= nil
end

-- Parse one token, which may chain several modifiers ("+2i+3c"). Adds into
-- `deltas` (letter → summed delta). Returns true, or false + error text.
local function parse_token(tok, deltas)
  local pos = 1
  while pos <= #tok do
    local sign, digits, letter = tok:match("^([+-])(%d+)(%a)", pos)
    if not sign then
      return false, string.format(
        "can't read modifier '%s' — use e.g. +2i, -1d, +3c (c/d/i/s/w)", tok)
    end
    letter = letter:lower()
    if not M.STATS[letter] then
      return false, string.format(
        "unknown stat '%s' in '%s' — use c, d, i, s or w", letter, tok)
    end
    local n = tonumber(digits)
    if sign == "-" then n = -n end
    deltas[letter] = (deltas[letter] or 0) + n
    pos = pos + #sign + #digits + 1
  end
  return true
end

-- ---------------------------------------------------------------------
-- parse — pull modifier tokens out of a command's argument string.
--
-- Returns (mods, rest, err):
--   mods — nil when no modifier tokens were present, else
--          { [letter] = summed delta } over the letters given (repeats sum,
--          "+2i +1i" = { i = 3 }).
--   rest — the argument string with the modifier tokens removed (other
--          tokens single-space joined, in order).
--   err  — set (and mods/rest nil) when a token looked like a modifier but
--          couldn't be parsed.
-- ---------------------------------------------------------------------
function M.parse(args)
  local deltas, rest, any = {}, {}, false
  for tok in tostring(args or ""):gmatch("%S+") do
    if looks_like_mod(tok) then
      local ok, err = parse_token(tok, deltas)
      if not ok then return nil, nil, err end
      any = true
    else
      rest[#rest + 1] = tok
    end
  end
  return any and deltas or nil, table.concat(rest, " ")
end

-- ---------------------------------------------------------------------
-- apply_stats — base stats moved by the modifiers. Returns a new table (the
-- input is untouched), or nil + error text when stats are missing for a
-- modified stat or a stat would end at 0 or below.
-- ---------------------------------------------------------------------
function M.apply_stats(stats, mods)
  if type(stats) ~= "table" then return nil, "no stats" end
  local out = {}
  for k, v in pairs(stats) do out[k] = v end
  for _, letter in ipairs(M.ORDER) do
    local d = mods and mods[letter]
    if d then
      local s = M.STATS[letter]
      local v = stats[s.name]
      if type(v) ~= "number" then
        return nil, "no " .. s.name .. " reading"
      end
      if v + d <= 0 then
        return nil, string.format("%s %d %s%d would be %d — stats must stay above 0",
          s.label, v, d >= 0 and "+" or "", d, v + d)
      end
      out[s.name] = v + d
    end
  end
  return out
end

-- Slot counts per letter for a 5-letter stat code ("IIIWW" → { i=3, w=2 }).
local function code_counts(code)
  local counts = {}
  for i = 1, #code do
    local l = code:sub(i, i):lower()
    counts[l] = (counts[l] or 0) + 1
  end
  return counts
end

-- True if any modified stat (non-zero delta) feeds the skill with this code.
function M.affects(code, mods)
  if type(code) ~= "string" or type(mods) ~= "table" then return false end
  local counts = code_counts(code)
  for letter, d in pairs(mods) do
    if d ~= 0 and counts[letter] then return true end
  end
  return false
end

-- ---------------------------------------------------------------------
-- mult_delta — the exact shift in M a skill sees when its stats move by
-- `mods`. Returns 0 for an unaffected skill, nil when the code is unknown
-- or the stats can't support the change (missing / would go non-positive).
-- ---------------------------------------------------------------------
function M.mult_delta(code, stats, mods)
  if type(code) ~= "string" or type(stats) ~= "table" then return nil end
  if type(mods) ~= "table" then return 0 end
  local delta = 0
  for letter, n in pairs(code_counts(code)) do
    local d = mods[letter]
    if d and d ~= 0 then
      local v = stats[M.STATS[letter].name]
      if type(v) ~= "number" or v <= 0 or v + d <= 0 then return nil end
      delta = delta + n * math.log((v + d) / v)
    end
  end
  return STAT_COEFF * delta
end

-- R(level), the level-only half of the bonus formula. Mirrors
-- bonus.raw_level_bonus in discworld-vitals (duplicated to keep this file
-- self-contained).
function M.raw_level_bonus(level)
  if type(level) ~= "number" or level < 0 then return nil end
  local r
  if level <= 20 then
    r = 5 * level
  elseif level <= 40 then
    r = 2.5 * (level - 20) + 100
  elseif level <= 60 then
    r = 1 * (level - 40) + 150
  else
    r = 0.5 * (level - 60) + 170
  end
  return math.floor(r)
end

-- Smallest level whose bonus reaches `target` for multiplicator `mult`.
-- Mirrors bonus.level_for_bonus in discworld-vitals (duplicated to keep this
-- file self-contained). nil on bad input, 0 for a non-positive target.
function M.level_for_bonus(target, mult)
  if type(target) ~= "number" or type(mult) ~= "number" or mult <= 0 then
    return nil
  end
  if target <= 0 then return 0 end
  local raw = math.floor(target / mult)
  if raw < 0 then raw = 0 end
  while math.floor(mult * raw) < target do raw = raw + 1 end
  local level
  if raw <= 100 then
    level = raw / 5
  elseif raw <= 150 then
    level = (raw - 100) / 2.5 + 20
  elseif raw <= 170 then
    level = (raw - 150) + 40
  else
    level = (raw - 170) * 2 + 60
  end
  return math.ceil(level)
end

-- Shift a multiplicator by a delta, clamping at 0 like the formula does.
function M.shift_mult(mult, delta)
  if type(mult) ~= "number" or type(delta) ~= "number" then return nil end
  local m = mult + delta
  if m < 0 then m = 0 end
  return m
end

-- ---------------------------------------------------------------------
-- adjust_bonus — an observed (level, bonus) re-read under the modifiers.
-- Backs M out of the observation (midpoint of its floor interval, so the
-- unmodified reading round-trips exactly), shifts it, and re-applies R.
-- Returns (adjusted_bonus, adjusted_mult); the bonus comes back unchanged
-- when no modified stat feeds the skill. nil when it can't be computed.
-- ---------------------------------------------------------------------
function M.adjust_bonus(level, bonus, code, stats, mods)
  if type(level) ~= "number" or type(bonus) ~= "number" then return nil end
  local r = M.raw_level_bonus(level)
  if not r then return nil end
  if r <= 0 then return bonus, nil end           -- level 0: bonus is 0 regardless
  local mult = (bonus + 0.5) / r
  if not M.affects(code, mods) then return bonus, mult end
  local delta = M.mult_delta(code, stats, mods)
  if not delta then return nil end
  local m2 = M.shift_mult(mult, delta)
  return math.floor(m2 * r), m2
end

-- ---------------------------------------------------------------------
-- describe — the "assuming …" banner text for a modifier set, e.g.
-- "+2 Int (14→16), +3 Con (12→15)". Stat values are shown when `stats`
-- carries them. Order is canonical C/D/I/S/W.
-- ---------------------------------------------------------------------
function M.describe(mods, stats)
  local parts = {}
  for _, letter in ipairs(M.ORDER) do
    local d = mods and mods[letter]
    if d then
      local s = M.STATS[letter]
      local txt = string.format("%s%d %s", d >= 0 and "+" or "", d, s.label)
      local v = type(stats) == "table" and stats[s.name] or nil
      if type(v) == "number" then
        txt = txt .. string.format(" (%d→%d)", v, v + d)
      end
      parts[#parts + 1] = txt
    end
  end
  return table.concat(parts, ", ")
end

-- Signed delta text for display next to an adjusted number: "+11", "-3".
function M.signed(n)
  return string.format("%s%d", n >= 0 and "+" or "-", math.abs(n))
end

return M
