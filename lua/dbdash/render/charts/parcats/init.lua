-- The parcats chart type (ARCHITECTURE.md#extending): parallel categories, the rows'
-- paths through each dimension's categories (Plotly parcats).
local content = require("dbdash.render.content.chart")
local G = require("dbdash.render.charts.lib.groups")
local P = require("dbdash.render.charts.lib.properties")
local syntax = require("dbdash.css.properties").syntax

local M = {
  -- the columns' roles (columns/init.lua): dimension a column of categories each (its
  -- options first, in their order); value a row's weight, color a series per value,
  -- color_by a color scale
  roles = { dimension = { required = true, multi = true }, value = {}, color = {}, color_by = {} },
  renderers = { "canvas" },
  canvas = "braille",
  -- series[name] (role color: one per value), legend; category, label, dimension (parts
  -- of the chart)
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
  end, { G.series({}), G.legend() }),
  style = {
    ["chart.parcats category"] = { color = "DbDashMuted" }, -- a category's block
    ["chart.parcats label"] = { color = "DbDashText" },
    ["chart.parcats dimension"] = { color = "DbDashHeader" },
  },
  -- chart { --shape, --bundle-colors }; role color_by's colors
  properties = vim.tbl_extend(
    "error",
    P.pick({ "position", "color-scale", "color-steps", "color-scheme", "color-reverse" }),
    {
      -- the bands' shape (Plotly line.shape: hspline, linear)
      ["--shape"] = {
        inherited = false,
        initial = "curve",
        parse = syntax.enum("curve", "linear"),
        damage = "repaint",
      },
      -- a color's paths together in each category (Plotly bundlecolors)
      ["--bundle-colors"] = {
        inherited = false,
        initial = false,
        parse = syntax.boolean,
        damage = "repaint",
      },
    }
  ),
}

return M
