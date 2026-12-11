-- The gantt chart type (ARCHITECTURE.md#extending): tasks on a time axis, a bar each from
-- its start to its end (Mermaid gantt, ECharts custom bars).
local content = require("dbdash.render.content.chart")
local G = require("dbdash.render.charts.lib.groups")
local nn = require("dbdash.util.null").nn

local M = {
  -- the columns' roles (columns/init.lua): a task's label, start and end; series its
  -- group, progress its share done, status its class
  roles = {
    label = { required = true },
    start = { required = true },
    ["end"] = { required = true },
    series = {},
    progress = {},
    status = {},
  },
  renderers = { "bars" },
  -- series[name] (one per group of role series, else one), legend > legend-item, mark,
  -- task[name] (one per task, .<status>) > progress, milestone
  parts = content.parts(function(rs, show)
    local tasks, groups = require("dbdash.render.charts.gantt.bars").tasks(rs, show)
    return {
      series = groups,
      legend = #groups > 1 and groups or {},
      marks = nn(show.mark_lines) or {},
      tasks = tasks,
    }
  end, {
    G.series({}),
    G.legend(),
    G.marks(),
    {
      kind = "tasks",
      tag = "task",
      fields = function(t)
        return content.named(t.label, t.status and { t.status } or nil)
      end,
      parts = content.with_parts({ "progress", "milestone" }),
      sig = function(t)
        return t.label .. "\2" .. tostring(t.status)
      end,
    },
  }),
  style = {
    -- Mermaid's task tags: done and crit (active and any other status are yours to style)
    ["chart.gantt task.done"] = { color = "DbDashMuted" },
    ["chart.gantt task.crit"] = { color = "DiagnosticError" },
  },
}

-- mark_areas (lib/bands): mark-area.<class> { color, background-color }
M.style = require("dbdash.render.charts.lib.bands").with_style("gantt", M.style)

return M
