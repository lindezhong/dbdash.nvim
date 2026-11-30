-- A sankey diagram flowing down (ECharts sankey orient: vertical): the nodes in rows, each
-- a bar as wide as its flow, a line thick, its name on it; the bands from a node's bottom
-- to the next one's top. The layout is the canvas renderer's.
local M = { name = "vertical" }

function M.render(rs, show, ctx)
  return require("dbdash.render.charts.sankey.canvas").draw(rs, show, ctx, true)
end

return M
