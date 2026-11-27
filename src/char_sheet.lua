-- Character overview for discworld-vitals: the host-free core behind /char.
--
-- Four readings of one character, each from data the plugin already keeps:
--
--   guild level   the average of the character's primary skill levels,
--                 rounded down (src/guild_primaries.lua supplies the set),
--                 now and at earlier points reconstructed from the skill
--                 history
--   lifetime xp   what the character's skills cost, per tree: every skill
--                 priced from level 0 along the cheapest path (guild for a
--                 primary below 300, then an optimal teacher), the same
--                 pricing /goals uses
--   level spread  how many skills sit in each hundred-level band
--   age           Discworld's "You are 213 days, 6 hours, ... old" line
--                 from `score`, carried forward by the time online since
--
-- Only leaf skills are priced. A branch's level ("fighting.melee 49") is the
-- average of its children, not something bought, and language skills never
-- appear in `skills raw`.
--
-- Pure Lua apart from the sibling math modules; unit-tested under
-- tests/char_sheet_test.lua.

local forecast = require("forecast")
local planner  = require("planner")

local M = {}

-- ---------------------------------------------------------------------
-- Skill tree shape
-- ---------------------------------------------------------------------

local function parent_of(path)
  return path:match("^(.*)%.[^.]+$")
end

-- Set of paths in `levels` that no other path extends.
function M.leaves(levels)
  local is_leaf = {}
  for path in pairs(levels or {}) do
    if is_leaf[path] == nil then is_leaf[path] = true end
    local p = parent_of(path)
    while p do
      is_leaf[p] = false
      p = parent_of(p)
    end
  end
  local out = {}
  for path, leaf in pairs(is_leaf) do
    if leaf and levels[path] ~= nil then out[path] = true end
  end
  return out
end

-- Is `path` `node` itself or somewhere beneath it? A nil node is the root.
function M.under(path, node)
  if node == nil then return true end
  return path == node or path:sub(1, #node + 1) == node .. "."
end

-- ---------------------------------------------------------------------
-- Guild level
-- ---------------------------------------------------------------------

-- The average of the primaries' levels, rounded down. A primary missing from
-- `levels` counts as 0. Nil when the set is empty.
function M.guild_level(levels, primaries)
  local sum, n = 0, 0
  for path in pairs(primaries or {}) do
    sum = sum + (tonumber(levels and levels[path]) or 0)
    n = n + 1
  end
  if n == 0 then return nil end
  return math.floor(sum / n)
end

-- When a history row happened, for placing it before or after a moment. An
-- exact row has `ts`; an inferred one only a window, and its midpoint is the
-- best guess (or whichever bound it has).
local function row_time(r)
  if r.ts then return tonumber(r.ts) end
  local lo, hi = tonumber(r.t_lo), tonumber(r.t_hi)
  if lo and hi then return (lo + hi) / 2 end
  return hi or lo
end

-- Each skill's level at time `t`, from the current `levels` and the
-- reconstructed history rows (skill_history.reconstruct: { skill,
-- from_level, to_level, ts | t_lo/t_hi }). A skill's level at t is the
-- from_level of the earliest change after t, or its current level if nothing
-- changed since. Only skills in `paths` (a set) are worked out; nil = all of
-- `levels`.
function M.levels_at(levels, rows, t, paths)
  local out = {}
  for path, lv in pairs(levels or {}) do
    if not paths or paths[path] then out[path] = tonumber(lv) or 0 end
  end
  for path in pairs(paths or {}) do
    if out[path] == nil then out[path] = 0 end
  end
  for _, r in ipairs(rows or {}) do
    local when = row_time(r)
    local cur = out[r.skill]
    if cur ~= nil and when and when > t and tonumber(r.from_level) then
      out[r.skill] = math.min(cur, tonumber(r.from_level))
    end
  end
  return out
end

-- When the history starts: the earliest time any row is placed at, or nil.
function M.history_start(rows)
  local first
  for _, r in ipairs(rows or {}) do
    local when = row_time(r)
    if when and (not first or when < first) then first = when end
  end
  return first
end

-- ---------------------------------------------------------------------
-- Lifetime xp
-- ---------------------------------------------------------------------

-- What every leaf skill cost to reach its current level along the cheapest
-- path. `snap` is a skills snapshot ({ level = {}, bonus = {} }), `primaries`
-- a set (or nil), `stats` the character's stats (M for a skill with no bonus
-- reading). Returns:
--   cost      { [leaf path] = xp }
--   unpriced  sorted list of leaves with a level but no usable M
function M.skill_costs(snap, primaries, stats)
  local levels = (type(snap) == "table" and type(snap.level) == "table") and snap.level or {}
  local bonuses = (type(snap) == "table" and type(snap.bonus) == "table") and snap.bonus or {}
  local cost, unpriced = {}, {}
  for path in pairs(M.leaves(levels)) do
    local lv = tonumber(levels[path]) or 0
    if lv > 0 then
      local mult = forecast.multiplicator({
        level = lv, bonus = tonumber(bonuses[path]), path = path, stats = stats })
      local is_primary = type(primaries) == "table" and primaries[path] == true
      local ct = mult and forecast.cost_to_target(mult, 0, lv,
        planner.scenarios_for(is_primary)[1].methods)
      if ct and ct.reachable then
        cost[path] = ct.total_xp
      else
        unpriced[#unpriced + 1] = path
      end
    end
  end
  table.sort(unpriced)
  return cost, unpriced
end

-- The children of `node` (nil = the top-level trees) with the xp spent
-- beneath each, biggest first. Each entry: { path, xp, leaves (count of
-- priced leaves beneath), branch (true when it has children), level }.
-- Returns entries, total xp beneath `node`.
function M.breakdown(levels, cost, node)
  local depth = node and select(2, node:gsub("%.", "")) + 2 or 1
  local by = {}
  local total = 0
  for path, xp in pairs(cost) do
    if M.under(path, node) and path ~= node then
      local parts, child = {}, nil
      for part in path:gmatch("[^.]+") do
        parts[#parts + 1] = part
        if #parts == depth then child = table.concat(parts, ".") break end
      end
      if child then
        local e = by[child]
        if not e then
          e = { path = child, xp = 0, leaves = 0, branch = false,
                level = tonumber(levels and levels[child]) }
          by[child] = e
        end
        e.xp = e.xp + xp
        e.leaves = e.leaves + 1
        if path ~= child then e.branch = true end
        total = total + xp
      end
    end
  end
  local out = {}
  for _, e in pairs(by) do out[#out + 1] = e end
  table.sort(out, function(a, b)
    if a.xp ~= b.xp then return a.xp > b.xp end
    return a.path < b.path
  end)
  return out, total
end

-- ---------------------------------------------------------------------
-- Level spread
-- ---------------------------------------------------------------------

-- Leaf skills under `node` (nil = all) counted by hundred-level band.
-- Returns { below = count under 100, bands = { { from = 100, count }, ... } }
-- with every band from 100 up to the highest occupied one, empty ones
-- included, so the spread never skips a band.
function M.level_bands(levels, node)
  local counts, top, below = {}, nil, 0
  for path in pairs(M.leaves(levels)) do
    local lv = tonumber(levels[path]) or 0
    if lv > 0 and M.under(path, node) then
      if lv < 100 then
        below = below + 1
      else
        local band = math.floor(lv / 100) * 100
        counts[band] = (counts[band] or 0) + 1
        if not top or band > top then top = band end
      end
    end
  end
  local bands = {}
  if top then
    for from = 100, top, 100 do
      bands[#bands + 1] = { from = from, count = counts[from] or 0 }
    end
  end
  return { below = below, bands = bands }
end

-- ---------------------------------------------------------------------
-- Age
-- ---------------------------------------------------------------------

-- `score`'s age line. Anchored on the "and have logged in N times" tail,
-- which only your own score prints: finger output and item ages say just
-- "… old.". Host regex for mud.trigger and the log search.
M.AGE_PATTERN = [[^\s*You are (?P<age>.+?) old and have logged in (?P<logins>\d+) times?\.\s*$]]

local UNIT_SECONDS = {
  year = 365 * 86400, day = 86400, hour = 3600, minute = 60, second = 1,
}

-- "213 days, 6 hours, 2 minutes and 35 seconds" → seconds, or nil. Years
-- are counted as 365 days.
function M.parse_age(text)
  if type(text) ~= "string" then return nil end
  local total, any = 0, false
  for n, unit in text:gmatch("(%d+)%s+(%a+)") do
    local u = unit:lower():gsub("s$", "")
    local secs = UNIT_SECONDS[u]
    if not secs then return nil end
    total = total + tonumber(n) * secs
    any = true
  end
  return any and total or nil
end

-- The whole line (as a log hit's text) → age seconds, logins; or nil. Lua
-- patterns, since plugins have no regex helper.
function M.parse_age_line(line)
  if type(line) ~= "string" then return nil end
  local age, logins = line:match("^%s*You are (.-) old and have logged in (%d+) times?%.%s*$")
  if not age then return nil end
  local secs = M.parse_age(age)
  if not secs then return nil end
  return secs, tonumber(logins)
end

-- Age now, from the last reading `sample` ({ age, at }) plus the time
-- online since, out of hour rows ({ hour, online }). Discworld's age only
-- runs while you're logged in; the hour the reading fell in counts only the
-- share after it. Nil without a sample.
function M.age_now(sample, hour_rows)
  if type(sample) ~= "table" or not tonumber(sample.age) or not tonumber(sample.at) then
    return nil
  end
  local at = tonumber(sample.at)
  local first = at - at % 3600
  local extra = 0
  for _, r in ipairs(hour_rows or {}) do
    local h, on = tonumber(r.hour), tonumber(r.online) or 0
    if h and h > first then
      extra = extra + on
    elseif h == first then
      extra = extra + on * (first + 3600 - at) / 3600
    end
  end
  return tonumber(sample.age) + math.floor(extra)
end

-- ---------------------------------------------------------------------
-- Presentation helpers
-- ---------------------------------------------------------------------

local EIGHTHS = { "▏", "▎", "▍", "▌", "▋", "▊", "▉" }

-- A horizontal bar `fraction` (0..1) of `width` cells, in eighth-cell steps.
-- Anything above zero shows at least a sliver.
function M.bar(fraction, width)
  if type(fraction) ~= "number" or fraction <= 0 then return "" end
  if fraction > 1 then fraction = 1 end
  local eighths = math.floor(fraction * width * 8 + 0.5)
  if eighths < 1 then eighths = 1 end
  local full, rest = math.floor(eighths / 8), eighths % 8
  return string.rep("█", full) .. (rest > 0 and EIGHTHS[rest] or "")
end

-- "51%", "<1%", "0%".
function M.percent(part, whole)
  if type(whole) ~= "number" or whole <= 0 or not part or part <= 0 then return "0%" end
  local p = part * 100 / whole
  if p < 1 then return "<1%" end
  return string.format("%d%%", math.floor(p + 0.5))
end

return M
