-- A sankey diagram on a pixel canvas (braille by default): the nodes in columns by their
-- longest path from a source, each a bar as tall as its flow, and between them bands as
-- wide as the links' values, curving from a node's right side to the next one's left, in
-- the source's color and lighter (every other pixel); the names beside the nodes.
--   visits ███⣀⣀⣀⣀⣀⣀⣀      ██ signup ⣀⣀⣀⣀⣀ ██ paid
--          ███⣿⣿⣿⣿⣿⣿⣿⣿⣶⣶⣶⣶⣶██ ⣿⣿⣿⣿⣿⣿⣿⣿⣿⣿⠿██
--          ███⠛⠛⠛⠿⣿⣿⣿⣿⣦⣤⣀  ██ trial
--          ███     ⠉⠛⠿⣿⣿⣿⣶██ bounce
local C = require("dbdash.render.charts.lib.common")
local L = require("dbdash.render.charts.lib.links")
local W = require("dbdash.util.width")
local N = require("dbdash.render.charts.lib.numbers")

local M = { name = "canvas" }

---Each node's column: its longest path from a node without links in (a cycle is an error).
local function columns(nodes)
  local col, state = {}, {}
  local function visit(n, path)
    if state[n] == "done" then
      return col[n]
    end
    if state[n] == "open" then
      local names = {}
      for _, p in ipairs(path) do
        names[#names + 1] = p.name
      end
      C.fail("a sankey's links go round: %s -> %s", table.concat(names, " -> "), n.name)
    end
    state[n] = "open"
    path[#path + 1] = n
    local c = 0
    for _, l in ipairs(n.ins) do
      c = math.max(c, visit(l.source, path) + 1)
    end
    path[#path] = nil
    state[n], col[n] = "done", c
    return c
  end
  local last = 0
  for _, n in ipairs(nodes) do
    last = math.max(last, visit(n, {}))
  end
  return col, last
end

---Smoothstep from a to b at t (0..1): a band's curve.
local function ease(a, b, t)
  local s = t * t * (3 - 2 * t)
  return a + (b - a) * s
end

---The names: right of a node (left of the last column's), on its middle line.
local function write_names(ctx, canvas, nodes, col, last)
  local lg = ctx.css:hl("label")
  local hpx = canvas:height_px()
  for _, n in ipairs(nodes) do
    local row = math.max(
      0,
      math.min(canvas.rows - 1, math.floor((hpx - (n.top + n.bottom) / 2) / canvas.px_y))
    )
    local cell = math.floor(n.x / canvas.px_x)
    local name = W.truncate(n.name, math.max(4, math.floor(canvas.cols / (last + 2))))
    local at = col[n] == last and cell - W.width(name) - 1 or cell + 3
    canvas:text(row, math.max(0, at), name, lg)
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
  local col, last = columns(nodes)
  local cols = math.max(8, ctx.width)
  local rows = math.max(3, math.min(ctx.plot_height or 12, ctx.height))
  local canvas = ctx.canvas(cols, rows, { 0, cols * 2 }, { 0, rows * 4 })
  local wpx, hpx = canvas:width_px(), canvas:height_px()
  -- the columns' nodes, their sizes and the scale: the fullest column fills the height
  local by_col, total = {}, {}
  for _, n in ipairs(nodes) do
    n.size = math.max(n.into, n.out)
    by_col[col[n]] = by_col[col[n]] or {}
    table.insert(by_col[col[n]], n)
    total[col[n]] = (total[col[n]] or 0) + n.size
  end
  local gap = canvas.px_y * 2 -- two lines between the nodes of a column
  local scale = math.huge
  for c = 0, last do
    local list = by_col[c] or {}
    local room = hpx * 0.85 - gap * math.max(0, #list - 1)
    scale = math.min(scale, math.max(1, room) / math.max(total[c] or 1, 1e-9))
  end
  local node_w = canvas.px_x * 2 -- two columns wide
  local function x_of(c)
    return last > 0 and math.floor(c / last * (wpx - node_w)) or 0
  end
  for c = 0, last do
    local y = hpx -- from the top down (pixel rows grow upward)
    for _, n in ipairs(by_col[c] or {}) do
      n.top, n.bottom = y, y - n.size * scale
      n.x = x_of(c)
      n.group = C.color(ctx, show, n.index, nil, n.name)
      n.out_at, n.in_at = n.top, n.top -- where the next link leaves / arrives
      y = n.bottom - gap
    end
  end
  -- the bands, then the nodes over them; a band in its source's color (chart {
  -- --link-color: target }: its target's), its value at its middle (link-value)
  local by_target = ctx.css:get()["--link-color"] == "target"
  local vst, vg = ctx.css:get("link-value"), ctx.css:hl("link-value")
  local values = {}
  for _, l in ipairs(links) do
    local s, t = l.source, l.target
    local h = l.value * scale
    local y0, y1 = s.out_at, t.in_at
    s.out_at, t.in_at = y0 - h, y1 - h
    local x0, x1 = s.x + node_w, t.x
    local group = by_target and t.group or s.group
    for x = x0, x1 - 1 do
      local tt = x1 > x0 and (x - x0) / (x1 - x0) or 0
      local top = ease(y0, y1, tt)
      -- a band's pixels every other one (a checker), lighter than its nodes
      for y = math.floor(top - h + 0.5), math.floor(top - 0.5) do
        if (x + y) % 2 == 0 then
          canvas:pixel(x, y, group)
        end
      end
    end
    if vst.display ~= "none" then
      local mx = (x0 + x1) / 2
      local my = ease(y0, y1, 0.5) - h / 2
      values[#values + 1] = {
        row = math.max(0, math.min(rows - 1, math.floor((hpx - my) / canvas.px_y))),
        col = math.floor(mx / canvas.px_x),
        text = N.text(l.value, N.spec(show)),
      }
    end
  end
  for _, v in ipairs(values) do
    local c = math.max(0, math.min(cols - W.width(v.text), v.col - math.floor(W.width(v.text) / 2)))
    canvas:text(v.row, c, v.text, vg)
  end
  for _, n in ipairs(nodes) do
    for x = n.x, n.x + node_w - 1 do
      for y = math.floor(n.bottom + 0.5), math.floor(n.top - 0.5) do
        canvas:pixel(x, y, n.group)
      end
    end
  end
  write_names(ctx, canvas, nodes, col, last)
  local body, body_hl = canvas:render()
  for i, l in ipairs(body) do
    body[i] = l:gsub("⠀+$", "")
  end
  return { lines = body, hl = body_hl }
end

return M
