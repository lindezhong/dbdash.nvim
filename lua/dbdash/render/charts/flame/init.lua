-- The flame chart type (ARCHITECTURE.md#extending): a tree of values as stacked frames,
-- each as wide as its value (Brendan Gregg's flame graph; Grafana's flame graph).
local content = require("dbdash.render.content.chart")

local M = {
  renderers = { "flame", "icicle" },
  -- frame (a part of the chart: frame.<name> / frame[name=...] colors a name's frames),
  -- value (a frame's name written in it)
  parts = content.parts(function()
    return {}
  end, {}),
  style = {
    ["chart.flame value"] = {
      color = "DbDashText",
      ["text-align"] = "left",
      ["text-overflow"] = "clip",
    },
  },
}

return M
