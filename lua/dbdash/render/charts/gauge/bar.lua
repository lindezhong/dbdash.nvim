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

function M.render(rs, show, ctx)
  local out = G.out()
  local v, err = G.value(rs, show)
  if err or type(v) ~= "number" then
    local msg = err or ("not a number: " .. tostring(v))
    out:add(msg, { { 0, #msg, ctx.css:hl("warning") } })
    return out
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
  local filled, rest = bar_text(G.fraction(v, lo, hi) * width, width, track_char)
  out:add(filled .. rest, { { 0, #filled, bar }, { #filled, #filled + #rest, track } })
  G.value_line(ctx, out, show, v, width)
  return out
end

return M
