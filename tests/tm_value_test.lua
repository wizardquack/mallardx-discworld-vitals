-- Behaviour tests for src/tm_value.lua.
-- Run from project root: `lua tests/tm_value_test.lua`.

package.path = "./src/?.lua;" .. package.path
local tv   = require("tm_value")
local cost = require("cost")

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

-- An exact history row: `levels` gained at `ts`, ending at to_level/to_bonus.
local function inc(ts, skill, levels, to_level, to_bonus, bonus_delta)
  return { ts = ts, skill = skill, levels = levels, to_level = to_level,
           to_bonus = to_bonus, bonus_delta = bonus_delta }
end

-- What a drop paying for `i` exactly at an optimal teacher's price looks like.
local function paid_drop(t, i)
  local _, _, value = tv.increase_price(i)
  return { t = t, amount = value }
end

-- ---------------------------------------------------------------------
-- Pricing
-- ---------------------------------------------------------------------
test("a level's value is an optimal teacher's price", function()
  local lo, hi, value = tv.level_price(400, 300)
  local cetb = cost.capped_teaching_bonus(300, math.huge, true)
  eq(value, cost.teach_cost_per_level(400, 300, cetb), "value")
  eq(hi, cost.self_teach_cost_per_level(400, 300), "self-teach is the ceiling")
  eq(lo, value, "no guild past 300")
  assert(value < hi, "optimal teacher is cheaper than self-teaching")
end)

test("below 300 the floor allows for a guild advance", function()
  local lo, _, value = tv.level_price(100, 150)
  eq(lo, math.min(value, cost.guild_advance_cost(100)), "floor")
end)

test("a multi-level increase sums its levels", function()
  local _, _, v1 = tv.level_price(200, 180)
  local _, _, v2 = tv.level_price(201, 181)
  local _, _, total = tv.increase_price(inc(0, "x", 2, 202, 182, 2))
  eq(total, v1 + v2, "two levels")
end)

-- ---------------------------------------------------------------------
-- Classification
-- ---------------------------------------------------------------------
test("a single level with no drop is a TM", function()
  local tms = tv.classify({ inc(1000, "magic.spells.special", 1, 431, 300, 1) }, {})
  eq(#tms, 1, "tms")
  eq(tms[1].skill, "magic.spells.special", "skill")
  eq(tms[1].level, 431, "level gained")
  local _, _, value = tv.level_price(430, 299)
  eq(tms[1].value, value, "priced before the level")
end)

test("language skills are never TMs", function()
  local lang = inc(1000, "spoken Dwarfish", 1, 19)
  local tms, paid = tv.classify({ lang }, {})
  eq(#tms, 0, "tms")
  eq(#paid, 0, "paid")
end)

test("a language level can't claim a drop from a real advance", function()
  -- Same price range as the language level, but the language level sits
  -- nearer the drop: if it took part it would win, and the advance would
  -- read as a TM.
  local adv  = inc(1000, "magic.spells.special", 1, 101, 0, 0)
  local lang = inc(1090, "written Brindisian", 1, 101)
  local tms, paid = tv.classify({ adv, lang }, { paid_drop(1100, adv) })
  eq(#tms, 0, "tms")
  eq(#paid, 1, "paid")
  eq(paid[1].inc.skill, "magic.spells.special", "the advance keeps its drop")
end)

test("multi-level increases are never TMs, paid or not", function()
  local tms = tv.classify({ inc(1000, "fighting.range.fired", 50, 150, 120, 40) }, {})
  eq(#tms, 0, "tms")
end)

test("a single level with a matching drop was paid for", function()
  local i = inc(1000, "x", 1, 401, 300, 1)
  local tms, paid = tv.classify({ i }, { paid_drop(1030, i) })
  eq(#tms, 0, "tms")
  eq(#paid, 1, "paid")
end)

test("a drop seen long after (idle after advancing) still pays", function()
  local i = inc(1000, "x", 1, 401, 300, 1)
  local tms = tv.classify({ i }, { paid_drop(1000 + 40 * 60, i) })
  eq(#tms, 0, "tms")
end)

test("a drop the wrong size doesn't pay", function()
  local i = inc(1000, "x", 1, 401, 300, 1)
  local d = paid_drop(1010, i)
  local tms = tv.classify({ i }, { { t = d.t, amount = d.amount * 20 } })
  eq(#tms, 1, "a 20-level-sized drop is someone else's")
end)

test("a drop outside the window doesn't pay", function()
  local i = inc(10000, "x", 1, 401, 300, 1)
  local tms = tv.classify({ i }, {
    paid_drop(10000 - tv.DROP_BEFORE - 1, i),
    paid_drop(10000 + tv.DROP_AFTER + 1, i),
  })
  eq(#tms, 1, "tms")
end)

test("a neighbouring advance keeps its own drop", function()
  -- A 4-level advance, then a TM 166s later in another skill. The drop
  -- lands between them; it can only be the advance's.
  local adv = inc(1000, "people.teaching.magic", 4, 748, 500, 4)
  local tm  = inc(1166, "magic.methods.physical.healing", 1, 287, 250, 1)
  local tms, paid = tv.classify({ adv, tm }, { paid_drop(1052, adv) })
  eq(#tms, 1, "tms")
  eq(tms[1].skill, "magic.methods.physical.healing", "the TM")
  eq(paid[1].inc, adv, "the advance paid")
end)

test("nearest pairs settle first", function()
  -- Two single levels of the same skill a minute apart, one drop that fits
  -- either: the closer increase was the paid one.
  local a = inc(1000, "x", 1, 401, 300, 1)
  local b = inc(1060, "x", 1, 402, 301, 1)
  local tms = tv.classify({ a, b }, { paid_drop(1065, b) })
  eq(#tms, 1, "tms")
  eq(tms[1].level, 401, "the earlier one was the TM")
end)

test("string columns from the database are coerced", function()
  local tms = tv.classify({ { ts = "1000", skill = "x", levels = "1", to_level = "401",
                              to_bonus = "300", bonus_delta = "1" } }, {})
  eq(tms[1].ts, 1000, "ts")
  eq(tms[1].level, 401, "level")
end)

test("reach reads enough that a narrowed classify matches a full one", function()
  -- The window starts at 100000. The advance is stamped before it, close
  -- enough to claim the drop nearest the TM, so it has to be read.
  local from = 100000
  local adv  = inc(from - tv.DROP_AFTER - 200, "a", 1, 401, 300, 1)
  local tm   = inc(from + 100, "b", 1, 401, 300, 1)
  local old  = inc(from - 90000, "c", 1, 401, 300, 1)
  local drop = paid_drop(from - 250, adv)
  local incs, drops = { old, adv, tm }, { drop, paid_drop(from - 90000 + 5, old) }

  local drop_lo, drop_hi, inc_lo, inc_hi = tv.reach(from, nil)
  eq(drop_hi, nil, "no upper bound on drops")
  eq(inc_hi, nil, "no upper bound on increases")
  local near_incs, near_drops = {}, {}
  for _, i in ipairs(incs) do
    if i.ts >= inc_lo then near_incs[#near_incs + 1] = i end
  end
  for _, d in ipairs(drops) do
    if d.t >= drop_lo then near_drops[#near_drops + 1] = d end
  end
  eq(#near_incs, 2, "the long-gone increase isn't read")
  eq(#near_drops, 1, "the long-gone drop isn't read")

  local function in_window(tms)
    local out = {}
    for _, t in ipairs(tms) do
      if t.ts >= from then out[#out + 1] = t.skill end
    end
    return table.concat(out, ",")
  end
  eq(in_window(tv.classify(near_incs, near_drops)), in_window(tv.classify(incs, drops)),
     "same TMs in the window")
end)

test("TMs come back oldest first", function()
  local tms = tv.classify({ inc(3000, "b", 1, 10, 10, 1), inc(1000, "a", 1, 10, 10, 1) }, {})
  eq(tms[1].skill, "a", "first")
  eq(tms[2].skill, "b", "second")
end)

-- ---------------------------------------------------------------------
-- Primaries
-- ---------------------------------------------------------------------
test("a primary TM below 300 is worth the guild price", function()
  local lo, _, value = tv.level_price(100, 150, true)
  eq(value, cost.guild_advance_cost(100), "guild price")
  eq(lo, value, "and that's the floor")
end)

test("a primary at 300 or more is back to the optimal price", function()
  local _, _, unknown = tv.level_price(300, 250)
  local _, _, value = tv.level_price(300, 250, true)
  eq(value, unknown, "no guild teaching from 300")
end)

test("a known non-primary never matches a guild-priced drop", function()
  local lo_unknown = tv.level_price(100, 150)
  local lo_non, _, value = tv.level_price(100, 150, false)
  eq(lo_unknown, cost.guild_advance_cost(100), "unknown allows guild")
  eq(lo_non, value, "non-primary floor is the optimal price")
  assert(lo_non > lo_unknown, "guild was the cheaper floor")
end)

test("classify prices TMs by the primary predicate", function()
  local is_primary = function(skill) return skill == "p" end
  local tms = tv.classify({ inc(1000, "p", 1, 101, 151, 1), inc(2000, "n", 1, 101, 151, 1) },
                          {}, is_primary)
  eq(tms[1].value, cost.guild_advance_cost(100), "primary at guild price")
  local _, _, optimal = tv.level_price(100, 150)
  eq(tms[2].value, optimal, "non-primary at optimal price")
end)

test("classify won't pay a non-primary with a guild-priced drop", function()
  local i = inc(1000, "n", 1, 101, 151, 1)
  local drop = { t = 1030, amount = cost.guild_advance_cost(100) }
  local tms, paid = tv.classify({ i }, { drop })
  eq(#paid, 1, "unknown primaries: the guild drop pays it")
  tms, paid = tv.classify({ i }, { drop }, function() return false end)
  eq(#paid, 0, "known non-primary: it doesn't")
  eq(#tms, 1, "so it's a TM")
end)

print(string.format("\n%d tests passed", passed))
