-- A funnel: a stage per row, its bar as wide as its share of the widest (chart { --align }:
-- center, the default, left or right; --gap: blank lines between the stages), the label
-- on the left, the value and its percentage on the right (ECharts funnel):
--     Visits   ██████████████████████████  1,000  100%
--    Signups       ██████████████████        640   64%
--     Trials          ████████████           410   41%
--     Orders            ██████               180   18%
-- Each stage is a series (series:nth-child(N) { color }, else the palette's); its label,
-- value and percent are its parts.
local C = require("dbdash.render.charts.lib.common")
local F = require("dbdash.render.charts.funnel.common")
local W = require("dbdash.util.width")

local M = { name = "horizontal" }

function M.render(rs, show, ctx)
  local out = { lines = {}, hl = {} }
  local stages = F.stages(rs, show)
  if #stages == 0 then
    local msg = "(no numeric values)"
    out.lines[1] = msg
    out.hl[1] = { row = 0, col_s = 0, col_e = #msg, group = ctx.css:hl("note") }
    return out
  end
  local texts, widest = F.texts(stages, show, math.max(6, math.floor(ctx.width / 4)))
  local lw, vw, pw = 0, 0, 0
  for _, t in ipairs(texts) do
    lw, vw = math.max(lw, W.width(t.label)), math.max(vw, W.width(t.value))
    pw = math.max(pw, W.width(t.percent))
  end
  local chart = ctx.css:get()
  local align, gap = chart["--align"] or "center", math.max(0, tonumber(chart["--gap"]) or 0)
  local room = math.max(1, ctx.width - lw - vw - pw - 6)
  for i, st in ipairs(stages) do
    if i > 1 then
      for _ = 1, gap do
        out.lines[#out.lines + 1] = ""
      end
    end
    local t = texts[i]
    local len = widest > 0 and math.max(1, math.floor(st.value / widest * room + 0.5)) or 1
    local pad = align == "left" and 0
      or align == "right" and room - len
      or math.floor((room - len) / 2)
    local spans = {}
    local line = string.rep(" ", lw - W.width(t.label)) .. t.label
    spans[#spans + 1] = { #line - #t.label, #line, F.part(ctx, i, "label") }
    line = line .. "  " .. string.rep(" ", pad)
    local s = #line
    line = line .. string.rep("█", len)
    spans[#spans + 1] = { s, #line, C.color(ctx, show, i, nil, st.label) }
    line = line .. string.rep(" ", room - pad - len + 2 + vw - W.width(t.value))
    s = #line
    line = line .. t.value
    spans[#spans + 1] = { s, #line, F.part(ctx, i, "value") }
    line = line .. string.rep(" ", 2 + pw - W.width(t.percent))
    s = #line
    line = line .. t.percent
    spans[#spans + 1] = { s, #line, F.part(ctx, i, "percent") }
    out.lines[#out.lines + 1] = line
    for _, sp in ipairs(spans) do
      out.hl[#out.hl + 1] = { row = #out.lines - 1, col_s = sp[1], col_e = sp[2], group = sp[3] }
    end
  end
  return out
end

return M
