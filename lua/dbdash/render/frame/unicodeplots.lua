-- Plot frame (after UnicodePlots): y-axis labels, bordered plot area, x-axis labels,
-- axis titles and legend (the chart's title is its panel's).
--
--   y title
--   150 ┌──────────┐ ■ visits
--       │⠀⠀⡠⠊⠉⠢⡀⠀⠀│ ■ signups
--     0 └──────────┘
--        00:00   23:00
--             x title
local W = require("dbdash.util.width")
local borders = require("dbdash.render.borders")

local M = { name = "unicodeplots" }

---@class dbdash.render.FrameSpec
---@field xlabel string? x-axis title
---@field ylabel string? y-axis title
---@field ylabels string[]? every y tick label (to size the left margin)
---@field yticks { row: integer, label: string }[]? 0-based plot rows
---@field right_axes dbdash.render.RightAxis[]? axes on the right, from the plot outwards
---@field placement { x: string?, y: string? }? where the axes go (axes.*.placement): y
---  auto | left | right | hidden, x auto | bottom | top | hidden
---@field xticks { col: integer, label: string }[]? 0-based plot columns
---@field legend { label: string, group: string, symbol: string? }[]?
---@field legend_position "right"|"bottom"|"none"?
---@field border boolean? default true
---@field x_axis boolean? reserve a line for x tick labels (default true)
---@field height integer? preferred plot rows
---@field min_rows integer?
---@field chars table? the border's characters (plot { border }, set by apply_style)
---@field x_top boolean? the x axis above the plot (set by apply_style)
---@field y_right dbdash.render.RightAxis? the y axis moved right (set by apply_style)

---@class dbdash.render.RightAxis
---@field labels string[] every tick label (to size its margin)
---@field ticks { row: integer, label: string }[]? 0-based plot rows
---@field label string? its title

---Line builder that tracks byte offsets for highlights.
local function builder()
  local b = { parts = {}, pos = 0, spans = {} }
  function b.put(s, group)
    if group and #s > 0 then
      b.spans[#b.spans + 1] = { b.pos, b.pos + #s, group }
    end
    b.parts[#b.parts + 1] = s
    b.pos = b.pos + #s
  end
  function b.done()
    return table.concat(b.parts), b.spans
  end
  return b
end

local function legend_width(spec)
  if spec.legend_position ~= "right" or not spec.legend or #spec.legend == 0 then
    return 0
  end
  local w = 0
  for _, e in ipairs(spec.legend) do
    w = math.max(w, W.width(e.label))
  end
  return math.min(w, 24) + 3 -- " ■ label"
end

local function margin(spec, labels)
  local m = 0
  for _, l in ipairs(labels or spec.ylabels or {}) do
    m = math.max(m, W.width(l))
  end
  return m
end

---The width of each right axis: its widest label (0 without labels).
local function right_widths(spec)
  local out = {}
  for i, a in ipairs(spec.right_axes or {}) do
    out[i] = margin(spec, a.labels or {})
  end
  return out
end

---The right margin: each right axis' widest label and a space before it.
local function right_margin(spec)
  local m = 0
  for _, w in ipairs(right_widths(spec)) do
    m = m + (w > 0 and w + 1 or 0)
  end
  return m
end

local function has_titles(spec)
  if spec.ylabel then
    return true
  end
  for _, a in ipairs(spec.right_axes or {}) do
    if a.label then
      return true
    end
  end
  return false
end

---Where the axes go (spec.placement, Grafana axisPlacement): the y axis' ticks and title
---moved into the first right axis (right) or dropped (hidden); the x axis' on top (top)
---or dropped (hidden). Charts fill in their ticks between calls: each moves them again.
local function place(spec)
  local p = spec.placement or {}
  if p.y == "right" and (spec.ylabels or spec.yticks or spec.ylabel) then
    local a = spec.y_right
    if not a then
      a = { labels = {} }
      spec.right_axes = spec.right_axes or {}
      table.insert(spec.right_axes, 1, a)
      spec.y_right = a
    end
    a.labels, a.ticks = spec.ylabels or a.labels, spec.yticks or a.ticks
    a.label = spec.ylabel or a.label
  end
  if p.y == "right" or p.y == "hidden" then
    spec.ylabels, spec.yticks, spec.ylabel = nil, nil, nil
  end
  if p.x == "hidden" then
    spec.x_axis, spec.xticks, spec.xlabel = false, nil, nil
  end
  spec.x_top = p.x == "top"
end

---The plot's computed style through ctx: plot { border } (the line style; none drops the
---frame) and axis { display: none } (no tick labels and axis titles). Charts fill in
---their ticks between plot_size() calls, so this runs on every call.
function M.apply_style(ctx, spec)
  if spec.border ~= false and not spec.chars then
    local b = ctx.css:get("plot").border
    spec.chars = b ~= "none" and borders.get(b, "single") or nil
    spec.border = spec.chars ~= nil
  end
  place(spec)
  if ctx.css:get("axis").display == "none" then
    spec.ylabels, spec.yticks, spec.xticks, spec.right_axes = nil, nil, nil, nil
    spec.x_axis, spec.xlabel, spec.ylabel = false, nil, nil
  end
end

---Plot area size for the context and spec.
---@return integer cols, integer rows
function M.plot_size(ctx, spec)
  M.apply_style(ctx, spec)
  local border = spec.border ~= false and 2 or 0
  local left = margin(spec) + (margin(spec) > 0 and 1 or 0)
  local cols = ctx.width - left - border - right_margin(spec) - legend_width(spec)
  local extra = border
    + (has_titles(spec) and 1 or 0)
    + (spec.x_axis ~= false and 1 or 0)
    + (spec.xlabel and 1 or 0)
    + ((spec.legend_position == "bottom" and spec.legend and #spec.legend > 0) and 1 or 0)
  local rows = ctx.height - extra
  rows = math.min(rows, spec.height or 15)
  return math.max(cols, 10), math.max(rows, spec.min_rows or ctx.min_plot_height or 3)
end

---Lines with highlight spans ({ col_s, col_e, group }).
local function add(f, text, spans)
  f.lines[#f.lines + 1] = text
  for _, s in ipairs(spans or {}) do
    f.hl[#f.hl + 1] = { row = #f.lines - 1, col_s = s[1], col_e = s[2], group = s[3] }
  end
end

---A line of `text` centered over the plot (the title, the x axis title).
local function centered(f, text, group)
  local t = W.truncate(text, f.plot_w)
  local pad = f.left + math.max(0, math.floor((f.plot_w - W.width(t)) / 2))
  add(f, string.rep(" ", pad) .. t, { { pad, pad + #t, group } })
end

---Plot row r: its y tick label in the margin, the border, the body's line padded to the
---plot's width, and a legend entry on the right.
local function plot_row(f, body, r, ylab, rlab)
  local spec, ch = f.spec, f.ch
  local b = builder()
  local label = ylab[r]
  if f.m > 0 then
    b.put(string.rep(" ", f.m - (label and W.width(label) or 0)))
    if label then
      b.put(label, f.g_axis)
    end
    b.put(" ")
  end
  if f.border then
    b.put(ch.v, f.g_border)
  end
  local line = body.lines[r + 1] or ""
  local base = b.pos
  b.put(line)
  for _, h in ipairs(body.hl) do
    if h.row == r then
      b.spans[#b.spans + 1] = { base + h.col_s, base + h.col_e, h.group }
    end
  end
  local pad = f.cols - W.width(line)
  if pad > 0 then
    b.put(string.rep(" ", pad))
  end
  if f.border then
    b.put(ch.v, f.g_border)
  end
  local e = spec.legend_position == "right" and (spec.legend or {})[r + 1]
  -- the right axes' labels, each in room for its widest (but the trailing blanks)
  local last = 0
  for i, w in ipairs(f.rw) do
    if w > 0 and (rlab[i][r] or e) then
      last = i
    end
  end
  for i = 1, last do
    local w, text = f.rw[i], rlab[i][r] or ""
    if w > 0 then
      b.put(" ")
      b.put(text, text ~= "" and f.g_axis or nil)
      if i < last or e then
        b.put(string.rep(" ", w - W.width(text)))
      end
    end
  end
  if e then
    b.put(" ")
    b.put(e.symbol or "■", e.group)
    b.put(" " .. W.truncate(e.label, 24), e.label_group or f.g_legend)
  end
  add(f, b.done())
end

---A border line (top or bottom) of the plot.
local function border_line(f, left_ch, right_ch)
  local b = builder()
  b.put(string.rep(" ", f.left))
  b.put(left_ch .. string.rep(f.ch.h, f.cols) .. right_ch, f.g_border)
  add(f, b.done())
end

---The x axis's tick labels, centered on their columns, none overlapping the previous one.
local function x_axis(f)
  local offset = f.left + (f.border and 1 or 0)
  local width = offset + f.cols + (f.border and 1 or 0)
  local cells = {}
  for i = 1, width do
    cells[i] = " "
  end
  local last_end = 0
  for _, t in ipairs(f.spec.xticks or {}) do
    local w = W.width(t.label)
    local start = offset + t.col - math.floor(w / 2)
    start = math.max(start, offset)
    start = math.min(start, width - w)
    if start > last_end or last_end == 0 then
      local i = start + 1
      for c in W.chars(t.label) do
        cells[i] = c
        local cw = W.width(c)
        for k = 1, cw - 1 do
          cells[i + k] = ""
        end
        i = i + cw
      end
      last_end = start + w
    end
  end
  local s = table.concat(cells):gsub("%s+$", "")
  add(f, s, #s > 0 and { { 0, #s, f.g_axis } } or nil)
end

---The legend on one line below the plot.
local function bottom_legend(f, legend)
  local b = builder()
  b.put(string.rep(" ", f.left))
  for i, e in ipairs(legend) do
    if i > 1 then
      b.put("  ")
    end
    b.put(e.symbol or "■", e.group)
    b.put(" " .. e.label, e.label_group or f.g_legend)
  end
  add(f, b.done())
end

---Compose the frame around a plot body of exactly cols x rows characters.
---@param ctx dbdash.render.Ctx
---@param spec dbdash.render.FrameSpec
---@param body { lines: string[], hl: table[] }
---@return dbdash.render.Output
function M.render(ctx, spec, body)
  M.apply_style(ctx, spec)
  local cols = 0
  for _, l in ipairs(body.lines) do
    cols = math.max(cols, W.width(l))
  end
  local m = margin(spec)
  local border = spec.border ~= false
  local f = {
    spec = spec,
    ch = spec.chars or borders.STYLES.single,
    g_border = ctx.css:border_hl("plot"),
    g_axis = ctx.css:hl("axis"),
    g_legend = ctx.css:hl("legend"),
    cols = cols,
    m = m,
    m2 = right_margin(spec),
    rw = right_widths(spec),
    left = m + (m > 0 and 1 or 0),
    border = border,
    plot_w = cols + (border and 2 or 0),
    lines = {},
    hl = {},
  }
  if has_titles(spec) then
    local g = ctx.css:hl("axis-title")
    local t = W.truncate(spec.ylabel or "", ctx.width)
    local spans = t ~= "" and { { 0, #t, g } } or {}
    local edge = f.left + f.plot_w -- each right axis' title ends over its labels
    for i, a in ipairs(spec.right_axes or {}) do
      edge = edge + (f.rw[i] > 0 and f.rw[i] + 1 or 0)
      if a.label then
        local t2 = W.truncate(a.label, ctx.width)
        local at = math.max(W.width(t) + 1, edge - W.width(t2))
        t = t .. string.rep(" ", at - W.width(t))
        spans[#spans + 1] = { #t, #t + #t2, g }
        t = t .. t2
      end
    end
    add(f, t, spans)
  end
  local ylab, rlab = {}, {}
  for _, t in ipairs(spec.yticks or {}) do
    ylab[t.row] = t.label
  end
  for i, a in ipairs(spec.right_axes or {}) do
    rlab[i] = {}
    for _, t in ipairs(a.ticks or {}) do
      rlab[i][t.row] = t.label
    end
  end
  if spec.x_top then -- the x axis above the plot (its title first)
    if spec.xlabel then
      centered(f, spec.xlabel, ctx.css:hl("axis-title"))
    end
    if spec.x_axis ~= false then
      x_axis(f)
    end
  end
  if border then
    border_line(f, f.ch.tl, f.ch.tr)
  end
  for r = 0, #body.lines - 1 do
    plot_row(f, body, r, ylab, rlab)
  end
  if border then
    border_line(f, f.ch.bl, f.ch.br)
  end
  if not spec.x_top then
    if spec.x_axis ~= false then
      x_axis(f)
    end
    if spec.xlabel then
      centered(f, spec.xlabel, ctx.css:hl("axis-title"))
    end
  end
  local legend = spec.legend or {}
  if spec.legend_position == "bottom" and #legend > 0 then
    bottom_legend(f, legend)
  end
  return { lines = f.lines, hl = f.hl }
end

M.builder = builder

return M
