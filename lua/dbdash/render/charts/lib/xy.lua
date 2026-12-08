-- XY plots on a pixel canvas: line, area, scatter and bubble (:help dbdash-charts).
--
-- Options after Chart.js / ECharts: show.nulls (C.nulls: gap, zero, connect),
-- axes.*.scale (log), axes.*.ticks (how many), mark_lines (reference lines: value, mean,
-- min, max), mark_points (max, min), show.stacked (area: true, percent, or stream: the
-- stack centered on zero, ECharts themeRiver; series-label { display: block } the series'
-- names at their widest, chart { --boundary-gap } room over and under),
-- show.trend_line: linear, show.size_range (bubble radii); scatter and bubble:
-- label_column (each point's text), color_by_column (each point's color by its value along
-- chart { --color-scale, --color-scheme }, a scale under the chart; Plotly marker.color),
-- series { --lines: true } (the points joined in their order; Plotly mode lines+markers).
-- Appearance (CSS): series { curve: step | step-before | step-after | step-middle, fill,
-- color } (series:nth-child(N), series.<name>), point { display, content (a marker
-- character) }, grid.x / grid.y { display: block } (grid lines).
local N = require("dbdash.render.charts.lib.numbers")
local C = require("dbdash.render.charts.lib.common")
local W = require("dbdash.util.width")

local M = {}

local nn = require("dbdash.util.null").nn

---Category axis labels: evenly spaced so they do not collide.
local function category_ticks(labels, cols, n)
  local maxw = 1
  for _, l in ipairs(labels) do
    maxw = math.max(maxw, W.width(l))
  end
  local fit = math.max(1, math.floor(cols / (maxw + 2)))
  local step = math.max(1, math.ceil(n / fit))
  local ticks = {}
  for i = 1, n, step do
    local col = n == 1 and math.floor(cols / 2) or math.floor((i - 1) / (n - 1) * (cols - 1) + 0.5)
    ticks[#ticks + 1] = { col = col, label = labels[i], value = i }
  end
  return ticks
end

---Ticks of a numeric x axis from lo to hi in the coordinates of `scale` (lib/scales).
local function numeric_ticks(ctx, lo, hi, cols, xnumber, count, scale)
  scale = scale or require("dbdash.render.charts.lib.scales").of("linear")
  local values, labels =
    scale.ticks(ctx, lo, hi, count or math.max(2, math.min(8, math.floor(cols / 10))))
  local ticks = {}
  for i, v in ipairs(values) do
    local col = math.floor((v - lo) / (hi - lo) * (cols - 1) + 0.5)
    local label = N.custom(xnumber) and N.text(scale.inv(v), xnumber) or labels[i]
    ticks[#ticks + 1] = { col = col, label = label, value = v }
  end
  return ticks
end
M.numeric_ticks = numeric_ticks

---@class dbdash.render.PlotPoint
---@field x number
---@field y number
---@field size number?
---@field text string?
---@field brk boolean? a gap in the line before this point
---@field label string? its x as the result has it (its datum's)

---@class dbdash.render.PlotSeries
---@field label string
---@field group string
---@field points dbdash.render.PlotPoint[]
---@field column string? its column (y_columns)
---@field stack string? its stack (y_columns' stack_group; stacked: the others' of it)
---@field below integer? the series it is stacked on
---@field floor { x: number, y: number }[]? stacked: stream: the first's bottom edge
---@field hidden boolean? series { display: none }: no points, not in the legend
---@field kept table[]? its points when hidden (the axes when no series shows)

---Collect the series to plot.
---@return dbdash.render.PlotSeries[] series
---@return dbdash.render.XAxis xaxis
local function collect(rs, show, ctx, kind)
  local series = {}
  if kind == "scatter" or kind == "bubble" then
    local xi = C.col(rs, nn(show.x_column), "x_column")
    local yi = C.col(rs, nn(show.y_column), "y_column")
    local si = nn(show.size_column) and C.col(rs, show.size_column, "size_column")
    local ci = nn(show.color_column) and C.col(rs, show.color_column, "color_column")
    local li = nn(show.label_column) and C.col(rs, show.label_column, "label_column")
    local vi = nn(show.color_by_column) and C.col(rs, show.color_by_column, "color_by_column")
    local by_cat, order = {}, {}
    local is_time = C.is_time(rs, xi, show)
    for _, row in ipairs(rs.rows) do
      local x = is_time and C.time_of(row[xi], show) or (not is_time and C.num(row[xi])) or nil
      local y = C.num(row[yi])
      if x and y then
        local cat = ci and C.text(row[ci]) or ""
        if not by_cat[cat] then
          by_cat[cat] = {}
          order[#order + 1] = cat
        end
        table.insert(by_cat[cat], {
          x = x,
          y = y,
          label = C.text(row[xi]),
          size = si and C.num(row[si]) or nil,
          text = li and C.text(row[li]) or nil,
          cv = vi and C.num(row[vi]) or nil,
        })
      end
    end
    for i, cat in ipairs(order) do
      series[i] = {
        label = cat ~= "" and cat or nn(show.y_column),
        group = C.color(ctx, show, i, nil, cat),
        points = by_cat[cat],
      }
    end
    return series, { numeric = true, time = is_time }
  end

  if nn(show.series_column) then -- long data: one series per value of series_column
    local xaxis, long = C.long(rs, show)
    for i, s in ipairs(long) do
      if xaxis.numeric then
        table.sort(s.points, function(a, b)
          return a.x < b.x
        end)
      end
      series[i] =
        { label = s.label, group = C.color(ctx, show, i, nil, s.label), points = s.points }
    end
    return series, xaxis
  end
  local nulls = C.nulls(show)
  local xaxis = C.x_axis(rs, show)
  for i, s in ipairs(C.series(rs, show)) do
    local pts, gap = {}, false
    for r, row in ipairs(rs.rows) do
      local x, y = xaxis.values[r], C.num(row[s.index])
      if x and not y and nulls == "zero" then
        y = 0
      end
      if x and y then
        local below, above = C.error_of(s, row)
        local sign = s.negative and -1 or 1 -- transform: negative mirrors it
        pts[#pts + 1] = {
          x = x,
          y = sign * y,
          value = y,
          label = xaxis.labels[r],
          brk = gap or nil,
          elo = below and sign * (y - below),
          ehi = above and sign * (y + above),
        }
        gap = false
      elseif x and nulls == "gap" and #pts > 0 then
        gap = true -- Chart.js spanGaps: false: a NULL breaks the line
      end
    end
    if xaxis.numeric then
      table.sort(pts, function(a, b)
        return a.x < b.x
      end)
    end
    series[i] = {
      label = s.label,
      column = s.column,
      stack = s.stack,
      group = C.color(ctx, show, i, nil, s.label),
      points = pts,
    }
  end
  return series, xaxis
end

---Interpolated y of a polyline at x (points sorted by x), or nil outside.
local function interp(points, x)
  for i = 1, #points - 1 do
    local a, b = points[i], points[i + 1]
    if x >= a.x and x <= b.x then
      if b.x == a.x then
        return b.y
      end
      return a.y + (b.y - a.y) * (x - a.x) / (b.x - a.x)
    end
  end
  if #points == 1 and points[1].x == x then
    return points[1].y
  end
end

---Least-squares line y = a + b x through the points, or nil.
local function regression(pts)
  local n, sx, sy, sxx, sxy = #pts, 0, 0, 0, 0
  if n < 2 then
    return nil
  end
  for _, p in ipairs(pts) do
    sx, sy, sxx, sxy = sx + p.x, sy + p.y, sxx + p.x * p.x, sxy + p.x * p.y
  end
  local d = n * sxx - sx * sx
  if d == 0 then
    return nil
  end
  local b = (n * sxy - sx * sy) / d
  return (sy - b * sx) / n, b
end

---Draw one segment a -> b, stepped or straight.
local function segment(canvas, a, b, mode, group, dash)
  if not mode then
    canvas:line(a.x, a.y, b.x, b.y, group, dash)
  elseif mode == "after" then
    canvas:line(a.x, a.y, b.x, a.y, group, dash)
    canvas:line(b.x, a.y, b.x, b.y, group, dash)
  elseif mode == "middle" then
    local m = (a.x + b.x) / 2
    canvas:line(a.x, a.y, m, a.y, group, dash)
    canvas:line(m, a.y, m, b.y, group, dash)
    canvas:line(m, b.y, b.x, b.y, group, dash)
  else -- true / "before": the value changes at the start of the step
    canvas:line(a.x, a.y, a.x, b.y, group, dash)
    canvas:line(a.x, b.y, b.x, b.y, group, dash)
  end
end

---A text label in the canvas at (row, col), moved left so it fits.
local function label_at(canvas, row, col, text, group)
  col = math.max(0, math.min(col, canvas.cols - W.width(text)))
  canvas:text(row, col, text, group)
end

---The values as plotted: the real ones kept (p.real, and every y for marks), stacked
---(cumulative, or each x summing to 100), in the axes' scales' coordinates (lib/scales:
---a log scale drops values not above zero).
---@return number[] all_y the real values
local function plotted_values(series, stacked, ys, xs)
  local all_y = {}
  for _, s in ipairs(series) do
    for _, p in ipairs(s.points) do
      all_y[#all_y + 1] = p.y
      p.real = p.y
      p.value = p.value or p.y -- its value (transform: negative draws -value)
    end
  end
  local total = {} -- each stack's sum at each x
  for _, s in ipairs(series) do
    local t = total[s.stack or ""] or {}
    total[s.stack or ""] = t
    for _, p in ipairs(s.points) do
      t[p.x] = (t[p.x] or 0) + p.y
    end
  end
  if stacked == "percent" then -- every x of a stack sums to 100 (ECharts 100% stacking)
    for _, s in ipairs(series) do
      local t = total[s.stack or ""]
      for _, p in ipairs(s.points) do
        p.y = t[p.x] ~= 0 and p.y / t[p.x] * 100 or 0
      end
    end
  end
  if stacked then -- cumulative values on the series below in its stack (stack_group)
    local last = {}
    for i, s in ipairs(series) do
      local j = last[s.stack or ""]
      if j then
        s.below = j
        for _, p in ipairs(s.points) do
          local b = interp(series[j].points, p.x) or 0
          p.base = b
          p.y = p.y + b
        end
      end
      last[s.stack or ""] = i
    end
  end
  if stacked == "stream" then -- each x's stack moved down by half its sum: centered on 0
    for _, s in ipairs(series) do
      local t = total[s.stack or ""]
      if not s.below then
        s.floor = {}
      end
      for _, p in ipairs(s.points) do
        local half = (t[p.x] or 0) / 2
        p.y = p.y - half
        p.base = (p.base or 0) - half
        if s.floor then
          s.floor[#s.floor + 1] = { x = p.x, y = -half }
        end
      end
    end
  end
  if ys.name ~= "linear" or xs.name ~= "linear" then
    for _, s in ipairs(series) do
      local kept = {}
      for _, p in ipairs(s.points) do
        p.y = ys.fwd(p.y)
        p.x = xs.fwd(p.x)
        if p.x and p.y then
          kept[#kept + 1] = p
        end
      end
      s.points = kept
    end
  end
  return all_y
end

---The plot's ranges (plot.xlo, xhi, ylo, yhi) from the data and the axes' limits; false
---when there is nothing to plot.
local function ranges(plot, axes)
  local xlo, xhi, ylo, yhi
  local any = false
  for _, s in ipairs(plot.series) do
    any = any or #s.points > 0
  end
  for _, s in ipairs(plot.series) do
    -- every series turned off: the axes of their data, empty (ECharts), the legend to turn
    -- one on again
    for _, p in ipairs(any and s.points or s.kept or s.points) do
      xlo = math.min(xlo or p.x, p.x)
      xhi = math.max(xhi or p.x, p.x)
      -- an error bar's ends too; a stream's bottom edge
      ylo = math.min(ylo or p.y, p.y, p.elo or p.y, plot.stacked == "stream" and p.base or p.y)
      yhi = math.max(yhi or p.y, p.y, p.ehi or p.y)
    end
  end
  if not xlo then
    return false
  end
  local ys, xs = plot.ys, plot.xs
  if plot.kind == "area" and ys.name ~= "log" then
    ylo, yhi = math.min(ylo, 0), math.max(yhi, 0)
  end
  if ys.rounds then -- whole steps (powers of ten) in the scale's coordinates
    ylo = axes.ymin and ys.fwd(axes.ymin) or math.floor(ylo)
    yhi = axes.ymax and ys.fwd(axes.ymax) or math.ceil(yhi)
    if ylo == yhi then
      yhi = ylo + 1
    end
  else
    ylo, yhi = C.limits(plot.ctx, ylo, yhi, axes.ymin, axes.ymax, axes.ysoft)
  end
  if plot.xaxis.time then -- min_value / max_value are times (or now)
    xlo, xhi = require("dbdash.render.charts.lib.timeaxis").range(plot.show, xlo, xhi)
  elseif plot.xaxis.numeric then
    if xs.rounds then
      xlo = axes.xmin and xs.fwd(axes.xmin) or math.floor(xlo)
      xhi = axes.xmax and xs.fwd(axes.xmax) or math.ceil(xhi)
    else
      local soft = axes.xsoft
      xlo = math.min(xlo, soft.min or xlo)
      xhi = math.max(xhi, soft.max or xhi)
      xlo, xhi = axes.xmin or xlo, axes.xmax or xhi
    end
    if xlo == xhi then
      xlo, xhi = xlo - 1, xhi + 1
    end
  elseif xlo == xhi then
    xlo, xhi = xlo - 0.5, xhi + 0.5
  end
  if plot.stacked == "stream" then -- chart { --boundary-gap }: room over and under it
    local gap = (plot.ctx.css:get()["--boundary-gap"] or 0.05) * (yhi - ylo)
    ylo, yhi = ylo - gap, yhi + gap
  end
  plot.xlo, plot.xhi, plot.ylo, plot.yhi = xlo, xhi, ylo, yhi
  return true
end

---The frame's spec (labels, legend, ticks) and the plot's size in cells.
---@return table spec, integer cols, integer rows
local function frame_spec(plot, axes)
  local ctx = plot.ctx
  local legend, values = {}, {} -- the shown series, their real values for the calcs
  for i, s in ipairs(plot.series) do
    if not s.hidden then
      local v = {}
      for _, p in ipairs(s.points) do
        v[#v + 1] = p.value
      end
      values[#values + 1] = v
      legend[#legend + 1] =
        { label = s.label, group = s.group, label_group = C.item_hl(ctx, "legend", i, "legend") }
    elseif C.off(ctx, i) then
      values[#values + 1] = {}
      legend[#legend + 1] = C.off_entry(ctx, i, s.label)
    end
  end
  local spec = {
    xlabel = axes.xlabel,
    ylabel = axes.ylabel,
    placement = axes.placement,
    legend = legend,
    legend_calcs = C.legend_calcs(plot.show, legend, values, axes.ynumber),
    legend_position = C.legend_position(ctx, #legend),
    height = ctx.plot_height,
  }
  -- Size the margin with a first set of tick labels, then compute the real ticks.
  local ylo, yhi = plot.ylo, plot.yhi
  local _, labels = C.y_ticks(ctx, ylo, yhi, 15, axes.ynumber, axes.yticks, plot.ys)
  spec.ylabels = labels
  local _, rows = ctx.frame.plot_size(ctx, spec)
  local yticks
  yticks, spec.ylabels = C.y_ticks(ctx, ylo, yhi, rows, axes.ynumber, axes.yticks, plot.ys)
  spec.yticks = yticks
  local cols
  cols, rows = ctx.frame.plot_size(ctx, spec)
  local xaxis = plot.xaxis
  if xaxis.time then -- round times in the machine's zone (lib/timeaxis)
    spec.xticks =
      require("dbdash.render.charts.lib.timeaxis").ticks(plot.show, plot.xlo, plot.xhi, cols)
  elseif xaxis.numeric then
    spec.xticks = numeric_ticks(ctx, plot.xlo, plot.xhi, cols, axes.xnumber, axes.xticks, plot.xs)
  else
    spec.xticks = category_ticks(xaxis.labels, cols, #xaxis.labels)
  end
  if plot.xs.reverse then -- the axis from its end (the ticks left to right again)
    local flipped = {}
    for k = #spec.xticks, 1, -1 do
      local t = spec.xticks[k]
      t.col = cols - 1 - t.col
      flipped[#flipped + 1] = t
    end
    spec.xticks = flipped
  end
  return spec, cols, rows
end

---Grid lines (Chart.js grid.display), drawn first so the data is drawn over them.
local function draw_grid(plot, spec)
  local ctx, canvas = plot.ctx, plot.canvas
  local grid_hl = ctx.css:hl("grid")
  if ctx.css:get("grid", { classes = { "y" } }).display ~= "none" then
    for _, t in ipairs(spec.yticks or {}) do
      local py = (canvas.rows - 1 - t.row) * canvas.px_y + math.floor(canvas.px_y / 2)
      for px = 0, canvas:width_px() - 1, 4 do
        canvas:pixel(px, py, grid_hl)
      end
    end
  end
  if ctx.css:get("grid", { classes = { "x" } }).display ~= "none" then
    for _, t in ipairs(spec.xticks or {}) do
      local px = t.col * canvas.px_x + math.floor(canvas.px_x / 2)
      for py = 0, canvas:height_px() - 1, 4 do
        canvas:pixel(px, py, grid_hl)
      end
    end
  end
end

---A point: its marker character (the series' point element's content), else a dot.
local function draw_point(canvas, p, marker, group)
  if marker then
    local row, col = canvas:cell_of(p.x, p.y)
    canvas:text(row, col, marker, group)
  else
    canvas:point(p.x, p.y, group)
  end
end

---A point's text (label_column) right of it, when it fits.
local function draw_text(canvas, p, group)
  if p.text then
    local col = math.floor(canvas:to_px(p.x) / canvas.px_x) + 1
    local row = canvas.rows - 1 - math.floor(canvas:to_py(p.y) / canvas.px_y)
    if col + W.width(p.text) <= canvas.cols then
      canvas:text(row, col, p.text, group)
    end
  end
end

---Bubbles: circles by size (show.size_range: radii in canvas pixels), the point, its text.
local function draw_bubbles(plot, s, marker)
  local canvas, size_range = plot.canvas, nn(plot.show.size_range)
  local smax = 0
  for _, ss in ipairs(plot.series) do
    for _, p in ipairs(ss.points) do
      smax = math.max(smax, math.abs(p.size or 0))
    end
  end
  local rmax = math.max(1, math.min(canvas.px_x * 3, canvas.px_y * 2))
  local function radius(f)
    if type(size_range) == "table" then -- Chart.js radius range, in canvas pixels
      local lo, hi = tonumber(size_range[1]) or 1, tonumber(size_range[2]) or rmax
      return lo + (hi - lo) * f
    end
    return math.max(1, f * rmax)
  end
  for _, p in ipairs(s.points) do
    local f = smax > 0 and p.size and math.sqrt(math.abs(p.size) / smax) or 0
    local group = plot.color_of(p, s)
    canvas:circle(p.x, p.y, radius(f), group)
    draw_point(canvas, p, marker, group)
    draw_text(canvas, p, group)
  end
end

---The area under series `si` down to the one below it (stacked) or zero, pixel column by
---pixel column.
---The x of pixel column `px` (a reversed axis from its end).
local function x_at_px(plot, px)
  local f = px / math.max(1, plot.canvas:width_px() - 1)
  if plot.xs.reverse then
    f = 1 - f
  end
  return plot.xlo + (plot.xhi - plot.xlo) * f
end

---The pixel columns from x a to x b, in order.
local function px_range(canvas, a, b)
  local p1, p2 = math.floor(canvas:to_px(a) + 0.5), math.floor(canvas:to_px(b) + 0.5)
  return math.min(p1, p2), math.max(p1, p2)
end

local function fill_area(plot, si)
  local canvas, pts = plot.canvas, plot.series[si].points
  if #pts == 0 then
    return
  end
  local group = plot.series[si].group
  local px_lo, px_hi = px_range(canvas, pts[1].x, pts[#pts].x)
  for px = px_lo, px_hi do
    local x = x_at_px(plot, px)
    local y = interp(pts, x)
    if y then
      local base = 0
      local below = plot.stacked and plot.series[si].below
      if below then
        base = interp(plot.series[below].points, x) or 0
      elseif plot.series[si].floor then -- stream: the stack's bottom edge
        base = interp(plot.series[si].floor, x) or 0
      end
      local top = math.floor(canvas:to_py(y) + 0.5)
      local bottom = math.floor(canvas:to_py(math.max(base, plot.ylo)) + 0.5)
      for py = math.min(bottom, top), math.max(bottom, top) do -- below zero too
        canvas:pixel(px, py, group)
      end
    end
  end
end

---show.fill_between (Grafana fillBelowTo): [a, b] or [[a, b], ...], series labels or
---columns: each pair's space filled in a's color, where both have values (under the lines).
local function draw_fill_between(plot)
  local pairs_ = nn(plot.show.fill_between) or {}
  if #pairs_ > 0 and type(pairs_[1]) ~= "table" then
    pairs_ = { pairs_ }
  end
  local function find(name)
    for _, s in ipairs(plot.series) do
      if s.label == tostring(name) or s.column == tostring(name) then
        return s
      end
    end
    require("dbdash.util.error").raise(
      "render",
      ("fill_between: no series '%s'"):format(tostring(name))
    )
  end
  local canvas = plot.canvas
  for _, pr in ipairs(pairs_) do
    local a, b = find(pr[1]), find(pr[2])
    if #a.points > 0 and #b.points > 0 and not a.hidden and not b.hidden then
      local lo = math.max(a.points[1].x, b.points[1].x)
      local hi = math.min(a.points[#a.points].x, b.points[#b.points].x)
      local px_lo, px_hi = px_range(canvas, lo, hi)
      for px = px_lo, px_hi do
        local x = x_at_px(plot, px)
        local ya, yb = interp(a.points, x), interp(b.points, x)
        if ya and yb then
          local p1, p2 = canvas:to_py(math.min(ya, yb)), canvas:to_py(math.max(ya, yb))
          for py = math.floor(math.min(p1, p2) + 0.5), math.floor(math.max(p1, p2) + 0.5) do
            canvas:pixel(px, py, a.group)
          end
        end
      end
    end
  end
end

local CURVE = {
  step = "before",
  ["step-before"] = "before",
  ["step-after"] = "after",
  ["step-middle"] = "middle",
}

---Series `si`: its points (scatter), bubbles, or lines (filled for areas, stepped by the
---series' curve) with their points; and its trend line (show.trend_line).
---Whether the cells row, from col on, `w` wide are free of text.
local function free(canvas, row, col, w)
  for c = col, col + w - 1 do
    if canvas.texts[row * canvas.cols + c] then
      return false
    end
  end
  return true
end

---A line or area series' labels (ECharts label, endLabel): series > value { display:
---block } writes each point's value over it (under it on the top row), end-label the
---series' name after its last point; over free cells only.
local function draw_labels(plot, si)
  local ctx, canvas, s = plot.ctx, plot.canvas, plot.series[si]
  if plot.kind ~= "line" and plot.kind ~= "area" then
    return
  end
  local shown, vg = C.item_part(ctx, "series", si, "value", s.group)
  if shown then
    for _, p in ipairs(s.points) do
      local row, col = canvas:cell_of(p.x, p.y)
      local text = N.text(p.value, plot.ynumber)
      local w = W.width(text)
      local r = row > 0 and row - 1 or row + 1
      local c = math.max(0, math.min(canvas.cols - w, col - math.floor(w / 2)))
      if r < canvas.rows and free(canvas, r, c, w) then
        canvas:text(r, c, text, vg)
      end
    end
  end
  local last = s.points[#s.points]
  local eshown, eg = C.item_part(ctx, "series", si, "end-label", s.group)
  if eshown and last then
    local row, col = canvas:cell_of(last.x, last.y)
    local w = W.width(s.label)
    local c = math.max(0, math.min(canvas.cols - w, col + 1))
    if free(canvas, row, c, w) then
      canvas:text(row, c, s.label, eg)
    end
  end
end

---The regions of a series' points (its element, each point's datum); a cell is the last
---drawn's (as its color).
local function point_hits(plot, si)
  local canvas, s = plot.canvas, plot.series[si]
  local node = require("dbdash.render.content.find").item(plot.ctx.css.node, "series", si)
  if not node then
    return
  end
  local ynumber = C.axes(plot.show).ynumber
  for _, p in ipairs(s.points) do
    local row, col = canvas:cell_of(p.x, p.y)
    local key = row * canvas.cols + col
    local value = p.value or p.y
    local text = N.text(value, ynumber)
    plot.hit_cells[key] = plot.hit_cells[key] or #plot.hits + 1
    plot.hits[plot.hit_cells[key]] = {
      row_s = row,
      row_e = row,
      x = col,
      width = 1,
      node = node,
      datum = {
        series = s.label,
        x = p.label,
        time = plot.xaxis.time and p.x or nil, -- (zooming at it: lib/zoom.lua)
        y = value,
        value = value,
        size = p.size,
        text = p.text,
        title = ("%s\n%s: %s"):format(s.label, p.label or "", text)
          .. (p.size and ("\nsize: %s"):format(N.text(p.size)) or ""),
      },
    }
  end
end

local function draw_series(plot, si)
  local ctx, canvas, kind = plot.ctx, plot.canvas, plot.kind
  local s = plot.series[si]
  local pts = s.points
  point_hits(plot, si)
  local sc = C.item_style(ctx, "series", si, "series")
  -- point markers, each series' own point element: content is the marker character; on
  -- lines and areas they show with display: block (hidden by the UA sheet), scatter and
  -- bubble always draw them
  local point = C.item_style(ctx, "series", si, "point", "point")
  local show_points = point.display ~= "none"
  local marker = point.content
  if kind == "line" or kind == "area" then
    marker = show_points and marker or nil
  end
  if (kind == "scatter" or kind == "bubble") and sc["--lines"] == true then
    for i = 1, #pts - 1 do -- in their order (Plotly mode: lines+markers)
      segment(canvas, pts[i], pts[i + 1], CURVE[sc["--curve"]], s.group, sc["--dash"])
    end
  end
  if kind == "scatter" then
    for _, p in ipairs(pts) do
      draw_point(canvas, p, marker, plot.color_of(p, s))
      draw_text(canvas, p, plot.color_of(p, s))
    end
  elseif kind == "bubble" then
    draw_bubbles(plot, s, marker)
  else
    if kind == "area" or sc["--fill"] == true then
      fill_area(plot, si)
    end
    for i = 1, #pts - 1 do
      if not pts[i + 1].brk then
        local group = plot.color_of(pts[i + 1], s)
        segment(canvas, pts[i], pts[i + 1], CURVE[sc["--curve"]], group, sc["--dash"])
      end
    end
    if marker or #pts == 1 or show_points then
      for _, p in ipairs(pts) do
        draw_point(canvas, p, marker, plot.color_of(p, s))
      end
    end
  end
  draw_labels(plot, si)
  -- error bars (series > errorbar): a vertical line through each point, its error's span
  local shown, eg = C.item_part(ctx, "series", si, "errorbar", ctx.css:hl("errorbar"))
  if shown then
    for _, p in ipairs(pts) do
      if p.elo and p.ehi then
        canvas:line(p.x, p.elo, p.x, p.ehi, eg)
      end
    end
  end
  if nn(plot.show.trend_line) == "linear" then -- ECharts regression: a dashed fit per series
    local a, b = regression(pts)
    if a then
      canvas:line(plot.xlo, a + b * plot.xlo, plot.xhi, a + b * plot.xhi, s.group, 2)
    end
  end
end

---A stream's series' names (series-label { display: block }; ECharts themeRiver label):
---each in the middle of its band where the band is widest.
local function draw_series_labels(plot)
  if plot.stacked ~= "stream" then
    return
  end
  local ctx, canvas = plot.ctx, plot.canvas
  for si, s in ipairs(plot.series) do
    local shown, g = C.item_part(ctx, "series", si, "series-label", ctx.css:hl("series-label"))
    local best, at
    for _, p in ipairs(s.points) do
      local w = p.y - (p.base or 0)
      if not best or w > best then
        best, at = w, p
      end
    end
    if shown and at then
      local row, col = canvas:cell_of(at.x, (at.y + (at.base or 0)) / 2)
      local w = W.width(s.label)
      canvas:text(row, math.max(0, math.min(canvas.cols - w, col - math.floor(w / 2))), s.label, g)
    end
  end
end

---The x coordinate of a value of the config: a time (or now) on a time axis, a category's
---label, else a number; nil when it is none.
local function x_of(plot, v)
  local xaxis, x = plot.xaxis, nil
  if xaxis.time then -- a time, or now
    x = require("dbdash.render.charts.lib.timeaxis").value(v, plot.show)
  elseif not xaxis.numeric then -- a category: its label
    for i, l in ipairs(xaxis.labels or {}) do
      if l == tostring(v) then
        x = i
      end
    end
  else
    x = tonumber(v)
  end
  return x and plot.xs.fwd(x)
end

---The y coordinate of value v on the plot (its scale's), or the plot's end when nil (or not
---shown: log of a value not above zero).
local function coord(plot, v, end_)
  local y = v and plot.ys.fwd(v)
  return y or end_
end

---show.thresholds as lines (thresholds_style line, dashed: Grafana's), under the data.
local function draw_threshold_lines(plot)
  local ts = plot.tstyle
  if not (ts.line or ts.dashed) then
    return
  end
  local B = require("dbdash.render.charts.lib.bands")
  for _, b in ipairs(B.bands(plot.show)) do
    local v = nn(plot.show.thresholds_below) == true and b.to or b.from
    local y = v and plot.ys.fwd(v)
    if y and y >= plot.ylo and y <= plot.yhi then
      local g = B.group(plot.ctx, "threshold", { b.class }, "color")
      plot.canvas:line(plot.xlo, y, plot.xhi, y, g, ts.dashed and 2 or nil)
    end
  end
end

---mark_areas (ECharts markArea): { from, to, axis, label, class }, a band of rows (y, the
---default: values) or of columns (x: numbers, categories, times) behind the data; its label
---on the band's first line. Returns the bands to paint after the canvas renders.
local function draw_mark_areas(plot)
  local B = require("dbdash.render.charts.lib.bands")
  local canvas, out = plot.canvas, {}
  for _, a in ipairs(B.areas(plot.show)) do
    local g = B.group(plot.ctx, "mark-area", a.classes, "background-color")
    local tg = plot.ctx.css:hl("mark-area", { classes = a.classes })
    if a.axis == "x" then
      local x1, x2 = x_of(plot, a.from), x_of(plot, a.to)
      x1, x2 = x1 or plot.xlo, x2 or plot.xhi
      local _, c1 = canvas:cell_of(math.min(x1, x2), plot.ylo)
      local _, c2 = canvas:cell_of(math.max(x1, x2), plot.ylo)
      out[#out + 1] = { 0, canvas.rows - 1, c1, c2, g }
      if a.label then
        label_at(canvas, 0, c1, a.label, tg)
      end
    else
      local y1 = coord(plot, tonumber(a.from), plot.ylo)
      local y2 = coord(plot, tonumber(a.to), plot.yhi)
      local r1 = canvas:cell_of(plot.xlo, math.max(math.min(y1, y2), plot.ylo))
      local r2 = canvas:cell_of(plot.xlo, math.min(math.max(y1, y2), plot.yhi))
      out[#out + 1] = { r1, r2, 0, canvas.cols - 1, g }
      if a.label then
        label_at(canvas, math.min(r1, r2), 0, a.label, tg)
      end
    end
  end
  return out
end

---show.thresholds as areas (thresholds_style area): each step's band of rows behind it.
local function paint_threshold_areas(plot, body)
  if not plot.tstyle.area then
    return
  end
  local B = require("dbdash.render.charts.lib.bands")
  local canvas = plot.canvas
  for _, b in ipairs(B.bands(plot.show)) do
    local lo = math.max(plot.ylo, coord(plot, b.from, plot.ylo))
    local hi = math.min(plot.yhi, coord(plot, b.to, plot.yhi))
    if hi > lo then
      local r1 = canvas:cell_of(plot.xlo, lo)
      local r2 = canvas:cell_of(plot.xlo, hi)
      local g = B.group(plot.ctx, "threshold", { b.class }, "background-color")
      B.paint(body, r1, r2, 0, canvas.cols - 1, g)
    end
  end
end

---The mean, min or max of the real values (mark_lines), or nil.
local function stat_of(all_y, what)
  if #all_y == 0 then
    return nil
  end
  if what == "mean" or what == "average" then
    local sum = 0
    for _, v in ipairs(all_y) do
      sum = sum + v
    end
    return sum / #all_y
  elseif what == "min" then
    return math.min(unpack(all_y))
  elseif what == "max" then
    return math.max(unpack(all_y))
  end
end

---A vertical reference line at x (a category's label, or a number) with its label on top.
local function mark_x(plot, m, v, group)
  local canvas = plot.canvas
  local x = x_of(plot, v)
  if x then
    canvas:line(x, plot.ylo, x, plot.yhi, group, 2)
    if nn(m.label) then
      local _, col = canvas:cell_of(x, plot.yhi)
      label_at(canvas, 0, col + 1, m.label, group)
    end
  end
end

---Reference lines (ECharts markLine): a value, or the mean / min / max of the data.
local function draw_mark_lines(plot)
  local ctx, canvas = plot.ctx, plot.canvas
  for k, m in ipairs(nn(plot.show.mark_lines) or {}) do
    local group = C.item_hl(ctx, "marks", k, "mark")
      or ctx.css:hl("mark", { classes = nn(m.class) and { m.class } or nil })
    local v = nn(m.value)
    if (nn(m.axis) or "y") == "x" then
      mark_x(plot, m, v, group)
    else
      local real = tonumber(v) or stat_of(plot.all_y, v)
      local y = real and plot.ys.fwd(real)
      if y then
        canvas:line(plot.xlo, y, plot.xhi, y, group, 2)
        local text = nn(m.label)
          or (type(v) == "string" and ("%s %s"):format(v, N.text(real, plot.ynumber)))
          or nil
        if text then
          local row = canvas:cell_of(plot.xhi, y)
          label_at(canvas, math.max(row - 1, 0), canvas.cols, text, group)
        end
      end
    end
  end
end

---Marked points (ECharts markPoint): each series' max / min with its value.
local function draw_mark_points(plot)
  local canvas = plot.canvas
  for _, what in ipairs(nn(plot.show.mark_points) or {}) do
    for _, s in ipairs(plot.series) do
      local best
      for _, p in ipairs(s.points) do
        if
          not best
          or (what == "max" and p.real > best.real)
          or (what == "min" and p.real < best.real)
        then
          best = p
        end
      end
      if best then
        local row, col = canvas:cell_of(best.x, best.y)
        local text = (what == "max" and "▲" or "▼") .. N.text(best.real, plot.ynumber)
        -- above the max and below the min, or the other side at the plot's edge
        local up = what == "max"
        if (up and row == 0) or (not up and row == canvas.rows - 1) then
          up = not up
        end
        label_at(canvas, up and row - 1 or row + 1, col, text, s.group)
      end
    end
  end
end

---The color scale of color_by_column's values (lib/colorscale), nil without it.
local function value_scale(ctx, show, series)
  if not nn(show.color_by_column) then
    return nil
  end
  local lo, hi
  for _, s in ipairs(series) do
    for _, p in ipairs(s.points) do
      if p.cv then
        lo, hi = math.min(lo or p.cv, p.cv), math.max(hi or p.cv, p.cv)
      end
    end
  end
  return require("dbdash.render.charts.lib.colorscale").colors(
    show,
    { lo = lo or 0, hi = hi or 0 },
    ctx
  )
end

---@param kind "line"|"area"|"scatter"|"bubble"
function M.render(rs, show, ctx, kind)
  local axes = C.axes(show)
  local stacked = (kind == "area" and nn(show.stacked)) or false ---@type boolean|string
  stacked = (stacked == true or stacked == "percent" or stacked == "stream") and stacked or false
  local series, xaxis = collect(rs, show, ctx, kind)
  for i, s in ipairs(series) do -- series { display: none }: kept for their numbers, empty
    if not C.shown(ctx, i, s.label) then
      -- (its points kept for the axes when no series shows: ranges)
      s.hidden, s.points, s.kept = true, {}, s.points
    end
  end
  local plot = {
    ctx = ctx,
    show = show,
    kind = kind,
    series = series,
    xaxis = xaxis,
    stacked = stacked,
    ys = axes.yscale,
    ynumber = axes.ynumber,
    -- categories and times are linear (a reverse still reverses them)
    xs = (xaxis.numeric and not xaxis.time) and axes.xscale
      or require("dbdash.render.charts.lib.scales").of("linear", nil, axes.xscale.reverse),
  }
  plot.tstyle = require("dbdash.render.charts.lib.bands").style(show)
  plot.cscale = value_scale(ctx, show, series)
  ---A point's color: its color_by_column value's, its value's class (thresholds_style:
  ---series), else its series'.
  plot.color_of = function(p, s)
    if plot.cscale and p.cv then
      return ctx.color(plot.cscale.color(p.cv))
    end
    if not plot.tstyle.series or p.value == nil then
      return s.group
    end
    local B = require("dbdash.render.charts.lib.bands")
    return B.group(ctx, "threshold", C.value_classes(p.value, show), "color") or s.group
  end
  plot.all_y = plotted_values(series, stacked, plot.ys, plot.xs)
  if not ranges(plot, axes) then
    return {
      lines = { "(no data to plot)" },
      hl = { { row = 0, col_s = 0, col_e = 17, group = ctx.css:hl("note") } },
    }
  end
  local spec, cols, rows = frame_spec(plot, axes)
  -- a reversed axis: the canvas from its end (Chart.js reverse)
  local xr = plot.xs.reverse and { plot.xhi, plot.xlo } or { plot.xlo, plot.xhi }
  local yr = plot.ys.reverse and { plot.yhi, plot.ylo } or { plot.ylo, plot.yhi }
  plot.canvas = ctx.canvas(cols, rows, xr, yr)
  plot.hits, plot.hit_cells = {}, {}
  local sampling = nn(show.sampling) -- a point a pixel column at most (lib/sampling)
  if sampling and (kind == "line" or kind == "area") then
    local S = require("dbdash.render.charts.lib.sampling")
    for _, s in ipairs(series) do
      s.points = S.sample(s.points, plot.canvas:width_px(), sampling)
    end
  end
  draw_grid(plot, spec)
  draw_threshold_lines(plot)
  draw_fill_between(plot)
  for si = #series, 1, -1 do
    draw_series(plot, si)
  end
  draw_series_labels(plot)
  draw_mark_lines(plot)
  draw_mark_points(plot)
  local areas = draw_mark_areas(plot)
  local lines, hl = plot.canvas:render()
  local body = { lines = lines, hl = hl, hits = plot.hits }
  paint_threshold_areas(plot, body)
  local B = require("dbdash.render.charts.lib.bands")
  for _, a in ipairs(areas) do
    B.paint(body, a[1], a[2], a[3], a[4], a[5])
  end
  local out = ctx.frame.render(ctx, spec, body)
  if plot.cscale then -- the colors' scale under the chart
    return require("dbdash.render.charts.lib.colorscale").legend(ctx, out, plot.cscale, 0, show)
  end
  return out
end

M.interp = interp

return M
