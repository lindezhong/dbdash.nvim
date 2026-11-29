-- A treemap: the rows as rectangles as large as their values, laid out by the squarified
-- algorithm (Bruls, Huizing, van Wijk) so they stay near square (a cell counts as one
-- column wide and two tall); with group_column, the groups first, their rows inside:
--   ███████████████ █████████ ██████
--   █Engineering 42 █Sales 31 █Ops 18
--   ███████████████ █████████ ██████
--   ███████████████ █████████ ██████
-- A rectangle keeps a blank column and line from the next; its name and value are written
-- on its first line when they fit (series > value: text-align, text-overflow, display).
-- Each group (else each row) is a series: series:nth-child(N) { color }, else the palette.
local C = require("dbdash.render.charts.lib.common")
local S = require("dbdash.render.charts.lib.states")
local fmt = require("dbdash.render.format")
local nn = require("dbdash.util.null").nn

local M = { name = "squarified" }

---@class dbdash.render.charts.treemap.Item
---@field label string
---@field value number
---@field group string?

---The rows with a positive value (label_column, value_column, group_column), the largest
---first, and the groups in order of their totals (nil without group_column).
---@return dbdash.render.charts.treemap.Item[] items, string[]? groups
function M.items(rs, show)
  local li = C.col(rs, nn(show.label_column), "label_column")
  local vi = C.col(rs, nn(show.value_column), "value_column")
  local gi = nn(show.group_column) and C.col(rs, show.group_column, "group_column")
  local items, totals, groups = {}, {}, nil
  for _, row in ipairs(rs.rows) do
    local v = C.num(row[vi])
    if v and v > 0 then
      local g = gi and C.text(row[gi]) or nil
      items[#items + 1] = { label = C.text(row[li]), value = v, group = g }
      if g then
        if not totals[g] then
          groups = groups or {}
          groups[#groups + 1] = g
        end
        totals[g] = (totals[g] or 0) + v
      end
    end
  end
  table.sort(items, function(a, b)
    return a.value > b.value
  end)
  if groups then
    table.sort(groups, function(a, b)
      return totals[a] > totals[b]
    end)
  end
  return items, groups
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

function M.render(rs, show, ctx)
  local items, groups = M.items(rs, show)
  if #items == 0 then
    local msg = "(no positive values)"
    return {
      lines = { msg },
      hl = { { row = 0, col_s = 0, col_e = #msg, group = ctx.css:hl("note") } },
    }
  end
  local cols = math.max(4, ctx.width)
  local legend_pos = groups and C.legend_position(ctx, #groups) or "none"
  local rows =
    math.max(2, math.min(ctx.plot_height or 12, ctx.height - (legend_pos ~= "none" and 1 or 0)))
  -- the rectangle of each item: the groups first, their items inside
  local rects, series_of = {}, {}
  if groups then
    local totals, members = {}, {}
    for _, g in ipairs(groups) do
      totals[#totals + 1], members[g] = 0, {}
    end
    local gindex = {}
    for k, g in ipairs(groups) do
      gindex[g] = k
    end
    for _, it in ipairs(items) do
      local k = gindex[it.group]
      totals[k] = totals[k] + it.value
      table.insert(members[it.group], it)
    end
    local grects = M.layout(totals, 0, 0, cols, rows * 2)
    for k, g in ipairs(groups) do
      local values = vim.tbl_map(function(it)
        return it.value
      end, members[g])
      local gr = grects[k]
      for n, r in pairs(M.layout(values, gr.x, gr.y, gr.w, gr.h)) do
        rects[#rects + 1] = { item = members[g][n], rect = r }
        series_of[#rects] = k
      end
    end
  else
    local values = vim.tbl_map(function(it)
      return it.value
    end, items)
    for n, r in pairs(M.layout(values, 0, 0, cols, rows * 2)) do
      rects[#rects + 1] = { item = items[n], rect = r }
      series_of[#rects] = n
    end
  end
  local g = require("dbdash.render.charts.lib.grid").new(rows, cols)
  local texts = {}
  local f = nn(show.format)
  for k, e in ipairs(rects) do
    local i = series_of[k]
    local name = groups and groups[i] or e.item.label
    local group = C.color(ctx, show, i, nil, name)
    local c0, c1, r0, r1 = cells(e.rect, cols, rows)
    for r = r0, r1 do
      for c = c0, c1 do
        g:put(r, c, "█", group)
      end
    end
    local value = f and fmt.python(e.item.value, f) or fmt.number(e.item.value)
    local text = S.value_of(ctx, i, e.item.label .. " " .. value, c0, c1, group, r0)
      or S.value_of(ctx, i, e.item.label, c0, c1, group, r0)
    texts[#texts + 1] = text
  end
  S.write(g, texts)
  local out = g:output()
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
