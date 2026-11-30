-- A tree from left to right (ECharts tree orient LR; chart { --orient: rl }: from the
-- right): the root at the left, each level a column further, the leaves one under another.
local M = { name = "horizontal" }

function M.render(rs, show, ctx)
  local orient = ctx.css:get()["--orient"] == "rl" and "rl" or "lr"
  return require("dbdash.render.charts.tree.canvas").draw(rs, show, ctx, orient)
end

return M
