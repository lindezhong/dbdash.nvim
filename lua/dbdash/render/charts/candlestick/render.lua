-- What a candlestick's renderers share: the candles that fit (the latest), the price axis,
-- the volume under the prices (volume_column), the mark lines; each renderer draws a
-- candle (`draw`).
local C = require("dbdash.render.charts.lib.common")
local K = require("dbdash.render.charts.candlestick.common")
local W = require("dbdash.util.width")
local nn = require("dbdash.util.null").nn

local M = {}

local EIGHTHS = { "▁", "▂", "▃", "▄", "▅", "▆", "▇", "█" }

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

---The overlay lines (show.overlay_columns): each through the candles' centers, dots over
---the blank cells (a candle stays whole), in its legend entry's color.
local function draw_overlays(g, candles, first, slot, w, row_of, legend)
  for k, e in ipairs(legend) do
    local prev
    for i = first, #candles do
      local v = candles[i].overlay[k]
      local c = (i - first) * slot + math.floor((slot - w) / 2) + math.floor(w / 2)
      if v then
        local r = row_of(v)
        if prev then
          local n = math.max(1, c - prev[1])
          for s = 0, n do
            local x = prev[1] + s
            local y = math.floor(prev[2] + (r - prev[2]) * s / n + 0.5)
            g:put(y, x, "·", e.group, true)
          end
        else
          g:put(r, c, "·", e.group, true)
        end
        prev = { c, r }
      else
        prev = nil
      end
    end
  end
end

---The classes of a candle: up or down, and doji.
local function classes(cd)
  local out = { cd.rising and "up" or "down" }
  if cd.doji then
    out[#out + 1] = "doji"
  end
  return out
end

---@class dbdash.render.charts.candlestick.Draw
---@field min_width integer the columns a candle needs at least
---@field draw fun(g: table, c: integer, w: integer, cd: table, row_of: function, group: string?)
---  a candle `w` columns wide from column `c` (row_of: a price's row)

---@param o dbdash.render.charts.candlestick.Draw
function M.render(rs, show, ctx, o)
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
  for _, cd in ipairs(candles) do
    for _, v in ipairs(cd.overlay) do
      if v then
        lo, hi = math.min(lo, v), math.max(hi, v)
      end
    end
  end
  local overlays = K.overlays(rs, show)
  local legend = {}
  for i, s in ipairs(overlays) do
    legend[i] = { label = s.label, group = C.color(ctx, show, i, nil, s.label), symbol = "─" }
  end
  lo, hi = C.limits(ctx, lo, hi, axes.ymin, axes.ymax, axes.ysoft)
  local spec = {
    xlabel = axes.xlabel,
    ylabel = axes.ylabel,
    placement = axes.placement,
    height = ctx.plot_height,
    legend = legend,
    legend_position = #legend > 0 and C.legend_position(ctx, 2) or "none",
  }
  local _, labels = C.y_ticks(ctx, lo, hi, 15, axes.ynumber)
  spec.ylabels = labels
  local _, rows = ctx.frame.plot_size(ctx, spec)
  -- the volume under the prices: a quarter of the rows (at least 2), a blank row between
  local with_volume = nn(show.volume_column) ~= nil and ctx.css:get("volume").display ~= "none"
  local vrows = with_volume and math.max(2, math.floor(rows / 4)) or 0
  local prows = math.max(2, rows - vrows - (with_volume and 1 or 0))
  spec.yticks, spec.ylabels = C.y_ticks(ctx, lo, hi, prows, axes.ynumber)
  local cols
  cols, rows = ctx.frame.plot_size(ctx, spec)
  -- the candle's width (candle { width }), a slot per candle with a gap, the latest that fit
  local w = math.max(o.min_width, tonumber(ctx.css:get("candle").width) or o.min_width)
  local slot = math.max(w + 1, math.min(w + 5, math.floor(cols / #candles)))
  local first = math.max(1, #candles - math.floor(cols / slot) + 1)
  local function row_of(v)
    return prows - 1 - math.floor((v - lo) / (hi - lo) * (prows - 1) + 0.5)
  end
  local g = require("dbdash.render.charts.lib.grid").new(rows, cols)
  local vmax = 0
  for i = first, #candles do
    vmax = math.max(vmax, candles[i].volume or 0)
  end
  spec.xticks = {}
  local every = math.max(1, math.ceil(7 / slot))
  for i = first, #candles do
    local cd = candles[i]
    local c = (i - first) * slot + math.floor((slot - w) / 2)
    local cls = classes(cd)
    o.draw(g, c, w, cd, row_of, ctx.css:hl("candle", { classes = cls }))
    if with_volume and cd.volume and vmax > 0 then
      local h = cd.volume / vmax * vrows
      local vg = ctx.css:hl("volume", { classes = { cls[1] } })
      for k = 0, vrows - 1 do
        local fill = h - k
        local ch = fill >= 1 and "█"
          or (fill > 0 and EIGHTHS[math.max(1, math.floor(fill * 8 + 0.5))])
        if ch then
          for x = c, c + w - 1 do
            g:put(rows - 1 - k, x, ch, vg)
          end
        end
      end
    end
    if (i - first) % every == 0 then
      spec.xticks[#spec.xticks + 1] =
        { col = c + math.floor(w / 2), label = W.truncate(cd.label, slot * every - 1) }
    end
  end
  draw_overlays(g, candles, first, slot, w, row_of, legend)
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
