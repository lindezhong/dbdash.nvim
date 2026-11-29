-- The gantt chart type (ARCHITECTURE.md#extending): tasks on a time axis, a bar each from
-- its start to its end (Mermaid gantt, ECharts custom bars).
local content = require("dbdash.render.content.chart")
local G = require("dbdash.render.charts.lib.groups")
local nn = require("dbdash.util.null").nn

local M = {
  renderers = { "bars" },
  -- series[name] (one per group of series_column, else one), legend > legend-item, mark
  parts = content.parts(function(rs, show)
    local _, groups = require("dbdash.render.charts.gantt.bars").tasks(rs, show)
    return {
      series = groups,
      legend = #groups > 1 and groups or {},
      marks = nn(show.mark_lines) or {},
    }
  end, { G.series({}), G.legend(), G.marks() }),
  style = {},
}

return M
