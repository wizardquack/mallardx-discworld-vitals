-- Behaviour tests for src/char_sheet.lua.
-- Run from project root: `lua tests/char_sheet_test.lua`.

package.path = "./src/?.lua;" .. package.path
local cs       = require("char_sheet")
local cost     = require("cost")
local forecast = require("forecast")
local planner  = require("planner")
local bonus    = require("bonus")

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

-- A small tree: branches carry the average of their children, as
-- `skills raw` reports them.
local SNAP = {
  level = {
    ["fighting"] = 105, ["fighting.melee"] = 105,
    ["fighting.melee.sword"] = 200, ["fighting.melee.dagger"] = 10,
    ["magic"] = 300, ["magic.points"] = 300,
    ["covert"] = 0, ["covert.points"] = 0,
  },
  bonus = {
    ["fighting.melee.sword"] = 250, ["fighting.melee.dagger"] = 40,
    ["magic.points"] = 330, ["covert.points"] = 0,
  },
}

-- ---------------------------------------------------------------------
-- Tree shape
-- ---------------------------------------------------------------------
test("leaves are the paths nothing extends", function()
  local l = cs.leaves(SNAP.level)
  eq(l["fighting.melee.sword"], true, "leaf")
  eq(l["magic.points"], true, "leaf")
  eq(l["fighting.melee"], nil, "branch")
  eq(l["magic"], nil, "tree")
end)

test("under matches a node and its descendants only", function()
  eq(cs.under("magic.points", "magic"), true, "child")
  eq(cs.under("magic", "magic"), true, "itself")
  eq(cs.under("magical", "magic"), false, "prefix isn't a parent")
  eq(cs.under("anything", nil), true, "root")
end)

-- ---------------------------------------------------------------------
-- Guild level
-- ---------------------------------------------------------------------
test("guild level is the floored average, missing primaries as 0", function()
  local levels = { a = 300, b = 301, c = 0 }
  eq(cs.guild_level(levels, { a = true, b = true }), 300, "floor of 300.5")
  eq(cs.guild_level(levels, { a = true, b = true, d = true }), 200, "d counts as 0")
  eq(cs.guild_level(levels, {}), nil, "no primaries")
end)

test("levels_at walks back through exact and inferred rows", function()
  local levels = { a = 120, b = 50 }
  local rows = {
    { skill = "a", from_level = 110, to_level = 120, ts = 2000 },
    { skill = "a", from_level = 100, to_level = 110, t_lo = 800, t_hi = 1200 },  -- mid 1000
    { skill = "b", from_level = 40,  to_level = 50,  ts = 500 },
  }
  local at = cs.levels_at(levels, rows, 1500)
  eq(at.a, 110, "before the exact row")
  eq(at.b, 50, "b's change was earlier")
  eq(cs.levels_at(levels, rows, 900).a, 100, "before the inferred midpoint")
  eq(cs.levels_at(levels, rows, 3000).a, 120, "after everything")
  eq(cs.levels_at(levels, rows, 0, { c = true }).c, 0, "an unknown primary is 0")
  eq(cs.history_start(rows), 500, "earliest row")
end)

-- ---------------------------------------------------------------------
-- Lifetime xp
-- ---------------------------------------------------------------------
test("only levelled leaves are priced, along the cheapest path", function()
  local c, unpriced = cs.skill_costs(SNAP, nil, nil)
  eq(c["fighting.melee"], nil, "branches aren't bought")
  eq(c["covert.points"], nil, "level 0 costs nothing")
  eq(#unpriced, 0, "all priced")
  local m = bonus.derive_multiplicator(200, 250)
  local want = forecast.cost_to_target(m, 0, 200, planner.scenarios_for(false)[1].methods)
  eq(c["fighting.melee.sword"], want.total_xp, "sword")
end)

test("a primary is priced with the guild below 300", function()
  local plain = cs.skill_costs(SNAP, nil, nil)
  local prim = cs.skill_costs(SNAP, { ["fighting.melee.sword"] = true }, nil)
  assert(prim["fighting.melee.sword"] < plain["fighting.melee.sword"], "guild is cheaper")
  local guild = 0
  for l = 0, 199 do guild = guild + cost.guild_advance_cost(l) end
  assert(prim["fighting.melee.sword"] <= guild, "no dearer than all-guild")
end)

test("a leaf with no bonus and no stats is listed as unpriced", function()
  local _, unpriced = cs.skill_costs({ level = { ["x.y"] = 50 }, bonus = {} }, nil, nil)
  eq(unpriced[1], "x.y", "unpriced")
end)

test("breakdown groups xp by child, biggest first", function()
  local c = cs.skill_costs(SNAP, nil, nil)
  local rows, total = cs.breakdown(SNAP.level, c, nil)
  eq(#rows, 2, "two trees with xp")
  assert(rows[1].xp >= rows[2].xp, "sorted")
  eq(total, rows[1].xp + rows[2].xp, "total")
  local f = rows[1].path == "fighting" and rows[1] or rows[2]
  eq(f.leaves, 2, "fighting's priced leaves")
  eq(f.branch, true, "has children")

  local sub, sub_total = cs.breakdown(SNAP.level, c, "fighting.melee")
  eq(#sub, 2, "two weapons")
  eq(sub[1].path, "fighting.melee.sword", "biggest first")
  eq(sub[1].branch, false, "a leaf")
  eq(sub[1].level, 200, "level carried")
  eq(sub_total, f.xp, "same total either way")
end)

-- ---------------------------------------------------------------------
-- Level spread
-- ---------------------------------------------------------------------
test("bands run from 100 to the highest, gaps included", function()
  local b = cs.level_bands({ a = 50, b = 150, c = 420, d = 0, ["e.f"] = 120, e = 1 })
  eq(b.below, 1, "a under 100 (d is 0, e is a branch)")
  eq(#b.bands, 4, "100s..400s")
  eq(b.bands[1].count, 2, "100s")
  eq(b.bands[2].count, 0, "200s empty but shown")
  eq(b.bands[4].count, 1, "400s")
  eq(#cs.level_bands({ a = 5 }).bands, 0, "nothing over 100")
end)

-- ---------------------------------------------------------------------
-- Age
-- ---------------------------------------------------------------------
test("parses score's age line", function()
  local secs, logins = cs.parse_age_line(
    "You are 213 days, 6 hours, 2 minutes and 35 seconds old and have logged in 2400 times.")
  eq(secs, 213 * 86400 + 6 * 3600 + 2 * 60 + 35, "seconds")
  eq(logins, 2400, "logins")
  eq(cs.parse_age_line("You are 1 year, 1 day and 1 second old and have logged in 1 time."),
     365 * 86400 + 86400 + 1, "singulars and a year")
end)

test("ignores other people's and items' ages", function()
  eq(cs.parse_age_line("2 days, 22 hours and 25 minutes old."), nil, "finger tail")
  eq(cs.parse_age_line("You are 3 fortnights old and have logged in 2 times."), nil, "bad unit")
  eq(cs.parse_age_line("Bob says: You are 2 days old and have logged in 3 times."), nil, "quoted")
end)

test("age now adds the time online since the reading", function()
  local sample = { age = 1000, at = 7200 + 1800 }        -- half way through an hour
  local rows = {
    { hour = 3600, online = 3600 },                       -- before: ignored
    { hour = 7200, online = 3600 },                       -- half counts
    { hour = 10800, online = 600 },
  }
  eq(cs.age_now(sample, rows), 1000 + 1800 + 600, "age now")
  eq(cs.age_now(nil, rows), nil, "no reading")
end)

-- ---------------------------------------------------------------------
-- Presentation helpers
-- ---------------------------------------------------------------------
test("bars and percentages", function()
  eq(cs.bar(1, 4), "████", "full")
  eq(cs.bar(0.5, 4), "██", "half")
  eq(cs.bar(0.0001, 4), "▏", "a sliver")
  eq(cs.bar(0, 4), "", "nothing")
  eq(cs.percent(51, 100), "51%", "percent")
  eq(cs.percent(0.5, 100), "<1%", "small")
  eq(cs.percent(0, 100), "0%", "zero")
end)

print(string.format("\n%d tests passed", passed))
