-- Candles side by side, a price axis on the left (ECharts candlestick):
--        ┌─────────────────────┐
--    110 │      │       │      │
--        │  │   █   │   █      │
--    100 │  █   █   █   │   │  │
--        │  █   │   │       █  │
--     90 │  │               │  │
--        └─────────────────────┘
--          11-02 11-03 11-04
-- The wick (│) from low to high, the body (█) from open to close: candle.up when it closes
-- at or above its open, candle.down below. chart { --body: hollow } draws rising bodies as
-- an outline (▯). When the candles do not fit, the latest ones show.
local C = require("dbdash.render.charts.lib.common")
local K = require("dbdash.render.charts.candlestick.common")
local W = require("dbdash.util.width")
local nn = require("dbdash.util.null").nn

local M = { name = "vertical" }

---The mark lines on the price axis: numbers, or mean / min / max of the closes.
local function marks(ctx, show, candles)
  local out = {}
  for k, m in ipairs(nn(show.mark_lines) or {}) do
    local axis, v = nn(m.axis), nn(m.value)
    if axis == nil or axis == "y" then
      local x = tonumber(v)
      if not x and #candles > 0 then
        local closes, sum = {}, 0
        for i, cd in ipairs(candles) do
          closes[i], sum = cd.close, sum + cd.close
        end
        if v == "mean" or v == "average" then
          x = sum / #closes
        elseif v == "min" then
          x = math.min(unpack(closes))
        elseif v == "max" then
          x = math.max(unpack(closes))
        end
      end
      if x then
        local class = nn(m.class)
        out[#out + 1] = {
          value = x,
          label = nn(m.label),
          group = C.item_hl(ctx, "marks", k, "mark")
            or ctx.css:hl("mark", { classes = class and { class } or nil }),
        }
      end
    end
  end
  return out
end

function M.render(rs, show, ctx)
  local candles = K.candles(rs, show)
  if #candles == 0 then
    local msg = "(no rows with open, high, low and close)"
    return {
      lines = { msg },
      hl = { { row = 0, col_s = 0, col_e = #msg, group = ctx.css:hl("note") } },
    }
  end
  local axes = C.axes(show)
  local lo, hi = math.huge, -math.huge
  for _, cd in ipairs(candles) do
    lo, hi = math.min(lo, cd.low), math.max(hi, cd.high)
  end
  local ms = marks(ctx, show, candles)
  for _, m in ipairs(ms) do
    lo, hi = math.min(lo, m.value), math.max(hi, m.value)
  end
  lo, hi = C.limits(ctx, lo, hi, axes.ymin, axes.ymax)
  local spec = { xlabel = axes.xlabel, ylabel = axes.ylabel, height = ctx.plot_height }
  local _, labels = C.y_ticks(ctx, lo, hi, 15, axes.yformat)
  spec.ylabels = labels
  local _, first_rows = ctx.frame.plot_size(ctx, spec)
  spec.yticks, spec.ylabels = C.y_ticks(ctx, lo, hi, first_rows, axes.yformat)
  local cols, rows = ctx.frame.plot_size(ctx, spec)
  -- a slot per candle (at least 2 columns: the candle and a gap), the latest that fit
  local slot = math.max(2, math.min(6, math.floor(cols / #candles)))
  local first = math.max(1, #candles - math.floor(cols / slot) + 1)
  local function row_of(v)
    return rows - 1 - math.floor((v - lo) / (hi - lo) * (rows - 1) + 0.5)
  end
  local g = require("dbdash.render.charts.lib.grid").new(rows, cols)
  local hollow = ctx.css:get()["--body"] == "hollow"
  local up = ctx.css:hl("candle", { classes = { "up" } })
  local down = ctx.css:hl("candle", { classes = { "down" } })
  spec.xticks = {}
  local every = math.max(1, math.ceil(7 / slot))
  for i = first, #candles do
    local cd = candles[i]
    local c = (i - first) * slot + math.floor((slot - 1) / 2)
    local rising = cd.close >= cd.open
    local group = rising and up or down
    for r = row_of(cd.high), row_of(cd.low) do
      g:put(r, c, "│", group)
    end
    local top, bottom = row_of(math.max(cd.open, cd.close)), row_of(math.min(cd.open, cd.close))
    for r = top, bottom do
      g:put(r, c, (rising and hollow) and "▯" or "█", group)
    end
    if (i - first) % every == 0 then
      spec.xticks[#spec.xticks + 1] = { col = c, label = W.truncate(cd.label, slot * every - 1) }
    end
  end
  for _, m in ipairs(ms) do
    local r = row_of(m.value)
    for c = 0, cols - 1 do
      g:put(r, c, "┄", m.group, true)
    end
    if m.label then
      g:text(r, cols - W.width(m.label), m.label, m.group)
    end
  end
  return ctx.frame.render(ctx, spec, g:output())
end

return M
