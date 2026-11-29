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
local X = require("dbdash.render.charts.lib.timeaxis")
local C = require("dbdash.render.charts.lib.common")
local W = require("dbdash.util.width")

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

---The state written in a run of blocks (the i-th state's series > value) on line `row`, on
---the state's color: when it fits (text-overflow: ellipsis, cut), where text-align puts
---it; nil when it is not written.
local function value_of(ctx, run, i, group, row)
  local vs = C.item_style(ctx, "series", i, "value", "value")
  if vs.display == "none" then
    return nil
  end
  local room = run.to - run.from + 1
  local text = run.span.state
  if W.width(text) > room and vs["text-overflow"] == "ellipsis" then
    text = room >= 2 and W.truncate(text, room) or ""
  end
  local w = W.width(text)
  if w == 0 or w > room then
    return nil
  end
  local align, at = vs["text-align"], run.from
  if align == "right" then
    at = run.to - w + 1
  elseif align ~= "left" and align ~= "start" then
    at = run.from + math.floor((room - w) / 2)
  end
  local vg = require("dbdash.css.hl").group({
    color = vs.color or "DbDashText",
    ["background-color"] = group,
    ["font-weight"] = vs["font-weight"],
    ["text-decoration"] = "none",
  })
  return { row = row, col = at, text = text, group = vg }
end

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
  -- row { height }: the lines of each thing (Grafana's row height); the value on the middle
  local rh = math.max(1, tonumber(ctx.css:get("row").height) or 1)
  spec.height, spec.min_rows = #things * rh, #things * rh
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
      texts[#texts + 1] = value_of(ctx, run, i, group, (r - 1) * rh + math.floor((rh - 1) / 2))
    end
  end
  local yticks = {}
  for i, l in ipairs(labels) do
    yticks[i] = { row = (i - 1) * rh + math.floor((rh - 1) / 2), label = l }
  end
  spec.yticks = yticks
  spec.xticks =
    X.with_marks(X.ticks(show, lo, hi, cols), X.draw_marks(g, X.marks(ctx, show), lo, hi))
  for _, t in ipairs(texts) do
    local k = 0
    for ch in W.chars(t.text) do
      g:put(t.row, t.col + k, ch, t.group)
      k = k + 1
    end
  end
  return ctx.frame.render(ctx, spec, g:output())
end

return M
