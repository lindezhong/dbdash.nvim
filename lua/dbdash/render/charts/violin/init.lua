-- The violin chart type (ARCHITECTURE.md#extending): the spread of values per category as
-- the shape of their density, mirrored (Plotly violin, Vega-Lite density).
local content = require("dbdash.render.content.chart")
local G = require("dbdash.render.charts.lib.groups")

local M = {
  renderers = { "vertical", "horizontal", "ridgeline" },
  -- series[name] (a violin) > median, box
  parts = content.parts(function(rs, show)
    local order = require("dbdash.render.charts.boxplot.boxdraw").groups(rs, show)
    return { series = order or {} }
  end, { G.series({ "median", "box" }) }),
  style = {
    ["chart.violin median"] = { color = "DbDashText" },
    ["chart.violin box"] = { display = "none", color = "DbDashText" }, -- the quartiles' line
  },
}

return M
