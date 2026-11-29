-- A waterfall's steps: each row a change of the running total (from where it stood, by
-- y_column) or, when measure_column says `total`, the total so far (a bar from zero).
local C = require("dbdash.render.charts.lib.common")
local nn = require("dbdash.util.null").nn

local M = {}

---@class dbdash.render.charts.waterfall.Step
---@field label string
---@field kind "increase"|"decrease"|"total"
---@field from number where its bar starts
---@field value number its length (the change, or the total)

---The steps of the rows in order: x_column names them, y_column changes the total,
---measure_column (relative, the default, or total) makes a row the total so far.
---@return dbdash.render.charts.waterfall.Step[]
function M.steps(rs, show)
  local xi = C.col(rs, nn(show.x_column), "x_column")
  local yi = C.col(rs, nn(show.y_column), "y_column")
  local mi = nn(show.measure_column) and C.col(rs, show.measure_column, "measure_column")
  local out, total = {}, 0
  for _, row in ipairs(rs.rows) do
    local label = C.text(row[xi])
    if mi and C.text(row[mi]) == "total" then
      out[#out + 1] = { label = label, kind = "total", from = 0, value = total }
    else
      local v = C.num(row[yi])
      if v then
        out[#out + 1] = {
          label = label,
          kind = v >= 0 and "increase" or "decrease",
          from = total,
          value = v,
        }
        total = total + v
      end
    end
  end
  return out
end

---The bars of lib/bars: each step floating from where the total stood, in its element's
---color (bar.increase, .decrease, .total).
function M.bars(rs, show, ctx)
  local find = require("dbdash.render.content.find")
  local bars = {}
  for k, s in ipairs(M.steps(rs, show)) do
    local node = find.item(ctx.css.node, "bars", k)
    bars[k] = {
      label = s.label,
      value = s.value,
      from = s.from,
      group = node and require("dbdash.css").hl_of(node)
        or ctx.css:hl("bar", { classes = { s.kind } }),
      item = k,
    }
  end
  return bars
end

return M
