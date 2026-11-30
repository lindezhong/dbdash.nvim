-- A waterfall's steps: each row a change of the running total (from where it stood, by
-- y_column) or, when measure_column says `total`, the total so far (a bar from zero).
local C = require("dbdash.render.charts.lib.common")
local nn = require("dbdash.util.null").nn

local M = {}

---@class dbdash.render.charts.waterfall.Step
---@field label string
---@field kind "increase"|"decrease"|"total"|"absolute"
---@field from number where its bar starts
---@field value number its length (the change, or the total)
---@field before number the total before it
---@field after number the total after it

---The steps of the rows in order: x_column names them, y_column changes the total (from
---show.base, default 0); measure_column (relative, the default; total: the total so far;
---absolute: the total set to its value, Plotly's) makes a row a bar from base.
---@return dbdash.render.charts.waterfall.Step[]
function M.steps(rs, show)
  local xi = C.col(rs, nn(show.x_column), "x_column")
  local yi = C.col(rs, nn(show.y_column), "y_column")
  local mi = nn(show.measure_column) and C.col(rs, show.measure_column, "measure_column")
  local base = tonumber(nn(show.base)) or 0
  local out, total = {}, base
  for _, row in ipairs(rs.rows) do
    local label = C.text(row[xi])
    local measure = mi and C.text(row[mi])
    local v = C.num(row[yi])
    if measure == "total" then
      out[#out + 1] = {
        label = label,
        kind = "total",
        from = base,
        value = total - base,
        before = total,
        after = total,
      }
    elseif measure == "absolute" and v then
      out[#out + 1] = {
        label = label,
        kind = "absolute",
        from = base,
        value = v - base,
        before = total,
        after = v,
      }
      total = v
    elseif v then
      out[#out + 1] = {
        label = label,
        kind = v >= 0 and "increase" or "decrease",
        from = total,
        value = v,
        before = total,
        after = total + v,
      }
      total = total + v
    end
  end
  return out
end

---A step's text (show.text_info, Plotly textinfo): delta (default: its change), final (the
---total after it), initial (before it); a total's and an absolute's, its total.
local function text_of(s, show)
  local N = require("dbdash.render.charts.lib.numbers")
  local info = nn(show.text_info) or "delta"
  local v = s.value
  if s.kind == "total" or s.kind == "absolute" then
    v = s.after
  elseif info == "final" then
    v = s.after
  elseif info == "initial" then
    v = s.before
  end
  return N.text(v, C.axes(show).ynumber)
end

---The bars of lib/bars: each step floating from where the total stood, in its element's
---color (bar.increase, .decrease, .total, .absolute), its text (text_info).
function M.bars(rs, show, ctx)
  local find = require("dbdash.render.content.find")
  local bars = {}
  for k, s in ipairs(M.steps(rs, show)) do
    local node = find.item(ctx.css.node, "bars", k)
    bars[k] = {
      label = s.label,
      value = s.value,
      from = s.from,
      text = text_of(s, show),
      level = s.after,
      group = node and require("dbdash.css").hl_of(node)
        or ctx.css:hl("bar", { classes = { s.kind } }),
      item = k,
    }
  end
  return bars
end

---The connectors (connector { display: block }, Plotly's): a line at each step's total to
---the next bar, between them (--connect: between, the default) or across them
---(spanning).
---@return { levels: number[], mode: string, group: string }?
function M.connectors(ctx, bars)
  local st = ctx.css:get("connector")
  if st.display == "none" then
    return nil
  end
  local levels = {}
  for k = 1, #bars - 1 do
    levels[k] = bars[k].level
  end
  return { levels = levels, mode = st["--connect"] or "between", group = ctx.css:hl("connector") }
end

return M
