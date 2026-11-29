-- A timeline as rows of blocks, one row per thing, each cell in the color of the state the
-- thing is in at that time (a Grafana state timeline):
--         ┌──────────────────────────────┐
--     api │████████████▓▓▓▓██████████████│ ■ up
--      db │██████████████████████░░░░░░██│ ■ degraded
--         └──────────────────────────────┘ ■ down
--          09:00     12:00     15:00
-- A state is a series: series.<state> { color } colors it (else the palette's). A state
-- lasts until the thing's next row, its last until the latest time of the data.
local T = require("dbdash.render.charts.timeline.common")
local X = require("dbdash.render.charts.lib.timeaxis")
local C = require("dbdash.render.charts.lib.common")
local W = require("dbdash.util.width")

local M = { name = "blocks" }

function M.render(rs, show, ctx)
  local things, states, lo, hi = T.rows(rs, show)
  if not lo then
    local msg = "(no rows with a time)"
    return {
      lines = { msg },
      hl = { { row = 0, col_s = 0, col_e = #msg, group = ctx.css:hl("note") } },
    }
  end
  lo, hi = X.range(show, lo, hi)
  local index, legend = {}, {}
  for i, st in ipairs(states) do
    index[st] = i
    legend[i] = {
      label = st,
      group = C.color(ctx, show, i, nil, st),
      label_group = C.item_hl(ctx, "legend", i, "legend"),
    }
  end
  local axes = C.axes(show)
  local labels = {}
  for i, th in ipairs(things) do
    labels[i] = W.truncate(th.label, math.max(6, math.floor(ctx.width / 4)))
  end
  local spec = {
    xlabel = axes.xlabel,
    ylabel = axes.ylabel,
    ylabels = labels,
    height = #things,
    min_rows = #things,
    legend = legend,
    legend_position = C.legend_position(ctx, #states),
  }
  -- beside the rows the legend has a line per state: more states than rows go under
  if
    spec.legend_position == "right"
    and #states > #things
    and not ctx.css:get("legend")["--position"]
  then
    spec.legend_position = "bottom"
  end
  local cols = ctx.frame.plot_size(ctx, spec)
  local g = require("dbdash.render.charts.lib.grid").new(#things, cols)
  local span = (hi - lo) / cols
  for r, th in ipairs(things) do
    for c = 0, cols - 1 do
      local t = lo + (c + 0.5) * span -- the middle of the cell
      for _, s in ipairs(th.spans) do
        if
          t >= s.from and (t < s.to or (s.to == s.from and c == X.col_of(s.from, lo, hi, cols)))
        then
          g:put(r - 1, c, "█", legend[index[s.state]].group)
        end
      end
    end
  end
  local yticks = {}
  for i, l in ipairs(labels) do
    yticks[i] = { row = i - 1, label = l }
  end
  spec.yticks = yticks
  spec.xticks =
    X.with_marks(X.ticks(show, lo, hi, cols), X.draw_marks(g, X.marks(ctx, show), lo, hi))
  return ctx.frame.render(ctx, spec, g:output())
end

return M
