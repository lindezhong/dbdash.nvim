-- A funnel: a stage per row, its bar as wide as its share of the widest (chart { --align }:
-- center, the default, left or right; --gap: blank lines between the stages), the label
-- on the left, the value and its percentage on the right (ECharts funnel):
--     Visits   ██████████████████████████  1,000  100%
--    Signups       ██████████████████        640   64%
--     Trials          ████████████           410   41%
--     Orders            ██████               180   18%
-- Each stage is a series (series:nth-child(N) { color }, else the palette's); its label,
-- value and percent are its parts. show.min / max and chart { --min-size, --max-size }
-- map the values onto the bars' widths; connector { display: block } fills the --gap
-- lines between stages, from one bar's ends to the next's (Plotly connector).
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
  local shown, ch, cg = F.connector(ctx)
  local prev -- the bar before: { pad, len }
  for i, st in ipairs(stages) do
    local t = texts[i]
    local len = math.max(1, math.floor(F.size(ctx, show, st.value, widest) * room + 0.5))
    local pad = align == "left" and 0
      or align == "right" and room - len
      or math.floor((room - len) / 2)
    if i > 1 then
      for k = 1, gap do
        local line = ""
        if shown then -- the band from the bar before to this one, k / (gap + 1) of the way
          local f = k / (gap + 1)
          local a = math.floor(prev[1] + (pad - prev[1]) * f + 0.5)
          local b = math.floor(prev[1] + prev[2] + (pad + len - prev[1] - prev[2]) * f + 0.5)
          local s = lw + 2 + a
          line = (" "):rep(s) .. ch:rep(math.max(1, b - a))
          out.hl[#out.hl + 1] = { row = #out.lines, col_s = s, col_e = #line, group = cg }
        end
        out.lines[#out.lines + 1] = line
      end
    end
    prev = { pad, len }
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
