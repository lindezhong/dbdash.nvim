-- What a funnel's renderers share: its stages, their percentages, the texts of their
-- values and the groups of their parts.
local C = require("dbdash.render.charts.lib.common")
local fmt = require("dbdash.render.format")
local nn = require("dbdash.util.null").nn

local M = {}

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

---The percentage of stage i (Plotly's textinfo percent): of the first stage
---(show.percent: first, the default), of the one before it (previous), or of all of them
---(total).
function M.percent(stages, i, show)
  local mode, base = nn(show.percent), stages[1].value
  if mode == "previous" and i > 1 then
    base = stages[i - 1].value
  elseif mode == "total" then
    base = 0
    for _, st in ipairs(stages) do
      base = base + st.value
    end
  end
  return base > 0 and stages[i].value / base or 0
end

---The texts of the stages: labels (cut to `lw`), values (show.format), percentages, and
---the largest value.
function M.texts(stages, show, lw)
  local W = require("dbdash.util.width")
  local f = nn(show.format)
  local out, widest = {}, 0
  for i, st in ipairs(stages) do
    widest = math.max(widest, st.value)
    out[i] = {
      label = W.truncate(st.label, lw),
      value = f and fmt.python(st.value, f) or fmt.number(st.value),
      percent = ("%.0f%%"):format(M.percent(stages, i, show) * 100),
    }
  end
  return out, widest
end

---The group of part `tag` of the i-th stage (series > label, value, percent).
function M.part(ctx, i, tag)
  local _, g = C.item_part(ctx, "series", i, tag, ctx.css:hl(tag))
  return g
end

return M
