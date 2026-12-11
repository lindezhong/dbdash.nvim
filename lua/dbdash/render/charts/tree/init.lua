-- The tree chart type (ARCHITECTURE.md#extending): a tree of rows drawn as nodes and the
-- edges between them (ECharts tree): indented lines, or on a canvas from the left, from the
-- top or round its root.
local content = require("dbdash.render.content.chart")
local G = require("dbdash.render.charts.lib.groups")
local P = require("dbdash.render.charts.lib.properties")
local syntax = require("dbdash.css.properties").syntax
local nn = require("dbdash.util.null").nn

local M = {
  -- the columns' roles (columns/init.lua): path (folded stacks), or id and parent; label a
  -- node's name, value its own value
  roles = { path = {}, id = {}, parent = {}, label = {}, value = {} },
  role_sets = { { "path" }, { "id", "parent" } },
  renderers = { "indent", "horizontal", "vertical", "radial" },
  -- on a node: <CR> drills into it (opens or closes it; <C-]> drills), <BS> back up
  -- (show.root, show.collapsed: view state; lib/tree.lua)
  keys = require("dbdash.render.charts.lib.tree").keys("tree"),
  actions = require("dbdash.render.charts.lib.tree").actions,
  canvas = "braille",
  -- node, leaf, label, value, bar, edge (parts of the chart), mark (mark_lines)
  parts = content.parts(function(_, show)
    return { marks = nn(show.mark_lines) or {} }
  end, { G.marks() }),
  style = {
    ["chart.tree node"] = { color = "DbDashSeries1", content = "●" },
    ["chart.tree leaf"] = {}, -- a node without children: its own color, content
    ["chart.tree label"] = { color = "DbDashText" },
    ["chart.tree value"] = { display = "none", color = "DbDashMuted" },
    ["chart.tree bar"] = { display = "none", color = "DbDashSeries1" }, -- indent
    ["chart.tree edge"] = { color = "DbDashGrid" },
  },
  -- label { --position }; chart { --orient, --edge, --fork }
  properties = vim.tbl_extend("error", P.pick({ "position", "orient", "arrow" }), {
    -- the edges' shape (ECharts edgeShape): orthogonal (elbows) or polyline (straight)
    ["--edge"] = {
      inherited = false,
      initial = "orthogonal",
      parse = syntax.enum("orthogonal", "polyline"),
      damage = "repaint",
    },
    -- where an orthogonal edge turns, a share of the way to the child (edgeForkPosition)
    ["--fork"] = { inherited = false, initial = 0.5, parse = syntax.number, damage = "repaint" },
  }),
}

return M
