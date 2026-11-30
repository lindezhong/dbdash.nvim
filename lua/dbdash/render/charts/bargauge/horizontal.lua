-- Bar gauges, one row each: the label, the bar from min to max, the value after it (a
-- Grafana bar gauge, horizontal):
--   North  █████████████████████▌░░░░░░░░░  72 %
--   South  █████████░░░░░░░░░░░░░░░░░░░░░░  31 %
-- chart { --mode }: basic (the bar in its threshold's color), gradient (each part in the
-- color of the step it is in), lcd (lit cells). chart { --name-placement: left | top |
-- hidden, --value-mode: color | text | hidden } (Grafana namePlacement, valueMode).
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
  local at, name_group, value_group = B.placement(ctx)
  local lw, vw, texts = 0, 0, {}
  for i, it in ipairs(items) do
    if name_group(i) and at == "left" then
      lw = math.max(lw, W.width(it.label))
    end
    texts[i] = value_group(i) and B.text(it.value, show) or ""
    vw = math.max(vw, W.width(texts[i]))
  end
  lw = math.min(lw, math.max(4, math.floor(ctx.width / 3)))
  local room = math.max(1, ctx.width - (lw > 0 and lw + 2 or 0) - (vw > 0 and vw + 2 or 0))
  for i, it in ipairs(items) do
    if at == "top" and name_group(i) then -- the name on its own line over the bar
      local label = W.truncate(it.label, ctx.width)
      out:add(label, { { 0, #label, name_group(i) } })
    end
    local line, spans = "", { { 0, 0 } }
    if lw > 0 then
      local label = name_group(i) and W.truncate(it.label, lw) or ""
      line = label .. string.rep(" ", lw - W.width(label) + 2)
      spans = { { 0, #label, name_group(i) } }
    end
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
    if vw > 0 then
      line = line .. string.rep(" ", 2 + vw - W.width(texts[i]))
      local s = #line
      line = line .. texts[i]
      spans[#spans + 1] = { s, #line, value_group(i) }
    end
    out:add(
      line,
      vim.tbl_filter(function(sp)
        return sp[3] ~= nil and sp[2] > sp[1]
      end, spans)
    )
  end
  return out
end

return M
