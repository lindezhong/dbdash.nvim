-- A funnel as one trapezoid narrowing down (Plotly funnelarea): each stage a band of it
-- whose area is its share of all the stages', the first on top; chart { --base-ratio } the
-- bottom's width, a share of the top's (Plotly baseratio; 0: a triangle), --aspect the
-- height against the width (aspectratio, a cell two units tall). Each stage's label, value
-- and percent (its parts) on its middle line when they fit (--text-position: inside; none
-- leaves them out; Plotly textinfo, textposition).
local C = require("dbdash.render.charts.lib.common")
local F = require("dbdash.render.charts.funnel.common")
local W = require("dbdash.util.width")

local M = { name = "triangle" }

---Where (0 at the top .. 1 at the bottom) the share `c` of the area ends, in a trapezoid
---whose width goes from 1 to `b`: A(t) = t - (1 - b) t^2 / 2, A(1) = (1 + b) / 2.
function M.depth(c, b)
  local a = c * (1 + b) / 2
  if math.abs(1 - b) < 1e-9 then
    return a
  end
  local k = 1 - b
  return (1 - math.sqrt(math.max(0, 1 - 2 * k * a))) / k
end

function M.render(rs, show, ctx)
  local stages = F.stages(rs, show)
  local total = 0
  for _, st in ipairs(stages) do
    total = total + st.value
  end
  if #stages == 0 or total <= 0 then
    local msg = "(no numeric values)"
    return {
      lines = { msg },
      hl = { { row = 0, col_s = 0, col_e = #msg, group = ctx.css:hl("note") } },
    }
  end
  local chart = ctx.css:get()
  local b = math.max(0, math.min(1, chart["--base-ratio"] or 0.3))
  local aspect = chart["--aspect"] or 1
  local rows = math.max(3, math.min(ctx.plot_height or 12, ctx.height))
  local cols = math.max(4, math.min(ctx.width, math.floor(rows * 2 / aspect + 0.5)))
  local ends, acc = {}, 0 -- each stage's bottom, 0..1 down
  for i, st in ipairs(stages) do
    acc = acc + st.value
    ends[i] = M.depth(acc / total, b)
  end
  local g = require("dbdash.render.charts.lib.grid").new(rows, cols)
  local mid = {} -- each stage's middle line
  for r = 0, rows - 1 do
    local t = (r + 0.5) / rows
    local i = #stages
    for k, e in ipairs(ends) do
      if t <= e then
        i = k
        break
      end
    end
    local w = math.max(1, math.floor((1 - (1 - b) * t) * cols + 0.5))
    local c0 = math.floor((cols - w) / 2)
    local group = C.color(ctx, show, i, nil, stages[i].label)
    for c = c0, c0 + w - 1 do
      g:put(r, c, "█", group)
    end
    mid[i] = mid[i] or {}
    table.insert(mid[i], { r = r, c0 = c0, w = w })
  end
  if chart["--text-position"] ~= "none" then
    local texts = F.texts(stages, show, cols)
    for i, t in ipairs(texts) do
      local lines = mid[i]
      local line = lines and lines[math.ceil(#lines / 2)]
      if line then
        local parts = {}
        for _, p in ipairs({ { t.label, "label" }, { t.value, "value" }, { t.percent, "percent" } }) do
          if C.item_style(ctx, "series", i, p[2], p[2]).display ~= "none" then
            parts[#parts + 1] = p
          end
        end
        local text = {}
        for _, p in ipairs(parts) do
          text[#text + 1] = p[1]
        end
        local s = table.concat(text, " ")
        if W.width(s) <= line.w then
          local at = line.c0 + math.floor((line.w - W.width(s)) / 2)
          g:text(line.r, at, s, F.part(ctx, i, "label")) -- the blanks between them too
          for _, p in ipairs(parts) do
            g:text(line.r, at, p[1], F.part(ctx, i, p[2]))
            at = at + W.width(p[1]) + 1
          end
        end
      end
    end
  end
  local o = g:output()
  for i, l in ipairs(o.lines) do
    o.lines[i] = l:gsub(" +$", "")
  end
  return o
end

return M
