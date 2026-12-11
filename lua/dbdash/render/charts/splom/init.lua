-- The splom chart type (ARCHITECTURE.md#extending): a scatter plot of every pair of
-- dimensions in a matrix (Plotly splom).
local content = require("dbdash.render.content.chart")
local G = require("dbdash.render.charts.lib.groups")
local P = require("dbdash.render.charts.lib.properties")
local syntax = require("dbdash.css.properties").syntax

local M = {
  -- the columns' roles (columns/init.lua): dimension a measure each (its scale: linear or
  -- log); color a series per value, color_by a color scale, size a point's size
  roles = { dimension = { required = true, multi = true }, color = {}, color_by = {}, size = {} },
  column_props = {
    scale = function(v)
      if v ~= "linear" and v ~= "log" then
        return "linear or log"
      end
    end,
  },
  renderers = { "canvas" },
  canvas = "braille",
  -- series[name] (role color: one per value) > point, legend; label, diagonal (parts of
  -- the chart)
  parts = content.parts(function(rs, show)
    local names = {}
    local C = require("dbdash.render.charts.lib.common")
    local ci, seen = C.role_opt(rs, show, "color"), {}
    if ci then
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
  -- chart { --diagonal, --half }; role color_by's colors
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
