-- The waterfall chart type (ARCHITECTURE.md#extending): how a total is reached, a floating
-- bar per change and bars for totals (Plotly waterfall).
local content = require("dbdash.render.content.chart")
local G = require("dbdash.render.charts.lib.groups")
local P = require("dbdash.render.charts.lib.properties")
local nn = require("dbdash.util.null").nn

local M = {
  renderers = { "vertical", "horizontal" },
  -- bar[category] (.increase, .decrease, .total) > value, mark
  parts = content.parts(function(rs, show)
    local bars = {}
    for i, s in ipairs(require("dbdash.render.charts.waterfall.common").steps(rs, show)) do
      bars[i] = s
    end
    return { bars = bars, marks = nn(show.mark_lines) or {} }
  end, {
    G.marks(),
    {
      kind = "bars",
      tag = "bar",
      fields = function(s)
        local f = content.named(s.label, { s.kind })
        f.attrs = { category = s.label }
        return f
      end,
      parts = content.with_parts({ "value" }),
      sig = function(s)
        return s.label .. "\2" .. s.kind
      end,
    },
  }),
  style = {
    ["chart.waterfall bar.increase"] = { color = "DbDashWaterfallIncrease" },
    ["chart.waterfall bar.decrease"] = { color = "DbDashWaterfallDecrease" },
    ["chart.waterfall bar.total"] = { color = "DbDashWaterfallTotal" },
  },
  properties = P.pick({ "gap", "position", "display-mode", "sort", "sort-desc" }),
  highlights = {
    DbDashWaterfallIncrease = { link = "DiagnosticOk" },
    DbDashWaterfallDecrease = { link = "DiagnosticError" },
    DbDashWaterfallTotal = { link = "DbDashSeries1" },
  },
}

return M
