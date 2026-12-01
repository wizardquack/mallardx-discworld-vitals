-- Behaviour tests for src/stat_mods.lua.
-- Run from project root: `lua tests/stat_mods_test.lua`.

package.path = "./src/?.lua;" .. package.path
local sm = require("stat_mods")

local passed = 0
local function test(name, fn)
  local ok, err = pcall(fn)
  if ok then
    passed = passed + 1
    print("PASS: " .. name)
  else
    print("FAIL: " .. name .. " — " .. tostring(err))
    os.exit(1)
  end
end

local function eq(got, want, ctx)
  assert(got == want,
    (ctx or "value") .. ": expected " .. tostring(want) .. ", got " .. tostring(got))
end

-- Direct stat-formula bonus, independent of the delta path, for cross-checks.
local function direct_bonus(level, values)
  local p = 1
  for _, v in ipairs(values) do p = p * v end
  local m = math.log(p) / 9.8 - 0.25
  if m < 0 then m = 0 end
  return math.floor(m * sm.raw_level_bonus(level))
end

local STATS = { constitution = 12, dexterity = 13, intelligence = 12,
                strength = 14, wisdom = 18 }

-- ---------------------------------------------------------------------
-- parse
-- ---------------------------------------------------------------------

test("parse: no modifiers → nil mods, args untouched", function()
  local mods, rest, err = sm.parse("fi.me.sw 550")
  eq(mods, nil, "mods"); eq(rest, "fi.me.sw 550", "rest"); eq(err, nil, "err")
end)

test("parse: separate tokens, mixed case, anywhere in the args", function()
  local mods, rest = sm.parse("+2i fire +3C tm")
  eq(mods.i, 2, "i"); eq(mods.c, 3, "c"); eq(rest, "fire tm", "rest")
end)

test("parse: chained tokens and repeats sum", function()
  local mods, rest = sm.parse("ma.me +2i+3c +1i -1d")
  eq(mods.i, 3, "i"); eq(mods.c, 3, "c"); eq(mods.d, -1, "d"); eq(rest, "ma.me", "rest")
end)

test("parse: only modifiers → empty rest", function()
  local mods, rest = sm.parse("  +2w  ")
  eq(mods.w, 2, "w"); eq(rest, "", "rest")
end)

test("parse: unknown stat letter is an error", function()
  local mods, rest, err = sm.parse("fire +2x")
  eq(mods, nil, "mods"); eq(rest, nil, "rest")
  assert(err and err:find("unknown stat 'x'"), "err: " .. tostring(err))
end)

test("parse: malformed modifier is an error", function()
  local _, _, err = sm.parse("+2")
  assert(err and err:find("can't read modifier"), "err: " .. tostring(err))
  _, _, err = sm.parse("+2i3")
  assert(err and err:find("can't read modifier"), "err: " .. tostring(err))
end)

test("parse: plain numbers and skill names are not modifiers", function()
  local mods, rest = sm.parse("ma.sp.of 300 tm")
  eq(mods, nil, "mods"); eq(rest, "ma.sp.of 300 tm", "rest")
end)

-- ---------------------------------------------------------------------
-- apply_stats
-- ---------------------------------------------------------------------

test("apply_stats: moves only modified stats, leaves input alone", function()
  local out = sm.apply_stats(STATS, { i = 2, d = -1 })
  eq(out.intelligence, 14, "int"); eq(out.dexterity, 12, "dex")
  eq(out.wisdom, 18, "wis"); eq(STATS.intelligence, 12, "input untouched")
end)

test("apply_stats: refuses a stat at or below 0", function()
  local out, err = sm.apply_stats(STATS, { d = -13 })
  eq(out, nil, "out")
  assert(err and err:find("Dex 13 %-13 would be 0"), "err: " .. tostring(err))
end)

test("apply_stats: no stats → error", function()
  local out, err = sm.apply_stats(nil, { i = 2 })
  eq(out, nil, "out"); eq(err, "no stats", "err")
end)

-- ---------------------------------------------------------------------
-- affects / mult_delta
-- ---------------------------------------------------------------------

test("affects: only stats in the code, non-zero deltas", function()
  eq(sm.affects("IIWWW", { i = 2 }), true, "int skill")
  eq(sm.affects("IIWWW", { c = 3 }), false, "con on int/wis skill")
  eq(sm.affects("IIWWW", { i = 0 }), false, "zero delta")
  eq(sm.affects(nil, { i = 2 }), false, "unknown code")
end)

test("mult_delta: weighted by slot count", function()
  local d = sm.mult_delta("IIIWW", STATS, { i = 2 })
  local want = 3 * math.log(14 / 12) / 9.8
  assert(math.abs(d - want) < 1e-12, "got " .. d)
  eq(sm.mult_delta("IIIWW", STATS, { c = 3 }), 0, "unaffected")
end)

-- ---------------------------------------------------------------------
-- adjust_bonus — cross-checked against the direct stat formula
-- ---------------------------------------------------------------------

test("adjust_bonus: unaffected skill round-trips exactly", function()
  for _, lvl in ipairs({ 1, 20, 37, 100, 301 }) do
    local b = direct_bonus(lvl, { 12, 12, 18, 18, 18 })
    local adj = sm.adjust_bonus(lvl, b, "IIWWW", STATS, { c = 3 })
    eq(adj, b, "level " .. lvl)
  end
end)

test("adjust_bonus: worked example 216 at level 100, +2 Int", function()
  -- Int 12, Wis 18 on IIWWW at level 100 is the published 216.
  eq(direct_bonus(100, { 12, 12, 18, 18, 18 }), 216, "baseline")
  local adj = sm.adjust_bonus(100, 216, "IIWWW", STATS, { i = 2 })
  local want = direct_bonus(100, { 14, 14, 18, 18, 18 })
  assert(math.abs(adj - want) <= 1, string.format("adj %d vs direct %d", adj, want))
  assert(adj > 216, "a buff raises the bonus")
end)

test("adjust_bonus: tracks the direct formula across levels and buffs", function()
  local cases = {
    { code = "CCCCS", mods = { c = 3 }, base = { 12, 12, 12, 12, 14 },
      buffed = { 15, 15, 15, 15, 14 } },
    { code = "DIIII", mods = { i = 2, d = -1 }, base = { 13, 12, 12, 12, 12 },
      buffed = { 12, 14, 14, 14, 14 } },
  }
  for _, c in ipairs(cases) do
    for _, lvl in ipairs({ 5, 30, 55, 150, 400 }) do
      local b = direct_bonus(lvl, c.base)
      local adj = sm.adjust_bonus(lvl, b, c.code, STATS, c.mods)
      local want = direct_bonus(lvl, c.buffed)
      assert(math.abs(adj - want) <= 1,
        string.format("%s L%d: adj %d vs direct %d", c.code, lvl, adj, want))
    end
  end
end)

test("adjust_bonus: level 0 stays 0", function()
  eq(sm.adjust_bonus(0, 0, "IIWWW", STATS, { i = 2 }), 0, "level 0")
end)

test("adjust_bonus: impossible stat change → nil", function()
  eq(sm.adjust_bonus(100, 216, "IIWWW", STATS, { i = -12 }), nil, "int to 0")
end)

test("level_for_bonus matches discworld-vitals' bonus.lua", function()
  package.path = "./src/?.lua;" .. package.path
  local ok, bonus = pcall(require, "bonus")
  if not ok then return end   -- magic's copy has no bonus.lua to compare to
  for _, m in ipairs({ 0.9, 1.21, 1.6 }) do
    for _, t in ipairs({ 1, 50, 100, 175, 240, 300, 512 }) do
      eq(sm.level_for_bonus(t, m), bonus.level_for_bonus(t, m),
        string.format("mult %.2f target %d", m, t))
    end
  end
end)

-- ---------------------------------------------------------------------
-- describe / signed
-- ---------------------------------------------------------------------

test("describe: canonical order with before→after values", function()
  eq(sm.describe({ i = 2, c = 3 }, STATS), "+3 Con (12→15), +2 Int (12→14)", "with stats")
  eq(sm.describe({ d = -1 }, nil), "-1 Dex", "without stats")
end)

test("signed", function()
  eq(sm.signed(11), "+11"); eq(sm.signed(-3), "-3"); eq(sm.signed(0), "+0")
end)

print(string.format("\n%d tests passed", passed))
