-- text chart: the result as plain text.
local render = require("dbdash.render")
local resultset = require("dbdash.db.resultset")
local helpers = require("tests.helpers")
local eq = MiniTest.expect.equality
local T = MiniTest.new_set()

local function lines(rs, show, width, style)
  show.type = "text"
  return render.render(rs, show, { width = width or 40, style = style }).lines
end

local function rs(cols, rows, extra)
  local columns = {}
  for i, c in ipairs(cols) do
    columns[i] = { name = c[1], type = c[2] }
  end
  return resultset.new(columns, rows, extra)
end

T["one line per row; cells joined by spaces; strings as they are"] = function()
  local r = rs({ { "msg", "string" }, { "n", "integer" }, { "ok", "boolean" } }, {
    { "  start  ", 1, true },
    { "a\nb", 2.5, false },
    { vim.NIL, vim.NIL, vim.NIL },
  })
  eq(lines(r, { title = "Log" }), { "  start   1 true", "a", "b 2.5 false", "  " })
end

T["level (a column of role level, or show.level: auto), its class and color"] = function()
  local Tc = require("dbdash.render.charts.text.content")
  eq({
    Tc.level("2026 ERROR db down"),
    Tc.level("warn: slow"),
    Tc.level("terror"),
    Tc.level("all fine"),
  }, { "error", "warning", nil, nil })
  local r = rs({ { "lvl", "string" }, { "msg", "string" } }, {
    { "INFO", "started" },
    { "err", "lost connection" },
    { vim.NIL, "plain" },
  })
  local out = render.render(
    r,
    helpers.roles({ type = "text", level_column = "lvl", columns = helpers.columns({ "msg" }, r) }),
    { width = 40 }
  )
  local by_row = {}
  for _, h in ipairs(out.hl) do
    by_row[h.row] = h.group
  end
  eq({ by_row[0], by_row[1], by_row[2] }, { "DiagnosticInfo", "DiagnosticError", "DbDashText" })
  out = render.render(
    rs({ { "m", "string" } }, { { "x WARN y" } }),
    { type = "text", level = "auto" },
    { width = 40 }
  )
  eq(out.hl[1].group, "DiagnosticWarn")
end

T["dedup: exact, numbers, signature (consecutive lines, ×N)"] = function()
  local r = rs({ { "m", "string" } }, {
    { "retry 1 failed" },
    { "retry 2 failed" },
    { "retry 2 failed" },
    { "done" },
    { "ok" },
  })
  eq(lines(r, { dedup = "exact" }), { "retry 1 failed", "retry 2 failed  ×2", "done", "ok" })
  eq(lines(r, { dedup = "numbers" }), { "retry 1 failed  ×3", "done", "ok" })
  eq(lines(r, { dedup = "signature" }), { "retry 1 failed  ×3", "done  ×2" })
end

T["pretty_json indents a JSON line, keys in order"] = function()
  local r = rs({ { "m", "string" } }, { { '{"b":1,"a":[true,null,"x"],"o":{}}' }, { "not json" } })
  eq(lines(r, { pretty_json = true }), {
    "{",
    '  "b": 1,',
    '  "a": [',
    "    true,",
    "    null,",
    '    "x"',
    "  ],",
    '  "o": {}',
    "}",
    "not json",
  })
end

T["columns, separator, cell.null content; tabs and CR"] = function()
  local r = rs({ { "a", "string" }, { "b", "string" } }, { { "x\ty", "1" }, { vim.NIL, "2\r\n3" } })
  eq(
    lines(
      r,
      { columns = helpers.columns({ "b", { column = "a" } }, r), separator = " | " },
      nil,
      { ["cell.null"] = { content = "-" } }
    ),
    {
      "1 | x   y", -- the tab stops at column 8 of the line
      "2",
      "3 | -",
    }
  )
  local o = render.render(
    r,
    { type = "text", columns = helpers.columns({ "nope" }, r) },
    { width = 40 }
  )
  eq(o.lines[1], "columns: no column 'nope' in the result")
end

T["long lines wrap by display width, or are cut with white-space: nowrap"] = function()
  local r = rs({ { "s", "string" } }, { { ("abcdefghij"):rep(3) }, { ("中"):rep(12) } })
  eq(lines(r, {}, 20), { "abcdefghijabcdefghij", "abcdefghij", ("中"):rep(10), ("中"):rep(2) })
  eq(
    lines(r, {}, 20, { line = { ["white-space"] = "nowrap" } }),
    { "abcdefghijabcdefghij", ("中"):rep(10) }
  )
end

T["no rows; truncated results"] = function()
  local o = render.render(rs({ { "s", "string" } }, {}), { type = "text" }, { width = 40 })
  eq({ o.lines, o.hl[1].group }, { { "(no rows)" }, "DbDashMuted" })
  eq(lines(rs({ { "s", "string" } }, { { "a" } }, { truncated = true }), {}), {
    "a",
    "… showing the first 1 rows (query.max_rows)",
  })
end

T["mode: markdown and code, treesitter's highlights, concealed parts out"] = function()
  local M = require("dbdash.render.charts.text.markup")
  local out, rows, spans = M.highlight("A **b** [c](http://x)\n\n```\ncode\n```", "markdown")
  eq(out, { "A b c", "", "code" })
  eq(rows, { 0, 1, 3 })
  local groups = {}
  for _, sp in ipairs(spans) do
    groups[sp[4]] = { sp[1], sp[2], sp[3] }
  end
  eq(groups["@markup.strong.markdown_inline"], { 0, 2, 3 })
  eq(groups["@markup.link.label.markdown_inline"], { 0, 4, 5 })
  -- without the language's parser: the text as it is
  eq({ M.highlight("a\nb", "no-such-language") }, { { "a", "b" }, { 0, 1 }, {} })
  local r = rs({ { "src", "string" } }, { { "local x = 1" }, { "return x" } })
  local o = render.render(
    r,
    { type = "text", mode = "code", code_language = "lua" },
    { width = 40 }
  )
  local kw = {}
  for _, h in ipairs(o.hl) do
    if h.group == "@keyword.lua" or h.group == "@keyword.return.lua" then
      kw[#kw + 1] = { h.row, h.col_s, h.col_e }
    end
  end
  eq(kw, { { 0, 0, 5 }, { 1, 0, 6 } })
  -- wrapped: a highlight follows its words to the next line
  local w = render.render(
    rs({ { "t", "string" } }, { { "aaaa bbbb cccc dddd **eeee**" } }),
    { type = "text", mode = "markdown" },
    { width = 20 }
  )
  eq(w.lines, { "aaaa bbbb cccc dddd", "eeee" })
  local strong
  for _, h in ipairs(w.hl) do
    if h.group == "@markup.strong.markdown_inline" then
      strong = { h.row, h.col_s, h.col_e }
    end
  end
  eq(strong, { 1, 0, 4 })
end

return T
