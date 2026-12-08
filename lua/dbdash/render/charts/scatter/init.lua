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
  -- <CR> on a legend's item turns its series off or on (show.hidden_series)
  keys = { ["chart.scatter legend-item"] = { ["<CR>"] = "toggle_series" } },
  parts = content.parts(function(rs, show)
    local names = content.xy_series(rs, show)
    return { series = names, legend = names, marks = nn(show.mark_lines) or {} }
  end, { G.series({ "point" }), G.legend(), G.marks() }),
  -- series { --lines, --curve, --dash }; chart { --color-scale, ... }: color_by_column's
  properties = P.pick({
    "position",
    "display-mode",
    "sort",
    "sort-desc",
    "lines",
    "curve",
    "dash",
    "color-scale",
    "color-scheme",
    "color-reverse",
    "color-steps",
  }),
  style = {},
}

-- the thresholds' lines and areas (lib/bands): threshold.<class> { color, background-color }
M.style = require("dbdash.render.charts.lib.bands").with_style("scatter", M.style)

return M
