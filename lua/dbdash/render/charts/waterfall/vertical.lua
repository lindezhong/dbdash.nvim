-- A waterfall drawn with lib/bars' vertical bars: each change floating from where the total
-- stood (bar.increase / bar.decrease), totals from zero (bar.total), its value at its end.
local bars = require("dbdash.render.charts.lib.bars")
local W = require("dbdash.render.charts.waterfall.common")

local M = {
  name = "vertical",
  render = function(rs, show, ctx)
    local o = bars.options(show, ctx, nil)
    o.stacked, o.fine = false, false
    return bars.vertical(ctx, W.bars(rs, show, ctx), o)
  end,
}

return M
