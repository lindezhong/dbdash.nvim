-- A tree round its root (ECharts tree layout radial): the root in the middle, each level
-- a ring further out, the leaves around the last; the edges straight, the labels outward.
local M = { name = "radial" }

function M.render(rs, show, ctx)
  return require("dbdash.render.charts.tree.canvas").draw(rs, show, ctx, "radial")
end

return M
