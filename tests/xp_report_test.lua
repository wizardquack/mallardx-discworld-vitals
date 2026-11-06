-- End-to-end test of the /xp table and the panel's "today" figure, run
-- against the real main.lua and real SQL: both read the same rows through
-- wiring no pure module covers. The host db is the sqlite3 command-line tool
-- on a temporary file.
-- Run from project root: `lua tests/xp_report_test.lua`.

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

-- ---------------------------------------------------------------------
-- db on the sqlite3 CLI
-- ---------------------------------------------------------------------

local db_path = os.tmpname()

local function quote(v)
  if v == nil then return "NULL" end
  if type(v) == "number" then return string.format("%d", v) end
  return "'" .. tostring(v):gsub("'", "''") .. "'"
end

local function bind(sql, params)
  local i = 0
  return (sql:gsub("%?", function()
    i = i + 1
    return quote((params or {})[i])
  end))
end

local function sqlite(sql, flags)
  local script = os.tmpname()
  local f = assert(io.open(script, "w"))
  f:write(sql, ";\n")
  f:close()
  local p = assert(io.popen(string.format("sqlite3 %s '%s' < '%s' 2>&1",
    flags or "", db_path, script)))
  local out = p:read("a")
  local ok = p:close()
  os.remove(script)
  assert(ok, out)
  return out
end

local function split(line)
  local out = {}
  for cell in (line .. "\t"):gmatch("(.-)\t") do out[#out + 1] = cell end
  return out
end

local function install_db()
  db = {
    exec = function(sql, params) sqlite(bind(sql, params)) return 1 end,
    query = function(sql, params)
      local lines = {}
      for l in sqlite(bind(sql, params), "-header -separator '\t'"):gmatch("[^\n]+") do
        lines[#lines + 1] = l
      end
      local rows = {}
      if #lines == 0 then return rows end
      local names = split(lines[1])
      for i = 2, #lines do
        local cells, row = split(lines[i]), {}
        for c, name in ipairs(names) do
          row[name] = tonumber(cells[c]) or cells[c]
        end
        rows[#rows + 1] = row
      end
      return rows
    end,
    transaction = function(fn) fn() end,
  }
end

-- ---------------------------------------------------------------------
-- Host stubs, enough to boot main.lua and run /xp
-- ---------------------------------------------------------------------

local function sink()
  return setmetatable({}, {
    __index = function() return function() return sink() end end,
  })
end

local function boot(name, overrides)
  local host = { gmcp = {}, ticks = {}, commands = {}, lines = {}, sent = {}, name = name, state = nil }
  local values = { show_xp_gains = false }
  for k, v in pairs(overrides or {}) do values[k] = v end

  gmcp = {
    on  = function(pkg, fn) host.gmcp[pkg] = fn end,
    get = function(path) if path == "char.info.name" then return host.name end end,
  }
  mxp      = { on_entity = function() end, get_entity = function() end }
  settings = { get = function(k) return values[k] end, on = function() end }
  storage  = { get = function() end, set = function() end, delete = function() end }
  world    = { on = function() end }
  events   = setmetatable({ emit = function() end },
    { __index = function() return function() return sink() end end })
  mud = setmetatable({
    span = function(text) return text end,
    note = function(...) host.lines[#host.lines + 1] = table.concat({ ... }) end,
    every = function(_, fn) host.ticks[#host.ticks + 1] = fn; return sink() end,
    delay = function(_, fn) fn(); return sink() end,
    command = function(cmd, fn) host.commands[cmd] = fn end,
    send = function(text) host.sent[#host.sent + 1] = text end,
    command_prefix = function() return "/" end,
    panel = function()
      local p = sink()
      return setmetatable({
        post = function(_, kind, s) if kind == "state" then host.state = s end end,
        on_message = function() end,
      }, { __index = p })
    end,
  }, { __index = function() return function() return sink() end end })

  dofile("src/main.lua")

  function host.tick()
    for _, fn in ipairs(host.ticks) do fn() end
  end
  function host.said(args)
    host.sent = {}
    host.commands["xp"]({ args = args })
    return host.sent[1]
  end
  function host.xp(args)
    host.lines = {}
    host.commands["xp"]({ args = args })
    return host.lines
  end
  return host
end

local function seed_hour(char, hour, earned, spent, online)
  sqlite(bind("INSERT INTO xp_hours (char, hour, earned, spent, online) VALUES (?, ?, ?, ?, ?)",
    { char, hour, earned, spent, online }))
end

-- One TM, stamped `ts`. Nothing paid for it, so it counts at full value.
local function seed_tm(char, ts)
  sqlite(bind([[INSERT INTO skill_increases
      (char, ts, server_time, skill, levels, bonus_delta, to_level, to_bonus, source)
      VALUES (?, ?, ?, 'fighting.melee.sword', 1, 1, 401, 300, '')]],
    { char, ts, tostring(ts) }))
end

local function columns(line)
  local out = {}
  for cell in line:gmatch("%S+") do out[#out + 1] = cell end
  return out
end

local function find_line(lines, prefix)
  for _, l in ipairs(lines) do
    if l:match("^%s*" .. prefix) then return l end
  end
end

-- ---------------------------------------------------------------------
-- Tests
-- ---------------------------------------------------------------------

install_db()
local tm_value = require("tm_value")
local TM = select(3, tm_value.increase_price(
  { levels = 1, to_level = 401, to_bonus = 300, bonus_delta = 1 }))

-- Midnight today.
local now = os.time()
local d = os.date("*t", now)
d.hour, d.min, d.sec, d.isdst = 0, 0, 0, nil
local midnight = os.time(d)

test("/xp lists earned, TMs, total, online, xp/hr, then spent", function()
  local host = boot("quack")
  seed_hour("quack", midnight, 3000000, 500000, 7200)
  seed_tm("quack", midnight + 60)
  local lines = host.xp("today")

  local head = columns(assert(find_line(lines, "hour"), "header"))
  eq(table.concat(head, " "), "hour earned TMs total online xp/hr spent", "header")

  local total = columns(assert(find_line(lines, "total"), "total row"))
  local gained = 3000000 + TM
  eq(total[2], "3.00M", "earned")
  eq(total[4], string.format("%.2fM", gained / 1e6), "total is earned + TMs")
  -- online takes two cells ("2h 00m"); two hours makes xp/hr half the total.
  eq(total[5] .. " " .. total[6], "2h 00m", "online")
  eq(total[7], string.format("%.2fM", gained / 2 / 1e6), "xp/hr is figured from the total")
  eq(total[8], "500k", "spent is the last column")
end)

test("the panel's today figure is earned + TMs, matching /xp's total", function()
  local host = boot("quack")
  host.tick()
  local total = columns(assert(find_line(host.xp("today"), "total"), "total row"))
  eq(host.state.xp_today, total[4], "panel figure")
end)

test("the panel's today figure ignores yesterday", function()
  local host = boot("vespa")
  seed_hour("vespa", midnight - 7200, 9000000, 0, 3600)
  seed_tm("vespa", midnight - 3600)
  seed_hour("vespa", midnight, 12345, 0, 600)
  host.tick()
  eq(host.state.xp_today, "12.3k", "today only")
end)

test("a TM paid for by an xp drop isn't added to today", function()
  local host = boot("tome")
  seed_hour("tome", midnight, 1000, TM, 600)
  seed_tm("tome", midnight + 60)
  sqlite(bind("INSERT INTO xp_drops (char, t, amount) VALUES (?, ?, ?)",
    { "tome", midnight + 90, TM }))
  host.tick()
  eq(host.state.xp_today, "1,000", "paid level")
end)

test("the setting still hides the figure", function()
  local host = boot("quack", { show_xp_today = false })
  host.tick()
  eq(host.state and host.state.xp_today, nil, "hidden")
end)

test("/xp say today counts earned unless asked for the total", function()
  local host = boot("wren")
  seed_hour("wren", midnight, 1000000, 0, 7200)
  seed_tm("wren", midnight + 60)
  eq(host.said("say today"), "say 1.00M xp today (2h, 500k xp/hr).", "earned")
  local gained = 1000000 + TM
  eq(host.said("gsay total today"), string.format(
    "group say %.2fM xp incl. TMs today (2h, %.0fk xp/hr).", gained / 1e6, gained / 2 / 1e3),
    "total")
end)

test("/xp say hour total only counts TMs from the span it covers", function()
  local host = boot("rook")
  seed_tm("rook", os.time() - 7200)   -- before the (empty) tracker's span
  eq(host.said("say hour total"), "say 0 xp incl. TMs in the last hour.", "no TMs")
end)

test("/xp say rejects a word it doesn't know, and says nothing", function()
  local host = boot("rook")
  eq(host.said("say today week"), nil, "nothing sent")
  assert(host.lines[#host.lines]:find("'week'", 1, true), "names the word")
end)

test("/xp say total refuses when the skill history can't be read", function()
  local host = boot("rook")
  local query = db.query
  db.query = function(sql, params)
    if sql:find("skill_increases", 1, true) then error("no such table") end
    return query(sql, params)
  end
  eq(host.said("say today total"), nil, "nothing false said")
  eq(host.said("say today"), "say 0 xp today.", "earned still works")
  db.query = query
end)

os.remove(db_path)
print(string.format("\n%d tests passed", passed))
