-- Daily XP accounting for /xp: how much xp a character earned (and spent)
-- per hour, day, week or month, and how long they were online doing it.
--
-- Pure Lua, no host-API dependencies — main.lua feeds readings in and
-- writes what comes out to SQLite (xp_store.lua).
--
-- Discworld's xp figure is UNSPENT xp: it rises as you earn and drops when
-- you advance a skill (or pay for teaching). A day's net change would let one
-- trip to the guild erase a day of hunting, so every reading is diffed
-- against the previous one and the two directions are kept apart:
--
--   earned  sum of the rises        spent  sum of the drops (as a positive)
--
-- Everything is accumulated into local-time HOUR buckets. An hour is the
-- finest grain any report shows (/xp today), it splits cleanly into local
-- days, weeks and months at report time, and it keeps the table small: at
-- most 24 rows per character per day, however busy the day.
--
-- Two producers, one shape:
--
--   make_ledger    live readings (GMCP char.vitals / MXP / score prompt),
--                  plus a minute of "online" per tick while connected.
--   make_log_scan  a replay of the world's structured logs, newest first,
--                  for /xp backpopulate. Each logged line carries the latest
--                  char.vitals frame of its session, so consecutive lines
--                  give the same before/after readings the live path sees,
--                  and the time between them is time spent online.
--
-- Both only ever diff readings from the SAME session and character: the
-- first reading after a login (or a character switch) is a baseline, never a
-- gain, so xp earned somewhere we weren't watching is not counted as if we
-- had seen it happen.
--
-- Both also hand back every drop on its own, with the second it was seen:
-- src/tm_value.lua matches drops to the skill increases they paid for, to
-- tell paid levels from TMs, and an hour total can't say which drop was when.

local M = {}

-- ---------------------------------------------------------------------
-- Local-time calendar helpers
-- ---------------------------------------------------------------------

-- Start of the local hour containing t.
function M.hour_start(t)
  local d = os.date("*t", t)
  d.min, d.sec = 0, 0
  -- Keep the isdst flag os.date reported: in the repeated hour at the end of
  -- daylight saving, clearing it would let os.time pick the other 1:00.
  return os.time(d)
end

-- Start of the local bucket containing t, for grain hour/day/week/month.
-- Weeks start on Monday.
function M.bucket_start(t, grain)
  if grain == "hour" then return M.hour_start(t) end
  local d = os.date("*t", t)
  d.hour, d.min, d.sec, d.isdst = 0, 0, 0, nil
  if grain == "week" then
    -- os.date wday is 1=Sunday; step back to Monday by calendar day so a
    -- daylight-saving change inside the week can't shift it off midnight.
    d.day = d.day - (d.wday + 5) % 7
  elseif grain == "month" then
    d.day = 1
  end
  return os.time(d)
end

-- Start of the bucket after the one containing t. Steps by calendar fields
-- from a midday probe, so day/week/month buckets stay on midnight across a
-- daylight-saving change.
function M.bucket_next(t, grain)
  if grain == "hour" then return M.hour_start(t) + 3600 end
  local d = os.date("*t", M.bucket_start(t, grain))
  d.isdst = nil
  if grain == "day" then
    d.day = d.day + 1
  elseif grain == "week" then
    d.day = d.day + 7
  else
    d.month = d.month + 1
  end
  d.hour, d.min, d.sec = 12, 0, 0
  return M.bucket_start(os.time(d), grain)
end

-- Split the span [t0, t1) across the local hours it covers, calling
-- add(hour, seconds) for each piece.
local function split_hours(t0, t1, add)
  while t0 < t1 do
    local h = M.hour_start(t0)
    local edge = M.bucket_next(t0, "hour")
    local stop = (edge < t1) and edge or t1
    add(h, stop - t0)
    t0 = stop
  end
end
M._split_hours = split_hours

-- ---------------------------------------------------------------------
-- Hour accumulator, shared by both producers
-- ---------------------------------------------------------------------

-- Rows keyed by (char, hour): { char, hour, earned, spent, online }, plus
-- the drops behind `spent`: { char, t, amount } in the order seen.
local function make_hours()
  local rows, order = {}, {}
  local drops = {}
  local function row(char, hour)
    local key = char .. "\0" .. hour
    local r = rows[key]
    if not r then
      r = { char = char, hour = hour, earned = 0, spent = 0, online = 0 }
      rows[key] = r
      order[#order + 1] = key
    end
    return r
  end
  local function delta(char, t, d)
    if d == 0 then return end
    local r = row(char, M.hour_start(t))
    if d > 0 then
      r.earned = r.earned + d
    else
      r.spent = r.spent - d
      drops[#drops + 1] = { char = char, t = t, amount = -d }
    end
  end
  local function online(char, t0, t1)
    split_hours(t0, t1, function(h, s)
      local r = row(char, h)
      r.online = r.online + s
    end)
  end
  -- Remove and return the rows whose hour satisfies keep(hour) (all rows
  -- when keep is nil), in first-touched order.
  local function take(keep)
    local out, rest = {}, {}
    for _, key in ipairs(order) do
      local r = rows[key]
      if keep == nil or keep(r.hour) then
        out[#out + 1] = r
        rows[key] = nil
      else
        rest[#rest + 1] = key
      end
    end
    order = rest
    return out
  end
  -- Remove and return every drop so far.
  local function take_drops()
    local out = drops
    drops = {}
    return out
  end
  return { delta = delta, online = online, take = take, take_drops = take_drops }
end

-- ---------------------------------------------------------------------
-- Live ledger
-- ---------------------------------------------------------------------

-- Usage (main.lua):
--   local ledger = xp_daily.make_ledger()
--   ledger.observe(char, xp, now)      -- every authoritative xp reading
--   ledger.online(char, t0, t1)        -- each tick while connected
--   ledger.break_session()             -- on disconnect
--   for _, r in ipairs(ledger.drain()) do store.add(r) end
--   for _, d in ipairs(ledger.drain_drops()) do store.add_drop(d) end
function M.make_ledger()
  local hours = make_hours()
  local last_char, last_xp = nil, nil

  -- Record one xp reading. Returns the signed delta it contributed (0 for a
  -- baseline reading or no change).
  local function observe(char, xp, t)
    if type(char) ~= "string" or char == "" or type(xp) ~= "number" then return 0 end
    if char ~= last_char or last_xp == nil then
      last_char, last_xp = char, xp
      return 0
    end
    local d = xp - last_xp
    last_xp = xp
    hours.delta(char, t, d)
    return d
  end

  local function online(char, t0, t1)
    if type(char) ~= "string" or char == "" or not (t1 > t0) then return end
    hours.online(char, t0, t1)
  end

  -- Forget the baseline: the next reading starts a new session.
  local function break_session()
    last_char, last_xp = nil, nil
  end

  return {
    observe       = observe,
    online        = online,
    break_session = break_session,
    drain         = function() return hours.take(nil) end,
    drain_drops   = hours.take_drops,
  }
end

-- ---------------------------------------------------------------------
-- Log replay
-- ---------------------------------------------------------------------

-- Longest gap between two logged lines still counted as online. A session
-- left connected but silent for longer than this (a client that lost the
-- socket without logging a disconnect) shouldn't count as a day's play.
M.ONLINE_GAP_CAP = 3600

-- Usage (main.lua's /xp backpopulate):
--   local scan = xp_daily.make_log_scan{ before = hour_now }
--   scan.feed(who, xp, t)       -- each hit, NEWEST FIRST; who/xp nil when
--                               -- the hit's session has no char.info /
--                               -- char.vitals yet (login screen)
--   scan.sealed()               -- rows no later hit can change
--   scan.finish()               -- every remaining row
--   scan.drops()                -- drops found since the last call
--
-- Walking backwards, each hit is compared with the newer one before it: the
-- xp difference is a change the game reported somewhere in between, booked
-- at the NEWER line (where it was first visible), and the time between them
-- is online time. A hit with no character or no xp is a session boundary —
-- every login logs a few lines before its first GMCP frame — so a pair is
-- only ever formed inside one session.
--
-- Rows (and drops) are only produced for hours before `opts.before` (the
-- start of the current hour when the import began): the live ledger is
-- already adding to the hour in progress, and a logged copy of it would be
-- counted twice. A drop is final as soon as it's found.
function M.make_log_scan(opts)
  opts = opts or {}
  local before = opts.before
  local cap = opts.gap_cap or M.ONLINE_GAP_CAP
  local hours = make_hours()
  local newer = nil        -- { who, xp, t } of the previous (newer) hit
  local oldest = nil       -- t of the oldest hit fed so far

  local function feed(who, xp, t)
    if type(t) ~= "number" then return end
    oldest = t
    if type(who) ~= "string" or who == "" or type(xp) ~= "number" then
      newer = nil
      return
    end
    if newer and newer.who == who then
      if newer.xp ~= xp then hours.delta(who, newer.t, newer.xp - xp) end
      local gap = newer.t - t
      if gap > 0 and gap <= cap then hours.online(who, t, newer.t) end
    end
    newer = { who = who, xp = xp, t = t }
  end

  local function in_range(h) return before == nil or h < before end

  -- Hours entirely newer than the newest point a later (older) hit can still
  -- reach. A later pair books its delta at `newer.t` and its online time
  -- between the two hits, so nothing below hour_start(oldest) is final yet.
  local function sealed()
    if oldest == nil then return {} end
    local edge = M.hour_start(oldest)
    local out = {}
    for _, r in ipairs(hours.take(function(h) return h > edge end)) do
      if in_range(r.hour) then out[#out + 1] = r end
    end
    return out
  end

  local function finish()
    local out = {}
    for _, r in ipairs(hours.take(nil)) do
      if in_range(r.hour) then out[#out + 1] = r end
    end
    return out
  end

  local function drops()
    local out = {}
    for _, d in ipairs(hours.take_drops()) do
      if before == nil or d.t < before then out[#out + 1] = d end
    end
    return out
  end

  return { feed = feed, sealed = sealed, finish = finish, drops = drops }
end

-- ---------------------------------------------------------------------
-- Report
-- ---------------------------------------------------------------------

-- What a bucket (or the totals) gained: xp earned plus the value of its TMs.
function M.gained(b)
  return (b.earned or 0) + (b.tm or 0)
end

M.MAX_ROWS = 40
local COARSER = { hour = "day", day = "week", week = "month" }

-- First bucket a window covers. A window that starts mid-day ("1w" = 7×24h
-- back from now) begins at the NEXT bucket, so "last week" is seven whole
-- days including today rather than a sliver of an eighth.
local function first_bucket(from, grain)
  local b = M.bucket_start(from, grain)
  if b < from then b = M.bucket_next(from, grain) end
  return b
end

-- Fold hour rows ({ hour, earned, spent, online, tm }) into report
-- buckets. `tm` is the xp value of the TMs in that hour (src/tm_value.lua);
-- any field may be missing, so TM rows can be passed alongside the stored
-- hours as { hour, tm }.
--
--   opts.from   window start (unix) or nil = from the first row
--   opts.to     window end (unix, exclusive) or nil = now
--   opts.grain  "hour" | "day" | "week" | "month"
--   opts.now    clock
--
-- Every bucket in range is listed, empty ones too, so a day off shows as a
-- dash rather than vanishing. When that's more than MAX_ROWS the grain
-- coarsens (days → weeks → months); past months it keeps the newest
-- MAX_ROWS and reports how many it dropped.
--
-- Returns {
--   grain, buckets = { { at, earned, spent, online, tm }, ... } oldest
--   first, dropped, totals = { earned, spent, online, tm }, active (buckets
--   with any xp gained — earned or TMs), best (the bucket that gained the
--   most, or nil)
-- }
function M.report(rows, opts)
  opts = opts or {}
  local now = opts.now or os.time()
  local grain = opts.grain or "day"
  local stop = opts.to or now

  local result = { grain = grain, buckets = {}, dropped = 0,
                   totals = { earned = 0, spent = 0, online = 0, tm = 0 }, active = 0 }

  -- `lo` is where the window really starts; rows before it never count,
  -- even when a coarser bucket (a week) reaches back past it.
  local lo
  if opts.from then
    lo = first_bucket(opts.from, grain)
  else
    for _, r in ipairs(rows) do
      if lo == nil or r.hour < lo then lo = r.hour end
    end
    if lo == nil then return result end
    lo = M.bucket_start(lo, grain)
  end
  if lo >= stop then return result end

  -- Coarsen until the window fits in MAX_ROWS buckets.
  local function count(g)
    local n, t = 0, M.bucket_start(lo, g)
    while t < stop and n <= M.MAX_ROWS do
      n = n + 1
      t = M.bucket_next(t, g)
    end
    return n
  end
  while count(grain) > M.MAX_ROWS and COARSER[grain] do grain = COARSER[grain] end

  local buckets, index = {}, {}
  local t = M.bucket_start(lo, grain)
  while t < stop do
    local b = { at = t, earned = 0, spent = 0, online = 0, tm = 0 }
    buckets[#buckets + 1] = b
    index[t] = b
    t = M.bucket_next(t, grain)
  end

  local tot = result.totals
  for _, r in ipairs(rows) do
    if r.hour >= lo and r.hour < stop then
      local b = index[M.bucket_start(r.hour, grain)]
      if b then
        b.earned = b.earned + (r.earned or 0)
        b.spent  = b.spent  + (r.spent  or 0)
        b.online = b.online + (r.online or 0)
        b.tm     = b.tm     + (r.tm     or 0)
      end
      tot.earned = tot.earned + (r.earned or 0)
      tot.spent  = tot.spent  + (r.spent  or 0)
      tot.online = tot.online + (r.online or 0)
      tot.tm     = tot.tm     + (r.tm     or 0)
    end
  end

  -- Past the coarsest grain: keep the newest MAX_ROWS. Totals above still
  -- cover the whole window.
  if #buckets > M.MAX_ROWS then
    result.dropped = #buckets - M.MAX_ROWS
    local tail = {}
    for i = result.dropped + 1, #buckets do tail[#tail + 1] = buckets[i] end
    buckets = tail
  end
  result.grain, result.buckets = grain, buckets

  for _, b in ipairs(buckets) do
    if M.gained(b) > 0 then
      result.active = result.active + 1
      if not result.best or M.gained(b) > M.gained(result.best) then result.best = b end
    end
  end
  return result
end

-- XP per hour online, or nil when there's too little online time for the
-- figure to mean anything (a stray minute would read as a wild rate).
M.MIN_RATE_ONLINE = 300
function M.rate(earned, online)
  if type(online) ~= "number" or online < M.MIN_RATE_ONLINE then return nil end
  return math.floor((earned or 0) * 3600 / online + 0.5)
end

return M
