-- The waterfall chart type (ARCHITECTURE.md#extending): how a total is reached, a floating
-- bar per change and bars for totals (Plotly waterfall).
local content = require("dbdash.render.content.chart")
local G = require("dbdash.render.charts.lib.groups")
local P = require("dbdash.render.charts.lib.properties")
local nn = require("dbdash.util.null").nn

local M = {
  -- the columns' roles (columns/init.lua): x a step's name, y its change, measure its kind
  roles = { x = { required = true }, y = { required = true }, measure = {} },
  renderers = { "vertical", "horizontal" },
  -- bar[category] (.increase, .decrease, .total, .absolute) > value, mark, connector
  parts = content.parts(function(rs, show)
    local bars = {}
    for i, s in ipairs(require("dbdash.render.charts.waterfall.common").steps(rs, show)) do
      bars[i] = s
    end
    return { bars = bars, marks = nn(show.mark_lines) or {}, connector = { true } }
  end, {
    G.marks(),
    {
      kind = "connector",
      tag = "connector",
      fields = function()
        return {}
      end,
      sig = function()
        return "connector"
      end,
    },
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
    ["chart.waterfall bar.total, chart.waterfall bar.absolute"] = {
      color = "DbDashWaterfallTotal",
    },
    ["chart.waterfall connector"] = { display = "none", color = "DbDashMuted" },
  },
  -- connector { --connect: between | spanning } (Plotly connector.mode)
  properties = P.pick({ "gap", "position", "display-mode", "sort", "sort-desc", "connect" }),
  highlights = {
    DbDashWaterfallIncrease = { link = "DiagnosticOk" },
    DbDashWaterfallDecrease = { link = "DiagnosticError" },
    DbDashWaterfallTotal = { link = "DbDashSeries1" },
  },
}

return M
