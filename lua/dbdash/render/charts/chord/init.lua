-- The chord chart type (ARCHITECTURE.md#extending): nodes round a ring and the flows
-- between them as chords (ECharts chord).
local content = require("dbdash.render.content.chart")
local G = require("dbdash.render.charts.lib.groups")
local P = require("dbdash.render.charts.lib.properties")

local M = {
  -- the columns' roles (columns/init.lua): a link's source and target nodes, value its
  -- weight (else 1 per row)
  roles = { source = { required = true }, target = { required = true }, value = {} },
  renderers = { "canvas" },
  -- <CR> on a node focuses it: its links and neighbours bright (show.focus: view state)
  keys = require("dbdash.render.charts.lib.links").keys("chord"),
  actions = require("dbdash.render.charts.lib.links").actions,
  canvas = "braille",
  -- series[name] (one per node: its arc's and its chords' color); label, link-value (parts
  -- of the chart)
  parts = content.parts(function(rs, show)
    local nodes = require("dbdash.render.charts.lib.links").build(rs, show)
    return {
      series = vim.tbl_map(function(n)
        return n.name
      end, nodes),
    }
  end, { G.series({}) }),
  style = {
    ["chart.chord label"] = { color = "DbDashText" },
    ["chart.chord link-value"] = { display = "none", color = "DbDashText" },
  },
  -- chart { --start-angle, --angle, --direction, --pad-angle, --min-angle, --ring,
  -- --link-color }; label { --position: outside | inside }
  properties = P.pick({
    "start-angle",
    "angle",
    "direction",
    "pad-angle",
    "min-angle",
    "ring",
    "link-color",
    "position",
  }),
}

return M
