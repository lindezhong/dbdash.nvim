-- Bullet graphs side by side, one column each from min (the bottom) up: the bands, the
-- value as a bar, the target as ━, the value's text over it and the label under it.
local B = require("dbdash.render.charts.bullet.common")
local W = require("dbdash.util.width")

local M = { name = "vertical" }

function M.render(rs, show, ctx)
  local items = B.items(rs, show)
  if #items == 0 then
    local msg = "(no numeric values)"
    return {
      lines = { msg },
      hl = { { row = 0, col_s = 0, col_e = #msg, group = ctx.css:hl("note") } },
    }
  end
  local lo, hi = B.range(show, items)
  local slot = math.max(3, math.floor(ctx.width / #items))
  local bw = math.max(1, math.min(slot - 1, math.floor(slot * 0.6)))
  local rows = math.max(3, math.min(ctx.plot_height or 9, ctx.height - 2))
  local g = require("dbdash.render.charts.lib.grid").new(rows + 2, #items * slot)
  for i, it in ipairs(items) do
    local c0 = (i - 1) * slot
    local function centered(text)
      return c0 + math.max(0, math.floor((slot - W.width(text)) / 2))
    end
    local text = W.truncate(B.text(it.value, show), slot)
    g:text(0, centered(text), text, B.part(ctx, i, "value"))
    for r, cell in ipairs(B.cells(ctx, show, i, it, rows, lo, hi, "━")) do
      for x = c0 + math.floor((slot - bw) / 2), c0 + math.floor((slot - bw) / 2) + bw - 1 do
        g:put(rows + 1 - r, x, cell[1], cell[2])
      end
    end
    local label = W.truncate(it.label, slot - 1)
    local k = 0
    for ch in W.chars(label) do
      g:put(rows + 1, centered(label) + k, ch, B.part(ctx, i, "label"))
      k = k + 1
    end
  end
  local o = g:output()
  for i, l in ipairs(o.lines) do
    o.lines[i] = l:gsub(" +$", "")
  end
  return o
end

return M
