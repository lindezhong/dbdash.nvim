-- The treemap chart type (ARCHITECTURE.md#extending): shares of a whole as rectangles, as
-- large as their values, grouped one level deep (ECharts and Plotly treemap).
local content = require("dbdash.render.content.chart")
local G = require("dbdash.render.charts.lib.groups")

local M = {
  renderers = { "squarified" },
  -- series[name] (one per group, else one per item) > value, legend > legend-item (groups)
  parts = content.parts(function(rs, show)
    local items, groups = require("dbdash.render.charts.treemap.squarified").items(rs, show)
    local names = {}
    if groups then
      names = groups
    else
      for i, it in ipairs(items) do
        names[i] = it.label
      end
    end
    return { series = names, legend = groups or {} }
  end, { G.series({ "value" }), G.legend() }),
  style = {
    -- a rectangle's name and value, on its color, when they fit
    ["chart.treemap value"] = {
      color = "DbDashText",
      ["text-align"] = "left",
      ["text-overflow"] = "clip",
    },
  },
}

return M
