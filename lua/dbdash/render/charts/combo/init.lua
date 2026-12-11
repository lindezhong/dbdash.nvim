-- The combo chart type (ARCHITECTURE.md#extending): bars and lines over the same x axis,
-- each series on the left or the right y axis (Chart.js mixed charts, ECharts series of
-- several types; a Pareto chart).
local content = require("dbdash.render.content.chart")
local G = require("dbdash.render.charts.lib.groups")
local P = require("dbdash.render.charts.lib.properties")
local nn = require("dbdash.util.null").nn

local M = {
  -- the columns' roles (columns/init.lua): x, each y a series (its mark and axis)
  roles = { x = { required = true }, y = { required = true, multi = true } },
  column_props = {
    mark = function(v)
      if not ({ bar = true, line = true, area = true, point = true })[v] then
        return "bar, line, area or point"
      end
    end,
    axis = function(v)
      if type(v) ~= "string" or not v:match("^y%d*$") then
        return "y, or a right axis: y2, y3, ..."
      end
    end,
  },
  renderers = { "vertical" },
  -- series[name] (one per role y entry), legend > legend-item, mark
  -- <CR> on a legend's item turns its series off or on (show.hidden_series)
  keys = { ["chart.combo legend-item"] = { ["<CR>"] = "toggle_series" } },
  parts = content.parts(function(rs, show)
    local names = {}
    for i, s in ipairs(require("dbdash.render.charts.combo.vertical").series(rs, show)) do
      names[i] = s.label
    end
    return { series = names, legend = names, marks = nn(show.mark_lines) or {} }
  end, { G.series({}), G.legend(), G.marks() }),
  style = {},
  -- bar { --gap }: blank columns between the x values
  properties = P.pick({ "gap", "position", "display-mode", "sort", "sort-desc" }),
}

return M
