-- A gauge as one bar across the chart, the value under it between min and max (a Grafana
-- bar gauge of one value):
--   ██████████████████████████▌░░░░░░░░░
--   0              85 %               100
-- The bar part fills it from min to the value (eighths at its end), the track the rest
-- (track { content } its character, ░); threshold { display: block } draws the
-- thresholds' bands on a line over it.
local G = require("dbdash.render.charts.gauge.common")

local M = { name = "bar" }

local EIGHTHS = { "▏", "▎", "▍", "▌", "▋", "▊", "▉", "█" }

---`len` cells of bar (eighths at its end) and the track after it, `width` cells in all.
local function bar_text(len, width, track_char)
  local full = math.floor(len)
  local rest = math.floor((len - full) * 8 + 0.5)
  if rest == 8 then
    full, rest = full + 1, 0
  end
  local filled = string.rep("█", full) .. (rest > 0 and EIGHTHS[rest] or "")
  local used = full + (rest > 0 and 1 or 0)
  return filled, string.rep(track_char, math.max(0, width - used))
end

local function one(rs, show, ctx)
  local out = G.out()
  local v, err = G.value(rs, show)
  if err or type(v) ~= "number" then
    return G.no_number(ctx, out, show, v, err)
  end
  local width = math.max(1, ctx.width)
  local lo, hi = G.range(show)
  local threshold = G.part(ctx, "threshold")
  if threshold.display ~= "none" then
    local line, spans = "", {}
    for _, b in ipairs(G.bands(show, lo, hi)) do
      local from, to = math.floor(b.from * width + 0.5), math.floor(b.to * width + 0.5)
      local s = #line
      line = line .. string.rep("▁", to - from)
      spans[#spans + 1] = { s, #line, G.band_group(ctx, b.class) }
    end
    out:add(line, spans)
  end
  local track_style, track = G.part(ctx, "track")
  local track_char = type(track_style.content) == "string"
      and track_style.content ~= ""
      and track_style.content
    or "░"
  local _, bar = G.part(ctx, "bar")
  local pst, pg = G.part(ctx, "pointer")
  if pst.display ~= "none" then -- ▼ over the value (ECharts pointer)
    local c = math.min(width - 1, math.floor(G.fraction(v, lo, hi) * width))
    local line = string.rep(" ", c) .. "▼"
    out:add(line, { { c, #line, pg } })
  end
  local a, b = G.filled(show, v, lo, hi)
  local segments = ctx.css:get()["--segments"]
  if a == 0 and not segments then
    local filled, rest = bar_text(b * width, width, track_char)
    out:add(filled .. rest, { { 0, #filled, bar }, { #filled, #filled + #rest, track } })
  else -- a cell at a time: the bar between a and b (neutral), the segments' gaps blank
    local line, spans = "", {}
    for c = 0, width - 1 do
      local f = (c + 0.5) / width
      local ch, g = track_char, track
      if G.in_gap(f, segments, 0.5 / width * (segments or 1)) then
        ch, g = " ", nil
      elseif f >= a and f <= b then
        ch, g = "█", bar
      end
      if g then
        spans[#spans + 1] = { #line, #line + #ch, g }
      end
      line = line .. ch
    end
    out:add(line, spans)
  end
  local tst, tg = G.part(ctx, "tick")
  local lst, lg = G.part(ctx, "tick-label")
  local marks = (tst.display ~= "none" or lst.display ~= "none") and G.ticks(ctx, show, lo, hi)
    or {}
  if tst.display ~= "none" and #marks > 0 then -- ┬ under the bar at each tick
    local cells = {}
    for c = 0, width - 1 do
      cells[c + 1] = " "
    end
    for _, m in ipairs(marks) do
      cells[math.floor(m.f * (width - 1) + 0.5) + 1] = "┬"
    end
    local line = table.concat(cells)
    out:add(line, { { 0, #line, tg } })
  end
  if lst.display ~= "none" then
    for _, m in ipairs(marks) do
      m.group = lg
    end
    local line, spans = G.mark_line(marks, width)
    if line then
      out:add(line, spans)
    end
  end
  if G.part(ctx, "threshold-label").display ~= "none" then
    local th = G.threshold_marks(show, lo, hi)
    for _, m in ipairs(th) do
      m.group = select(2, G.part(ctx, "threshold-label", nil, m.class))
    end
    local line, spans = G.mark_line(th, width)
    if line then
      out:add(line, spans)
    end
  end
  G.value_line(ctx, out, show, v, width)
  G.sparkline(ctx, out, show, width)
  return out
end

function M.render(rs, show, ctx)
  return G.each(rs, show, ctx, one)
end

return M
