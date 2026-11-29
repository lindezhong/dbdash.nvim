-- The scatter chart type (ARCHITECTURE.md#extending):
-- x / y points, one series per color_column value.
local content = require("dbdash.render.content.chart")
local G = require("dbdash.render.charts.lib.groups")
local P = require("dbdash.render.charts.lib.properties")
local nn = require("dbdash.util.null").nn

local M = {
  renderers = { "canvas" },
  canvas = "braille",
  -- series (> point), legend > legend-item, mark (mark_lines)
  parts = content.parts(function(rs, show)
    local names = content.xy_series(rs, show)
    return { series = names, legend = names, marks = nn(show.mark_lines) or {} }
  end, { G.series({ "point" }), G.legend(), G.marks() }),
  properties = P.pick({ "position", "display-mode", "sort", "sort-desc" }),
  style = {},
}

return M
