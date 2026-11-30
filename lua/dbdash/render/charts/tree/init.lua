-- The tree chart type (ARCHITECTURE.md#extending): a tree of rows drawn as nodes and the
-- edges between them (ECharts tree): indented lines, or on a canvas from the left, from the
-- top or round its root.
local content = require("dbdash.render.content.chart")
local G = require("dbdash.render.charts.lib.groups")
local P = require("dbdash.render.charts.lib.properties")
local syntax = require("dbdash.css.properties").syntax
local nn = require("dbdash.util.null").nn

local M = {
  renderers = { "indent", "horizontal", "vertical", "radial" },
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
  properties = vim.tbl_extend("error", P.pick({ "position" }), {
    -- where the root is (ECharts orient): lr, rl (horizontal), tb, bt (vertical)
    ["--orient"] = {
      inherited = false,
      initial = nil,
      parse = syntax.enum("lr", "rl", "tb", "bt"),
      damage = "relayout",
    },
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
