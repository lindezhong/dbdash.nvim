-- The timeline chart type (ARCHITECTURE.md#extending): the state of each thing over time,
-- a row of colored blocks each (a Grafana state timeline).
local content = require("dbdash.render.content.chart")
local G = require("dbdash.render.charts.lib.groups")
local nn = require("dbdash.util.null").nn

local M = {
  renderers = { "blocks" },
  -- series[name] (one per state), legend > legend-item, mark
  parts = content.parts(function(rs, show)
    local _, states = require("dbdash.render.charts.timeline.common").rows(rs, show)
    return { series = states, legend = states, marks = nn(show.mark_lines) or {} }
  end, { G.series({}), G.legend(), G.marks() }),
  style = {},
}

return M
