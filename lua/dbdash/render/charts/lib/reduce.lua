-- A column's rows to one value, Grafana's reducers (packages/grafana-data/src/
-- transformations/fieldReducer.ts, NULLs ignored as by default):
--   first, last          the first / last row's value (NULL too)
--   firstNotNull, lastNotNull
--   min, max, mean, sum, median, variance, stdDev (population), range (max - min),
--   logmin (the smallest above zero), p1 .. p99 (the value at round((n - 1) * p / 100)
--   of the sorted values)
--   count (values), countAll (rows), distinctCount, changeCount (times a value differs
--   from the one before)
--   diff (lastNotNull - firstNotNull), diffperc (diff in % of firstNotNull), delta (the
--   sum of the rises, a fall being a counter reset), step (the smallest difference
--   between two values in a row)
--   allIsNull, allIsZero (true / false), allValues, uniqueValues ("[a, b, c]")
-- The numeric ones read numbers (decimals that arrive as text too).

local M = {}

local NUMERIC = { integer = true, number = true, decimal = true }

---The values of column `idx`, one per row: numbers for a numeric column (decimals arrive
---as text), else as they are; NULL is vim.NIL.
---@return any[] values, integer n
function M.values(rs, idx)
  local out, numeric = {}, NUMERIC[(rs.columns[idx] or {}).type]
  for r, row in ipairs(rs.rows) do
    local v = row[idx]
    if v == nil then
      v = vim.NIL
    elseif type(v) == "cdata" or (numeric and type(v) == "string" and tonumber(v)) then
      v = tonumber(v)
    end
    out[r] = v
  end
  return out, #rs.rows
end

local function present(v)
  return v ~= nil and v ~= vim.NIL and v == v
end

---The standard calculations of one pass (Grafana doStandardCalcs).
local function standard(values, n)
  local c = {
    count = 0,
    sum = 0,
    allIsNull = true,
    allIsZero = true,
    delta = 0,
    first = values[1],
    last = values[n],
  }
  local nums, up = 0, true
  for i = 1, n do
    local v = values[i]
    if present(v) then
      c.count = c.count + 1
      if c.firstNotNull == nil then
        c.firstNotNull = v
      end
      if type(v) == "number" then
        c.sum, nums, c.allIsNull = c.sum + v, nums + 1, false
        if c.lastNotNull ~= nil then
          local step = v - c.lastNotNull
          c.step = math.min(c.step or step, step)
          if c.lastNotNull > v then
            up = false -- a reset: the next rise counts from here
          else
            c.delta = up and (c.delta + step) or c.delta
            up = true
          end
        end
        c.max, c.min = math.max(c.max or v, v), math.min(c.min or v, v)
        if v > 0 then
          c.logmin = math.min(c.logmin or v, v)
        end
      end
      c.allIsZero = c.allIsZero and v == 0
      c.lastNotNull = v
    end
  end
  c.mean = nums > 0 and c.sum / nums or nil
  c.allIsZero = c.allIsZero and not c.allIsNull
  c.range = c.max and c.max - c.min or nil
  if type(c.firstNotNull) == "number" and type(c.lastNotNull) == "number" then
    c.diff = c.lastNotNull - c.firstNotNull
    c.diffperc = c.diff / c.firstNotNull * 100
  end
  c.sum = nums > 0 and c.sum or nil
  return c, nums
end

local function numbers(values, n)
  local out = {}
  for i = 1, n do
    if present(values[i]) and type(values[i]) == "number" then
      out[#out + 1] = values[i]
    end
  end
  return out
end

local function sorted(values, n)
  local out = numbers(values, n)
  table.sort(out)
  return out
end

local function list(values, n, unique)
  local out, seen = {}, {}
  for i = 1, n do
    local v = values[i]
    if present(v) and not (unique and seen[v]) then
      seen[v] = true
      out[#out + 1] = type(v) == "number" and require("dbdash.render.format").number(v)
        or tostring(v)
    end
  end
  return "[" .. table.concat(out, ", ") .. "]"
end

local OTHER = {
  countAll = function(_, n)
    return n
  end,
  median = function(values, n)
    local s = sorted(values, n)
    local mid = math.floor(#s / 2)
    if #s == 0 then
      return nil
    end
    return #s % 2 == 0 and (s[mid] + s[mid + 1]) / 2 or s[mid + 1]
  end,
  variance = function(values, n)
    local s = numbers(values, n)
    local sq, mean = 0, 0
    for k, v in ipairs(s) do -- Welford's running mean
      local old = mean
      mean = mean + (v - old) / k
      sq = sq + (v - old) * (v - mean)
    end
    return #s > 0 and sq / #s or nil
  end,
  changeCount = function(values, n)
    local count, last = 0, nil
    for i = 1, n do
      local v = values[i]
      if present(v) then
        count = (last ~= nil and last ~= v) and count + 1 or count
        last = v
      end
    end
    return count
  end,
  distinctCount = function(values, n)
    local seen, count = {}, 0
    for i = 1, n do
      local v = values[i]
      if present(v) and not seen[v] then
        seen[v], count = true, count + 1
      end
    end
    return count
  end,
  allValues = function(values, n)
    return list(values, n, false)
  end,
  uniqueValues = function(values, n)
    return list(values, n, true)
  end,
}

OTHER.stdDev = function(values, n)
  local v = OTHER.variance(values, n)
  return v and math.sqrt(v)
end

local STANDARD = {
  "first",
  "last",
  "firstNotNull",
  "lastNotNull",
  "min",
  "max",
  "mean",
  "sum",
  "count",
  "range",
  "logmin",
  "diff",
  "diffperc",
  "delta",
  "step",
  "allIsNull",
  "allIsZero",
}
local IS_STANDARD = {}
for _, id in ipairs(STANDARD) do
  IS_STANDARD[id] = true
end

---The reducer ids: Grafana's, p1 .. p99 as "pN".
---@return string[]
function M.ids()
  local ids = vim.list_extend({}, STANDARD)
  vim.list_extend(ids, vim.tbl_keys(OTHER))
  table.sort(ids)
  return ids
end

---Whether `id` is a reducer.
function M.known(id)
  local p = type(id) == "string" and tonumber(id:match("^p(%d+)$"))
  return IS_STANDARD[id] or OTHER[id] ~= nil or (p ~= nil and p >= 1 and p <= 99)
end

-- the reducers that only numbers make
local NUMERIC_ONLY = {
  min = true,
  max = true,
  mean = true,
  sum = true,
  range = true,
  logmin = true,
  diff = true,
  diffperc = true,
  delta = true,
  step = true,
  median = true,
  variance = true,
  stdDev = true,
}

---`values` (n of them, NULL as vim.NIL) reduced by `id`: nil when there is nothing to
---reduce (no_value shows), an error for an unknown id or a numeric one of values without
---a number.
---@param values any[]
---@param n integer
---@param id string
---@return any value, string? err
function M.reduce(values, n, id)
  if not M.known(id) then
    return nil, ("unknown reduce '%s'"):format(tostring(id))
  end
  local p = tonumber(id:match("^p(%d+)$"))
  if NUMERIC_ONLY[id] or p then
    local c, nums = standard(values, n)
    if nums == 0 and c.count > 0 then
      return nil, ("%s needs numbers"):format(id)
    end
  end
  if p then
    local s = sorted(values, n)
    return s[math.floor((#s - 1) * p / 100 + 0.5) + 1]
  end
  if OTHER[id] then
    return OTHER[id](values, n)
  end
  local v = standard(values, n)[id]
  if v == vim.NIL then
    return nil
  end
  return v
end

---Each of `ids` over `values`, by id (the standard ones in one pass).
---@return table<string, any>
function M.calcs(values, n, ids)
  local c, out = nil, {}
  for _, id in ipairs(ids) do
    if IS_STANDARD[id] then
      c = c or standard(values, n)
      if c[id] ~= vim.NIL then
        out[id] = c[id]
      end
    else
      out[id] = M.reduce(values, n, id)
    end
  end
  return out
end

return M
