-- Bar chart as lollipops: a stem from the axis to a dot at the value, a row each (a
-- lollipop chart); with show.from_column a dot at each end (a dumbbell). The rest as
-- horizontal bars': labels, values, marks, the legend of several series.
--   North ────────────────────────● 120
--   South ────────────────● 80
--    East ──────────●───────────● 40–95   (from_column: a dumbbell)
local bars = require("dbdash.render.charts.lib.bars")

local M = {
  name = "lollipop",
  render = function(rs, show, ctx)
    local list, legend = bars.from_show(rs, show, ctx)
    local o = bars.options(show, ctx, legend)
    o.fine, o.lollipop = false, true
    return bars.horizontal(ctx, list, o)
  end,
}

return M
