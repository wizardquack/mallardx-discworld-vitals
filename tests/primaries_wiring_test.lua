-- Wiring tests for guild primaries in main.lua, run against the real file on
-- stubbed host APIs: char.info's guild is remembered per character, and
-- /primaries, /skill and the planner all read the same set.
-- Run from project root: `lua tests/primaries_wiring_test.lua`.

package.path = "./src/?.lua;" .. package.path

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

local function sink()
  return setmetatable({}, {
    __index = function() return function() return sink() end end,
  })
end

local function copy(v)
  if type(v) ~= "table" then return v end
  local out = {}
  for k, x in pairs(v) do out[k] = copy(x) end
  return out
end

-- Boot main.lua on stubs. Spans render as their text and a note is the
-- concatenation of its spans, so tests can search the printed lines.
local function boot(stored)
  local host = { gmcp = {}, info = {}, notes = {}, commands = {},
                 store = stored or {} }
  gmcp = {
    on  = function(pkg, fn) host.gmcp[pkg] = fn end,
    get = function(path)
      local key = path:match("^char%.info%.(.+)$")
      return key and host.info[key] or nil
    end,
  }
  mxp = { on_entity = function() end, get_entity = function() end }
  settings = { get = function() return nil end, on = function() end }
  storage = {
    get    = function(k) return copy(host.store[k]) end,
    set    = function(k, v) host.store[k] = copy(v) end,
    delete = function(k) host.store[k] = nil end,
  }
  world  = { on = function() end }
  events = setmetatable({}, { __index = function() return function() return sink() end end })
  mud = setmetatable({
    span = function(text) return text end,
    note = function(...)
      local parts = {}
      for i = 1, select("#", ...) do parts[#parts + 1] = tostring((select(i, ...))) end
      host.notes[#host.notes + 1] = table.concat(parts)
    end,
    command = function(name, fn) host.commands[name] = fn end,
    command_prefix = function() return "/" end,
    every = function() return sink() end,
    delay = function(_, fn) fn(); return sink() end,
  }, { __index = function() return function() return sink() end end })

  dofile("src/main.lua")

  function host.login(info)
    host.info = info
    host.gmcp["char.info"]("char.info", info)
  end
  function host.run(cmd, args)
    host.notes = {}
    host.commands[cmd]({ args = args or "" })
    return table.concat(host.notes, "\n")
  end
  return host
end

-- Quack's skills: a few red-wizard primaries and one non-primary.
local function quack_skills()
  return {
    level = { ["magic.items.scroll"] = 120, ["magic.points"] = 395,
              ["magic.methods.elemental.fire"] = 120 },
    bonus = { ["magic.items.scroll"] = 200, ["magic.points"] = 420,
              ["magic.methods.elemental.fire"] = 200 },
  }
end

test("char.info's guild and guildspec are remembered per character", function()
  local host = boot()
  host.login({ name = "quack", guild = "wizards", guildspec = "red" })
  local rec = host.store["guild/quack"]
  eq(rec.guild, "wizards", "guild")
  eq(rec.guildspec, "red", "guildspec")
  local seen = rec.seen_at
  host.login({ name = "quack", guild = "wizards", guildspec = "red" })
  eq(host.store["guild/quack"].seen_at, seen, "unchanged frame doesn't rewrite")
end)

test("/primaries lists the guild's set with levels", function()
  local host = boot({ ["skills/quack"] = quack_skills() })
  host.login({ name = "quack", guild = "wizards", guildspec = "red" })
  local out = host.run("primaries")
  assert(out:find("Mrs. Widgery's Lodgers (Red)", 1, true), "order shown")
  assert(out:find("magic.items.scroll  ", 1, true), "red primary listed")
  assert(not out:find("magic.methods.elemental.fire", 1, true), "non-primary not listed")
  assert(out:find("14 of 15 below level 300", 1, true), "below-300 count: " .. out)
end)

test("/primaries add and rm correct the set, reset restores it", function()
  local host = boot({ ["skills/quack"] = quack_skills() })
  host.login({ name = "quack", guild = "wizards", guildspec = "red" })
  host.run("primaries", "add magic.methods.elemental.fire")
  host.run("primaries", "rm magic.items.scroll")
  local out = host.run("primaries")
  assert(out:find("magic.methods.elemental.fire", 1, true) and out:find("(added)", 1, true), "added")
  assert(out:find("removed: magic.items.scroll", 1, true), "removed")
  host.run("primaries", "reset")
  out = host.run("primaries")
  assert(not out:find("(added)", 1, true), "reset drops adds")
  assert(not out:find("removed:", 1, true), "reset drops removes")
end)

test("an unrecognised guild says so and still takes adds", function()
  local host = boot()
  host.login({ name = "honk", guild = "knitters", guildspec = "" })
  local out = host.run("primaries")
  assert(out:find("guild 'knitters' isn't one we know", 1, true), out)
  host.run("primaries", "add magic.points")
  assert(host.run("primaries"):find("magic.points", 1, true), "override listed")
end)

test("/skill tags a primary and prices its climb with the guild", function()
  -- Each boot replaces the global host stubs, so finish with one host
  -- before booting the next.
  local with = boot({ ["skills/quack"] = quack_skills() })
  with.login({ name = "quack", guild = "wizards", guildspec = "red" })
  local a = with.run("skill", "magic.items.scroll 200")
  local fire = with.run("skill", "magic.methods.elemental.fire 200")

  local without = boot({ ["skills/quack"] = quack_skills() })
  without.login({ name = "quack" })
  local b = without.run("skill", "magic.items.scroll 200")

  assert(a:find("·  primary", 1, true), "tagged primary")
  assert(not b:find("·  primary", 1, true), "untagged without a guild")
  assert(not fire:find("·  primary", 1, true), "non-primary untagged")
  assert(a ~= b, "guild advancement changes the quoted cost")
end)

test("/goals prices a primary goal with guild advancement", function()
  local function goals_out(info)
    local host = boot({ ["skills/quack"] = quack_skills(),
      ["goals/quack"] = { goals = { { skill = "magic.items.scroll", type = "level", value = 250 } } } })
    host.login(info)
    return host.run("goals")
  end
  local a = goals_out({ name = "quack", guild = "wizards", guildspec = "red" })
  local b = goals_out({ name = "quack" })
  assert(a:find("magic.items.scroll", 1, true), "goal shown")
  assert(a ~= b, "primary goal costs differ")
end)

print(string.format("\n%d tests passed", passed))
