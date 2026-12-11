-- The flame chart type (ARCHITECTURE.md#extending): a tree of values as stacked frames,
-- each as wide as its value (Brendan Gregg's flame graph; Grafana's flame graph).
local content = require("dbdash.render.content.chart")

local M = {
  -- the columns' roles (columns/init.lua): path (folded stacks), or id and parent; label a
  -- node's name, value its own value
  roles = { path = {}, id = {}, parent = {}, label = {}, value = {} },
  role_sets = { { "path" }, { "id", "parent" } },
  renderers = { "flame", "icicle", "table" },
  -- on a node: <CR> drills into it, <BS> back up
  -- (show.root: view state; lib/tree.lua)
  keys = require("dbdash.render.charts.lib.tree").keys("flame"),
  actions = require("dbdash.render.charts.lib.tree").actions,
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
    ["chart.flame header"] = { color = "DbDashAxis" }, -- the table's
  },
  -- chart { --color-by: name | self | value } and a color scale (lib/colorscale)
  properties = require("dbdash.render.charts.lib.properties").pick({
    "color-by",
    "color-scale",
    "color-scheme",
    "color-reverse",
  }),
}

return M
