-- A sankey diagram on a pixel canvas (braille by default): the nodes in columns (chart {
-- --node-align }: justify, the default, left or right; ECharts nodeAlign), each a bar
-- as tall as its flow, and between them bands as wide as the links' values, curving from a
-- node's right side to the next one's left, in the source's color and lighter (every other
-- pixel); the names beside the nodes.
--   visits ███⣀⣀⣀⣀⣀⣀⣀      ██ signup ⣀⣀⣀⣀⣀ ██ paid
--          ███⣿⣿⣿⣿⣿⣿⣿⣿⣶⣶⣶⣶⣶██ ⣿⣿⣿⣿⣿⣿⣿⣿⣿⣿⠿██
--          ███⠛⠛⠛⠿⣿⣿⣿⣿⣦⣤⣀  ██ trial
--          ███     ⠉⠛⠿⣿⣿⣿⣶██ bounce
-- The layout is along the flow (left to right; vertical: top down) and across it, the same
-- for both renderers (M.draw).
local C = require("dbdash.render.charts.lib.common")
local L = require("dbdash.render.charts.lib.links")
local W = require("dbdash.util.width")
local N = require("dbdash.render.charts.lib.numbers")

local M = { name = "canvas" }

---Each node's longest path (in links) from a node without links `dir` ("ins": from a
---source; "outs": to a sink), and the longest of all (a cycle is an error).
local function longest(nodes, dir)
  local len, state = {}, {}
  local other = dir == "ins" and "source" or "target"
  local function visit(n, path)
    if state[n] == "done" then
      return len[n]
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
    for _, l in ipairs(n[dir]) do
      c = math.max(c, visit(l[other], path) + 1)
    end
    path[#path] = nil
    state[n], len[n] = "done", c
    return c
  end
  local most = 0
  for _, n in ipairs(nodes) do
    most = math.max(most, visit(n, {}))
  end
  return len, most
end

---Each node's column (chart { --node-align }): left, its longest path from a source; right, the
---last but its longest path to a sink; justify, left's but a node without links out in
---the last column (d3-sankey sankeyJustify).
---@return table<table, integer> col, integer last
function M.columns(nodes, align)
  local depth, last = longest(nodes, "ins")
  local col = {}
  if align == "right" then
    local height = longest(nodes, "outs")
    for _, n in ipairs(nodes) do
      col[n] = last - height[n]
    end
  else
    for _, n in ipairs(nodes) do
      col[n] = (align == "justify" and #n.outs == 0) and last or depth[n]
    end
  end
  return col, last
end

---Smoothstep from a to b at t (0..1): a band's curve.
local function ease(a, b, t)
  local s = t * t * (3 - 2 * t)
  return a + (b - a) * s
end

---The nodes' places, in pixels along the flow (n.a, from its start, on a cell's edge,
---`unit` pixels; `thick` its length) and across it (n.lo..n.hi, from the start edge), the
---fullest column filling 85% of `across` with `gap` pixels between a column's nodes; and
---the scale (pixels per value).
local function place(ctx, show, nodes, col, last, along, across, thick, gap, unit)
  local by_col, total = {}, {}
  for _, n in ipairs(nodes) do
    n.size = math.max(n.into, n.out)
    by_col[col[n]] = by_col[col[n]] or {}
    table.insert(by_col[col[n]], n)
    total[col[n]] = (total[col[n]] or 0) + n.size
  end
  local scale = math.huge
  for c = 0, last do
    local room = across * 0.85 - gap * math.max(0, #(by_col[c] or {}) - 1)
    scale = math.min(scale, math.max(1, room) / math.max(total[c] or 1, 1e-9))
  end
  for c = 0, last do
    local at = 0
    for _, n in ipairs(by_col[c] or {}) do
      local a = last > 0 and c / last * (along - thick) or 0
      n.a = math.floor(a / unit + 0.5) * unit
      n.lo, n.hi = at, at + n.size * scale
      n.group = C.color(ctx, show, n.index, nil, n.name)
      n.out_at, n.in_at = n.lo, n.lo -- where the next link leaves / arrives
      at = n.hi + gap
    end
  end
  return scale
end

---Draw nodes and links laid out along and across the flow; `put(a, x, group)` sets a
---pixel, `cell(a, x)` the row and column of one. The links' bands every other pixel (a
---checker; chart { --link-color: target } in its target's color), their values at their
---middles (link-value), then the nodes over them.
local function draw(ctx, show, nodes, links, scale, thick, put, cell, text)
  local by_target = ctx.css:get()["--link-color"] == "target"
  local vst, vg = ctx.css:get("link-value"), ctx.css:hl("link-value")
  local values = {}
  for _, l in ipairs(links) do
    local s, t = l.source, l.target
    local h = l.value * scale
    local x0, x1 = s.out_at, t.in_at
    s.out_at, t.in_at = x0 + h, x1 + h
    local a0, a1 = s.a + thick, t.a
    local group = by_target and t.group or s.group
    for a = a0, a1 - 1 do
      local lo = ease(x0, x1, a1 > a0 and (a - a0) / (a1 - a0) or 0)
      for x = math.floor(lo + 0.5), math.floor(lo + h - 0.5) do
        if (a + x) % 2 == 0 then
          put(a, x, group)
        end
      end
    end
    if vst.display ~= "none" then
      local row, c = cell((a0 + a1) / 2, ease(x0, x1, 0.5) + h / 2)
      values[#values + 1] = { row = row, col = c, text = N.text(l.value, N.spec(show)) }
    end
  end
  for _, v in ipairs(values) do
    text(v.row, v.col - math.floor(W.width(v.text) / 2), v.text, vg)
  end
  for _, n in ipairs(nodes) do
    for a = n.a, n.a + thick - 1 do
      for x = math.floor(n.lo + 0.5), math.floor(n.hi - 0.5) do
        put(a, x, n.group)
      end
    end
  end
end

---The diagram of the rows: `vertical` top down, else left to right.
function M.draw(rs, show, ctx, vertical)
  local nodes, links = L.build(rs, show)
  if #links == 0 then
    local msg = "(no links with a positive value)"
    return {
      lines = { msg },
      hl = { { row = 0, col_s = 0, col_e = #msg, group = ctx.css:hl("note") } },
    }
  end
  local col, last = M.columns(nodes, ctx.css:get()["--node-align"] or "justify")
  local cols = math.max(8, ctx.width)
  local rows = math.max(3, math.min(ctx.plot_height or 12, ctx.height))
  local canvas = ctx.canvas(cols, rows, { 0, cols * 2 }, { 0, rows * 4 })
  local wpx, hpx = canvas:width_px(), canvas:height_px()
  local along, across = wpx, hpx
  local thick, gap = canvas.px_x * 2, canvas.px_y * 2 -- a node two columns; two lines apart
  local put = function(a, x, g)
    canvas:pixel(a, hpx - 1 - x, g)
  end
  local cell = function(a, x)
    return math.floor(x / canvas.px_y), math.floor(a / canvas.px_x)
  end
  if vertical then -- the flow down, across from the left
    along, across = hpx, wpx
    thick, gap = canvas.px_y, canvas.px_x * 4 -- a node a line; four columns apart
    put = function(a, x, g)
      canvas:pixel(x, hpx - 1 - a, g)
    end
    cell = function(a, x)
      return math.floor(a / canvas.px_y), math.floor(x / canvas.px_x)
    end
  end
  local unit = vertical and canvas.px_y or canvas.px_x
  local scale = place(ctx, show, nodes, col, last, along, across, thick, gap, unit)
  local function text(row, c, s, g)
    c = math.max(0, math.min(cols - W.width(s), c))
    canvas:text(math.max(0, math.min(rows - 1, row)), c, s, g)
  end
  draw(ctx, show, nodes, links, scale, thick, put, cell, text)
  -- the names: right of a node on its middle line (the last column's left of it); vertical:
  -- on it, centered
  local lg = ctx.css:hl("label")
  for _, n in ipairs(nodes) do
    local row, c = cell(n.a, (n.lo + n.hi) / 2)
    if vertical then
      local name = W.truncate(n.name, math.max(4, math.floor((n.hi - n.lo) / canvas.px_x) + 4))
      text(row, c - math.floor(W.width(name) / 2), name, lg)
    else
      local name = W.truncate(n.name, math.max(4, math.floor(cols / (last + 2))))
      text(row, col[n] == last and c - W.width(name) - 1 or c + 3, name, lg)
    end
  end
  local body, body_hl = canvas:render()
  for i, l in ipairs(body) do
    body[i] = l:gsub("⠀+$", "")
  end
  return { lines = body, hl = body_hl }
end

function M.render(rs, show, ctx)
  return M.draw(rs, show, ctx, false)
end

return M
