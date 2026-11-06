-- XP report lines for `/xp say` and `/xp gsay`: one plain sentence about the
-- xp earned over the last hour, this session, or today, said in game.
--
--   412k xp in the last hour.
--   96k xp in the last 12m (480k xp/hr).
--   1.24M xp this session (2h 14m, 553k xp/hr).
--   3.10M xp today (5h 40m, 547k xp/hr).
--   3.36M xp incl. TMs today (5h 40m, 593k xp/hr).
--
-- The three periods read from three different sources, each the one that
-- already answers that question elsewhere in the plugin:
--
--   hour     the panel's rolling xp/hour buffer (xp_tracker, one bucket a
--            minute) — the same trailing hour the panel's xp/hr figure is.
--   session  a running total since the connect (make_session below), fed
--            the GMCP ledger's deltas so it agrees with /xp.
--   day      the hour store since local midnight.
--
-- Earned by default. Asking for "total" adds the value of the period's TMs,
-- the same sum as /xp's total column, and the sentence says so; main.lua
-- works out the TMs, which here is just a bigger number with a different
-- label. xp spent at the guild is left to the /xp table. Rates divide by
-- time online (the ledger's minute-per-tick accounting), not wall clock, so
-- session and day agree with /xp.
--
-- Pure Lua, no host-API dependencies: main.lua injects the number format and
-- does the sending. See tests/xp_say_test.lua.

local M = {}

-- ---------------------------------------------------------------------
-- Periods
-- ---------------------------------------------------------------------

M.DEFAULT = "hour"

local PERIODS = {
  hour = "hour", hourly = "hour", h = "hour", ["1h"] = "hour",
  session = "session", sess = "session", s = "session",
  day = "day", today = "day", daily = "day", d = "day",
}

-- The period a typed word names, M.DEFAULT for nil or blank, nil when the
-- word isn't one.
function M.parse_period(word)
  if word == nil or word == "" then return M.DEFAULT end
  return PERIODS[word:lower()]
end

-- What to count: "earned", or "total" for earned plus the value of TMs.
M.DEFAULT_BASIS = "earned"

local BASES = {
  earned = "earned",
  total = "total", tm = "total", tms = "total",
}

-- The words after `/xp say`: a period and what to count, either, both or
-- neither, in any order. Returns period, basis, or nil and the word that
-- didn't fit.
function M.parse_args(text)
  local period, basis = nil, nil
  for word in (text or ""):gmatch("%S+") do
    local lw = word:lower()
    if PERIODS[lw] and not period then
      period = PERIODS[lw]
    elseif BASES[lw] and not basis then
      basis = BASES[lw]
    else
      return nil, word
    end
  end
  return period or M.DEFAULT, basis or M.DEFAULT_BASIS
end

-- ---------------------------------------------------------------------
-- The trailing hour
-- ---------------------------------------------------------------------

M.HOUR = 3600

-- XP earned in the trailing hour from the tracker's bucket buffer, and the
-- span of time that actually covers (an hour at most; less just after a
-- login or an /xp-reset).
--
--   deltas   the tracker's buffer, oldest first, one bucket per tick
--   bucket   seconds per bucket
--   live     how many of the NEWEST buckets were ticked since the buffer
--            was last restored from storage (nil = all of them)
--   gap      seconds between the restored buffer being saved and restored
--            — the time the app was closed (nil = 0)
--
-- A restore drops the saved buffer back in verbatim (so the panel chart
-- reads the same across a relog), with no filler for the time the app was
-- closed. Those older buckets are `gap` seconds older than their position
-- says; only the ones that still end inside the hour count. Without this a
-- morning's /xp say would report last night's final hour.
function M.hour_window(deltas, bucket, live, gap)
  deltas = deltas or {}
  local n = #deltas
  live = math.min(live or n, n)
  gap = math.max(gap or 0, 0)
  local earned, span = 0, 0
  for k = 0, n - 1 do                 -- k buckets newer than this one
    local age = k * bucket + bucket   -- how long ago this bucket started
    if k >= live then age = age + gap end
    if age > M.HOUR then break end
    earned = earned + (deltas[n - k] or 0)
    span = age
  end
  return earned, span
end

-- ---------------------------------------------------------------------
-- Session
-- ---------------------------------------------------------------------

-- A saved session is picked back up after a plugin reload if it was saved
-- within this long. The tick saves once a minute, so a reload mid-session
-- is always inside it; an app restart normally isn't, and main.lua drops
-- the saved session on a connect anyway.
M.RESUME_WITHIN = 180

-- Usage (main.lua):
--   local session = xp_say.make_session()
--   session.observe(char, ledger_delta, now)   -- every GMCP xp reading
--   session.online(char, seconds)              -- each tick while online
--   session.reset()                            -- on connect / disconnect
--   storage.set(key, session.save(now)); session.restore(saved, char, now)
--   local s = session.get()  -- { char, start, earned, online } or nil
--
-- A session starts at the first reading after a reset (or on a different
-- character, so switching to an alt mid-login starts theirs from zero).
function M.make_session()
  local cur = nil

  local function begin(char, t)
    cur = { char = char, start = t, earned = 0, online = 0 }
  end

  local function observe(char, delta, t)
    if type(char) ~= "string" or char == "" then return end
    if not cur or cur.char ~= char then begin(char, t) end
    if type(delta) == "number" and delta > 0 then
      cur.earned = cur.earned + delta
    end
  end

  local function online(char, seconds)
    if cur and cur.char == char and type(seconds) == "number" and seconds > 0 then
      cur.online = cur.online + seconds
    end
  end

  local function save(t)
    if not cur then return nil end
    return { char = cur.char, start = cur.start, earned = cur.earned,
             online = cur.online, saved_at = t }
  end

  -- Pick a saved session back up if it's this character's and fresh.
  -- Returns true when it was restored.
  local function restore(saved, char, t)
    if type(saved) ~= "table" or saved.char ~= char then return false end
    if type(saved.saved_at) ~= "number" or t - saved.saved_at > M.RESUME_WITHIN
        or t < saved.saved_at then
      return false
    end
    cur = {
      char   = char,
      start  = tonumber(saved.start) or t,
      earned = tonumber(saved.earned) or 0,
      online = tonumber(saved.online) or 0,
    }
    return true
  end

  return {
    observe = observe,
    online  = online,
    save    = save,
    restore = restore,
    reset   = function() cur = nil end,
    get     = function() return cur end,
  }
end

-- ---------------------------------------------------------------------
-- The sentence
-- ---------------------------------------------------------------------

-- Below this much time (seconds) a rate isn't said: a stray few minutes
-- would read as a wild figure. Matches xp_daily.MIN_RATE_ONLINE.
M.MIN_RATE_SPAN = 300

-- "12m", "2h", "2h 14m". Nil under a minute.
function M.format_duration(s)
  if type(s) ~= "number" or s < 60 then return nil end
  local m = math.floor(s / 60 + 0.5)
  if m < 60 then return m .. "m" end
  local h, rm = math.floor(m / 60), m % 60
  if rm == 0 then return h .. "h" end
  return string.format("%dh %dm", h, rm)
end

local function rate(earned, seconds)
  return math.floor(earned * 3600 / seconds + 0.5)
end

-- The line to say. `period` is "hour", "session" or "day"; `amount` the xp
-- to report for it; `seconds` the hour's span, or the session's / day's time
-- online. `fmt` renders a number (main.lua's compact format: 640k, 1.24M).
-- `basis` "total" says the amount includes TMs.
function M.line(period, amount, seconds, fmt, basis)
  fmt = fmt or tostring
  amount = amount or 0
  seconds = seconds or 0
  local noun = (basis == "total") and "xp incl. TMs" or "xp"
  local dur = M.format_duration(seconds)
  local r = (seconds >= M.MIN_RATE_SPAN) and (fmt(rate(amount, seconds)) .. " xp/hr") or nil

  if period == "hour" then
    -- A full hour's xp IS its rate, so there's nothing to add in brackets.
    if seconds >= M.HOUR or not dur then
      return fmt(amount) .. " " .. noun .. " in the last hour."
    end
    return fmt(amount) .. " " .. noun .. " in the last " .. dur
      .. (r and (" (" .. r .. ").") or ".")
  end

  local what = (period == "day") and "today" or "this session"
  local extra = {}
  extra[#extra + 1] = dur
  extra[#extra + 1] = r
  if #extra == 0 then return fmt(amount) .. " " .. noun .. " " .. what .. "." end
  return fmt(amount) .. " " .. noun .. " " .. what .. " (" .. table.concat(extra, ", ") .. ")."
end

return M
