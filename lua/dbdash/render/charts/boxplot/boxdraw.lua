-- Horizontal box plots drawn with box-drawing characters (after UnicodePlots):
--        ╷  ┌────┬───┐    ╷
--    A   ├──┤    │   ├────┤  •
--        ╵  └────┴───┘    ╵
-- Whiskers reach the furthest values within 1.5 IQR (show.whiskers: iqr), the extremes
-- (minmax), or two percentiles ([5, 95]); values beyond are outliers (outlier { display:
-- none } hides them). value { display: block } writes q1, the median and q3 under each box.
-- show.points (Plotly boxpoints): outliers (default), suspected (those past 3 IQR the
-- far-outlier element), all (every value on a line under its box) or none (whiskers to
-- the extremes). show.quartile_method: linear (default), exclusive or inclusive (Plotly).
-- chart { --notched } narrows the box at the median's confidence interval; mean { --sd }
-- marks the mean's standard deviation ‹ ›.
local N = require("dbdash.render.charts.lib.numbers")
local C = require("dbdash.render.charts.lib.common")
local nn = require("dbdash.util.null").nn

local M = { name = "boxdraw" }

---Quantile with linear interpolation (numpy's default).
local function quantile(sorted, q)
  local pos = (#sorted - 1) * q + 1
  local lo = math.floor(pos)
  local frac = pos - lo
  if lo >= #sorted then
    return sorted[#sorted]
  end
  return sorted[lo] + (sorted[lo + 1] - sorted[lo]) * frac
end
M.quantile = quantile

---The median of sorted[from..to].
local function median_of(sorted, from, to)
  if to < from then
    return nil
  end
  local n = to - from + 1
  local mid = from + math.floor((n - 1) / 2)
  return n % 2 == 1 and sorted[mid] or (sorted[mid] + sorted[mid + 1]) / 2
end

---The quartiles by `method` (Plotly quartilemethod): linear (interpolated, numpy's),
---exclusive (medians of the halves without the median) or inclusive (with it).
function M.quartiles(sorted, method)
  local n = #sorted
  local med = quantile(sorted, 0.5)
  if (method == "exclusive" or method == "inclusive") and n >= 2 then
    local half = math.floor(n / 2)
    local odd = n % 2 == 1
    local lo_to, hi_from = half, n - half + 1
    if odd and method == "inclusive" then
      lo_to, hi_from = half + 1, half + 1
    end
    return median_of(sorted, 1, lo_to) or med, med, median_of(sorted, hi_from, n) or med
  end
  return quantile(sorted, 0.25), med, quantile(sorted, 0.75)
end

---Five-number summary plus outliers (far: past 3 IQR), mean, standard deviation and the
---median's notch (1.57 IQR / √n). `whiskers`: "iqr" (1.5 IQR, default), "minmax", or
---{ lo_percentile, hi_percentile }; `method` the quartiles' (M.quartiles).
function M.stats(values, whiskers, method)
  table.sort(values)
  local q1, med, q3 = M.quartiles(values, method)
  local iqr = q3 - q1
  local lo_fence, hi_fence = q1 - 1.5 * iqr, q3 + 1.5 * iqr
  if whiskers == "minmax" then
    lo_fence, hi_fence = -math.huge, math.huge
  elseif type(whiskers) == "table" then
    lo_fence = quantile(values, (tonumber(whiskers[1]) or 5) / 100)
    hi_fence = quantile(values, (tonumber(whiskers[2]) or 95) / 100)
  end
  local wlo, whi, outliers, far, sum = nil, nil, {}, {}, 0
  for _, v in ipairs(values) do
    sum = sum + v
    if v < lo_fence or v > hi_fence then
      outliers[#outliers + 1] = v
      far[#outliers] = v < q1 - 3 * iqr or v > q3 + 3 * iqr
    else
      wlo = wlo and math.min(wlo, v) or v
      whi = whi and math.max(whi, v) or v
    end
  end
  local mean, sq = sum / #values, 0
  for _, v in ipairs(values) do
    sq = sq + (v - mean) ^ 2
  end
  local notch = 1.57 * iqr / math.sqrt(#values)
  return {
    sd = math.sqrt(sq / #values),
    notch = { med - notch, med + notch },
    far = far,
    q1 = q1,
    median = med,
    q3 = q3,
    wlo = wlo or q1,
    whi = whi or q3,
    min = values[1],
    max = values[#values],
    mean = mean,
    outliers = outliers,
    values = values,
    n = #values,
  }
end

---The values of each category (category_column, else one box of value_column), in the
---order they come, with their statistics, the range of all values and the values of each
---category, sorted (nil: no data).
---@return string[]? order, table[]? stats, number? lo, number? hi, number[][]? values
function M.groups(rs, show)
  local vi = C.col(rs, nn(show.value_column), "value_column")
  local ci = nn(show.category_column) and C.col(rs, show.category_column, "category_column")
  local groups, order = {}, {}
  for _, row in ipairs(rs.rows) do
    local v = C.num(row[vi])
    if v then
      local cat = ci and C.text(row[ci]) or tostring(nn(show.value_column))
      if not groups[cat] then
        groups[cat] = {}
        order[#order + 1] = cat
      end
      table.insert(groups[cat], v)
    end
  end
  if #order == 0 then
    return nil
  end
  local stats, values, lo, hi = {}, {}, nil, nil
  for i, cat in ipairs(order) do
    local whiskers = nn(show.points) == "none" and "minmax" or nn(show.whiskers)
    stats[i] = M.stats(groups[cat], whiskers, nn(show.quartile_method))
    values[i] = groups[cat] -- sorted by stats
    lo = math.min(lo or stats[i].min, stats[i].min)
    hi = math.max(hi or stats[i].max, stats[i].max)
  end
  return order, stats, lo, hi, values
end

---What both renderers draw on a box's middle line, as { value, ch, group }: its mean (+;
---mean { --sd }: ‹ › a standard deviation away) and its outliers (• and, show.points:
---suspected, ◆ past 3 IQR); and show.points: all's values, apart.
function M.marks(ctx, show, i, s, group)
  local out, points = {}, nil
  local show_means, g_mean = C.item_part(ctx, "series", i, "mean", group)
  if show_means then
    out[#out + 1] = { s.mean, "+", g_mean }
    if C.item_style(ctx, "series", i, "mean", "mean")["--sd"] == true then
      out[#out + 1] = { s.mean - s.sd, "‹", g_mean }
      out[#out + 1] = { s.mean + s.sd, "›", g_mean }
    end
  end
  local mode = nn(show.points) or "outliers"
  local show_outliers, g_out = C.item_part(ctx, "series", i, "outlier", group)
  local _, g_far = C.item_part(ctx, "series", i, "far-outlier", g_out)
  if show_outliers and mode ~= "none" then
    for k, v in ipairs(s.outliers) do
      local far = mode == "suspected" and s.far[k]
      out[#out + 1] = { v, far and "◆" or "•", far and g_far or g_out }
    end
  end
  if mode == "all" then
    local _, g_point = C.item_part(ctx, "series", i, "point", group)
    points = { values = s.values, group = g_point }
  end
  return out, points
end

---Box i on rows top..top+2 (`col` maps a value to its column): whiskers, box, median,
---its marks (M.marks), show.points: all's values on the next line, and q1, median, q3
---under them when its values show. chart { --notched }: ╲ ╱ at the median's notch.
local function draw_box(ctx, show, g, i, s, label, top, col)
  local group = C.color(ctx, show, i, nil, label)
  local box_values, g_value = C.item_part(ctx, "series", i, "value", ctx.css:hl("value"))
  local mid, bot = top + 1, top + 2
  local a, q1, m, q3, b = col(s.wlo), col(s.q1), col(s.median), col(s.q3), col(s.whi)
  for c = a + 1, q1 - 1 do
    g:put(mid, c, "─", group)
  end
  for c = q3 + 1, b - 1 do
    g:put(mid, c, "─", group)
  end
  for c = q1 + 1, q3 - 1 do
    g:put(top, c, "─", group)
    g:put(bot, c, "─", group)
  end
  -- (top, mid, bottom) of the whiskers' ends, the box's sides and the median
  for _, x in ipairs({
    { a, "╷", "├", "╵" },
    { b, "╷", "┤", "╵" },
    { q1, "┌", "┤", "└" },
    { q3, "┐", "├", "┘" },
    { m, "┬", "│", "┴" },
  }) do
    g:put(top, x[1], x[2], group)
    g:put(mid, x[1], x[3], group)
    g:put(bot, x[1], x[4], group)
  end
  if ctx.css:get()["--notched"] == true then
    for k, v in ipairs(s.notch) do
      local c = col(v)
      if c > q1 and c < q3 and c ~= m then
        g:put(top, c, k == 1 and "╲" or "╱", group)
        g:put(bot, c, k == 1 and "╱" or "╲", group)
      end
    end
  end
  local marks, points = M.marks(ctx, show, i, s, group)
  for _, mk in ipairs(marks) do
    g:put(mid, col(mk[1]), mk[2], mk[3])
  end
  if points then -- every value on the line under the box
    bot = bot + 1
    for _, v in ipairs(points.values) do
      g:put(bot, col(v), "·", points.group)
    end
  end
  if box_values then -- q1, median, q3 under the box, where they fit
    local used = -1
    for _, v in ipairs({ s.q1, s.median, s.q3 }) do
      local text = N.text(v, C.axes(show).ynumber)
      local start = math.max(col(v) - math.floor(#text / 2), used + 1)
      if start + #text <= g.cols then
        g:text(bot + 1, start, text, g_value)
        used = start + #text
      end
    end
  end
end

function M.render(rs, show, ctx)
  local axes = C.axes(show)
  local order, stats, lo, hi = M.groups(rs, show)
  if not order then
    return { lines = { "(no data to plot)" }, hl = {} }
  end
  ---@cast stats -nil
  ---@cast lo -nil
  ---@cast hi -nil
  lo, hi = C.limits(ctx, lo, hi, axes.xmin or axes.ymin, axes.xmax or axes.ymax, C.value_soft(axes))
  -- each box's value, outlier and mean elements (render/content/chart.lua); the values take
  -- a line under the boxes when any box shows them (hidden by the UA sheet)
  local show_values = false
  for i = 1, #order do
    show_values = show_values or (C.item_part(ctx, "series", i, "value"))
  end
  -- a box's lines: itself, show.points: all's values, its own values, else a blank one
  local extra = (nn(show.points) == "all" and 1 or 0) + (show_values and 1 or 0)
  local per = 3 + math.max(extra, 1)
  local rows = #order * per - (extra == 0 and 1 or 0)
  local spec = {
    xlabel = axes.xlabel or axes.ylabel,
    placement = axes.placement,
    ylabels = order,
    height = rows,
    min_rows = rows,
  }
  local cols = ctx.frame.plot_size(ctx, spec)
  local g = require("dbdash.render.charts.lib.grid").new(rows, cols)
  local function col(v)
    return math.floor((v - lo) / (hi - lo) * (cols - 1) + 0.5)
  end
  spec.yticks = {}
  for i, s in ipairs(stats) do
    draw_box(ctx, show, g, i, s, order[i], (i - 1) * per, col)
    spec.yticks[#spec.yticks + 1] = { row = (i - 1) * per + 1, label = order[i] }
  end
  local values, labels = ctx.ticks(lo, hi, math.max(2, math.min(8, math.floor(cols / 10))))
  spec.xticks = {}
  for i, v in ipairs(values) do
    spec.xticks[i] = { col = col(v), label = labels[i] }
  end
  return ctx.frame.render(ctx, spec, g:output())
end

return M
