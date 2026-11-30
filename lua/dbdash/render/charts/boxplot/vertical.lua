-- Vertical box plots (ECharts boxplot, one column per category):
--      ─┬─      whisker cap (whi)
--       │
--     ┌───┐     q3
--     ├───┤     median
--     └───┘     q1
--       │
--      ─┴─      whisker cap (wlo)
-- The options are those of boxdraw: show.whiskers, points, quartile_method; outlier,
-- far-outlier, point, mean and value elements; chart { --notched }, mean { --sd }.
local N = require("dbdash.render.charts.lib.numbers")
local C = require("dbdash.render.charts.lib.common")
local W = require("dbdash.util.width")
local boxdraw = require("dbdash.render.charts.boxplot.boxdraw")

local M = { name = "vertical" }

---Box i around column c (`row` maps a value to its row): whiskers with caps, box, median,
---mean and outliers, the median beside it when its values show.
local function draw_box(ctx, show, g, i, s, label, c, half, row)
  local group = C.color(ctx, show, i, nil, label)
  local show_values, g_value = C.item_part(ctx, "series", i, "value", ctx.css:hl("value"))
  local a, q1, m, q3, b = row(s.wlo), row(s.q1), row(s.median), row(s.q3), row(s.whi)
  for r = b + 1, q3 - 1 do
    g:put(r, c, "│", group)
  end
  for r = q1 + 1, a - 1 do
    g:put(r, c, "│", group)
  end
  for k = -half + 1, half - 1 do
    g:put(b, c + k, "─", group)
    g:put(a, c + k, "─", group)
  end
  g:put(b, c, "┬", group)
  g:put(a, c, "┴", group)
  for r = q3, q1 do
    g:put(r, c - half, "│", group)
    g:put(r, c + half, "│", group)
  end
  for k = -half + 1, half - 1 do
    g:put(q3, c + k, "─", group)
    g:put(q1, c + k, "─", group)
    g:put(m, c + k, "─", group)
  end
  g:put(q3, c - half, "┌", group)
  g:put(q3, c + half, "┐", group)
  g:put(q1, c - half, "└", group)
  g:put(q1, c + half, "┘", group)
  g:put(m, c - half, "├", group)
  g:put(m, c + half, "┤", group)
  if ctx.css:get()["--notched"] == true then -- ╲ ╱ at the median's notch
    for k, v in ipairs(s.notch) do
      local r = row(v)
      if r < q1 and r > q3 and r ~= m then
        g:put(r, c - half, k == 1 and "╱" or "╲", group)
        g:put(r, c + half, k == 1 and "╲" or "╱", group)
      end
    end
  end
  local marks, points = boxdraw.marks(ctx, show, i, s, group)
  for _, mk in ipairs(marks) do -- a standard deviation's marks across the whisker: –
    local ch = (mk[2] == "‹" or mk[2] == "›") and "–" or mk[2]
    g:put(row(mk[1]), c, ch, mk[3])
  end
  if points then -- every value in the column left of the box
    for _, v in ipairs(points.values) do
      g:put(row(v), c - half - 1, "·", points.group)
    end
  end
  if show_values then -- the median beside the box
    g:text(m, c + half + 2, N.text(s.median, C.axes(show).ynumber), g_value, true)
  end
end

function M.render(rs, show, ctx)
  local axes = C.axes(show)
  local order, stats, lo, hi = boxdraw.groups(rs, show)
  if not order then
    return { lines = { "(no data to plot)" }, hl = {} }
  end
  ---@cast stats -nil
  ---@cast lo -nil
  ---@cast hi -nil
  lo, hi = C.limits(ctx, lo, hi, axes.ymin, axes.ymax, axes.ysoft)
  local spec = {
    xlabel = axes.xlabel,
    ylabel = axes.ylabel,
    placement = axes.placement,
    height = ctx.plot_height,
  }
  local _, labels = C.y_ticks(ctx, lo, hi, 15, axes.ynumber)
  spec.ylabels = labels
  local _, rows = ctx.frame.plot_size(ctx, spec)
  spec.yticks, spec.ylabels = C.y_ticks(ctx, lo, hi, rows, axes.ynumber)
  local cols
  cols, rows = ctx.frame.plot_size(ctx, spec)
  local g = require("dbdash.render.charts.lib.grid").new(rows, cols)
  local function row(v)
    return rows - 1 - math.floor((v - lo) / (hi - lo) * (rows - 1) + 0.5)
  end
  local slot = math.max(5, math.floor(cols / #order))
  local half = math.max(1, math.min(3, math.floor((slot - 2) / 2)))
  spec.xticks = {}
  for i, s in ipairs(stats) do
    local c = (i - 1) * slot + math.floor(slot / 2)
    draw_box(ctx, show, g, i, s, order[i], c, half, row)
    spec.xticks[i] = { col = c, label = W.truncate(order[i], slot - 1) }
  end
  return ctx.frame.render(ctx, spec, g:output())
end

return M
