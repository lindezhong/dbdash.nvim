-- OHLC bars (Plotly ohlc, Grafana's OHLC bars): a line from low to high, a tick to the left
-- at the open and one to the right at the close:
--     │   ├─
--   ─┤│  ─┤
--    ├─   │
-- Colors, volume and widths as the candles' (candle.up / .down / .doji, volume_column).
local R = require("dbdash.render.charts.candlestick.render")

local M = { name = "ohlc" }

function M.render(rs, show, ctx)
  return R.render(rs, show, ctx, {
    min_width = 3,
    draw = function(g, c, w, cd, row_of, group)
      local mid = c + math.floor((w - 1) / 2)
      local ro, rc = row_of(cd.open), row_of(cd.close)
      for r = row_of(cd.high), row_of(cd.low) do
        local ch = "│"
        if r == ro and r == rc then
          ch = "┼"
        elseif r == ro then
          ch = "┤"
        elseif r == rc then
          ch = "├"
        end
        g:put(r, mid, ch, group)
      end
      for x = c, mid - 1 do
        g:put(ro, x, "─", group)
      end
      for x = mid + 1, c + w - 1 do
        g:put(rc, x, "─", group)
      end
    end,
  })
end

return M
