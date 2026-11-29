-- An icicle chart: a flame graph upside down, the root at the top and its children under it
-- (the frames as a flame graph's).
local F = require("dbdash.render.charts.flame.common")

local M = { name = "icicle" }

function M.render(rs, show, ctx)
  return F.render(rs, show, ctx, false)
end

return M
