-- A graph with its nodes on a circle, in order of appearance clockwise from 12 o'clock,
-- and its links as lines across it.
local Gr = require("dbdash.render.charts.graph.common")

local M = { name = "circle" }

function M.render(rs, show, ctx)
  local nodes, links, note = Gr.data(rs, show, ctx)
  if not nodes then
    return note
  end
  for i, n in ipairs(nodes) do
    local a = 2 * math.pi * (i - 1) / #nodes
    n.x, n.y = 0.5 + 0.5 * math.sin(a), 0.5 + 0.5 * math.cos(a)
  end
  local cols, rows, lw = Gr.size(ctx, nodes)
  return Gr.draw(ctx, show, nodes, links, cols, rows, lw, rs)
end

return M
