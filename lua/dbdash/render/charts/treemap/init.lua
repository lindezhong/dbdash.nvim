-- The treemap chart type (ARCHITECTURE.md#extending): a tree's shares as rectangles, as
-- large as their values, each node's children inside it (ECharts and Plotly treemap).
local content = require("dbdash.render.content.chart")
local G = require("dbdash.render.charts.lib.groups")

local M = {
  -- the columns' roles (columns/init.lua): path, or id and parent, else label (and group:
  -- a group's labels inside it); value a node's own value
  roles = { path = {}, id = {}, parent = {}, label = {}, group = {}, value = {} },
  role_sets = { { "path" }, { "id", "parent" }, { "label", "value" } },
  renderers = { "squarified" },
  -- on a node: <CR> drills into it, <BS> back up
  -- (show.root: view state; lib/tree.lua)
  keys = require("dbdash.render.charts.lib.tree").keys("treemap"),
  actions = require("dbdash.render.charts.lib.tree").actions,
  -- series[name] (one per node of the first level) > value, group-label; legend >
  -- legend-item (the first level, when it has children)
  parts = content.parts(function(rs, show)
    local root = require("dbdash.render.charts.treemap.squarified").tree(rs, show)
    local names, branches = {}, false
    for i, c in ipairs(root.children) do
      names[i] = c.name
      branches = branches or #c.children > 0
    end
    return { series = names, legend = branches and names or {} }
  end, { G.series({ "value", "group-label" }), G.legend() }),
  style = {
    -- a rectangle's name and value, on its color, when they fit
    ["chart.treemap value"] = {
      color = "DbDashText",
      ["text-align"] = "left",
      ["text-overflow"] = "clip",
    },
    -- a branch's name over its children (ECharts upperLabel), hidden by default
    ["chart.treemap group-label"] = { display = "none", color = "DbDashText" },
  },
  properties = require("dbdash.render.charts.lib.properties").pick({
    "tiling",
    "color-scale",
    "color-steps",
    "color-scheme",
    "color-reverse",
  }),
}

return M
