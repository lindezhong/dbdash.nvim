-- The graph chart type (ARCHITECTURE.md#extending): nodes and the links between them, laid
-- out by forces or on a circle (ECharts graph, Grafana node graph).
local content = require("dbdash.render.content.chart")
local G = require("dbdash.render.charts.lib.groups")

local M = {
  -- the columns' roles (columns/init.lua): a link's source and target nodes, value its
  -- weight (else 1 per row); group a
  -- node's group, size its size (of the first row it is the source of)
  roles = {
    source = { required = true },
    target = { required = true },
    value = {},
    group = {},
    size = {},
  },
  renderers = { "force", "circle", "layered" },
  -- <CR> on a node focuses it: its links and neighbours bright (show.focus: view state)
  keys = require("dbdash.render.charts.lib.links").keys("graph"),
  actions = require("dbdash.render.charts.lib.links").actions,
  -- series[name] (one per node: its dot's and name's color; role group: one per group),
  -- edge, edge-label (parts of the chart)
  parts = content.parts(function(rs, show)
    local nodes = require("dbdash.render.charts.lib.links").build(rs, show)
    local _, groups = require("dbdash.render.charts.graph.common").groups(rs, show, nodes)
    return {
      series = groups or vim.tbl_map(function(n)
        return n.name
      end, nodes),
    }
  end, { G.series({}) }),
  style = {
    ["chart.graph edge"] = { color = "DbDashGrid" },
    ["chart.graph edge-label"] = { display = "none", color = "DbDashMuted" }, -- the values
  },
  -- edge { --arrow: true } (ECharts edgeSymbol)
  properties = require("dbdash.render.charts.lib.properties").pick({ "arrow" }),
}

return M
