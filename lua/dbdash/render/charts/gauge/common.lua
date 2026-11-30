-- What a gauge's renderers share: its value, its range, the bands of its thresholds and
-- the elements of its parts.
local nn = require("dbdash.util.null").nn
local stat = require("dbdash.render.charts.stat.common")

local M = {}

---The value: the first row of show.value_column (else the first numeric column), or
---show.reduce of the rows (stat's).
---@return any value, string? err
function M.value(rs, show)
  return stat.value(rs, show)
end

---The range: show.min (default 0) to show.max (default 100).
---@return number lo, number hi
function M.range(show)
  local lo, hi = tonumber(nn(show.min)) or 0, tonumber(nn(show.max)) or 100
  if hi <= lo then
    hi = lo + 1
  end
  return lo, hi
end

---Where `v` is between lo and hi, from 0 to 1.
function M.fraction(v, lo, hi)
  return math.max(0, math.min(1, (v - lo) / (hi - lo)))
end

---What the bar fills, fractions from a to b: from min to the value, or between
---show.neutral and the value (Grafana's neutral: a bar either way of it).
---@return number a, number b
function M.filled(show, v, lo, hi)
  local f, n = M.fraction(v, lo, hi), tonumber(nn(show.neutral))
  if not n then
    return 0, f
  end
  n = M.fraction(n, lo, hi)
  return math.min(n, f), math.max(n, f)
end

---Whether fraction f falls in a gap between chart { --segments: N } segments (a gap of
---`gap` of a segment either side of each boundary).
function M.in_gap(f, segments, gap)
  if not segments or segments < 2 then
    return false
  end
  local s = f * segments
  local k = math.floor(s + 0.5) -- the nearest boundary
  return k > 0 and k < segments and math.abs(s - k) < gap
end

---The gauge's ticks: { f (a fraction of the range), label } at round values from lo to hi,
---about chart { --ticks } of them (default 5), labeled as the value is (lib/numbers).
---@return { f: number, label: string, group: string? }[]
function M.ticks(ctx, show, lo, hi)
  local N = require("dbdash.render.charts.lib.numbers")
  local spec = N.spec(show)
  local out = {}
  for _, v in ipairs((ctx.ticks(lo, hi, ctx.css:get()["--ticks"] or 5))) do
    if v >= lo - 1e-9 and v <= hi + 1e-9 then
      out[#out + 1] = { f = M.fraction(v, lo, hi), label = N.text(v, spec) }
    end
  end
  return out
end

---The thresholds' steps inside the range as labels (Grafana showThresholdLabels):
---{ f, label, class }.
---@return { f: number, label: string, class: string?, group: string? }[]
function M.threshold_marks(show, lo, hi)
  local T = require("dbdash.render.thresholds")
  local N = require("dbdash.render.charts.lib.numbers")
  local out = {}
  for _, s in ipairs(T.steps(nn(show.thresholds), nn(show.thresholds_below) == true)) do
    if s.value > lo and s.value < hi then
      out[#out + 1] =
        { f = M.fraction(s.value, lo, hi), label = N.text(s.value, N.spec(show)), class = s.class }
    end
  end
  table.sort(out, function(a, b)
    return a.f < b.f
  end)
  return out
end

---A line of `marks` ({ f, label, group }) across `width` cells, each centered on its
---column and left out when it would overlap the one before; nil without one shown.
function M.mark_line(marks, width)
  local W = require("dbdash.util.width")
  local line, spans, last = "", {}, -1
  for _, m in ipairs(marks) do
    local w = W.width(m.label)
    local c =
      math.max(0, math.min(width - w, math.floor(m.f * (width - 1) + 0.5) - math.floor(w / 2)))
    if c > last then
      line = line .. string.rep(" ", c - W.width(line))
      spans[#spans + 1] = { #line, #line + #m.label, m.group }
      line = line .. m.label
      last = c + w
    end
  end
  return #spans > 0 and line or nil, spans
end

---Each value (show.value_columns, as a stat's; else the show) drawn by `one(rs, sub, ctx)`
---side by side, its gauge's parts its own (ctx.gauge).
function M.each(rs, show, ctx, one)
  local subs = require("dbdash.render.charts.stat.big").values(show)
  if #subs == 1 and subs[1] == show then
    return one(rs, show, ctx)
  end
  local outs, gap = {}, 3
  local w = math.max(10, math.floor((ctx.width - gap * (#subs - 1)) / #subs))
  for i, sub in ipairs(subs) do
    outs[i] = one(rs, sub, setmetatable({ width = w, gauge = i }, { __index = ctx }))
  end
  return require("dbdash.render.output").beside(outs, w, gap)
end

---The sparkline of the panel's history under the gauge (sparkline { display: block }),
---`width` cells at most.
function M.sparkline(ctx, out, show, width)
  local st, g = M.part(ctx, "sparkline")
  if st.display == "none" then
    return
  end
  local S = require("dbdash.render.charts.stat.common")
  local len = tonumber(nn(show.sparkline_length)) or S.HISTORY
  local spark = S.sparkline(ctx.history or {}, math.min(len, width))
  if spark then
    out:add(spark, { { 0, #spark, g } })
  end
end

---The output without a gauge: a missing value's no_value (lib/numbers) in the value's
---color, else the warning `err` or that `v` is not a number.
function M.no_number(ctx, out, show, v, err)
  if not err and (v == nil or v == vim.NIL) then
    local N = require("dbdash.render.charts.lib.numbers")
    local text = N.text(v, N.spec(show))
    out:add(text, { { 0, #text, select(2, M.part(ctx, "value")) } })
    return out
  end
  local msg = err or ("not a number: " .. tostring(v))
  out:add(msg, { { 0, #msg, ctx.css:hl("warning") } })
  return out
end

---The value's text (lib/numbers) and its unit, with its spacing.
---@return string text, string unit
function M.text(v, show)
  return stat.text(v, show)
end

---The bands of the thresholds over [lo, hi], from the low end: { from, to, class } as
---fractions; one band without a class when there are none.
---@return { from: number, to: number, class: string? }[]
function M.bands(show, lo, hi)
  local T = require("dbdash.render.thresholds")
  local below = nn(show.thresholds_below) == true
  local steps = T.steps(nn(show.thresholds), below)
  -- the class at each value, the steps sorted by value
  table.sort(steps, function(a, b)
    return a.value < b.value
  end)
  local cuts = { lo }
  for _, s in ipairs(steps) do
    if s.value > lo and s.value < hi then
      cuts[#cuts + 1] = s.value
    end
  end
  cuts[#cuts + 1] = hi
  local out = {}
  for i = 1, #cuts - 1 do
    local mid = (cuts[i] + cuts[i + 1]) / 2
    local _, step = T.level(mid, T.steps(nn(show.thresholds), below), below)
    out[#out + 1] = {
      from = M.fraction(cuts[i], lo, hi),
      to = M.fraction(cuts[i + 1], lo, hi),
      class = step and step.class or nil,
    }
  end
  return out
end

---The computed style and highlight group of part `tag` of the i-th gauge (default the
---first; a bar gauge has one per row), else the chart's part.
---@return table style, string? group
function M.part(ctx, tag, i, class)
  if class then -- the part with a class (a threshold label's step): the sheet's
    return ctx.css:get(tag, { classes = { class } }), ctx.css:hl(tag, { classes = { class } })
  end
  local find = require("dbdash.render.content.find")
  local node = find.child(find.item(ctx.css.node, "gauges", i or ctx.gauge or 1), tag)
  if node then
    return require("dbdash.css.style").get(node), require("dbdash.css").hl_of(node)
  end
  return ctx.css:get(tag), ctx.css:hl(tag)
end

---The highlight group of a threshold band of `class`.
function M.band_group(ctx, class)
  return ctx.css:hl("threshold", { classes = class and { class } or {} })
end

---Lines with highlight spans ({ col_s, col_e, group }).
function M.out()
  local out = { lines = {}, hl = {} }
  function out.add(o, s, spans)
    o.lines[#o.lines + 1] = s
    for _, sp in ipairs(spans or {}) do
      o.hl[#o.hl + 1] = { row = #o.lines - 1, col_s = sp[1], col_e = sp[2], group = sp[3] }
    end
  end
  return out
end

---The line under the gauge, `width` wide: min at the left, the value (and unit) in the
---middle, max at the right; without min and max when they do not fit.
function M.value_line(ctx, out, show, v, width)
  local W = require("dbdash.util.width")
  local text, unit = M.text(v, show)
  local _, vg = M.part(ctx, "value")
  local _, ug = M.part(ctx, "unit")
  local scale_style, sg = M.part(ctx, "scale")
  local lo, hi = M.range(show)
  local N = require("dbdash.render.charts.lib.numbers")
  local lo_t, hi_t = N.text(lo, N.spec(show)), N.text(hi, N.spec(show))
  local mid = text .. unit
  local with_scale = scale_style.display ~= "none"
    and W.width(lo_t) + W.width(mid) + W.width(hi_t) + 4 <= width
  local start = math.max(0, math.floor((width - W.width(mid)) / 2))
  local line, spans = "", {}
  if with_scale then
    line = lo_t
    spans[#spans + 1] = { 0, #line, sg }
  end
  line = line .. string.rep(" ", math.max(1, start - W.width(line)))
  local s = #line
  line = line .. text
  spans[#spans + 1] = { s, #line, vg }
  if unit ~= "" then
    local us = #line + #unit:match("^ *") -- the unit's own spacing is not colored
    line = line .. unit
    spans[#spans + 1] = { us, #line, ug }
  end
  if with_scale then
    line = line .. string.rep(" ", math.max(1, width - W.width(line) - W.width(hi_t)))
    local hs = #line
    line = line .. hi_t
    spans[#spans + 1] = { hs, #line, sg }
  end
  out:add(line, spans)
  local label = nn(show.label)
  if label then
    local l = W.truncate(tostring(label), width)
    local pad = string.rep(" ", math.max(0, math.floor((width - W.width(l)) / 2)))
    local _, lg = M.part(ctx, "label")
    out:add(pad .. l, { { #pad, #pad + #l, lg } })
  end
end

---`out` centered in `width` columns (its widest line).
function M.center(out, width)
  local W = require("dbdash.util.width")
  local w = 0
  for _, l in ipairs(out.lines) do
    w = math.max(w, W.width(l))
  end
  local pad = math.max(0, math.floor((width - w) / 2))
  if pad == 0 then
    return out
  end
  local p = string.rep(" ", pad)
  for i, l in ipairs(out.lines) do
    out.lines[i] = p .. l
  end
  for _, h in ipairs(out.hl) do
    h.col_s, h.col_e = h.col_s + pad, h.col_e + pad
  end
  return out
end

return M
