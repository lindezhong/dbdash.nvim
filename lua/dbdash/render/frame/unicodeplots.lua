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

local legend_item, legend_hits

---@class dbdash.render.FrameSpec
---@field xlabel string? x-axis title
---@field ylabel string? y-axis title
---@field ylabels string[]? every y tick label (to size the left margin)
---@field yticks { row: integer, label: string }[]? 0-based plot rows
---@field right_axes dbdash.render.RightAxis[]? axes on the right, from the plot outwards
---@field placement { x: string?, y: string? }? where the axes go (axes.*.placement): y
---  auto | left | right | hidden, x auto | bottom | top | hidden
---@field xticks { col: integer, label: string }[]? 0-based plot columns
---@field legend dbdash.render.LegendEntry[]?
---@field legend_position "right"|"bottom"|"top"|"left"|"none"?
---@field legend_calcs string[]? the calculations' names (each entry's calcs, a column each)
---@field border boolean? default true
---@field x_axis boolean? reserve a line for x tick labels (default true)
---@field height integer? preferred plot rows
---@field min_rows integer?
---@field chars table? the border's characters (plot { border }, set by apply_style)
---@field x_top boolean? the x axis above the plot (set by apply_style)
---@field y_right dbdash.render.RightAxis? the y axis moved right (set by apply_style)

---@class dbdash.render.LegendEntry
---@field label string
---@field node dbdash.dom.Node? its legend-item (default: the chart's of its label)
---@field group string?
---@field symbol string?
---@field label_group string?
---@field calcs string[]? its calculations' texts (spec.legend_calcs)
---@field calc_values table<string, any>? by name, to sort by

---@class dbdash.render.RightAxis
---@field labels string[] every tick label (to size its margin)
---@field ticks { row: integer, label: string }[]? 0-based plot rows
---@field label string? its title

---The chart's legend-item of a label (render/content/chart.lua: legend > legend-item[name]).
---@return dbdash.dom.Node?
legend_item = function(ctx, label)
  local items = ctx.css.node and ctx.css.node.content_items
  for _, n in ipairs(items and items.legend or {}) do
    if n.attrs.name == tostring(label) then
      return n
    end
  end
end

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

---The legend sorted by legend { --sort: name | <a calc> } (--sort-desc: true, from the
---largest); entries without the value last.
local function sorted(legend, style)
  local by = style["--sort"]
  if not by then
    return legend
  end
  local desc = style["--sort-desc"] == true
  local out = vim.list_extend({}, legend)
  local function key(e)
    if by == "name" then
      return e.label
    end
    return (e.calc_values or {})[by]
  end
  table.sort(out, function(a, b)
    local x, y = key(a), key(b)
    if x == nil or y == nil then
      return x ~= nil
    end
    if type(x) ~= type(y) then
      x, y = tostring(x), tostring(y)
    end
    if desc then
      return x > y
    end
    return x < y
  end)
  return out
end

---The legend as lines ({ text, spans }) and their width: beside the plot (right, left) an
---entry a line, its calcs after it; above or below it (top, bottom) one line; as a table
---(legend { --display-mode: table }, with calcs) a header of the calcs' names and an entry
---a line, the columns aligned (Grafana's legend displayMode). Above or below, entries
---that do not fit in `max` columns go on the next line. nil without one.
local function legend_block(ctx, spec, max)
  local pos, legend = spec.legend_position, spec.legend or {}
  if not pos or pos == "none" or #legend == 0 then
    return nil
  end
  local style = ctx.css:get("legend")
  legend = sorted(legend, style)
  local g = ctx.css:hl("legend")
  local calcs = spec.legend_calcs
  local lines, width, items = {}, 0, {}
  local function push(b)
    local text, spans = b.done()
    lines[#lines + 1] = { text = text, spans = spans }
    width = math.max(width, W.width(text))
  end
  -- where an entry starts in the line being built (its legend-item's region)
  local function start(b, e)
    local node = e.node or legend_item(ctx, e.label)
    if node then
      items[#items + 1] = { line = #lines, x = W.width((b.done())), node = node }
    end
    return items[#items]
  end
  local function finish(b, it)
    if it then
      it.width = W.width((b.done())) - it.x
    end
  end
  if calcs and style["--display-mode"] == "table" then
    local lw, cw = 0, {}
    for _, e in ipairs(legend) do
      lw = math.max(lw, math.min(W.width(e.label), 24))
    end
    for k, name in ipairs(calcs) do
      cw[k] = W.width(name)
      for _, e in ipairs(legend) do
        cw[k] = math.max(cw[k], W.width((e.calcs or {})[k] or ""))
      end
    end
    local head = builder()
    head.put(string.rep(" ", lw + 2))
    for k, name in ipairs(calcs) do
      head.put("  " .. string.rep(" ", cw[k] - W.width(name)))
      head.put(name, g)
    end
    push(head)
    for _, e in ipairs(legend) do
      local b = builder()
      local label = W.truncate(e.label, 24)
      local it = start(b, e)
      b.put(e.symbol or "■", e.group)
      b.put(" ")
      b.put(label, e.label_group or g)
      b.put(string.rep(" ", lw - W.width(label)))
      for k = 1, #calcs do
        local v = (e.calcs or {})[k] or ""
        b.put("  " .. string.rep(" ", cw[k] - W.width(v)))
        b.put(v, g)
      end
      finish(b, it)
      push(b)
    end
    return { lines = lines, width = width, items = items }
  end
  local beside = pos == "right" or pos == "left"
  local b = builder()
  for _, e in ipairs(legend) do
    if not beside and b.pos > 0 then
      local w = W.width(e.label) + 2
      for k = 1, #(calcs or {}) do
        w = w + W.width(calcs[k]) + W.width((e.calcs or {})[k] or "") + 3
      end
      if W.width((b.done())) + 2 + w > max then -- the next line
        push(b)
        b = builder()
      else
        b.put("  ")
      end
    end
    local it = start(b, e)
    b.put(e.symbol or "■", e.group)
    b.put(" " .. (beside and W.truncate(e.label, 24) or e.label), e.label_group or g)
    for k, name in ipairs(calcs or {}) do
      b.put(("  %s %s"):format(name, (e.calcs or {})[k] or ""), g)
    end
    finish(b, it)
    if beside then
      push(b)
      b = builder()
    end
  end
  if not beside then
    push(b)
  end
  return { lines = lines, width = width, items = items }
end

---The columns the legend takes beside the plot (with a space between), and the lines it
---takes above or below it.
local function legend_room(ctx, spec, max)
  local block = legend_block(ctx, spec, max)
  if not block then
    return 0, 0
  end
  local pos = spec.legend_position
  if pos == "right" or pos == "left" then
    return block.width + 1, 0
  end
  return 0, #block.lines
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
  local lcols, llines = legend_room(ctx, spec, ctx.width - left)
  local cols = ctx.width - left - border - right_margin(spec) - lcols
  local extra = border
    + (has_titles(spec) and 1 or 0)
    + (spec.x_axis ~= false and 1 or 0)
    + (spec.xlabel and 1 or 0)
    + llines
  local rows = ctx.height - extra
  rows = math.min(rows, spec.height or 15)
  return math.max(cols, 10), math.max(rows, spec.min_rows or ctx.min_plot_height or 3)
end

---Lines with highlight spans ({ col_s, col_e, group }).
local function add(f, text, spans)
  f.lines[#f.lines + 1] = text
  for _, s in ipairs(spans or {}) do
    f.hl[#f.hl + 1] =
      { row = #f.lines - 1, col_s = s[1], col_e = s[2], group = s[3], priority = s[4] }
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
  local ch = f.ch
  local b = builder()
  local e = f.beside and f.block.lines[r + 1] -- the legend's line beside this row
  local row = #f.lines
  if f.ll > 0 then -- a legend on the left
    local base = b.pos
    if e then
      legend_hits(f, r, row, 0)
      b.put(e.text)
      for _, sp in ipairs(e.spans) do
        b.spans[#b.spans + 1] = { base + sp[1], base + sp[2], sp[3] }
      end
    end
    b.put(string.rep(" ", f.ll - (e and W.width(e.text) or 0)))
    e = nil
  end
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
  for _, h in ipairs(body.hits or {}) do -- the body's elements (a point, a bar)
    if h.row_s == r then
      f.hits[#f.hits + 1] = {
        row_s = row,
        row_e = row + h.row_e - h.row_s,
        x = W.width((b.done())) + (h.x or 0),
        width = h.width,
        node = h.node,
        datum = h.datum,
      }
    end
  end
  local line = body.lines[r + 1] or ""
  local base = b.pos
  b.put(line)
  for _, h in ipairs(body.hl) do
    if h.row == r then
      b.spans[#b.spans + 1] = { base + h.col_s, base + h.col_e, h.group, h.priority }
    end
  end
  local pad = f.cols - W.width(line)
  if pad > 0 then
    b.put(string.rep(" ", pad))
  end
  if f.border then
    b.put(ch.v, f.g_border)
  end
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
    local at = b.pos
    legend_hits(f, r, row, W.width((b.done())))
    b.put(e.text)
    for _, sp in ipairs(e.spans) do
      b.spans[#b.spans + 1] = { at + sp[1], at + sp[2], sp[3] }
    end
  end
  add(f, b.done())
end

---The regions of the legend's items on its line `k` (0-based), drawn at `row` from `x`.
legend_hits = function(f, k, row, x)
  for _, it in ipairs(f.block.items or {}) do
    if it.line == k then
      f.hits[#f.hits + 1] =
        { row_s = row, row_e = row, x = x + it.x, width = it.width, node = it.node }
    end
  end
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

---The legend's lines above or below the plot, from its left edge.
local function legend_lines(f)
  for k, l in ipairs(f.block.lines) do
    local pad = f.left - f.ll
    legend_hits(f, k - 1, #f.lines, pad)
    local spans = {}
    for _, sp in ipairs(l.spans) do
      spans[#spans + 1] = { pad + sp[1], pad + sp[2], sp[3] }
    end
    add(f, string.rep(" ", pad) .. l.text, spans)
  end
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
  local block = legend_block(ctx, spec, ctx.width - m - (m > 0 and 1 or 0))
  local pos = block and spec.legend_position
  local ll = (block and pos == "left") and block.width + 1 or 0
  local f = {
    block = block or { lines = {} },
    beside = pos == "right" or pos == "left",
    ll = ll,
    spec = spec,
    ch = spec.chars or borders.STYLES.single,
    g_border = ctx.css:border_hl("plot"),
    g_axis = ctx.css:hl("axis"),
    g_legend = ctx.css:hl("legend"),
    cols = cols,
    m = m,
    m2 = right_margin(spec),
    rw = right_widths(spec),
    left = ll + m + (m > 0 and 1 or 0),
    border = border,
    plot_w = cols + (border and 2 or 0),
    lines = {},
    hl = {},
    hits = {},
  }
  if pos == "top" then
    legend_lines(f)
  end
  if has_titles(spec) then
    local g = ctx.css:hl("axis-title")
    local t = string.rep(" ", ll) .. W.truncate(spec.ylabel or "", ctx.width)
    local spans = spec.ylabel and { { ll, #t, g } } or {}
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
  if pos == "bottom" then
    legend_lines(f)
  end
  return { lines = f.lines, hl = f.hl, hits = #f.hits > 0 and f.hits or nil }
end

M.builder = builder

return M
