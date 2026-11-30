-- Gantt bars: a row per task, its bar from its start to its end on a time axis, in the
-- color of its group (series_column):
--            ┌────────────────────────────────────┐
--     design │██████████                          │ ■ plan
--      build │        ███████████████┆            │ ■ make
--       test │                    ███┆█████       │
--            └────────────────────────────────────┘
--             11-02    11-09   today   11-23
-- A group is a series: series.<group> { color }, else the palette's; a task's own element
-- (task.<status>, task[name=...]) wins. progress_column (0 to 1) fills the done part (█,
-- the rest ▒; progress { color }), a task that ends when it starts is a milestone (◆).
-- mark_lines at times (`now`: today) are columns of ┆.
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
---@field progress number? the share done, 0 to 1
---@field status string? its class (status_column)

---The tasks in row order (rows whose start or end is not a time, or ends before it
---starts, are left out), the groups in order of appearance, and the time range.
---@return dbdash.render.charts.gantt.Task[] tasks, string[] groups, number? lo, number? hi
function M.tasks(rs, show)
  local li = C.col(rs, nn(show.label_column), "label_column")
  local si = C.col(rs, nn(show.start_column), "start_column")
  local ei = C.col(rs, nn(show.end_column), "end_column")
  local gi = nn(show.series_column) and C.col(rs, show.series_column, "series_column")
  local pi = nn(show.progress_column) and C.col(rs, show.progress_column, "progress_column")
  local sti = nn(show.status_column) and C.col(rs, show.status_column, "status_column")
  local tasks, groups, seen, lo, hi = {}, {}, {}, nil, nil
  for _, row in ipairs(rs.rows) do
    local from, to = X.parse(row[si], show), X.parse(row[ei], show)
    if from and to and to >= from then
      local group = gi and C.text(row[gi]) or "tasks"
      if not seen[group] then
        seen[group] = true
        groups[#groups + 1] = group
      end
      local p = pi and C.num(row[pi])
      local status = sti and row[sti] ~= nil and row[sti] ~= vim.NIL and C.text(row[sti]) or nil
      tasks[#tasks + 1] = {
        label = C.text(row[li]),
        from = from,
        to = to,
        group = group,
        progress = p and math.max(0, math.min(1, p)) or nil,
        status = status ~= "" and status or nil,
      }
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
    placement = axes.placement,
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
  local find = require("dbdash.render.content.find")
  local style, css = require("dbdash.css.style"), require("dbdash.css")
  ---The group of a node when it sets its own color, else `fallback`.
  local function own(node, fallback)
    return node and style.get(node).color and css.hl_of(node) or fallback
  end
  for r, t in ipairs(tasks) do
    local node = find.item(ctx.css.node, "tasks", r)
    local group = own(node, legend[index[t.group]].group)
    local c0 = math.max(0, math.min(cols - 1, X.col_of(t.from, lo, hi, cols)))
    if t.to == t.from then
      g:put(r - 1, c0, "◆", own(find.child(node, "milestone"), group))
    else
      local c1 = math.max(c0, math.min(cols - 1, math.ceil((t.to - lo) / (hi - lo) * cols) - 1))
      local done = t.progress and (c0 + math.floor((c1 - c0 + 1) * t.progress + 0.5) - 1) or c1
      local done_group = own(find.child(node, "progress"), group)
      for c = c0, c1 do
        if c <= done then
          g:put(r - 1, c, "█", t.progress and done_group or group)
        else
          g:put(r - 1, c, "▒", group)
        end
      end
    end
  end
  spec.yticks = {}
  for i, l in ipairs(labels) do
    spec.yticks[i] = { row = i - 1, label = l }
  end
  -- marks over blank cells: a bar stays whole
  local mark_ticks = X.draw_marks(g, X.marks(ctx, show), lo, hi, true)
  local out = g:output()
  vim.list_extend(mark_ticks, X.paint_areas(ctx, show, out, lo, hi, cols))
  spec.xticks = X.with_marks(X.ticks(show, lo, hi, cols), mark_ticks)
  return ctx.frame.render(ctx, spec, out)
end

return M
