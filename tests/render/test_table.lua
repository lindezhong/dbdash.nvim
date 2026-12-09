local fx = require("tests.render.fixtures")
local helpers = require("tests.helpers")
local render = require("dbdash.render")
local resultset = require("dbdash.db.resultset")
local eq = MiniTest.expect.equality
local T = MiniTest.new_set()

---Render a table; `style`: a style sheet for the chart (selector -> properties).
local function out(rs, show, width, style)
  show.type = "table"
  return render.render(rs, show, { width = width or 80, style = style })
end

T["golden: all columns"] = function()
  helpers.golden("table/box/all_columns", out(fx.departments(), { title = "Departments" }))
end

T["golden: columns with label and width"] = function()
  local rs = fx.departments()
  helpers.golden(
    "table/box/column_list",
    out(rs, {
      columns = helpers.columns({
        { column = "department", label = "部门", width = 10 },
        { column = "headcount", label = "人数" },
        { column = "manager", label = "Manager" },
        { column = "missing", label = "Missing" },
      }, rs),
    }, nil, { header = { color = "blue", ["font-weight"] = "bold" } })
  )
end

T["golden: narrow window shrinks widest columns"] = function()
  helpers.golden("table/box/narrow", out(fx.departments(), {}, 40))
end

T["golden: no border, row lines"] = function()
  helpers.golden(
    "table/box/no_border",
    out(fx.departments(), {}, nil, { table = { border = "none" } })
  )
  helpers.golden(
    "table/box/show_lines",
    out(fx.departments(), {}, nil, { rule = { display = "block" } })
  )
end

T["golden: empty and truncated results"] = function()
  local rs = resultset.new({ { name = "a", type = "string" } }, {})
  helpers.golden("table/box/empty", out(rs, {}))
  rs = resultset.new({ { name = "n", type = "integer" } }, { { 1 }, { 2 } }, { truncated = true })
  helpers.golden("table/box/truncated", out(rs, {}))
end

T["false is shown as false, not NULL"] = function()
  local rs = resultset.new(
    { { name = "b", type = "boolean" } },
    { { false }, { true }, { vim.NIL } }
  )
  local text = table.concat(out(rs, {}).lines, "\n")
  eq({ text:find("false", 1, true) ~= nil, text:find("true", 1, true) ~= nil }, { true, true })
  local _, nulls = text:gsub("NULL", "")
  eq(nulls, 1)
end

T["every line fits the width and has the same display width"] = function()
  local o = out(fx.departments(), {}, 40)
  local W = require("dbdash.util.width")
  local w = W.width(o.lines[1])
  for _, l in ipairs(o.lines) do
    eq(W.width(l), w)
    eq(W.width(l) <= 40, true)
  end
end

T["values are formatted by type"] = function()
  local tbl = require("dbdash.render.format")
  eq(tbl.value_text(vim.NIL, "string", "NULL"), "NULL")
  eq(tbl.value_text("\1\255", "bytes", "NULL"), "\\x01ff")
  eq(tbl.value_text(1.5, "number", "NULL"), "1.5")
  eq(tbl.value_text(true, "boolean", "NULL"), "true")
  eq(tbl.value_text("a\nb", "string", "NULL"), "a↵b")
  eq(tbl.value_text({ 1, 2 }, "array", "NULL"), "[1,2]")
end

T["unknown chart types are reported in place of the chart"] = function()
  local o = render.render(fx.departments(), { type = "no_such_chart" }, { width = 80 })
  eq(o.lines[1]:find("unknown style 'chart/no_such_chart/canvas'", 1, true) ~= nil, true)
  eq(o.hl[1].group, "DbDashError")
end

T["highlight specs"] = function()
  local hl = require("dbdash.css.hl")
  eq(hl.parse("bold blue"), { bold = true, fg = "blue" })
  eq(hl.parse("#3498db on black"), { fg = "#3498db", bg = "black" })
  eq(hl.parse("bright_blue"), { fg = "lightblue" })
  eq(hl.parse("#abc"), { fg = "#aabbcc" })
  eq(select(2, hl.parse("sparkly")) ~= nil, true)
  eq(hl.color("Comment"), "Comment")
  local g = hl.color("bold #ff0000")
  eq(g, "DbDashC_bold_ff0000")
  eq(vim.api.nvim_get_hl(0, { name = g }).bold, true)
  eq(hl.color("sparkly", "DbDashHeader"), "DbDashHeader")
  vim.cmd("hi clear")
  hl.setup()
  eq(vim.api.nvim_get_hl(0, { name = g }).fg, 0xff0000)
end

T["long cells wrap; white-space: nowrap cuts; break-all; newlines"] = function()
  local rs = resultset.new(
    { { name = "k", type = "string" }, { name = "v", type = "string" } },
    { { "a", "the quick brown fox jumps" }, { "b", "x\ny" } }
  )
  local o = out(rs, {}, 20)
  eq(o.lines[4], "│ a │ the quick    │")
  eq(o.lines[5], "│   │ brown fox    │")
  eq(o.lines[6], "│   │ jumps        │")
  eq(o.lines[7], "│ b │ x            │")
  eq(o.lines[8], "│   │ y            │")
  o = out(rs, {}, 20, { cell = { ["white-space"] = "nowrap" } })
  eq(o.lines[4], "│ a │ the quick b… │")
  eq(o.lines[5], "│ b │ x↵y          │")
  o = out(rs, {}, 20, { cell = { ["word-break"] = "break-all" } })
  eq(o.lines[4], "│ a │ the quick br │")
end

T["cell width and height: columns and cell { width, height }"] = function()
  local rs = resultset.new({ { name = "v", type = "string" } }, { { "one two three four five" } })
  local o = out(rs, { columns = helpers.columns({ { column = "v", width = 7, height = 2 } }, rs) })
  eq(
    { o.lines[4], o.lines[5], o.lines[6] },
    { "│ one two │", "│ three…  │", "└─────────┘" }
  )
  o = out(rs, {}, nil, { cell = { width = 9, height = 1 } })
  eq(
    { o.lines[4], o.lines[5] },
    { "│ one two…  │", "└───────────┘" }
  )
end

T["a wrapped row keeps its colors on every line"] = function()
  local rs = resultset.new(
    { { name = "n", type = "integer" }, { name = "t", type = "string" } },
    { { 9, "aa bb" } }
  )
  local o = out(rs, {
    columns = helpers.columns({
      { column = "n", thresholds = { { value = 5, class = "hot" } } },
      { column = "t", width = 2 },
    }, rs),
  }, nil, { ["cell.hot"] = { color = "#ff0000" } })
  local rows = {}
  for _, h in ipairs(o.hl) do
    if h.group:match("^DbDashCss_") then
      rows[h.row] = true
    end
  end
  eq({ rows[3], rows[4] }, { true, true })
end

T["CSS: border styles, padding, align, vertical-align, stripes, text-overflow"] = function()
  local rs = resultset.new(
    { { name = "k", type = "string" }, { name = "n", type = "integer" } },
    { { "a", 1 }, { "bb", 22 } }
  )
  local o = out(rs, {}, nil, { table = { border = "rounded" } })
  eq({ o.lines[1], o.lines[3], o.lines[6] }, {
    "╭────┬────╮",
    "├────┼────┤",
    "╰────┴────╯",
  })
  o = out(rs, {}, nil, { table = { border = "ascii" }, cell = { padding = 0 } })
  eq({ o.lines[1], o.lines[2], o.lines[4] }, { "+--+--+", "|k | n|", "|a | 1|" })
  o = out(rs, {}, nil, { table = { border = "none" } })
  eq(o.lines[1], "k    n")
  o = out(rs, {
    columns = helpers.columns({
      { column = "k", align = "right" },
      { column = "n", align = "center", width = 5 },
    }, rs),
  })
  eq(o.lines[4], "│  a │   1   │")
  -- vertical_align: the short cell sits in the middle of a three-line row
  rs = resultset.new(
    { { name = "a", type = "string" }, { name = "b", type = "string" } },
    { { "x", "one two three" } }
  )
  o = out(
    rs,
    { columns = helpers.columns({ "a", { column = "b", width = 5 } }, rs) },
    nil,
    { cell = { ["vertical-align"] = "middle" } }
  )
  eq(
    { o.lines[4], o.lines[5], o.lines[6] },
    { "│   │ one   │", "│ x │ two   │", "│   │ three │" }
  )
  -- text-overflow
  o = out(
    rs,
    { columns = helpers.columns({ "a", { column = "b", width = 6 } }, rs) },
    nil,
    { cell = { ["white-space"] = "nowrap", ["text-overflow"] = "..." } }
  )
  eq(o.lines[4], "│ x │ one... │")
  -- stripes: even rows get a background below the other colors
  rs = resultset.new({ { name = "a", type = "integer" } }, { { 1 }, { 2 } })
  o = out(rs, {}, nil, { ["row:nth-child(even)"] = { ["background-color"] = "#202020" } })
  local bg = vim.tbl_filter(function(h)
    return h.priority == 50
  end, o.hl)
  eq(#bg, 1)
  eq(bg[1].row, 4)
end

T["DataTables-like: sort, rows shown, column format and color, row thresholds"] = function()
  local rs = resultset.new(
    { { name = "k", type = "string" }, { name = "n", type = "number" } },
    { { "a", 1234.5 }, { "b", vim.NIL }, { "c", 99 } }
  )
  local o = out(rs, { sort = { column = "n", order = "desc" } })
  eq(
    { o.lines[4]:sub(1, 6), o.lines[5]:sub(1, 6), o.lines[6]:sub(1, 6) },
    { "│ a ", "│ c ", "│ b " }
  )
  o = out(rs, { sort = "k" }, nil, { table = { ["line-clamp"] = 1 } })
  eq(o.lines[#o.lines], "… 2 more rows (table line-clamp)")
  o = out(
    rs,
    { columns = helpers.columns({ "k", { column = "n", format = "{:,.1f}" } }, rs) },
    nil,
    { ["cell[column=n]"] = { color = "Special" } }
  )
  eq(o.lines[4], "│ a │ 1,234.5 │")
  local special = vim.tbl_filter(function(h)
    return h.group == "Special"
  end, o.hl)
  -- every cell of the column, the NULL one too: an author rule wins over the default
  -- sheet's cell.null (the cascade, as in a browser)
  eq(#special, 3)
  o = out(rs, { row_thresholds = { column = "n", steps = { { value = 1000, class = "danger" } } } })
  local red = vim.tbl_filter(function(h)
    return h.row == 3 and h.group == "DiagnosticError"
  end, o.hl)
  eq(#red, 2) -- both cells of the row with 1234.5
end

T["mappings: a cell's text and class, a column's else the show's"] = function()
  local rs = resultset.new(
    { { name = "k", type = "string" }, { name = "code", type = "integer" } },
    { { "a", 200 }, { "b", 503 }, { "c", vim.NIL } }
  )
  local o = out(rs, {
    mappings = { { special = "null", text = "-" } },
    columns = helpers.columns({
      "k",
      {
        column = "code",
        mappings = { { value = 200, text = "OK" }, { range = { 500, 599 }, class = "danger" } },
      },
    }, rs),
  })
  eq(
    { o.lines[4], o.lines[5], o.lines[6] },
    { "│ a │   OK │", "│ b │  503 │", "│ c │ NULL │" }
  )
  local red = vim.tbl_filter(function(h)
    return h.row == 4 and h.group == "DiagnosticError"
  end, o.hl)
  eq(#red, 1)
  o = out(rs, { mappings = { { special = "null", text = "-" }, { value = "a", text = "A" } } })
  eq({ o.lines[4]:sub(1, 6), o.lines[6] }, { "│ A ", "│ c │    - │" })
end

T["columns' display: gauges, sparkline, json, pill, color-background"] = function()
  local rs = resultset.new({
    { name = "host", type = "string" },
    { name = "cpu", type = "integer" },
    { name = "trend", type = "string" },
    { name = "meta", type = "string" },
    { name = "tags", type = "string" },
  }, {
    { "a", 25, "1,3,2,5", '{"zone":"eu"}', "web, prod" },
    { "b", 100, "[5,4,1]", "plain", "db" },
  })
  local o = out(rs, {
    columns = helpers.columns({
      "host",
      { column = "cpu", display = "gauge", thresholds = { { value = 90, class = "danger" } } },
      { column = "trend", display = "sparkline" },
      { column = "meta", display = "json" },
      { column = "tags", display = "pill" },
    }, rs),
  }, 100)
  helpers.golden("table/box/display", o)
  local text = table.concat(o.lines, "\n")
  eq(text:find("│ ██▌        25 ", 1, true) ~= nil, true) -- a quarter of 0..100, at the left
  eq(text:find("▁▅▃█", 1, true) ~= nil, true)
  eq(text:find('"zone": "eu"', 1, true) ~= nil, true)
  eq(text:find(" web   prod ", 1, true) ~= nil, true)
  local C = require("dbdash.render.charts.table.content")
  eq(
    C.display({ display = "lcd-gauge" }, 50, 50, "50", { 0, 100 }),
    "▮▮▮▮▮▯▯▯▯▯ 50"
  )
  local bg = out(rs, {
    columns = helpers.columns({
      {
        column = "cpu",
        display = "color-background",
        thresholds = { { value = 90, class = "danger" } },
      },
    }, rs),
  })
  local found = false
  for _, h in ipairs(bg.hl) do
    found = found or (h.group or ""):find("DiagnosticError", 1, true) ~= nil
  end
  eq(found, true)
end

T["row-number, footer, frozen_columns"] = function()
  local rs = resultset.new({
    { name = "name", type = "string" },
    { name = "a", type = "integer" },
    { name = "b", type = "number" },
  }, { { "x", 10, 1.5 }, { "y", 30, 2.5 }, { "z", 20, vim.NIL } })
  local o = out(rs, { footer = { "sum", "mean" } }, nil, { ["row-number"] = { display = "block" } })
  eq(
    { o.lines[2], o.lines[4] },
    { "┃ # ┃ name ┃  a ┃    b ┃", "│ 1 │ x    │ 10 │  1.5 │" }
  )
  eq({ o.lines[7], o.lines[8], o.lines[9] }, {
    "├───┼──────┼────┼──────┤",
    "│   │ sum  │ 60 │    4 │",
    "│   │ mean │ 20 │    2 │",
  })
  eq(out(rs, { footer = { "avg" } }).lines[1], "show.footer: unknown reduce 'avg'")
  local wide = resultset.new({
    { name = "id", type = "integer" },
    { name = "description", type = "string" },
    { name = "owner", type = "string" },
  }, { { 1, ("long text "):rep(4), "someone@example.org" } })
  local narrow = render.render(wide, { type = "table", frozen_columns = 1 }, { width = 30 })
  eq(narrow.lines[#narrow.lines]:find("more columns", 1, true) ~= nil, true)
  eq(narrow.lines[2]:find("id", 1, true) ~= nil, true)
end

T["numbers: a column's unit, decimals and no_value, else the show's"] = function()
  local rs = resultset.new({
    { name = "k", type = "string" },
    { name = "bytes", type = "integer" },
    { name = "ms", type = "decimal" },
  }, { { "a", 1536, "1250.5" }, { "b", vim.NIL, vim.NIL } })
  local o = out(rs, {
    unit = "ms",
    decimals = 1,
    columns = helpers.columns(
      { "k", { column = "bytes", unit = "bytes", no_value = "n/a" }, "ms" },
      rs
    ),
  })
  eq(
    { o.lines[4], o.lines[5] },
    { "│ a │ 1.5 KiB │ 1.3 s │", "│ b │     n/a │  NULL │" }
  )
end

return T
