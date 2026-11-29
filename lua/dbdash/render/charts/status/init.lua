-- The status chart type (ARCHITECTURE.md#extending): the state of each thing at each time,
-- a row of cells each (a Grafana status history).
local content = require("dbdash.render.content.chart")
local G = require("dbdash.render.charts.lib.groups")

local M = {
  renderers = { "grid" },
  -- series[name] (one per state) > value, legend > legend-item, row (a thing's lines)
  parts = content.parts(function(rs, show)
    local _, states = require("dbdash.render.charts.lib.states").things(rs, show)
    return { series = states, legend = states }
  end, { G.series({ "value" }), G.legend() }),
  style = {
    -- the state written in its cell, on the state's color (as a timeline's)
    ["chart.status value"] = {
      color = "DbDashText",
      ["text-align"] = "center",
      ["text-overflow"] = "clip",
    },
  },
}

return M
