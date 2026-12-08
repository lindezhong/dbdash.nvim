-- A treemap: a tree's nodes as rectangles as large as their values, each node's children
-- laid out inside it (ECharts and Plotly treemap):
--   ███████████████ █████████ ██████
--   █Engineering 42 █Sales 31 █Ops 18
--   ███████████████ █████████ ██████
--   ███████████████ █████████ ██████
-- The tree (lib/tree): path_column, or id_column and parent_column, else group_column and
-- label_column (a group's rows inside it) or label_column alone; value_column. A node
-- deeper than max_depth is drawn whole. chart { --tiling } lays children out (d3's):
-- squarify (default: near square; a cell counts as one column wide and two tall), binary,
-- slice (one under the other), dice (side by side), slice-dice (by depth, in turns).
-- A rectangle keeps a blank column and line from the next; its name and value are written
-- on its first line when they fit (series > value: text-align, text-overflow, display); a
-- branch's name on a line over its children (group-label { display: block }). Each node
-- of the first level is a series: series:nth-child(N) { color }, else the palette; chart {
-- --color-scale, --color-scheme } colors each by its value instead. min_visible: smaller
-- nodes are left blank (ECharts visibleMin).
local N = require("dbdash.render.charts.lib.numbers")
local C = require("dbdash.render.charts.lib.common")
local S = require("dbdash.render.charts.lib.states")
local T = require("dbdash.render.charts.lib.tree")
local nn = require("dbdash.util.null").nn

local M = { name = "squarified" }

---The tree of the rows (lib/tree), its children in show.sort's order (the largest first).
---@return dbdash.render.charts.tree.Node
function M.tree(rs, show)
  local paths
  if not nn(show.path_column) and not nn(show.id_column) then
    local li = C.col(rs, nn(show.label_column), "label_column")
    local vi = C.col(rs, nn(show.value_column), "value_column")
    local gi = nn(show.group_column) and C.col(rs, show.group_column, "group_column")
    paths = {}
    for _, row in ipairs(rs.rows) do
      local v = C.num(row[vi])
      if v and v > 0 then
        local steps = gi and { C.text(row[gi]), C.text(row[li]) } or { C.text(row[li]) }
        paths[#paths + 1] = { steps = steps, value = v }
      end
    end
  end
  local root = T.build(rs, show, "all", paths)
  T.order(root, show)
  return root
end

---The worst aspect ratio of a row of `areas` laid along a side of length `w`.
local function worst(areas, w)
  local sum, lo, hi = 0, math.huge, 0
  for _, a in ipairs(areas) do
    sum, lo, hi = sum + a, math.min(lo, a), math.max(hi, a)
  end
  if sum == 0 then
    return math.huge
  end
  return math.max(w * w * hi / (sum * sum), (sum * sum) / (w * w * lo))
end

---Squarified layout of `values` (largest first) in the rectangle x, y, w, h (any units):
---the rectangle of each value, { x, y, w, h }.
---@return { x: number, y: number, w: number, h: number }[]
function M.layout(values, x, y, w, h)
  local total = 0
  for _, v in ipairs(values) do
    total = total + v
  end
  local out = {}
  if total <= 0 then
    return out
  end
  local scale = w * h / total
  local i = 1
  while i <= #values do
    local side = math.min(w, h)
    local row, areas = { i }, { values[i] * scale }
    local k = i + 1
    while k <= #values do
      local next_areas = vim.list_extend(vim.deepcopy(areas), { values[k] * scale })
      if worst(next_areas, side) > worst(areas, side) then
        break
      end
      areas = next_areas
      row[#row + 1] = k
      k = k + 1
    end
    local sum = 0
    for _, a in ipairs(areas) do
      sum = sum + a
    end
    local thick = sum / side -- the row's thickness across the shorter side
    local at = 0
    for n, idx in ipairs(row) do
      local len = areas[n] / thick
      if w >= h then -- a column on the left
        out[idx] = { x = x, y = y + at, w = thick, h = len }
      else -- a row on top
        out[idx] = { x = x + at, y = y, w = len, h = thick }
      end
      at = at + len
    end
    if w >= h then
      x, w = x + thick, w - thick
    else
      y, h = y + thick, h - thick
    end
    i = k
  end
  return out
end

---`values` side by side (dice: along x) or one under the other (slice: along y).
local function strips(values, x, y, w, h, along_x)
  local total = 0
  for _, v in ipairs(values) do
    total = total + v
  end
  local out, at = {}, 0
  for i, v in ipairs(values) do
    local share = total > 0 and v / total or 0
    if along_x then
      out[i] = { x = x + at * w, y = y, w = share * w, h = h }
    else
      out[i] = { x = x, y = y + at * h, w = w, h = share * h }
    end
    at = at + share
  end
  return out
end

---Binary layout (d3 treemapBinary): the values split in two halves of about equal sums,
---across the longer side, recursively.
local function binary(values, x, y, w, h, out, from, to)
  out, from, to = out or {}, from or 1, to or #values
  if from > to then
    return out
  end
  if from == to then
    out[from] = { x = x, y = y, w = w, h = h }
    return out
  end
  local total = 0
  for i = from, to do
    total = total + values[i]
  end
  local half, acc, mid = total / 2, 0, from
  for i = from, to - 1 do
    acc = acc + values[i]
    mid = i
    if acc >= half then
      break
    end
  end
  local left = 0
  for i = from, mid do
    left = left + values[i]
  end
  local share = total > 0 and left / total or 0.5
  if w >= h then
    binary(values, x, y, w * share, h, out, from, mid)
    binary(values, x + w * share, y, w * (1 - share), h, out, mid + 1, to)
  else
    binary(values, x, y, w, h * share, out, from, mid)
    binary(values, x, y + h * share, w, h * (1 - share), out, mid + 1, to)
  end
  return out
end

---The rectangles of `values` by chart { --tiling } at `depth`.
function M.tile(tiling, values, x, y, w, h, depth)
  if tiling == "slice" then
    return strips(values, x, y, w, h, false)
  elseif tiling == "dice" then
    return strips(values, x, y, w, h, true)
  elseif tiling == "slice-dice" then -- d3: slice at even depths, dice at odd ones
    return strips(values, x, y, w, h, depth % 2 == 1)
  elseif tiling == "binary" then
    return binary(values, x, y, w, h)
  end
  return M.layout(values, x, y, w, h)
end

---Cell bounds of a rectangle in layout units (a cell: 1 wide, 2 tall): columns c0..c1, lines
---r0..r1, a blank column and line kept from the next one when there is room (not at the
---chart's edge, `cols` x `rows`).
local function cells(r, cols, rows)
  local c0, c1 = math.floor(r.x + 0.5), math.floor(r.x + r.w + 0.5) - 1
  local r0, r1 = math.floor(r.y / 2 + 0.5), math.floor((r.y + r.h) / 2 + 0.5) - 1
  if c1 - c0 >= 1 and c1 < cols - 1 then
    c1 = c1 - 1
  end
  if r1 - r0 >= 1 and r1 < rows - 1 then
    r1 = r1 - 1
  end
  return c0, c1, r0, r1
end

---The boxes to draw: { node, rect, series (its first level's index), header } of every
---node shown, a branch's children inside it (under its header line, group-label).
local function boxes(root, show, ctx, cols, rows)
  local tiling = ctx.css:get()["--tiling"] or "squarify"
  local depth_max = tonumber(nn(show.max_depth))
  local headers = ctx.css:get("group-label").display ~= "none"
  local out = {}
  local function place(n, rect, series)
    local kids = #n.children > 0 and (not depth_max or n.depth < depth_max)
    if n.depth > 0 then
      local header = kids and headers and rect.h >= 4 -- room for a line and children
      out[#out + 1] = { node = n, rect = rect, series = series, header = header, branch = kids }
      if header then
        rect = { x = rect.x, y = rect.y + 2, w = rect.w, h = rect.h - 2 }
      end
    end
    if not kids then
      return
    end
    local values = vim.tbl_map(function(c)
      return c.value
    end, n.children)
    for k, r in pairs(M.tile(tiling, values, rect.x, rect.y, rect.w, rect.h, n.depth)) do
      place(n.children[k], r, series or k)
    end
  end
  place(root, { x = 0, y = 0, w = cols, h = rows * 2 })
  return out
end

---Each box's color: its first level's series color, else (chart { --color-scale,
-----color-scheme, --color-steps }) its value's along the scale (lib/colorscale).
local function colors(ctx, show, root, list)
  local chart = ctx.css:get()
  if chart["--color-scale"] or chart["--color-scheme"] or chart["--color-steps"] then
    local lo, hi
    for _, b in ipairs(list) do
      lo, hi =
        math.min(lo or b.node.value, b.node.value), math.max(hi or b.node.value, b.node.value)
    end
    local scale = require("dbdash.render.charts.lib.colorscale").colors(
      show,
      { lo = lo or 0, hi = hi or 0 },
      ctx
    )
    return function(b)
      return ctx.color(scale.color(b.node.value))
    end
  end
  return function(b)
    return C.color(ctx, show, b.series, nil, root.children[b.series].name)
  end
end

function M.render(rs, show, ctx)
  local root = M.tree(rs, show)
  if root.value <= 0 then
    local msg = "(no positive values)"
    return {
      lines = { msg },
      hl = { { row = 0, col_s = 0, col_e = #msg, group = ctx.css:hl("note") } },
    }
  end
  local groups = nil -- the first level, when it has children: the legend
  for _, c in ipairs(root.children) do
    if #c.children > 0 then
      groups = vim.tbl_map(function(n)
        return n.name
      end, root.children)
      break
    end
  end
  local cols = math.max(4, ctx.width)
  local legend_pos = groups and C.legend_position(ctx, #groups) or "none"
  local rows =
    math.max(2, math.min(ctx.plot_height or 12, ctx.height - (legend_pos ~= "none" and 1 or 0)))
  local list = boxes(root, show, ctx, cols, rows)
  local color = colors(ctx, show, root, list)
  local g = require("dbdash.render.charts.lib.grid").new(rows, cols)
  local texts, hits = {}, {}
  local f, min = N.spec(show), tonumber(nn(show.min_visible))
  local _, hg = C.item_part(ctx, "series", 1, "group-label", ctx.css:hl("group-label"))
  for _, b in ipairs(list) do
    local group = color(b)
    local c0, c1, r0, r1 = cells(b.rect, cols, rows)
    local visible = not min or b.node.value >= min
    if visible and not b.branch then
      for r = r0, r1 do
        for c = c0, c1 do
          g:put(r, c, "█", group)
        end
      end
      if r1 >= r0 and c1 >= c0 then -- its region: the box; drilling goes a level down
        local h = T.hit(ctx, show, b.node, r0, c0, c1 - c0 + 1)
        local top = b.node
        while top.parent and top.parent.parent do
          top = top.parent
        end
        h.row_e, h.datum.drill = r1, T.path_text(top)
        hits[#hits + 1] = h
      end
      local value = N.text(b.node.value, f)
      texts[#texts + 1] = S.value_of(ctx, b.series, b.node.name .. " " .. value, c0, c1, group, r0)
        or S.value_of(ctx, b.series, b.node.name, c0, c1, group, r0)
    elseif visible and b.header then -- the branch's name on its first line
      local text = require("dbdash.util.width").truncate(
        b.node.name .. " " .. N.text(b.node.value, f),
        c1 - c0 + 1
      )
      g:text(r0, c0, text, hg)
      hits[#hits + 1] = T.hit(ctx, show, b.node, r0, c0, c1 - c0 + 1)
    end
  end
  S.write(g, texts)
  local out = g:output()
  out.hits = hits
  if legend_pos ~= "none" then
    local line, spans = "", {}
    for i, name in ipairs(groups or {}) do
      if i > 1 then
        line = line .. "  "
      end
      local s = #line
      line = line .. "■"
      spans[#spans + 1] = { s, #line, C.color(ctx, show, i, nil, name) }
      s = #line
      line = line .. " " .. name
      spans[#spans + 1] = { s + 1, #line, C.item_hl(ctx, "legend", i, "legend") }
    end
    out.lines[#out.lines + 1] = line
    for _, sp in ipairs(spans) do
      out.hl[#out.hl + 1] = { row = #out.lines - 1, col_s = sp[1], col_e = sp[2], group = sp[3] }
    end
  end
  return out
end

return M
