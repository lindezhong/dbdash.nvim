-- The area chart type (ARCHITECTURE.md#extending):
-- series filled down to the axis.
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
  end, { G.series({ "point", "value", "end-label" }), G.legend(), G.marks() }),
  properties = P.pick({ "curve", "dash", "fill", "position", "display-mode", "sort", "sort-desc" }),
  style = {
    ["chart.area point"] = { display = "none" }, -- markers on lines
    ["chart.area value"] = { display = "none" }, -- each point's value (value { display })
    ["chart.area end-label"] = { display = "none" }, -- the series' name at its end
  },
}

-- the thresholds' lines and areas (lib/bands): threshold.<class> { color, background-color }
M.style = require("dbdash.render.charts.lib.bands").with_style("area", M.style)

return M
