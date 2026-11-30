-- The calendar chart type (ARCHITECTURE.md#extending): a value per day, as a color, in
-- weeks of seven days (a GitHub contribution graph; ECharts calendar heatmap).
local content = require("dbdash.render.content.chart")
local P = require("dbdash.render.charts.lib.properties")

local M = {
  renderers = { "block", "halfblock" },
  -- month (the labels over the weeks), weekday (the labels of the rows), cell.empty (a day
  -- without data), legend: parts of the chart
  parts = content.parts(function()
    return {}
  end, {}),
  style = {
    ["chart.calendar month"] = { color = "DbDashAxis" },
    ["chart.calendar weekday"] = { color = "DbDashAxis" },
    ["chart.calendar cell.empty"] = { color = "DbDashMuted", content = "·" },
  },
  -- chart { --color-scale, --color-steps } as a heat map's; legend { display: none }
  properties = P.pick({ "position", "color-scale", "color-steps", "color-scheme", "color-reverse" }),
}

return M
