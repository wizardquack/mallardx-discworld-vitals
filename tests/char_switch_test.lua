-- Regression tests for changing character mid-connection, run against the
-- real main.lua on stubbed host APIs: the bugs live in its wiring, not in a
-- pure module. The frames replayed are the ones Discworld sends on `su`, from
-- a recorded session: char.info then char.vitals, with no disconnect/connect.
-- Run from project root: `lua tests/char_switch_test.lua`.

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

-- Absorbs any call or index main.lua makes on a host API we don't care about.
local function sink()
  return setmetatable({}, {
    __index = function() return function() return sink() end end,
  })
end

-- The host serializes what it stores, so a saved table is a copy. Keeping the
-- reference would let later in-place edits rewrite the saved record.
local function copy(v)
  if type(v) ~= "table" then return v end
  local out = {}
  for k, x in pairs(v) do out[k] = copy(x) end
  return out
end

-- Install fresh host stubs and load main.lua against them.
local function boot(stored, setting_overrides)
  local host = { gmcp = {}, ticks = {}, notes = {}, store = stored or {},
                 emitted = {}, name = nil }
  local values = { show_xp_gains = true, xp_gain_threshold = 0, gp_regen = 3,
                   show_gp_losses = true, gp_loss_threshold = 0 }
  for k, v in pairs(setting_overrides or {}) do values[k] = v end

  gmcp = {
    on  = function(pkg, fn) host.gmcp[pkg] = fn end,
    get = function(path) if path == "char.info.name" then return host.name end end,
  }
  mxp = { on_entity = function() end, get_entity = function() end }
  settings = { get = function(k) return values[k] end, on = function() end }
  storage = {
    get    = function(k) return host.store[k] end,
    set    = function(k, v) host.store[k] = copy(v) end,
    delete = function(k) host.store[k] = nil end,
  }
  world  = { on = function() end }
  events = setmetatable({
    emit = function(name) host.emitted[#host.emitted + 1] = name end,
  }, { __index = function() return function() return sink() end end })
  mud = setmetatable({
    note  = function(s) host.notes[#host.notes + 1] = tostring(s) end,
    every = function(_, fn) host.ticks[#host.ticks + 1] = fn; return sink() end,
    -- Runs at once: the announcer's flush is what prints the notes we check.
    delay = function(_, fn) fn(); return sink() end,
  }, { __index = function() return function() return sink() end end })

  dofile("src/main.lua")

  function host.su(name)
    -- The host updates its GMCP mirror before dispatching to plugins.
    host.name = name
    host.gmcp["char.info"]("char.info", { name = name })
  end
  function host.vitals(xp, gp, maxgp)
    host.gmcp["char.vitals"]("char.vitals",
      { xp = xp, hp = 100, maxhp = 100, gp = gp or 300, maxgp = maxgp or 300 })
  end
  function host.tick()
    for _, fn in ipairs(host.ticks) do fn() end
  end
  function host.xp_state(name) return host.store["xp_state/" .. name] end
  return host
end

-- vespa logs in and earns 500 xp a minute for five minutes.
local function vespa_session(host)
  host.su("vespa")
  host.vitals(69297)
  host.tick()
  for i = 1, 5 do
    host.vitals(69297 + i * 500)
    host.tick()
  end
end

local function su_to_quack(host)
  host.notes = {}
  host.su("quack")
  host.vitals(5116416)
end

test("su to an alt with no saved state starts its xp/hour from scratch", function()
  local host = boot()
  vespa_session(host)
  su_to_quack(host)
  host.tick()              -- seeds the baseline, nothing to record yet
  host.vitals(5116916)
  host.tick()
  local q = host.xp_state("quack")
  eq(#q.xp_deltas, 1, "quack buckets")
  eq(q.xp_deltas[1], 500, "quack's only bucket")
  eq(q.last_rate, "30,000", "quack's rate")
  eq(#q.chart_series, 1, "quack's chart points")
end)

test("su leaves the previous character's saved state alone", function()
  local host = boot()
  vespa_session(host)
  su_to_quack(host)
  host.tick()
  eq(#host.xp_state("vespa").xp_deltas, 5, "vespa buckets")
  eq(host.xp_state("vespa").last_rate, "30,000", "vespa's rate")
end)

test("su back restores the first character's window", function()
  local host = boot()
  vespa_session(host)
  su_to_quack(host)
  host.tick()
  host.su("vespa")
  host.vitals(71797)
  host.tick()
  local v = host.xp_state("vespa")
  eq(#v.xp_deltas, 6, "vespa buckets")
  eq(v.xp_deltas[6], 0, "no xp while quack played")
end)

test("su restores an alt's own saved window", function()
  local host = boot({ ["xp_state/quack"] = {
    chart_series = { 6000 }, xp_deltas = { 100, 100 }, baseline_xp = 5116416,
    last_rate = "6,000", saved_at = os.time() - 3600,
  } })
  vespa_session(host)
  su_to_quack(host)
  host.tick()
  local q = host.xp_state("quack")
  eq(#q.xp_deltas, 3, "quack buckets")
  eq(q.xp_deltas[3], 0, "new bucket")
end)

test("su doesn't announce the gap between two characters' xp as a gain", function()
  local host = boot()
  vespa_session(host)
  su_to_quack(host)
  eq(#host.notes, 0, "notes on su")
  host.vitals(5116916)
  eq(host.notes[1], "{xp: 500}", "the next real gain")
end)

test("su doesn't announce the gap between two characters' gp as a loss", function()
  local host = boot()
  vespa_session(host)
  host.vitals(71797, 400, 400)
  host.notes = {}
  host.su("quack")
  host.vitals(5116416, 100, 100)
  eq(#host.notes, 0, "notes on su")
end)

test("arriving on an alt at full GP doesn't broadcast a refill", function()
  local host = boot()
  vespa_session(host)
  host.vitals(71797, 100, 300)
  host.emitted = {}
  host.su("quack")
  host.vitals(5116416, 300, 300)
  eq(#host.emitted, 0, "events on su")
  host.vitals(5116416, 200, 300)
  host.vitals(5116416, 300, 300)
  eq(host.emitted[1], "net.mallard.discworld.gp.full", "a real refill")
end)

test("a repeated char.info for the same character clears nothing", function()
  local host = boot()
  vespa_session(host)
  host.su("vespa")
  host.notes = {}
  host.vitals(72297)
  host.tick()
  eq(host.notes[1], "{xp: 500}", "gain after the repeat")
  eq(#host.xp_state("vespa").xp_deltas, 6, "vespa buckets")
end)

print(string.format("\n%d passed", passed))
