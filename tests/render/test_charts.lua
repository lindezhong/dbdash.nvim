-- Golden tests for every built-in chart style and canvas (design §11.5):
-- tests/golden/<type>/<renderer>[-<canvas>]/<case>.txt
local fx = require("tests.render.fixtures")
local helpers = require("tests.helpers")
-- (the charts' columns written show.<role>_column: helpers.roles)
local render = helpers.role_render()
local resultset = require("dbdash.db.resultset")
---A realm of no directories: Neovim's runtimepath (util/realm.lua).
local function realm()
  return require("dbdash.util.realm").new()
end
local eq = MiniTest.expect.equality
local T = MiniTest.new_set()

local SIZE = { width = 72, height = 18 }

---Golden output of a chart styled by `style` (selector -> properties; chart { renderer,
---canvas } picks the renderer).
local function golden(show, rs, case, style)
  local renderer, canvas =
    require("dbdash.render.registry").resolve(show.type, (style or {}).chart, realm())
  local dir = show.type .. "/" .. renderer .. (renderer == "canvas" and ("-" .. canvas) or "")
  helpers.golden(
    dir .. "/" .. case,
    render.render(rs, show, vim.tbl_extend("force", SIZE, { style = style }))
  )
end

---The chart element's renderer / canvas as a style sheet.
local function chart(renderer, canvas)
  return { chart = { renderer = renderer, canvas = canvas } }
end

local LINE = {
  type = "line",
  title = "Hourly visits",
  x_column = "hour",
  y_columns = { "visits", { column = "signups", label = "Signups" } },
}

for _, canvas in ipairs({ "braille", "quadrant", "block", "halfblock", "ascii" }) do
  T["line on " .. canvas] = function()
    golden(LINE, fx.hourly_visits(), "visits", chart(nil, canvas))
  end
end

T["legend: calcs, a table, top and left, sorted"] = function()
  local show = vim.tbl_extend("force", LINE, { legend_calcs = { "mean", "max", "lastNotNull" } })
  golden(show, fx.hourly_visits(), "legend_calcs")
  golden(show, fx.hourly_visits(), "legend_table_bottom", {
    legend = { ["--position"] = "bottom", ["--display-mode"] = "table" },
  })
  golden(show, fx.hourly_visits(), "legend_top_sorted", {
    legend = { ["--position"] = "top", ["--sort"] = "mean", ["--sort-desc"] = true },
  })
  golden(LINE, fx.hourly_visits(), "legend_left", {
    legend = { ["--position"] = "left", ["--sort"] = "name" },
  })
  local out = render.render(
    fx.hourly_visits(),
    vim.tbl_extend("force", show, { legend_calcs = { "avg" } }),
    SIZE
  )
  eq(out.lines[1]:find("legend_calcs: unknown reduce 'avg'", 1, true) ~= nil, true)
end

T["series { display: none }: not drawn, not in the legend (line, bar, combo)"] = function()
  local hide = { ["series:nth-child(1)"] = { display = "none" } }
  local function text(o)
    return table.concat(o.lines, "\n")
  end
  local line =
    render.render(fx.hourly_visits(), LINE, vim.tbl_extend("force", SIZE, { style = hide }))
  eq(
    { text(line):find("visits", 1, true), text(line):find("Signups", 1, true) ~= nil },
    { nil, false }
  )
  golden(LINE, fx.hourly_visits(), "hidden_series", hide)
  local bar = { type = "bar", x_column = "department", y_columns = { "headcount", "id" } }
  local o = render.render(fx.departments(), bar, vim.tbl_extend("force", SIZE, { style = hide }))
  eq(text(o):find("headcount", 1, true), nil)
  eq(#text(o) < #text(render.render(fx.departments(), bar, SIZE)), true)
  local combo = {
    type = "combo",
    x_column = "department",
    y_columns = { "headcount", { column = "id", mark = "line" } },
  }
  o = render.render(fx.departments(), combo, vim.tbl_extend("force", SIZE, { style = hide }))
  eq(text(o):find("headcount", 1, true), nil)
end

T["combo: mark area and point"] = function()
  local rs = require("dbdash.db.resultset").new({
    { name = "m", type = "string" },
    { name = "a", type = "integer" },
    { name = "b", type = "integer" },
    { name = "c", type = "integer" },
  }, { { "Jan", 10, 30, 5 }, { "Feb", 20, 25, 9 }, { "Mar", 15, 40, 7 }, { "Apr", 25, 35, 12 } })
  local show = {
    type = "combo",
    x_column = "m",
    y_columns = { "a", { column = "b", mark = "area" }, { column = "c", mark = "point" } },
  }
  golden(show, rs, "area_point")
  local text = table.concat(render.render(rs, show, SIZE).lines, "\n")
  eq({ text:find("● c", 1, true) ~= nil, text:find("■ b", 1, true) ~= nil }, { true, true })
end

T["combo: right axes y2, y3, outwards"] = function()
  local rs = require("dbdash.db.resultset").new({
    { name = "m", type = "string" },
    { name = "orders", type = "integer" },
    { name = "rate", type = "number" },
    { name = "ms", type = "integer" },
  }, { { "Jan", 120, 0.12, 900 }, { "Feb", 150, 0.18, 1400 }, { "Mar", 90, 0.09, 2100 } })
  local show = {
    type = "combo",
    x_column = "m",
    y_columns = {
      "orders",
      { column = "rate", mark = "line", axis = "y2" },
      { column = "ms", mark = "line", axis = "y3" },
    },
    axes = {
      y2_axis = { title = "rate", format = "{:.0%}" },
      y3_axis = { title = "ms", unit = "ms" },
    },
  }
  golden(show, rs, "three_axes")
  local o = render.render(rs, show, SIZE)
  eq(o.lines[1]:match("rate%s+ms%s*$") ~= nil, true) -- the titles, outwards
end

T["calendar: days to dates without os.date (before 1970 too)"] = function()
  local K = helpers.roles_module("dbdash.render.charts.calendar.common", "calendar")
  eq({ K.civil(0) }, { 1970, 1, 1 })
  eq({ K.civil(-1) }, { 1969, 12, 31 })
  eq({ K.civil(-25567) }, { 1900, 1, 1 })
  eq({ K.civil(11016) }, { 2000, 2, 29 })
  for d = 20000, 21000, 37 do
    local t = os.date("!*t", d * 86400) --[[@as osdate]]
    eq({ K.civil(d) }, { t.year, t.month, t.day })
  end
end

T["line, area: value labels and end labels"] = function()
  local style = { value = { display = "block" }, ["end-label"] = { display = "block" } }
  golden(vim.tbl_extend("force", LINE, { unit = "short" }), fx.hourly_visits(), "labels", style)
  golden(vim.tbl_extend("force", LINE, { type = "area" }), fx.hourly_visits(), "labels", {
    ["end-label"] = { display = "block" },
  })
end

T["line, area: transform: negative draws a series below zero, its values as they are"] = function()
  local rs = require("dbdash.db.resultset").new({
    { name = "t", type = "integer" },
    { name = "rx", type = "integer" },
    { name = "tx", type = "integer" },
  }, { { 1, 30, 10 }, { 2, 50, 25 }, { 3, 40, 15 } })
  local show = {
    type = "area",
    x_column = "t",
    y_columns = { "rx", { column = "tx", transform = "negative" } },
    legend_calcs = { "max" },
  }
  golden(show, rs, "negative", { value = { display = "block" } })
  local text = table.concat(render.render(rs, show, SIZE).lines, "\n")
  eq(text:find("-20", 1, true) ~= nil, true) -- the axis goes below zero
  eq(text:find("max 25", 1, true) ~= nil, true) -- the legend's calcs of its values
end

T["area: stack_group stacks each group on its own"] = function()
  local rs = require("dbdash.db.resultset").new({
    { name = "t", type = "integer" },
    { name = "a", type = "integer" },
    { name = "b", type = "integer" },
    { name = "c", type = "integer" },
    { name = "d", type = "integer" },
  }, { { 1, 10, 10, 5, 5 }, { 2, 20, 10, 5, 10 }, { 3, 15, 15, 10, 5 } })
  local show = {
    type = "area",
    x_column = "t",
    stacked = true,
    y_columns = {
      { column = "a", stack_group = "in" },
      { column = "b", stack_group = "in" },
      { column = "c", stack_group = "out" },
      { column = "d", stack_group = "out" },
    },
  }
  golden(show, rs, "stack_group")
  -- the in group reaches 30, the whole of them (one stack) 45: the axis tells them apart
  local grouped = table.concat(render.render(rs, show, SIZE).lines, "\n")
  local one = vim.deepcopy(show)
  for _, e in ipairs(one.y_columns) do
    e.stack_group = nil
  end
  local whole = table.concat(render.render(rs, one, SIZE).lines, "\n")
  eq({ grouped:find("40", 1, true) ~= nil, whole:find("40", 1, true) ~= nil }, { false, true })
end

T["line: series { --dash }"] = function()
  local style = { ["series:nth-child(2)"] = { ["--dash"] = 3 } }
  golden(LINE, fx.hourly_visits(), "dash", style)
  local plain = render.render(fx.hourly_visits(), LINE, SIZE)
  local dashed =
    render.render(fx.hourly_visits(), LINE, vim.tbl_extend("force", SIZE, { style = style }))
  eq(table.concat(plain.lines) ~= table.concat(dashed.lines), true)
end

T["line: fill_between two series"] = function()
  local rs = require("dbdash.db.resultset").new({
    { name = "h", type = "integer" },
    { name = "lo", type = "integer" },
    { name = "hi", type = "integer" },
  }, { { 1, 10, 30 }, { 2, 15, 25 }, { 3, 5, 40 }, { 4, 20, 22 } })
  local show =
    { type = "line", x_column = "h", y_columns = { "hi", { column = "lo", label = "low" } } }
  golden(vim.tbl_extend("force", show, { fill_between = { "hi", "low" } }), rs, "fill_between")
  local one =
    render.render(rs, vim.tbl_extend("force", show, { fill_between = { { "hi", "lo" } } }), SIZE)
  eq(
    one.lines,
    render.render(rs, vim.tbl_extend("force", show, { fill_between = { "hi", "low" } }), SIZE).lines
  )
  local bad =
    render.render(rs, vim.tbl_extend("force", show, { fill_between = { "hi", "x" } }), SIZE)
  eq(bad.lines[1]:find("fill_between: no series 'x'", 1, true) ~= nil, true)
end

T["line asciichart"] = function()
  golden(LINE, fx.hourly_visits(), "visits", chart("asciichart"))
end

T["line with axes, legend at bottom and fill"] = function()
  golden(
    vim.tbl_extend("force", LINE, {
      axes = {
        x_axis = { title = "hour" },
        y_axis = { title = "count", min_value = 0, max_value = 200 },
      },
    }),
    fx.hourly_visits(),
    "options",
    { legend = { ["--position"] = "bottom" }, series = { ["--fill"] = true } }
  )
end

T["area stacked and overlapping"] = function()
  local show = { type = "area", x_column = "hour", y_columns = { "visits", "signups" } }
  golden(show, fx.hourly_visits(), "overlap")
  show.stacked = true
  golden(show, fx.hourly_visits(), "stacked")
end

T["scatter colored by category"] = function()
  golden(
    { type = "scatter", x_column = "revenue", y_column = "margin", color_column = "segment" },
    fx.companies(),
    "segments",
    { ["series.Large"] = { color = "#e74c3c" } }
  )
  golden(
    { type = "scatter", x_column = "revenue", y_column = "margin" },
    fx.companies(),
    "plain",
    chart(nil, "quadrant")
  )
end

T["bubble sizes and labels"] = function()
  golden({
    type = "bubble",
    x_column = "revenue",
    y_column = "margin",
    size_column = "size",
    color_column = "segment",
    label_column = "company",
  }, fx.companies(), "companies")
end

T["bar horizontal and vertical"] = function()
  local show =
    { type = "bar", title = "Headcount", x_column = "department", y_column = "headcount" }
  golden(show, fx.departments(), "headcount", { series = { color = "blue" } })
  golden(
    show,
    fx.departments(),
    "headcount",
    { series = { color = "blue" }, chart = { renderer = "vertical" } }
  )
end

T["histogram horizontal and vertical"] = function()
  local show = { type = "histogram", value_column = "score", bins = 6 }
  golden(show, fx.scores(), "scores")
  golden(show, fx.scores(), "scores", chart("vertical"))
end

T["boxplot with outliers and means"] = function()
  golden(
    { type = "boxplot", category_column = "class", value_column = "score" },
    fx.scores(),
    "classes",
    { mean = { display = "block" } }
  )
end

T["heatmap halfblock and block"] = function()
  local show = { type = "heatmap", x_column = "hour", y_column = "day", value_column = "activity" }
  golden(show, fx.activity(), "week")
  golden(
    show,
    fx.activity(),
    "week",
    { chart = { renderer = "block" }, value = { display = "block" } }
  )
end

T["pie as a proportional bar"] = function()
  golden(
    {
      type = "pie",
      title = "Headcount share",
      label_column = "department",
      value_column = "headcount",
    },
    fx.departments(),
    "departments",
    {
      ["series:nth-child(1)"] = { color = "#ff6b6b" },
      ["series:nth-child(2)"] = { color = "#4ecdc4" },
      ["series:nth-child(3)"] = { color = "#45b7d1" },
      ["series:nth-child(4)"] = { color = "#96ceb4" },
    }
  )
end

T["pie as a circle"] = function()
  local show = {
    type = "pie",
    title = "Headcount share",
    label_column = "department",
    value_column = "headcount",
  }
  golden(show, fx.departments(), "departments", chart("circle"))
  golden(show, fx.departments(), "departments-quadrant", chart("circle", "quadrant"))
end

T["missing columns are reported in place of the chart"] = function()
  local out = render.render(
    fx.hourly_visits(),
    { type = "line", x_column = "nope", y_column = "visits" },
    SIZE
  )
  eq(out.lines[1], "column 'nope' (role x) not found; available: hour, visits, signups")
  eq(out.hl[1].group, "DbDashError")
  out = render.render(
    fx.hourly_visits(),
    { type = "line", x_column = "hour", y_column = "visits" },
    vim.tbl_extend("force", SIZE, { style = chart("fancy") })
  )
  eq(
    out.lines[1]:find("unknown style 'chart/line/fancy' %(available: asciichart, canvas%)") ~= nil,
    true
  )
end

T["every chart fits the requested width"] = function()
  local W = require("dbdash.util.width")
  for _, w in ipairs({ 40, 72, 120 }) do
    for _, case in ipairs({
      { LINE, fx.hourly_visits() },
      { { type = "bar", x_column = "department", y_column = "headcount" }, fx.departments() },
      { { type = "boxplot", category_column = "class", value_column = "score" }, fx.scores() },
      {
        { type = "heatmap", x_column = "hour", y_column = "day", value_column = "activity" },
        fx.activity(),
      },
      {
        { type = "pie", label_column = "department", value_column = "headcount" },
        fx.departments(),
      },
      {
        { type = "pie", label_column = "department", value_column = "headcount" },
        fx.departments(),
        chart("circle"),
      },
    }) do
      local out = render.render(case[2], case[1], { width = w, height = 20, style = case[3] })
      for _, l in ipairs(out.lines) do
        eq({ case[1].type, w, W.width(l) <= w }, { case[1].type, w, true })
      end
    end
  end
end

T["registry: an implementation missing what its category needs is a clear error"] = function()
  local registry = require("dbdash.render.registry")
  local function err(name, impl)
    local ok, e = pcall(registry.register, name, impl)
    eq(ok, false)
    return e
  end
  eq(err("chart/bar/x", {}), "chart/bar/x needs render (a function)")
  eq(err("chart/bar/x", function() end), "chart/bar/x must be a table, not a function")
  eq(err("palette/p", { colors = {} }), "palette/p needs color (a function)")
  eq(err("ticks/t", { ticks = function() end }), "ticks/t needs limits (a function)")
  eq(err("mine", {}):match("^registry names are category/name") ~= nil, true)
end

T["registry: custom renderers; renderer and canvas from computed styles"] = function()
  local registry = require("dbdash.render.registry")
  registry.register("chart/bar/mine", {
    render = function(rs)
      return { lines = { "mine: " .. rs.row_count }, hl = {} }
    end,
  })
  local out = render.render(
    fx.departments(),
    { type = "bar" },
    vim.tbl_extend("force", SIZE, { style = chart("mine") })
  )
  eq(out.lines, { "mine: 4" })
  eq({ registry.resolve("line", {}, realm()) }, { "canvas", "braille" })
  eq({ registry.resolve("line", { canvas = "quadrant" }, realm()) }, { "canvas", "quadrant" })
  eq({ registry.resolve("pie", {}, realm()) }, { "bar", "braille" })
  -- setup({ style }) is the user sheet: below a dashboard's own rules
  require("dbdash").setup({ style = { ["chart.line"] = { canvas = "block" } } })
  out = render.render(fx.hourly_visits(), LINE, SIZE)
  eq(table.concat(out.lines):find("█", 1, true) ~= nil, true)
  require("dbdash").setup({})
  eq(
    registry.names("chart/bar/", realm()),
    { "horizontal", "lollipop", "mine", "pictorial", "vertical" }
  )
end

T["per-item selectors: one bar, one legend item"] = function()
  local rs = resultset.new(
    { { name = "k", type = "string" }, { name = "v", type = "integer" } },
    { { "Books", 2 }, { "Food", 7 } }
  )
  local out = render.render(rs, { type = "bar", x_column = "k", y_column = "v" }, {
    width = 50,
    height = 10,
    style = {
      ["bar[category=Books]"] = { color = "Special" },
      ["bar[category=Food] value"] = { display = "none" },
    },
  })
  local special = vim.tbl_filter(function(h)
    return h.group == "Special"
  end, out.hl)
  eq(#special, 1) -- the Books bar only
  eq(table.concat(out.lines, "\n"):find(" 7", 1, true), nil) -- Food's value hidden
  rs = resultset.new(
    { { name = "l", type = "string" }, { name = "v", type = "integer" } },
    { { "a", 5 }, { "b", 3 }, { "c", 2 } }
  )
  out = render.render(rs, { type = "pie", label_column = "l", value_column = "v" }, {
    width = 50,
    height = 10,
    style = { ["legend-item:nth-child(2) label"] = { color = "Special" } },
  })
  special = vim.tbl_filter(function(h)
    return h.group == "Special"
  end, out.hl)
  eq(#special, 1)
  eq(out.lines[special[1].row + 1]:find("b", 1, true) ~= nil, true)
end

T["frame: a right axis, its labels and title, with and without a legend"] = function()
  local r = require("dbdash.util.realm").new({ vim.fn.tempname() })
  require("dbdash.render.registry").add("framed", {
    renderers = { "plain" },
    parts = require("dbdash.render.content.chart").parts(function()
      return {}
    end, {}),
  }, r)
  require("dbdash.render.registry").register("chart/framed/plain", {
    render = function(_, show, ctx)
      local spec = {
        ylabel = "left",
        ylabels = { "10", "0" },
        yticks = { { row = 0, label = "10" }, { row = 2, label = "0" } },
        right_axes = {
          {
            label = "right",
            labels = { "100%", "0%" },
            ticks = { { row = 0, label = "100%" }, { row = 2, label = "0%" } },
          },
        },
        height = 3,
        legend = show.legend and { { label = "a", group = "DbDashSeries1" } } or nil,
        legend_position = show.legend and "right" or "none",
      }
      local cols, rows = ctx.frame.plot_size(ctx, spec)
      local lines = {}
      for i = 1, rows do
        lines[i] = string.rep("x", cols)
      end
      return ctx.frame.render(ctx, spec, { lines = lines, hl = {} })
    end,
  })
  local ok, err = pcall(function()
    for _, legend in ipairs({ false, true }) do
      local out = render.render(
        require("dbdash.db.resultset").new({ { name = "n", type = "integer" } }, { { 1 } }),
        { type = "framed", legend = legend },
        { width = 30, height = 8, realm = r }
      )
      helpers.golden("frame/right_axis" .. (legend and "_legend" or ""), out)
      for _, l in ipairs(out.lines) do
        eq(require("dbdash.util.width").width(l) <= 30, true)
      end
    end
  end)
  assert(ok, err)
end

T["frame: several right axes, outwards"] = function()
  local spec = {
    ylabels = { "1" },
    yticks = { { row = 0, label = "1" } },
    right_axes = {
      {
        label = "a",
        labels = { "10", "0" },
        ticks = { { row = 0, label = "10" }, { row = 2, label = "0" } },
      },
      { label = "bb", labels = { "100%" }, ticks = { { row = 1, label = "100%" } } },
    },
    height = 3,
  }
  local ctx = render.ctx({ width = 30, height = 8 })
  local cols, rows = ctx.frame.plot_size(ctx, spec)
  eq(cols, 30 - 2 - 2 - 3 - 5) -- the labels' margins: "1 ", " 10", " 100%"
  local lines = {}
  for i = 1, rows do
    lines[i] = string.rep("x", cols)
  end
  local out = ctx.frame.render(ctx, spec, { lines = lines, hl = {} })
  eq(out.lines[1]:match("a%s+bb$") ~= nil, true)
  eq(out.lines[3]:match("x│ 10$") ~= nil, true)
  eq(out.lines[4]:match("x│    100%%$") ~= nil, true)
end

T["nice ticks"] = function()
  local nice = require("dbdash.render.ticks.nice")
  eq({ nice.ticks(0, 150, 4) }, { { 0, 50, 100, 150 }, { "0", "50", "100", "150" } })
  eq(
    { nice.ticks(0, 1, 5) },
    { { 0, 0.25, 0.5, 0.75, 1 }, { "0.00", "0.25", "0.50", "0.75", "1.00" } }
  )
  eq({ nice.limits(3, 97, 5) }, { 0, 100, 20 })
  eq(select(2, nice.ticks(0, 3e6, 4))[2], "1M")
end

T["python format subset"] = function()
  local f = require("dbdash.render.format")
  eq(f.python(1234567.891, "{:,.0f}"), "1,234,568")
  eq(f.python(0.256, "{:.1%}"), "25.6%")
  eq(f.python(42, "{:d}"), "42")
  eq(f.python(1234.5, "{:,}"), "1,234.5")
  eq(f.python(1, "{:x}"), nil)
  -- text around the field, as in Python
  eq(f.python(42.4, "{:.0f}%"), "42%")
  eq(f.python(1234.5, "$ {:,.2f} USD"), "$ 1,234.50 USD")
  eq(f.python(3, "{} users"), "3 users")
end

-- xy options (Chart.js / ECharts) ------------------------------------------------------

local function xy(rows, show, cols, style)
  cols = cols or { { name = "x", type = "integer" }, { name = "y", type = "integer" } }
  show.x_column = show.x_column or "x"
  if not show.y_columns then
    show.y_column = show.y_column or "y"
  end
  local out =
    render.render(resultset.new(cols, rows), show, { width = 60, height = 14, style = style })
  return out, table.concat(out.lines, "\n")
end

T["xy: series_column pivots long rows into series"] = function()
  local cols = {
    { name = "d", type = "string" },
    { name = "s", type = "string" },
    { name = "v", type = "integer" },
  }
  local _, text = xy({ { "a", "EU", 1 }, { "a", "US", 2 }, { "b", "EU", 3 }, { "b", "US", 1 } }, {
    type = "line",
    x_column = "d",
    y_column = "v",
    series_column = "s",
  }, cols)
  eq({ text:find("■ EU", 1, true) ~= nil, text:find("■ US", 1, true) ~= nil }, { true, true })
  local _, n = text:gsub("\n%s+a%s+b%s*$", "")
  eq(n, 1) -- the x axis has a and b once each
end

T["xy: point markers, mark_points, mark_lines labels"] = function()
  local rows = { { 1, 5 }, { 2, 9 }, { 3, 2 } }
  local _, text = xy(
    rows,
    { type = "line", mark_points = { "max", "min" } },
    nil,
    { point = { display = "block", content = "●" } }
  )
  local _, n = text:gsub("●", "")
  eq(n, 3)
  eq({ text:find("▲9", 1, true) ~= nil, text:find("▼2", 1, true) ~= nil }, { true, true })
  _, text =
    xy(rows, { type = "line", mark_lines = { { value = 7, label = "limit" }, { value = "mean" } } })
  eq({ text:find("limit", 1, true) ~= nil, text:find("mean 5.33", 1, true) ~= nil }, { true, true })
end

T["xy: log scale ticks are powers of ten"] = function()
  local _, text = xy(
    { { 1, 1 }, { 2, 1000 } },
    { type = "line", axes = { y_axis = { scale = "log" } } }
  )
  for _, label in ipairs({ "1000", "100", "10" }) do
    eq(text:find("\n%s*" .. label .. " [│┃]") ~= nil, true)
  end
end

T["xy: stepped lines, NULL gaps, percent stacking"] = function()
  local o1 = xy({ { 1, 1 }, { 2, 5 } }, { type = "line" })
  local o2 = xy(
    { { 1, 1 }, { 2, 5 } },
    { type = "line" },
    nil,
    { series = { ["--curve"] = "step-after" } }
  )
  eq(table.concat(o1.lines) ~= table.concat(o2.lines), true)
  local cols = { { name = "x", type = "integer" }, { name = "y", type = "integer" } }
  local gap = xy({ { 1, 1 }, { 2, vim.NIL }, { 3, 1 } }, { type = "line", nulls = "gap" }, cols)
  local joined = xy({ { 1, 1 }, { 2, vim.NIL }, { 3, 1 } }, { type = "line" }, cols)
  eq(table.concat(gap.lines) ~= table.concat(joined.lines), true)
  local zero = xy({ { 1, 1 }, { 2, vim.NIL }, { 3, 1 } }, { type = "line", nulls = "zero" }, cols)
  eq(table.concat(zero.lines) ~= table.concat(joined.lines), true)
  eq(table.concat(zero.lines):find("0", 1, true) ~= nil, true) -- the axis reaches 0
  -- long data too
  local long = require("dbdash.db.resultset").new({
    { name = "x", type = "integer" },
    { name = "s", type = "string" },
    { name = "y", type = "integer" },
  }, { { 1, "a", 1 }, { 2, "a", vim.NIL }, { 3, "a", 1 } })
  local lshow = { type = "line", x_column = "x", y_column = "y", series_column = "s" }
  local lgap = render.render(long, vim.tbl_extend("force", lshow, { nulls = "gap" }), SIZE)
  eq(table.concat(lgap.lines) ~= table.concat(render.render(long, lshow, SIZE).lines), true)
  -- a bar of 0 for a NULL with zero; else none
  local bars = require("dbdash.db.resultset").new(
    { { name = "k", type = "string" }, { name = "v", type = "integer" } },
    { { "a", 3 }, { "b", vim.NIL } }
  )
  local bshow = { type = "bar", x_column = "k", y_columns = { "v" } }
  local function has_b(o)
    return table.concat(o.lines, "\n"):find("b │", 1, true) ~= nil
  end
  eq(has_b(render.render(bars, vim.tbl_extend("force", bshow, { nulls = "zero" }), SIZE)), true)
  eq(has_b(render.render(bars, bshow, SIZE)), false)
  local pcols = {
    { name = "x", type = "integer" },
    { name = "a", type = "integer" },
    { name = "b", type = "integer" },
  }
  local _, text = xy(
    { { 1, 1, 3 }, { 2, 2, 2 } },
    { type = "area", y_columns = { "a", "b" }, stacked = "percent" },
    pcols
  )
  eq(text:find("100 │", 1, true) ~= nil, true)
end

T["xy: no title or subtitle (they are the panel's)"] = function()
  local out = xy({ { 1, 1 }, { 2, 2 } }, { type = "line", title = "Title", subtitle = "Sub" })
  local text = table.concat(out.lines, "\n")
  eq({ text:find("Title", 1, true), text:find("Sub", 1, true) }, { nil, nil })
end

-- bar and histogram options -------------------------------------------------------------

local function bar_rs()
  return resultset.new({
    { name = "c", type = "string" },
    { name = "a", type = "integer" },
    { name = "b", type = "integer" },
  }, { { "x", 5, 1 }, { "y", 9, 2 }, { "z", 2, 7 } })
end

local function text_of(out)
  return table.concat(out.lines, "\n")
end

T["bar: grouped and stacked series, legend"] = function()
  local show = { type = "bar", x_column = "c", y_columns = { "a", "b" } }
  local text = text_of(render.render(bar_rs(), show, { width = 60, height = 20 }))
  eq({ text:find("■ a", 1, true) ~= nil, text:find("■ b", 1, true) ~= nil }, { true, true })
  local _, n = text:gsub("│■", "")
  eq(n, 6) -- one line per series and category
  show.stacked = true
  text = text_of(render.render(bar_rs(), show, { width = 60, height = 20 }))
  -- totals
  eq({ text:find("■ 6 ", 1, true) ~= nil, text:find("■ 11", 1, true) ~= nil }, { true, true })
end

T["error bars: lines and bars, symmetric and low / high"] = function()
  local rs = resultset.new({
    { name = "day", type = "string" },
    { name = "ms", type = "number" },
    { name = "sd", type = "number" },
    { name = "p5", type = "number" },
    { name = "p95", type = "number" },
  }, {
    { "Mon", 120, 15, 30, 60 },
    { "Tue", 135, 25, 20, 40 },
    { "Wed", 110, 10, 25, 70 },
    { "Thu", 160, 30, 50, 30 },
    { "Fri", 140, 20, 10, 25 },
  })
  local sym = { { column = "ms", error_column = "sd" } }
  local lohi = { { column = "ms", error_low_column = "p5", error_high_column = "p95" } }
  golden({ type = "line", x_column = "day", y_columns = sym }, rs, "errors")
  golden({ type = "bar", x_column = "day", y_columns = sym }, rs, "errors")
  golden({ type = "bar", x_column = "day", y_columns = lohi }, rs, "errors", chart("vertical"))
  -- the axis takes the ends in; error { display: none } hides them
  local C = helpers.roles_module("dbdash.render.charts.lib.common", "line")
  local s = C.series(rs, { y_columns = lohi })[1]
  eq({ C.error_of(s, rs.rows[1]) }, { 30, 60 })
  local hidden = text_of(
    render.render(
      rs,
      { type = "bar", x_column = "day", y_columns = sym },
      vim.tbl_extend("force", SIZE, { style = { errorbar = { display = "none" } } })
    )
  )
  eq(hidden:find("├", 1, true), nil)
end

T["bar: stacked: percent, each bar to 100%"] = function()
  local show = {
    type = "bar",
    x_column = "department",
    y_columns = { "headcount", "id" },
    stacked = "percent",
  }
  golden(show, fx.departments(), "stacked_percent")
  golden(show, fx.departments(), "stacked_percent", chart("vertical"))
  local text = table.concat(render.render(fx.departments(), show, SIZE).lines, "\n")
  eq(text:find("100%", 1, true) ~= nil, true)
end

T["bar: chart { --color-scale, --color-steps } colors each bar by its value"] = function()
  local show = { type = "bar", x_column = "department", y_columns = { "headcount" } }
  local scale = { chart = { ["--color-scale"] = { "#0000ff", "#ff0000" } } }
  golden(show, fx.departments(), "color_scale", scale)
  local o = render.render(fx.departments(), show, vim.tbl_extend("force", SIZE, { style = scale }))
  local groups = {}
  for _, h in ipairs(o.hl) do
    groups[h.group] = true
  end
  eq(vim.tbl_count(groups) >= 4, true) -- four values, four colors (and the frame's)
  local steps = {
    chart = {
      ["--color-steps"] = { { value = 0, color = "#00ff00" }, { value = 50, color = "#ff0000" } },
    },
  }
  golden(show, fx.departments(), "color_steps", vim.tbl_extend("force", steps, chart("vertical")))
end

T["histogram: histfunc sums, averages, min or max of y_column per bin"] = function()
  local rs = require("dbdash.db.resultset").new(
    { { name = "age", type = "integer" }, { name = "spend", type = "integer" } },
    { { 21, 10 }, { 25, 30 }, { 34, 50 }, { 38, 70 }, { 45, 20 }, { 47, 40 } }
  )
  local B = helpers.roles_module("dbdash.render.charts.lib.bars", "histogram")
  local function heights(func)
    local bins = B.compute_bins(rs, {
      value_column = "age",
      y_column = "spend",
      histfunc = func,
      bins = 3,
      bin_range = { 20, 50 },
    })
    return vim.tbl_map(function(b)
      return b.value
    end, bins)
  end
  eq(heights(nil), { 2, 2, 2 })
  eq(heights("sum"), { 40, 120, 60 })
  eq(heights("avg"), { 20, 60, 30 })
  eq(heights("min"), { 10, 50, 20 })
  eq(heights("max"), { 30, 70, 40 })
  golden(
    { type = "histogram", value_column = "age", y_column = "spend", histfunc = "sum", bins = 3 },
    rs,
    "histfunc"
  )
end

T["color scales: --color-scheme, --color-reverse (heatmap, calendar, bar)"] = function()
  local CS = require("dbdash.render.charts.lib.colorscale")
  local function ctx(sheet)
    return { css = {
      get = function()
        return sheet
      end,
    } }
  end
  local s = CS.colors({}, { lo = 0, hi = 1 }, ctx({ ["--color-scheme"] = "viridis" }))
  eq({ s.color(0), s.color(1) }, { "#440154", "#fde725" })
  s = CS.colors(
    {},
    { lo = 0, hi = 1 },
    ctx({ ["--color-scheme"] = "viridis", ["--color-reverse"] = true })
  )
  eq({ s.color(0), s.color(1) }, { "#fde725", "#440154" })
  -- a scale of its own wins over a scheme
  s = CS.colors(
    {},
    { lo = 0, hi = 1 },
    ctx({ ["--color-scheme"] = "reds", ["--color-scale"] = { "#000000", "#ffffff" } })
  )
  eq(s.color(1), "#ffffff")
  for name, stops in pairs(CS.SCHEMES) do
    eq({ name, #stops >= 5 }, { name, true })
  end
  golden(
    { type = "heatmap", x_column = "hour", y_column = "day", value_column = "activity" },
    fx.activity(),
    "scheme",
    { chart = { ["--color-scheme"] = "magma", ["--color-reverse"] = true } }
  )
end

T["pie: wide data, --start-angle, --direction"] = function()
  local rs = require("dbdash.db.resultset").new({
    { name = "web", type = "integer" },
    { name = "app", type = "integer" },
    { name = "store", type = "integer" },
  }, { { 50, 30, 20 }, { 1, 1, 1 } })
  local show =
    { type = "pie", value_columns = { "web", { column = "app", label = "App" }, "store" } }
  golden(show, rs, "wide")
  local circle = { chart = { renderer = "circle" } }
  golden(show, rs, "start_ccw", {
    chart = { renderer = "circle", ["--start-angle"] = 90, ["--direction"] = "counterclockwise" },
  })
  local a = render.render(rs, show, vim.tbl_extend("force", SIZE, { style = circle }))
  local b = render.render(
    rs,
    show,
    vim.tbl_extend("force", SIZE, {
      style = { chart = { renderer = "circle", ["--start-angle"] = 90 } },
    })
  )
  eq(table.concat(a.lines) == table.concat(b.lines), true) -- the same pixels, but colors
  local function groups(o)
    local out = {}
    for _, h in ipairs(o.hl) do
      out[#out + 1] = h.group
    end
    return table.concat(out, ",")
  end
  eq(groups(a) ~= groups(b), true)
  local arc = require("dbdash.render.charts.lib.arc")
  eq(
    { arc.fraction(1, 0, 360), arc.fraction(1, 0, 360, 90), arc.fraction(1, 0, 360, 0, true) },
    { 0.25, 0, 0.75 }
  )
  eq({ arc.fraction(0, 1, 180), arc.fraction(0, 1, 180, 0) }, { 0.5, 0 })
end

T["histogram: normalize (Plotly histnorm), cumulative decreasing, series_column"] = function()
  local rs = require("dbdash.db.resultset").new(
    { { name = "v", type = "number" }, { name = "g", type = "string" } },
    { { 1, "a" }, { 2, "a" }, { 2, "b" }, { 3, "b" }, { 4, "b" }, { 4, "a" } }
  )
  local B = helpers.roles_module("dbdash.render.charts.lib.bars", "histogram")
  local function heights(extra)
    local show =
      vim.tbl_extend("force", { value_column = "v", bins = 3, bin_range = { 1, 4 } }, extra)
    return vim.tbl_map(function(b)
      return b.value
    end, B.compute_bins(rs, show))
  end
  eq(heights({}), { 1, 2, 3 }) -- [1, 2) [2, 3) [3, 4]
  eq(heights({ normalize = "probability" }), { 1 / 6, 2 / 6, 3 / 6 })
  eq(heights({ normalize = "density" }), { 1, 2, 3 }) -- bins 1 wide
  eq(heights({ normalize = "probability_density" }), { 1 / 6, 2 / 6, 3 / 6 })
  eq(heights({ cumulative = "decreasing" }), { 6, 5, 3 })
  eq(heights({ cumulative = true }), { 1, 3, 6 })
  local bins =
    B.compute_bins(rs, { value_column = "v", bins = 3, bin_range = { 1, 4 }, series_column = "g" })
  eq(
    vim.tbl_map(function(b)
      return { b.groups[1].value, b.groups[2].value }
    end, bins),
    { { 1, 0 }, { 1, 1 }, { 1, 2 } }
  )
  golden(
    { type = "histogram", value_column = "v", bins = 3, series_column = "g" },
    rs,
    "series_column"
  )
end

T["boxplot: quartile_method, points, --notched, mean { --sd }"] = function()
  local B = helpers.roles_module("dbdash.render.charts.boxplot.boxdraw", "boxplot")
  local v = { 1, 2, 3, 4, 5, 6, 7 }
  eq({ B.quartiles(v, "linear") }, { 2.5, 4, 5.5 })
  eq({ B.quartiles(v, "exclusive") }, { 2, 4, 6 })
  eq({ B.quartiles(v, "inclusive") }, { 2.5, 4, 5.5 })
  eq({ B.quartiles({ 1, 2, 3, 4, 5, 6 }, "exclusive") }, { 2, 3.5, 5 })
  local s = B.stats({ 1, 2, 3, 4, 5, 6, 7, 30, 100 })
  eq(s.outliers, { 30, 100 })
  eq(s.far, { true, true })
  eq(math.abs(s.notch[2] - s.median - 1.57 * (s.q3 - s.q1) / 3) < 1e-9, true)
  local rs = require("dbdash.db.resultset").new({ { name = "v", type = "number" } }, {
    { 1 },
    { 2 },
    { 3 },
    { 4 },
    { 5 },
    { 6 },
    { 7 },
    { 8 },
    { 9 },
    { 10 },
    { 14 },
    { 40 },
  })
  local style = { chart = { ["--notched"] = true }, mean = { display = "block", ["--sd"] = true } }
  golden({ type = "boxplot", value_column = "v", points = "suspected" }, rs, "suspected", style)
  golden({ type = "boxplot", value_column = "v", points = "all" }, rs, "points_all")
  local vstyle =
    vim.tbl_extend("force", style, { chart = { renderer = "vertical", ["--notched"] = true } })
  golden({ type = "boxplot", value_column = "v" }, rs, "vertical_notched", vstyle)
  local none = render.render(
    rs,
    { type = "boxplot", value_column = "v", points = "none" },
    { width = 60 }
  )
  eq(table.concat(none.lines):find("•", 1, true), nil) -- whiskers to the extremes
end

T["scatter, bubble: label_column, series { --lines }, color_by_column"] = function()
  local rs = resultset.new({
    { name = "x", type = "number" },
    { name = "y", type = "number" },
    { name = "name", type = "string" },
    { name = "load", type = "number" },
  }, { { 1, 1, "a", 0 }, { 5, 8, "b", 50 }, { 9, 3, "c", 100 } })
  local show = { type = "scatter", x_column = "x", y_column = "y", label_column = "name" }
  golden(show, rs, "labels_lines", { series = { ["--lines"] = true } })
  local o = render.render(
    rs,
    vim.tbl_extend("force", show, { color_by_column = "load" }),
    { width = 40, height = 10 }
  )
  eq(
    o.lines[#o.lines]:find("0 █", 1, true) ~= nil
      and o.lines[#o.lines]:find("█ 100", 1, true) ~= nil,
    true
  )
  local groups = {}
  for _, h in ipairs(o.hl) do
    if h.row < #o.lines - 3 then
      groups[h.group] = true
    end
  end
  eq(vim.tbl_count(groups) >= 3, true) -- a color a value
  local b = render.render(
    rs,
    { type = "bubble", x_column = "x", y_column = "y", size_column = "load", label_column = "name" },
    { width = 40, height = 10 }
  )
  eq(text_of(b):find("b", 1, true) ~= nil, true) -- c at the right edge: no room
end

T["pie: --angle any degrees, --pad-angle, --min-angle, series { --pull }"] = function()
  local arc = require("dbdash.render.charts.lib.arc")
  local b = arc.bounds({ 0.9, 0.08, 0.02 }, 360, 36) -- the smallest at least a tenth
  eq({ b[3] - b[2] >= 0.1 - 1e-9, math.abs(b[3] - 1) < 1e-9 }, { true, true })
  local dx, dy = arc.direction(0.25, 360)
  eq({ math.floor(dx + 0.5), math.floor(math.abs(dy) + 0.5) }, { 1, 0 }) -- 3 o'clock
  local rs = resultset.new(
    { { name = "k", type = "string" }, { name = "v", type = "integer" } },
    { { "a", 50 }, { "b", 30 }, { "c", 20 } }
  )
  local show = { type = "pie", label_column = "k", value_column = "v" }
  golden(show, rs, "pull_pad", {
    chart = { renderer = "circle", ["--pad-angle"] = 10 },
    ["series:nth-child(2)"] = { ["--pull"] = 0.3 },
  })
  golden(show, rs, "angle_90", { chart = { renderer = "circle", ["--angle"] = 90 } })
end

T["bar: bar { --min-length }"] = function()
  local rs = require("dbdash.db.resultset").new(
    { { name = "k", type = "string" }, { name = "v", type = "integer" } },
    { { "big", 1000 }, { "tiny", 1 }, { "none", 0 } }
  )
  local show = { type = "bar", x_column = "k", y_columns = { "v" } }
  local style = { bar = { ["--min-length"] = 3 } }
  golden(show, rs, "min_length", style)
  golden(show, rs, "min_length", vim.tbl_extend("force", style, chart("vertical")))
  local o = render.render(rs, show, vim.tbl_extend("force", SIZE, { style = style }))
  eq(o.lines[3]:find("■■■", 1, true) ~= nil, true) -- tiny: 3 cells
  eq(o.lines[4]:find("■", 1, true), nil) -- zero: none
end

T["bar: bar { --background } tracks"] = function()
  local show = { type = "bar", x_column = "department", y_columns = { "headcount" } }
  local style = { bar = { ["--background"] = "DbDashMuted" }, value = { display = "block" } }
  golden(show, fx.departments(), "background", style)
  golden(show, fx.departments(), "background", vim.tbl_extend("force", style, chart("vertical")))
end

T["bar: the legend's calcs as a table"] = function()
  golden(
    {
      type = "bar",
      x_column = "department",
      y_columns = { "headcount", "id" },
      legend_calcs = { "sum", "mean" },
    },
    fx.departments(),
    "legend_calcs",
    {
      legend = { ["--display-mode"] = "table", ["--position"] = "bottom" },
    }
  )
end

T["bar: lollipops, from_column ranges and dumbbells"] = function()
  local rs = resultset.new({
    { name = "region", type = "string" },
    { name = "y2025", type = "integer" },
    { name = "y2026", type = "integer" },
  }, { { "North", 90, 120 }, { "South", 95, 80 }, { "East", 40, 95 }, { "West", 60, 62 } })
  local show = { type = "bar", x_column = "region", y_column = "y2026" }
  golden(show, rs, "lollipop", chart("lollipop"))
  local dumbbell = vim.tbl_extend("force", show, { from_column = "y2025" })
  golden(dumbbell, rs, "dumbbell", chart("lollipop"))
  golden(dumbbell, rs, "range", chart("horizontal"))
  golden(dumbbell, rs, "range", chart("vertical"))
  -- South went down: its bar from 95 back to 80, its text both ends
  eq(text_of(render.render(rs, dumbbell, SIZE)):find("95–80", 1, true) ~= nil, true)
end

T["bar: sort, top, inside values, mark_lines labels"] = function()
  local show = { type = "bar", x_column = "c", y_column = "a", sort = "desc", top = 2 }
  local out = render.render(bar_rs(), show, { width = 50, height = 10 })
  eq({ vim.trim(out.lines[2]):sub(1, 1), vim.trim(out.lines[3]):sub(1, 1) }, { "y", "x" })
  eq(text_of(out):find("z", 1, true), nil)
  show.mark_lines = { { value = 4, label = "four" } }
  eq(
    text_of(render.render(bar_rs(), show, { width = 50, height = 10 })):find("four", 1, true) ~= nil,
    true
  )
  show = { type = "bar", x_column = "c", y_column = "a", mark_lines = { { value = "mean" } } }
  eq(
    text_of(render.render(bar_rs(), show, { width = 50, height = 12, style = chart("vertical") })):find(
      "mean 5.33",
      1,
      true
    ) ~= nil,
    true
  )
end

T["histogram: bin_width, bin_range, cumulative, percent"] = function()
  local rows = {}
  for i = 1, 10 do
    rows[i] = { i * 10 - 5 }
  end
  local rs = resultset.new({ { name = "v", type = "integer" } }, rows)
  local B = helpers.roles_module("dbdash.render.charts.lib.bars", "histogram")
  local bins = B.histogram(
    rs,
    { value_column = "v", bin_width = 25, bin_range = { 0, 100 } },
    render.ctx({ width = 40 })
  )
  eq(
    vim.tbl_map(function(b)
      return b.value
    end, bins),
    { 2, 3, 2, 3 }
  )
  bins = B.histogram(rs, {
    value_column = "v",
    bin_width = 25,
    bin_range = { 0, 100 },
    cumulative = true,
    normalize = "percent",
  }, render.ctx({ width = 40 }))
  eq(bins[#bins].value, 100)
end

-- boxplot, heatmap, pie, stat and text options -------------------------------------------

T["boxplot: whiskers, values, vertical renderer"] = function()
  local B = helpers.roles_module("dbdash.render.charts.boxplot.boxdraw", "boxplot")
  local vals = { 1, 2, 3, 4, 5, 6, 7, 8, 9, 100 }
  eq(#B.stats(vim.deepcopy(vals)).outliers, 1)
  eq(#B.stats(vim.deepcopy(vals), "minmax").outliers, 0)
  eq(B.stats(vim.deepcopy(vals), "minmax").whi, 100)
  local rows = vim.tbl_map(function(v)
    return { v }
  end, vals)
  local rs = resultset.new({ { name = "v", type = "integer" } }, rows)
  local text = text_of(
    render.render(
      rs,
      { type = "boxplot", value_column = "v" },
      { width = 60, height = 12, style = { value = { display = "block" } } }
    )
  )
  eq(text:find("5.5", 1, true) ~= nil, true) -- the median under the box
  text = text_of(
    render.render(
      rs,
      { type = "boxplot", value_column = "v" },
      { width = 40, height = 14, style = chart("vertical") }
    )
  )
  eq({ text:find("┌", 1, true) ~= nil, text:find("├", 1, true) ~= nil }, { true, true })
end

T["heatmap: a 2D histogram (bins), counts and sums"] = function()
  local r = {}
  for i = 1, 400 do
    local x = (i * 37) % 100
    r[#r + 1] = { x, x * 0.6 + ((i * 53) % 40), 2 }
  end
  local rs = resultset.new({
    { name = "kb", type = "number" },
    { name = "ms", type = "number" },
    { name = "w", type = "number" },
  }, r)
  local show = { type = "heatmap", x_column = "kb", y_column = "ms", bins = { 10, 8 } }
  golden(show, rs, "bins", chart("block"))
  golden(show, rs, "bins")
  local H = helpers.roles_module("dbdash.render.charts.heatmap.common", "heatmap")
  local g = H.compute_grid(rs, show)
  local total = 0
  for _, v in pairs(g.values) do
    total = total + v
  end
  eq({ #g.xs, #g.ys, total }, { 10, 8, 400 }) -- every row counted once
  eq(tonumber(g.ys[1]) > tonumber(g.ys[#g.ys]), true) -- the largest y on top
  g = H.compute_grid(rs, vim.tbl_extend("force", show, { value_column = "w", bins = 5 }))
  total = 0
  for _, v in pairs(g.values) do
    total = total + v
  end
  eq({ #g.xs, #g.ys, total }, { 5, 5, 800 }) -- the sum of value_column
end

T["heatmap: scale_mid, filter_min / filter_max, y reverse, cell { --gap }"] = function()
  local rs = resultset.new({
    { name = "x", type = "string" },
    { name = "y", type = "string" },
    { name = "v", type = "integer" },
  }, { { "a", "r", -10 }, { "b", "r", 50 }, { "a", "s", 90 }, { "b", "s", 10 } })
  local show = { type = "heatmap", x_column = "x", y_column = "y", value_column = "v" }
  local CS = require("dbdash.render.charts.lib.colorscale")
  local ctx = { css = {
    get = function()
      return {}
    end,
  } }
  local sc = CS.colors({ scale_mid = 0 }, { lo = -10, hi = 90 }, ctx) --[[@as table]]
  eq({ sc.lo, sc.hi }, { -90, 90 }) -- even around 0 (Plotly zmid)
  local H = helpers.roles_module("dbdash.render.charts.heatmap.common", "heatmap")
  local g = H.grid(rs, vim.tbl_extend("force", show, { filter_min = 0, filter_max = 60 }))
  eq({ H.get(g, "a", "r"), H.get(g, "a", "s"), g.lo, g.hi }, { nil, nil, 10, 50 })
  g = H.grid(rs, vim.tbl_extend("force", show, { axes = { y_axis = { reverse = true } } }))
  eq(g.ys, { "s", "r" })
  golden(show, rs, "gap", { cell = { ["--gap"] = 1 }, chart = { renderer = "block" } })
end

T["heatmap: color-steps, scale range, legend off"] = function()
  local rs = resultset.new({
    { name = "x", type = "string" },
    { name = "y", type = "string" },
    { name = "v", type = "integer" },
  }, { { "a", "r", 1 }, { "b", "r", 50 }, { "a", "s", 90 }, { "b", "s", 10 } })
  local show = { type = "heatmap", x_column = "x", y_column = "y", value_column = "v" }
  local text = text_of(render.render(rs, show, {
    width = 40,
    height = 10,
    style = {
      chart = {
        ["--color-steps"] = {
          { value = 0, color = "#00ff00" },
          { value = 60, color = "#ff0000" },
        },
      },
    },
  }))
  eq({ text:find("≥0", 1, true) ~= nil, text:find("≥60", 1, true) ~= nil }, { true, true })
  show = {
    type = "heatmap",
    x_column = "x",
    y_column = "y",
    value_column = "v",
    scale_min = 0,
    scale_max = 200,
  }
  text = text_of(render.render(rs, show, {
    width = 40,
    height = 10,
    style = {
      legend = { display = "none" },
      chart = { ["--color-scale"] = { "#000000", "#ffffff" } },
    },
  }))
  eq(text:find("200", 1, true), nil) -- no legend
end

T["pie: a rose, by radius or by area"] = function()
  local rs = require("dbdash.db.resultset").new(
    { { name = "m", type = "string" }, { name = "n", type = "integer" } },
    { { "Jan", 40 }, { "Feb", 25 }, { "Mar", 60 }, { "Apr", 90 }, { "May", 55 }, { "Jun", 30 } }
  )
  local pie = { type = "pie", label_column = "m", value_column = "n" }
  golden(pie, rs, "rose", { chart = { renderer = "circle", ["--rose"] = "radius" } })
  golden(pie, rs, "rose_area", { chart = { renderer = "circle", ["--rose"] = "area" } })
  -- by area the smaller slices are larger than by radius
  local function dots(rose)
    local out = render.render(
      rs,
      pie,
      { width = 60, height = 12, style = { chart = { renderer = "circle", ["--rose"] = rose } } }
    )
    local n = 0
    for _, l in ipairs(out.lines) do
      for ch in l:gmatch("[\226][\160-\163][\128-\191]") do
        if ch ~= "⠀" then
          n = n + 1
        end
      end
    end
    return n
  end
  eq(dots("area") > dots("radius") and dots("none") > dots("area"), true)
end

T["pie: top + Other, hole total, half, legend off, format"] = function()
  local rs = resultset.new(
    { { name = "l", type = "string" }, { name = "v", type = "integer" } },
    { { "a", 50 }, { "b", 30 }, { "c", 15 }, { "d", 5 } }
  )
  local text = text_of(render.render(rs, {
    type = "pie",
    label_column = "l",
    value_column = "v",
    format = "{} u",
    sort = "asc",
    top = 2,
  }, { width = 50, height = 12 }))
  eq({
    text:find("Other", 1, true) ~= nil,
    text:find("80 u", 1, true) ~= nil,
    text:find("■ d", 1, true) ~= nil,
  }, { true, true, true })
  local pie = { type = "pie", label_column = "l", value_column = "v" }
  text = text_of(
    render.render(
      rs,
      pie,
      { width = 60, height = 14, style = { chart = { renderer = "circle", ["--hole"] = 0.6 } } }
    )
  )
  eq(text:find("100", 1, true) ~= nil, true)
  local full = render.render(rs, pie, {
    width = 60,
    height = 14,
    style = { chart = { renderer = "circle" }, legend = { display = "none" } },
  })
  local half = render.render(rs, pie, {
    width = 60,
    height = 14,
    style = { chart = { renderer = "circle", ["--angle"] = 180 }, legend = { display = "none" } },
  })
  eq(#half.lines < #full.lines, true)
  eq(text_of(full):find("■", 1, true), nil)
  -- 240: a horseshoe, between the half and the full circle
  local horseshoe = render.render(rs, pie, {
    width = 60,
    height = 14,
    style = { chart = { renderer = "circle", ["--angle"] = 240 }, legend = { display = "none" } },
  })
  eq(#half.lines < #horseshoe.lines and #horseshoe.lines < #full.lines, true)
end

T["stat: reduce, prefix, label, delta_mode, several values"] = function()
  local rs = resultset.new(
    { { name = "a", type = "integer" }, { name = "b", type = "integer" } },
    { { 10, 1 }, { 30, 2 } }
  )
  local C = helpers.roles_module("dbdash.render.charts.stat.common", "stat")
  for reduce, want in pairs({
    first = 10,
    last = 30,
    sum = 40,
    mean = 20,
    min = 10,
    max = 30,
    count = 2,
  }) do
    eq({ reduce, C.value(rs, { reduce = reduce }) }, { reduce, want })
  end
  eq(C.delta({ 10, 15 }, "absolute").text, "↑ 5")
  local normal = { value = { ["font-size"] = "normal" } }
  local out = render.render(
    rs,
    { type = "stat", prefix = "$", label = "total", reduce = "sum" },
    { width = 40, height = 8, style = normal }
  )
  eq({ out.lines[1], out.lines[2] }, { "$40", "total" })
  local text = text_of(
    render.render(
      rs,
      { type = "stat", value_columns = { "a", { column = "b", label = "bee" } } },
      { width = 40, height = 8, style = normal }
    )
  )
  eq(text:find("bee", 1, true) ~= nil, true)
end

T["text: text-align, line numbers, line-clamp, highlight classes, reverse"] = function()
  local rs = resultset.new(
    { { name = "l", type = "string" } },
    { { "INFO up" }, { "ERROR down" }, { "INFO ok" } }
  )
  local out = render.render(
    rs,
    { type = "text", reverse = true, highlight = { { pattern = "ERROR", class = "bad" } } },
    {
      width = 30,
      height = 8,
      style = {
        ["line-number"] = { display = "block" },
        chart = { ["line-clamp"] = 2 },
        ["line.bad"] = { color = "Error" },
      },
    }
  )
  eq(
    { out.lines[1], out.lines[2], out.lines[3] },
    { "1 INFO ok", "2 ERROR down", "… 1 more lines (chart line-clamp)" }
  )
  eq(
    vim.tbl_filter(function(h)
      return h.group == "Error"
    end, out.hl)[1].row,
    1
  )
  out = render.render(
    rs,
    { type = "text" },
    { width = 30, height = 8, style = { line = { ["text-align"] = "right" } } }
  )
  eq(#out.lines[1], 30)
end

-- stat ----------------------------------------------------------------------------------

local function gauge_rs(v)
  return require("dbdash.db.resultset").new({ { name = "cpu", type = "number" } }, { { v } })
end

local GAUGE = {
  type = "gauge",
  title = "CPU",
  unit = "%",
  label = "all cores",
  thresholds = { { value = 70, class = "warning" }, { value = 90, class = "danger" } },
}

T["gauge: arc and bar, thresholds' bands, --angle"] = function()
  golden(GAUGE, gauge_rs(85), "warning")
  golden(GAUGE, gauge_rs(85), "bands", { threshold = { display = "block" } })
  golden(GAUGE, gauge_rs(42), "horseshoe", { chart = { ["--angle"] = 240 } })
  golden(GAUGE, gauge_rs(85), "warning", chart("bar"))
  golden(
    GAUGE,
    gauge_rs(95),
    "bands",
    { chart = { renderer = "bar" }, threshold = { display = "block" } }
  )
end

T["gauge: range, value, classes, levels, errors"] = function()
  local G = helpers.roles_module("dbdash.render.charts.gauge.common", "gauge")
  eq({ G.range({}) }, { 0, 100 })
  eq({ G.range({ min = -10, max = 10 }) }, { -10, 10 })
  eq({ G.fraction(150, 0, 100), G.fraction(-5, 0, 100), G.fraction(25, 0, 100) }, { 1, 0, 0.25 })
  eq(G.bands(GAUGE, 0, 100), {
    { from = 0, to = 0.7 },
    { from = 0.7, to = 0.9, class = "warning" },
    { from = 0.9, to = 1, class = "danger" },
  })
  eq(G.bands({}, 0, 100), { { from = 0, to = 1 } })
  -- lower is worse: steps at or below their value
  eq(
    G.bands({ thresholds = { { value = 20, class = "danger" } }, thresholds_below = true }, 0, 100),
    { { from = 0, to = 0.2, class = "danger" }, { from = 0.2, to = 1 } }
  )
  local t = assert(require("dbdash.render.registry").type("gauge", realm()))
  local levels = assert(t.levels)(gauge_rs(95), helpers.roles(GAUGE))
  eq({ levels.value.level, levels.value.value }, { 2, 95 })
  -- the bar and the value carry the threshold class
  local out = render.render(gauge_rs(95), GAUGE, SIZE)
  local groups = {}
  for _, h in ipairs(out.hl) do
    groups[h.group] = true
  end
  eq(groups.DiagnosticError, true)
  local text = text_of(out)
  eq(text:find("95 %", 1, true) ~= nil, true)
  eq(text:find("all cores", 1, true) ~= nil, true)
  -- the reduce of stat, min and max of the field
  text = text_of(
    render.render(
      require("dbdash.db.resultset").new({ { name = "n", type = "integer" } }, { { 1 }, { 3 } }),
      { type = "gauge", reduce = "sum", min = 0, max = 8 },
      { width = 40, height = 8, style = chart("bar") }
    )
  )
  eq(vim.split(text, "\n"), {
    string.rep("█", 20) .. string.rep("░", 20),
    "0                  4                   8",
  })
  -- no number: the message in place of the gauge
  text = text_of(
    render.render(
      require("dbdash.db.resultset").new({ { name = "s", type = "string" } }, { { "x" } }),
      { type = "gauge" },
      SIZE
    )
  )
  eq(text:find("not a number", 1, true) ~= nil, true)
end

local function disks()
  return require("dbdash.db.resultset").new(
    { { name = "disk", type = "string" }, { name = "used", type = "number" } },
    { { "/", 72 }, { "/home", 31 }, { "/var", 93 }, { "/tmp", 8 } }
  )
end

local BARGAUGE = {
  type = "bargauge",
  title = "Disks",
  label_column = "disk",
  value_column = "used",
  max = 100,
  unit = "%",
  thresholds = { { value = 70, class = "warning" }, { value = 90, class = "danger" } },
}

T["bargauge: --name-placement, --value-mode"] = function()
  golden(
    BARGAUGE,
    disks(),
    "name_top",
    { chart = { ["--name-placement"] = "top", ["--value-mode"] = "text" } }
  )
  local o = render.render(disks(), BARGAUGE, {
    width = 40,
    style = { chart = { ["--name-placement"] = "hidden", ["--value-mode"] = "hidden" } },
  })
  local text = text_of(o)
  eq({ text:find("/home", 1, true), text:find("%", 1, true) }, { nil, nil })
  local v = render.render(disks(), BARGAUGE, {
    width = 40,
    height = 10,
    style = { chart = { renderer = "vertical", ["--name-placement"] = "top" } },
  })
  eq(v.lines[1]:find("/home", 1, true) ~= nil, true) -- the names first
end

T["bargauge: horizontal and vertical, basic, gradient and lcd"] = function()
  for _, mode in ipairs({ "basic", "gradient", "lcd" }) do
    golden(BARGAUGE, disks(), mode, { chart = { ["--mode"] = mode } })
    golden(BARGAUGE, disks(), mode, { chart = { renderer = "vertical", ["--mode"] = mode } })
  end
end

T["bargauge: sort, top, range, levels per row"] = function()
  local B = helpers.roles_module("dbdash.render.charts.bargauge.common", "bargauge")
  local items =
    B.items(disks(), { label_column = "disk", value_column = "used", sort = "desc", top = 2 })
  eq(items, { { label = "/var", value = 93 }, { label = "/", value = 72 } })
  eq({ B.range({}, items) }, { 0, 93 })
  eq({ B.range({ min = 10, max = 50 }, items) }, { 10, 50 })
  local t = assert(require("dbdash.render.registry").type("bargauge", realm()))
  local levels = assert(t.levels)(disks(), helpers.roles(BARGAUGE))
  eq({ levels["/var"].level, levels["/"].level, levels["/tmp"].level }, { 2, 1, 0 })
  -- a row's bar and value carry its threshold class
  local out = render.render(disks(), BARGAUGE, { width = 44, height = 8 })
  local by_row = {}
  for _, h in ipairs(out.hl) do
    by_row[h.row] = by_row[h.row] or {}
    by_row[h.row][h.group] = true
  end
  eq(
    { by_row[2].DiagnosticError, by_row[0].DiagnosticWarn, by_row[3].DiagnosticOk },
    { true, true, nil }
  )
end

---Run `fn` with the machine's zone `offset` seconds east of UTC (time axes show it).
local function in_zone(offset, fn)
  local time = require("dbdash.util.time")
  local real = time.local_offset
  ---@diagnostic disable-next-line: duplicate-set-field (replaced for the test)
  time.local_offset = function()
    return offset
  end
  local ok, err = pcall(fn)
  time.local_offset = real
  assert(ok, err)
end

local function services()
  return require("dbdash.db.resultset").new({
    { name = "ts", type = "string" },
    { name = "svc", type = "string" },
    { name = "state", type = "string" },
  }, {
    { "2026-11-29 09:00", "api", "up" },
    { "2026-11-29 12:10", "api", "down" },
    { "2026-11-29 12:50", "api", "up" },
    { "2026-11-29 09:00", "db", "up" },
    { "2026-11-29 14:00", "db", "degraded" },
    { "2026-11-29 16:30", "db", "up" },
    { "2026-11-29 18:00", "api", "up" },
    { "2026-11-29 18:00", "db", "up" },
  })
end

local TIMELINE = {
  type = "timeline",
  title = "Services",
  x_column = "ts",
  series_column = "svc",
  value_column = "state",
}

T["timeline: states over time, marks, the machine's zone"] = function()
  in_zone(0, function()
    golden(TIMELINE, services(), "states", { ["series.down"] = { color = "#ff0000" } })
    golden(
      vim.tbl_extend("force", TIMELINE, {
        mark_lines = { { value = "2026-11-29 15:00", label = "deploy", class = "danger" } },
      }),
      services(),
      "marks"
    )
  end)
  -- the same data shown 8 hours east: the ticks are the machine's round hours
  in_zone(8 * 3600, function()
    golden(TIMELINE, services(), "east")
  end)
end

local function latency(typ)
  local rows = {}
  for h = 0, 23 do
    rows[#rows + 1] = { ("2026-11-29 %02d:00"):format(h), 100 + (h * 37) % 90, (h * 13) % 40 }
  end
  rows[#rows + 1] = { "not a time", 500, 500 } -- left out
  return require("dbdash.db.resultset").new({
    { name = "ts", type = typ or "string" },
    { name = "p50", type = "integer" },
    { name = "errors", type = "integer" },
  }, rows)
end

T["line, area, scatter: a time x axis (scale: time, a datetime column)"] = function()
  in_zone(0, function()
    local show = {
      type = "line",
      x_column = "ts",
      y_columns = { "p50" },
      axes = { x_axis = { scale = "time" } },
      mark_lines = { { value = "2026-11-29 12:00", axis = "x", label = "deploy" } },
    }
    golden(show, latency(), "time_axis")
    -- a datetime column is a time axis without scale: time; the same chart
    local typed =
      render.render(latency("datetime"), vim.tbl_extend("force", show, { axes = {} }), SIZE)
    local strings = render.render(latency(), show, SIZE)
    eq(typed.lines, strings.lines)
    golden({
      type = "area",
      x_column = "ts",
      y_columns = { "p50", "errors" },
      time_zone = "+02:00",
      axes = {
        x_axis = { scale = "time", min_value = "2026-11-29 06:00", max_value = "2026-11-29 20:00" },
      },
    }, latency(), "time_axis")
    golden({
      type = "scatter",
      x_column = "ts",
      y_column = "p50",
      axes = { x_axis = { scale = "time", format = "%Hh" } },
    }, latency(), "time_axis")
  end)
end

local function profit()
  return require("dbdash.db.resultset").new(
    { { name = "m", type = "integer" }, { name = "v", type = "integer" } },
    { { 1, -800 }, { 2, -20 }, { 3, 0 }, { 4, 15 }, { 5, 300 }, { 6, 4500 } }
  )
end

T["line: symlog, reverse, soft limits; bar: centered zero"] = function()
  local base = { type = "line", x_column = "m", y_columns = { "v" } }
  golden(
    vim.tbl_extend("force", base, { axes = { y_axis = { scale = "symlog" } } }),
    profit(),
    "symlog"
  )
  golden(
    vim.tbl_extend(
      "force",
      base,
      { axes = { y_axis = { reverse = true }, x_axis = { reverse = true } } }
    ),
    profit(),
    "reverse"
  )
  golden(
    vim.tbl_extend("force", base, { axes = { y_axis = { soft_min = -2000, soft_max = 6000 } } }),
    profit(),
    "soft"
  )
  golden({
    type = "bar",
    x_column = "m",
    y_columns = { "v" },
    axes = { y_axis = { centered_zero = true } },
  }, profit(), "centered_zero")
end

T["axes.*.placement: y right, x top, hidden"] = function()
  local base =
    { type = "line", x_column = "m", y_columns = { "v" }, y_label = "profit", x_label = "month" }
  local function placed(x, y)
    return vim.tbl_extend(
      "force",
      base,
      { axes = { x_axis = { placement = x }, y_axis = { placement = y } } }
    )
  end
  golden(placed("top", "right"), profit(), "placement_top_right")
  golden(placed("hidden", "hidden"), profit(), "placement_hidden")
  -- the same plot, moved: as wide as on the left
  local left = render.render(profit(), base, SIZE)
  local right = render.render(profit(), placed(nil, "right"), SIZE)
  eq(#right.lines, #left.lines)
  eq(left.lines[2]:find("┌", 1, true) > right.lines[2]:find("┌", 1, true), true)
end

T["bar: vertical bars below zero: grouped, stacked, centered zero"] = function()
  local rs = require("dbdash.db.resultset").new({
    { name = "q", type = "string" },
    { name = "a", type = "integer" },
    { name = "b", type = "integer" },
  }, { { "Q1", -40, 10 }, { "Q2", 25, -15 }, { "Q3", 60, 20 }, { "Q4", -10, -30 } })
  local show = { type = "bar", x_column = "q", y_columns = { "a", "b" } }
  local style = { chart = { renderer = "vertical" }, value = { display = "block" } }
  golden(show, rs, "negative", style)
  golden(vim.tbl_extend("force", show, { stacked = true }), rs, "negative_stacked", style)
  golden(
    vim.tbl_extend(
      "force",
      show,
      { y_columns = { "a" }, axes = { y_axis = { centered_zero = true } } }
    ),
    rs,
    "centered_zero",
    style
  )
end

T["thresholds_style: lines, areas, series colors (line, bar)"] = function()
  local th = {
    { value = 0, class = "success" },
    { value = 1000, class = "warning" },
    { value = 3000, class = "danger" },
  }
  local line = { type = "line", x_column = "m", y_columns = { "v" }, thresholds = th }
  local function bands(o)
    return #vim.tbl_filter(function(h)
      return h.priority == 50
    end, o.hl)
  end
  golden(
    vim.tbl_extend("force", line, { thresholds_style = "dashed+area" }),
    profit(),
    "thresholds_area"
  )
  golden(
    vim.tbl_extend("force", line, { thresholds_style = "series" }),
    profit(),
    "thresholds_series"
  )
  local o =
    render.render(profit(), vim.tbl_extend("force", line, { thresholds_style = "area" }), SIZE)
  eq(bands(o) > 0, true)
  eq(bands(render.render(profit(), line, SIZE)), 0) -- off by default
  local bar = { type = "bar", x_column = "m", y_columns = { "v" }, thresholds = th }
  golden(
    vim.tbl_extend("force", bar, { thresholds_style = "line+area" }),
    profit(),
    "thresholds",
    chart("vertical")
  )
  golden(vim.tbl_extend("force", bar, { thresholds_style = "line" }), profit(), "thresholds")
  o = render.render(profit(), vim.tbl_extend("force", bar, { thresholds_style = "series" }), SIZE)
  local classes = {}
  for _, h in ipairs(o.hl) do
    classes[h.group] = true
  end
  eq(
    { classes.DiagnosticError, classes.DiagnosticWarn, classes.DiagnosticOk },
    { true, nil, true } -- 4500 danger, 0 .. 300 success; no value in warning's band
  )
  local B = require("dbdash.render.charts.lib.bands")
  eq(B.bands({ thresholds = th }), {
    { from = 0, to = 1000, class = "success" },
    { from = 1000, to = 3000, class = "warning" },
    { from = 3000, class = "danger" },
  })
  eq(B.bands({ thresholds = th, thresholds_below = true })[1], { to = 0, class = "success" })
end

T["mark_areas: bands of values, categories or times (xy, bars, timeline)"] = function()
  local function bands(o)
    local n = 0
    for _, h in ipairs(o.hl) do
      n = n + (h.priority == 50 and 1 or 0)
    end
    return n
  end
  local areas = {
    { from = 0, to = 1000, label = "target", class = "success" },
    { from = 2, to = 4, axis = "x", label = "Q2" },
  }
  local line = { type = "line", x_column = "m", y_columns = { "v" }, mark_areas = areas }
  golden(line, profit(), "mark_areas")
  local bar = { type = "bar", x_column = "m", y_columns = { "v" }, mark_areas = areas }
  golden(bar, profit(), "mark_areas", chart("vertical"))
  eq(bands(render.render(profit(), bar, SIZE)) > 0, true) -- horizontal: bands, no labels
  in_zone(0, function()
    local tl = vim.tbl_extend("force", TIMELINE, {
      mark_areas = { { from = "2026-11-29 12:00", to = "2026-11-29 14:00", label = "maint" } },
    })
    golden(tl, services(), "mark_areas")
  end)
  eq(require("dbdash.render.charts.lib.bands").areas({ mark_areas = { { to = 5 } } })[1], {
    to = 5,
    axis = "y",
    classes = {},
  })
end

T["bar: times as labels, by their step or axes.x_axis.format"] = function()
  in_zone(0, function()
    local days = require("dbdash.db.resultset").new(
      { { name = "day", type = "date" }, { name = "n", type = "integer" } },
      { { "2026-11-27", 5 }, { "2026-11-28", 9 }, { "2026-11-29", 7 } }
    )
    golden({ type = "bar", x_column = "day", y_columns = { "n" } }, days, "time_labels")
    local C = helpers.roles_module("dbdash.render.charts.lib.common", "line")
    eq(C.time_labels({ 0, 3600 }, 2, {}), { "01-01 00:00", "01-01 01:00" })
    eq(C.time_labels({ 0, 30 }, 2, {}), { "00:00:00", "00:00:30" })
    eq(
      C.time_labels({ 0, nil, 86400 }, 3, { axes = { x_axis = { format = "%d" } } }),
      { "01", "", "02" }
    )
  end)
end

T["timeline: mappings name and class the states"] = function()
  in_zone(0, function()
    golden(
      vim.tbl_extend("force", TIMELINE, {
        mappings = {
          { value = "up", text = "OK" },
          { value = "down", text = "Outage", class = "danger" },
          { pattern = "^deg", class = "warning" },
        },
      }),
      services(),
      "mappings"
    )
  end)
end

T["timeline: values in blocks, row height, merge"] = function()
  in_zone(0, function()
    golden(TIMELINE, services(), "rows", {
      row = { height = 3 },
      value = { ["text-overflow"] = "ellipsis", ["text-align"] = "left" },
    })
    golden(vim.tbl_extend("force", TIMELINE, { merge = false }), services(), "unmerged")
    -- display: none writes none
    local plain = text_of(render.render(services(), TIMELINE, {
      width = 72,
      height = 18,
      style = { value = { display = "none" } },
    }))
    eq(plain:find("█up", 1, true) == nil and plain:find("up█", 1, true) == nil, true)
  end)
  local TL = helpers.roles_module("dbdash.render.charts.timeline.common", "timeline")
  -- api: up, down, up, up (18:00): the last two are one span; unmerged, four
  eq(#TL.rows(services(), TIMELINE)[1].spans, 3)
  eq(#TL.rows(services(), vim.tbl_extend("force", TIMELINE, { merge = false }))[1].spans, 4)
end

T["timeline: spans, thresholds as states, time_zone, now"] = function()
  local TL = helpers.roles_module("dbdash.render.charts.timeline.common", "timeline")
  local things, states, lo, hi = TL.rows(services(), TIMELINE)
  eq(states, { "up", "down", "degraded" })
  eq(#things, 2)
  local api = things[1]
  eq({ api.label, #api.spans, api.spans[2].state }, { "api", 3, "down" })
  eq(api.spans[2].to - api.spans[2].from, 40 * 60)
  eq(hi - lo, 9 * 3600)
  -- numbers by threshold: their class, else their text
  local rs = require("dbdash.db.resultset").new({
    { name = "t", type = "integer" },
    { name = "k", type = "string" },
    { name = "v", type = "integer" },
  }, { { 0, "a", 5 }, { 60, "a", 95 } })
  local _, st = TL.rows(rs, {
    x_column = "t",
    series_column = "k",
    value_column = "v",
    thresholds = { { value = 90, class = "danger" } },
  })
  eq(st, { "5", "danger" })
  -- the zone of times without one
  rs = require("dbdash.db.resultset").new({
    { name = "t", type = "datetime" },
    { name = "k", type = "string" },
    { name = "v", type = "string" },
  }, { { "2026-11-29 08:00:00", "a", "on" }, { "2026-11-29 09:00:00", "a", "off" } })
  local _, _, lo2 = TL.rows(rs, {
    x_column = "t",
    series_column = "k",
    value_column = "v",
    time_zone = "+08:00",
  })
  eq(lo2, require("dbdash.util.time").parse("2026-11-29T00:00:00Z"))
  -- now: the current time
  local X = require("dbdash.render.charts.lib.timeaxis")
  eq(math.abs(X.value("now", {}) - os.time()) <= 1, true)
  -- no times: a note
  local text = text_of(
    render.render(
      require("dbdash.db.resultset").new({
        { name = "t", type = "string" },
        { name = "k", type = "string" },
        { name = "v", type = "string" },
      }, { { "soon", "a", "x" } }),
      { type = "timeline", x_column = "t", series_column = "k", value_column = "v" },
      SIZE
    )
  )
  eq(text:find("no rows with a time", 1, true) ~= nil, true)
end

---A day per row from 2026-08-29 for 100 days (every 9th missing), its value 0..12.
local function daily()
  local rows = {}
  for i = 0, 100 do
    if i % 9 ~= 4 then
      rows[#rows + 1] = { os.date("!%Y-%m-%d", 1787961600 + i * 86400), (i * 7) % 13 }
    end
  end
  return require("dbdash.db.resultset").new(
    { { name = "day", type = "string" }, { name = "n", type = "integer" } },
    rows
  )
end

local CALENDAR = { type = "calendar", title = "Commits", x_column = "day", value_column = "n" }

T["calendar: block and halfblock, week_start, color-steps"] = function()
  in_zone(0, function()
    golden(CALENDAR, daily(), "days")
    golden(
      vim.tbl_extend("force", CALENDAR, { week_start = "sunday" }),
      daily(),
      "sunday",
      chart("halfblock")
    )
    golden(CALENDAR, daily(), "steps", {
      chart = {
        ["--color-steps"] = { { value = 0, color = "#ebedf0" }, { value = 6, color = "#216e39" } },
      },
      ["cell.empty"] = { content = " " },
    })
  end)
end

T["calendar: vertical, month-divider, a block a year"] = function()
  local K = helpers.roles_module("dbdash.render.charts.calendar.common", "calendar")
  for d = -800, 21000, 211 do
    eq(K.day_number(K.civil(d)), d)
  end
  in_zone(0, function()
    golden(
      CALENDAR,
      daily(),
      "vertical",
      { chart = { renderer = "vertical" }, ["month-divider"] = { display = "block" } }
    )
    golden(CALENDAR, daily(), "divider", { ["month-divider"] = { display = "block" } })
    local rows = {}
    for i = 0, 40 do -- 2026-12-12 to 2027-01-21
      rows[#rows + 1] = { os.date("!%Y-%m-%d", 1797033600 + i * 86400), i % 5 }
    end
    local rs = require("dbdash.db.resultset").new(
      { { name = "day", type = "string" }, { name = "n", type = "integer" } },
      rows
    )
    local days = assert(K.days(rs, CALENDAR))
    local years = K.years(days)
    eq({ #years, years[1].year, years[2].year, (K.civil(years[2].first)) }, { 2, 2026, 2027, 2027 })
    eq(K.weekday(years[2].start), 0)
    golden(CALENDAR, rs, "years")
  end)
end

T["calendar: days of the machine's calendar, sums, range, the latest weeks"] = function()
  local K = helpers.roles_module("dbdash.render.charts.calendar.common", "calendar")
  in_zone(0, function()
    eq(K.weekday(K.day_of(require("dbdash.util.time").parse("2026-11-30"))), 0) -- a Monday
    local rs = require("dbdash.db.resultset").new(
      { { name = "t", type = "string" }, { name = "n", type = "integer" } },
      { { "2026-11-02 10:00", 2 }, { "2026-11-02 23:00", 3 }, { "2026-11-05", 1 } }
    )
    local days = assert(K.days(rs, { x_column = "t", value_column = "n" }))
    local nov2 = K.day_of(require("dbdash.util.time").parse("2026-11-02"))
    eq({ days.values[nov2], days.lo, days.hi, days.last - days.first }, { 5, 1, 5, 3 })
    eq(days.start, nov2) -- a Monday: its week starts on it
    days = assert(K.days(rs, {
      x_column = "t",
      value_column = "n",
      range = { "2026-10-01", "2026-11-30" },
      week_start = "sunday",
    }))
    eq({ days.last - days.first, K.weekday(days.start) }, { 60, 6 })
  end)
  -- 23:00 UTC is the next day 8 hours east
  in_zone(8 * 3600, function()
    local rs = require("dbdash.db.resultset").new(
      { { name = "t", type = "string" }, { name = "n", type = "integer" } },
      { { "2026-11-02 23:00", 3 } }
    )
    local days = assert(K.days(rs, { x_column = "t", value_column = "n" }))
    eq(days.first, K.day_of(require("dbdash.util.time").parse("2026-11-03 12:00")))
  end)
  -- the labels are English whatever the machine's language (os.date's %a and %b follow it)
  in_zone(0, function()
    local real = os.date
    ---@diagnostic disable-next-line: duplicate-set-field (replaced for the test)
    os.date = function(f, t) -- luacheck: ignore 122 (restored below)
      if type(f) == "string" and (f:find("%a", 1, true) or f:find("%b", 1, true)) then
        return (f:gsub("%%a", "周一"):gsub("%%b", "11月"):gsub("^!", ""))
      end
      return real(f, t)
    end
    local ok, out = pcall(render.render, daily(), CALENDAR, { width = 50, height = 12 })
    os.date = real -- luacheck: ignore 122
    assert(ok, out)
    local text = text_of(out)
    eq({
      text:find("月", 1, true),
      text:find("Sep", 1, true) ~= nil,
      text:find("Mon", 1, true) ~= nil,
    }, { nil, true, true })
  end)
  -- narrow: the latest weeks, the months over them
  in_zone(0, function()
    local out = render.render(daily(), CALENDAR, { width = 24, height = 12 })
    eq(out.lines[1]:find("Dec", 1, true) ~= nil and out.lines[1]:find("Aug", 1, true) == nil, true)
  end)
end

---Twelve days of prices from 2026-11-02, each opening at the previous close.
local function prices()
  local rows, p = {}, 100
  for i = 0, 11 do
    local o = p
    local c = p + ((i * 7) % 11) - 5
    local h, l = math.max(o, c) + (i % 3) + 1, math.min(o, c) - (i % 4) - 1
    rows[#rows + 1] =
      { os.date("!%Y-%m-%d", 1793577600 + i * 86400), o, h, l, c, 100 + (i * 37) % 90 }
    p = c
  end
  return require("dbdash.db.resultset").new({
    { name = "day", type = "string" },
    { name = "o", type = "number" },
    { name = "h", type = "number" },
    { name = "l", type = "number" },
    { name = "c", type = "number" },
    { name = "v", type = "number" },
  }, rows)
end

local CANDLES = {
  type = "candlestick",
  title = "ACME",
  x_column = "day",
  open_column = "o",
  high_column = "h",
  low_column = "l",
  close_column = "c",
}

T["candlestick: candles, hollow bodies, marks"] = function()
  in_zone(0, function()
    golden(CANDLES, prices(), "days")
    golden(
      vim.tbl_extend("force", CANDLES, { mark_lines = { { value = "mean", label = "mean" } } }),
      prices(),
      "hollow",
      { chart = { ["--body"] = "hollow" } }
    )
  end)
end

T["candlestick: wick { --cap }"] = function()
  in_zone(0, function()
    golden(CANDLES, prices(), "cap", { wick = { ["--cap"] = true }, candle = { width = 3 } })
  end)
end

T["candlestick: overlay_columns, lines over the candles"] = function()
  in_zone(0, function()
    -- a 3-day moving average of the closes as an overlay
    local rs = prices()
    table.insert(rs.columns, { name = "ma", type = "number" })
    for i, row in ipairs(rs.rows) do
      local s, n = 0, 0
      for k = math.max(1, i - 2), i do
        s, n = s + rs.rows[k][5], n + 1
      end
      row[7] = s / n
    end
    golden(
      vim.tbl_extend("force", CANDLES, { overlay_columns = { { column = "ma", label = "MA3" } } }),
      rs,
      "overlay"
    )
    local o =
      render.render(rs, vim.tbl_extend("force", CANDLES, { overlay_columns = { "ma" } }), SIZE)
    local text = table.concat(o.lines, "\n")
    eq({ text:find("·", 1, true) ~= nil, text:find("ma", 1, true) ~= nil }, { true, true })
  end)
end

T["candlestick: ohlc bars, volume, width"] = function()
  in_zone(0, function()
    golden(CANDLES, prices(), "days", chart("ohlc"))
    golden(vim.tbl_extend("force", CANDLES, { volume_column = "v" }), prices(), "volume", {
      candle = { width = 3 },
      ["candle.doji"] = { color = "#ffff00" },
    })
    -- volume { display: none }: the prices take every row
    local shown =
      render.render(prices(), vim.tbl_extend("force", CANDLES, { volume_column = "v" }), SIZE)
    local hidden = render.render(
      prices(),
      vim.tbl_extend("force", CANDLES, { volume_column = "v" }),
      vim.tbl_extend("force", SIZE, { style = { volume = { display = "none" } } })
    )
    eq(text_of(shown) ~= text_of(hidden), true)
    eq(text_of(hidden), text_of(render.render(prices(), CANDLES, SIZE)))
  end)
end

T["candlestick: color_by, doji"] = function()
  local K = helpers.roles_module("dbdash.render.charts.candlestick.common", "candlestick")
  local rs = require("dbdash.db.resultset").new({
    { name = "q", type = "string" },
    { name = "o", type = "number" },
    { name = "h", type = "number" },
    { name = "l", type = "number" },
    { name = "c", type = "number" },
  }, { { "a", 10, 12, 8, 11 }, { "b", 12, 13, 9, 10 }, { "c", 9, 10, 8, 9 } })
  local show = vim.tbl_extend("force", CANDLES, { x_column = "q" })
  local function ups(s)
    return vim.tbl_map(function(cd)
      return { cd.rising, cd.doji }
    end, K.candles(rs, s))
  end
  -- since the open: b falls (10 < 12); since the previous close: b falls (10 < 11), c too
  eq(ups(show), { { true, false }, { false, false }, { true, true } })
  eq(ups(vim.tbl_extend("force", show, { color_by = "previous_close" })), {
    { true, false },
    { false, false },
    { false, true },
  })
end

T["candlestick: rising and falling, time order, categories, the latest that fit"] = function()
  local K = helpers.roles_module("dbdash.render.charts.candlestick.common", "candlestick")
  in_zone(0, function()
    local list = K.candles(prices(), CANDLES)
    eq({ #list, list[1].label, list[1].open, list[1].close }, { 12, "11-02", 100, 95 })
    -- high and low hold open and close
    for _, cd in ipairs(list) do
      eq(cd.high >= math.max(cd.open, cd.close) and cd.low <= math.min(cd.open, cd.close), true)
    end
  end)
  -- not times: categories in row order
  local rs = require("dbdash.db.resultset").new({
    { name = "q", type = "string" },
    { name = "o", type = "number" },
    { name = "h", type = "number" },
    { name = "l", type = "number" },
    { name = "c", type = "number" },
  }, { { "Q2", 5, 9, 4, 8 }, { "Q1", 8, 8, 2, 3 } })
  local list = K.candles(rs, vim.tbl_extend("force", CANDLES, { x_column = "q" }))
  eq({ list[1].label, list[2].label }, { "Q2", "Q1" })
  -- the rising one is candle.up, the falling candle.down
  local out = render.render(rs, vim.tbl_extend("force", CANDLES, { x_column = "q" }), SIZE)
  local groups = {}
  for _, h in ipairs(out.hl) do
    groups[h.group] = true
  end
  eq({ groups.DbDashCandlestickUp, groups.DbDashCandlestickDown }, { true, true })
  -- narrow: the latest candles
  in_zone(0, function()
    local narrow = text_of(render.render(prices(), CANDLES, { width = 24, height = 10 }))
    eq(narrow:find("11-02", 1, true) == nil and narrow:find("11-1", 1, true) ~= nil, true)
  end)
end

local function ledger()
  return require("dbdash.db.resultset").new({
    { name = "step", type = "string" },
    { name = "amount", type = "number" },
    { name = "m", type = "string" },
  }, {
    { "Start", 100, "relative" },
    { "Sales", 60, "relative" },
    { "Refunds", -25, "relative" },
    { "Q1", 0, "total" },
    { "Costs", -40, "relative" },
    { "Tax", -15, "relative" },
    { "End", 0, "total" },
  })
end

local WATERFALL = {
  type = "waterfall",
  title = "Cash",
  x_column = "step",
  y_column = "amount",
  measure_column = "m",
}

T["waterfall: vertical and horizontal, totals"] = function()
  golden(WATERFALL, ledger(), "ledger")
  golden(WATERFALL, ledger(), "ledger", chart("horizontal"))
end

T["waterfall: measure absolute, base, text_info, connector"] = function()
  local Wf = helpers.roles_module("dbdash.render.charts.waterfall.common", "waterfall")
  local rs = require("dbdash.db.resultset").new({
    { name = "step", type = "string" },
    { name = "amount", type = "number" },
    { name = "m", type = "string" },
  }, {
    { "Open", 1000, "absolute" },
    { "In", 300, "relative" },
    { "Out", -500, "relative" },
    { "Close", 0, "total" },
  })
  local show = vim.tbl_extend("force", WATERFALL, { base = 500 })
  eq(
    vim.tbl_map(function(st)
      return { st.kind, st.from, st.value, st.after }
    end, Wf.steps(rs, show)),
    {
      { "absolute", 500, 500, 1000 },
      { "increase", 1000, 300, 1300 },
      { "decrease", 1300, -500, 800 },
      { "total", 500, 300, 800 },
    }
  )
  local function texts(info)
    return vim.tbl_map(
      function(b)
        return b.text
      end,
      Wf.bars(rs, vim.tbl_extend("force", show, { text_info = info }), render.ctx({ width = 80 }))
    )
  end
  eq(texts(nil), { "1000", "300", "-500", "800" })
  eq(texts("final"), { "1000", "1300", "800", "800" })
  eq(texts("initial"), { "1000", "1000", "1300", "800" })
  golden(
    show,
    rs,
    "connector",
    { connector = { display = "block" }, value = { display = "block" } }
  )
  golden(show, rs, "spanning", { connector = { display = "block", ["--connect"] = "spanning" } })
end

T["waterfall: steps float from the running total, classes"] = function()
  local Wf = helpers.roles_module("dbdash.render.charts.waterfall.common", "waterfall")
  local steps = Wf.steps(ledger(), WATERFALL)
  eq(
    vim.tbl_map(function(st)
      return { st.kind, st.from, st.value }
    end, steps),
    {
      { "increase", 0, 100 },
      { "increase", 100, 60 },
      { "decrease", 160, -25 },
      { "total", 0, 135 },
      { "decrease", 135, -40 },
      { "decrease", 95, -15 },
      { "total", 0, 80 },
    }
  )
  -- without measure_column every row is a change
  eq(#Wf.steps(ledger(), { x_column = "step", y_column = "amount" }), 7)
  local out = render.render(ledger(), WATERFALL, SIZE)
  local groups = {}
  for _, h in ipairs(out.hl) do
    groups[h.group] = true
  end
  eq(
    { groups.DbDashWaterfallIncrease, groups.DbDashWaterfallDecrease, groups.DbDashWaterfallTotal },
    { true, true, true }
  )
end

local function stages()
  return require("dbdash.db.resultset").new(
    { { name = "stage", type = "string" }, { name = "n", type = "integer" } },
    { { "Signups", 640 }, { "Visits", 1000 }, { "Trials", 410 }, { "Orders", 180 } }
  )
end

local FUNNEL = {
  type = "funnel",
  title = "Conversion",
  label_column = "stage",
  value_column = "n",
  format = "{:,}",
}

T["funnel: horizontal and vertical, --align, --gap, colors"] = function()
  golden(FUNNEL, stages(), "stages", { ["series:nth-child(1)"] = { color = "#ff0000" } })
  golden(FUNNEL, stages(), "left", { chart = { ["--align"] = "left", ["--gap"] = 1 } })
  golden(FUNNEL, stages(), "stages", chart("vertical"))
  golden(FUNNEL, stages(), "bottom", { chart = { renderer = "vertical", ["--align"] = "bottom" } })
end

T["funnel: min / max, --min-size / --max-size, connector"] = function()
  local style = {
    chart = { ["--gap"] = 1, ["--min-size"] = 0.2, ["--max-size"] = 0.8 },
    connector = { display = "block" },
  }
  golden(vim.tbl_extend("force", FUNNEL, { min = 100 }), stages(), "sizes_connector", style)
  golden(
    FUNNEL,
    stages(),
    "vertical_connector",
    { chart = { renderer = "vertical" }, connector = { display = "block" } }
  )
  local F = helpers.roles_module("dbdash.render.charts.funnel.common", "funnel")
  local ctx = {
    css = {
      get = function()
        return { ["--min-size"] = 0.2, ["--max-size"] = 0.8 }
      end,
    },
  }
  eq({
    F.size(ctx, { min = 100 }, 100, 1000),
    F.size(ctx, {}, 1000, 1000),
    F.size(ctx, { max = 2000 }, 1000, 1000),
  }, { 0.2, 0.8, 0.5 })
end

T["funnel: sort, percent of the first or the previous"] = function()
  local F = helpers.roles_module("dbdash.render.charts.funnel.common", "funnel")
  local list = F.stages(stages(), FUNNEL)
  eq(
    vim.tbl_map(function(st)
      return st.label
    end, list),
    { "Visits", "Signups", "Trials", "Orders" }
  )
  eq(F.stages(stages(), vim.tbl_extend("force", FUNNEL, { sort = "none" }))[1].label, "Signups")
  eq(F.percent(list, 3, FUNNEL), 0.41)
  eq(F.percent(list, 3, { percent = "previous" }), 410 / 640)
  eq(F.percent(list, 1, { percent = "total" }), 1000 / 2230)
  local text = text_of(render.render(stages(), FUNNEL, { width = 56, height = 8 }))
  eq(text:find("1,000  100%", 1, true) ~= nil and text:find("180   18%", 1, true) ~= nil, true)
end

local function project()
  return require("dbdash.db.resultset").new({
    { name = "task", type = "string" },
    { name = "s", type = "string" },
    { name = "e", type = "string" },
    { name = "phase", type = "string" },
  }, {
    { "design", "2026-11-02", "2026-11-09", "plan" },
    { "build", "2026-11-07", "2026-11-20", "make" },
    { "test", "2026-11-16", "2026-11-25", "make" },
    { "release", "2026-11-25", "2026-11-27", "ship" },
    { "broken", "2026-11-20", "2026-11-10", "ship" },
  })
end

local GANTT = {
  type = "gantt",
  title = "Project",
  label_column = "task",
  start_column = "s",
  end_column = "e",
  series_column = "phase",
}

T["gantt: tasks by group, marks"] = function()
  in_zone(0, function()
    golden(GANTT, project(), "phases")
    golden(
      vim.tbl_extend("force", GANTT, {
        series_column = vim.NIL,
        mark_lines = { { value = "2026-11-18", label = "review", class = "info" } },
      }),
      project(),
      "marks"
    )
  end)
end

T["gantt: progress, milestones, status classes"] = function()
  local rs = require("dbdash.db.resultset").new({
    { name = "task", type = "string" },
    { name = "s", type = "string" },
    { name = "e", type = "string" },
    { name = "p", type = "number" },
    { name = "st", type = "string" },
  }, {
    { "design", "2026-11-02", "2026-11-09", 1, "done" },
    { "build", "2026-11-07", "2026-11-20", 0.6, "active" },
    { "test", "2026-11-16", "2026-11-25", 1.5, "crit" },
    { "launch", "2026-11-26", "2026-11-26", vim.NIL, vim.NIL },
  })
  local show = {
    type = "gantt",
    label_column = "task",
    start_column = "s",
    end_column = "e",
    progress_column = "p",
    status_column = "st",
  }
  in_zone(0, function()
    golden(show, rs, "progress", { ["task.active progress"] = { color = "#00ff00" } })
  end)
  local tasks = helpers.roles_module("dbdash.render.charts.gantt.bars", "gantt").tasks(rs, show)
  eq(
    vim.tbl_map(function(t)
      return { t.progress or false, t.status or false }
    end, tasks),
    { { 1, "done" }, { 0.6, "active" }, { 1, "crit" }, { false, false } }
  )
  in_zone(0, function()
    local out = render.render(rs, show, SIZE)
    local text = text_of(out)
    eq({ text:find("◆", 1, true) ~= nil, text:find("▒", 1, true) ~= nil }, { true, true })
    local by_row = {}
    for _, h in ipairs(out.hl) do
      by_row[h.row] = by_row[h.row] or {}
      by_row[h.row][h.group] = true
    end
    eq({ by_row[1].DbDashMuted, by_row[3].DiagnosticError }, { true, true }) -- done, crit
  end)
end

T["gantt: tasks in row order, ends before starts left out, groups"] = function()
  local Gt = helpers.roles_module("dbdash.render.charts.gantt.bars", "gantt")
  local tasks, groups, lo, hi = Gt.tasks(project(), GANTT)
  eq(
    vim.tbl_map(function(t)
      return t.label
    end, tasks),
    { "design", "build", "test", "release" }
  )
  eq(groups, { "plan", "make", "ship" })
  eq(hi - lo, 25 * 86400)
  local _, one = Gt.tasks(project(), vim.tbl_extend("force", GANTT, { series_column = vim.NIL }))
  eq(one, { "tasks" })
end

local function causes()
  return require("dbdash.db.resultset").new({
    { name = "cause", type = "string" },
    { name = "n", type = "integer" },
    { name = "cum", type = "number" },
    { name = "m", type = "integer" },
    { name = "trend", type = "integer" }, -- (m again: a column plays one series)
  }, {
    { "Late", 120, 0.4, 30, 30 },
    { "Damaged", 80, 0.67, 50, 50 },
    { "Wrong", 45, 0.82, 20, 20 },
    { "Lost", 30, 0.92, 40, 40 },
    { "Other", 25, 1.0, 10, 10 },
  })
end

local PARETO = {
  type = "combo",
  title = "Returns",
  x_column = "cause",
  y_columns = { "n", { column = "cum", label = "cumulative", mark = "line", axis = "y2" } },
  axes = { y2_axis = { format = "{:.0%}", title = "share", min_value = 0, max_value = 1 } },
  mark_lines = { { value = "mean", label = "mean" } },
}

T["combo: bars and a line on a right axis, stacked bars"] = function()
  golden(PARETO, causes(), "pareto")
  golden({
    type = "combo",
    x_column = "cause",
    y_columns = { "n", "m", { column = "trend", label = "trend", mark = "line" } },
    stacked = true,
  }, causes(), "stacked", { bar = { ["--gap"] = 2 } })
end

T["combo: series marks and axes, ranges"] = function()
  local Cb = helpers.roles_module("dbdash.render.charts.combo.vertical", "combo")
  local list = Cb.series(causes(), PARETO)
  eq(
    vim.tbl_map(function(s)
      return { s.label, s.mark, s.axis }
    end, list),
    { { "n", "bar", "y" }, { "cumulative", "line", "y2" } }
  )
  -- without a series on y2 there is no right axis
  local out =
    render.render(causes(), { type = "combo", x_column = "cause", y_columns = { "n" } }, SIZE)
  eq(text_of(out):find("%", 1, true), nil)
  eq(text_of(render.render(causes(), PARETO, SIZE)):find("100%", 1, true) ~= nil, true)
end

local function kpis()
  return require("dbdash.db.resultset").new({
    { name = "kpi", type = "string" },
    { name = "v", type = "number" },
    { name = "t", type = "number" },
  }, { { "Revenue", 92, 100 }, { "Profit", 61, 80 }, { "Orders", 104, 90 } })
end

local BULLET = {
  type = "bullet",
  title = "Targets",
  label_column = "kpi",
  value_column = "v",
  target_column = "t",
  ranges = { 60, 90, 120 },
  unit = "%",
  thresholds = { { value = 70, class = "warning" }, { value = 100, class = "success" } },
}

T["bullet: horizontal and vertical, bands, targets"] = function()
  golden(BULLET, kpis(), "kpis", { ["range:nth-child(3)"] = { color = "#888888" } })
  golden(BULLET, kpis(), "kpis", chart("vertical"))
end

T["bullet: delta_reference, a column or a number"] = function()
  local show = vim.tbl_extend("force", BULLET, { delta_reference = "t" })
  golden(show, kpis(), "delta")
  golden(show, kpis(), "delta", { chart = { renderer = "vertical" } })
  local B = helpers.roles_module("dbdash.render.charts.bullet.common", "bullet")
  local items = B.items(
    kpis(),
    vim.tbl_extend("force", BULLET, { delta_reference = 100, delta_colors = "inverted" })
  )
  eq(B.delta(items[1], {}), { text = "↓ 8.0%", class = "up" })
  eq(B.delta(items[3], { delta_mode = "absolute" }).text, "↑ 4")
  eq(B.delta(B.items(kpis(), BULLET)[1], BULLET), nil)
end

T["bullet: range, bands, levels per row"] = function()
  local B = helpers.roles_module("dbdash.render.charts.bullet.common", "bullet")
  local items = B.items(kpis(), BULLET)
  eq({ #items, items[3].target }, { 3, 90 })
  eq({ B.range(BULLET, items) }, { 0, 120 })
  eq({ B.range({}, items) }, { 0, 104 })
  eq(
    { B.band_of(50, { 60, 90 }), B.band_of(75, { 60, 90 }), B.band_of(95, { 60, 90 }) },
    { 1, 2, nil }
  )
  local t = assert(require("dbdash.render.registry").type("bullet", realm()))
  local levels = assert(t.levels)(kpis(), helpers.roles(BULLET))
  eq({ levels.Revenue.level, levels.Profit.level, levels.Orders.level }, { 1, 0, 2 })
  local text = text_of(render.render(kpis(), BULLET, { width = 56, height = 8 }))
  eq({ text:find("┃", 1, true) ~= nil, text:find("104 %", 1, true) ~= nil }, { true, true })
end

local function hourly_states()
  local rows = {}
  local st = {
    api = { "up", "up", "up", "down", "up", "up", "up", "up" },
    db = { "up", "up", "slow", "slow", "up", "up", "up", "down" },
  }
  for _, k in ipairs({ "api", "db" }) do
    for h = 1, 8 do
      rows[#rows + 1] = { ("2026-11-29 %02d:00"):format(8 + h), k, st[k][h] }
    end
  end
  return require("dbdash.db.resultset").new({
    { name = "ts", type = "string" },
    { name = "svc", type = "string" },
    { name = "state", type = "string" },
  }, rows)
end

local STATUS = {
  type = "status",
  title = "Health",
  x_column = "ts",
  series_column = "svc",
  value_column = "state",
}

T["status: a cell per time, values, row height, the latest that fit"] = function()
  in_zone(0, function()
    golden(STATUS, hourly_states(), "hours", { ["series.down"] = { color = "#ff0000" } })
    golden(STATUS, hourly_states(), "rows", { row = { height = 2 }, value = { display = "none" } })
    local narrow = text_of(render.render(hourly_states(), STATUS, { width = 30, height = 8 }))
    eq(narrow:find("09:00", 1, true) ~= nil and narrow:find("16:00", 1, true) == nil, true)
    -- 8 hours east: the labels are the machine's
    in_zone(8 * 3600, function()
      eq(text_of(render.render(hourly_states(), STATUS, SIZE)):find("17:00", 1, true) ~= nil, true)
    end)
  end)
end

T["status: chart { --cell-width }"] = function()
  in_zone(0, function()
    golden(STATUS, hourly_states(), "cell_width", { chart = { ["--cell-width"] = 0.5 } })
    local full = render.render(
      hourly_states(),
      STATUS,
      { width = 60, height = 10, style = { chart = { ["--cell-width"] = 1 } } }
    )
    eq(full.lines[2]:find("█ █", 1, true), nil) -- no gap between cells
  end)
end

T["status: states by threshold; timeline and status share lib/states"] = function()
  local S = helpers.roles_module("dbdash.render.charts.lib.states", "status")
  local rs = require("dbdash.db.resultset").new({
    { name = "t", type = "integer" },
    { name = "k", type = "string" },
    { name = "v", type = "integer" },
  }, { { 60, "a", 95 }, { 0, "a", 5 } })
  local things, states, lo, hi = S.things(rs, {
    x_column = "t",
    series_column = "k",
    value_column = "v",
    thresholds = { { value = 90, class = "danger" } },
  })
  eq({ states, lo, hi, things[1].points[1].state }, { { "danger", "5" }, 0, 60, "5" }) -- time order
  eq(
    text_of(
      render.render(
        rs,
        { type = "status", x_column = "t", series_column = "k", value_column = "v" },
        SIZE
      )
    ):find("95", 1, true) ~= nil,
    true
  )
end

local function tables()
  return require("dbdash.db.resultset").new({
    { name = "tbl", type = "string" },
    { name = "mb", type = "number" },
    { name = "schema", type = "string" },
  }, {
    { "orders", 420, "sales" },
    { "events", 380, "logs" },
    { "users", 120, "core" },
    { "items", 210, "sales" },
    { "audit", 160, "logs" },
    { "sessions", 90, "core" },
    { "refunds", 40, "sales" },
    { "tags", 25, "core" },
    { "empty", 0, "core" },
  })
end

local TREEMAP = { type = "treemap", title = "Tables", label_column = "tbl", value_column = "mb" }

T["treemap: squarified, grouped, values in rectangles"] = function()
  golden(TREEMAP, tables(), "tables")
  golden(
    vim.tbl_extend("force", TREEMAP, { group_column = "schema", format = "{:,} MB" }),
    tables(),
    "schemas",
    {
      ["series:nth-child(1)"] = { color = "#5470c6" },
    }
  )
end

T["treemap: the layout covers the area, near square; items and groups"] = function()
  local Tm = helpers.roles_module("dbdash.render.charts.treemap.squarified", "treemap")
  local rects = Tm.layout({ 6, 6, 4, 3, 2, 2, 1 }, 0, 0, 6, 4) -- Bruls et al.'s example
  local area = 0
  for i, r in ipairs(rects) do
    area = area + r.w * r.h
    eq(math.abs(r.w * r.h - ({ 6, 6, 4, 3, 2, 2, 1 })[i]) < 1e-9, true)
  end
  eq(math.abs(area - 24) < 1e-9, true)
  local root = Tm.tree(tables(), vim.tbl_extend("force", TREEMAP, { group_column = "schema" }))
  local groups, leaves = {}, 0
  for i, g in ipairs(root.children) do
    groups[i] = g.name
    leaves = leaves + #g.children
  end
  -- the groups the largest first, their rows inside; 0 left out
  eq(
    { leaves, root.children[1].children[1].name, groups },
    { 8, "orders", { "sales", "logs", "core" } }
  )
  local text = text_of(render.render(tables(), TREEMAP, { width = 56, height = 10 }))
  eq(text:find("orders 420", 1, true) ~= nil, true)
end

local function disk()
  return require("dbdash.db.resultset").new(
    { { name = "path", type = "string" }, { name = "mb", type = "number" } },
    {
      { "home/ann/photos", 400 },
      { "home/ann/docs", 120 },
      { "home/bob/music", 300 },
      { "var/log", 150 },
      { "var/cache", 60 },
      { "etc", 8 },
    }
  )
end

T["treemap: a tree (path_column), group-label, max_depth, tilings"] = function()
  local show = { type = "treemap", path_column = "path", separator = "/", value_column = "mb" }
  golden(show, disk(), "tree", { ["group-label"] = { display = "block" } })
  golden(vim.tbl_extend("force", show, { max_depth = 1 }), disk(), "max_depth")
  for _, tiling in ipairs({ "binary", "slice", "dice", "slice-dice" }) do
    golden(show, disk(), "tiling_" .. tiling, { chart = { ["--tiling"] = tiling } })
  end
  local Tm = helpers.roles_module("dbdash.render.charts.treemap.squarified", "treemap")
  for _, tiling in ipairs({ "squarify", "binary", "slice", "dice", "slice-dice" }) do
    local area = 0
    for _, r in pairs(Tm.tile(tiling, { 5, 3, 2 }, 0, 0, 10, 4, 0)) do
      area = area + r.w * r.h
    end
    eq({ tiling, math.abs(area - 40) < 1e-9 }, { tiling, true })
  end
end

T["treemap, lib/tree: branch_values total, colors by value, min_visible"] = function()
  local rs = require("dbdash.db.resultset").new({
    { name = "id", type = "string" },
    { name = "parent", type = "string" },
    { name = "v", type = "number" },
  }, { { "all", "", 100 }, { "a", "all", 60 }, { "b", "all", 30 }, { "a1", "a", 20 } })
  local Tr = helpers.roles_module("dbdash.render.charts.lib.tree", "tree")
  local total = Tr.build(
    rs,
    { id_column = "id", parent_column = "parent", value_column = "v", branch_values = "total" }
  )
  local all = total.children[1]
  eq({ all.value, all.children[1].value, all.children[1].self }, { 100, 60, 40 })
  local rem = Tr.build(rs, { id_column = "id", parent_column = "parent", value_column = "v" })
  eq(rem.children[1].value, 210)
  local show = { type = "treemap", path_column = "path", separator = "/", value_column = "mb" }
  golden(show, disk(), "color_scheme", { chart = { ["--color-scheme"] = "blues" } })
  local o = render.render(disk(), vim.tbl_extend("force", show, { min_visible = 100 }), SIZE)
  eq(text_of(o):find("cache", 1, true), nil) -- 60 < 100: left blank (not in the legend)
  eq(text_of(render.render(disk(), show, SIZE)):find("cache", 1, true) ~= nil, true)
end

local function cars()
  return require("dbdash.db.resultset").new({
    { name = "m", type = "string" },
    { name = "a", type = "number" },
    { name = "b", type = "number" },
  }, {
    { "speed", 80, 60 },
    { "power", 70, 90 },
    { "range", 50, 75 },
    { "comfort", 90, 40 },
    { "price", 60, 85 },
  })
end

local RADAR =
  { type = "radar", title = "Cars", label_column = "m", y_columns = { "a", "b" }, max = 100 }

T["radar: polygons on spokes, fill, rings off"] = function()
  golden(RADAR, cars(), "cars")
  golden(vim.tbl_extend("force", RADAR, { y_columns = { "a" } }), cars(), "filled", {
    series = { ["--fill"] = true },
    ring = { display = "none" },
  })
end

T["radar: --grid-shape, --rings, point, ring { --fill }"] = function()
  golden(RADAR, cars(), "circle_rings", {
    chart = { ["--grid-shape"] = "circle", ["--rings"] = 4 },
    point = { display = "block" },
  })
  golden(RADAR, cars(), "bands", { ring = { ["--fill"] = true }, chart = { ["--rings"] = 3 } })
  local o = render.render(
    cars(),
    RADAR,
    { width = 60, height = 14, style = { point = { display = "block", content = "◆" } } }
  )
  eq(text_of(o):find("◆", 1, true) ~= nil, true)
end

T["radar: axes_range and max_column, a range per measure"] = function()
  local Rd = helpers.roles_module("dbdash.render.charts.radar.canvas", "radar")
  local measures = Rd.data(cars(), RADAR)
  local r = Rd.ranges(cars(), {
    label_column = "m",
    axes_range = { { label = "price", min = 50, max = 90 }, { label = "speed", max = 200 } },
  }, measures, 100)
  eq({ r[1], r[2], r[5] }, { { 0, 200 }, { 0, 100 }, { 50, 90 } })
  golden(
    vim.tbl_extend("force", RADAR, {
      axes_range = { { label = "price", min = 50, max = 90 }, { label = "speed", max = 200 } },
    }),
    cars(),
    "axes_range"
  )
  local rs = cars()
  table.insert(rs.columns, { name = "top", type = "number" })
  for i, row in ipairs(rs.rows) do
    row[4] = ({ 100, 100, 80, 100, 120 })[i]
  end
  eq(Rd.ranges(rs, { label_column = "m", max_column = "top" }, measures, 100)[3], { 0, 80 })
end

T["radar: wide and long data, too few measures"] = function()
  local Rd = helpers.roles_module("dbdash.render.charts.radar.canvas", "radar")
  local measures, series = Rd.data(cars(), RADAR)
  eq({ measures[1], #measures, series[2].label, series[2].values[2] }, { "speed", 5, "b", 90 })
  local long = require("dbdash.db.resultset").new({
    { name = "m", type = "string" },
    { name = "car", type = "string" },
    { name = "v", type = "number" },
  }, { { "speed", "x", 1 }, { "power", "x", 2 }, { "speed", "y", 3 }, { "range", "y", 4 } })
  measures, series = Rd.data(long, { label_column = "m", y_column = "v", series_column = "car" })
  eq({ measures, series[2].values }, { { "speed", "power", "range" }, { 3, nil, 4 } })
  local two = require("dbdash.db.resultset").new(
    { { name = "m", type = "string" }, { name = "a", type = "number" } },
    { { "x", 1 }, { "y", 2 } }
  )
  eq(
    text_of(render.render(two, { type = "radar", label_column = "m", y_columns = { "a" } }, SIZE)):find(
      "three measures",
      1,
      true
    ) ~= nil,
    true
  )
end

local function latencies()
  local r = {}
  for i = 1, 60 do
    r[#r + 1] = { "api", 60 + (i * 13) % 50 + ((i % 7 == 0) and 40 or 0) }
    r[#r + 1] = { "web", 90 + ((i * 17) % 30) * ((i % 3 == 0) and 2 or 1) }
  end
  return require("dbdash.db.resultset").new(
    { { name = "service", type = "string" }, { name = "ms", type = "integer" } },
    r
  )
end

local VIOLIN =
  { type = "violin", title = "Latency", category_column = "service", value_column = "ms" }

T["violin: side, split_column, points"] = function()
  golden(vim.tbl_extend("force", VIOLIN, { side = "positive" }), latencies(), "side")
  golden(
    vim.tbl_extend("force", VIOLIN, { side = "negative" }),
    latencies(),
    "side",
    chart("horizontal")
  )
  golden(VIOLIN, latencies(), "points", { point = { display = "block" } })
  local rs = latencies()
  table.insert(rs.columns, { name = "region", type = "string" })
  for k, row in ipairs(rs.rows) do
    row[3] = math.floor((k - 1) / 2) % 2 == 0 and "us" or "eu" -- each service's in turn
  end
  golden(vim.tbl_extend("force", VIOLIN, { split_column = "region" }), rs, "split")
  local V = helpers.roles_module("dbdash.render.charts.violin.common", "violin")
  local names, split =
    V.split(rs, vim.tbl_extend("force", VIOLIN, { split_column = "region" }), { "api", "web" })
  eq(names, { "us", "eu" })
  local pairs_ = assert(split)
  eq(#pairs_[1][1] + #pairs_[1][2] + #pairs_[2][1] + #pairs_[2][2], #rs.rows)
end

T["violin: vertical and horizontal, the box"] = function()
  golden(VIOLIN, latencies(), "services")
  golden(
    VIOLIN,
    latencies(),
    "services",
    { chart = { renderer = "horizontal" }, box = { display = "block" } }
  )
end

T["violin: a ridgeline, lower hills over the ones above"] = function()
  golden(VIOLIN, latencies(), "services", chart("ridgeline"))
  local out = render.render(
    latencies(),
    VIOLIN,
    vim.tbl_extend("force", SIZE, { style = chart("ridgeline") })
  )
  local text = text_of(out)
  eq(text:find("api", 1, true) ~= nil and text:find("web", 1, true) ~= nil, true)
end

T["violin: scale_mode, span_mode, mean"] = function()
  local V = helpers.roles_module("dbdash.render.charts.violin.common", "violin")
  local B = helpers.roles_module("dbdash.render.charts.boxplot.boxdraw", "boxplot")
  local values = { { 1, 2, 3, 4 }, { 1, 2, 3, 4, 5, 6, 7, 8 } }
  local stats = { B.stats(vim.deepcopy(values[1])), B.stats(vim.deepcopy(values[2])) }
  local function peak(d)
    local m = 0
    for k = 0, #d do
      m = math.max(m, d[k])
    end
    return m
  end
  local w = V.densities(values, stats, {}, 0, 9, 90)
  eq({ math.floor(peak(w[1]) * 100 + 0.5), math.floor(peak(w[2]) * 100 + 0.5) }, { 100, 100 })
  local c = V.densities(values, stats, { scale_mode = "count" }, 0, 9, 90)
  eq({ math.floor(peak(c[1]) * 100 + 0.5), math.floor(peak(c[2]) * 100 + 0.5) }, { 50, 100 })
  local hard, soft = V.spans(values, stats, {}), V.spans(values, stats, { span_mode = "soft" })
  eq({ hard[1][1], hard[1][2] }, { 1, 4 })
  eq(soft[1][1] < 1 and soft[1][2] > 4, true)
  local _, _, lo, hi = V.data(latencies(), vim.tbl_extend("force", VIOLIN, { span_mode = "soft" }))
  local _, _, hlo, hhi = V.data(latencies(), VIOLIN)
  eq(lo < hlo and hi > hhi, true) -- the axis covers the tails
  golden(VIOLIN, latencies(), "mean", { mean = { display = "block", color = "#ff0000" } })
end

T["violin: bandwidth, density"] = function()
  local V = helpers.roles_module("dbdash.render.charts.violin.common", "violin")
  local values = { 1, 2, 3, 4, 5, 6, 7, 8, 9, 10 }
  local st = helpers
    .roles_module("dbdash.render.charts.boxplot.boxdraw", "boxplot")
    .stats(vim.deepcopy(values))
  local h = V.bandwidth(values, {}, st)
  eq(h > 0 and h < 3, true)
  eq(V.bandwidth(values, { bandwidth = 0.5 }, st), 0.5)
  -- the density integrates to about 1
  local sum = 0
  for k = -100, 200 do
    sum = sum + V.density(values, h, k / 10) * 0.1
  end
  eq(math.abs(sum - 1) < 0.02, true)
  -- the same values: a bandwidth all the same
  eq(
    V.bandwidth({ 5, 5, 5 }, {}, require("dbdash.render.charts.boxplot.boxdraw").stats({ 5, 5, 5 }))
      > 0,
    true
  )
end

local function stacks()
  return require("dbdash.db.resultset").new(
    { { name = "stack", type = "string" }, { name = "ms", type = "number" } },
    {
      { "main;query;parse", 30 },
      { "main;query;plan", 20 },
      { "main;query;exec;scan", 35 },
      { "main;query;exec;sort", 15 },
      { "main;write;fsync", 25 },
      { "main;write", 5 },
      { "main", 10 },
    }
  )
end

local FLAME = { type = "flame", title = "CPU", path_column = "stack", value_column = "ms" }

T["flame: --color-by self | value, the table renderer"] = function()
  golden(
    FLAME,
    stacks(),
    "color_by_self",
    { chart = { ["--color-by"] = "self", ["--color-scheme"] = "reds" } }
  )
  golden(FLAME, stacks(), "functions", chart("table"))
  local Fl = helpers.roles_module("dbdash.render.charts.flame.common", "flame")
  local rs = require("dbdash.db.resultset").new(
    { { name = "stack", type = "string" }, { name = "ms", type = "number" } },
    { { "main;f;f;g", 10 }, { "main;f", 5 }, { "main;g", 3 } }
  )
  local rows = Fl.functions(
    helpers.roles_module("dbdash.render.charts.lib.tree", "tree").build(rs, FLAME, "all")
  )
  local by = {}
  for _, r in ipairs(rows) do
    by[r.name] = { r.self, r.total }
  end
  -- f inside f counts once in its total; g's frames add up
  eq(by, { main = { 0, 18 }, f = { 5, 15 }, g = { 13, 13 } })
  eq(rows[1].name, "g") -- the most self first
end

T["flame: folded stacks, flame and icicle, a name's color"] = function()
  golden(FLAME, stacks(), "stacks")
  golden(
    FLAME,
    stacks(),
    "stacks",
    { chart = { renderer = "icicle" }, ["frame.exec"] = { color = "#ff0000" } }
  )
end

T["tree: paths and parents, values, layout, errors"] = function()
  local Tr = helpers.roles_module("dbdash.render.charts.lib.tree", "tree")
  local root = Tr.build(stacks(), FLAME)
  local main = root.children[1]
  eq({ root.value, main.name, main.value, main.self, #main.children }, { 140, "main", 140, 10, 2 })
  Tr.layout(root)
  local query = main.children[1]
  eq({ query.from, query.to }, { 0, 100 / 140 })
  -- an adjacency list: the same tree
  local rs = require("dbdash.db.resultset").new({
    { name = "id", type = "integer" },
    { name = "parent", type = "integer" },
    { name = "name", type = "string" },
    { name = "n", type = "integer" },
  }, { { 1, vim.NIL, "ceo", 1 }, { 2, 1, "cto", 1 }, { 3, 2, "dev", 5 }, { 4, 1, "cfo", 2 } })
  local org = Tr.build(
    rs,
    { id_column = "id", parent_column = "parent", label_column = "name", value_column = "n" }
  )
  local _, deepest = Tr.nodes(org)
  eq({ org.value, org.children[1].name, org.children[1].value, deepest }, { 9, "ceo", 9, 3 })
  -- a missing parent and a cycle are render errors naming the row
  local bad = require("dbdash.db.resultset").new(
    { { name = "id", type = "integer" }, { name = "parent", type = "integer" } },
    { { 1, 9 } }
  )
  local ok, err = pcall(Tr.build, bad, { id_column = "id", parent_column = "parent" })
  eq({ ok, tostring(err):find("row 1: parent", 1, true) ~= nil }, { false, true })
  local loop = require("dbdash.db.resultset").new(
    { { name = "id", type = "integer" }, { name = "parent", type = "integer" } },
    { { 1, 2 }, { 2, 1 } }
  )
  ok, err = pcall(Tr.build, loop, { id_column = "id", parent_column = "parent" })
  eq({ ok, tostring(err):find("its own ancestor", 1, true) ~= nil }, { false, true })
end

local function places()
  return require("dbdash.db.resultset").new(
    { { name = "path", type = "string" }, { name = "n", type = "number" } },
    {
      { "Europe/France/Paris", 20 },
      { "Europe/France/Lyon", 8 },
      { "Europe/Germany", 25 },
      { "Asia/Japan/Tokyo", 30 },
      { "Asia/China", 35 },
      { "Americas/USA", 40 },
      { "Americas/Brazil", 15 },
    }
  )
end

local SUNBURST =
  { type = "sunburst", title = "Users", path_column = "path", value_column = "n", separator = "/" }

T["sunburst, treemap, flame: sort, max_depth, --start-angle"] = function()
  local Tree = helpers.roles_module("dbdash.render.charts.lib.tree", "tree")
  local root = Tree.build(places(), SUNBURST)
  Tree.order(root, { sort = "asc" })
  eq(root.children[1].value <= root.children[#root.children].value, true)
  local kept = Tree.build(places(), SUNBURST)
  Tree.order(kept, { sort = "none" }) -- the rows' order
  eq(kept.children[1].name, Tree.build(places(), SUNBURST).children[1].name)
  golden(
    vim.tbl_extend("force", SUNBURST, { max_depth = 1, sort = "asc" }),
    places(),
    "depth1_asc",
    {
      chart = { ["--start-angle"] = 90, ["--direction"] = "counterclockwise" },
    }
  )
  golden(vim.tbl_extend("force", TREEMAP, { sort = "asc" }), tables(), "asc")
  local deep = render.render(
    stacks(),
    vim.tbl_extend("force", FLAME, { max_depth = 1 }),
    { width = 60, height = 10 }
  )
  eq(#deep.lines, 2) -- all, and the first level
end

T["sunburst: rings by depth, branches' colors, a hole"] = function()
  golden(SUNBURST, places(), "places")
  golden(
    SUNBURST,
    places(),
    "hole",
    { chart = { ["--hole"] = 0.3 }, legend = { ["--position"] = "bottom" } }
  )
  local text = text_of(render.render(places(), SUNBURST, { width = 60, height = 12 }))
  -- the branches by value: Asia 65, Americas 55, Europe 53
  eq({
    text:find("Asia", 1, true) < text:find("Americas", 1, true),
    text:find("Europe", 1, true) ~= nil,
  }, { true, true })
end

local function hosts()
  local rows = {}
  for i = 1, 12 do
    rows[#rows + 1] = {
      ("h%d"):format(i),
      (i * 37) % 100 / 100,
      (i * 53) % 100 / 100,
      i == 5 and vim.NIL or (i * 29) % 100 / 100,
      (i * 61) % 100 / 100,
      i % 3 == 0 and "db" or "web",
    }
  end
  return require("dbdash.db.resultset").new({
    { name = "host", type = "string" },
    { name = "cpu", type = "number" },
    { name = "mem", type = "number" },
    { name = "disk", type = "number" },
    { name = "net", type = "number" },
    { name = "role", type = "string" },
  }, rows)
end

local PARALLEL = {
  type = "parallel",
  title = "Hosts",
  y_columns = { "cpu", "mem", "disk", "net" },
  color_column = "role",
  axes = { y_axis = { format = "{:.0%}" } },
}

T["parallel: an axis per measure, a line per row, groups"] = function()
  golden(PARALLEL, hosts(), "hosts")
  golden(
    vim.tbl_extend("force", PARALLEL, { color_column = vim.NIL }),
    hosts(),
    "plain",
    { axis = { display = "none" } }
  )
end

T["parallel: category axes, axes_range with reverse, color_by_column"] = function()
  local show = {
    type = "parallel",
    y_columns = { "role", "cpu", "mem" },
    axes_range = { { label = "cpu", min = 0, max = 1, reverse = true } },
    color_by_column = "net",
  }
  golden(show, hosts(), "categories")
  local P = helpers.roles_module("dbdash.render.charts.parallel.canvas", "parallel")
  local axes, lines = P.data(hosts(), show)
  eq({ axes[1].categories, axes[1].lo, axes[1].hi }, { { "web", "db" }, 1, 2 })
  eq({ axes[2].lo, axes[2].hi, axes[2].reverse }, { 0, 1, true })
  eq({ lines[3].values[1], lines[1].values[1] }, { 2, 1 }) -- db, web
  local text = text_of(render.render(hosts(), show, SIZE))
  eq(text:find("web", 1, true) ~= nil and text:find("db", 1, true) ~= nil, true)
end

T["parallel: axes' ranges, groups, too few measures"] = function()
  local Pc = helpers.roles_module("dbdash.render.charts.parallel.canvas", "parallel")
  local axes, lines, groups = Pc.data(hosts(), PARALLEL)
  eq({ #axes, axes[1].label, #lines, groups }, { 4, "cpu", 12, { "web", "db" } })
  eq({ axes[1].lo, axes[1].hi }, { 0.07, 0.96 })
  eq(lines[5].values[3], nil) -- a missing value breaks the line
  local text = text_of(render.render(hosts(), { type = "parallel", y_columns = { "cpu" } }, SIZE))
  eq(text:find("two dimensions", 1, true) ~= nil, true)
end

local function funnel_links()
  return require("dbdash.db.resultset").new({
    { name = "a", type = "string" },
    { name = "b", type = "string" },
    { name = "n", type = "number" },
  }, {
    { "visits", "signup", 50 },
    { "visits", "trial", 30 },
    { "visits", "bounce", 20 },
    { "signup", "paid", 35 },
    { "signup", "churn", 15 },
    { "trial", "paid", 10 },
    { "trial", "churn", 20 },
    { "visits", "signup", 0 },
  })
end

local SANKEY = {
  type = "sankey",
  title = "Funnel",
  source_column = "a",
  target_column = "b",
  value_column = "n",
}

T["sankey: nodes in columns, bands as wide as the flows"] = function()
  golden(SANKEY, funnel_links(), "funnel", { chart = { ["--node-align"] = "left" } })
  golden(
    SANKEY,
    funnel_links(),
    "funnel",
    { chart = { canvas = "block", ["--node-align"] = "left" } }
  )
end

T["sankey: --node-align, the vertical renderer"] = function()
  local S = helpers.roles_module("dbdash.render.charts.sankey.canvas", "sankey")
  local nodes =
    helpers.roles_module("dbdash.render.charts.lib.links", "sankey").build(funnel_links(), SANKEY)
  local function cols(align)
    local col = S.columns(nodes, align)
    local out = {}
    for _, n in ipairs(nodes) do
      out[n.name] = col[n]
    end
    return out
  end
  eq(cols("left").bounce, 1)
  eq(cols("justify").bounce, 2) -- a sink in the last column
  eq({ cols("right").visits, cols("right").bounce }, { 0, 2 })
  golden(SANKEY, funnel_links(), "justify")
  golden(SANKEY, funnel_links(), "vertical", { chart = { renderer = "vertical" } })
end

T["sankey: --link-color target, link-value"] = function()
  local style = { chart = { ["--link-color"] = "target" }, ["link-value"] = { display = "block" } }
  golden(SANKEY, funnel_links(), "link_color_values", style)
  local by_source = render.render(funnel_links(), SANKEY, SIZE)
  local by_target =
    render.render(funnel_links(), SANKEY, vim.tbl_extend("force", SIZE, { style = style }))
  local function groups(o)
    return table.concat(
      vim.tbl_map(function(h)
        return h.group
      end, o.hl),
      ","
    )
  end
  eq(groups(by_source) ~= groups(by_target), true)
  eq(text_of(by_target):find("35", 1, true) ~= nil, true) -- signup → paid's value
end

T["links: nodes, pairs adding up; a sankey's cycle is an error"] = function()
  local L = helpers.roles_module("dbdash.render.charts.lib.links", "sankey")
  local nodes, links = L.build(funnel_links(), SANKEY)
  eq({ #nodes, #links, nodes[1].name, nodes[1].out, nodes[2].into }, { 6, 7, "visits", 100, 50 })
  local twice = require("dbdash.db.resultset").new(
    { { name = "a", type = "string" }, { name = "b", type = "string" } },
    { { "x", "y" }, { "x", "y" }, { "y", "x" } }
  )
  local _, pairs_of = L.build(twice, { source_column = "a", target_column = "b" })
  eq({ #pairs_of, pairs_of[1].value }, { 2, 2 })
  local text = text_of(
    render.render(twice, { type = "sankey", source_column = "a", target_column = "b" }, SIZE)
  )
  eq(text:find("go round: x -> y -> x", 1, true) ~= nil, true)
end

local function services_graph()
  return require("dbdash.db.resultset").new(
    { { name = "a", type = "string" }, { name = "b", type = "string" } },
    {
      { "web", "api" },
      { "api", "auth" },
      { "api", "orders" },
      { "orders", "postgres" },
      { "auth", "postgres" },
      { "api", "cache" },
      { "orders", "queue" },
      { "queue", "worker" },
      { "worker", "postgres" },
    }
  )
end

local GRAPH = { type = "graph", title = "Services", source_column = "a", target_column = "b" }

T["graph: force and circle layouts"] = function()
  golden(GRAPH, services_graph(), "services")
  golden(
    GRAPH,
    services_graph(),
    "services",
    { chart = { renderer = "circle" }, ["series.postgres"] = { color = "#336791" } }
  )
end

T["graph: layered, size_column, edge-label"] = function()
  local Lay = helpers.roles_module("dbdash.render.charts.graph.layered", "graph")
  local nodes =
    helpers.roles_module("dbdash.render.charts.lib.links", "sankey").build(services_graph(), GRAPH)
  local layer, last = Lay.layers(nodes)
  local of = {}
  for _, n in ipairs(nodes) do
    of[n.name] = layer[n]
  end
  eq({ of.web, of.api, of.orders, of.queue, of.worker, of.postgres, last }, { 0, 1, 2, 3, 4, 5, 5 })
  -- a cycle: its link back is left out
  local cyc = require("dbdash.db.resultset").new(
    { { name = "a", type = "string" }, { name = "b", type = "string" } },
    { { "a", "b" }, { "b", "c" }, { "c", "a" } }
  )
  local cn = helpers.roles_module("dbdash.render.charts.lib.links", "sankey").build(cyc, GRAPH)
  local cl, clast = Lay.layers(cn)
  eq({ cl[cn[1]], cl[cn[2]], cl[cn[3]], clast }, { 0, 1, 2, 2 })
  golden(GRAPH, services_graph(), "layered", { chart = { renderer = "layered" } })
  local weighted = require("dbdash.db.resultset").new({
    { name = "a", type = "string" },
    { name = "b", type = "string" },
    { name = "n", type = "number" },
    { name = "load", type = "number" },
  }, { { "web", "api", 120, 10 }, { "api", "db", 45, 80 } })
  local show = vim.tbl_extend("force", GRAPH, { value_column = "n", size_column = "load" })
  local o = render.render(weighted, show, {
    width = 60,
    height = 12,
    style = { ["edge-label"] = { display = "block" }, chart = { renderer = "layered" } },
  })
  local text = text_of(o)
  eq({ text:find("120", 1, true) ~= nil, text:find("45", 1, true) ~= nil }, { true, true })
end

T["graph: group_column, edge { --arrow }"] = function()
  local rs = services_graph()
  table.insert(rs.columns, { name = "tier", type = "string" })
  local tier =
    { web = "front", api = "back", orders = "back", auth = "back", queue = "data", worker = "back" }
  for _, row in ipairs(rs.rows) do
    row[3] = tier[row[1]]
  end
  local show = vim.tbl_extend("force", GRAPH, { group_column = "tier" })
  golden(show, rs, "groups_arrows", { edge = { ["--arrow"] = true } })
  local Gr = helpers.roles_module("dbdash.render.charts.graph.common", "graph")
  local C = helpers.roles_module("dbdash.render.charts.lib.common", "line")
  local nodes = helpers.roles_module("dbdash.render.charts.lib.links", "sankey").build(rs, show)
  local group_of, groups = Gr.groups(rs, show, nodes)
  eq(groups, { "front", "back", "other", "data" })
  eq({ assert(group_of).postgres, assert(group_of).queue }, { "other", "data" })
  eq(
    { C.arrow(1, 0), C.arrow(0, 1), C.arrow(-1, -1), C.arrow(1, -1) },
    { "→", "↑", "↙", "↘" }
  )
  local text = text_of(
    render.render(
      rs,
      show,
      vim.tbl_extend("force", SIZE, { style = { edge = { ["--arrow"] = true } } })
    )
  )
  eq(text:find("■ front", 1, true) ~= nil, true)
end

T["graph: the force layout is the same each time, in 0..1, linked nodes nearer"] = function()
  local Fo = helpers.roles_module("dbdash.render.charts.graph.force", "graph")
  local L = helpers.roles_module("dbdash.render.charts.lib.links", "sankey")
  local function positions()
    local nodes, links = L.build(services_graph(), GRAPH)
    Fo.layout(nodes, links, 2)
    return vim.tbl_map(function(n)
      return { n.name, n.x, n.y }
    end, nodes)
  end
  local a, b = positions(), positions()
  eq(a, b)
  for _, p in ipairs(a) do
    eq(p[2] >= 0 and p[2] <= 1 and p[3] >= 0 and p[3] <= 1, true)
  end
  local nodes, links = L.build(services_graph(), GRAPH)
  Fo.layout(nodes, links, 2)
  local function dist(x, y)
    return math.sqrt((x.x - y.x) ^ 2 + (x.y - y.y) ^ 2)
  end
  local by = {}
  for _, n in ipairs(nodes) do
    by[n.name] = n
  end
  eq(dist(by.queue, by.worker) < dist(by.web, by.worker), true)
end

local function stat_rs(v, typ)
  return require("dbdash.db.resultset").new(
    { { name = "label", type = "string" }, { name = "users", type = typ or "integer" } },
    v == nil and {} or { { "all", v } }
  )
end

local function stat(case, show, rs, opts, style)
  local out = render.render(
    rs,
    vim.tbl_extend("force", { type = "stat" }, show),
    vim.tbl_extend("force", SIZE, opts or {}, { style = style })
  )
  helpers.golden("stat/big/" .. case, out)
  return out
end

T["stat: big digits, change and sparkline"] = function()
  stat("up", { title = "Active users" }, stat_rs(1047), { history = { 880, 950, 900, 1000, 1047 } })
end

T["stat: decrease, first refresh, unchanged"] = function()
  stat("down", { title = "Errors" }, stat_rs(80), { history = { 100, 80 } })
  stat("first", { title = "Errors" }, stat_rs(80), { history = { 80 } })
  stat("same", { title = "Errors" }, stat_rs(80), { history = { 80, 80 } })
end

T["stat: format, unit, value_column, options off"] = function()
  stat(
    "format_unit",
    { value_column = "users", format = "{:,.1f}", unit = "ms" },
    stat_rs(1234.56, "number"),
    nil,
    {
      delta = { display = "none" },
      sparkline = { display = "none" },
    }
  )
end

T["stat: unit, decimals, no_value; value_columns entries over the show's"] = function()
  stat("unit", { unit = "bytes", decimals = 1 }, stat_rs(1536))
  stat("no_value", { no_value = "no data" }, stat_rs(nil))
  local g = render.render(stat_rs(nil), { type = "gauge", no_value = "no data" }, SIZE)
  eq(g.lines[#g.lines]:find("no data", 1, true) ~= nil, true)
  local rs = require("dbdash.db.resultset").new(
    { { name = "rate", type = "number" }, { name = "lat", type = "number" } },
    { { 0.257, 1250 } }
  )
  stat("value_columns_units", {
    unit = "ms",
    value_columns = { { column = "rate", unit = "percentunit" }, "lat" },
  }, rs)
end

T["stat: mappings: a text for the value, a class on it"] = function()
  stat("mappings", {
    mappings = { { range = { 1000, vim.NIL }, text = "busy", class = "danger" } },
  }, stat_rs(1047))
end

T["stat: delta_reference, delta_colors, text_mode, --orientation"] = function()
  local rs = require("dbdash.db.resultset").new(
    { { name = "users", type = "integer" }, { name = "target", type = "integer" } },
    { { 1200, 1000 } }
  )
  local function out(show, style)
    local o =
      render.render(rs, vim.tbl_extend("force", { type = "stat", value_column = "users" }, show), {
        width = 60,
        height = 12,
        style = style,
      })
    return table.concat(o.lines, "\n"), o
  end
  eq(out({ delta_reference = "target" }):find("↑ 20.0%", 1, true) ~= nil, true)
  eq(
    out({ delta_reference = 1500, delta_mode = "absolute", unit = "users" }):find(
      "↓ 300 users",
      1,
      true
    ) ~= nil,
    true
  )
  local function delta_group(colors)
    local _, o = out({ delta_reference = "target", delta_colors = colors })
    for _, h in ipairs(o.hl) do
      if o.lines[h.row + 1]:sub(h.col_s + 1, h.col_s + 3) == "↑" then
        return h.group
      end
    end
  end
  eq(delta_group(nil), "DbDashStatUp")
  eq(delta_group("inverted"), "DbDashStatDown")
  eq(delta_group("same"), "DbDashMuted")
  local name = out({ text_mode = "value_and_name", label = "Active" })
  eq(vim.split(name, "\n")[1], "Active")
  eq(out({ text_mode = "none", label = "x" }):find("x", 1, true), nil)
  local two = { value_columns = { "users", "target" }, value_column = vim.NIL }
  stat("vertical", two, rs, nil, { chart = { ["--orientation"] = "vertical" } })
end

T["gauge: neutral, --segments, pointer, value_columns, sparkline"] = function()
  local one = { type = "gauge", min = -100, max = 100, neutral = 0 }
  golden(one, stat_rs(-40), "neutral")
  golden(one, stat_rs(-40), "neutral", chart("bar"))
  local seg = { chart = { ["--segments"] = 5 }, pointer = { display = "block" } }
  golden({ type = "gauge" }, stat_rs(62), "segments_pointer", seg)
  golden({ type = "gauge" }, stat_rs(62), "segments_pointer", {
    chart = { renderer = "bar", ["--segments"] = 5 },
    pointer = { display = "block" },
  })
  local rs = require("dbdash.db.resultset").new(
    { { name = "cpu", type = "integer" }, { name = "mem", type = "integer" } },
    { { 72, 35 } }
  )
  golden(
    { type = "gauge", value_columns = { "cpu", { column = "mem", label = "memory" } }, unit = "%" },
    rs,
    "value_columns"
  )
  local o = render.render(stat_rs(5), { type = "gauge" }, {
    width = 40,
    height = 12,
    history = { 1, 3, 2, 5 },
    style = { sparkline = { display = "block" } },
  })
  eq(table.concat(o.lines, "\n"):find("▁", 1, true) ~= nil, true)
  local G = helpers.roles_module("dbdash.render.charts.gauge.common", "gauge")
  eq({ G.filled({ neutral = 0 }, -40, -100, 100) }, { 0.3, 0.5 })
  eq({ G.filled({}, 50, 0, 100) }, { 0, 0.5 })
  eq(
    { G.in_gap(0.4, 5, 0.06), G.in_gap(0.5, 5, 0.06), G.in_gap(0, 5, 0.06) },
    { true, false, false }
  )
end

T["gauge: ticks, tick labels, threshold labels, --ticks"] = function()
  local show = {
    type = "gauge",
    thresholds = { { value = 70, class = "warning" }, { value = 90, class = "danger" } },
  }
  local style = {
    tick = { display = "block" },
    ["tick-label"] = { display = "block" },
    ["threshold-label"] = { display = "block" },
    chart = { ["--ticks"] = 4 },
  }
  golden(show, stat_rs(62), "ticks", style)
  golden(show, stat_rs(62), "ticks", {
    tick = { display = "block" },
    ["tick-label"] = { display = "block" },
    ["threshold-label"] = { display = "block" },
    chart = { renderer = "bar", ["--ticks"] = 4 },
  })
  local o = render.render(stat_rs(62), show, vim.tbl_extend("force", SIZE, { style = style }))
  local text = table.concat(o.lines, "\n")
  -- nice ticks (0, 50, 100), the thresholds' values (70, 90)
  eq({ text:find("50", 1, true) ~= nil, text:find("70", 1, true) ~= nil }, { true, true })
  local G = helpers.roles_module("dbdash.render.charts.gauge.common", "gauge")
  eq(
    G.mark_line({ { f = 0, label = "0" }, { f = 0.01, label = "1" }, { f = 1, label = "9" } }, 10),
    "0        9"
  )
end

T["numbers: format, else unit, else decimals; prefix, no_value; fallbacks"] = function()
  local N = require("dbdash.render.charts.lib.numbers")
  eq(N.text(1536, N.spec({ unit = "bytes" })), "1.50 KiB")
  eq({ N.parts(1250, N.spec({ unit = "ms", decimals = 2 })) }, { "1.25", " s" })
  eq(N.text(1234.6, N.spec({ format = "{:,.0f}", unit = "users" })), "1,235 users")
  eq(N.text(3.14159, N.spec({ decimals = 2, prefix = "~" })), "~3.14")
  eq(N.text(1234567, {}), "1.23M")
  eq(N.text(nil, {}), "–")
  eq(N.text(vim.NIL, N.spec({ no_value = "n/a", unit = "ms" })), "n/a")
  eq(N.text("up", N.spec({ unit = "ms" })), "up")
  -- each field of an entry, else its base's
  local spec = N.spec({ decimals = 0, format = vim.NIL }, N.spec({ unit = "s", decimals = 3 }))
  eq({ spec.unit, spec.decimals, spec.format }, { "s", 0, nil })
  eq({ N.custom(N.spec({})), N.custom(N.spec({ decimals = 1 })) }, { false, true })
  -- a y axis' spec falls back to the show's; an x axis has its own
  local axes = helpers.roles_module("dbdash.render.charts.lib.common", "line").axes({
    unit = "ms",
    axes = { y_axis = { decimals = 0 }, x_axis = {} },
  })
  eq({ axes.ynumber.unit, axes.ynumber.decimals, axes.xnumber.unit }, { "ms", 0, nil })
end

T["bar: an axis and values in the show's unit"] = function()
  golden({
    type = "bar",
    x_column = "department",
    y_columns = { "budget" },
    unit = "currencyUSD",
    decimals = 1,
  }, fx.departments(), "unit", { value = { display = "block" } })
end

T["stat: falls back to one line when narrow or not drawable"] = function()
  stat(
    "narrow",
    { title = "Active users", format = "{:,}" },
    stat_rs(1234567),
    { width = 20, history = { 1, 2 } }
  )
  stat("text", { value_column = "label" }, stat_rs(5))
end

T["stat: no rows, unknown column"] = function()
  stat("empty", {}, stat_rs(nil))
  stat("bad_column", { value_column = "nope" }, stat_rs(1))
end

T["stat: values for the history"] = function()
  local C = helpers.roles_module("dbdash.render.charts.stat.common", "stat")
  eq(C.track(stat_rs(5), {}), 5)
  eq(C.track(stat_rs("12.5", "decimal"), {}), 12.5)
  eq(C.track(stat_rs(5), { value_column = "label" }), nil)
  eq(C.delta({ 0, 5 }).text, "↑ 5")
  -- show.reduce is lib/reduce's: NULLs ignored, decimals' text read as numbers
  local rs = require("dbdash.db.resultset").new(
    { { name = "v", type = "decimal" } },
    { { "3" }, { vim.NIL }, { "1" }, { "2" } }
  )
  eq({ C.value(rs, { reduce = "median" }) }, { 2 })
  eq({ C.value(rs, { reduce = "count" }) }, { 3 })
  eq({ C.value(rs, { reduce = "countAll" }) }, { 4 })
  eq(select(2, C.value(rs, { reduce = "avg" })), "unknown reduce 'avg'")
  eq(C.sparkline({ 1, 2, 3, 4, 5, 6, 7, 8 }, 20), "▁▂▃▄▅▆▇█")
end

local function plan()
  return require("dbdash.db.resultset").new({
    { name = "id", type = "integer" },
    { name = "parent", type = "integer" },
    { name = "op", type = "string" },
    { name = "cost", type = "number" },
  }, {
    { 1, vim.NIL, "Hash Join", 10 },
    { 2, 1, "Seq Scan on orders", 120 },
    { 3, 1, "Hash", 5 },
    { 4, 3, "Seq Scan on users", 60 },
    { 5, 3, "Index Scan on items", 15 },
  })
end

local TREE = {
  type = "tree",
  id_column = "id",
  parent_column = "parent",
  label_column = "op",
  value_column = "cost",
}

T["tree: indent (default), value, bar, max_depth, leaf"] = function()
  golden(TREE, plan(), "plan", { value = { display = "block" }, bar = { display = "block" } })
  local o = render.render(plan(), vim.tbl_extend("force", TREE, { max_depth = 1 }), SIZE)
  eq(o.lines, { "● Hash Join", "├─ ● Seq Scan on orders", "└─ ● Hash ▸ 2" })
  local leaf = render.render(
    plan(),
    TREE,
    vim.tbl_extend("force", SIZE, { style = { leaf = { content = "○" } } })
  )
  eq({ leaf.lines[1], leaf.lines[2] }, { "● Hash Join", "├─ ○ Seq Scan on orders" })
  -- several roots: under "all"
  local two = require("dbdash.db.resultset").new(
    { { name = "p", type = "string" } },
    { { "a;b" }, { "c" } }
  )
  eq(
    render.render(two, { type = "tree", path_column = "p" }, SIZE).lines,
    { "● all", "├─ ● a", "│  └─ ● b", "└─ ● c" }
  )
end

T["tree: horizontal, vertical, radial; --orient, --edge, label { --position }, size_by_value, mark_lines"] = function()
  golden(TREE, plan(), "lr", { chart = { renderer = "horizontal" } })
  golden(
    TREE,
    plan(),
    "rl_polyline",
    { chart = { renderer = "horizontal", ["--orient"] = "rl", ["--edge"] = "polyline" } }
  )
  golden(
    vim.tbl_extend("force", TREE, { mark_lines = { { value = 1, label = "1" } } }),
    plan(),
    "tb",
    { chart = { renderer = "vertical" } }
  )
  golden(
    vim.tbl_extend("force", TREE, { size_by_value = true }),
    plan(),
    "radial",
    { chart = { renderer = "radial" } }
  )
  local o = render.render(plan(), TREE, {
    width = 60,
    height = 10,
    style = { chart = { renderer = "horizontal" }, label = { ["--position"] = "right" } },
  })
  local right = false -- the root's label right of its marker
  for _, l in ipairs(o.lines) do
    local m, name = l:find("●", 1, true), l:find("Hash Join", 1, true)
    right = right or (m ~= nil and name ~= nil and name > m)
  end
  eq(right, true)
end

local function spans()
  return require("dbdash.db.resultset").new({
    { name = "id", type = "string" },
    { name = "parent", type = "string" },
    { name = "op", type = "string" },
    { name = "svc", type = "string" },
    { name = "start", type = "string" },
    { name = "ms", type = "number" },
    { name = "status", type = "string" },
    { name = "events", type = "string" },
    { name = "tags", type = "string" },
  }, {
    { "a", vim.NIL, "GET /orders", "web", "2026-11-30 10:00:00.000", 240, "ok", vim.NIL, "{}" },
    { "b", "a", "auth", "auth", "2026-11-30 10:00:00.010", 20, "ok", vim.NIL, "{}" },
    { "c", "a", "load orders", "api", "2026-11-30 10:00:00.040", 180, "ok", vim.NIL, "{}" },
    {
      "d",
      "c",
      "db query",
      "db",
      "2026-11-30 10:00:00.050",
      70,
      "ERROR",
      '["2026-11-30 10:00:00.100"]',
      '{"db":"pg"}',
    },
    { "e", "c", "cache get", "cache", "2026-11-30 10:00:00.130", 60, "ok", vim.NIL, "{}" },
    { "f", "a", "audit", "web", "2026-11-30 10:00:00.050", 10, "ok", vim.NIL, "{}" },
  })
end

local TRACES = {
  type = "traces",
  span_id_column = "id",
  parent_column = "parent",
  name_column = "op",
  service_column = "svc",
  start_column = "start",
  duration_column = "ms",
  status_column = "status",
  events_column = "events",
  tags_column = "tags",
}

T["traces: spans in tree order, the critical path, errors, events"] = function()
  in_zone(0, function()
    golden(TRACES, spans(), "orders")
    local Tr = helpers.roles_module("dbdash.render.charts.traces.common", "traces")
    local t = Tr.traces(spans(), TRACES)[1]
    local names, crit = {}, {}
    for _, s in ipairs(t.spans) do
      names[#names + 1] = s.name
      if s.critical then
        crit[#crit + 1] = s.name
      end
    end
    eq(names, { "GET /orders", "auth", "load orders", "db query", "cache get", "audit" })
    eq(crit, { "GET /orders", "auth", "load orders", "db query", "cache get" })
    eq(t.spans[4].error, true)
  end)
end

T["traces: filter (service, span, durations, tags), matches_only, critical_path_only"] = function()
  in_zone(0, function()
    local Tr = helpers.roles_module("dbdash.render.charts.traces.common", "traces")
    local function names(extra)
      local out = {}
      for _, s in ipairs(Tr.traces(spans(), vim.tbl_extend("force", TRACES, extra))[1].spans) do
        out[#out + 1] = s.name
      end
      return out
    end
    eq(
      names({ filter = { service = "^(db|cache)$", service_op = "=~" }, matches_only = true }),
      { "db query", "cache get" }
    )
    eq(
      names({ filter = { span = "auth", span_op = "!=", min_duration = 50 }, matches_only = true }),
      { "GET /orders", "load orders", "db query", "cache get" }
    )
    eq(
      names({ filter = { tags = { { key = "db", value = "pg" } } }, matches_only = true }),
      { "db query" }
    )
    eq(
      names({ critical_path_only = true }),
      { "GET /orders", "auth", "load orders", "db query", "cache get" }
    )
    -- without matches_only the matches are marked
    golden(vim.tbl_extend("force", TRACES, { filter = { service = "db" } }), spans(), "match")
    local two = require("dbdash.db.resultset").new({
      { name = "trace", type = "string" },
      { name = "id", type = "string" },
      { name = "start", type = "string" },
      { name = "end", type = "string" },
    }, {
      { "t1", "a", "2026-11-30 10:00:00", "2026-11-30 10:00:01" },
      { "t2", "b", "2026-11-30 10:00:05", "2026-11-30 10:00:05.5" },
    })
    local o = render.render(two, {
      type = "traces",
      trace_column = "trace",
      span_id_column = "id",
      start_column = "start",
      end_column = "end",
    }, SIZE)
    eq({
      o.lines[1]:find("t1  1 spans  1 s", 1, true) ~= nil,
      text_of(o):find("t2  1 spans  500 ms", 1, true) ~= nil,
    }, { true, true })
  end)
end

local function hill()
  local rows = {}
  for x = 0, 10 do
    for y = 0, 8 do
      rows[#rows + 1] = { x, y, math.exp(-((x - 5) ^ 2 + (y - 4) ^ 2) / 8) * 10 + x * 0.3 }
    end
  end
  return require("dbdash.db.resultset").new({
    { name = "x", type = "integer" },
    { name = "y", type = "integer" },
    { name = "z", type = "number" },
  }, rows)
end

local CONTOUR =
  { type = "contour", x_column = "x", y_column = "y", value_column = "z", levels = 5, decimals = 0 }

T["contour: marching squares, levels, coloring, constraint, connect_gaps"] = function()
  local K = helpers.roles_module("dbdash.render.charts.contour.canvas", "contour")
  -- a 2 x 2 grid crossing 5 on two edges: one segment
  local z = { { 0, 10 }, { 0, 10 } } -- z[i][j]: x index i, y index j
  eq(K.segments(z, 2, 2, 5), { { 1, 0.5, 0, 0.5 } })
  eq(K.at(z, 2, 2, 0.5, 0.5), 5)
  eq(
    K.levels({
      ticks = function()
        return { 0, 5, 10 }
      end,
    }, { levels = { start = 2, ["end"] = 6, step = 2 } }, 0, 10),
    { 2, 4, 6 }
  )
  eq(K.levels(nil, { constraint = { op = "[]", value = { 3, 7 } } }, 0, 10), { 3, 7 })
  local holes = {
    xs = { "0", "1", "2" },
    ys = { "1", "0" },
    values = { ["0\0001"] = 1, ["2\0001"] = 3, ["0\0000"] = 1, ["1\0000"] = 2, ["2\0000"] = 3 },
  }
  local m = K.matrix(holes, { connect_gaps = true })
  eq(m[2][2], (1 + 3 + 2) / 3) -- the missing (1, 1) from its neighbours
  golden(CONTOUR, hill(), "hill", { ["level-label"] = { display = "block" } })
  golden(CONTOUR, hill(), "lines", { chart = { ["--coloring"] = "lines" } })
  golden(
    vim.tbl_extend("force", CONTOUR, { constraint = { op = ">", value = 6 } }),
    hill(),
    "constraint"
  )
end

local function machines()
  local rows = {}
  for i = 1, 40 do
    rows[#rows + 1] =
      { (i * 7) % 23, (i * 7) % 23 * 2 + (i % 5), (i * 13) % 17 + 1, i % 3 == 0 and "a" or "b" }
  end
  return require("dbdash.db.resultset").new({
    { name = "x", type = "number" },
    { name = "y", type = "number" },
    { name = "z", type = "number" },
    { name = "g", type = "string" },
  }, rows)
end

T["splom: dimensions (category, log), diagonal, half, colors"] = function()
  local S = helpers.roles_module("dbdash.render.charts.splom.canvas", "splom")
  local dims = S.dimensions(
    machines(),
    { y_columns = { "x", { column = "z", label = "zed", scale = "log" }, "g" } }
  )
  eq({ dims[2].label, dims[3].categories }, { "zed", { "b", "a" } })
  eq({ dims[3].values[1], dims[3].values[3] }, { 0.25, 0.75 })
  eq(dims[2].values[1] >= 0 and dims[2].values[1] <= 1, true)
  local show = { type = "splom", y_columns = { "x", "y", "z" }, color_column = "g" }
  golden(show, machines(), "xyz")
  golden(
    show,
    machines(),
    "lower_label",
    { chart = { ["--half"] = "lower", ["--diagonal"] = "label" } }
  )
  local o = render.render(machines(), { type = "splom", y_columns = { "x" } }, SIZE)
  eq(o.lines[1], "(a scatter plot matrix needs two dimensions or more)")
end

local function passengers()
  local rows = {}
  local classes, sexes = { "1st", "2nd", "3rd", "crew" }, { "male", "female" }
  for i = 1, 40 do
    rows[#rows + 1] = {
      classes[i % 4 + 1],
      sexes[(i * 7) % 2 + 1],
      i % 5 == 0 and "child" or "adult",
      (i * 3) % 5 > 1 and "yes" or "no",
    }
  end
  return require("dbdash.db.resultset").new({
    { name = "class", type = "string" },
    { name = "sex", type = "string" },
    { name = "age", type = "string" },
    { name = "survived", type = "string" },
  }, rows)
end

T["parcats: dimensions, paths, sort_paths, bundle, shapes"] = function()
  local Pc = helpers.roles_module("dbdash.render.charts.parcats.canvas", "parcats")
  local dims = Pc.dimensions(passengers(), {
    y_columns = { { column = "class", options = { "crew", "3rd" } }, "sex" },
  })
  eq(dims[1].categories, { "crew", "3rd", "2nd", "1st" }) -- its options first, then as they come
  eq(dims[2].categories, { "female", "male" })
  local paths = Pc.paths(passengers(), { color_column = "survived" }, dims, false)
  local total = 0
  for _, p in ipairs(paths) do
    total = total + p.count
  end
  eq(total, 40)
  eq(paths[1].cats[1] <= paths[#paths].cats[1], true) -- forward: by the first dimension
  local back = Pc.paths(passengers(), { sort_paths = "backward" }, dims, false)
  eq(back[1].cats[2] <= back[#back].cats[2], true)
  local show =
    { type = "parcats", y_columns = { "class", "sex", "age" }, color_column = "survived" }
  golden(show, passengers(), "titanic")
  golden(
    show,
    passengers(),
    "linear_bundled",
    { chart = { ["--shape"] = "linear", ["--bundle-colors"] = true } }
  )
end

T["chord: arcs by flow, pad and min angles, chords, labels"] = function()
  local Ch = helpers.roles_module("dbdash.render.charts.chord.canvas", "chord")
  local nodes = { { into = 0, out = 30 }, { into = 30, out = 0 }, { into = 0, out = 0.3 } }
  local arcs = Ch.arcs(nodes, 360, 0, 36)
  eq(arcs[3].to - arcs[3].from >= 0.1 - 1e-9, true) -- at least 36 degrees
  local padded = Ch.arcs({ { into = 0, out = 1 }, { into = 1, out = 0 } }, 360, 36, 0)
  eq(padded[1].from, 0.05) -- half the pad on each side
  local rs = require("dbdash.db.resultset").new({
    { name = "a", type = "string" },
    { name = "b", type = "string" },
    { name = "n", type = "number" },
  }, { { "web", "api", 50 }, { "api", "db", 30 }, { "api", "cache", 20 }, { "worker", "db", 25 } })
  local show = { type = "chord", source_column = "a", target_column = "b", value_column = "n" }
  golden(show, rs, "services", { ["link-value"] = { display = "block" } })
  golden(show, rs, "inside", {
    label = { ["--position"] = "inside" },
    chart = { ["--ring"] = 0.6, ["--link-color"] = "target" },
  })
end

T["area: stacked: stream, series-label, --boundary-gap"] = function()
  local rows = {}
  for x = 1, 12 do
    rows[#rows + 1] = { x, 5 + (x * 3) % 7, 3 + (x % 4) * 2, 2 + (x * 5) % 6 }
  end
  local rs = resultset.new({
    { name = "x", type = "integer" },
    { name = "a", type = "number" },
    { name = "b", type = "number" },
    { name = "c", type = "number" },
  }, rows)
  local show = { type = "area", x_column = "x", y_columns = { "a", "b", "c" }, stacked = "stream" }
  golden(
    show,
    rs,
    "stream",
    { ["series-label"] = { display = "block" }, chart = { ["--boundary-gap"] = 0 } }
  )
  -- centered: at every x the stack's top is minus its bottom
  local o = render.render(rs, show, { width = 60, height = 14 })
  eq(text_of(o):find(" 0 │", 1, true) ~= nil, true)
end

T["bar: pictorial (--unit, --repeat, --clip, --symbol-gap, --orient)"] = function()
  local Pi = helpers.roles_module("dbdash.render.charts.bar.pictorial", "bar")
  local rows = { { value = 120 }, { value = 85 }, { value = 40 } }
  local c = Pi.counts(rows, { ["--unit"] = 10, ["--clip"] = true }, 40, 2)
  eq({ c[1].whole, c[2].whole, c[2].half, c[3].whole }, { 12, 8, true, 4 })
  local r = Pi.counts(rows, { ["--repeat"] = 6 }, 40, 2)
  eq({ r[1].whole, r[2].whole, r[3].whole }, { 6, 4, 2 })
  local rs = resultset.new(
    { { name = "k", type = "string" }, { name = "v", type = "number" } },
    { { "North", 120 }, { "South", 85 }, { "East", 40 } }
  )
  local show = { type = "bar", x_column = "k", y_column = "v" }
  golden(
    show,
    rs,
    "pictorial",
    { chart = { renderer = "pictorial", ["--unit"] = 10, ["--clip"] = true } }
  )
  golden(show, rs, "pictorial_bt", {
    chart = { renderer = "pictorial", ["--orient"] = "bt", ["--repeat"] = 4 },
    bar = { content = "▲" },
  })
end

T["pie: a stacked rose (series_column, --rose, --radial-scale, stacked: false)"] = function()
  local rows = {}
  for i, d in ipairs({ "N", "E", "S", "W" }) do
    rows[#rows + 1] = { d, "calm", 2 + i % 3 }
    rows[#rows + 1] = { d, "gale", 1 + (i * 3) % 5 }
  end
  local rs = resultset.new({
    { name = "dir", type = "string" },
    { name = "wind", type = "string" },
    { name = "n", type = "number" },
  }, rows)
  local R = helpers.roles_module("dbdash.render.charts.pie.rose", "pie")
  local cats, series, values =
    R.data(rs, { label_column = "dir", series_column = "wind", value_column = "n" })
  eq(
    { cats, series, values.N.calm, values.N.gale },
    { { "N", "E", "S", "W" }, { "calm", "gale" }, 3, 4 }
  )
  eq(
    { R.radius(5, 10, "radius"), R.radius(25, 100, "area"), R.radius(9, 99, "radius", true) },
    { 0.5, 0.5, 0.5 }
  )
  local show = { type = "pie", label_column = "dir", series_column = "wind", value_column = "n" }
  golden(show, rs, "stacked_rose", { chart = { renderer = "circle", ["--rose"] = "radius" } })
  golden(
    vim.tbl_extend("force", show, { stacked = false }),
    rs,
    "overlaid_rose",
    { chart = { renderer = "circle", ["--rose"] = "area" }, ring = { display = "block" } }
  )
  -- elsewhere a category's rows add up
  local P = helpers.roles_module("dbdash.render.charts.pie.common", "pie")
  local items = P.items(rs, show, nil)
  eq({ #items, items[1].label, items[1].value }, { 4, "N", 7 })
end

T["funnel: triangle (areas by share, --base-ratio, --aspect, --text-position)"] = function()
  local Tr = helpers.roles_module("dbdash.render.charts.funnel.triangle", "funnel")
  eq(Tr.depth(0.5, 1), 0.5) -- a rectangle: halfway down
  eq(math.abs(Tr.depth(1, 0.3) - 1) < 1e-9, true)
  local t = Tr.depth(0.5, 0) -- a triangle: the top half of the area above 1 - sqrt(1/2)
  eq(math.abs(t - (1 - math.sqrt(0.5))) < 1e-9, true)
  golden(FUNNEL, stages(), "triangle", { chart = { renderer = "triangle", ["--aspect"] = 0.5 } })
  local o = render.render(stages(), FUNNEL, {
    width = 60,
    height = 10,
    style = { chart = { renderer = "triangle", ["--text-position"] = "none" } },
  })
  eq(text_of(o):find("Visits", 1, true), nil)
end

T["tree: edge { --arrow }, clear of markers and labels"] = function()
  local style = { edge = { ["--arrow"] = true } }
  local o = render.render(plan(), TREE, vim.tbl_extend("force", SIZE, { style = style }))
  eq(
    { o.lines[2], o.lines[4] },
    { "├→ ● Seq Scan on orders", "   ├→ ● Seq Scan on users" }
  )
  for _, r in ipairs({ "horizontal", "vertical", "radial" }) do
    local c = render.render(plan(), TREE, {
      width = 60,
      height = 12,
      style = { chart = { renderer = r }, edge = { ["--arrow"] = true } },
    })
    local n = 0
    for _, l in ipairs(c.lines) do
      for _, a in ipairs({ "→", "←", "↑", "↓", "↗", "↖", "↙", "↘" }) do
        for _ in l:gmatch(a) do
          n = n + 1
        end
      end
    end
    eq({ r, n }, { r, 4 }) -- an arrow into each of the four children
  end
  golden(
    TREE,
    plan(),
    "tb_arrows",
    { chart = { renderer = "vertical" }, edge = { ["--arrow"] = true } }
  )
end

return T
