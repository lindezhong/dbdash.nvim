-- A funnel: a stage per row, its bar centered and as wide as its share of the widest, the
-- label on the left, the value and its percentage on the right (ECharts funnel):
--     Visits   ██████████████████████████  1,000  100%
--    Signups       ██████████████████        640   64%
--     Trials          ████████████           410   41%
--     Orders            ██████               180   18%
-- Each stage is a series (series:nth-child(N) { color }, else the palette's); its label,
-- value and percent are its parts.
local C = require("dbdash.render.charts.lib.common")
local W = require("dbdash.util.width")
local fmt = require("dbdash.render.format")
local nn = require("dbdash.util.null").nn

local M = { name = "centered" }

---The stages: { label, value } of label_column and value_column (numbers, others left out),
---by value from the largest (show.sort: desc, the default; asc; none keeps the rows'
---order).
---@return { label: string, value: number }[]
function M.stages(rs, show)
  local li = C.col(rs, nn(show.label_column), "label_column")
  local vi = C.col(rs, nn(show.value_column), "value_column")
  local out = {}
  for _, row in ipairs(rs.rows) do
    local v = C.num(row[vi])
    if v then
      out[#out + 1] = { label = C.text(row[li]), value = math.max(0, v) }
    end
  end
  local sort = nn(show.sort) or "desc"
  if sort == "asc" or sort == "desc" then
    table.sort(out, function(a, b)
      if sort == "asc" then
        return a.value < b.value
      end
      return a.value > b.value
    end)
  end
  return out
end

---The percentage of stage i: of the first stage (show.percent: first, the default) or of
---the one before it (previous).
function M.percent(stages, i, show)
  local base = (nn(show.percent) == "previous" and i > 1) and stages[i - 1].value or stages[1].value
  return base > 0 and stages[i].value / base or 0
end

---The group of part `tag` of the i-th stage.
local function part(ctx, i, tag)
  local _, g = C.item_part(ctx, "series", i, tag, ctx.css:hl(tag))
  return g
end

function M.render(rs, show, ctx)
  local out = { lines = {}, hl = {} }
  local stages = M.stages(rs, show)
  if #stages == 0 then
    local msg = "(no numeric values)"
    out.lines[1] = msg
    out.hl[1] = { row = 0, col_s = 0, col_e = #msg, group = ctx.css:hl("note") }
    return out
  end
  local widest = 0
  for _, st in ipairs(stages) do
    widest = math.max(widest, st.value)
  end
  local f = nn(show.format)
  local labels, values, percents, lw, vw, pw = {}, {}, {}, 0, 0, 0
  for i, st in ipairs(stages) do
    labels[i] = W.truncate(st.label, math.max(6, math.floor(ctx.width / 4)))
    values[i] = f and fmt.python(st.value, f) or fmt.number(st.value)
    percents[i] = ("%.0f%%"):format(M.percent(stages, i, show) * 100)
    lw, vw, pw =
      math.max(lw, W.width(labels[i])),
      math.max(vw, W.width(values[i])),
      math.max(pw, W.width(percents[i]))
  end
  local room = math.max(1, ctx.width - lw - vw - pw - 6)
  for i, st in ipairs(stages) do
    local len = widest > 0 and math.max(1, math.floor(st.value / widest * room + 0.5)) or 1
    local pad = math.floor((room - len) / 2)
    local spans = {}
    local line = string.rep(" ", lw - W.width(labels[i])) .. labels[i]
    spans[#spans + 1] = { #line - #labels[i], #line, part(ctx, i, "label") }
    line = line .. "  " .. string.rep(" ", pad)
    local s = #line
    line = line .. string.rep("█", len)
    spans[#spans + 1] = { s, #line, C.color(ctx, show, i, nil, st.label) }
    line = line .. string.rep(" ", room - pad - len + 2 + vw - W.width(values[i]))
    s = #line
    line = line .. values[i]
    spans[#spans + 1] = { s, #line, part(ctx, i, "value") }
    line = line .. string.rep(" ", 2 + pw - W.width(percents[i]))
    s = #line
    line = line .. percents[i]
    spans[#spans + 1] = { s, #line, part(ctx, i, "percent") }
    out.lines[i] = line
    for _, sp in ipairs(spans) do
      out.hl[#out.hl + 1] = { row = i - 1, col_s = sp[1], col_e = sp[2], group = sp[3] }
    end
  end
  return out
end

return M
