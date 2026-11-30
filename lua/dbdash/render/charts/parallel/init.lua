-- The parallel chart type (ARCHITECTURE.md#extending): each row as a line across an axis
-- per measure (ECharts parallel, Plotly parcoords).
local content = require("dbdash.render.content.chart")
local G = require("dbdash.render.charts.lib.groups")

local M = {
  renderers = { "canvas" },
  -- series[name] (one per color_column value, else one), legend; axis, label (parts)
  parts = content.parts(function(rs, show)
    local _, _, groups = require("dbdash.render.charts.parallel.canvas").data(rs, show)
    return { series = groups, legend = #groups > 1 and groups or {} }
  end, { G.series({}), G.legend() }),
  style = {
    ["chart.parallel axis"] = { color = "DbDashGrid" },
    ["chart.parallel label"] = { color = "DbDashAxis" },
  },
  -- color_by_column's scale (lib/colorscale)
  properties = require("dbdash.render.charts.lib.properties").pick({
    "color-scale",
    "color-steps",
    "color-scheme",
    "color-reverse",
  }),
}

return M
