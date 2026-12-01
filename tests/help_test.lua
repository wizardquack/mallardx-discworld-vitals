-- Tests for src/help.lua, the shared help-page layout. Standalone stubs, so
-- this file is copied verbatim alongside help.lua into each plugin.
-- Run from project root: `lua tests/help_test.lua`.

package.path = "./src/?.lua;" .. package.path

local notes, prefix
local function reset(p)
  notes, prefix = {}, p or "/"
  mud = {
    span = function(text, style)
      assert(type(text) == "string" and text ~= "", "empty span")
      return { text = text, style = style }
    end,
    note = function(...)
      local spans, text = {}, ""
      for i = 1, select("#", ...) do
        local x = select(i, ...)
        if type(x) == "string" then x = { text = x } end
        spans[#spans + 1] = x
        text = text .. x.text
      end
      notes[#notes + 1] = { text = text, spans = spans }
    end,
    command_prefix = function() return prefix end,
  }
end

local passed = 0
local function test(name, fn)
  reset()
  local ok, err = pcall(fn)
  if ok then
    passed = passed + 1
    print("PASS: " .. name)
  else
    print("FAIL: " .. name .. " — " .. tostring(err))
    os.exit(1)
  end
end

local function find_span(text)
  for _, n in ipairs(notes) do
    for _, s in ipairs(n.spans) do
      if s.text == text then return s end
    end
  end
end

local function render(spec)
  package.loaded["help"] = nil
  require("help").render(spec)
end

local PAGE = {
  cmd = "thing", aliases = { "th" },
  summary = "do the thing",
  rows = {
    { "thing <name>",   "one thing" },
    { "thing list",     "every thing" },
    { "",               "a continuation" },
    { "thing add <name> <with> <a> <very> <long> <tail>", "overflowing" },
  },
  notes = { { "plain, then ", { "thing", "cmd" }, " and ", { "look", "game" } } },
  examples = { "thing foo", { "thing add foo", run = false } },
  see_also = { "other" },
}

test("title carries prefix, aliases and summary", function()
  render(PAGE)
  assert(notes[1].text == "/thing (or /th) — do the thing", notes[1].text)
end)

test("descriptions share one column; a continuation row lines up under it", function()
  render(PAGE)
  local a = notes[2].text:find("one thing", 1, true)
  local b = notes[3].text:find("every thing", 1, true)
  local c = notes[4].text:find("a continuation", 1, true)
  assert(a and a == b and b == c, ("columns %s %s %s"):format(a, b, c))
end)

test("an over-wide row drops its description to the next line, in the column", function()
  render(PAGE)
  assert(notes[5].text == "  /thing add <name> <with> <a> <very> <long> <tail>", notes[5].text)
  local col = notes[2].text:find("one thing", 1, true)
  assert(notes[6].text:find("overflowing", 1, true) == col, notes[6].text)
end)

test("placeholders are styled apart from literals", function()
  render(PAGE)
  local ph = find_span("<name>")
  assert(ph and ph.style and ph.style.fg == "cyan" and not ph.style.bold, "placeholder style")
  assert(find_span("/thing ").style.bold, "literal style")
end)

test("note kinds: cmd gets the prefix, game doesn't", function()
  render(PAGE)
  assert(find_span("/thing"), "cmd prefixed")
  assert(find_span("look"), "game unprefixed")
end)

test("examples click through to the command unless run = false", function()
  render(PAGE)
  assert(find_span("/thing foo").style.send == "/thing foo", "clickable example")
  local inert = find_span("/thing add foo")
  assert(inert and inert.style.send == nil and not inert.style.underline, "inert example")
  assert(find_span("/other").style.send == "/other help", "see-also opens its help")
end)

test("a remapped command prefix shows everywhere", function()
  reset("#")
  render(PAGE)
  assert(notes[1].text:find("^#thing %(or #th%)"), notes[1].text)
  assert(find_span("#thing foo").style.send == "#thing foo", "example uses prefix")
end)

test("falls back to / on a host without command_prefix", function()
  mud.command_prefix = nil
  render(PAGE)
  assert(notes[1].text:find("^/thing"), notes[1].text)
end)

test("page width doesn't count multi-byte glyphs as several columns", function()
  render({ cmd = "x", rows = { { "x → y", "first" }, { "x abcde", "second" } } })
  local function col(text, word)
    return utf8.len(text:sub(1, text:find(word, 1, true) - 1))
  end
  assert(col(notes[2].text, "first") == col(notes[3].text, "second"), "aligned")
end)

test("sections head their rows; all rows share one column", function()
  render({ cmd = "x", rows = {
    { "x a", "first" },
    { section = "values" },
    { "1d 2w", "second", kind = "arg" },
  } })
  assert(notes[3].text == "", "blank line before a section")
  assert(notes[4].text == "  values", notes[4].text)
  assert(notes[2].text:find("first", 1, true) == notes[5].text:find("second", 1, true), "aligned")
  assert(notes[5].text:find("^  1d 2w"), "arg rows unprefixed: " .. notes[5].text)
  assert(find_span("1d 2w").style.fg == "cyan", "arg style")
end)

print("---")
print(passed .. " passed")
