-- A flame graph's drawing, which flame (the root at the bottom) and icicle (at the top)
-- share: a line per depth, each frame as wide as its value, a blank column after it, its
-- name written in it when it fits; a name's frames in one color.
local T = require("dbdash.render.charts.lib.tree")
local C = require("dbdash.render.charts.lib.common")
local S = require("dbdash.render.charts.lib.states")
local fmt = require("dbdash.render.format")
local nn = require("dbdash.util.null").nn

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
  local rows = math.max(1, math.min(deepest + 1, ctx.height))
  local g = require("dbdash.render.charts.lib.grid").new(rows, cols)
  local texts, f = {}, nn(show.format)
  for _, n in ipairs(nodes) do
    if n.depth < rows then
      local c0 = math.floor(n.from * cols + 0.5)
      local c1 = math.floor(n.to * cols + 0.5) - 1
      if c1 - c0 >= 1 and c1 < cols - 1 then
        c1 = c1 - 1 -- a blank column before the next frame
      end
      if c1 >= c0 then
        local row = up and rows - 1 - n.depth or n.depth
        local group = color_of(ctx, show, n.name)
        for c = c0, c1 do
          g:put(row, c, "█", group)
        end
        local value = f and fmt.python(n.value, f) or fmt.number(n.value)
        texts[#texts + 1] = S.value_of(ctx, 1, n.name .. " " .. value, c0, c1, group, row)
          or S.value_of(ctx, 1, n.name, c0, c1, group, row)
      end
    end
  end
  S.write(g, texts)
  return g:output()
end

return M
