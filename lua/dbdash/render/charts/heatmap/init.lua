-- The heatmap chart type (ARCHITECTURE.md#extending):
-- a value per x / y cell, as a color.
local content = require("dbdash.render.content.chart")
local P = require("dbdash.render.charts.lib.properties")

local M = {
  -- the columns' roles (columns/init.lua): x and y a cell's, value its color (with bins: a
  -- 2D histogram of x and y, value summed)
  roles = {
    x = { required = true },
    y = { required = true },
    value = { required = require("dbdash.render.charts.heatmap.common").unbinned },
  },
  renderers = { "halfblock", "block" },
  -- cell[x][y]
  parts = content.parts(function(rs, show)
    local g = require("dbdash.render.charts.heatmap.common").grid(rs, show)
    local cells = {}
    for _, y in ipairs(g.ys) do
      for _, x in ipairs(g.xs) do
        cells[#cells + 1] = { x = x, y = y }
      end
    end
    return { cells = cells }
  end, {
    {
      kind = "cells",
      tag = "cell",
      fields = function(c)
        return { attrs = { x = c.x, y = c.y } }
      end,
      sig = function(c)
        return c.x .. "\2" .. c.y
      end,
    },
  }),
  style = {
    ["chart.heatmap value"] = { display = "none" }, -- numbers in cells
  },
  -- chart { --color-scale, --color-steps }: the colors values go through (shared with
  -- calendar)
  -- cell { --gap: N }: blank columns between cells (ECharts itemStyle.borderWidth)
  properties = P.pick({
    "position",
    "color-scale",
    "color-steps",
    "color-scheme",
    "color-reverse",
    "gap",
  }),
}

return M
