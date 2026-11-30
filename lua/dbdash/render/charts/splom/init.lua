-- The splom chart type (ARCHITECTURE.md#extending): a scatter plot of every pair of
-- dimensions in a matrix (Plotly splom).
local content = require("dbdash.render.content.chart")
local G = require("dbdash.render.charts.lib.groups")
local P = require("dbdash.render.charts.lib.properties")
local syntax = require("dbdash.css.properties").syntax
local nn = require("dbdash.util.null").nn

local M = {
  renderers = { "canvas" },
  canvas = "braille",
  -- series[name] (color_column: one per value) > point, legend; label, diagonal (parts of
  -- the chart)
  parts = content.parts(function(rs, show)
    local names = {}
    if nn(show.color_column) then
      local C = require("dbdash.render.charts.lib.common")
      local ci, seen = C.col(rs, show.color_column, "color_column"), {}
      for _, row in ipairs(rs.rows) do
        local t = C.text(row[ci])
        if not seen[t] then
          seen[t], names[#names + 1] = true, t
        end
      end
    end
    return { series = names, legend = names }
  end, { G.series({ "point" }), G.legend() }),
  style = {
    ["chart.splom label"] = { color = "DbDashAxis" },
    ["chart.splom diagonal"] = { color = "DbDashMuted" }, -- the histograms
  },
  -- chart { --diagonal, --half }; color_by_column's colors
  properties = vim.tbl_extend(
    "error",
    P.pick({ "position", "color-scale", "color-steps", "color-scheme", "color-reverse" }),
    {
      -- what the diagonal shows (Plotly diagonal.visible): a histogram, the name, nothing
      ["--diagonal"] = {
        inherited = false,
        initial = "histogram",
        parse = syntax.enum("histogram", "label", "none"),
        damage = "repaint",
      },
      -- which panels show (Plotly showlowerhalf, showupperhalf)
      ["--half"] = {
        inherited = false,
        initial = "both",
        parse = syntax.enum("both", "lower", "upper"),
        damage = "repaint",
      },
    }
  ),
}

return M
