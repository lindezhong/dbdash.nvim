-- A chord diagram on a pixel canvas (braille by default; ECharts chord): the nodes of the
-- rows' links (lib/links) as arcs round a ring, each as long as its flows in and out, and
-- each link as a chord between its ends' arcs, as wide as its value. chart { --start-angle,
-- --angle, --direction } where the arcs start, how far they sweep and which way (as a
-- pie's; ECharts startAngle, endAngle, clockwise), --pad-angle the degrees between them,
-- --min-angle the least an arc takes, --ring the ring's inner edge, a share of its radius;
-- --link-color: source | target a chord's color. label { display, --position: outside |
-- inside } the nodes' names, link-value { display: block } each chord's value.
local L = require("dbdash.render.charts.lib.links")
local A = require("dbdash.render.charts.lib.arc")
local C = require("dbdash.render.charts.lib.common")
local N = require("dbdash.render.charts.lib.numbers")
local W = require("dbdash.util.width")

local M = { name = "canvas" }

---Each node's arc { from, to } (fractions of the sweep), with --pad-angle between them and
-----min-angle the least.
function M.arcs(nodes, angle, pad, min_angle)
  local total = 0
  for _, n in ipairs(nodes) do
    total = total + n.into + n.out
  end
  local shares = {}
  for i, n in ipairs(nodes) do
    shares[i] = total > 0 and (n.into + n.out) / total or 1 / #nodes
  end
  local bounds = A.bounds(shares, angle, min_angle)
  local half = #nodes > 1 and pad / 2 / angle or 0
  local out = {}
  for i = 1, #nodes do
    local from, to = bounds[i - 1] or 0, bounds[i]
    out[i] =
      { from = from + math.min(half, (to - from) / 4), to = to - math.min(half, (to - from) / 4) }
  end
  return out
end

---A quadratic Bézier's point at t from p0 through the control c to p1.
local function bezier(p0, c, p1, t)
  local u = 1 - t
  return u * u * p0[1] + 2 * u * t * c[1] + t * t * p1[1],
    u * u * p0[2] + 2 * u * t * c[2] + t * t * p1[2]
end

---Each link's chord (Bézier curves from its source's span of the ring through the middle
---to its target's, side by side, every other pixel); the places of their values
---(link-value { display: block }).
local function draw_chords(ctx, show, canvas, links, spans, groups, point, o)
  local by_target = ctx.css:get()["--link-color"] == "target"
  local vst = ctx.css:get("link-value")
  local values, cx, cy, r = {}, o.cx, o.cy, o.r
  for _, l in ipairs(links) do -- a chord: Bézier curves through the middle, side by side
    local s = spans[l]
    local group = L.group(o.focus, groups[(by_target and l.target or l.source).index], nil, l)
    local wide = math.max(1, math.floor((s[2] - s[1]) * 2 * math.pi * r / 2))
    for k = 0, wide do
      local t = wide > 0 and k / wide or 0.5
      local p0 = { point(s[1] + (s[2] - s[1]) * t, r) }
      local p1 = { point(s[4] - (s[4] - s[3]) * t, r) }
      local c = { cx + (p0[1] + p1[1] - 2 * cx) * 0.1, cy + (p0[2] + p1[2] - 2 * cy) * 0.1 }
      local steps = math.ceil(math.abs(p0[1] - p1[1]) + math.abs(p0[2] - p1[2])) + 1
      for q = 0, steps do
        local x, y = bezier(p0, c, p1, q / steps)
        if (math.floor(x) + math.floor(y)) % 2 == 0 then
          canvas:pixel(x, y, group)
        end
      end
    end
    if vst.display ~= "none" then
      local p0 = { point((s[1] + s[2]) / 2, r) }
      local p1 = { point((s[3] + s[4]) / 2, r) }
      local x, y = bezier(p0, { cx, cy }, p1, 0.5)
      values[#values + 1] =
        { x = x, y = y, text = N.text(l.value, N.spec(show)), g = L.group(o.focus, nil, nil, l) }
    end
  end
  return values
end

---Each link's share of its ends' arcs (a node's links out, then in, in order): link ->
---{ from, to at its source, from, to at its target }.
local function link_spans(nodes, links, arcs)
  local at = {}
  for i = 1, #nodes do
    at[i] = arcs[i].from
  end
  local function take(n, v)
    local a = arcs[n.index]
    local span = (a.to - a.from) * v / math.max(n.into + n.out, 1e-9)
    local from = at[n.index]
    at[n.index] = from + span
    return from, from + span
  end
  local spans = {}
  for _, l in ipairs(links) do
    spans[l] = { take(l.source, l.value) }
  end
  for _, l in ipairs(links) do
    spans[l][3], spans[l][4] = take(l.target, l.value)
  end
  return spans
end

---The nodes' arcs on the ring; the cells each takes (row -> col -> its node: regions).
local function draw_arcs(canvas, nodes, arcs, groups, focus, o)
  local cells = {}
  local cx, cy, R, ring = o.cx, o.cy, o.r, o.ring
  for y = 0, canvas:height_px() - 1 do
    for x = 0, canvas:width_px() - 1 do
      local dx, dy = x + 0.5 - cx, y + 0.5 - cy
      local d = math.sqrt(dx * dx + dy * dy)
      if d <= R and d >= R * ring then
        local f = A.fraction(dx, dy, o.angle, o.start, o.ccw)
        if f then
          for i, a in ipairs(arcs) do
            if f >= a.from and f < a.to then
              canvas:pixel(x, y, L.group(focus, groups[i], nodes[i]))
              local row = canvas.rows - 1 - math.floor(y / canvas.px_y)
              cells[row] = cells[row] or {}
              cells[row][math.floor(x / canvas.px_x)] = nodes[i]
              break
            end
          end
        end
      end
    end
  end
  return cells
end

---The nodes' names: outside the ring (away from the middle), else just inside it.
local function write_labels(ctx, canvas, nodes, arcs, point, o)
  local lst = ctx.css:get("label")
  local outside, lw, cx, R, ring, cell = o.outside, o.lw, o.cx, o.r, o.ring, o.cell
  local cols = canvas.cols
  if lst.display ~= "none" then -- the names: outside the ring, else just inside it
    local lg = ctx.css:hl("label")
    for i, n in ipairs(nodes) do
      local f = (arcs[i].from + arcs[i].to) / 2
      local x, y = point(f, outside and R + canvas.px_x or R * ring - canvas.px_x * 2)
      local row, col = cell(x, y)
      local name = W.truncate(n.name, lw)
      local left = (x < cx) == outside -- outside: away from the middle; inside: toward it
      col = math.max(0, math.min(cols - W.width(name), left and col - W.width(name) or col + 1))
      canvas:text(row, col, name, L.group(o.focus, lg, n))
      o.hits[#o.hits + 1] = L.hit(ctx, o.show, n, row, col, W.width(name))
    end
  end
end

function M.render(rs, show, ctx)
  local nodes, links = L.build(rs, show)
  if #links == 0 then
    local msg = "(no links with a positive value)"
    return {
      lines = { msg },
      hl = { { row = 0, col_s = 0, col_e = #msg, group = ctx.css:hl("note") } },
    }
  end
  local chart = ctx.css:get()
  local angle = chart["--angle"] or 360
  local start, ccw = A.placement(chart)
  local arcs = M.arcs(nodes, angle, chart["--pad-angle"] or 2, chart["--min-angle"] or 0)
  local ring = math.max(0, math.min(0.95, chart["--ring"] or 0.85))
  local lst = ctx.css:get("label")
  local outside = lst.display ~= "none" and lst["--position"] ~= "inside"
  local lw = 0
  for _, n in ipairs(nodes) do
    lw = math.max(lw, math.min(16, W.width(n.name)))
  end
  local px = ctx.canvas_type.px_per_char
  local cols = math.max(10, ctx.width)
  local rows = math.max(5, math.min(ctx.plot_height or 14, ctx.height))
  while rows > 5 and math.ceil(rows * px.y / px.x) + (outside and 2 * (lw + 2) or 0) > cols do
    rows = rows - 1
  end
  local canvas = ctx.canvas(cols, rows, { 0, 1 }, { 0, 1 })
  local wpx, hpx = canvas:width_px(), canvas:height_px()
  local cx, cy = wpx / 2, hpx / 2
  local R = math.min(hpx / 2, (wpx - (outside and 2 * (lw + 2) * canvas.px_x or 0)) / 2) - 1
  local function point(f, r) -- pixel x, y at fraction f of the sweep, radius r
    local dx, dy = A.direction(f, angle, start, ccw)
    return cx + dx * r, cy + dy * r
  end
  local groups = {}
  for i, n in ipairs(nodes) do
    groups[i] = C.color(ctx, show, n.index, nil, n.name)
  end
  local vg = ctx.css:hl("link-value")
  local spans = link_spans(nodes, links, arcs)
  local focus = L.focus(show, nodes) -- (show.focus: the others muted)
  local values = draw_chords(
    ctx,
    show,
    canvas,
    links,
    spans,
    groups,
    point,
    { cx = cx, cy = cy, r = R * ring, focus = focus }
  )
  local cells = draw_arcs(canvas, nodes, arcs, groups, focus, {
    cx = cx,
    cy = cy,
    r = R,
    ring = ring,
    angle = angle,
    start = start,
    ccw = ccw,
  })
  local function cell(x, y)
    return math.max(0, math.min(rows - 1, math.floor((hpx - 1 - y) / canvas.px_y))),
      math.floor(x / canvas.px_x)
  end
  for _, v in ipairs(values) do
    local row, col = cell(v.x, v.y)
    canvas:text(row, math.max(0, col - math.floor(W.width(v.text) / 2)), v.text, v.g or vg)
  end
  local hits = C.cell_hits(cells, function(n, row, x, width)
    return L.hit(ctx, show, n, row, x, width)
  end)
  write_labels(ctx, canvas, nodes, arcs, point, {
    outside = outside,
    lw = lw,
    cx = cx,
    r = R,
    ring = ring,
    cell = cell,
    focus = focus,
    hits = hits,
    show = show,
  })
  local body, body_hl = canvas:render()
  for i, line in ipairs(body) do
    body[i] = line:gsub("⠀+$", "")
  end
  return { lines = body, hl = body_hl, hits = hits }
end

return M
