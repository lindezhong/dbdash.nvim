-- A funnel turned on its side (ECharts funnel, orient: horizontal): a column per stage
-- from left to right, as tall as its share of the tallest (chart { --align }: center, the
-- default, top or bottom; --gap: blank columns between the stages), its value and
-- percentage over it, its label under it (show.min / max, --min-size, --max-size and
-- connector as the horizontal one's: the band fills the gap columns):
--   1,000   640   410   180
--    100%   64%   41%   18%
--    ████
--    ████  ████
--    ████  ████  ████
--    ████  ████  ████  ████
--    ████  ████  ████
--    ████  ████
--    ████
--   Visits Signu… Trials Orders
local C = require("dbdash.render.charts.lib.common")
local F = require("dbdash.render.charts.funnel.common")
local W = require("dbdash.util.width")

local M = { name = "vertical" }

function M.render(rs, show, ctx)
  local out = { lines = {}, hl = {} }
  local stages = F.stages(rs, show)
  if #stages == 0 then
    local msg = "(no numeric values)"
    out.lines[1] = msg
    out.hl[1] = { row = 0, col_s = 0, col_e = #msg, group = ctx.css:hl("note") }
    return out
  end
  local chart = ctx.css:get()
  local align, gap = chart["--align"] or "center", math.max(1, tonumber(chart["--gap"]) or 1)
  local slot = math.max(3, math.floor((ctx.width + gap) / #stages) - gap)
  local texts, widest = F.texts(stages, show, slot)
  local rows = math.max(3, math.min(ctx.plot_height or 9, ctx.height - 3))
  local g = require("dbdash.render.charts.lib.grid").new(rows + 3, #stages * (slot + gap))
  local bw = math.max(1, slot - 1)
  local shown, band, cg = F.connector(ctx)
  local prev -- the column before: { right edge, top, bottom }
  for i, st in ipairs(stages) do
    local c0 = (i - 1) * (slot + gap)
    local function centered(text)
      return c0 + math.max(0, math.floor((slot - W.width(text)) / 2))
    end
    g:text(0, centered(texts[i].value), texts[i].value, F.part(ctx, i, "value"))
    g:text(1, centered(texts[i].percent), texts[i].percent, F.part(ctx, i, "percent"))
    local h = math.max(1, math.floor(F.size(ctx, show, st.value, widest) * rows + 0.5))
    local top = align == "top" and 0 or align == "bottom" and rows - h or math.floor((rows - h) / 2)
    if prev and shown then -- the band from the column before to this one
      local span = c0 - prev[1]
      for x = prev[1], c0 - 1 do
        local f = (x - prev[1] + 1) / (span + 1)
        local a = math.floor(prev[2] + (top - prev[2]) * f + 0.5)
        local b = math.floor(prev[3] + (top + h - 1 - prev[3]) * f + 0.5)
        for r = a, b do
          g:put(2 + r, x, band, cg)
        end
      end
    end
    prev = { c0 + bw, top, top + h - 1 }
    local group = C.color(ctx, show, i, nil, st.label)
    for r = top, top + h - 1 do
      for x = c0, c0 + bw - 1 do
        g:put(2 + r, x, "█", group)
      end
    end
    local label = W.truncate(texts[i].label, slot)
    local k = 0
    for ch in W.chars(label) do
      g:put(rows + 2, centered(label) + k, ch, F.part(ctx, i, "label"))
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
