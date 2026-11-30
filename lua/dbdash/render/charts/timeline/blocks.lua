-- A timeline as rows of blocks, one row per thing, each cell in the color of the state the
-- thing is in at that time (a Grafana state timeline):
--         ┌──────────────────────────────┐
--     api │████████████▓▓▓▓██████████████│ ■ up
--      db │██████████████████████░░░░░░██│ ■ degraded
--         └──────────────────────────────┘ ■ down
--          09:00     12:00     15:00
-- A state is a series: series.<state> { color } colors it (else the palette's). A state
-- lasts until the thing's next row, its last until the latest time of the data; the same
-- state again is one span (show.merge: false keeps each row's, a column apart). The state
-- is written in its blocks when it fits (series value: text-align, text-overflow:
-- ellipsis writes it cut, display: none not at all); row { height } is a thing's lines.
local T = require("dbdash.render.charts.timeline.common")
local S = require("dbdash.render.charts.lib.states")
local X = require("dbdash.render.charts.lib.timeaxis")

local M = { name = "blocks" }

---The runs of a thing's cells: { from, to, span }, each cell in the span the middle of it
---is in; unmerged spans keep a blank column between them.
local function runs_of(th, lo, hi, cols, merge)
  local span = (hi - lo) / cols
  local owner = {}
  for c = 0, cols - 1 do
    local t = lo + (c + 0.5) * span
    for k, s in ipairs(th.spans) do
      if t >= s.from and (t < s.to or (s.to == s.from and c == X.col_of(s.from, lo, hi, cols))) then
        owner[c] = k
      end
    end
  end
  local runs, c = {}, 0
  while c < cols do
    local k = owner[c]
    if k then
      local e = c
      while e + 1 < cols and owner[e + 1] == k do
        e = e + 1
      end
      if not merge and e + 1 < cols and owner[e + 1] and e > c then
        e = e - 1
        owner[e + 1] = nil
      end
      runs[#runs + 1] = { from = c, to = e, span = th.spans[k] }
      c = e + 1
    else
      c = c + 1
    end
  end
  return runs
end

function M.render(rs, show, ctx)
  local things, states, lo, hi = T.rows(rs, show)
  if not lo then
    return S.empty(ctx)
  end
  lo, hi = X.range(show, lo, hi)
  local spec, index, legend, rh = S.spec(ctx, show, things, states)
  local cols = ctx.frame.plot_size(ctx, spec)
  local g = require("dbdash.render.charts.lib.grid").new(#things * rh, cols)
  local merge = require("dbdash.util.null").nn(show.merge) ~= false
  local texts = {} -- the values, written last (over the mark lines)
  for r, th in ipairs(things) do
    local runs = runs_of(th, lo, hi, cols, merge)
    for _, run in ipairs(runs) do
      local i = index[run.span.state]
      local group = legend[i].group
      for line = 0, rh - 1 do
        for x = run.from, run.to do
          g:put((r - 1) * rh + line, x, "█", group)
        end
      end
      texts[#texts + 1] = S.value_of(
        ctx,
        i,
        run.span.state,
        run.from,
        run.to,
        group,
        (r - 1) * rh + math.floor((rh - 1) / 2)
      )
    end
  end
  local mark_ticks = X.draw_marks(g, X.marks(ctx, show), lo, hi)
  S.write(g, texts)
  local out = g:output()
  vim.list_extend(mark_ticks, X.paint_areas(ctx, show, out, lo, hi, cols))
  spec.xticks = X.with_marks(X.ticks(show, lo, hi, cols), mark_ticks)
  return ctx.frame.render(ctx, spec, out)
end

return M
