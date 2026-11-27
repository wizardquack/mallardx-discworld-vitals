-- Wiring tests for /char in main.lua, run against the real file on stubbed
-- host APIs (no database, so the history and xp/hr lines stay out).
-- Run from project root: `lua tests/char_wiring_test.lua`.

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

test("/char shows guild level, lifetime xp by tree and the level spread", function()
  local out = quack().run("char")
  assert(out:find("Mrs. Widgery's Lodgers (Red)", 1, true), "guild in header")
  assert(out:find("guild level ", 1, true), "guild level")
  assert(out:find("lifetime xp  ~", 1, true), "lifetime total")
  local m, f = out:find("\n    magic", 1, false), out:find("\n    fighting", 1, false)
  assert(m and f and m < f, "magic listed before fighting: " .. out)
  assert(out:find("skills by level", 1, true), "bands")
  assert(out:find("age unknown", 1, true), "no age yet")
end)

test("guild level is the floored average of the red primaries", function()
  local out = quack().run("char")
  -- offensive 400, defensive 200, scroll 150; the other twelve are 0.
  assert(out:find("guild level " .. math.floor(750 / 15), 1, true), out)
end)

test("score's age line is captured and gives a lifetime xp/hr", function()
  local host = quack()
  host.fire(char_sheet.AGE_PATTERN, { age = "10 days, 2 hours and 5 seconds", logins = "12" })
  local rec = host.store["age/quack"]
  eq(rec.age, 10 * 86400 + 2 * 3600 + 5, "age stored")
  eq(rec.logins, 12, "logins")
  local out = host.run("char")
  assert(out:find("age 10d 2h", 1, true), out)
  assert(out:find("xp/hr lifetime", 1, true), "lifetime rate")
end)

test("an older age reading doesn't replace a newer one", function()
  local host = quack({ ["age/quack"] = { age = 500, at = os.time() + 1000 } })
  host.fire(char_sheet.AGE_PATTERN, { age = "1 day", logins = "1" })
  eq(host.store["age/quack"].age, 500, "kept")
end)

test("/char <tree> drills in, branches link further", function()
  local host = quack()
  local out = host.run("char", "ma")
  assert(out:find("·  magic", 1, true), "node in header")
  assert(out:find("    spells", 1, true) and out:find("    items", 1, true), out)
  assert(not out:find("guild level", 1, true), "overview-only lines left out")
  assert(host.clicks["spells"], "branch row links")
  host.notes = {}
  host.clicks["spells"]()
  local deeper = table.concat(host.notes, "\n")
  assert(deeper:find("offensive", 1, true) and deeper:find("level 400", 1, true), deeper)
end)

test("/char <alt> reads another character's snapshot", function()
  local host = quack({ ["skills/vespa"] = { level = { ["covert"] = 200, ["covert.points"] = 200 },
                                            bonus = { ["covert.points"] = 250 } } })
  local out = host.run("char", "Vespa")
  assert(out:find("char: Vespa", 1, true), out)
  assert(out:find("covert", 1, true), "vespa's tree")
  out = host.run("char", "vespa covert")
  assert(out:find("·  covert", 1, true), "alt + tree")
end)

test("unknown words and leaves say what to try", function()
  local out = quack().run("char", "zzz")
  assert(out:find("no tree, branch or character matches", 1, true), out)
  out = quack().run("char", "ma.sp.of")
  assert(out:find("skill ma.sp.of", 1, true), "points at /skill for a leaf")
end)

test("no snapshot yet points at refresh", function()
  local host = boot({})
  host.login({ name = "honk" })
  assert(host.run("char"):find("no skills yet", 1, true))
end)

test("/char backpopulate keeps the newest age line per character", function()
  local host = quack({ ["age/vespa"] = { age = 999999, at = 2000000000 } })
  local line = function(d) return "You are " .. d .. " days and 1 hour old and have logged in 9 times." end
  logs = { search = function(_, _, cb)
    -- Newest first, as the host delivers them.
    cb.on_hits({
      { t = 1700000300000, text = line(30), gmcp = { ["char.info"] = { name = "quack" } } },
      { t = 1700000200000, text = line(20), gmcp = { ["char.info"] = { name = "quack" } } },
      { t = 1700000100000, text = line(5),  gmcp = { ["char.info"] = { name = "vespa" } } },
      { t = 1700000000000, text = line(1),  gmcp = {} },
    })
    cb.on_done({ reason = "done" })
    return { cancel = function() end }
  end }
  local out = host.run("char", "backpopulate")
  logs = nil
  eq(host.store["age/quack"].age, 30 * 86400 + 3600, "quack's newest")
  eq(host.store["age/quack"].at, 1700000300, "its time")
  eq(host.store["age/vespa"].age, 999999, "a newer stored reading wins")
  assert(out:find("already had a newer reading", 1, true), out)
  assert(out:find("skipped 1 age line", 1, true), "unattributed counted")
end)

print(string.format("\n%d tests passed", passed))
