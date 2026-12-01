-- help.lua — the shared `/<command> help` page layout for the Discworld
-- plugin family (vitals, magic, mdt, mission-manager, vault-tracker).
--
-- Plugins can't share Lua modules, so this file is copied verbatim into each
-- plugin's src/. Change it in one place, then copy it to the others so every
-- help page keeps looking the same.
--
-- A page looks like:
--
--   /skill (or /sk) — inspect one skill's level, bonus and stat contributions
--     /skill <skill>            show level, bonus, and stat contributions
--     /skill <skill> <number>   also read the number as a target bonus AND level
--     /skill help               show this help
--
--     skills accept abbreviations: ma.sp.of → magic.spells.offensive
--     examples   /skill fi.me.sw  ·  /skill ma.sp.of 550
--     see also   /goals  ·  /skill-history
--
-- Command literals are bright cyan + bold, <placeholders> and [optional]
-- parts dim cyan, descriptions inherit the theme foreground, and notes are
-- muted. Named ANSI colours only, so light and dark themes both resolve them
-- to something legible. The command prefix is the user's `command_prefix`
-- setting, read fresh on every render so a live remap shows up at once.
--
-- Usage:
--
--   local help = require("help")
--   help.render({
--     cmd      = "skill",                 -- printed as /skill in the title
--     aliases  = { "sk" },                 -- optional: "(or /sk)"
--     summary  = "inspect one skill's level, bonus and stat contributions",
--     rows     = {                         -- { command line, description }
--       { "skill <skill>", "show level, bonus, and stat contributions" },
--       { "",              "a continuation line for the row above" },
--       { section = "time windows" },      -- a sub-heading between rows
--       { "1d 2w today",   "a row of plain values", kind = "arg" },
--     },
--     notes    = {                         -- optional; each one line
--       "plain muted text",
--       { "skills accept abbreviations: ", { "ma.sp.of", "accent" } },
--       { "used by ", { "goals", "cmd" }, " and ", { "score", "game" } },
--     },
--     examples = {                         -- optional; clickable (runs it)
--       "skill fi.me.sw",
--       { "goal add fi.me.sw bonus 550", run = false },  -- changes state:
--     },                                   -- shown, but not clickable
--     see_also = { "goals" },              -- optional; each opens that
--   })                                     -- command's help page
--
-- Note parts are plain strings (muted) or { text, kind } pairs where kind is
-- "cmd" (gets the prefix), "game" (an in-game command, no prefix), "accent"
-- or "arg". Row command lines get the prefix too, unless they start with
-- "!" — e.g. "!score" prints as "score" (an in-game command) — or carry
-- kind = "arg", which prints them unprefixed as values (time windows etc.).
-- All rows on a page share one description column, sections included.

local M = {}

M.STYLE = {
  title  = { fg = "light cyan", bold = true },
  cmd    = { fg = "light cyan", bold = true },
  game   = { fg = "light cyan", bold = true },
  arg    = { fg = "cyan" },
  accent = { fg = "cyan" },
  muted  = { fg = "light black" },
  label  = { fg = "light black", bold = true },
}

-- A row whose command is wider than this doesn't widen the column (which
-- would push every description on the page out to the right); its
-- description drops to the next line instead.
M.MAX_CMD_WIDTH = 34

local SEP = "  ·  "

function M.prefix()
  local ok, p = pcall(function() return mud.command_prefix() end)
  return (ok and type(p) == "string") and p or "/"
end

-- Display width: codepoints, not bytes, so → and — don't under-pad.
local function width(s)
  return (utf8 and utf8.len(s)) or #s
end

local function copy(t)
  local out = {}
  for k, v in pairs(t) do out[k] = v end
  return out
end

-- The spans for one command line: literal words in `cmd` style, <...> and
-- [...] groups (and a bare "...") in `arg` style. `p` is prepended.
local function command_spans(line, p, base)
  local spans = {}
  local text = p .. line
  local i = 1
  while i <= #text do
    -- Whichever comes first: a bracketed group or an ellipsis.
    local b = text:find("[<%[]", i)
    local e = text:find("...", i, true)
    local open = (b and e) and math.min(b, e) or b or e
    if not open then
      spans[#spans + 1] = mud.span(text:sub(i), base)
      break
    end
    if open > i then spans[#spans + 1] = mud.span(text:sub(i, open - 1), base) end
    local close
    local c = text:sub(open, open)
    if c == "<" then close = text:find(">", open, true)
    elseif c == "[" then close = text:find("]", open, true)
    else close = open + 2 end
    close = close or #text
    spans[#spans + 1] = mud.span(text:sub(open, close), M.STYLE.arg)
    i = close + 1
  end
  return spans, width(text)
end

-- Expand `line` (no prefix) for a row, returning its spans + display width.
local function row_command(line, p, kind)
  if line == "" then return {}, 0 end
  if kind == "arg" then return command_spans(line, "", M.STYLE.arg) end
  local game = line:match("^!(.*)$")
  if game then return command_spans(game, "", M.STYLE.game) end
  return command_spans(line, p, M.STYLE.cmd)
end

-- A command span for the examples / see-also lines. Clickable ones run a
-- command through the input line, so it reaches the plugin exactly as if
-- typed (that needs a connected world): an example runs itself, a see-also
-- runs `<command> help` -- a bare command may well do something else, so
-- every see-also target must answer `help`. `{ line, run = false }`
-- examples -- ones that change state -- print the same but don't click.
local function link(entry, p, suffix)
  local line, run = entry, true
  if type(entry) == "table" then line, run = entry[1], entry.run ~= false end
  local style = copy(M.STYLE.cmd)
  if run then
    style.underline = true
    style.send = p .. line .. (suffix or "")
  end
  return mud.span(p .. line, style)
end

local function note_line(parts, p)
  local spans = { mud.span("  ") }
  if type(parts) == "string" then parts = { parts } end
  for _, part in ipairs(parts) do
    if type(part) == "string" then
      if part ~= "" then spans[#spans + 1] = mud.span(part, M.STYLE.muted) end
    else
      local text, kind = part[1], part[2] or "accent"
      if kind == "cmd" then text = p .. text end
      spans[#spans + 1] = mud.span(text, M.STYLE[kind] or M.STYLE.accent)
    end
  end
  mud.note(table.unpack(spans))
end

-- A labelled line of clickable commands: "  examples   /a  ·  /b".
local function link_line(label, lines, p, suffix)
  local spans = { mud.span("  "), mud.span(string.format("%-10s", label), M.STYLE.label) }
  for i, entry in ipairs(lines) do
    if i > 1 then spans[#spans + 1] = mud.span(SEP, M.STYLE.muted) end
    spans[#spans + 1] = link(entry, p, suffix)
  end
  mud.note(table.unpack(spans))
end

-- The title line on its own, for pages that print extra sections after it.
function M.title(spec, p)
  p = p or M.prefix()
  local spans = { mud.span(p .. spec.cmd, M.STYLE.title) }
  if spec.aliases and #spec.aliases > 0 then
    local alt = {}
    for i, a in ipairs(spec.aliases) do alt[i] = p .. a end
    spans[#spans + 1] = mud.span(" (or " .. table.concat(alt, ", ") .. ")", M.STYLE.muted)
  end
  if spec.summary then
    spans[#spans + 1] = mud.span(" — " .. spec.summary, { bold = true })
  end
  mud.note(table.unpack(spans))
end

-- A muted section heading inside a page, e.g. "skills" before a list.
function M.section(label)
  mud.note(mud.span("  "), mud.span(label, M.STYLE.label))
end

function M.render(spec)
  local p = M.prefix()
  M.title(spec, p)

  local built, w = {}, 0
  for i, row in ipairs(spec.rows or {}) do
    if row.section then
      built[i] = { section = row.section }
    else
      local spans, rw = row_command(row[1], p, row.kind)
      built[i] = { spans = spans, w = rw, desc = row[2] }
      if rw <= M.MAX_CMD_WIDTH and rw > w then w = rw end
    end
  end
  local gutter = string.rep(" ", 2 + w + 3)
  for i, b in ipairs(built) do
    if b.section then
      if i > 1 then mud.note("") end
      M.section(b.section)
      goto continue
    end
    local line = { mud.span("  ") }
    for _, s in ipairs(b.spans) do line[#line + 1] = s end
    local desc = b.desc ~= nil and b.desc ~= ""
    if desc and b.w > w then
      -- Too wide for the column: the description drops to its own line.
      mud.note(table.unpack(line))
      mud.note(mud.span(gutter), mud.span(b.desc))
    else
      if desc then
        line[#line + 1] = mud.span(string.rep(" ", w - b.w + 3))
        line[#line + 1] = mud.span(b.desc)
      end
      mud.note(table.unpack(line))
    end
    ::continue::
  end

  local footer = spec.notes or spec.examples or spec.see_also
  if footer and #built > 0 then mud.note("") end
  for _, n in ipairs(spec.notes or {}) do note_line(n, p) end
  if spec.examples and #spec.examples > 0 then link_line("examples", spec.examples, p) end
  if spec.see_also and #spec.see_also > 0 then link_line("see also", spec.see_also, p, " help") end
end

return M
