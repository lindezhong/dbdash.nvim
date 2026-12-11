-- The candlestick chart type (ARCHITECTURE.md#extending): open, high, low and close per
-- period, a candle each (ECharts candlestick).
local content = require("dbdash.render.content.chart")
local G = require("dbdash.render.charts.lib.groups")
local syntax = require("dbdash.css.properties").syntax
local nn = require("dbdash.util.null").nn

local M = {
  -- the columns' roles (columns/init.lua): x a period, its open, high, low and close
  -- prices; volume under them, overlay lines over them (moving averages)
  roles = {
    x = { required = true },
    open = { required = true },
    high = { required = true },
    low = { required = true },
    close = { required = true },
    volume = {},
    overlay = { multi = true },
  },
  renderers = { "vertical", "ohlc" },
  -- candle.up / .down / .doji, wick, volume.up / .down (parts of the chart), mark
  parts = content.parts(function(_, show)
    return { marks = nn(show.mark_lines) or {} }
  end, { G.marks() }),
  style = {
    ["chart.candlestick candle.up"] = { color = "DbDashCandlestickUp" },
    ["chart.candlestick candle.down"] = { color = "DbDashCandlestickDown" },
    ["chart.candlestick candle.doji"] = { color = "DbDashMuted" },
    ["chart.candlestick volume.up"] = { color = "DbDashCandlestickUp" },
    ["chart.candlestick volume.down"] = { color = "DbDashCandlestickDown" },
  },
  properties = {
    -- chart { --body: solid | hollow }: rising candles filled, or drawn as an outline
    ["--body"] = {
      inherited = false,
      initial = "solid",
      parse = syntax.enum("solid", "hollow"),
      damage = "relayout",
    },
    -- wick { --cap: true }: a bar across each wick's ends (vertical; Plotly whiskerwidth)
    ["--cap"] = { inherited = false, initial = false, parse = syntax.boolean, damage = "repaint" },
  },
  highlights = {
    DbDashCandlestickUp = { link = "DiagnosticOk" },
    DbDashCandlestickDown = { link = "DiagnosticError" },
  },
}

return M
