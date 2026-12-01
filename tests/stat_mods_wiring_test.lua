-- Wiring tests for stat modifiers (+2i, -1d, ...) on /skill and /goals,
-- run against the real main.lua on stubbed host APIs (harness from
-- tests/char_wiring_test.lua). Run from project root:
-- `lua tests/stat_mods_wiring_test.lua`.

package.path = "./src/?.lua;" .. package.path
local char_sheet = require("char_sheet")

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
  local host = { gmcp = {}, info = {}, notes = {}, commands = {}, triggers = {}, clicks = {},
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
    span = function(text, style)
      assert(type(text) == "string" and text ~= "", "empty span")
      if type(style) == "table" and style.on_click then
        host.clicks[text] = style.on_click
      end
      return text
    end,
    note = function(...)
      local parts = {}
      for i = 1, select("#", ...) do parts[#parts + 1] = tostring((select(i, ...))) end
      host.notes[#host.notes + 1] = table.concat(parts)
    end,
    command = function(name, fn) host.commands[name] = fn end,
    trigger = function(pattern, fn) host.triggers[#host.triggers + 1] = { pattern, fn } end,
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
  -- Fire every trigger whose pattern is `pattern` with captures `caps`.
  function host.fire(pattern, caps)
    for _, t in ipairs(host.triggers) do
      if t[1] == pattern then t[2](caps) end
    end
  end
  return host
end

-- Quack's skills: branches are their children's average, as skills raw
-- reports them.
local function quack_skills()
  return {
    saved_at = os.time(),
    level = { ["magic"] = 250, ["magic.spells"] = 300, ["magic.spells.offensive"] = 400,
              ["magic.spells.defensive"] = 200, ["magic.items"] = 150,
              ["magic.items.scroll"] = 150, ["fighting"] = 120,
              ["fighting.melee"] = 120, ["fighting.melee.sword"] = 120,
              ["covert"] = 5, ["covert.points"] = 5 },
    bonus = { ["magic.spells.offensive"] = 420, ["magic.spells.defensive"] = 260,
              ["magic.items.scroll"] = 220, ["fighting.melee.sword"] = 200,
              ["covert.points"] = 20 },
  }
end

local function quack(stored)
  stored = stored or {}
  stored["skills/quack"] = stored["skills/quack"] or quack_skills()
  local host = boot(stored)
  host.login({ name = "quack", guild = "wizards", guildspec = "red" })
  return host
end

local STATS = { saved_at = os.time(), stats = {
  constitution = 14, dexterity = 13, intelligence = 18, strength = 16, wisdom = 17 } }

local function with_stats()
  return quack({ ["stats/quack"] = STATS })
end

test("/skill +2i shows the banner, modified bonus and its change", function()
  local out = with_stats().run("skill", "ma.sp.of +2i")
  assert(out:find("assuming +2 Int (18→20)", 1, true), out)
  local b = tonumber(out:match("bonus (%d+) %(%+%d+%)"))
  assert(b and b > 420, "modified bonus above the observed 420: " .. out)
  assert(out:find("intelligence ×2 (20 +2)", 1, true), "contribution shows moved stat: " .. out)
end)

test("/skill with a target reads it under the modifiers", function()
  local host = with_stats()
  local plain = host.run("skill", "ma.sp.of 500")
  local buffed = host.run("skill", "ma.sp.of 500 +3i+2w")
  local lp = tonumber(plain:match("bonus 500 corresponds to : level%s+(%d+)"))
  local lb = tonumber(buffed:match("bonus 500 corresponds to : level%s+(%d+)"))
  assert(lp and lb and lb < lp, "fewer levels needed buffed: " .. tostring(lp) .. " / " .. tostring(lb))
end)

test("/skill on an unaffected skill says so and leaves the bonus alone", function()
  local out = with_stats().run("skill", "fi.me.sw +2i")
  assert(out:find("no effect on this skill", 1, true), out)
  assert(out:find("bonus 200", 1, true) and not out:find("bonus 200 (", 1, true), out)
end)

test("/skill modifiers without stats point at /stats-refresh", function()
  local out = quack().run("skill", "ma.sp.of +2i")
  assert(out:find("stat modifiers need your stats", 1, true), out)
  assert(out:find("/stats-refresh", 1, true), out)
end)

test("/skill rejects bad modifiers and stats driven to 0", function()
  local host = with_stats()
  assert(host.run("skill", "ma.sp.of +2x"):find("unknown stat 'x'", 1, true))
  assert(host.run("skill", "ma.sp.of -18i"):find("would be 0", 1, true))
end)

test("/goals +2i re-plans with deltas against the unmodified plan", function()
  local host = with_stats()
  host.store["goals/quack"] = { goals = {
    { skill = "magic.spells.offensive", type = "bonus", value = 600,
      start_level = 400, start_bonus = 420 },
    { skill = "fighting.melee.sword", type = "level", value = 150,
      start_level = 120, start_bonus = 200 },
  } }
  local out = host.run("goals", "+2i")
  assert(out:find("assuming +2 Int (18→20)", 1, true), out)
  assert(out:find("xp (optimal)", 1, true) and out:find("vs. unmodified", 1, true), out)
  assert(out:match("bonus%s+%d+ %(%+%d+%) → 600"), "bonus goal shows its change: " .. out)
  assert(out:match("~[%d.]+[kMB]? xp %(%-[%d.]+[kMB]?%)"), "cost delta shown: " .. out)
  -- The plain view has none of it.
  local plain = host.run("goals")
  assert(not plain:find("assuming", 1, true), plain)
  -- /goal list takes them too.
  assert(host.run("goal", "list +2i"):find("assuming +2 Int", 1, true))
end)

print(string.format("\n%d stat_mods wiring tests passed.", passed))
