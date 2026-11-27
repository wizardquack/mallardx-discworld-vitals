-- Behaviour tests for src/guild_primaries.lua.
-- Run from project root: `lua tests/guild_primaries_test.lua`.

package.path = "./src/?.lua;" .. package.path
local gp         = require("guild_primaries")
local skill_data = require("skill_data")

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

local function size(set)
  local n = 0
  for _ in pairs(set) do n = n + 1 end
  return n
end

-- ---------------------------------------------------------------------
-- The data itself
-- ---------------------------------------------------------------------
test("every specialisation has fifteen primaries", function()
  for gkey, g in pairs(gp.GUILDS) do
    if g.specs then
      for skey in pairs(g.specs) do
        local r = gp.lookup(gkey, skey)
        eq(r.spec, skey, gkey .. " spec matched by its own key")
        eq(size(r.set), 15, gkey .. "/" .. skey)
      end
    end
  end
end)

test("single-set guilds: priests 14, witches and adventurers 15, fools 13 fixed", function()
  eq(size(gp.lookup("priests").set), 14, "priests")
  eq(size(gp.lookup("witches").set), 15, "witches")
  eq(size(gp.lookup("adventurers").set), 15, "adventurers")
  eq(size(gp.lookup("fools").set), 13, "fools")
end)

test("every primary is a skill we know", function()
  local function check(list)
    for _, s in ipairs(list or {}) do
      assert(skill_data.STAT_CODES[s], "unknown skill " .. s)
    end
  end
  for _, g in pairs(gp.GUILDS) do
    check(g.skills)
    for _, sp in pairs(g.specs or {}) do check(sp.skills) end
  end
  check(gp.FOOLS_CHOICES)
end)

-- ---------------------------------------------------------------------
-- Matching GMCP strings
-- ---------------------------------------------------------------------
test("the observed wire values: wizards / red", function()
  local r = gp.lookup("wizards", "red")
  eq(r.guild, "wizards", "guild")
  eq(r.spec, "red", "spec")
  eq(r.partial, false, "complete")
  assert(r.set["magic.items.scroll"], "red has scroll")
  assert(not r.set["magic.methods.elemental.fire"], "red lacks fire")
end)

test("loose names: case, punctuation, plurals, hedge and full order names", function()
  eq(gp.lookup("Wizards' Guild", "Hedge Red").spec, "red", "hedge red")
  eq(gp.lookup("wizard", "Mrs. Widgery's Lodgers").spec, "red", "lodgers")
  eq(gp.lookup("wizards", "The Order of Midnight").spec, "grey", "midnight")
  eq(gp.lookup("wizards", "The Ancient Order of the Dynastic Crescent").spec, "red", "klatchian")
  eq(gp.lookup("Thieves' Guild", "Muggers").spec, "mugger", "muggers")
  eq(gp.lookup("warriors", "Palace Guard").spec, "palace guards", "singular")
  eq(gp.lookup("assassins", "Ankh-Morpork Guild of Assassins").spec, "conlegium sicariorum", "AM")
end)

test("an unknown guild is nil", function()
  local r, why = gp.lookup("knitters", "purl")
  eq(r, nil, "no result")
  eq(why, "unknown_guild", "reason")
  eq(gp.lookup(nil, nil), nil, "nil guild")
end)

test("no specialisation yet: only what every specialisation shares", function()
  local r = gp.lookup("wizards", "")
  eq(r.partial, true, "partial")
  eq(r.reason, "no_spec", "reason")
  assert(r.set["magic.points"], "shared by all orders")
  assert(r.set["magic.methods.physical.binding"], "shared by all orders")
  assert(not r.set["magic.items.scroll"], "not every order has scroll")
  eq(gp.lookup("wizards", "purple").reason, "unknown_spec", "unrecognised")
end)

test("assassins without a spec keep their seven shared primaries", function()
  local r = gp.lookup("assassins", nil)
  assert(r.set["covert.items.weapons"], "base primary")
  eq(size(r.set), 7, "base only (the specs share nothing more)")
end)

test("priests ignore the god; fools are flagged as incomplete", function()
  eq(size(gp.lookup("priests", "Pishe").set), 14, "any god")
  eq(gp.lookup("priests", "Pishe").partial, false, "complete")
  eq(gp.lookup("fools").reason, "fools_choice", "fools")
end)

-- ---------------------------------------------------------------------
-- Overrides
-- ---------------------------------------------------------------------
test("overrides add and remove without touching the input", function()
  local base = { a = true, b = true }
  local out = gp.apply_overrides(base, { add = { c = true }, rm = { a = true } })
  eq(out.a, nil, "removed")
  eq(out.c, true, "added")
  eq(base.a, true, "input untouched")
  eq(size(gp.apply_overrides(nil, { add = { x = true } })), 1, "nil base")
  eq(gp.is_primary(out, "b"), true, "is_primary")
  eq(gp.is_primary(nil, "b"), false, "nil set")
end)

print(string.format("\n%d tests passed", passed))
