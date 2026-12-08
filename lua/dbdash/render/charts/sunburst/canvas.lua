-- A sunburst on a pixel canvas (braille by default): a ring per depth around the middle,
-- each node an arc of its share of its parent's, clockwise from 12 o'clock (chart {
-- --start-angle, --direction }), the largest first (show.sort: asc, none); a branch (a
-- child of the root) and its descendants in its series' color, a pixel's gap between rings
-- and arcs; the branches in the legend. show.max_depth: the rings drawn (Plotly maxdepth).
local T = require("dbdash.render.charts.lib.tree")
local C = require("dbdash.render.charts.lib.common")
local arc = require("dbdash.render.charts.lib.arc")
local W = require("dbdash.util.width")

local M = { name = "canvas" }

---The nodes of each depth (the root's children 1), the branch (a child of the root) each
---is in, and the deepest depth.
local function rings(root, max_depth)
  local nodes, deepest = T.nodes(root)
  deepest = math.min(deepest, max_depth or deepest)
  local by_depth, branch = {}, {}
  local function branch_of(n)
    local b = n
    while b.parent and b.parent.depth > 0 do
      b = b.parent
    end
    return b
  end
  for _, n in ipairs(nodes) do
    if n.depth > 0 and n.depth <= deepest then
      by_depth[n.depth] = by_depth[n.depth] or {}
      table.insert(by_depth[n.depth], n)
      branch[n] = branch_of(n)
    end
  end
  return by_depth, branch, deepest
end

---The branches' legend: beside the circle (`rows` its lines), else under it.
local function write_legend(ctx, out, legend, rows)
  local first = rows and math.max(0, math.floor((rows - #legend) / 2)) or nil
  for i, e in ipairs(legend) do
    local text = "■ " .. e.label
    local row
    if rows then
      row = first + i
      out.lines[row] = out.lines[row] .. "   "
    else
      row = #out.lines + 1
      out.lines[row] = ""
    end
    local s = #out.lines[row]
    out.lines[row] = out.lines[row] .. text
    out.hl[#out.hl + 1] = { row = row - 1, col_s = s, col_e = s + #"■", group = e.group }
    out.hl[#out.hl + 1] = {
      row = row - 1,
      col_s = s + #"■ ",
      col_e = #out.lines[row],
      group = C.item_hl(ctx, "legend", i, "legend"),
    }
  end
end

function M.render(rs, show, ctx)
  local root = T.build(rs, show)
  if root.value <= 0 then
    local msg = "(no positive values)"
    return {
      lines = { msg },
      hl = { { row = 0, col_s = 0, col_e = #msg, group = ctx.css:hl("note") } },
    }
  end
  T.order(root, show)
  T.layout(root)
  local max_depth = tonumber(require("dbdash.util.null").nn(show.max_depth))
  local by_depth, branch, deepest = rings(root, max_depth)
  local start, ccw = arc.placement(ctx.css:get())
  local index, legend = {}, {}
  for i, b in ipairs(root.children) do
    index[b] = i
    legend[i] = { label = b.name, group = C.color(ctx, show, i, nil, b.name) }
  end
  local legend_pos = C.legend_position(ctx, #legend)
  local px = ctx.canvas_type.px_per_char
  local lw = 0
  for _, e in ipairs(legend) do
    lw = math.max(lw, W.width(e.label) + 2)
  end
  local beside = legend_pos == "right" and lw + 3
  local rows =
    math.max(4, math.min(ctx.plot_height or 12, ctx.height - (legend_pos == "bottom" and 1 or 0)))
  local function cols_for(r)
    return math.ceil(r * px.y / px.x)
  end
  while rows > 4 and cols_for(rows) + (beside or 0) > ctx.width do
    rows = rows - 1
  end
  local cols = cols_for(rows)
  local canvas = ctx.canvas(cols, rows, { 0, 1 }, { 0, 1 })
  local wpx, hpx = canvas:width_px(), canvas:height_px()
  local cx, cy = wpx / 2, hpx / 2
  local r = math.min(cx, cy)
  local hole = math.max(0, math.min(ctx.css:get()["--hole"] or 0, 0.8))
  local band = (r - hole * r) / math.max(1, deepest)
  local cells = {} -- row -> col -> the node drawn there (its regions)
  for y = 0, hpx - 1 do
    for x = 0, wpx - 1 do
      local dx, dy = x + 0.5 - cx, y + 0.5 - cy
      local d = math.sqrt(dx * dx + dy * dy)
      local depth = math.floor((d - hole * r) / band) + 1
      local within = (d - hole * r) - (depth - 1) * band -- from the ring's inner edge
      if d >= hole * r and depth >= 1 and depth <= deepest and within >= 0.6 then
        local f = arc.fraction(dx, dy, 360, start, ccw)
        for _, n in ipairs(by_depth[depth] or {}) do
          if f >= n.from and f < n.to then
            -- a pixel's gap where two arcs meet
            local gap = math.min(f - n.from, n.to - f) * 2 * math.pi * d
            if gap >= 0.6 then
              canvas:pixel(x, y, legend[index[branch[n]]].group)
              local row = canvas.rows - 1 - math.floor(y / canvas.px_y)
              cells[row] = cells[row] or {}
              cells[row][math.floor(x / canvas.px_x)] = n
            end
            break
          end
        end
      end
    end
  end
  local body, body_hl = canvas:render()
  local out = { lines = {}, hl = {}, hits = T.cell_hits(ctx, show, cells) }
  for i, line in ipairs(body) do
    out.lines[i] = line
    for _, h in ipairs(body_hl) do
      if h.row == i - 1 then
        out.hl[#out.hl + 1] = h
      end
    end
  end
  if legend_pos ~= "none" then
    write_legend(ctx, out, legend, beside and rows or nil)
  end
  return out
end

return M
