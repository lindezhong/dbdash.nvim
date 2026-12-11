-- The timeline chart type (ARCHITECTURE.md#extending): the state of each thing over time,
-- a row of colored blocks each (a Grafana state timeline).
local content = require("dbdash.render.content.chart")
local G = require("dbdash.render.charts.lib.groups")
local nn = require("dbdash.util.null").nn

local M = {
  -- the columns' roles (columns/init.lua): x a time, series a thing, value its state
  roles = { x = { required = true }, series = { required = true }, value = { required = true } },
  renderers = { "blocks" },
  -- series[name] (one per state) > value, legend > legend-item, mark, row (a thing's lines)
  parts = content.parts(function(rs, show)
    local _, states = require("dbdash.render.charts.timeline.common").rows(rs, show)
    return { series = states, legend = states, marks = nn(show.mark_lines) or {} }
  end, { G.series({ "value" }), G.legend(), G.marks() }),
  style = {
    -- the state written in its blocks: on the state's color, centered, only when it fits
    -- (text-overflow: ellipsis writes it cut)
    ["chart.timeline value"] = {
      color = "DbDashText",
      ["text-align"] = "center",
      ["text-overflow"] = "clip",
    },
  },
}

-- mark_areas (lib/bands): mark-area.<class> { color, background-color }
M.style = require("dbdash.render.charts.lib.bands").with_style("timeline", M.style)

return M
