-- The sunburst chart type (ARCHITECTURE.md#extending): a tree of values as rings, the root
-- in the middle, each node's arc its share of its parent's (ECharts and Plotly sunburst).
local content = require("dbdash.render.content.chart")
local G = require("dbdash.render.charts.lib.groups")
local P = require("dbdash.render.charts.lib.properties")

local M = {
  -- the columns' roles (columns/init.lua): path (folded stacks), or id and parent; label a
  -- node's name, value its own value
  roles = { path = {}, id = {}, parent = {}, label = {}, value = {} },
  role_sets = { { "path" }, { "id", "parent" } },
  renderers = { "canvas" },
  -- on a node: <CR> drills into it, <BS> back up
  -- (show.root: view state; lib/tree.lua)
  keys = require("dbdash.render.charts.lib.tree").keys("sunburst"),
  actions = require("dbdash.render.charts.lib.tree").actions,
  -- series[name] (one per child of the root: a branch and its descendants' color), legend
  parts = content.parts(function(rs, show)
    local root = require("dbdash.render.charts.lib.tree").build(rs, show)
    require("dbdash.render.charts.lib.tree").sort(root)
    local names = vim.tbl_map(function(n)
      return n.name
    end, root.children)
    return { series = names, legend = names }
  end, { G.series({}), G.legend() }),
  style = {},
  -- chart { --hole }: the middle left empty, a share of the radius (as a pie's doughnut)
  -- chart { --hole, --start-angle, --direction }
  properties = P.pick({ "hole", "position", "start-angle", "direction" }),
}

return M
