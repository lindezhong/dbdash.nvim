-- Gantt bars: a row per task, its bar from its start to its end on a time axis, in the
-- color of its group (series_column):
--            ┌────────────────────────────────────┐
--     design │██████████                          │ ■ plan
--      build │        ███████████████┆            │ ■ make
--       test │                    ███┆█████       │
--            └────────────────────────────────────┘
--             11-02    11-09   today   11-23
-- A group is a series: series.<group> { color }, else the palette's. mark_lines at times
-- (`now`: today) are columns of ┆.
local C = require("dbdash.render.charts.lib.common")
local X = require("dbdash.render.charts.lib.timeaxis")
local W = require("dbdash.util.width")
local nn = require("dbdash.util.null").nn

local M = { name = "bars" }

---@class dbdash.render.charts.gantt.Task
---@field label string
---@field from number
---@field to number
---@field group string

---The tasks in row order (rows whose start or end is not a time, or ends before it
---starts, are left out), the groups in order of appearance, and the time range.
---@return dbdash.render.charts.gantt.Task[] tasks, string[] groups, number? lo, number? hi
function M.tasks(rs, show)
  local li = C.col(rs, nn(show.label_column), "label_column")
  local si = C.col(rs, nn(show.start_column), "start_column")
  local ei = C.col(rs, nn(show.end_column), "end_column")
  local gi = nn(show.series_column) and C.col(rs, show.series_column, "series_column")
  local tasks, groups, seen, lo, hi = {}, {}, {}, nil, nil
  for _, row in ipairs(rs.rows) do
    local from, to = X.parse(row[si], show), X.parse(row[ei], show)
    if from and to and to >= from then
      local group = gi and C.text(row[gi]) or "tasks"
      if not seen[group] then
        seen[group] = true
        groups[#groups + 1] = group
      end
      tasks[#tasks + 1] = { label = C.text(row[li]), from = from, to = to, group = group }
      lo, hi = math.min(lo or from, from), math.max(hi or to, to)
    end
  end
  return tasks, groups, lo, hi
end

function M.render(rs, show, ctx)
  local tasks, groups, lo, hi = M.tasks(rs, show)
  if not lo then
    local msg = "(no tasks with a start and an end)"
    return {
      lines = { msg },
      hl = { { row = 0, col_s = 0, col_e = #msg, group = ctx.css:hl("note") } },
    }
  end
  lo, hi = X.range(show, lo, hi)
  local index, legend = {}, {}
  for i, name in ipairs(groups) do
    index[name] = i
    legend[i] = {
      label = name,
      group = C.color(ctx, show, i, nil, name),
      label_group = C.item_hl(ctx, "legend", i, "legend"),
    }
  end
  local axes = C.axes(show)
  local labels = {}
  for i, t in ipairs(tasks) do
    labels[i] = W.truncate(t.label, math.max(6, math.floor(ctx.width / 4)))
  end
  local spec = {
    xlabel = axes.xlabel,
    ylabel = axes.ylabel,
    ylabels = labels,
    height = #tasks,
    min_rows = #tasks,
    legend = #groups > 1 and legend or nil,
    legend_position = #groups > 1 and C.legend_position(ctx, #groups) or "none",
  }
  if
    spec.legend_position == "right"
    and #groups > #tasks
    and not ctx.css:get("legend")["--position"]
  then
    spec.legend_position = "bottom"
  end
  local cols = ctx.frame.plot_size(ctx, spec)
  local g = require("dbdash.render.charts.lib.grid").new(#tasks, cols)
  for r, t in ipairs(tasks) do
    local c0 = math.max(0, math.min(cols - 1, X.col_of(t.from, lo, hi, cols)))
    local c1 = math.max(c0, math.min(cols - 1, math.ceil((t.to - lo) / (hi - lo) * cols) - 1))
    for c = c0, c1 do
      g:put(r - 1, c, "█", legend[index[t.group]].group)
    end
  end
  spec.yticks = {}
  for i, l in ipairs(labels) do
    spec.yticks[i] = { row = i - 1, label = l }
  end
  -- marks over blank cells: a bar stays whole
  spec.xticks =
    X.with_marks(X.ticks(show, lo, hi, cols), X.draw_marks(g, X.marks(ctx, show), lo, hi, true))
  return ctx.frame.render(ctx, spec, g:output())
end

return M
