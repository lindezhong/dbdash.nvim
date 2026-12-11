-- The violin chart type (ARCHITECTURE.md#extending): the spread of values per category as
-- the shape of their density, mirrored (Plotly violin, Vega-Lite density).
local content = require("dbdash.render.content.chart")
local G = require("dbdash.render.charts.lib.groups")

local M = {
  -- the columns' roles (columns/init.lua): value, a violin per category, split in two halves
  roles = { value = { required = true }, category = {}, split = {} },
  renderers = { "vertical", "horizontal", "ridgeline" },
  -- series[name] (a violin; split: each half's) > median, mean, box, point; legend (split)
  parts = content.parts(function(rs, show)
    local order = require("dbdash.render.charts.boxplot.boxdraw").groups(rs, show)
    local names = order and require("dbdash.render.charts.violin.common").split(rs, show, order)
    return { series = names or order or {}, legend = names or {} }
  end, { G.series({ "median", "mean", "box", "point" }), G.legend() }),
  style = {
    ["chart.violin median"] = { color = "DbDashText" },
    ["chart.violin mean"] = { display = "none", color = "DbDashText" }, -- dashed
    ["chart.violin box"] = { display = "none", color = "DbDashText" }, -- the quartiles' line
    ["chart.violin point"] = { display = "none", color = "DbDashText" }, -- the values
  },
}

return M
