-- The funnel chart type (ARCHITECTURE.md#extending): stages that narrow, a centered bar
-- each, with the share kept (ECharts funnel).
local content = require("dbdash.render.content.chart")
local G = require("dbdash.render.charts.lib.groups")

local M = {
  renderers = { "centered" },
  -- series[name] (one per stage) > label, value, percent
  parts = content.parts(function(rs, show)
    local names = {}
    for i, st in ipairs(require("dbdash.render.charts.funnel.centered").stages(rs, show)) do
      names[i] = st.label
    end
    return { series = names }
  end, { G.series({ "label", "value", "percent" }) }),
  style = {
    ["chart.funnel label"] = { color = "DbDashLegend" },
    ["chart.funnel value"] = { color = "DbDashText" },
    ["chart.funnel percent"] = { color = "DbDashMuted" },
  },
}

return M
