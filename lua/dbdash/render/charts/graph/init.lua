-- The graph chart type (ARCHITECTURE.md#extending): nodes and the links between them, laid
-- out by forces or on a circle (ECharts graph, Grafana node graph).
local content = require("dbdash.render.content.chart")
local G = require("dbdash.render.charts.lib.groups")

local M = {
  renderers = { "force", "circle" },
  -- series[name] (one per node: its dot's and name's color), edge (a part of the chart)
  parts = content.parts(function(rs, show)
    local nodes = require("dbdash.render.charts.lib.links").build(rs, show)
    return {
      series = vim.tbl_map(function(n)
        return n.name
      end, nodes),
    }
  end, { G.series({}) }),
  style = {
    ["chart.graph edge"] = { color = "DbDashGrid" },
  },
}

return M
