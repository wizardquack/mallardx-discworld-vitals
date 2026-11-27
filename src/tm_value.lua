-- TM value for /xp: which recorded skill increases were TMs, and what xp
-- they would have cost to buy.
--
-- A TM (a level gained by using a skill) costs no xp, so the xp ledger never
-- sees it — but it is progress worth exactly what the same level would have
-- cost to learn, and /xp counts it at that price next to the xp earned.
--
-- The game prints nothing of its own when a TM happens; the only record is
-- the `hskills` listing (src/skill_history.lua), which shows TMs, advances
-- and lessons alike. Two facts tell them apart:
--
--   * A TM is always ONE level. Anything bigger was paid for.
--   * A paid level drops the character's unspent xp by its price. The drop
--     shows up in the next char.vitals frame — seconds later, or much later
--     when the player goes idle straight after advancing (the game only
--     sends a frame in reply to a command).
--
-- So every increase is offered the xp drops (src/xp_daily.lua records them
-- with their times) from shortly before it to a while after, and a drop can
-- only pay for an increase whose price range it fits: no cheaper than the
-- cheapest way to buy those levels, no dearer than self-teaching them.
-- Pairs are settled nearest-first, each drop paying for one increase, so a
-- big advance a minute away can't be mistaken for a TM's payment and a
-- TM can't steal a neighbour's drop. A single-level increase left unpaid is
-- a TM.
--
-- The one guess this can't avoid: a single level bought where we weren't
-- watching (another client, before the logs start) reads as a TM.
--
-- Language skills sit outside all of this. They're independent of the xp
-- system — a level has no xp price, so it can't be a TM worth anything, and
-- it can't be what an xp drop paid for. classify drops them before matching,
-- so they neither count as TMs nor claim a drop from a real advance nearby.
--
-- Price: what the level costs from an optimal teacher — a specialist with
-- an unlimited teaching bonus, the same "optimal teacher" the /skill
-- planner prices goals with. That's the cheapest a player can buy any level
-- for, at any level — except a primary skill below level 300, which the
-- guild sells cheaper still: a TM there is worth the guild price, since
-- that's what the level would otherwise have cost.
--
-- Primaries come from the caller (src/guild_primaries.lua via main.lua) as
-- a predicate. Without one we can't tell, so every skill below 300 may match
-- a guild-priced drop and every TM is worth the optimal-teacher price.
--
-- Pure Lua apart from require("cost").

local cost = require("cost")

local M = {}

-- How far from the hskills stamp a payment can land. The game's stamp and
-- the client's clock disagree by up to a couple of minutes either way
-- (measured on real logs: drops land 114s before to 116s after, median 29s
-- after), and a player who goes idle right after advancing doesn't see the
-- drop until their next command.
M.DROP_BEFORE = 300
M.DROP_AFTER  = 3600

-- Slack on the price range: a drop is net of any xp earned between the two
-- frames it spans, and the price model rounds.
M.PRICE_SLACK = 0.1

-- An optimal teacher's effective bonus: unlimited, so the specialist cap in
-- cost.capped_teaching_bonus is what applies.
local OPTIMAL_ETB = math.huge

-- True for a recorded increase of a language skill ("spoken Dwarfish"),
-- which `hskills` shows as the only kind of skill with no bonus.
function M.is_language(inc)
  return tonumber(inc.to_bonus) == nil
end

-- Price bounds and value of ONE level, learning `level` → level+1 with
-- `bonus` (the bonus before the level).
--   lo     the cheapest it could have been bought for (guild below 300, or
--          an optimal teacher)
--   hi     self-teaching it
--   value  what a TM is worth: the guild price for a primary below 300,
--          otherwise an optimal teacher's price
-- `primary` is true / false when known, nil when it isn't (guild counts
-- toward lo, value stays the optimal price).
function M.level_price(level, bonus, primary)
  bonus = math.max(bonus, 0)
  local cetb = cost.capped_teaching_bonus(bonus, OPTIMAL_ETB, true)
  local optimal = cost.teach_cost_per_level(level, bonus, cetb)
  local self_c = cost.self_teach_cost_per_level(level, bonus)
  local lo, value = optimal, optimal
  if level < cost.GUILD_TEACH_MAX_LEVEL and primary ~= false then
    local guild = cost.guild_advance_cost(level)
    lo = math.min(lo, guild)
    if primary then value = guild end
  end
  return lo, math.max(self_c, optimal), value
end

-- Price bounds of a whole recorded increase ({ levels, to_level, to_bonus,
-- bonus_delta }). Bonus at the levels in between isn't recorded; it's
-- interpolated between the before and after figures, which is close enough
-- for a range with PRICE_SLACK either side. `primary` as for level_price.
function M.increase_price(inc, primary)
  local n = tonumber(inc.levels) or 1
  local to_level = tonumber(inc.to_level)
  local to_bonus = tonumber(inc.to_bonus)
  local from_bonus = to_bonus - (tonumber(inc.bonus_delta) or 0)
  local from_level = to_level - n
  local lo, hi, value = 0, 0, 0
  for i = 0, n - 1 do
    local b = from_bonus + (to_bonus - from_bonus) * i / n
    local l, h, v = M.level_price(from_level + i, b, primary)
    lo, hi, value = lo + l, hi + h, value + v
  end
  return lo, hi, value
end

-- What classify needs to see to settle the TMs of the window [from, to]
-- (either bound may be nil): drop_lo, drop_hi, inc_lo, inc_hi. Drops reach
-- as far as a TM inside the window could be paid from. Increases reach
-- further, because one just outside the window can claim a drop inside it;
-- anything beyond inc_lo/inc_hi can't touch those drops, so leaving it out
-- changes nothing.
function M.reach(from, to)
  local margin = M.DROP_AFTER + M.DROP_BEFORE
  return from and from - margin or nil, to and to + margin or nil,
         from and from - margin - M.DROP_AFTER or nil,
         to and to + margin + M.DROP_BEFORE or nil
end

-- Split recorded increases into TMs and paid increases.
--
--   increases  { { ts, skill, levels, to_level, to_bonus, bonus_delta }, ... }
--              exact rows from history_store (any order); language skills
--              are ignored, and come back in neither list
--   drops      { { t, amount }, ... } xp drops for the same character
--   primary    optional function(skill) → true | false | nil, whether the
--              skill is one of the character's primaries (nil = unknown)
--
-- Returns tms, paid:
--   tms   { { ts, skill, level, value }, ... } oldest first, `level` the
--         level gained (to_level)
--   paid  { { inc, drop }, ... } in no particular order — the increases a
--         drop was matched to (useful for testing and diagnostics)
function M.classify(increases, drops, primary)
  local function prim(skill)
    if primary then return primary(skill) end
    return nil
  end
  local priced = {}
  for _, inc in ipairs(increases) do
    if not M.is_language(inc) then priced[#priced + 1] = inc end
  end
  increases = priced

  local pairs_ = {}
  for i, inc in ipairs(increases) do
    local lo, hi = M.increase_price(inc, prim(inc.skill))
    lo, hi = lo * (1 - M.PRICE_SLACK), hi * (1 + M.PRICE_SLACK)
    for j, d in ipairs(drops) do
      local dt = d.t - tonumber(inc.ts)
      if dt >= -M.DROP_BEFORE and dt <= M.DROP_AFTER
          and d.amount >= lo and d.amount <= hi then
        pairs_[#pairs_ + 1] = { i = i, j = j, dist = math.abs(dt) }
      end
    end
  end
  table.sort(pairs_, function(a, b)
    if a.dist ~= b.dist then return a.dist < b.dist end
    if a.i ~= b.i then return a.i < b.i end
    return a.j < b.j
  end)

  local inc_paid, drop_used, paid = {}, {}, {}
  for _, p in ipairs(pairs_) do
    if not inc_paid[p.i] and not drop_used[p.j] then
      inc_paid[p.i], drop_used[p.j] = true, true
      paid[#paid + 1] = { inc = increases[p.i], drop = drops[p.j] }
    end
  end

  local tms = {}
  for i, inc in ipairs(increases) do
    if tonumber(inc.levels) == 1 and not inc_paid[i] then
      local _, _, value = M.increase_price(inc, prim(inc.skill))
      tms[#tms + 1] = { ts = tonumber(inc.ts), skill = inc.skill,
                        level = tonumber(inc.to_level), value = value }
    end
  end
  table.sort(tms, function(a, b) return a.ts < b.ts end)
  return tms, paid
end

return M
