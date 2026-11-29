-- Bullet graphs, one row each (Stephen Few): the label, the bands of show.ranges (░ ▒ ▓,
-- range:nth-child(N) colors them), the value as a bar over them, the target as ┃, the
-- value's text after:
--   Revenue  ████████████████▓▓▓┃▓▓▒▒▒▒▒░░░░░  270
--   Profit   ██████████▒▒▒▒▒▒▒▒▒▒▒▒┃▒▒░░░░░░   22.5 %
local B = require("dbdash.render.charts.bullet.common")
local W = require("dbdash.util.width")

local M = { name = "horizontal" }

function M.render(rs, show, ctx)
  local out = { lines = {}, hl = {} }
  local items = B.items(rs, show)
  if #items == 0 then
    local msg = "(no numeric values)"
    out.lines[1] = msg
    out.hl[1] = { row = 0, col_s = 0, col_e = #msg, group = ctx.css:hl("note") }
    return out
  end
  local lo, hi = B.range(show, items)
  local lw, vw, texts = 0, 0, {}
  for i, it in ipairs(items) do
    lw = math.max(lw, W.width(it.label))
    texts[i] = B.text(it.value, show)
    vw = math.max(vw, W.width(texts[i]))
  end
  lw = math.min(lw, math.max(4, math.floor(ctx.width / 3)))
  local room = math.max(1, ctx.width - lw - vw - 4)
  for i, it in ipairs(items) do
    local label = W.truncate(it.label, lw)
    local line = label .. string.rep(" ", lw - W.width(label) + 2)
    local spans = { { 0, #label, B.part(ctx, i, "label") } }
    for _, cell in ipairs(B.cells(ctx, show, i, it, room, lo, hi)) do
      local s, last = #line, spans[#spans]
      line = line .. cell[1]
      if cell[2] and last[2] == s and last[3] == cell[2] then
        last[2] = #line
      elseif cell[2] then
        spans[#spans + 1] = { s, #line, cell[2] }
      end
    end
    line = line .. string.rep(" ", 2 + vw - W.width(texts[i]))
    local s = #line
    line = line .. texts[i]
    spans[#spans + 1] = { s, #line, B.part(ctx, i, "value") }
    out.lines[i] = line
    for _, sp in ipairs(spans) do
      out.hl[#out.hl + 1] = { row = i - 1, col_s = sp[1], col_e = sp[2], group = sp[3] }
    end
  end
  return out
end

return M
