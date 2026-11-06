-- Behaviour tests for src/xp_say.lua.
-- Run from project root: `lua tests/xp_say_test.lua`.

package.path = "./src/?.lua;" .. package.path
local xs = require("xp_say")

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

-- A stand-in for main.lua's compact format, enough to read the sentences.
local function fmt(n)
  if n >= 1e6 then return string.format("%.2fM", n / 1e6) end
  if n >= 1e4 then return string.format("%.0fk", n / 1e3) end
  return tostring(n)
end

local function buckets(n, each)
  local t = {}
  for i = 1, n do t[i] = each end
  return t
end

-- ---------------------------------------------------------------------
-- parse_period
-- ---------------------------------------------------------------------

test("parse_period: blank defaults to the hour", function()
  eq(xs.parse_period(nil), "hour")
  eq(xs.parse_period(""), "hour")
end)

test("parse_period: names and aliases, any case", function()
  eq(xs.parse_period("Hour"), "hour")
  eq(xs.parse_period("hourly"), "hour")
  eq(xs.parse_period("SESSION"), "session")
  eq(xs.parse_period("today"), "day")
  eq(xs.parse_period("day"), "day")
end)

test("parse_period: anything else is nil", function()
  eq(xs.parse_period("week"), nil)
  eq(xs.parse_period("2w"), nil)
end)

-- ---------------------------------------------------------------------
-- parse_args
-- ---------------------------------------------------------------------

local function parsed(text)
  local period, basis = xs.parse_args(text)
  return tostring(period) .. "/" .. tostring(basis)
end

test("parse_args: nothing means the hour, earned", function()
  eq(parsed(nil), "hour/earned")
  eq(parsed(""), "hour/earned")
  eq(parsed("  "), "hour/earned")
end)

test("parse_args: a period alone stays earned", function()
  eq(parsed("session"), "session/earned")
  eq(parsed("TODAY"), "day/earned")
end)

test("parse_args: total works alone, and either side of the period", function()
  eq(parsed("total"), "hour/total")
  eq(parsed("today total"), "day/total")
  eq(parsed("Total session"), "session/total")
  eq(parsed("today tms"), "day/total")
  eq(parsed("today earned"), "day/earned")
end)

test("parse_args: names the word that doesn't fit", function()
  eq(parsed("week"), "nil/week")
  eq(parsed("today week"), "nil/week")
  eq(parsed("today hour"), "nil/hour")
  eq(parsed("total earned"), "nil/earned")
end)

-- ---------------------------------------------------------------------
-- hour_window
-- ---------------------------------------------------------------------

test("hour_window: a full live buffer is the whole hour", function()
  local e, span = xs.hour_window(buckets(60, 100), 60)
  eq(e, 6000, "earned")
  eq(span, 3600, "span")
end)

test("hour_window: a short buffer covers only its own span", function()
  local e, span = xs.hour_window(buckets(12, 100), 60)
  eq(e, 1200, "earned")
  eq(span, 720, "span")
end)

test("hour_window: empty buffer", function()
  local e, span = xs.hour_window({}, 60)
  eq(e, 0, "earned")
  eq(span, 0, "span")
end)

test("hour_window: restored buckets older than the hour are dropped", function()
  -- 60 saved buckets of 100, the app closed for 50 minutes, then 5 live
  -- ticks of 7 (the buffer holds 60, so 55 saved ones remain).
  local d = buckets(55, 100)
  for _ = 1, 5 do d[#d + 1] = 7 end
  local e, span = xs.hour_window(d, 60, 5, 3000)
  -- Live: ages 60..300. Saved: the newest is 360 + 3000 = 3360 ago; one
  -- more (3420), (3480), (3540), (3600) fit, the sixth (3660) doesn't.
  eq(e, 5 * 7 + 5 * 100, "earned")
  eq(span, 3600, "span")
end)

test("hour_window: a long closure keeps only the live buckets", function()
  local d = buckets(50, 100)
  for _ = 1, 10 do d[#d + 1] = 3 end
  local e, span = xs.hour_window(d, 60, 10, 8 * 3600)
  eq(e, 30, "earned")
  eq(span, 600, "span")
end)

test("hour_window: live past the buffer length is clamped", function()
  local e, span = xs.hour_window(buckets(3, 1), 60, 99, 9999)
  eq(e, 3, "earned")
  eq(span, 180, "span")
end)

-- ---------------------------------------------------------------------
-- make_session
-- ---------------------------------------------------------------------

test("session: starts at the first reading, counts rises only", function()
  local s = xs.make_session()
  eq(s.get(), nil, "no session yet")
  s.observe("Quack", 0, 1000)
  s.observe("Quack", 500, 1010)
  s.observe("Quack", -300, 1020)   -- a guild advance isn't earned
  s.online("Quack", 60)
  local c = s.get()
  eq(c.start, 1000, "start")
  eq(c.earned, 500, "earned")
  eq(c.online, 60, "online")
end)

test("session: a different character starts afresh", function()
  local s = xs.make_session()
  s.observe("Quack", 900, 1000)
  s.observe("Vespa", 0, 2000)
  s.online("Quack", 60)            -- the other character's minute is ignored
  local c = s.get()
  eq(c.char, "Vespa")
  eq(c.earned, 0)
  eq(c.online, 0)
end)

test("session: reset ends it", function()
  local s = xs.make_session()
  s.observe("Quack", 10, 1)
  s.reset()
  eq(s.get(), nil)
end)

test("session: save and restore across a reload", function()
  local a = xs.make_session()
  a.observe("Quack", 0, 1000)
  a.observe("Quack", 1234, 1100)
  a.online("Quack", 120)
  local saved = a.save(1200)
  local b = xs.make_session()
  assert(b.restore(saved, "Quack", 1260), "restored")
  eq(b.get().earned, 1234)
  eq(b.get().online, 120)
  eq(b.get().start, 1000)
end)

test("session: a stale or other character's save isn't restored", function()
  local a = xs.make_session()
  a.observe("Quack", 0, 1000)
  local saved = a.save(1000)
  local b = xs.make_session()
  assert(not b.restore(saved, "Quack", 1000 + xs.RESUME_WITHIN + 1), "stale")
  assert(not b.restore(saved, "Vespa", 1001), "other char")
  assert(not b.restore(nil, "Quack", 1001), "nothing saved")
  eq(b.get(), nil)
end)

-- ---------------------------------------------------------------------
-- line
-- ---------------------------------------------------------------------

test("format_duration", function()
  eq(xs.format_duration(59), nil)
  eq(xs.format_duration(720), "12m")
  eq(xs.format_duration(7200), "2h")
  eq(xs.format_duration(8040), "2h 14m")
end)

test("line: a full hour", function()
  eq(xs.line("hour", 412000, 3600, fmt), "412k xp in the last hour.")
end)

test("line: a short hour says its span and rate", function()
  eq(xs.line("hour", 96000, 720, fmt), "96k xp in the last 12m (480k xp/hr).")
end)

test("line: a very short hour has no rate", function()
  eq(xs.line("hour", 8000, 180, fmt), "8000 xp in the last 3m.")
end)

test("line: no hour tracked yet says zero", function()
  eq(xs.line("hour", 0, 0, fmt), "0 xp in the last hour.")
end)

test("line: session", function()
  eq(xs.line("session", 1240000, 8040, fmt),
    "1.24M xp this session (2h 14m, 555k xp/hr).")
end)

test("line: today", function()
  eq(xs.line("day", 3100000, 20400, fmt), "3.10M xp today (5h 40m, 547k xp/hr).")
end)

test("line: a session too short for a rate, or for a duration", function()
  eq(xs.line("session", 1200, 120, fmt), "1200 xp this session (2m).")
  eq(xs.line("session", 0, 0, fmt), "0 xp this session.")
end)

test("line: a total says it includes TMs, and its rate is the total's", function()
  eq(xs.line("day", 3360000, 20400, fmt, "total"),
     "3.36M xp incl. TMs today (5h 40m, 593k xp/hr).")
  eq(xs.line("session", 1240000, 8040, fmt, "total"),
     "1.24M xp incl. TMs this session (2h 14m, 555k xp/hr).")
  eq(xs.line("hour", 412000, 3600, fmt, "total"), "412k xp incl. TMs in the last hour.")
  eq(xs.line("hour", 96000, 720, fmt, "total"), "96k xp incl. TMs in the last 12m (480k xp/hr).")
  eq(xs.line("session", 0, 0, fmt, "total"), "0 xp incl. TMs this session.")
end)

print(string.format("\n%d passed", passed))
