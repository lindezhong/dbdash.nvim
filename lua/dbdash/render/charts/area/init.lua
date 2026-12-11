-- The area chart type (ARCHITECTURE.md#extending):
-- series filled down to the axis.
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
  renderers = { "canvas" },
  canvas = "braille",
  -- series (> point), legend > legend-item, mark (mark_lines)
  -- <CR> on a legend's item turns its series off or on (show.hidden_series); a time axis
  -- zooms and pans (show.zoom: the arguments of its range, lib/zoom.lua)
  keys = vim.tbl_extend(
    "error",
    { ["chart.area legend-item"] = { ["<CR>"] = "toggle_series" } },
    require("dbdash.render.charts.lib.zoom").keys("area")
  ),
  args = require("dbdash.render.charts.lib.zoom").args,
  actions = require("dbdash.render.charts.lib.zoom").actions,
  parts = content.parts(function(rs, show)
    local names = content.xy_series(rs, show)
    return { series = names, legend = names, marks = nn(show.mark_lines) or {} }
  end, { G.series({ "point", "value", "end-label", "series-label" }), G.legend(), G.marks() }),
  -- chart { --boundary-gap } (stacked: stream)
  properties = vim.tbl_extend(
    "error",
    P.pick({ "curve", "dash", "fill", "position", "display-mode", "sort", "sort-desc" }),
    {
      -- room over and under a stream, a share of its height (ECharts boundaryGap)
      ["--boundary-gap"] = {
        inherited = false,
        initial = 0.05,
        parse = require("dbdash.css.properties").syntax.number,
        damage = "relayout",
      },
    }
  ),
  style = {
    ["chart.area point"] = { display = "none" }, -- markers on lines
    ["chart.area value"] = { display = "none" }, -- each point's value (value { display })
    ["chart.area end-label"] = { display = "none" }, -- the series' name at its end
    -- stacked: stream: the series' names at their widest
    ["chart.area series-label"] = { display = "none", color = "DbDashText" },
  },
}

-- the thresholds' lines and areas (lib/bands): threshold.<class> { color, background-color }
M.style = require("dbdash.render.charts.lib.bands").with_style("area", M.style)

return M
