-- The parallel chart type (ARCHITECTURE.md#extending): each row as a line across an axis
-- per measure (ECharts parallel, Plotly parcoords).
local content = require("dbdash.render.content.chart")
local G = require("dbdash.render.charts.lib.groups")

local M = {
  -- the columns' roles (columns/init.lua): each dimension an axis; color a group per value,
  -- color_by a color scale
  roles = { dimension = { required = true, multi = true }, color = {}, color_by = {} },
  renderers = { "canvas" },
  -- series[name] (one per role color value, else one), legend; axis, label (parts)
  parts = content.parts(function(rs, show)
    local _, _, groups = require("dbdash.render.charts.parallel.canvas").data(rs, show)
    return { series = groups, legend = #groups > 1 and groups or {} }
  end, { G.series({}), G.legend() }),
  style = {
    ["chart.parallel axis"] = { color = "DbDashGrid" },
    ["chart.parallel label"] = { color = "DbDashAxis" },
  },
  -- role color_by's scale (lib/colorscale)
  properties = require("dbdash.render.charts.lib.properties").pick({
    "color-scale",
    "color-steps",
    "color-scheme",
    "color-reverse",
  }),
}

return M
