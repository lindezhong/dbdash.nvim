-- The sankey chart type (ARCHITECTURE.md#extending): flows between nodes, a band as wide
-- as each flow's value, the nodes in columns (ECharts and Plotly sankey).
local content = require("dbdash.render.content.chart")
local G = require("dbdash.render.charts.lib.groups")

local M = {
  renderers = { "canvas" },
  -- series[name] (one per node: its color, its links'), label (the nodes' names),
  -- link-value (each band's value)
  parts = content.parts(function(rs, show)
    local nodes = require("dbdash.render.charts.lib.links").build(rs, show)
    return {
      series = vim.tbl_map(function(n)
        return n.name
      end, nodes),
    }
  end, { G.series({}) }),
  style = {
    ["chart.sankey label"] = { color = "DbDashText" },
    -- a band's value at its middle, hidden by default
    ["chart.sankey link-value"] = { display = "none", color = "DbDashText" },
  },
  -- chart { --link-color: source | target }
  properties = require("dbdash.render.charts.lib.properties").pick({ "link-color" }),
}

return M
