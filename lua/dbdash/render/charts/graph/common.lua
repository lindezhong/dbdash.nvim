-- What a graph's renderers share: drawing nodes at their positions (x, y in 0..1) and the
-- links between them on a pixel canvas, each node a dot and its name.
local C = require("dbdash.render.charts.lib.common")
local L = require("dbdash.render.charts.lib.links")
local W = require("dbdash.util.width")

local M = {}

---Each node's group (group_column: of the first row it is the source of; else "other"),
---and the groups in order of appearance; nil without group_column (ECharts categories).
---@return table<string, string>? group_of, string[]? groups
function M.groups(rs, show, nodes)
  local nn = require("dbdash.util.null").nn
  if not nn(show.group_column) then
    return nil
  end
  local gi = C.col(rs, show.group_column, "group_column")
  local si = C.col(rs, nn(show.source_column), "source_column")
  local group_of, groups, seen = {}, {}, {}
  for _, row in ipairs(rs.rows) do
    local name = C.text(row[si])
    if group_of[name] == nil and row[gi] ~= nil and row[gi] ~= vim.NIL then
      group_of[name] = C.text(row[gi])
    end
  end
  for _, n in ipairs(nodes) do
    local g = group_of[n.name] or "other"
    group_of[n.name] = g
    if not seen[g] then
      seen[g] = true
      groups[#groups + 1] = g
    end
  end
  return group_of, groups
end

local ARROWS = { "→", "↗", "↑", "↖", "←", "↙", "↓", "↘" }

---The arrow pointing from (x1, y1) to (x2, y2) (y up), by the nearest of eight directions.
function M.arrow(dx, dy)
  local a = math.atan2(dy, dx) -- 0: right, counterclockwise
  local k = math.floor(a / (math.pi / 4) + 0.5) % 8
  return ARROWS[k + 1]
end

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
function M.draw(ctx, show, nodes, links, cols, rows, lw, rs)
  -- the dots keep the names' room on their right
  local canvas = ctx.canvas(cols, rows, { 0, 1 }, { 0, 1 })
  local right = 1 - (lw + 1) / cols
  local function at(n)
    return 0.02 + n.x * (right - 0.04), 0.06 + n.y * 0.88
  end
  local eg, est = ctx.css:hl("edge"), ctx.css:get("edge")
  local arrows = {}
  if est.display ~= "none" then
    for _, l in ipairs(links) do
      local x1, y1 = at(l.source)
      local x2, y2 = at(l.target)
      canvas:line(x1, y1, x2, y2, eg)
      if est["--arrow"] == true then -- the target's end (ECharts edgeSymbol arrow)
        local r1, c1 = canvas:cell_of(x1, y1)
        local r2, c2 = canvas:cell_of(x2, y2)
        local dx, dy = c2 - c1, r1 - r2 -- cells, y up
        local len = math.max(1e-9, math.sqrt(dx * dx + dy * dy))
        local ar = r2 + math.floor(dy / len + 0.5)
        local ac = c2 - math.floor(dx / len + 0.5)
        if (ar ~= r2 or ac ~= c2) and len >= 2 then
          arrows[#arrows + 1] = { ar, ac, M.arrow(dx, dy) }
        end
      end
    end
  end
  for _, a in ipairs(arrows) do
    canvas:text(a[1], a[2], a[3], eg)
  end
  local group_of, groups = M.groups(rs, show, nodes)
  local index = {}
  for k, g in ipairs(groups or {}) do
    index[g] = k
  end
  for _, n in ipairs(nodes) do
    local x, y = at(n)
    local row, col = canvas:cell_of(x, y)
    local group = group_of and C.color(ctx, show, index[group_of[n.name]], nil, group_of[n.name])
      or C.color(ctx, show, n.index, nil, n.name)
    canvas:text(row, col, "●", group)
    canvas:text(row, col + 1, W.truncate(n.name, lw), group)
  end
  local body, body_hl = canvas:render()
  for i, l in ipairs(body) do
    body[i] = l:gsub("⠀+$", "")
  end
  local out = { lines = body, hl = body_hl }
  if groups and C.legend_position(ctx, #groups) ~= "none" then -- the groups under it
    local line = ""
    for k, g in ipairs(groups) do
      local sym = (k > 1 and "  " or "") .. "■"
      out.hl[#out.hl + 1] = {
        row = #out.lines,
        col_s = #line + #sym - #"■",
        col_e = #line + #sym,
        group = C.color(ctx, show, k, nil, g),
      }
      line = line .. sym .. " " .. g
    end
    out.lines[#out.lines + 1] = line
  end
  return out
end

return M
