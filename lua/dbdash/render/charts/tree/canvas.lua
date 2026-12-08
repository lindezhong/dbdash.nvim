-- A tree drawn on a pixel canvas (braille by default), which the horizontal, vertical and
-- radial renderers share (ECharts tree): the nodes by level (the root's 0) along the
-- depth, the leaves one after another across it, a parent in the middle of its children;
-- the edges from a parent to each child (chart { --edge: orthogonal }, the default: along
-- the depth to --fork of the way, across, then on; polyline: straight; radial: straight),
-- each node's marker (node { content }, leaf { content }; show.size_by_value: a circle by
-- its value's square root, ECharts symbolSize) and its label beside it (label {
-- --position: right | left | top | bottom }). mark_lines: a dashed line across at a
-- level (`value`: the level, the root's 0; horizontal and vertical).
local T = require("dbdash.render.charts.tree.common")
local W = require("dbdash.util.width")
local nn = require("dbdash.util.null").nn

local M = {}

---Where a node's label goes: label { --position }, else as ECharts' (a branch's left of it
---and a leaf's right, from the left; from the top a branch's right of it, clear of the
---edge coming down to it, and a leaf's under it; turned round from the right or the
---bottom).
local function side_of(ctx, n, orient)
  local at = ctx.css:get("label")["--position"]
  if at and orient ~= "radial" then
    return at
  end
  local leaf = #n.children == 0
  return ({
    lr = leaf and "right" or "left",
    rl = leaf and "left" or "right",
    tb = leaf and "bottom" or "right",
    bt = leaf and "top" or "right",
  })[orient] or "outward"
end

---The canvas' size and each node's position in its cells (x right, y up), by `orient`:
---lr, rl (the root left or right), tb, bt (top or bottom), radial (in the middle); room
---kept for the labels on each side (`width`: each node's label's).
local function positions(ctx, nodes, leaves, deepest, orient, width)
  local per = math.max(deepest, 1)
  local cols = math.max(10, ctx.width)
  local rows ---@type integer
  local pos, lw = {}, 0
  local margin = { left = 0, right = 0 }
  for _, n in ipairs(nodes) do
    lw = math.max(lw, width[n])
    local side = side_of(ctx, n, orient)
    if margin[side] then
      margin[side] = math.max(margin[side], width[n] + 2)
    end
  end
  local at -- where a level is along the depth (x, or y)
  if orient == "lr" or orient == "rl" then
    rows = math.max(3, math.min(math.max(leaves, 3), ctx.height))
    local span = math.max(1, cols - margin.left - margin.right - 1)
    at = function(level)
      local x = level / per * span
      return orient == "rl" and cols - margin.right - 0.5 - x or margin.left + 0.5 + x
    end
    for _, n in ipairs(nodes) do
      pos[n] = { at(n.level), rows - (n.slot + 0.5) * rows / leaves }
    end
  elseif orient == "tb" or orient == "bt" then
    rows = math.max(5, math.min(ctx.plot_height or 12, ctx.height))
    at = function(level)
      local y = rows - 1.5 - level / per * (rows - 3) -- a line over and under for labels
      return orient == "bt" and rows - y or y
    end
    for _, n in ipairs(nodes) do
      pos[n] = { (n.slot + 0.5) * cols / leaves, at(n.level) }
    end
  else -- radial: a square canvas, the root in the middle
    local px = ctx.canvas_type.px_per_char
    rows = math.max(5, math.min(ctx.plot_height or 12, ctx.height))
    local w = math.ceil(rows * px.y / px.x)
    while rows > 5 and w + 2 * (lw + 1) > cols do
      rows = rows - 1
      w = math.ceil(rows * px.y / px.x)
    end
    local cx, cy = cols / 2, rows / 2
    for _, n in ipairs(nodes) do
      local a = 2 * math.pi * (n.slot + 0.5) / leaves
      local r = n.level / per * 0.45
      pos[n] = { cx + r * w * math.sin(a), cy + r * rows * math.cos(a) }
    end
  end
  return cols, rows, pos, at
end

---The edge from parent p to child c (their positions), on the canvas.
local function edge(canvas, p, c, orient, chart, group)
  local straight = orient == "radial" or chart["--edge"] == "polyline"
  if straight then
    canvas:line(p[1], p[2], c[1], c[2], group)
    return p
  end
  local f = chart["--fork"] or 0.5
  if orient == "lr" or orient == "rl" then
    local fx = p[1] + (c[1] - p[1]) * f
    canvas:line(p[1], p[2], fx, p[2], group)
    canvas:line(fx, p[2], fx, c[2], group)
    canvas:line(fx, c[2], c[1], c[2], group)
    return { fx, c[2] }
  else
    local fy = p[2] + (c[2] - p[2]) * f
    canvas:line(p[1], p[2], p[1], fy, group)
    canvas:line(p[1], fy, c[1], fy, group)
    canvas:line(c[1], fy, c[1], c[2], group)
    return { c[1], fy }
  end
end

---edge { --arrow: true }: an arrow on the edge's last stretch into the child, on the first
---cell back from it that no marker or label takes.
local function arrow(canvas, from, to, taken, group)
  local r1, c1 = canvas:cell_of(from[1], from[2])
  local r2, c2 = canvas:cell_of(to[1], to[2])
  local len = math.max(math.abs(r1 - r2), math.abs(c1 - c2))
  for k = 1, len do
    local f = k / len
    local r, c = math.floor(r2 + (r1 - r2) * f + 0.5), math.floor(c2 + (c1 - c2) * f + 0.5)
    if not taken[r * canvas.cols + c] then
      local dx, dy = to[1] - from[1], to[2] - from[2] -- y up
      canvas:text(r, c, require("dbdash.render.charts.lib.common").arrow(dx, dy), group)
      return
    end
  end
end

---A label (its spans' groups) at cell row, col.
local function write(canvas, row, col, text, spans)
  if row < 0 or row >= canvas.rows then
    return
  end
  canvas:text(row, col, text, spans[1] and spans[1][3]) -- the spaces between the spans too
  for _, sp in ipairs(spans) do
    local piece = text:sub(sp[1] + 1, sp[2])
    canvas:text(row, col + W.width(text:sub(1, sp[1])), piece, sp[3])
  end
end

---mark_lines: a dashed line across the tree at each level (`value`), its label at its
---start.
local function mark_lines(ctx, show, canvas, orient, at, cols, rows)
  local bars = require("dbdash.render.charts.lib.bars")
  for i, m in ipairs(nn(show.mark_lines) or {}) do
    local level = tonumber(nn(m.value))
    if level and at then
      local g = bars.mark_group(ctx, { index = i, class = nn(m.class) })
      local label = tostring(nn(m.label) or "")
      if orient == "lr" or orient == "rl" then
        local x = at(level)
        canvas:line(x, 0, x, rows, g, 3)
        canvas:text(0, math.floor(x) + 1, label, g)
      else
        local y = at(level)
        canvas:line(0, y, cols, y, g, 3)
        canvas:text(math.max(0, math.min(rows - 1, rows - 1 - math.floor(y))), 0, label, g)
      end
    end
  end
end

---The tree of the rows drawn by `orient` (lr, rl, tb, bt, radial).
function M.draw(rs, show, ctx, orient)
  local top, kids = T.tree(rs, show)
  if not top then
    return T.empty(ctx)
  end
  local leaves, deepest, nodes = T.layout(top, kids)
  -- labels at most 20 wide; side by side (vertical) a leaf's within its slot
  local labels, width = {}, {}
  local slot = math.max(4, math.floor(math.max(10, ctx.width) / leaves) - 1)
  for _, n in ipairs(nodes) do
    local across = (orient == "tb" or orient == "bt") and #n.children == 0
    local text, spans = T.label(ctx, show, n, kids, across and slot or 20)
    if across then
      text = W.truncate(text, slot)
    end
    labels[n] = { text = text, spans = spans }
    width[n] = W.width(text)
  end
  local cols, rows, pos, at = positions(ctx, nodes, leaves, deepest, orient, width)
  local canvas = ctx.canvas(cols, rows, { 0, cols }, { 0, rows })
  local chart, eg = ctx.css:get(), ctx.css:hl("edge")
  -- each node's marker and label cells first: the arrows keep off them
  local places, taken = {}, {}
  for _, n in ipairs(nodes) do
    local p = pos[n]
    local row, col = canvas:cell_of(p[1], p[2])
    local w = width[n]
    local side = side_of(ctx, n, orient)
    if side == "outward" then -- radial: away from the middle
      side = p[1] < cols / 2 - 0.5 and "left" or "right"
    end
    local lr, lc = row, col + 2
    if side == "left" then
      lc = col - w - 1
    elseif side == "top" or side == "bottom" then
      lr, lc = side == "top" and row - 1 or row + 1, col - math.floor(w / 2)
    end
    lc = math.max(0, math.min(cols - w, lc))
    places[n] = { row = row, col = col, lrow = lr, lcol = lc }
    taken[row * cols + col] = true
    for c = lc, lc + w - 1 do
      taken[lr * cols + c] = true
    end
  end
  local arrows = ctx.css:get("edge")["--arrow"] == true
  if ctx.css:get("edge").display ~= "none" then
    for _, n in ipairs(nodes) do
      for _, k in ipairs(kids(n)) do
        local from = edge(canvas, pos[n], pos[k], orient, chart, eg)
        if arrows then
          arrow(canvas, from, pos[k], taken, eg)
        end
      end
    end
  end
  mark_lines(ctx, show, canvas, orient, at, cols, rows)
  local sized = nn(show.size_by_value) == true and top.value > 0
  local rmax = math.max(2, canvas.px_y * 1.5)
  for _, n in ipairs(nodes) do
    local p, pl = pos[n], places[n]
    local marker, mg = T.marker(ctx, n)
    if sized then -- a circle by its value's share of the root's (its square root)
      local r = math.max(1, math.sqrt(n.value / top.value) * rmax)
      canvas:circle(p[1], p[2], r, mg)
    end
    if marker ~= "" then
      canvas:text(pl.row, pl.col, marker, mg)
    end
    write(canvas, pl.lrow, pl.lcol, labels[n].text, labels[n].spans)
  end
  local body, body_hl = canvas:render()
  for i, line in ipairs(body) do
    body[i] = line:gsub("⠀+$", "")
  end
  -- each node's marker and label: one region (the cells between too) when the label is
  -- on the marker's line, before or after it
  local hits = {}
  for _, n in ipairs(nodes) do
    local pl = places[n]
    if width[n] > 0 and pl.lrow == pl.row then
      local from = math.min(pl.col, pl.lcol)
      local to = math.max(pl.col + 1, pl.lcol + width[n])
      hits[#hits + 1] = T.hit(ctx, show, n, kids, pl.row, from, to - from)
    else
      hits[#hits + 1] = T.hit(ctx, show, n, kids, pl.row, pl.col, 1)
      if width[n] > 0 then
        hits[#hits + 1] = T.hit(ctx, show, n, kids, pl.lrow, pl.lcol, width[n])
      end
    end
  end
  return { lines = body, hl = body_hl, hits = hits }
end

return M
