-- A flame graph's drawing, which flame (the root at the bottom) and icicle (at the top)
-- share: a line per depth, each frame as wide as its value, a blank column after it, its
-- name written in it when it fits; a name's frames in one color, or each frame by its own
-- value or its whole along a color scale (chart { --color-by: self | value }).
local N = require("dbdash.render.charts.lib.numbers")
local T = require("dbdash.render.charts.lib.tree")
local C = require("dbdash.render.charts.lib.common")
local S = require("dbdash.render.charts.lib.states")

local M = {}

---The color of a name: its frame element's (frame.<name>, frame[name=...]), else a palette
---color picked by the name (the same name, the same color).
local function color_of(ctx, show, name)
  local spec = C.series_spec(nil, name)
  spec.index = nil
  if ctx.css:get("frame", spec).color then
    return ctx.css:hl("frame", spec)
  end
  local h = 0
  for k = 1, #name do
    h = (h * 31 + name:byte(k)) % 2147483647
  end
  return C.color(ctx, show, h % 8 + 1, nil, nil)
end

---Each frame's color: its name's (chart { --color-by: name }, the default), else its own
---value's (self) or its whole's (value) along chart { --color-scale, --color-scheme }
---(lib/colorscale; Grafana's flame graph colors by value).
local function colors(ctx, show, nodes)
  local by = ctx.css:get()["--color-by"] or "name"
  if by == "name" then
    return function(n)
      return color_of(ctx, show, n.name)
    end
  end
  local lo, hi
  for _, n in ipairs(nodes) do
    if n.depth > 0 then
      lo, hi = math.min(lo or n[by], n[by]), math.max(hi or n[by], n[by])
    end
  end
  local scale =
    require("dbdash.render.charts.lib.colorscale").colors(show, { lo = lo or 0, hi = hi or 0 }, ctx)
  return function(n)
    return ctx.color(scale.color(n[by]))
  end
end

---The functions of the tree (lib/tree): a row per name, its frames' own values added
---(self) and their wholes (total; a frame inside one of its name counts once), the most
---self first (Grafana's flame graph table).
---@return { name: string, self: number, total: number }[]
function M.functions(root)
  local by, order = {}, {}
  local function walk(n, open)
    if n.depth > 0 then
      local e = by[n.name]
      if not e then
        e = { name = n.name, self = 0, total = 0 }
        by[n.name], order[#order + 1] = e, e
      end
      e.self = e.self + n.self
      if not open[n.name] then
        e.total = e.total + n.value
      end
    end
    local inner = setmetatable({ [n.name] = n.depth > 0 or nil }, { __index = open })
    for _, c in ipairs(n.children) do
      walk(c, inner)
    end
  end
  walk(root, {})
  table.sort(order, function(a, b)
    if a.self ~= b.self then
      return a.self > b.self
    end
    return a.name < b.name
  end)
  return order
end

---@param up boolean the root at the bottom (a flame graph), else at the top (an icicle)
function M.render(rs, show, ctx, up)
  local root = T.build(rs, show, "all")
  if root.value <= 0 then
    local msg = "(no positive values)"
    return {
      lines = { msg },
      hl = { { row = 0, col_s = 0, col_e = #msg, group = ctx.css:hl("note") } },
    }
  end
  T.sort(root, function(a, b) -- the frames of a depth in name order, as folded stacks
    return a.name < b.name
  end)
  T.layout(root)
  local nodes, deepest = T.nodes(root)
  local cols = math.max(1, ctx.width)
  local max_depth = tonumber(require("dbdash.util.null").nn(show.max_depth))
  -- show.max_depth: the frames down to it (Grafana's flame graph levels)
  local rows =
    math.max(1, math.min(deepest + 1, ctx.height, max_depth and max_depth + 1 or math.huge))
  local g = require("dbdash.render.charts.lib.grid").new(rows, cols)
  local texts, f, hits = {}, N.spec(show), {}
  local color = colors(ctx, show, nodes)
  for _, n in ipairs(nodes) do
    if n.depth < rows then
      local c0 = math.floor(n.from * cols + 0.5)
      local c1 = math.floor(n.to * cols + 0.5) - 1
      if c1 - c0 >= 1 and c1 < cols - 1 then
        c1 = c1 - 1 -- a blank column before the next frame
      end
      if c1 >= c0 then
        local row = up and rows - 1 - n.depth or n.depth
        local group = color(n)
        for c = c0, c1 do
          g:put(row, c, "█", group)
        end
        hits[#hits + 1] = T.hit(ctx, show, n, row, c0, c1 - c0 + 1)
        local value = N.text(n.value, f)
        texts[#texts + 1] = S.value_of(ctx, 1, n.name .. " " .. value, c0, c1, group, row)
          or S.value_of(ctx, 1, n.name, c0, c1, group, row)
      end
    end
  end
  S.write(g, texts)
  local out = g:output()
  out.hits = hits
  return out
end

return M
