-- The line chart type (ARCHITECTURE.md#extending):
-- series over an x axis (canvas: braille by default; asciichart).
local content = require("dbdash.render.content.chart")
local G = require("dbdash.render.charts.lib.groups")
local P = require("dbdash.render.charts.lib.properties")
local nn = require("dbdash.util.null").nn

local M = {
  -- the columns' roles (columns/init.lua): x, then each y a series (or one y, and a series
  -- per value of the series column: long data); error bars of a y
  roles = {
    x = { required = true },
    y = { required = true, multi = true },
    series = {},
    label = {},
    error = { multi = true, of = true }, -- an error bar of ± its value (`of`: its series)
    error_low = { multi = true, of = true }, -- how far one goes below
    error_high = { multi = true, of = true }, -- how far one goes above
  },
  column_props = { stack_group = "string", negative = "boolean" },
  renderers = { "canvas", "asciichart" },
  canvas = "braille",
  -- series (> point, errorbar), legend > legend-item, mark (mark_lines)
  -- <CR> on a legend's item turns its series off or on (show.hidden_series); a time axis
  -- zooms and pans (show.zoom: the arguments of its range, lib/zoom.lua)
  keys = vim.tbl_extend(
    "error",
    { ["chart.line legend-item"] = { ["<CR>"] = "toggle_series" } },
    require("dbdash.render.charts.lib.zoom").keys("line")
  ),
  args = require("dbdash.render.charts.lib.zoom").args,
  actions = require("dbdash.render.charts.lib.zoom").actions,
  parts = content.parts(function(rs, show)
    local names = content.xy_series(rs, show)
    return { series = names, legend = names, marks = nn(show.mark_lines) or {} }
  end, { G.series({ "point", "errorbar", "value", "end-label" }), G.legend(), G.marks() }),
  properties = P.pick({ "curve", "dash", "fill", "position", "display-mode", "sort", "sort-desc" }),
  style = {
    ["chart.line point"] = { display = "none" }, -- markers on lines
    ["chart.line errorbar"] = { color = "DbDashText" }, -- error bars (columns of role error)
    ["chart.line value"] = { display = "none" }, -- each point's value (value { display })
    ["chart.line end-label"] = { display = "none" }, -- the series' name at its end
  },
}

-- the thresholds' lines and areas (lib/bands): threshold.<class> { color, background-color }
M.style = require("dbdash.render.charts.lib.bands").with_style("line", M.style)

return M
