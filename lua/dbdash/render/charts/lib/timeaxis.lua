-- Time axes of charts (timeline, gantt, candlestick): time columns read with util/time.lua
-- (show.time_format, show.time_zone), the axis' range and ticks in the machine's zone, and
-- mark_lines at times (`now` the current time).
local C = require("dbdash.render.charts.lib.common")
local time = require("dbdash.util.time")
local nn = require("dbdash.util.null").nn

local M = {}

---Seconds since the epoch of a time cell, or nil (its row is left out).
---@return number?
function M.parse(v, show)
  if v == nil or v == vim.NIL then
    return nil
  end
  return (time.parse(v, nn(show.time_format), nn(show.time_zone)))
end

---A time of the config (axes.x_axis.min_value, a mark's value): a time, or `now`.
---@return number?
function M.value(v, show)
  if v == "now" then
    return os.time()
  end
  return M.parse(v, show)
end

---The axis' range: the data's (lo, hi), or axes.x_axis.min_value / max_value.
---@return number lo, number hi
function M.range(show, lo, hi)
  local xa = nn((nn(show.axes) or {}).x_axis) or {}
  lo = M.value(nn(xa.min_value), show) or lo
  hi = M.value(nn(xa.max_value), show) or hi
  if hi <= lo then
    hi = lo + 1
  end
  return lo, hi
end

---The column of time `t` on an axis of `cols` columns from lo to hi.
function M.col_of(t, lo, hi, cols)
  return math.floor((t - lo) / (hi - lo) * cols)
end

---Ticks of the axis as the frame's xticks: about one every 12 columns, on round times,
---labeled with axes.x_axis.format (an os.date format) or by the step.
---@return { col: integer, label: string }[]
function M.ticks(show, lo, hi, cols)
  local xa = nn((nn(show.axes) or {}).x_axis) or {}
  local n = tonumber(nn(xa.ticks)) or math.max(1, math.floor(cols / 12))
  local values, labels = time.ticks(lo, hi, n, nn(xa.format))
  local out = {}
  for i, t in ipairs(values) do
    out[#out + 1] = { col = math.min(cols - 1, M.col_of(t, lo, hi, cols)), label = labels[i] }
  end
  return out
end

---The mark lines on the time axis (`axis: x`, the default here): { index, time, label,
---group }; values that are not times are left out.
function M.marks(ctx, show)
  local out = {}
  for k, m in ipairs(nn(show.mark_lines) or {}) do
    local axis = nn(m.axis)
    local t = (axis == nil or axis == "x") and M.value(nn(m.value), show)
    if t then
      local class = nn(m.class)
      out[#out + 1] = {
        index = k,
        time = t,
        label = nn(m.label),
        group = C.item_hl(ctx, "marks", k, "mark")
          or ctx.css:hl("mark", { classes = class and { class } or nil }),
      }
    end
  end
  return out
end

---Draw the marks in grid `g` (a column of ┆, over what is there unless `only_blank`) and
---return their labels as ticks (M.with_marks).
function M.draw_marks(g, marks, lo, hi, only_blank)
  local ticks = {}
  for _, m in ipairs(marks) do
    if m.time >= lo and m.time <= hi then
      local c = math.min(g.cols - 1, M.col_of(m.time, lo, hi, g.cols))
      for r = 0, g.rows - 1 do
        g:put(r, c, "┆", m.group, only_blank)
      end
      if m.label then
        ticks[#ticks + 1] = { col = c, label = m.label }
      end
    end
  end
  return ticks
end

---mark_areas over a time axis (lib/bands; from and to are times, or now; nil: the axis'
---end): a band of the columns behind `out` (a grid's output), their labels as ticks.
---@return { col: integer, label: string }[]
function M.paint_areas(ctx, show, out, lo, hi, cols)
  local B = require("dbdash.render.charts.lib.bands")
  local ticks = {}
  for _, a in ipairs(B.areas(show)) do
    local from = math.max(lo, a.from ~= nil and M.value(a.from, show) or lo)
    local to = math.min(hi, a.to ~= nil and M.value(a.to, show) or hi)
    if to > from then
      local c1 = math.min(cols - 1, M.col_of(from, lo, hi, cols))
      local c2 = math.max(c1, math.min(cols - 1, M.col_of(to, lo, hi, cols) - 1))
      B.paint(
        out,
        0,
        #out.lines - 1,
        c1,
        c2,
        B.group(ctx, "mark-area", a.classes, "background-color")
      )
      if a.label then
        ticks[#ticks + 1] = { col = c1, label = a.label }
      end
    end
  end
  return ticks
end

---The axis' ticks with the marks' labels: a tick that would overlap a label gives way.
---@return { col: integer, label: string }[]
function M.with_marks(ticks, mark_ticks)
  local W = require("dbdash.util.width")
  local out = vim.list_extend({}, mark_ticks)
  for _, t in ipairs(ticks) do
    local free = true
    for _, m in ipairs(mark_ticks) do
      if math.abs(t.col - m.col) <= (W.width(t.label) + W.width(m.label)) / 2 then
        free = false
      end
    end
    if free then
      out[#out + 1] = t
    end
  end
  table.sort(out, function(a, b)
    return a.col < b.col
  end)
  return out
end

return M
