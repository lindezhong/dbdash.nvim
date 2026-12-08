-- Bars and lines over the same x axis (Chart.js mixed, ECharts series of several types):
--          ┌──────────────────────────────┐
--      120 │ ██                    ⢀⠔⠒⠒⠒│ 100%
--          │ ██  ██          ⢀⠤⠒⠉       │
--       60 │ ██  ██  ██  ⡠⠒⠁  ██        │ 50%
--          │ ██  ██  ██  ██  ██  ██  ██ │
--        0 │ ██  ██  ██  ██  ██  ██  ██ │ 0%
--          └──────────────────────────────┘
-- y_columns entries are { column, label, mark: bar | line, axis: y | y2 | y3 ... }: bars side by
-- side (or stacked, show.stacked) in each x value's slot, lines (on a braille canvas, over
-- the bars) through the slots' middles; a series on y2, y3, ... uses a right axis
-- (axes.y2_axis, axes.y3_axis, ...; outwards in their order). The x values are categories
-- in row order.
local C = require("dbdash.render.charts.lib.common")
local bars = require("dbdash.render.charts.lib.bars")
local W = require("dbdash.util.width")
local nn = require("dbdash.util.null").nn

local M = { name = "vertical" }

---@class dbdash.render.charts.combo.Series
---@field label string
---@field index integer its column
---@field mark "bar"|"line"
---@field axis string y, or a right axis: y2, y3, ...
---@field n integer? its number among all of them (shown ones: C.shown)

---The series of y_columns (names, or { column, label, mark, axis }; a name is a bar on y).
---@return dbdash.render.charts.combo.Series[]
function M.series(rs, show)
  local out = {}
  local list = nn(show.y_columns) or {}
  for i, s in ipairs(C.series(rs, show)) do
    local spec = type(list[i]) == "table" and list[i] or {}
    out[i] = {
      label = s.label,
      index = s.index,
      mark = ({ line = "line", area = "area", point = "point" })[nn(spec.mark)] or "bar",
      axis = tostring(nn(spec.axis) or "y"):match("^y%d*$") and nn(spec.axis) or "y",
    }
  end
  return out
end

---The settings of a right axis, axes.<name>_axis (as C.axes' of y_axis).
local function side_axis(show, name)
  local a = nn((nn(show.axes) or {})[name .. "_axis"]) or {}
  return {
    title = nn(a.title),
    min = tonumber(nn(a.min_value)),
    max = tonumber(nn(a.max_value)),
    number = require("dbdash.render.charts.lib.numbers").spec(a),
  }
end

---The range of each axis over its series: bars from zero (stacked: their sums).
local function ranges(rs, series, stacked)
  local r = { y = { 0, 0, false } }
  for _, s in ipairs(series) do
    r[s.axis] = r[s.axis] or { 0, 0, false }
  end
  for _, row in ipairs(rs.rows) do
    local pos = {}
    for _, s in ipairs(series) do
      local v = C.num(row[s.index])
      if v then
        local a = r[s.axis]
        if s.mark == "bar" and stacked then
          pos[s.axis] = (pos[s.axis] or 0) + v
          v = pos[s.axis]
        end
        if not a[3] and (s.mark == "line" or s.mark == "point") then
          a[1], a[2] = v, v -- lines alone need not reach zero
        end
        a[1], a[2], a[3] = math.min(a[1], v), math.max(a[2], v), true
      end
    end
  end
  return r
end

---The mark lines on the left axis (a value, or mean / min / max of its series' values): a
---row of ┄ over the empty cells of `g`, the label at its end. `row_of`: a value's row.
local function draw_marks(ctx, show, rs, series, g, row_of)
  local rows, cols = g.rows, g.cols
  local values = {}
  for _, row in ipairs(rs.rows) do
    for _, sr in ipairs(series) do
      local v = sr.axis == "y" and C.num(row[sr.index])
      if v then
        values[#values + 1] = v
      end
    end
  end
  for k, m in ipairs(nn(show.mark_lines) or {}) do
    local v = nn(m.value)
    local x = tonumber(v)
    if not x and #values > 0 then
      if v == "min" then
        x = math.min(unpack(values))
      elseif v == "max" then
        x = math.max(unpack(values))
      elseif v == "mean" or v == "average" then
        local sum = 0
        for _, y in ipairs(values) do
          sum = sum + y
        end
        x = sum / #values
      end
    end
    local rr = x and row_of(x)
    if rr and rr >= 0 and rr < rows then
      local group = bars.mark_group(ctx, { index = k, class = nn(m.class) })
      for c = 0, cols - 1 do
        g:put(rr, c, "┄", group, true)
      end
      if nn(m.label) then
        g:text(rr, cols - #tostring(m.label), tostring(m.label), group)
      end
    end
  end
end

---Size the plot with the ticks of the left axis (y = { lo, hi, format }) and of the right
---ones (each { lo, hi, format, axis }, `axis` its frame's right axis): their labels take
---room, and the rows decide where the ticks go.
---@return integer cols, integer rows
local function sized(ctx, spec, y, rights)
  local _, labels = C.y_ticks(ctx, y[1], y[2], 15, y[3])
  spec.ylabels = labels
  for _, a in ipairs(rights) do
    a.axis.labels = select(2, C.y_ticks(ctx, a[1], a[2], 15, a[3]))
  end
  local _, rows = ctx.frame.plot_size(ctx, spec)
  spec.yticks, spec.ylabels = C.y_ticks(ctx, y[1], y[2], rows, y[3])
  for _, a in ipairs(rights) do
    a.axis.ticks, a.axis.labels = C.y_ticks(ctx, a[1], a[2], rows, a[3])
  end
  return ctx.frame.plot_size(ctx, spec)
end

---The right axes (y2, y3, ... in their order) of the ranges `r`: each one's limits (by
---name), its ticks' settings for `sized`, and its frame's right axis.
local function right_axes_of(ctx, show, r)
  local lims, rights, right_axes = {}, {}, {}
  local names = vim.tbl_filter(function(k)
    return k ~= "y" and r[k][3]
  end, vim.tbl_keys(r))
  table.sort(names, function(a, b)
    return tonumber(a:sub(2)) < tonumber(b:sub(2))
  end)
  for _, name in ipairs(names) do
    local a = side_axis(show, name)
    local l, h = C.limits(ctx, r[name][1], r[name][2], a.min, a.max)
    lims[name] = { l, h }
    right_axes[#right_axes + 1] = { labels = {}, label = a.title }
    rights[#rights + 1] = { l, h, a.number, axis = right_axes[#right_axes] }
  end
  return lims, rights, right_axes
end

---A line, area or point series' value at (x, y) after the one before it (`prev`): a line to
---it (area: filled down to `base` on `under`, behind the bars), or a point.
local function draw_point(canvas, under, mark, prev, x, y, base, group)
  if mark == "area" and prev then
    local steps = math.max(1, math.floor((x - prev[1]) * canvas.px_x))
    for k = 0, steps do
      local t = k / steps
      under:fill_below(prev[1] + (x - prev[1]) * t, prev[2] + (y - prev[2]) * t, group, base)
    end
  end
  if prev and mark ~= "point" then
    canvas:line(prev[1], prev[2], x, y, group)
  else
    canvas:point(x, y, group)
  end
end

---A canvas' cells with dots onto the grid g (only its blank cells when `blank`).
local function onto(g, canvas, blank)
  for idx, mask in pairs(canvas.masks) do
    if mask ~= 0 then
      g:put(
        math.floor(idx / canvas.cols),
        idx % canvas.cols,
        canvas.glyph(mask),
        canvas.colors[idx],
        blank
      )
    end
  end
end

---The legend of the series, and its calcs (C.legend_calcs) of their values.
local function legend_of(ctx, show, rs, series, axes)
  local legend, values = {}, {}
  for i, s in ipairs(series) do
    legend[i] = {
      label = s.label,
      group = C.color(ctx, show, s.n, nil, s.label),
      label_group = C.item_hl(ctx, "legend", s.n, "legend"),
      symbol = ({ line = "─", point = "●" })[s.mark] or "■",
    }
    values[i] = {}
    for _, row in ipairs(rs.rows) do
      values[i][#values[i] + 1] = C.num(row[s.index])
    end
  end
  return legend, C.legend_calcs(show, legend, values, axes.ynumber)
end

function M.render(rs, show, ctx)
  local xi = C.col(rs, nn(show.x_column), "x_column")
  local series, off = {}, {} -- the shown ones (C.shown), each keeping its number n
  local all = M.series(rs, show)
  for i, s in ipairs(all) do
    if C.shown(ctx, i, s.label) then
      s.n = i
      series[#series + 1] = s
    elseif C.off(ctx, i) then
      off[#off + 1] = C.off_entry(ctx, i, s.label)
    end
  end
  local stacked = nn(show.stacked) == true
  local axes = C.axes(show)
  -- (every series turned off: the axes of their values, empty; the legend turns one on)
  local r = ranges(rs, #series > 0 and series or all, stacked)
  local lo, hi = C.limits(ctx, r.y[1], r.y[2], axes.ymin, axes.ymax, axes.ysoft)
  local lims, rights, right_axes = right_axes_of(ctx, show, r)
  lims.y = { lo, hi }
  local legend, calcs = legend_of(ctx, show, rs, series, axes)
  vim.list_extend(legend, off)
  local spec = {
    legend_calcs = calcs,
    xlabel = axes.xlabel,
    ylabel = axes.ylabel,
    right_axes = #right_axes > 0 and right_axes or nil,
    placement = axes.placement,
    height = ctx.plot_height,
    legend = legend,
    legend_position = C.legend_position(ctx, #legend),
  }
  local cols, rows = sized(ctx, spec, { lo, hi, axes.ynumber }, rights)
  local n = math.max(1, #rs.rows)
  local slot = math.max(1, math.floor(cols / n))
  local nbars = 0
  for _, s in ipairs(series) do
    nbars = nbars + (s.mark == "bar" and 1 or 0)
  end
  local gap = ctx.css:get("bar")["--gap"] or (slot > 2 and 1 or 0)
  local bw = math.max(1, math.floor((slot - gap) / ((stacked or nbars == 0) and 1 or nbars)))
  local function height_of(v, axis)
    local l, h = lims[axis][1], lims[axis][2]
    return h > l and math.max(0, v - l) / (h - l) * rows or 0
  end
  local g = require("dbdash.render.charts.lib.grid").new(rows, cols)
  local canvas = ctx.canvas(cols, rows, { 0, cols }, { 0, rows })
  local under = ctx.canvas(cols, rows, { 0, cols }, { 0, rows }) -- areas, behind the bars
  local prev = {}
  spec.xticks = {}
  local every = slot >= 4 and 1 or math.ceil(4 / slot)
  for k, row in ipairs(rs.rows) do
    local c0 = (k - 1) * slot
    local center = c0 + slot / 2
    local b, top =
      0, setmetatable({}, {
        __index = function()
          return 0
        end,
      })
    for i, s in ipairs(series) do
      local v = C.num(row[s.index])
      if v and s.mark == "bar" then
        local base = stacked and height_of(top[s.axis], s.axis)
          or height_of(math.max(0, lo), s.axis)
        local to = height_of(stacked and top[s.axis] + v or v, s.axis)
        local start = stacked and (c0 + math.floor((slot - bw) / 2))
          or (c0 + math.floor(gap / 2) + b * bw)
        for c = start, math.min(cols - 1, start + bw - 1) do
          bars.fill(g, c, base, to, legend[i].group)
        end
        top[s.axis] = top[s.axis] + v
        b = b + 1
      elseif v then -- line, area (filled down to zero), point (no line)
        local y = height_of(v, s.axis)
        local base = height_of(math.max(0, lims[s.axis][1]), s.axis)
        draw_point(canvas, under, s.mark, prev[i], center, y, base, legend[i].group)
        prev[i] = { center, y }
      end
    end
    if (k - 1) % every == 0 then
      local label = C.text(row[xi])
      spec.xticks[#spec.xticks + 1] =
        { col = math.floor(center), label = slot >= 4 and W.truncate(label, slot - 1) or label }
    end
  end
  -- the areas in the cells the bars leave blank, the lines over them all: each canvas cell
  -- with dots replaces the bar's
  onto(g, under, true)
  onto(g, canvas, false)
  draw_marks(ctx, show, rs, series, g, function(v)
    return rows - 1 - math.floor(height_of(v, "y"))
  end)
  return ctx.frame.render(ctx, spec, g:output())
end

return M
