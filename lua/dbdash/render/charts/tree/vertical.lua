-- A tree from the top down (ECharts tree orient TB; chart { --orient: bt }: from the
-- bottom up): the root on top, each level a line further, the leaves side by side.
local M = { name = "vertical" }

function M.render(rs, show, ctx)
  local orient = ctx.css:get()["--orient"] == "bt" and "bt" or "tb"
  return require("dbdash.render.charts.tree.canvas").draw(rs, show, ctx, orient)
end

return M
