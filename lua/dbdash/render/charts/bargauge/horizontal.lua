-- Bar gauges, one row each: the label, the bar from min to max, the value after it (a
-- Grafana bar gauge, horizontal):
--   North  █████████████████████▌░░░░░░░░░  72 %
--   South  █████████░░░░░░░░░░░░░░░░░░░░░░  31 %
-- chart { --mode }: basic (the bar in its threshold's color), gradient (each part in the
-- color of the step it is in), lcd (lit cells).
local W = require("dbdash.util.width")
local B = require("dbdash.render.charts.bargauge.common")
local G = require("dbdash.render.charts.gauge.common")

local M = { name = "horizontal" }

function M.render(rs, show, ctx)
  local out = G.out()
  local items = B.items(rs, show)
  if #items == 0 then
    local msg = "(no numeric values)"
    out:add(msg, { { 0, #msg, ctx.css:hl("note") } })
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
    local spans = { { 0, #label, select(2, G.part(ctx, "label", i)) } }
    local len = G.fraction(it.value, lo, hi) * room
    for _, cell in ipairs(B.cells(ctx, show, i, len, room, lo, hi)) do
      local s, last = #line, spans[#spans]
      line = line .. cell[1]
      if last[2] == s and last[3] == cell[2] then
        last[2] = #line -- one span for the cells of a color
      else
        spans[#spans + 1] = { s, #line, cell[2] }
      end
    end
    line = line .. string.rep(" ", 2 + vw - W.width(texts[i]))
    local s = #line
    line = line .. texts[i]
    spans[#spans + 1] = { s, #line, select(2, G.part(ctx, "value", i)) }
    out:add(line, spans)
  end
  return out
end

return M
