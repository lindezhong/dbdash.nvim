-- A flame graph (Brendan Gregg): the root at the bottom, its callees above it, each frame as
-- wide as its value (its own and its callees'), frames of a depth in name order:
--        parse 30  plan 20 █ exec 45
--   query 50 ████████████  exec 45 ██
--   main 100 ████████████████████████
local F = require("dbdash.render.charts.flame.common")

local M = { name = "flame" }

function M.render(rs, show, ctx)
  return F.render(rs, show, ctx, true)
end

return M
