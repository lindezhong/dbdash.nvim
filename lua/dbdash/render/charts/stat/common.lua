-- Shared parts of the stat (single value, "KPI") chart: which value, its text, the change
-- since the previous refresh and a sparkline of recent values.
local M = {}

M.HISTORY = 20 -- values kept per panel for the sparkline

local NULL = vim.NIL

local function is_numeric(t)
  return t == "integer" or t == "number" or t == "decimal"
end

-- The properties of a value's column only stat and bullet read (columns/init.lua).
M.COLUMN_PROPS = {
  -- its change against this number, or the column of this name's value (reduced as it is)
  delta_reference = { "number", "string" },
  -- the change's class: its own direction (standard), swapped (inverted) or same
  delta_colors = function(v)
    if not ({ standard = true, inverted = true, same = true })[v] then
      return "standard, inverted or same"
    end
  end,
}

---The show of each value: one per column of role value, its definition's properties over
---the show's (label, format, unit, thresholds, delta_reference, ...; several values: its
---label its name by default) and it the show's only column of role value; without one, the
---show itself (its value the first numeric column).
---@return table[]
function M.values(rs, show)
  local L = require("dbdash.render.charts.lib.common")
  local cols = L.role_cols(rs, show, "value")
  if #cols == 0 then
    return { show }
  end
  local out = {}
  for i, c in ipairs(cols) do
    local sub = {}
    for k, v in pairs(show) do
      sub[k] = v
    end
    sub.title = NULL
    for k, v in pairs(c.def.raw) do
      if k ~= "role" then
        sub[k] = v
      end
    end
    if #cols > 1 and c.def.raw.label == nil then
      sub.label = c.name
    end
    sub.columns = vim.tbl_filter(function(d)
      return d.name == c.name or not vim.tbl_contains(d.roles, "value")
    end, show.columns)
    out[i] = sub
  end
  return out
end

---The column index of the value: the (first) column of role value, else the first numeric
---column, else the first column.
---@return integer? index, string? err
function M.column(rs, show)
  local value = require("dbdash.render.charts.lib.common").role_opt(rs, show, "value")
  if value then
    return value
  end
  for i, c in ipairs(rs.columns) do
    if is_numeric(c.type) then
      return i
    end
  end
  if #rs.columns > 0 then
    return 1
  end
  return nil, "the query returned no columns"
end

---The value shown: show.reduce (lib/reduce, Grafana reduceOptions.calcs; default first,
---the first row's) of the value column's rows, a number when it is numeric.
---@return any value, string? err
function M.value(rs, show)
  local idx, err = M.column(rs, show)
  if not idx then
    return nil, err
  end
  return M.reduced(rs, idx, show)
end

---Column `idx`'s rows reduced (show.reduce), as the value is.
---@return any value, string? err
function M.reduced(rs, idx, show)
  if not rs.rows[1] then -- no_value is then the value's text (Grafana noValue)
    local no_value = show.no_value ~= NULL and show.no_value or nil
    return nil, not no_value and "the query returned no rows" or nil
  end
  local R = require("dbdash.render.charts.lib.reduce")
  local values, n = R.values(rs, idx)
  return R.reduce(values, n, show.reduce ~= NULL and show.reduce or "first")
end

---Numeric value of a result for the panel history; nil when not numeric.
function M.track(rs, show)
  local v = M.value(rs, show)
  return type(v) == "number" and v or nil
end

---Text of the value (lib/numbers: show.format, unit, decimals, prefix, no_value) and its
---unit, with its spacing (" ms", "%"; "" without one).
---@return string text, string unit
function M.text(v, show)
  local N = require("dbdash.render.charts.lib.numbers")
  return N.parts(v, N.spec(show))
end

---Change against the previous value of `history` (oldest first, current last); an
---absolute one written in the number spec `spec` (lib/numbers).
---@return { text: string, dir: "up"|"down"|"same" }?
function M.delta(history, mode, spec)
  local n = #history
  if n < 2 then
    return nil
  end
  local cur, prev = history[n], history[n - 1]
  local d = cur - prev
  local dir = d > 0 and "up" or d < 0 and "down" or "same"
  local arrow = ({ up = "↑", down = "↓", same = "=" })[dir]
  local amount
  if prev ~= 0 and mode ~= "absolute" then
    amount = ("%.1f%%"):format(math.abs(d) / math.abs(prev) * 100)
  else
    amount = require("dbdash.render.charts.lib.numbers").text(math.abs(d), spec)
  end
  return { text = arrow .. " " .. amount, dir = dir }
end

---The class of a change's direction (a value column's delta_colors, Grafana's percent change color
---mode): standard its own, inverted up and down swapped (a rise is bad), same: same.
function M.delta_class(dir, colors)
  if colors == "same" then
    return "same"
  elseif colors == "inverted" then
    return ({ up = "down", down = "up" })[dir] or dir
  end
  return dir
end

local BARS = { "▁", "▂", "▃", "▄", "▅", "▆", "▇", "█" }

---Sparkline of the last `max` values; nil with fewer than two values.
function M.sparkline(history, max)
  if #history < 2 or max < 2 then
    return nil
  end
  local from = math.max(1, #history - max + 1)
  local lo, hi = math.huge, -math.huge
  for i = from, #history do
    lo, hi = math.min(lo, history[i]), math.max(hi, history[i])
  end
  local out = {}
  for i = from, #history do
    local k = hi > lo and math.floor((history[i] - lo) / (hi - lo) * 7 + 0.5) + 1 or 4
    out[#out + 1] = BARS[k]
  end
  return table.concat(out)
end

return M
