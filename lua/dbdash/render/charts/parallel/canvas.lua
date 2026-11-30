-- Parallel coordinates on a pixel canvas (braille by default): an axis per y_columns entry,
-- each from its smallest value (the bottom) to its largest (the top), and each row a line
-- through its values (ECharts parallel, Plotly parcoords):
--   cpu    mem    disk   net
--   0.9    0.8    0.9    0.9
--   ⡇⠑⠢⣀  ⡇   ⢀⡠⡇⠤⠒⠊⢹
--   ⡇   ⠈⠑⡗⠒⠉⠁ ⡇   ⢸
--   0.4    0.5    0.3    0.2
-- color_column makes a series of each of its values (the legend names them).
local C = require("dbdash.render.charts.lib.common")
local W = require("dbdash.util.width")
local N = require("dbdash.render.charts.lib.numbers")
local nn = require("dbdash.util.null").nn

local M = { name = "canvas" }

local NUMERIC = { integer = true, number = true, decimal = true }

---An axis' position of a cell: a number, or (a category axis) its category's place.
local function value_of(a, v)
  if a.categories then
    return a.index_of[C.text(v)]
  end
  return C.num(v)
end

---The axes ({ label, index, lo, hi, reverse, categories? }), the rows ({ values, group,
---color? }) and the groups (the values of color_column in order, else one). A column of
---text is a category axis (its values in order of appearance, evenly); show.axes_range
---({ label, min, max, reverse }) sets an axis' range (ECharts parallelAxis).
function M.data(rs, show)
  local axes, ranges = {}, {}
  for _, e in ipairs(nn(show.axes_range) or {}) do
    ranges[tostring(nn(e.label))] = e
  end
  for i, s in ipairs(C.series(rs, show)) do
    local a = { label = s.label, index = s.index }
    if not NUMERIC[rs.columns[s.index].type] then
      a.categories, a.index_of = {}, {}
      for _, row in ipairs(rs.rows) do
        local t = C.text(row[s.index])
        if not a.index_of[t] then
          a.categories[#a.categories + 1] = t
          a.index_of[t] = #a.categories
        end
      end
      a.lo, a.hi = 1, math.max(2, #a.categories)
    else
      local lo, hi
      for _, row in ipairs(rs.rows) do
        local v = C.num(row[s.index])
        if v then
          lo, hi = math.min(lo or v, v), math.max(hi or v, v)
        end
      end
      a.lo, a.hi = lo or 0, hi or 0
    end
    local r = ranges[s.label] or ranges[s.column] or {}
    a.lo, a.hi = tonumber(nn(r.min)) or a.lo, tonumber(nn(r.max)) or a.hi
    a.reverse = nn(r.reverse) == true
    axes[i] = a
  end
  local ci = nn(show.color_column) and C.col(rs, show.color_column, "color_column")
  local cb = nn(show.color_by_column) and C.col(rs, show.color_by_column, "color_by_column")
  local groups, seen, lines = {}, {}, {}
  for _, row in ipairs(rs.rows) do
    local g = ci and C.text(row[ci]) or "rows"
    if not seen[g] then
      seen[g] = #groups + 1
      groups[#groups + 1] = g
    end
    local values = {}
    for k, a in ipairs(axes) do
      values[k] = value_of(a, row[a.index])
    end
    lines[#lines + 1] = { values = values, group = seen[g], color = cb and C.num(row[cb]) }
  end
  return axes, lines, groups
end

---An axis' end's text: a number (lib/numbers), or a category axis' category there.
local function end_label(a, v, f)
  if a.categories then
    return a.categories[v] or ""
  end
  return N.text(v, f)
end

---A line of `texts`, each at its axis' column (cut where the next one starts).
local function text_line(out, x_of, cols, texts, group)
  local line, spans = "", {}
  for k, t in ipairs(texts) do
    local col = math.floor(x_of(k) * cols)
    local at = math.max(#line > 0 and W.width(line) + 1 or 0, math.min(col, cols - W.width(t)))
    line = line .. string.rep(" ", at - W.width(line))
    spans[#spans + 1] = { #line, #line + #t, group }
    line = line .. t
  end
  out.lines[#out.lines + 1] = line
  for _, sp in ipairs(spans) do
    out.hl[#out.hl + 1] = { row = #out.lines - 1, col_s = sp[1], col_e = sp[2], group = sp[3] }
  end
end

---The legend of the groups on a line under the chart.
local function add_legend(ctx, out, groups, color)
  local line, spans = "", {}
  for i, g in ipairs(groups) do
    if i > 1 then
      line = line .. "  "
    end
    spans[#spans + 1] = { #line, #line + #"■", color[i] }
    line = line .. "■ "
    spans[#spans + 1] = { #line, #line + #g, C.item_hl(ctx, "legend", i, "legend") }
    line = line .. g
  end
  out.lines[#out.lines + 1] = line
  for _, sp in ipairs(spans) do
    out.hl[#out.hl + 1] = { row = #out.lines - 1, col_s = sp[1], col_e = sp[2], group = sp[3] }
  end
end

---Each line's color: its group's (color_column), else (color_by_column) its value's along
---a color scale (Plotly line.color; lib/colorscale).
local function line_colors(ctx, show, groups, lines)
  local color = {}
  for i, g in ipairs(groups) do
    color[i] = C.color(ctx, show, i, nil, g)
  end
  if not nn(show.color_by_column) then
    return function(l)
      return color[l.group]
    end
  end
  local lo, hi
  for _, l in ipairs(lines) do
    if l.color then
      lo, hi = math.min(lo or l.color, l.color), math.max(hi or l.color, l.color)
    end
  end
  local scale =
    require("dbdash.render.charts.lib.colorscale").colors(show, { lo = lo or 0, hi = hi or 0 }, ctx)
  return function(l)
    return l.color and ctx.color(scale.color(l.color)) or color[l.group]
  end
end

function M.render(rs, show, ctx)
  local axes, lines, groups = M.data(rs, show)
  if #axes < 2 then
    local msg = "(parallel coordinates need two y_columns or more)"
    return {
      lines = { msg },
      hl = { { row = 0, col_s = 0, col_e = #msg, group = ctx.css:hl("note") } },
    }
  end
  local legend_pos = #groups > 1 and C.legend_position(ctx, #groups) or "none"
  local cols = math.max(#axes * 4, ctx.width)
  local rows =
    math.max(3, math.min(ctx.plot_height or 10, ctx.height - 3 - (legend_pos ~= "none" and 1 or 0)))
  local canvas = ctx.canvas(cols, rows, { 0, 1 }, { 0, 1 })
  local function x_of(k)
    return (k - 1) / (#axes - 1) * (1 - 1 / cols) -- the last axis inside the canvas
  end
  local function y_of(k, v)
    local a = axes[k]
    local y = a.hi > a.lo and (v - a.lo) / (a.hi - a.lo) or 0.5
    return a.reverse and 1 - y or y
  end
  local axis_group = ctx.css:hl("axis")
  if ctx.css:get("axis").display ~= "none" then
    for k = 1, #axes do
      canvas:line(x_of(k), 0, x_of(k), 1, axis_group)
    end
  end
  local color = line_colors(ctx, show, groups, lines)
  for _, l in ipairs(lines) do
    local prev
    for k = 1, #axes do
      local v = l.values[k]
      if v then
        local x, y = x_of(k), y_of(k, v)
        if prev then
          canvas:line(prev[1], prev[2], x, y, color(l))
        end
        prev = { x, y }
      else
        prev = nil -- a missing value breaks the line
      end
    end
  end
  local body, body_hl = canvas:render()
  local out = { lines = {}, hl = {} }
  local lg = ctx.css:hl("label")
  local f = C.axes(show).ynumber
  local width = math.max(3, math.floor(cols / #axes) - 1)
  text_line(
    out,
    x_of,
    cols,
    vim.tbl_map(function(a)
      return W.truncate(a.label, width)
    end, axes),
    lg
  )
  text_line(
    out,
    x_of,
    cols,
    vim.tbl_map(function(a)
      return W.truncate(end_label(a, a.reverse and a.lo or a.hi, f), width)
    end, axes),
    axis_group
  )
  for i, l in ipairs(body) do
    out.lines[#out.lines + 1] = l
    for _, h in ipairs(body_hl) do
      if h.row == i - 1 then
        out.hl[#out.hl + 1] =
          { row = #out.lines - 1, col_s = h.col_s, col_e = h.col_e, group = h.group }
      end
    end
  end
  text_line(
    out,
    x_of,
    cols,
    vim.tbl_map(function(a)
      return W.truncate(end_label(a, a.reverse and a.hi or a.lo, f), width)
    end, axes),
    axis_group
  )
  if legend_pos ~= "none" then
    local legend_colors = {}
    for i = 1, #groups do
      legend_colors[i] = color({ group = i })
    end
    add_legend(ctx, out, groups, legend_colors)
  end
  return out
end

return M
