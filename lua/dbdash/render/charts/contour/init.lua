-- The contour chart type (ARCHITECTURE.md#extending): a grid of values as its contour
-- lines and the bands between them (Plotly contour, histogram2dcontour).
local content = require("dbdash.render.content.chart")
local P = require("dbdash.render.charts.lib.properties")
local syntax = require("dbdash.css.properties").syntax

local M = {
  renderers = { "canvas" },
  canvas = "braille",
  -- line, level-label, region, legend (parts of the chart)
  parts = content.parts(function()
    return {}
  end, {}),
  style = {
    ["chart.contour line"] = { color = "DbDashText" },
    ["chart.contour level-label"] = { display = "none", color = "DbDashText" },
    ["chart.contour region"] = { color = "DbDashSeries1" }, -- a constraint's area
  },
  -- chart { --coloring, --color-scale, --color-scheme, --color-reverse, --color-steps },
  -- line { --dash }
  properties = vim.tbl_extend(
    "error",
    P.pick({ "position", "color-scale", "color-steps", "color-scheme", "color-reverse", "dash" }),
    {
      -- what colors the plot (Plotly contours.coloring)
      ["--coloring"] = {
        inherited = false,
        initial = "fill",
        parse = syntax.enum("fill", "heatmap", "lines", "none"),
        damage = "repaint",
      },
    }
  ),
}

return M
