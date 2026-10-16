-- Persistence for daily xp accounting (SQLite via the host `db.*` API — one
-- database file per world, shared with the skill history, so every row
-- carries the character it belongs to).
--
--   xp_hours  one row per (character, local hour) with the xp earned and
--             spent in that hour and the seconds spent online. See
--             src/xp_daily.lua for how the figures are produced.
--   xp_drops  every xp drop with the second it was seen, so
--             src/tm_value.lua can match drops to the skill increases they
--             paid for. Rare (one per advance), so kept forever.
--
-- Two writers, and they never touch the same hour twice:
--
--   add       the live ledger, once a minute. UPSERT that ADDS to the row,
--             since one hour's figures arrive a minute at a time.
--   import    /xp backpopulate. INSERT OR IGNORE: an hour already recorded
--             (live, or by an earlier import) is left exactly as it is, so
--             re-running the import only fills gaps — and never in the
--             current hour, which xp_daily.make_log_scan leaves alone.

local M = {}

function M.migrate()
  db.exec([[
    CREATE TABLE IF NOT EXISTS xp_hours (
      char    TEXT    NOT NULL,
      hour    INTEGER NOT NULL,             -- unix seconds, local hour start
      earned  INTEGER NOT NULL DEFAULT 0,
      spent   INTEGER NOT NULL DEFAULT 0,
      online  INTEGER NOT NULL DEFAULT 0,   -- seconds
      source  TEXT    NOT NULL DEFAULT '',  -- '' live, 'log' backpopulate
      PRIMARY KEY (char, hour)
    )
  ]])
  db.exec([[
    CREATE TABLE IF NOT EXISTS xp_drops (
      char    TEXT    NOT NULL,
      t       INTEGER NOT NULL,             -- unix seconds
      amount  INTEGER NOT NULL,             -- xp, positive
      source  TEXT    NOT NULL DEFAULT ''   -- '' live, 'log' backpopulate
    )
  ]])
  db.exec("CREATE INDEX IF NOT EXISTS xp_drops_char_t ON xp_drops(char, t)")
end

-- A drop the live ledger saw.
function M.add_drop(d)
  db.exec("INSERT INTO xp_drops (char, t, amount) VALUES (?, ?, ?)",
    { d.char, d.t, d.amount })
end

-- How far apart a logged drop and a recorded one of the same size can be
-- and still be the same drop: the live ledger stamps a reading when it's
-- handled, the log when the line arrived.
M.DROP_SAME_WITHIN = 5

-- Insert an imported drop unless it's already recorded (live, or by an
-- earlier import). Unlike hours, drops are imported even where the hour is
-- already recorded — imports made before drops were kept have none. Returns
-- true when it was new.
function M.import_drop(d)
  local n = db.exec([[
    INSERT INTO xp_drops (char, t, amount, source)
      SELECT ?, ?, ?, 'log'
      WHERE NOT EXISTS (SELECT 1 FROM xp_drops
                         WHERE char = ? AND amount = ? AND t BETWEEN ? AND ?)
  ]], { d.char, d.t, d.amount, d.char, d.amount,
        d.t - M.DROP_SAME_WITHIN, d.t + M.DROP_SAME_WITHIN })
  return (tonumber(n) or 0) > 0
end

-- Drops for `char` in [from, to] (either bound may be nil), oldest first,
-- as { t, amount }.
function M.load_drops(char, from, to)
  local sql, params = "SELECT t, amount FROM xp_drops WHERE char = ?", { char }
  if from then
    sql = sql .. " AND t >= ?"
    params[#params + 1] = from
  end
  if to then
    sql = sql .. " AND t <= ?"
    params[#params + 1] = to
  end
  local out = {}
  for _, r in ipairs(db.query(sql .. " ORDER BY t", params) or {}) do
    out[#out + 1] = { t = tonumber(r.t), amount = tonumber(r.amount) }
  end
  return out
end

-- Add one ledger row's figures to its hour.
function M.add(r)
  db.exec([[
    INSERT INTO xp_hours (char, hour, earned, spent, online)
      VALUES (?, ?, ?, ?, ?)
    ON CONFLICT (char, hour) DO UPDATE SET
      earned = earned + excluded.earned,
      spent  = spent  + excluded.spent,
      online = online + excluded.online
  ]], { r.char, r.hour, r.earned, r.spent, r.online })
end

-- Insert an imported row unless that hour is already recorded. Returns true
-- when it was new.
function M.import(r)
  local n = db.exec([[
    INSERT OR IGNORE INTO xp_hours (char, hour, earned, spent, online, source)
      VALUES (?, ?, ?, ?, ?, 'log')
  ]], { r.char, r.hour, r.earned, r.spent, r.online })
  return (tonumber(n) or 0) > 0
end

-- Hour rows for `char` in [from, to) (either bound may be nil), oldest first.
function M.load(char, from, to)
  local sql, params = "SELECT hour, earned, spent, online FROM xp_hours WHERE char = ?", { char }
  if from then
    sql = sql .. " AND hour >= ?"
    params[#params + 1] = from
  end
  if to then
    sql = sql .. " AND hour < ?"
    params[#params + 1] = to
  end
  return db.query(sql .. " ORDER BY hour", params) or {}
end

-- Total earned by `char` since `from`.
function M.earned_since(char, from)
  local rows = db.query(
    "SELECT COALESCE(SUM(earned), 0) AS n FROM xp_hours WHERE char = ? AND hour >= ?",
    { char, from }) or {}
  return rows[1] and tonumber(rows[1].n) or 0
end

-- The earliest recorded hour for `char`, or nil when there's none.
function M.first_hour(char)
  local rows = db.query("SELECT MIN(hour) AS h FROM xp_hours WHERE char = ?", { char }) or {}
  return rows[1] and tonumber(rows[1].h) or nil
end

-- Characters with any recorded hours, for "/xp <name>" matching.
function M.chars()
  local out = {}
  for _, r in ipairs(db.query("SELECT DISTINCT char FROM xp_hours") or {}) do
    out[#out + 1] = r.char
  end
  return out
end

return M
