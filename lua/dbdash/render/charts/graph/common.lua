-- What a graph's renderers share: drawing nodes at their positions (x, y in 0..1) and the
-- links between them on a pixel canvas, each node a dot and its name; size_column: a
-- circle as large as its value (ECharts symbolSize); edge-label { display: block }: each
-- link's value at its middle (ECharts edgeLabel).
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

---Each node's size (size_column: of the first row it is the source of), nil without it.
---@return table<string, number>?
function M.sizes(rs, show)
  local nn = require("dbdash.util.null").nn
  if not nn(show.size_column) then
    return nil
  end
  local zi = C.col(rs, show.size_column, "size_column")
  local si = C.col(rs, nn(show.source_column), "source_column")
  local out = {}
  for _, row in ipairs(rs.rows) do
    local name, v = C.text(row[si]), C.num(row[zi])
    if out[name] == nil and v then
      out[name] = v
    end
  end
  return out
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

---Each link's value at its middle (edge-label { display: block }).
local function link_values(ctx, show, canvas, links, at, focus)
  local lst = ctx.css:get("edge-label")
  if lst.display ~= "none" then -- each link's value at its middle
    local N = require("dbdash.render.charts.lib.numbers")
    local lg = ctx.css:hl("edge-label")
    for _, l in ipairs(links) do
      local x1, y1 = at(l.source)
      local x2, y2 = at(l.target)
      local row, col = canvas:cell_of((x1 + x2) / 2, (y1 + y2) / 2)
      local text = N.text(l.value, N.spec(show))
      local g = L.group(focus, lg, nil, l)
      canvas:text(row, math.max(0, col - math.floor(W.width(text) / 2)), text, g)
    end
  end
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
  -- the cells the nodes' dots and names take: no arrow goes there
  local taken = {}
  for _, n in ipairs(nodes) do
    local row, col = canvas:cell_of(at(n))
    for c = col, col + W.width(W.truncate(n.name, lw)) do
      taken[row * cols + c] = true
    end
  end
  local arrows = {}
  local focus = L.focus(show, nodes)
  if est.display ~= "none" then
    for _, l in ipairs(links) do
      local x1, y1 = at(l.source)
      local x2, y2 = at(l.target)
      canvas:line(x1, y1, x2, y2, L.group(focus, eg, nil, l))
      if est["--arrow"] == true then -- by the target (ECharts edgeSymbol arrow)
        local r1, c1 = canvas:cell_of(x1, y1)
        local r2, c2 = canvas:cell_of(x2, y2)
        local dx, dy = c2 - c1, r1 - r2 -- cells, y up
        local len = math.sqrt(dx * dx + dy * dy)
        -- back along the line from the target, the first cell no dot or name takes
        for k = 1, math.floor(len) - 1 do
          local f = k / len
          local ar, ac = math.floor(r2 + (r1 - r2) * f + 0.5), math.floor(c2 + (c1 - c2) * f + 0.5)
          if not taken[ar * cols + ac] then
            arrows[#arrows + 1] = { ar, ac, C.arrow(dx, dy) }
            break
          end
        end
      end
    end
  end
  for _, a in ipairs(arrows) do
    canvas:text(a[1], a[2], a[3], eg)
  end
  link_values(ctx, show, canvas, links, at, focus)
  local group_of, groups = M.groups(rs, show, nodes)
  local index = {}
  for k, g in ipairs(groups or {}) do
    index[g] = k
  end
  local sizes, biggest = M.sizes(rs, show), 0
  for _, v in pairs(sizes or {}) do
    biggest = math.max(biggest, math.abs(v))
  end
  local rmax = math.max(2, canvas.px_y * 1.5)
  local hits = {} -- each node's dot and name
  for _, n in ipairs(nodes) do
    local x, y = at(n)
    local row, col = canvas:cell_of(x, y)
    local group = group_of and C.color(ctx, show, index[group_of[n.name]], nil, group_of[n.name])
      or C.color(ctx, show, n.index, nil, n.name)
    group = L.group(focus, group, n)
    hits[#hits + 1] = L.hit(ctx, show, n, row, col, 1 + W.width(W.truncate(n.name, lw)))
    local v = sizes and sizes[n.name]
    if v and biggest > 0 then -- a circle by its value's square root
      canvas:circle(x, y, math.max(1, math.sqrt(math.abs(v) / biggest) * rmax), group)
    end
    canvas:text(row, col, "●", group)
    canvas:text(row, col + 1, W.truncate(n.name, lw), group)
  end
  local body, body_hl = canvas:render()
  for i, l in ipairs(body) do
    body[i] = l:gsub("⠀+$", "")
  end
  local out = { lines = body, hl = body_hl, hits = hits }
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
