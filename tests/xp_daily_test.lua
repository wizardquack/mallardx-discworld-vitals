-- Behaviour tests for src/xp_daily.lua.
-- Run from project root: `lua tests/xp_daily_test.lua`.

package.path = "./src/?.lua;" .. package.path
local xd = require("xp_daily")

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

-- Local-time instant, so the tests hold in any zone.
local function at(y, mo, d, h, mi, s)
  return os.time({ year = y, month = mo, day = d, hour = h or 0, min = mi or 0, sec = s or 0 })
end

local function by_hour(rows)
  local out = {}
  for _, r in ipairs(rows) do out[r.char .. "@" .. os.date("%m-%d %H", r.hour)] = r end
  return out
end

-- ---------------------------------------------------------------------
-- Calendar
-- ---------------------------------------------------------------------
test("hour and day starts are local", function()
  local t = at(2026, 10, 15, 14, 37, 12)
  eq(xd.hour_start(t), at(2026, 10, 15, 14), "hour")
  eq(xd.bucket_start(t, "day"), at(2026, 10, 15), "day")
  eq(xd.bucket_start(t, "month"), at(2026, 10, 1), "month")
end)

test("weeks start on Monday", function()
  -- 2026-10-15 is a Thursday; 2026-10-12 the Monday before it.
  eq(xd.bucket_start(at(2026, 10, 15, 9), "week"), at(2026, 10, 12), "thursday")
  eq(xd.bucket_start(at(2026, 10, 12, 0, 0, 1), "week"), at(2026, 10, 12), "monday")
  eq(xd.bucket_start(at(2026, 10, 18, 23), "week"), at(2026, 10, 12), "sunday")
end)

test("bucket_next steps calendar units", function()
  eq(xd.bucket_next(at(2026, 10, 15, 14, 5), "hour"), at(2026, 10, 15, 15), "hour")
  eq(xd.bucket_next(at(2026, 10, 31, 22), "day"), at(2026, 11, 1), "day across month")
  eq(xd.bucket_next(at(2026, 12, 3), "month"), at(2027, 1, 1), "month across year")
end)

test("a span is split across the hours it covers", function()
  local got = {}
  xd._split_hours(at(2026, 10, 15, 13, 50), at(2026, 10, 15, 15, 10), function(h, s)
    got[#got + 1] = { h, s }
  end)
  eq(#got, 3, "pieces")
  eq(got[1][2], 600, "13:50–14:00")
  eq(got[2][2], 3600, "14:00–15:00")
  eq(got[3][1], at(2026, 10, 15, 15), "last hour")
  eq(got[3][2], 600, "15:00–15:10")
end)

-- ---------------------------------------------------------------------
-- Live ledger
-- ---------------------------------------------------------------------
test("first reading is a baseline, then rises earn and drops spend", function()
  local l = xd.make_ledger()
  local t = at(2026, 10, 15, 10)
  eq(l.observe("quack", 1000, t), 0, "baseline")
  eq(l.observe("quack", 1500, t + 60), 500, "rise")
  eq(l.observe("quack", 1200, t + 120), -300, "drop")
  eq(l.observe("quack", 1700, t + 180), 500, "rise again")
  local rows = l.drain()
  eq(#rows, 1, "one hour")
  eq(rows[1].earned, 1000, "earned both rises")
  eq(rows[1].spent, 300, "spent the drop")
  eq(#l.drain(), 0, "drain empties")
end)

test("a guild visit doesn't erase the day's earnings", function()
  local l = xd.make_ledger()
  local t = at(2026, 10, 15, 10)
  l.observe("quack", 0, t)
  l.observe("quack", 2000000, t + 600)
  l.observe("quack", 100000, t + 700)   -- spent 1.9M advancing
  local r = l.drain()[1]
  eq(r.earned, 2000000, "earned")
  eq(r.spent, 1900000, "spent")
end)

test("break_session and character switches re-baseline", function()
  local l = xd.make_ledger()
  local t = at(2026, 10, 15, 10)
  l.observe("quack", 1000, t)
  l.break_session()
  eq(l.observe("quack", 5000, t + 60), 0, "first reading after reconnect")
  eq(l.observe("vespa", 90, t + 120), 0, "switch to an alt")
  eq(l.observe("vespa", 100, t + 180), 10, "alt earns")
  local rows = by_hour(l.drain())
  assert(rows["quack@10-15 10"] == nil, "no quack row: nothing observed")
  eq(rows["vespa@10-15 10"].earned, 10, "vespa")
end)

test("gains are booked in the hour they're seen; online splits", function()
  local l = xd.make_ledger()
  l.observe("quack", 0, at(2026, 10, 15, 10, 59))
  l.observe("quack", 50, at(2026, 10, 15, 11, 1))
  l.online("quack", at(2026, 10, 15, 10, 59, 30), at(2026, 10, 15, 11, 0, 30))
  local rows = by_hour(l.drain())
  eq(rows["quack@10-15 11"].earned, 50, "11h earned")
  eq(rows["quack@10-15 10"].online, 30, "10h online")
  eq(rows["quack@10-15 11"].online, 30, "11h online")
end)

test("ignores readings with no character or no number", function()
  local l = xd.make_ledger()
  eq(l.observe(nil, 10, 1), 0, "no char")
  eq(l.observe("quack", nil, 1), 0, "no xp")
  eq(#l.drain(), 0, "nothing recorded")
end)

-- ---------------------------------------------------------------------
-- Log replay (newest first)
-- ---------------------------------------------------------------------
test("log scan diffs consecutive lines within a session", function()
  local s = xd.make_log_scan()
  local t = at(2026, 10, 14, 20)
  -- Newest first: 20:30 → 20:20 → 20:10 → 20:00, then the login line.
  s.feed("quack", 1300, t + 1800)
  s.feed("quack", 1000, t + 1200)   -- 20:20→20:30 rose 300
  s.feed("quack", 1500, t + 600)    -- 20:10→20:20 dropped 500
  s.feed("quack", 1500, t)
  s.feed(nil, nil, t - 5)           -- login screen: session boundary
  local rows = s.finish()
  eq(#rows, 1, "one hour")
  eq(rows[1].earned, 300, "earned")
  eq(rows[1].spent, 500, "spent")
  eq(rows[1].online, 1800, "online from first to last line")
end)

test("log scan never pairs across a session boundary", function()
  local s = xd.make_log_scan()
  local t = at(2026, 10, 14, 20)
  s.feed("quack", 9000, t + 600)
  s.feed(nil, nil, t + 590)         -- "*** Connected" line, no GMCP yet
  s.feed("quack", 1000, t)          -- the previous session
  local rows = s.finish()
  eq(#rows, 0, "no pair, no row")
end)

test("log scan files each character separately and skips huge gaps", function()
  local s = xd.make_log_scan()
  local t = at(2026, 10, 14, 20)
  s.feed("vespa", 200, t + 7200 + 60)
  s.feed("vespa", 100, t + 7200)
  s.feed("quack", 50, t + 7100)     -- a different character: no pair
  s.feed("quack", 40, t)            -- 7100s gap: xp counted, online not
  local rows = by_hour(s.finish())
  eq(rows["vespa@10-14 22"].earned, 100, "vespa earned")
  eq(rows["vespa@10-14 22"].online, 60, "vespa online")
  local q = rows["quack@10-14 21"]
  eq(q.earned, 10, "quack earned at the newer line")
  eq(q.online, 0, "gap over the cap isn't online")
end)

test("log scan leaves the current hour to the live ledger", function()
  local now_hour = at(2026, 10, 15, 14)
  local s = xd.make_log_scan{ before = now_hour }
  s.feed("quack", 300, now_hour + 120)
  s.feed("quack", 200, now_hour - 60)
  s.feed("quack", 100, now_hour - 120)
  local rows = s.finish()
  eq(#rows, 1, "only the finished hour")
  eq(rows[1].hour, at(2026, 10, 15, 13), "13h")
  eq(rows[1].earned, 100, "13h earned")
  eq(rows[1].online, 120, "13:58 → 14:00, clipped at the hour edge")
end)

test("sealed hands back only hours no older hit can touch", function()
  local s = xd.make_log_scan()
  s.feed("quack", 300, at(2026, 10, 15, 12, 30))
  s.feed("quack", 200, at(2026, 10, 15, 11, 50))
  eq(#s.sealed(), 1, "12h is final once we're back in 11h")
  s.feed("quack", 100, at(2026, 10, 15, 11, 10))
  eq(#s.sealed(), 0, "11h still open")
  local rest = s.finish()
  eq(#rest, 1, "11h at finish")
  eq(rest[1].online, 3000, "11:10 → 12:00")
end)

-- ---------------------------------------------------------------------
-- Report
-- ---------------------------------------------------------------------
local function hr(y, mo, d, h, earned, spent, online)
  return { hour = at(y, mo, d, h), earned = earned or 0, spent = spent or 0, online = online or 0 }
end

test("a week is seven whole days, quiet days included", function()
  local now = at(2026, 10, 15, 14, 30)
  local rows = {
    hr(2026, 10, 8, 23, 999),               -- outside: 8th is the sliver day
    hr(2026, 10, 9, 10, 100, 0, 3600),
    hr(2026, 10, 9, 11, 50, 0, 1800),
    hr(2026, 10, 14, 20, 400, 300, 7200),
    hr(2026, 10, 15, 13, 10, 0, 600),
  }
  local r = xd.report(rows, { from = now - 7 * 86400, grain = "day", now = now })
  eq(r.grain, "day", "grain")
  eq(#r.buckets, 7, "seven days")
  eq(r.buckets[1].at, at(2026, 10, 9), "starts on the 9th")
  eq(r.buckets[1].earned, 150, "9th summed")
  eq(r.buckets[1].online, 5400, "9th online")
  eq(r.buckets[2].earned, 0, "10th quiet")
  eq(r.buckets[7].at, at(2026, 10, 15), "ends today")
  eq(r.totals.earned, 560, "totals exclude the 8th")
  eq(r.totals.spent, 300, "spent")
  eq(r.active, 3, "three days with gains")
  eq(r.best.at, at(2026, 10, 14), "best day")
end)

test("today reports by hour up to now", function()
  local now = at(2026, 10, 15, 3, 20)
  local r = xd.report({ hr(2026, 10, 15, 2, 70) },
    { from = at(2026, 10, 15), grain = "hour", now = now })
  eq(#r.buckets, 4, "00h–03h")
  eq(r.buckets[3].earned, 70, "02h")
end)

test("all time starts at the first row and coarsens to fit", function()
  local now = at(2026, 10, 15, 12)
  local rows = { hr(2026, 6, 28, 20, 5), hr(2026, 10, 15, 9, 7) }
  local r = xd.report(rows, { grain = "day", now = now })
  eq(r.grain, "week", "110 days → weeks")
  eq(r.buckets[1].at, at(2026, 6, 22), "week of Jun 28")
  eq(r.totals.earned, 12, "totals")
  local m = xd.report(rows, { grain = "hour", now = now })
  eq(m.grain, "week", "hours coarsen through days")
end)

test("past the coarsest grain the newest rows are kept", function()
  local now = at(2026, 10, 15, 12)
  local r = xd.report({ hr(2020, 1, 5, 1, 1), hr(2026, 10, 1, 1, 2) },
    { grain = "month", now = now })
  eq(#r.buckets, xd.MAX_ROWS, "capped")
  assert(r.dropped > 0, "dropped some")
  eq(r.totals.earned, 3, "totals still cover everything")
end)

test("empty history reports nothing", function()
  local r = xd.report({}, { grain = "day" })
  eq(#r.buckets, 0, "no buckets")
  eq(r.best, nil, "no best")
end)

test("rate needs a few minutes online", function()
  eq(xd.rate(1000, 60), nil, "a minute is too little")
  eq(xd.rate(100000, 1800), 200000, "per hour")
end)

-- ---------------------------------------------------------------------
-- Drops and TMs
-- ---------------------------------------------------------------------
test("the ledger hands back each drop with its time", function()
  local l = xd.make_ledger()
  local t = at(2026, 10, 15, 9)
  l.observe("quack", 5000, t)
  l.observe("quack", 6000, t + 10)
  l.observe("quack", 2000, t + 20)
  local drops = l.drain_drops()
  eq(#drops, 1, "one drop")
  eq(drops[1].t, t + 20, "when")
  eq(drops[1].amount, 4000, "how much")
  eq(drops[1].char, "quack", "who")
  eq(#l.drain_drops(), 0, "drained")
end)

test("log scan finds drops at the newer line, not in the current hour", function()
  local now_hour = at(2026, 10, 15, 12)
  local s = xd.make_log_scan{ before = now_hour }
  s.feed("quack", 1000, now_hour + 30)       -- current hour: left to live
  s.feed("quack", 3000, now_hour - 60)
  s.feed("quack", 9000, now_hour - 600)
  local drops = s.drops()
  eq(#drops, 1, "only the older drop")
  eq(drops[1].t, now_hour - 60, "booked at the newer line")
  eq(drops[1].amount, 6000, "amount")
  eq(#s.drops(), 0, "taken")
end)

test("report sums TMs and counts them as gained", function()
  local h = at(2026, 10, 14, 10)
  local rows = {
    { hour = h, earned = 1000, spent = 0, online = 3600 },
    { hour = h, tm = 500 },
    { hour = at(2026, 10, 13, 10), tm = 200 },   -- a day with only a TM
  }
  local r = xd.report(rows, { from = at(2026, 10, 13), to = at(2026, 10, 15), grain = "day",
                              now = at(2026, 10, 15) })
  eq(r.totals.tm, 700, "total TMs")
  eq(r.totals.earned, 1000, "earned untouched")
  eq(r.active, 2, "a TM-only day counts as played")
  eq(xd.gained(r.best), 1500, "best counts TMs")
end)

print(string.format("\n%d tests passed", passed))
