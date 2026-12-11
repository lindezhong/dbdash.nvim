-- A candlestick's data: a candle per row, { label, open, high, low, close }, in time order
-- when the column of role x holds times, else in row order.
local C = require("dbdash.render.charts.lib.common")
local X = require("dbdash.render.charts.lib.timeaxis")
local time = require("dbdash.util.time")
local nn = require("dbdash.util.null").nn

local M = {}

---@class dbdash.render.charts.candlestick.Candle
---@field label string
---@field t number? its time (a time column)
---@field open number
---@field high number
---@field low number
---@field close number
---@field volume number?
---@field rising boolean up (show.color_by: since its open, or since the previous close)
---@field doji boolean it closes where it opened

---The candles: rows with the four prices as numbers (others are left out). The x column
---holds times when every value reads as one: their labels are in the machine's zone
---(axes.x_axis.format, default "%m-%d" or "%H:%M" within a day).
---@return dbdash.render.charts.candlestick.Candle[]
---The columns of role overlay: lines over the candles (moving averages, ECharts' line
---series on a candlestick): { label, index }.
function M.overlays(rs, show)
  local out = {}
  for _, c in ipairs(C.role_cols(rs, show, "overlay")) do
    out[#out + 1] = { label = c.label, index = c.index }
  end
  return out
end

function M.candles(rs, show)
  local xi = C.role(rs, show, "x")
  local oi = C.role(rs, show, "open")
  local hi_ = C.role(rs, show, "high")
  local li = C.role(rs, show, "low")
  local ci = C.role(rs, show, "close")
  local vi = C.role_opt(rs, show, "volume")
  local ov = M.overlays(rs, show)
  local out, times = {}, true
  for _, row in ipairs(rs.rows) do
    local o, h, l, c = C.num(row[oi]), C.num(row[hi_]), C.num(row[li]), C.num(row[ci])
    if o and h and l and c then
      local t = X.parse(row[xi], show)
      times = times and t ~= nil
      out[#out + 1] = {
        label = C.text(row[xi]),
        t = t,
        open = o,
        high = math.max(h, o, c),
        low = math.min(l, o, c),
        close = c,
        volume = vi and C.num(row[vi]) or nil,
        overlay = vim.tbl_map(function(s)
          return C.num(row[s.index]) or false
        end, ov),
      }
    end
  end
  if times and #out > 0 then
    table.sort(out, function(a, b)
      return a.t < b.t
    end)
    local span = out[#out].t - out[1].t
    local xa = nn((nn(show.axes) or {}).x_axis) or {}
    local f = nn(xa.format) or (span < 86400 and "%H:%M" or "%m-%d")
    for _, cd in ipairs(out) do
      cd.label = time.format(cd.t, f)
    end
  end
  -- up or down: since its open (Grafana's Since Open, the default), or since the previous
  -- close (Since Prior Close; the first since its open)
  local prior = nn(show.color_by) == "previous_close"
  for i, cd in ipairs(out) do
    local base = (prior and i > 1) and out[i - 1].close or cd.open
    cd.rising, cd.doji = cd.close >= base, cd.close == cd.open
  end
  return out
end

return M
