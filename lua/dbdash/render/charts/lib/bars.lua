-- Shared bar drawing for bar charts and histograms.
--
-- Bars are categories with one segment per series. Options after Chart.js / ECharts:
--   show.stacked     true: segments on top of each other (default: side by side)
--   show.sort        asc / desc (by value, or total when stacked)
--   show.top         keep the first N categories (after sorting)
-- Appearance (CSS):
--   bar   width (vertical: columns per bar; horizontal: lines per bar), gap (between
--         categories)
--   value display: none hides the values; position: inside puts them in the bar end
--   axes.y_axis.min_value / max_value   the value axis (the baseline of the bars)
--   mark_lines       reference lines on the value axis (a value, mean, min, max)
local N = require("dbdash.render.charts.lib.numbers")
local C = require("dbdash.render.charts.lib.common")
local W = require("dbdash.util.width")

local M = {}

local nn = require("dbdash.util.null").nn

local EIGHTHS_H = { "▏", "▎", "▍", "▌", "▋", "▊", "▉", "█" }
local EIGHTHS_V = { "▁", "▂", "▃", "▄", "▅", "▆", "▇", "█" }

---Horizontal bar of `len` cells (fractional with eighths when `fine`).
local function hbar(len, fine, glyph)
  if not fine then
    return string.rep(glyph or "■", math.floor(len + 0.5))
  end
  local full = math.floor(len)
  local rest = math.floor((len - full) * 8 + 0.5)
  if rest == 8 then
    full, rest = full + 1, 0
  end
  return string.rep("█", full) .. (rest > 0 and EIGHTHS_H[rest] or "")
end

---@class dbdash.render.Bar
---@field label string
---@field value number
---@field group string
---@field segments { value: number, group: string, series: string? }[]?
---@field from number? where the bar starts on the value axis (default 0: floating bars,
---a waterfall's and a dumbbell's)
---@field text string? its value's text (default the sum of its segments)

---Every bar's segments (a plain bar is one segment).
local function segments(b)
  return b.segments
    or { { value = b.value, group = b.group, item = b.item, elo = b.elo, ehi = b.ehi } }
end

---The ends of a segment's error bar (nil without one): value - below, value + above.
local function error_ends(s, from)
  if s.elo or s.ehi then
    local v = (from or 0) + s.value
    return v - (s.elo or 0), v + (s.ehi or 0)
  end
end

---A bar's element (render/content/chart.lua: bar[category][series], in result order).
local function bar_node(ctx, k)
  return k and require("dbdash.render.content.find").item(ctx.css.node, "bars", k) or nil
end

---A segment's region (its bar element, its datum: category, series, value), when it has an
---element.
local function seg_hit(ctx, hits, b, s, rows, x, width, number)
  local node = bar_node(ctx, s.item)
  if not node or width <= 0 or rows[2] < rows[1] then
    return
  end
  local text = N.text(s.value, number)
  hits[#hits + 1] = {
    row_s = rows[1],
    row_e = rows[2],
    x = x,
    width = width,
    node = node,
    datum = {
      category = b.label,
      series = s.series,
      value = s.value,
      title = s.series and ("%s\n%s: %s"):format(b.label, s.series, text)
        or ("%s: %s"):format(b.label, text),
    },
  }
end

---The color of a bar: its own element's (bar.<category>, bar[category=...]), else its
---series'.
local function bar_group(ctx, k, series_group)
  local node = bar_node(ctx, k)
  local own = node and require("dbdash.css.style").get(node).color
  if node and own then
    return require("dbdash.css").hl_of(node)
  end
  return series_group
end

---The group of a segment's value label, or false when its value element is hidden.
local function value_group(ctx, seg)
  local node = require("dbdash.render.content.find").child(bar_node(ctx, seg and seg.item), "value")
  if not node then
    return ctx.css:hl("value")
  end
  if require("dbdash.css.style").get(node).display == "none" then
    return false
  end
  return require("dbdash.css").hl_of(node)
end

---The values shown along the value axis, and their range.
local function value_range(bars, stacked, axes)
  local lo, hi, all = 0, 0, {}
  local any = false
  for _, b in ipairs(bars) do
    any = any or #segments(b) > 0
  end
  for _, b in ipairs(bars) do
    local pos, neg, from = 0, 0, b.from or 0
    -- every series turned off: the axis of their values, no bars (the legend turns one on)
    for _, s in ipairs(any and segments(b) or b.kept or {}) do
      all[#all + 1] = s.value
      if stacked then
        if s.value >= 0 then
          pos = pos + s.value
        else
          neg = neg + s.value
        end
      else
        lo, hi = math.min(lo, from, from + s.value), math.max(hi, from, from + s.value)
        local e1, e2 = error_ends(s, b.from)
        if e1 then -- an error bar's ends
          lo, hi = math.min(lo, e1), math.max(hi, e2)
        end
      end
    end
    if stacked then
      lo, hi = math.min(lo, neg), math.max(hi, pos)
    end
  end
  if axes then
    local soft = axes.ysoft -- soft_min / soft_max widen it; centered_zero centers it
    lo, hi = math.min(lo, soft.min or lo), math.max(hi, soft.max or hi)
    if soft.centered then
      local m = math.max(math.abs(lo), math.abs(hi))
      lo, hi = -m, m
    end
    lo, hi = axes.ymin or lo, axes.ymax or hi
  end
  return lo, hi, all
end

---Reference line values (numbers, or mean / min / max of `all`, labeled in the number
---spec `spec`).
local function mark_values(marks, all, spec)
  local out = {}
  for k, m in ipairs(marks or {}) do
    local v = nn(m.value)
    local x = tonumber(v)
    if not x and #all > 0 then
      if v == "mean" or v == "average" then
        local s = 0
        for _, a in ipairs(all) do
          s = s + a
        end
        x = s / #all
      elseif v == "min" then
        x = math.min(unpack(all))
      elseif v == "max" then
        x = math.max(unpack(all))
      end
    end
    if x then
      out[#out + 1] = {
        value = x,
        label = nn(m.label) or (type(v) == "string" and ("%s %s"):format(v, N.text(x, spec))),
        class = nn(m.class),
        index = k,
      }
    end
  end
  return out
end

---The group of the k-th mark line: its element's color (mark.<class>, mark[label=...]).
local function mark_group(ctx, m)
  return C.item_hl(ctx, "marks", m.index, "mark")
    or ctx.css:hl("mark", { classes = m.class and { m.class } or nil })
end
M.mark_group = mark_group

---@class dbdash.render.charts.lib.bars.HorizontalOpts
---@field xlabel string?
---@field ylabel string?
---@field show table the show
---@field background string? the tracks' group (bar { --background })
---@field connectors { levels: number[], mode: string, group: string }? a waterfall's
---@field min_length integer? bar { --min-length }: a value's bar at least that long
---@field show_values boolean
---@field fine boolean
---@field glyph string?
---@field value_number dbdash.charts.NumberSpec
---@field stacked boolean?
---@field bar_width integer?
---@field bar_gap integer?
---@field inside boolean?
---@field axes table?
---@field marks table?
---@field legend table?
---@field legend_position string?

---The rows of horizontal bars: every segment (grouped) or bar (stacked), `thick` lines
---each, `gap` blank rows between bars.
local function bar_rows(bars, stacked, thick, gap)
  local rows = {}
  for bi, b in ipairs(bars) do
    if bi > 1 then
      for _ = 1, gap do
        rows[#rows + 1] = { blank = true }
      end
    end
    local segs = segments(b)
    local groups = stacked and { segs } or vim.tbl_map(function(s)
      return { s }
    end, segs)
    if #groups == 0 then -- (its series all turned off: its label, no bar)
      groups = { {} }
    end
    for gi, g in ipairs(groups) do
      for k = 1, thick do
        rows[#rows + 1] =
          { bar = b, segs = g, label = (gi == 1 and k == 1) and b.label or "", first = k == 1 }
      end
    end
  end
  return rows
end

---One row of horizontal bars (`g`: { zero, span, room, stacked }): its segments from the
---zero column (negative ones to the left), then its value after the bar or inside its end.
---@return string line
local function bar_line(ctx, g, r, i, text, o, hl)
  local line = ""
  local base = r.bar.from and g.col_of(r.bar.from) or g.zero
  local cursor_pos, cursor_neg = base, base
  local cells = {} -- { start, text, group }
  for _, s in ipairs(r.segs) do
    local len = g.span > 0 and math.abs(s.value) / g.span * g.room or 0
    if s.value ~= 0 and o.min_length then -- bar { --min-length } (ECharts barMinHeight)
      len = math.max(len, o.min_length)
    end
    local bar = hbar(len, o.fine, o.glyph)
    if o.lollipop then -- a stem to a dot at its end (a dumbbell: a dot at each end)
      local n = math.max(1, math.floor(len + 0.5))
      local dot_start = r.bar.from and n > 1 and "●" or ""
      bar = dot_start .. string.rep("─", n - 1 - W.width(dot_start)) .. "●"
      if s.value < 0 then
        bar = "●" .. string.rep("─", n - 1 - W.width(dot_start)) .. dot_start
      end
    end
    local bw = W.width(bar)
    local start
    if s.value < 0 then
      start = math.max(0, (g.stacked and cursor_neg or base) - bw)
      cursor_neg = start
    else
      start = g.stacked and cursor_pos or base
      cursor_pos = start + bw
    end
    cells[#cells + 1] = { start, bar, s.group }
    seg_hit(ctx, g.hits, r.bar, s, { i - 1, i - 1 }, start, bw, o.value_number)
  end
  -- the line cell by cell: the bars, then error bars over them (├──┤, series > errorbar)
  local chars, groups = {}, {}
  for _, c in ipairs(cells) do
    local k = c[1]
    for ch in W.chars(c[2]) do
      chars[k], groups[k] = ch, c[3]
      k = k + 1
    end
  end
  if o.background then -- the bar's track (ECharts showBackground): the rest of its lane
    for k = 0, g.room - 1 do
      if not chars[k] then
        chars[k], groups[k] = "░", o.background
      end
    end
  end
  if not g.stacked then
    for _, sg in ipairs(r.segs) do
      local e1, e2 = error_ends(sg, r.bar.from)
      local eg = e1 and o.error_group and o.error_group(sg)
      if eg then
        local c1, c2 = g.col_of(e1), g.col_of(e2)
        for k = c1, c2 do
          chars[k], groups[k] = k == c1 and "├" or k == c2 and "┤" or "─", eg
        end
      end
    end
  end
  local last = -1
  for k in pairs(chars) do
    last = math.max(last, k)
  end
  local pos, run_start, run_group = 0, nil, nil
  local function close(at)
    if run_group then
      hl[#hl + 1] = { row = i - 1, col_s = run_start, col_e = at, group = run_group }
    end
  end
  for k = 0, last do
    local ch, gr = chars[k] or " ", chars[k] and groups[k] or nil
    if gr ~= run_group then
      close(#line)
      run_start, run_group = #line, gr
    end
    line = line .. ch
    pos = k + 1
  end
  close(#line)
  line = line:gsub(" +$", "")
  local vg = o.show_values and r.first and text and value_group(ctx, r.segs[1])
  if not vg then
    return line
  end
  if o.inside and pos >= W.width(text) + 1 then
    -- the value inside the end of the bar (ECharts label.position: insideRight)
    local keep = W.truncate(line, pos - W.width(text) - 1, "")
    line = keep .. " " .. text
    hl[#hl + 1] = { row = i - 1, col_s = #keep, col_e = #line, group = vg, priority = 110 }
  else
    local before = #line
    line = line .. " " .. text
    hl[#hl + 1] = { row = i - 1, col_s = before + 1, col_e = #line, group = vg }
  end
  return line
end

---A column of ┆ at column `c` down the bar lines: after a shorter line, or over a blank.
local function mark_column(lines, hl, c, group)
  for i = 1, #lines do
    local l = lines[i]
    local w = W.width(l)
    if w <= c then
      local add = string.rep(" ", c - w) .. "┆"
      hl[#hl + 1] = { row = i - 1, col_s = #l + #add - #"┆", col_e = #l + #add, group = group }
      lines[i] = l .. add
    elseif W.width(W.truncate(l, c, "")) == c then
      -- over a blank (or the end of a value): replace the cell at c
      local head = W.truncate(l, c, "")
      local rest = l:sub(#head + 1)
      local ch = rest:match("^[%z\1-\127\194-\244][\128-\191]*") or ""
      if ch == " " then
        lines[i] = head .. "┆" .. rest:sub(2)
        for _, h in ipairs(hl) do
          if h.row == i - 1 and h.col_s > #head then
            h.col_s, h.col_e = h.col_s + #"┆" - 1, h.col_e + #"┆" - 1
          end
        end
        hl[#hl + 1] = { row = i - 1, col_s = #head, col_e = #head + #"┆", group = group }
      end
    end
  end
end

---show.thresholds on horizontal bars (thresholds_style, lib/bands): a column of ┆ at each
---step (line, dashed), a band of columns behind it (area).
local function horizontal_thresholds(ctx, o, body, cols, col_of, minv, maxv)
  local B = require("dbdash.render.charts.lib.bands")
  local ts = B.style(o.show)
  if not (ts.line or ts.dashed or ts.area) then
    return
  end
  for _, b in ipairs(B.bands(o.show)) do
    if ts.area then
      for i, l in ipairs(body.lines) do -- the band reaches past the bars
        body.lines[i] = l .. string.rep(" ", math.max(0, cols - W.width(l)))
      end
      local from, to = math.max(minv, b.from or minv), math.min(maxv, b.to or maxv)
      if to > from then
        local g = B.group(ctx, "threshold", { b.class }, "background-color")
        B.paint(body, 0, #body.lines - 1, col_of(from), col_of(to) - 1, g)
      end
    end
    local v = nn(o.show.thresholds_below) == true and b.to or b.from
    if (ts.line or ts.dashed) and v and v >= minv and v <= maxv then
      mark_column(body.lines, body.hl, col_of(v), B.group(ctx, "threshold", { b.class }, "color"))
    end
  end
end

---The bars from category `from` to `to` (labels; nil: the first, the last): their indexes.
local function category_range(bars, from, to)
  local a, z = 1, #bars
  for i, b in ipairs(bars) do
    if from ~= nil and b.label == tostring(from) then
      a = i
    end
    if to ~= nil and b.label == tostring(to) then
      z = i
    end
  end
  return math.min(a, z), math.max(a, z)
end

---mark_areas on horizontal bars (lib/bands): a band of columns over the values (axis y),
---or of the lines of the categories from..to (axis x).
local function horizontal_areas(ctx, o, body, rows, cols, col_of, minv, maxv)
  local B = require("dbdash.render.charts.lib.bands")
  local areas = B.areas(o.show)
  if #areas == 0 then
    return
  end
  for i, l in ipairs(body.lines) do -- the bands reach past the bars
    body.lines[i] = l .. string.rep(" ", math.max(0, cols - W.width(l)))
  end
  local bars, index = {}, {}
  for _, r in ipairs(rows) do
    if r.bar and not index[r.bar] then
      bars[#bars + 1] = r.bar
      index[r.bar] = #bars
    end
  end
  for _, a in ipairs(areas) do
    local g = B.group(ctx, "mark-area", a.classes, "background-color")
    if a.axis == "x" then
      local first, last = category_range(bars, a.from, a.to)
      local r1, r2
      for i, r in ipairs(rows) do
        local k = r.bar and index[r.bar]
        if k and k >= first and k <= last then
          r1, r2 = r1 or i - 1, i - 1
        end
      end
      if r1 then
        B.paint(body, r1, r2, 0, cols - 1, g)
      end
    else
      local from = math.max(minv, tonumber(a.from) or minv)
      local to = math.min(maxv, tonumber(a.to) or maxv)
      if to > from then
        B.paint(body, 0, #body.lines - 1, col_of(from), col_of(to) - 1, g)
      end
    end
  end
end

---Reference lines of horizontal bars: a column of ┆ at each value, their labels on a line
---below the bars (added to `lines`; returns whether it was).
local function horizontal_marks(ctx, lines, hl, marks, col_of)
  table.sort(marks, function(a, b)
    return a.value < b.value
  end)
  local label_line, label_hl = "", {}
  for _, m in ipairs(marks) do
    local c = col_of(m.value)
    local group = mark_group(ctx, m)
    mark_column(lines, hl, c, group)
    if m.label then
      local at = math.max(
        W.width(label_line) + (label_line ~= "" and 1 or 0),
        c - math.floor(W.width(m.label) / 2)
      )
      local before = label_line .. string.rep(" ", at - W.width(label_line))
      label_line = before .. m.label
      label_hl[#label_hl + 1] = { col_s = #before, col_e = #label_line, group = group }
    end
  end
  if label_line == "" then
    return false
  end
  lines[#lines + 1] = label_line
  for _, h in ipairs(label_hl) do
    hl[#hl + 1] = { row = #lines - 1, col_s = h.col_s, col_e = h.col_e, group = h.group }
  end
  return true
end

---Horizontal bars: one row (or bar_width rows) per bar, labels on the left, values after.
---@param bars dbdash.render.Bar[]
---@param o dbdash.render.charts.lib.bars.HorizontalOpts
function M.horizontal(ctx, bars, o)
  local stacked = o.stacked
  local gap = math.max(
    0,
    o.bar_gap or ((not stacked and #(bars[1] and segments(bars[1]) or {}) > 1) and 1 or 0)
  )
  local minv, maxv, all = value_range(bars, stacked, o.axes)
  local rows = bar_rows(bars, stacked, math.max(1, o.bar_width or 1), gap)
  local labels, vw, texts = {}, 0, {}
  for i, r in ipairs(rows) do
    labels[i] = r.label or ""
    if r.segs and #r.segs > 0 and r.first then
      local total = 0
      for _, s in ipairs(r.segs) do
        total = total + s.value
      end
      texts[i] = r.bar.text or N.text(total, o.value_number)
      vw = math.max(vw, W.width(texts[i]))
    end
  end
  local spec = {
    xlabel = o.xlabel,
    ylabel = o.ylabel,
    placement = o.axes and o.axes.placement,
    ylabels = labels,
    x_axis = false,
    height = math.max(#rows, 1),
    min_rows = math.max(#rows, 1),
    legend = o.legend,
    legend_calcs = o.legend and o.legend.calcs,
    legend_position = o.legend_position,
  }
  for i, l in ipairs(spec.ylabels) do
    spec.ylabels[i] = W.truncate(l, math.max(8, math.floor(ctx.width / 3)))
  end
  local cols = ctx.frame.plot_size(ctx, spec)
  local g = {
    stacked = stacked,
    span = maxv - minv,
    room = cols - ((o.show_values and not o.inside) and (vw + 1) or 0),
  }
  local function col_of(v)
    return g.span > 0 and math.floor((v - minv) / g.span * g.room + 0.5) or 0
  end
  g.zero = col_of(math.max(minv, math.min(0, maxv)))
  g.col_of, g.hits = col_of, {}
  local lines, hl, yticks = {}, {}, {}
  for i, r in ipairs(rows) do
    lines[i] = r.segs and bar_line(ctx, g, r, i, texts[i], o, hl) or ""
    if labels[i] ~= "" then
      yticks[#yticks + 1] = { row = i - 1, label = spec.ylabels[i] }
    end
  end
  -- The plot spans the whole value axis (max_value may be past the longest bar; no bar:
  -- every series turned off).
  local drawn = false
  for _, r in ipairs(rows) do
    drawn = drawn or (r.segs ~= nil and #r.segs > 0)
  end
  if (o.axes and (o.axes.ymax or o.axes.ymin)) or not drawn then
    for i, l in ipairs(lines) do
      lines[i] = l .. string.rep(" ", math.max(0, cols - W.width(l)))
    end
  end
  horizontal_thresholds(ctx, o, { lines = lines, hl = hl }, cols, col_of, minv, maxv)
  horizontal_areas(ctx, o, { lines = lines, hl = hl }, rows, cols, col_of, minv, maxv)
  if horizontal_marks(ctx, lines, hl, mark_values(o.marks, all, o.value_number), col_of) then
    spec.min_rows = #lines
  end
  spec.yticks = yticks
  return ctx.frame.render(ctx, spec, { lines = lines, hl = hl, hits = g.hits })
end

---Fill column c from `from` (rows of height, float) to `to`: full blocks, an eighth on top.
local function fill(g, c, from, to, group)
  local rows = g.rows
  local full_from, full_to = math.floor(from + 0.5), math.floor(to)
  for k = full_from, full_to - 1 do
    g:put(rows - 1 - k, c, "█", group)
  end
  local rest = math.floor((to - full_to) * 8 + 0.5)
  if rest > 0 and full_to < rows and full_to >= full_from then
    g:put(rows - 1 - full_to, c, EIGHTHS_V[rest], group)
  end
end

M.fill = fill

---Text from (r, start) on, a character (of any width) per cell.
local function put_text(g, r, start, text, group)
  local k = 0
  for ch in W.chars(text) do
    g:put(r, start + k, ch, group)
    k = k + 1
  end
end

---A value over (or, inside, at the top of) a bar `width` cells wide at column `at`, the
---bar's top at height `to`: only when that cell is free (inside: over the bar). A negative
---bar's (`down`, its bottom at height `to`) goes under it (inside: at its bottom).
local function put_value(g, o, text, at, to, room, group, down)
  local r
  if down then
    r = o.inside and (g.rows - 1 - math.floor(to + 0.5)) or (g.rows - math.floor(to + 0.5))
  else
    r = o.inside and (g.rows - math.floor(to)) or (g.rows - 1 - math.min(math.ceil(to), g.rows - 1))
  end
  if W.width(text) <= room and r >= 0 and r < g.rows and (o.inside or not g.cells[r][at]) then
    put_text(g, r, at, text, group)
  end
end

---Bar i of vertical bars (`v`: { slot, bw, height_of, lo, stacked }): its segments side
---by side (grouped) or on top of each other (stacked), with their values. Returns the
---column of its center.
local function vertical_bar(ctx, g, v, i, b, o)
  local bw, lo = v.bw, v.lo
  local segs = segments(b)
  local width_all = v.stacked and bw or bw * #segs
  local c0 = (i - 1) * v.slot + math.floor((v.slot - width_all) / 2)
  local pos, neg, total = 0, 0, 0 -- stacked: rises up from zero, falls down from it
  local from = b.from or 0
  for si, s in ipairs(segs) do
    local start_c = v.stacked and c0 or (c0 + (si - 1) * bw)
    -- side by side: from `from` to from + value, whichever way it goes
    local a, z = math.min(from, from + s.value), math.max(from, from + s.value)
    if v.stacked then
      if s.value >= 0 then
        a, z, pos = pos, pos + s.value, pos + s.value
      else
        a, z, neg = neg + s.value, neg, neg + s.value
      end
    end
    local base, to = v.height_of(math.max(lo, a)), v.height_of(z)
    if s.value ~= 0 and o.min_length and to - base < o.min_length then -- --min-length
      if s.value > 0 then
        to = base + o.min_length
      else
        base = to - o.min_length
      end
    end
    for c = start_c, start_c + bw - 1 do
      if c < g.cols then
        fill(g, c, base, to, s.group)
      end
    end
    local rows = { math.max(0, g.rows - math.ceil(to)), g.rows - 1 - math.floor(base + 0.5) }
    seg_hit(ctx, v.hits, b, s, rows, start_c, math.min(bw, g.cols - start_c), o.value_number)
    total = total + s.value
    local e1, e2
    if not v.stacked then
      e1, e2 = error_ends(s, b.from)
    end
    local eg = e1 and o.error_group and o.error_group(s)
    if eg then -- an error bar through the bar's middle: ┬ │ ┴ (series > errorbar)
      local mid = start_c + math.floor((bw - 1) / 2)
      local r1 = g.rows - 1 - math.floor(v.height_of(e2))
      local r2 = g.rows - 1 - math.floor(v.height_of(e1))
      for r = math.max(0, r1), math.min(g.rows - 1, r2) do
        g:put(r, mid, r == r1 and "┬" or r == r2 and "┴" or "│", eg)
      end
    end
    local vg = o.show_values and not v.stacked and value_group(ctx, s)
    if vg then
      local text = b.text or N.text(s.value, o.value_number)
      local down = s.value < 0 and not b.from
      local at = start_c + math.floor((bw - W.width(text)) / 2)
      put_value(g, o, text, at, down and base or to, bw + 1, vg, down)
    end
  end
  local svg = o.show_values and v.stacked and value_group(ctx, segs[1])
  if svg then
    local text = N.text(total, o.value_number)
    local down = total < 0
    local h = v.height_of(down and math.max(lo, neg) or pos)
    put_value(g, o, text, c0 + math.floor((bw - W.width(text)) / 2), h, v.slot, svg, down)
  end
  if o.background then -- the bar's track (ECharts showBackground): the rest of its lane
    for c = c0, math.min(g.cols - 1, c0 + width_all - 1) do
      for r = 0, g.rows - 1 do
        g:put(r, c, "░", o.background, true)
      end
    end
  end
  return c0 + math.floor(width_all / 2)
end

---A waterfall's connectors (o.connectors: a level each from bar k to bar k + 1): ┄ at the
---level's row between the bars (between) or across them (spanning), over blank cells.
local function connectors(o, g, v, n)
  local cn = o.connectors
  if not cn then
    return
  end
  for k = 1, n - 1 do
    local level = cn.levels[k]
    if level then
      local r = math.max(0, math.min(g.rows - 1, g.rows - math.ceil(v.height_of(level))))
      local s1 = (k - 1) * v.slot + math.floor((v.slot - v.bw) / 2)
      local s2 = k * v.slot + math.floor((v.slot - v.bw) / 2)
      local a, z = s1 + v.bw, s2 - 1
      if cn.mode == "spanning" then
        a, z = s1, s2 + v.bw - 1
      end
      for c = a, math.min(g.cols - 1, z) do
        g:put(r, c, "┄", cn.group, true)
      end
    end
  end
end

---show.thresholds' lines on vertical bars (thresholds_style line: ─, dashed: ┄) over the
---empty cells.
local function vertical_threshold_lines(ctx, o, g, lo, hi)
  local B = require("dbdash.render.charts.lib.bands")
  local ts = B.style(o.show)
  if not (ts.line or ts.dashed) then
    return
  end
  for _, b in ipairs(B.bands(o.show)) do
    local at = nn(o.show.thresholds_below) == true and b.to or b.from
    if at and at >= lo and at <= hi then
      -- the row of a tick at it (C.y_ticks)
      local r = g.rows - 1 - math.floor((at - lo) / (hi - lo) * (g.rows - 1) + 0.5)
      local group = B.group(ctx, "threshold", { b.class }, "color")
      for c = 0, g.cols - 1 do
        if r >= 0 and r < g.rows then
          g:put(r, c, ts.dashed and "┄" or "─", group, true)
        end
      end
    end
  end
end

---mark_areas on vertical bars (lib/bands): bands of rows over the values (axis y) or of
---the columns of the categories from..to (axis x), their labels written at their top left
---(over blank cells); the bands to paint after the grid's output.
local function vertical_areas(ctx, o, g, bars, v, lo, hi)
  local B = require("dbdash.render.charts.lib.bands")
  local out = {}
  for _, a in ipairs(B.areas(o.show)) do
    local bg = B.group(ctx, "mark-area", a.classes, "background-color")
    local r1, r2, c1, c2 = 0, g.rows - 1, 0, g.cols - 1
    if a.axis == "x" then
      local first, last = category_range(bars, a.from, a.to)
      c1, c2 = (first - 1) * v.slot, last * v.slot - 1
    else
      local from = math.max(lo, tonumber(a.from) or lo)
      local to = math.min(hi, tonumber(a.to) or hi)
      r1, r2 = g.rows - math.ceil(v.height_of(to)), g.rows - 1 - math.floor(v.height_of(from))
    end
    out[#out + 1] = { r1, r2, c1, c2, bg }
    if a.label then
      local group = ctx.css:hl("mark-area", { classes = a.classes })
      local k = 0
      for ch in W.chars(a.label) do
        g:put(math.max(0, r1), math.min(g.cols - 1, c1 + k), ch, group, true)
        k = k + 1
      end
    end
  end
  return out
end

---show.thresholds' areas on vertical bars (thresholds_style area): bands of rows.
local function vertical_threshold_areas(ctx, o, out, v, lo, hi)
  local B = require("dbdash.render.charts.lib.bands")
  if not B.style(o.show).area then
    return
  end
  local rows = #out.lines
  for _, b in ipairs(B.bands(o.show)) do
    local from, to = math.max(lo, b.from or lo), math.min(hi, b.to or hi)
    if to > from then
      local top = rows - math.ceil(v.height_of(to))
      local bottom = rows - 1 - math.floor(v.height_of(from))
      local g = B.group(ctx, "threshold", { b.class }, "background-color")
      B.paint(out, top, bottom, 0, math.huge, g)
    end
  end
end

---Vertical bars: columns with eighth-block tops, category labels below.
function M.vertical(ctx, bars, o)
  local stacked = o.stacked
  local minv, maxv, all = value_range(bars, stacked, o.axes)
  -- from zero up, unless there are values below it
  local ymin = o.axes and o.axes.ymin or (minv >= 0 and 0 or nil)
  local lo, hi = C.limits(ctx, minv, maxv, ymin, o.axes and o.axes.ymax, o.axes and o.axes.ysoft)
  local spec = {
    xlabel = o.xlabel,
    ylabel = o.ylabel,
    placement = o.axes and o.axes.placement,
    height = ctx.plot_height,
    legend = o.legend,
    legend_calcs = o.legend and o.legend.calcs,
    legend_position = o.legend_position,
  }
  local _, labels = C.y_ticks(ctx, lo, hi, 15, o.value_number)
  spec.ylabels = labels
  local _, rows = ctx.frame.plot_size(ctx, spec)
  spec.yticks, spec.ylabels = C.y_ticks(ctx, lo, hi, rows, o.value_number)
  local cols
  cols, rows = ctx.frame.plot_size(ctx, spec)
  local nseg = (not stacked and bars[1]) and #segments(bars[1]) or 1
  local slot = math.max(1, math.floor(cols / math.max(#bars, 1)))
  local inner = math.max(1, slot - (o.bar_gap or (slot > 2 and 1 or 0)))
  local v = {
    slot = slot,
    lo = lo,
    stacked = stacked,
    bw = o.bar_width and math.max(1, math.min(o.bar_width, math.floor(inner / nseg)))
      or math.max(1, math.floor(inner / nseg)),
    height_of = function(x)
      return hi > lo and math.max(0, x - lo) / (hi - lo) * rows or 0
    end,
    hits = {},
  }
  local g = require("dbdash.render.charts.lib.grid").new(rows, cols)
  local centers = {}
  for i, b in ipairs(bars) do
    centers[i] = vertical_bar(ctx, g, v, i, b, o)
  end
  vertical_threshold_lines(ctx, o, g, lo, hi)
  connectors(o, g, v, #bars)
  -- Reference lines: a row of ┄ at the value over the empty cells, the label at the end.
  for _, m in ipairs(mark_values(o.marks, all, o.value_number)) do
    local r = rows - 1 - math.floor(v.height_of(m.value))
    if r >= 0 and r < rows then
      local group = mark_group(ctx, m)
      for c = 0, cols - 1 do
        g:put(r, c, "┄", group, true)
      end
      if m.label then
        put_text(g, r, cols - W.width(m.label), m.label, group)
      end
    end
  end
  local areas = vertical_areas(ctx, o, g, bars, v, lo, hi)
  local out = g:output()
  out.hits = v.hits
  vertical_threshold_areas(ctx, o, out, v, lo, hi)
  local B = require("dbdash.render.charts.lib.bands")
  for _, a in ipairs(areas) do
    B.paint(out, a[1], a[2], a[3], a[4], a[5])
  end
  -- Label every bar, truncated to its slot; with very narrow slots, label every k-th bar.
  spec.xticks = {}
  local every = slot >= 4 and 1 or math.ceil(4 / slot)
  for i = 1, #bars, every do
    local label = slot >= 4 and W.truncate(bars[i].label, slot - 1) or bars[i].label
    spec.xticks[#spec.xticks + 1] = { col = centers[i], label = label }
  end
  return ctx.frame.render(ctx, spec, out)
end

---The bars sorted by their totals (show.sort: asc / desc) and cut to show.top.
local function ordered(bars, show)
  local order = nn(show.sort)
  if order == "asc" or order == "desc" then
    local function total(b)
      local t = 0
      for _, s in ipairs(segments(b)) do
        t = t + s.value
      end
      return t
    end
    table.sort(bars, function(a, b)
      if order == "asc" then
        return total(a) < total(b)
      end
      return total(a) > total(b)
    end)
  end
  local top = tonumber(nn(show.top))
  if top and #bars > top then
    bars = { unpack(bars, 1, top) }
  end
  return bars
end

---Bars from x_column and y_column / y_columns / series_column (bar charts), sorted and
---cut to style.top. Returns the bars and the legend (several series).
---A single series' bar color: its value's class (thresholds_style: series, Grafana's
---color from thresholds), else the series'.
local function series_color(ctx, show, v, label)
  local B = require("dbdash.render.charts.lib.bands")
  local g = B.style(show).series and B.group(ctx, "threshold", C.value_classes(v, show), "color")
  return g or C.color(ctx, show, 1, nil, label)
end

---Each segment in its value's color along chart { --color-scale } or --color-steps
---(lib/colorscale, as a heat map's: ECharts visualMap); as they are without either.
local function color_by_value(ctx, show, bars)
  local chart = ctx.css:get()
  if not chart["--color-scale"] and not chart["--color-steps"] then
    return
  end
  local lo, hi
  for _, b in ipairs(bars) do
    for _, sg in ipairs(segments(b)) do
      lo, hi = math.min(lo or sg.value, sg.value), math.max(hi or sg.value, sg.value)
    end
  end
  if not lo then
    return
  end
  local scale =
    require("dbdash.render.charts.lib.colorscale").colors(show, { lo = lo, hi = hi }, ctx)
  for _, b in ipairs(bars) do
    if b.segments then
      for _, sg in ipairs(b.segments) do
        sg.group = ctx.color(scale.color(sg.value))
      end
    else
      b.group = ctx.color(scale.color(b.value))
    end
  end
end

---Each bar's segments as their shares of it, in percent (stacked: percent; ECharts and
---Grafana percent stacking).
local function to_percent(bars)
  for _, b in ipairs(bars) do
    local total = 0
    for _, sg in ipairs(b.segments or {}) do
      total = total + math.abs(sg.value)
    end
    for _, sg in ipairs(b.segments or {}) do
      sg.value = total > 0 and sg.value / total * 100 or 0
    end
  end
end

---The legend and the bars' segments without the hidden series (C.shown).
local function without_hidden(ctx, bars, legend)
  local hidden, kept = {}, {}
  for i, e in ipairs(legend) do
    if C.shown(ctx, i, e.label) then
      kept[#kept + 1] = e
    else
      hidden[e.label] = true
      if C.off(ctx, i) then
        kept[#kept + 1] = C.off_entry(ctx, i, e.label)
      end
    end
  end
  if not next(hidden) then
    return legend
  end
  for _, b in ipairs(bars) do
    if b.segments then
      -- (its segments kept for the value axis when no series shows: value_range)
      b.kept = b.segments
      b.segments = vim.tbl_filter(function(sg)
        return not hidden[sg.series]
      end, b.segments)
    end
  end
  return kept
end

---The legend's calcs (C.legend_calcs) of each series' values, by its label.
local function legend_calcs(show, bars, legend)
  local by = {}
  for _, b in ipairs(bars) do
    for _, sg in ipairs(b.segments or {}) do
      if sg.series then
        by[sg.series] = by[sg.series] or {}
        table.insert(by[sg.series], sg.value)
      end
    end
  end
  local values = {}
  for i, e in ipairs(legend) do
    values[i] = by[e.label] or {}
  end
  return C.legend_calcs(show, legend, values, C.axes(show).ynumber)
end

function M.from_show(rs, show, ctx)
  local bars, legend = {}, nil
  if nn(show.series_column) then
    local xaxis, long = C.long(rs, show)
    legend = {}
    for i, s in ipairs(long) do
      legend[i] = {
        label = s.label,
        group = C.color(ctx, show, i, nil, s.label),
        label_group = C.item_hl(ctx, "legend", i, "legend"),
      }
    end
    for ci, label in ipairs(xaxis.labels) do
      local segs = {}
      for si, s in ipairs(long) do
        local v = 0
        for _, p in ipairs(s.points) do
          if p.x == xaxis.values[ci] then
            v = p.y
          end
        end
        local k = (ci - 1) * #long + si
        segs[si] =
          { value = v, group = bar_group(ctx, k, legend[si].group), series = s.label, item = k }
      end
      bars[ci] = { label = label, segments = segs }
    end
  else
    local xaxis = C.x_axis(rs, show) -- its labels: a time axis' are times (C.time_labels)
    local series = C.series(rs, show)
    local fi = nn(show.from_column) and C.col(rs, show.from_column, "from_column")
    local vf = C.axes(show).ynumber
    local entries = {} -- (several series: their legend)
    if #series > 1 then
      for i, s in ipairs(series) do
        entries[i] = {
          label = s.label,
          group = C.color(ctx, show, i, nil, s.label),
          label_group = C.item_hl(ctx, "legend", i, "legend"),
        }
      end
      legend = entries
    end
    for r, row in ipairs(rs.rows) do
      local label = xaxis.labels[r]
      if xaxis.time and not xaxis.values[r] then
        goto continue -- a time that does not read
      end
      if #series == 1 then
        local v = C.num(row[series[1].index]) or (C.nulls(show) == "zero" and 0 or nil)
        local from = fi and C.num(row[fi])
        if v then
          local k = #bars + 1
          local below, above = C.error_of(series[1], row)
          bars[k] = {
            label = label,
            elo = below,
            ehi = above,
            value = from and v - from or v,
            from = from or nil, -- from_column: a bar from it to the value (a dumbbell)
            text = from and (N.text(from, vf) .. "–" .. N.text(v, vf)) or nil,
            group = bar_group(ctx, k, series_color(ctx, show, v, label)),
            item = k,
          }
        end
      else
        local segs = {}
        local base = #bars * #series
        for i, s in ipairs(series) do
          local below, above = C.error_of(s, row)
          segs[i] = {
            series_index = i,
            elo = below,
            ehi = above,
            value = C.num(row[s.index]) or 0,
            group = bar_group(ctx, base + i, entries[i].group),
            series = s.label,
            item = base + i,
          }
        end
        bars[#bars + 1] = { label = label, segments = segs }
      end
      ::continue::
    end
  end
  if legend then
    legend = without_hidden(ctx, bars, legend)
    legend.calcs = legend_calcs(show, bars, legend)
  end
  if nn(show.stacked) == "percent" then
    to_percent(bars)
  end
  color_by_value(ctx, show, bars)
  return ordered(bars, show), legend
end

---The options shared by bar charts and histograms.
function M.options(show, ctx, legend)
  local axes = C.axes(show)
  local bar, value = ctx.css:get("bar"), ctx.css:get("value")
  return {
    xlabel = axes.xlabel,
    ylabel = axes.ylabel,
    show = show,
    -- bar { --background: <color> }: each bar's track (ECharts showBackground)
    min_length = bar["--min-length"],
    background = bar["--background"]
      and require("dbdash.css.hl").group({ color = bar["--background"] }),
    show_values = value.display ~= "none",
    -- stacked: percent, each bar's segments their shares of it, in percent
    value_number = nn(show.stacked) == "percent"
        and { unit = "percent", decimals = axes.ynumber.decimals }
      or axes.ynumber,
    stacked = nn(show.stacked) == true or nn(show.stacked) == "percent",
    bar_width = bar.width,
    bar_gap = bar["--gap"],
    inside = value["--position"] == "inside",
    axes = axes,
    marks = nn(show.mark_lines),
    legend = legend,
    legend_position = legend and C.legend_position(ctx, #legend) or "none",
    -- an error bar's group: its series' errorbar element, unless it is hidden
    error_group = function(seg)
      local i = seg.series_index or 1
      local shown, g = C.item_part(ctx, "series", i, "errorbar", ctx.css:hl("errorbar"))
      return shown and g or nil
    end,
  }
end

---Histogram bins from value_column. bins defaults to Sturges' rule; bin_width and
---bin_range fix the bins (Vega-Lite bin.step / extent); cumulative adds up (true or
---increasing; decreasing: from the right); normalize (Plotly histnorm): percent or
---probability (of all values), density (per unit of the value) or probability_density
---(both); series_column: a set of heights per group over the same bins.
-- bins by result: the DOM build (render/content/chart.lua) and the renderer share them
local bin_cache = setmetatable({}, { __mode = "k" })

---The bins of a result (without colors), computed once per result and settings.
function M.bins(rs, show)
  local key = vim.json.encode({
    show.value_column,
    show.bins,
    show.bin_width,
    show.bin_range,
    show.cumulative,
    show.normalize,
    show.histfunc,
    show.y_column,
    show.series_column,
  })
  local hit = bin_cache[rs]
  if hit and hit.key == key then
    return hit.bins, hit.vals
  end
  local bins, vals = M.compute_bins(rs, show)
  bin_cache[rs] = { key = key, bins = bins, vals = vals }
  return bins, vals
end

---Bins colored for a chart (each bin a copy: renderers annotate them).
function M.histogram(rs, show, ctx)
  local bins, vals = M.bins(rs, show)
  local group = C.color(ctx, show, 1)
  local out, legend = {}, nil
  for i, b in ipairs(bins) do
    out[i] = {
      lower = b.lower,
      upper = b.upper,
      label = b.label,
      value = b.value,
      group = ctx and bar_group(ctx, i, group) or group,
      item = i,
    }
    if b.groups then -- series_column: a bar per group, side by side
      legend = legend or {}
      out[i].segments = {}
      for k, gr in ipairs(b.groups) do
        local g = C.color(ctx, show, k, nil, gr.name)
        legend[k] = legend[k]
          or { label = gr.name, group = g, label_group = C.item_hl(ctx, "legend", k, "legend") }
        out[i].segments[k] = { value = gr.value, group = g, series = gr.name, series_index = k }
      end
    end
  end
  return out, vals, legend
end

---Each bin's height (Plotly histfunc): count of its values, else the sum, avg, min or max
---of y_column over its rows (0 when it has none).
local function bin_heights(rs, show, lo, hi, bw, nb, keep)
  local func = nn(show.histfunc) or "count"
  local vi = C.col(rs, nn(show.value_column), "value_column")
  local yi = func ~= "count" and C.col(rs, nn(show.y_column), "y_column (histfunc)")
  local acc = {}
  for i = 1, nb do
    acc[i] = { n = 0, sum = 0 }
  end
  for _, row in ipairs(rs.rows) do
    local v, y = C.num(row[vi]), yi and C.num(row[yi]) or 1
    if v and y and v >= lo and v <= hi and (not keep or keep(row)) then
      local b = bw > 0 and math.floor((v - lo) / bw) + 1 or 1
      local a = acc[math.min(math.max(b, 1), nb)]
      a.n, a.sum = a.n + 1, a.sum + y
      a.min, a.max = math.min(a.min or y, y), math.max(a.max or y, y)
    end
  end
  local out = {}
  for i, a in ipairs(acc) do
    out[i] = ({
      count = a.n,
      sum = a.sum,
      avg = a.n > 0 and a.sum / a.n or 0,
      min = a.min or 0,
      max = a.max or 0,
    })[func] or a.n
  end
  return out
end

---Heights accumulated (show.cumulative: true or increasing, decreasing from the right)
---and normalized (show.normalize, Plotly histnorm: percent and probability of the total,
---density per unit of the value, probability_density both).
local function shape(counts, show, bw)
  local nb, cum = #counts, nn(show.cumulative)
  local total = 0
  for i = 1, nb do
    total = total + counts[i]
  end
  if cum == true or cum == "increasing" then
    for i = 2, nb do
      counts[i] = counts[i] + counts[i - 1]
    end
  elseif cum == "decreasing" then
    for i = nb - 1, 1, -1 do
      counts[i] = counts[i] + counts[i + 1]
    end
  end
  local norm = nn(show.normalize)
  local scale = ({
    percent = total ~= 0 and 100 / total or 0,
    probability = total ~= 0 and 1 / total or 0,
    density = bw > 0 and 1 / bw or 0,
    probability_density = (bw > 0 and total ~= 0) and 1 / (total * bw) or 0,
  })[norm]
  if scale then
    for i = 1, nb do
      counts[i] = counts[i] * scale
    end
  end
  return counts
end

function M.compute_bins(rs, show)
  local spec = N.spec(show) -- the bins are of the values
  local vi = C.col(rs, nn(show.value_column), "value_column")
  local vals = {}
  for _, row in ipairs(rs.rows) do
    local v = C.num(row[vi])
    if v then
      vals[#vals + 1] = v
    end
  end
  if #vals == 0 then
    return {}, vals
  end
  local lo, hi = math.min(unpack(vals)), math.max(unpack(vals))
  local range = nn(show.bin_range)
  if type(range) == "table" then
    lo, hi = tonumber(range[1]) or lo, tonumber(range[2]) or hi
  end
  local bw = tonumber(nn(show.bin_width))
  local nb
  if bw and bw > 0 then
    nb = math.max(1, math.ceil((hi - lo) / bw - 1e-9))
  else
    nb = tonumber(nn(show.bins)) or math.ceil(math.log(#vals, 2)) + 1
    nb = math.max(1, math.floor(nb))
    if lo == hi then
      nb = 1
    end
    bw = nb > 0 and (hi - lo) / nb or 1
  end
  local groups, gi = nil, nn(show.series_column) and C.col(rs, show.series_column, "series_column")
  local sets = {}
  if gi then -- a set of heights per group (Plotly's overlaid histograms)
    groups = {}
    local seen = {}
    for _, row in ipairs(rs.rows) do
      local g = C.text(row[gi])
      if not seen[g] then
        seen[g], groups[#groups + 1] = true, g
      end
    end
    for k, g in ipairs(groups) do
      sets[k] = shape(
        bin_heights(rs, show, lo, hi, bw, nb, function(row)
          return C.text(row[gi]) == g
        end),
        show,
        bw
      )
    end
  else
    sets[1] = shape(bin_heights(rs, show, lo, hi, bw, nb), show, bw)
  end
  local counts = sets[1]
  local bins = {}
  for i = 1, nb do
    local a, b = lo + (i - 1) * bw, lo + i * bw
    bins[i] = {
      lower = a,
      upper = b,
      label = ("[%s, %s%s"):format(N.text(a, spec), N.text(b, spec), i == nb and "]" or ")"),
      value = counts[i],
    }
    if groups then
      bins[i].groups = {}
      for k, g in ipairs(groups) do
        bins[i].groups[k] = { name = g, value = sets[k][i] }
      end
    end
  end
  return bins, vals
end

---mark_lines of a histogram are on the value axis of the data (the bins): turn them
---into the bin they fall in, as a marked label.
function M.histogram_marks(show, bins, vals)
  local out = {}
  for _, m in ipairs(mark_values(nn(show.mark_lines), vals, N.spec(show))) do
    for _, b in ipairs(bins) do
      if m.value >= b.lower and m.value <= b.upper then
        out[#out + 1] = {
          bin = b,
          label = m.label or N.text(m.value, N.spec(show)),
          class = m.class,
          index = m.index,
        }
        break
      end
    end
  end
  return out
end

return M
