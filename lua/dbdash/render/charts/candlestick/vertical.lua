-- Candles side by side, a price axis on the left (ECharts candlestick):
--        ┌─────────────────────┐
--    110 │      │       │      │
--        │  │   █   │   █      │
--    100 │  █   █   █   │   │  │
--        │  █   │   │       █  │
--     90 │  │               │  │
--        └─────────────────────┘
--          11-02 11-03 11-04
-- The wick (│) from low to high, the body (█) from open to close, candle { width } wide:
-- candle.up when it rises (show.color_by), candle.down when it falls, candle.doji when it
-- closes where it opened. chart { --body: hollow } draws rising bodies as an outline (▯).
-- volume_column: the volume under the prices (volume.up / .down). When the candles do not
-- fit, the latest ones show.
local R = require("dbdash.render.charts.candlestick.render")

local M = { name = "vertical" }

function M.render(rs, show, ctx)
  local hollow = ctx.css:get()["--body"] == "hollow"
  return R.render(rs, show, ctx, {
    min_width = 1,
    draw = function(g, c, w, cd, row_of, group)
      local mid = c + math.floor((w - 1) / 2)
      for r = row_of(cd.high), row_of(cd.low) do
        g:put(r, mid, "│", group)
      end
      for r = row_of(math.max(cd.open, cd.close)), row_of(math.min(cd.open, cd.close)) do
        for x = c, c + w - 1 do
          g:put(r, x, (cd.rising and hollow) and "▯" or "█", group)
        end
      end
    end,
  })
end

return M
