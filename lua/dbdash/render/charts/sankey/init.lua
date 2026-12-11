-- The sankey chart type (ARCHITECTURE.md#extending): flows between nodes, a band as wide
-- as each flow's value, the nodes in columns (ECharts and Plotly sankey).
local content = require("dbdash.render.content.chart")
local G = require("dbdash.render.charts.lib.groups")

local M = {
  -- the columns' roles (columns/init.lua): a link's source and target nodes, value its
  -- weight (else 1 per row)
  roles = { source = { required = true }, target = { required = true }, value = {} },
  renderers = { "canvas", "vertical" },
  -- <CR> on a node focuses it: its links and neighbours bright (show.focus: view state)
  keys = require("dbdash.render.charts.lib.links").keys("sankey"),
  actions = require("dbdash.render.charts.lib.links").actions,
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
  -- chart { --link-color: source | target, --align: justify | left | right }
  properties = vim.tbl_extend(
    "error",
    require("dbdash.render.charts.lib.properties").pick({ "link-color" }),
    {
      -- the nodes' columns (ECharts nodeAlign, d3-sankey nodeAlign)
      ["--node-align"] = {
        inherited = false,
        initial = "justify",
        parse = require("dbdash.css.properties").syntax.enum("justify", "left", "right"),
        damage = "relayout",
      },
    }
  ),
}

return M
