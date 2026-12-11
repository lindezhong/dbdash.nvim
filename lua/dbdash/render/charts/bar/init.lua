-- The bar chart type (ARCHITECTURE.md#extending):
-- one value per category, grouped or stacked series.
local content = require("dbdash.render.content.chart")
local G = require("dbdash.render.charts.lib.groups")
local P = require("dbdash.render.charts.lib.properties")
local nn = require("dbdash.util.null").nn

local M = {
  -- the columns' roles (columns/init.lua): x, then each y a series (or one y, and a series
  -- per value of the series column); from: a bar from it (a dumbbell); error bars of a y
  roles = {
    x = { required = true },
    y = { required = true, multi = true },
    series = {},
    from = {},
    label = {},
    error = { multi = true, of = true }, -- an error bar of ± its value (`of`: its series)
    error_low = { multi = true, of = true }, -- how far one goes below
    error_high = { multi = true, of = true }, -- how far one goes above
  },
  renderers = { "horizontal", "vertical", "lollipop", "pictorial" },
  -- series, bar[category][series] > value, legend > legend-item (several series), mark
  -- <CR> on a legend's item turns its series off or on (show.hidden_series)
  keys = { ["chart.bar legend-item"] = { ["<CR>"] = "toggle_series" } },
  parts = content.parts(function(rs, show)
    local names, cats = content.bar_model(rs, show)
    local bars = {}
    for _, c in ipairs(cats) do
      for _, s in ipairs(names) do
        bars[#bars + 1] = { category = c, series = s }
      end
    end
    return {
      series = names,
      legend = #names > 1 and names or {},
      bars = bars,
      marks = nn(show.mark_lines) or {},
    }
  end, { G.series({ "point", "errorbar" }), G.legend(), G.marks(), G.bars() }),
  style = {
    ["chart.bar errorbar"] = { color = "DbDashText" }, -- error bars (columns of role error)
  },
  properties = P.pick({
    "gap",
    "background",
    "min-length",
    "position",
    "color-scale",
    "color-steps",
    "color-scheme",
    "color-reverse",
    "display-mode",
    "sort",
    "sort-desc",
    "orient",
  }),
}

local syntax = require("dbdash.css.properties").syntax
-- pictorial: chart { --unit, --repeat, --symbol-gap, --clip, --repeat-direction } (ECharts
-- pictorialBar symbolRepeat, symbolBoundingData, symbolMargin, symbolClip,
-- symbolRepeatDirection)
M.properties["--unit"] =
  { inherited = false, initial = nil, parse = syntax.number, damage = "relayout" }
M.properties["--repeat"] =
  { inherited = false, initial = nil, parse = syntax.int(1), damage = "relayout" }
M.properties["--symbol-gap"] =
  { inherited = false, initial = 1, parse = syntax.int(0), damage = "relayout" }
M.properties["--clip"] =
  { inherited = false, initial = false, parse = syntax.boolean, damage = "relayout" }
M.properties["--repeat-direction"] = {
  inherited = false,
  initial = "start",
  parse = syntax.enum("start", "end"),
  damage = "relayout",
}

-- the thresholds' lines and areas (lib/bands): threshold.<class> { color, background-color }
M.style = require("dbdash.render.charts.lib.bands").with_style("bar", M.style)

return M
