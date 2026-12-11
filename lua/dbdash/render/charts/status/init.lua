-- The status chart type (ARCHITECTURE.md#extending): the state of each thing at each time,
-- a row of cells each (a Grafana status history).
local content = require("dbdash.render.content.chart")
local G = require("dbdash.render.charts.lib.groups")

local M = {
  -- the columns' roles (columns/init.lua): x a time, series a thing, value its state
  roles = { x = { required = true }, series = { required = true }, value = { required = true } },
  renderers = { "grid" },
  -- series[name] (one per state) > value, legend > legend-item, row (a thing's lines)
  parts = content.parts(function(rs, show)
    local _, states = require("dbdash.render.charts.lib.states").things(rs, show)
    return { series = states, legend = states }
  end, { G.series({ "value" }), G.legend() }),
  style = {
    -- the state written in its cell, on the state's color (as a timeline's)
    ["chart.status value"] = {
      color = "DbDashText",
      ["text-align"] = "center",
      ["text-overflow"] = "clip",
    },
  },
  -- chart { --cell-width: F }: a cell's share of its slot, 0 to 1 (Grafana colWidth)
  properties = {
    ["--cell-width"] = {
      inherited = false,
      initial = nil,
      parse = function(v)
        local n = tonumber(v)
        if n and n > 0 and n <= 1 then
          return n
        end
        return nil, "expected a share, more than 0 and up to 1"
      end,
      damage = "relayout",
    },
  },
}

return M
