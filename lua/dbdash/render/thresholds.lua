-- Thresholds on values: show.thresholds of a value (stat, gauge, ...), column_list[].thresholds
-- of table columns, show.row_thresholds of table rows; what a chart type's thresholds reach
-- is its `levels`. A list of { value, class, notify? } steps; a
-- value at or above a step's value (at or below with thresholds_below) reaches it, and the
-- most severe step reached wins. The step's class goes on the element (value, cell, row)
-- and style sheets color it: the UA sheet colors success, info, warning and danger.
local M = {}

local nn = require("dbdash.util.null").nn

---Steps ordered from least to most severe.
---@param list table[]?
---@param below boolean?
---@return { value: number, class: string?, notify: boolean }[]
function M.steps(list, below)
  local out = {}
  for _, s in ipairs(nn(list) or {}) do
    local v = tonumber(nn(s.value))
    if v then
      out[#out + 1] = { value = v, class = nn(s.class), notify = nn(s.notify) == true }
    end
  end
  table.sort(out, function(a, b)
    if below then
      return a.value > b.value
    end
    return a.value < b.value
  end)
  return out
end

---Numeric value of a cell, or nil.
function M.number(v)
  if type(v) == "number" then
    return v
  elseif type(v) == "cdata" then
    return tonumber(v)
  elseif type(v) == "string" then
    return tonumber(v)
  end
end

---Severity level reached by `v` (0 = none) and its step.
---@param v any
---@param steps table[] from M.steps
---@param below boolean?
---@return integer level, table? step
function M.level(v, steps, below)
  local n = M.number(v)
  if not n then
    return 0
  end
  local level, step = 0, nil
  for i, s in ipairs(steps) do
    if (below and n <= s.value) or (not below and n >= s.value) then
      level, step = i, s
    end
  end
  return level, step
end

---The classes a step puts on an element ({} when none is reached).
function M.classes(step)
  return step and step.class and { step.class } or {}
end

---Validate a thresholds list from a config; returns an error message or nil.
function M.check(list)
  if not vim.islist(list) then
    return "thresholds must be a list of { value, class, notify }"
  end
  for i, s in ipairs(list) do
    if type(s) ~= "table" or tonumber(nn(s.value)) == nil then
      return ("thresholds[%d]: value must be a number"):format(i - 1)
    end
    if nn(s.color) ~= nil then
      return ('thresholds[%d]: color is appearance: give the step a class and color it in style (e.g. class: danger, or "value.danger": { color: ... })'):format(
        i - 1
      )
    end
    if
      nn(s.class) ~= nil and (type(s.class) ~= "string" or not s.class:match("^[%a_][%w_-]*$"))
    then
      return ("thresholds[%d]: class must be a class name"):format(i - 1)
    end
    if nn(s.notify) ~= nil and type(s.notify) ~= "boolean" then
      return ("thresholds[%d]: notify must be true or false"):format(i - 1)
    end
  end
end

---What the thresholds of a panel's chart reach in a result, by source (its chart type's
---`levels`; none when it has no thresholds). Each entry: { level, step, value, below,
---column }.
---@param rs dbdash.db.ResultSet
---@param show table
---@param realm dbdash.Realm where its chart type is found
---@return table<string, table>
function M.levels(rs, show, realm)
  local t = require("dbdash.render.registry").type(nn(show.type) or "table", realm)
  return t and t.levels and t.levels(rs, show) or {}
end

---The level of one value (show.thresholds, show.thresholds_below) as levels' entry `value`:
---stat, gauge.
---@return table<string, table>
function M.value_levels(v, show)
  if not nn(show.thresholds) then
    return {}
  end
  local below = nn(show.thresholds_below) == true
  local level, step = M.level(v, M.steps(show.thresholds, below), below)
  return { value = { level = level, step = step, value = v, below = below } }
end

return M
