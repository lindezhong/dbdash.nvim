-- A graph laid out by forces (Fruchterman and Reingold): linked nodes pull together, all
-- nodes push apart, for a fixed number of steps from the nodes on a circle, so the same
-- rows give the same picture.
local Gr = require("dbdash.render.charts.graph.common")

local M = { name = "force" }

M.STEPS = 150

---Positions in 0..1 for the nodes (n.x, n.y), the width `aspect` times the height.
function M.layout(nodes, links, aspect)
  local n = #nodes
  local w, h = aspect, 1
  local k = math.sqrt(w * h / math.max(n, 1)) * 0.8
  for i, nd in ipairs(nodes) do
    local a = 2 * math.pi * (i - 1) / n
    nd.x, nd.y = w / 2 + w / 3 * math.sin(a), h / 2 + h / 3 * math.cos(a)
  end
  local t = w / 10
  for _ = 1, M.STEPS do
    local dx, dy = {}, {}
    for i = 1, n do
      dx[i], dy[i] = 0, 0
    end
    for i = 1, n do
      for j = i + 1, n do
        local a, b = nodes[i], nodes[j]
        local ex, ey = a.x - b.x, a.y - b.y
        local d = math.max(1e-3, math.sqrt(ex * ex + ey * ey))
        local f = k * k / d
        dx[i], dy[i] = dx[i] + ex / d * f, dy[i] + ey / d * f
        dx[j], dy[j] = dx[j] - ex / d * f, dy[j] - ey / d * f
      end
    end
    for _, l in ipairs(links) do
      local a, b = l.source, l.target
      if a ~= b then
        local ex, ey = a.x - b.x, a.y - b.y
        local d = math.max(1e-3, math.sqrt(ex * ex + ey * ey))
        local f = d * d / k
        dx[a.index], dy[a.index] = dx[a.index] - ex / d * f, dy[a.index] - ey / d * f
        dx[b.index], dy[b.index] = dx[b.index] + ex / d * f, dy[b.index] + ey / d * f
      end
    end
    for i, nd in ipairs(nodes) do
      local d = math.max(1e-9, math.sqrt(dx[i] * dx[i] + dy[i] * dy[i]))
      local m = math.min(d, t)
      nd.x = math.max(0, math.min(w, nd.x + dx[i] / d * m))
      nd.y = math.max(0, math.min(h, nd.y + dy[i] / d * m))
    end
    t = t * 0.97
  end
  -- into 0..1 on both sides, the drawing's extent
  local x0, x1, y0, y1 = math.huge, -math.huge, math.huge, -math.huge
  for _, nd in ipairs(nodes) do
    x0, x1 = math.min(x0, nd.x), math.max(x1, nd.x)
    y0, y1 = math.min(y0, nd.y), math.max(y1, nd.y)
  end
  for _, nd in ipairs(nodes) do
    nd.x = x1 > x0 and (nd.x - x0) / (x1 - x0) or 0.5
    nd.y = y1 > y0 and (nd.y - y0) / (y1 - y0) or 0.5
  end
end

function M.render(rs, show, ctx)
  local nodes, links, note = Gr.data(rs, show, ctx)
  if not nodes then
    return note
  end
  local cols, rows, lw = Gr.size(ctx, nodes)
  M.layout(nodes, links, (cols - lw) / (rows * 2)) -- a cell one wide and two tall
  return Gr.draw(ctx, show, nodes, links, cols, rows, lw, rs)
end

return M
