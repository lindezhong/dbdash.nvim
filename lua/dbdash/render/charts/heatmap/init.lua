-- The heatmap chart type (ARCHITECTURE.md#extending):
-- a value per x / y cell, as a color.
local content = require("dbdash.render.content.chart")
local syntax = require("dbdash.css.properties").syntax
local nn = require("dbdash.util.null").nn
local P = require("dbdash.render.charts.lib.properties")

local M = {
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
  properties = vim.tbl_extend("error", P.pick({ "position" }), {
    -- chart { --color-scale: [low, ..., high] }: the colors values go through
    ["--color-scale"] = {
      inherited = false,
      initial = nil,
      parse = syntax.list_of_strings,
      damage = "repaint",
    },
    -- chart { --color-steps: [{ value, color }, ...] }: a color from each value up
    ["--color-steps"] = {
      inherited = false,
      initial = nil,
      parse = function(v)
        if type(v) ~= "table" or #v == 0 then
          return nil, "expected a list of { value, color }"
        end
        for i, st in ipairs(v) do
          if
            type(st) ~= "table"
            or type(nn(st.value)) ~= "number"
            or type(nn(st.color)) ~= "string"
          then
            return nil, ("step %d: expected { value: number, color: string }"):format(i)
          end
        end
        return v
      end,
      damage = "repaint",
    },
  }),
}

return M
