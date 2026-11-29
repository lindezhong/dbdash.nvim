-- A candlestick's data: a candle per row, { label, open, high, low, close }, in time order
-- when x_column holds times, else in row order.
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

---The candles: rows with the four prices as numbers (others are left out). The x column
---holds times when every value reads as one: their labels are in the machine's zone
---(axes.x_axis.format, default "%m-%d" or "%H:%M" within a day).
---@return dbdash.render.charts.candlestick.Candle[]
function M.candles(rs, show)
  local xi = C.col(rs, nn(show.x_column), "x_column")
  local oi = C.col(rs, nn(show.open_column), "open_column")
  local hi_ = C.col(rs, nn(show.high_column), "high_column")
  local li = C.col(rs, nn(show.low_column), "low_column")
  local ci = C.col(rs, nn(show.close_column), "close_column")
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
  return out
end

return M
