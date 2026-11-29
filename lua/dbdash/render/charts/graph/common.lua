-- What a graph's renderers share: drawing nodes at their positions (x, y in 0..1) and the
-- links between them on a pixel canvas, each node a dot and its name.
local C = require("dbdash.render.charts.lib.common")
local L = require("dbdash.render.charts.lib.links")
local W = require("dbdash.util.width")

local M = {}

---The nodes and links of the rows; nil and a note when there are none.
function M.data(rs, show, ctx)
  local nodes, links = L.build(rs, show)
  if #nodes == 0 then
    local msg = "(no links)"
    return nil,
      nil,
      { lines = { msg }, hl = { { row = 0, col_s = 0, col_e = #msg, group = ctx.css:hl("note") } } }
  end
  return nodes, links
end

---The canvas' size, and the widest name (its room on the right of a dot).
function M.size(ctx, nodes)
  local lw = 0
  for _, n in ipairs(nodes) do
    lw = math.max(lw, W.width(n.name))
  end
  lw = math.min(lw, 16)
  local cols = math.max(lw + 6, ctx.width)
  local rows = math.max(4, math.min(ctx.plot_height or 12, ctx.height))
  return cols, rows, lw
end

---Draw the links (edge, dotted when the links have no weights of their own... all alike)
---and the nodes (a dot and the name in its series' color) of `nodes` at n.x, n.y (0..1).
function M.draw(ctx, show, nodes, links, cols, rows, lw)
  -- the dots keep the names' room on their right
  local canvas = ctx.canvas(cols, rows, { 0, 1 }, { 0, 1 })
  local right = 1 - (lw + 1) / cols
  local function at(n)
    return 0.02 + n.x * (right - 0.04), 0.06 + n.y * 0.88
  end
  local eg = ctx.css:hl("edge")
  if ctx.css:get("edge").display ~= "none" then
    for _, l in ipairs(links) do
      local x1, y1 = at(l.source)
      local x2, y2 = at(l.target)
      canvas:line(x1, y1, x2, y2, eg)
    end
  end
  for _, n in ipairs(nodes) do
    local x, y = at(n)
    local row, col = canvas:cell_of(x, y)
    local group = C.color(ctx, show, n.index, nil, n.name)
    canvas:text(row, col, "●", group)
    canvas:text(row, col + 1, W.truncate(n.name, lw), group)
  end
  local body, body_hl = canvas:render()
  for i, l in ipairs(body) do
    body[i] = l:gsub("⠀+$", "")
  end
  return { lines = body, hl = body_hl }
end

return M
