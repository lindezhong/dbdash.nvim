-- Uniform ResultSet (:help dbdash-result) and logical type helpers shared by drivers.
local map = require("dbdash.util.map")

local M = {}

M.NULL = vim.NIL

---@alias dbdash.db.LogicalType
---| "null"
---| "boolean"
---| "integer"
---| "number"
---| "decimal"
---| "string"
---| "bytes"
---| "date"
---| "time"
---| "datetime"
---| "json"
---| "array"
---| "uuid"
---| "unknown"

---@class dbdash.db.Column
---@field name string
---@field type dbdash.db.LogicalType
---@field db_type string? the database's own type name

---@class dbdash.db.ResultSet
---@field columns dbdash.db.Column[]
---@field rows any[][] positional values; NULL is db.NULL (vim.NIL)
---@field row_count integer
---@field truncated boolean
---@field affected integer?
---@field elapsed_ms number
---@field warnings string[]
---@field item any? the item of a source that sends data, as it came (meta.prev.query)
---@field paging { page: integer, size: integer?, count: integer?, count_error: string? }?
---  the page of a chart with pages (dashboard/panel.lua: a table's show.paging)
local ResultSet = {}
ResultSet.__index = ResultSet
M.ResultSet = ResultSet

---@param columns dbdash.db.Column[]
---@param rows any[][]
---@param extra { truncated: boolean?, affected: integer?, warnings: string[]? }?
---@return dbdash.db.ResultSet
function M.new(columns, rows, extra)
  extra = extra or {}
  return setmetatable({
    columns = columns,
    rows = rows,
    row_count = #rows,
    truncated = extra.truncated or false,
    affected = extra.affected,
    elapsed_ms = 0,
    warnings = extra.warnings or {},
  }, ResultSet)
end

function M.is(v)
  return getmetatable(v) == ResultSet
end

---Index of a column by name (first match), or nil.
function ResultSet:col_index(name)
  if not self._index then
    self._index = {}
    for i, c in ipairs(self.columns) do
      if self._index[c.name] == nil then
        self._index[c.name] = i
      end
    end
  end
  return self._index[name]
end

---Value at row `i` for column `name`.
function ResultSet:get(i, name)
  local c = self:col_index(name)
  local row = self.rows[i]
  if c and row then
    return row[c]
  end
end

---Rows as ordered mappings keyed by column name.
---@return table[]
function ResultSet:records()
  local out = {}
  for i, row in ipairs(self.rows) do
    local rec = map.new()
    for c, col in ipairs(self.columns) do
      if rec[col.name] == nil then
        map.set(rec, col.name, row[c])
      end
    end
    out[i] = rec
  end
  return out
end

---All values of one column.
function ResultSet:column(name)
  local c = self:col_index(name)
  if not c then
    return nil
  end
  local out = {}
  for i, row in ipairs(self.rows) do
    out[i] = row[c]
  end
  return out
end

---Column names in order.
function ResultSet:column_names()
  local out = {}
  for i, c in ipairs(self.columns) do
    out[i] = c.name
  end
  return out
end

-- Type helpers -----------------------------------------------------------------------------

local MAX_SAFE = 2 ^ 53

---Decimal integer text -> number when exactly representable, else the original string.
---@param s string
---@return number|string
function M.integer(s)
  local digits = s:gsub("^[-+]", "")
  if #digits <= 15 then
    return tonumber(s) or s
  end
  local n = tonumber(s)
  if n and math.abs(n) <= MAX_SAFE and ("%.0f"):format(n) == s:gsub("^%+", "") then
    return n
  end
  return s
end

-- The value of each logical type (:help dbdash-result): what a result's cells hold. A
-- driver's results have them; a script's or a transform's are checked (db/lua_result.lua).
local DATE = "^%-?%d%d%d%d+%-%d%d%-%d%d$"
local CLOCK = "%d+:%d%d:%d%d[%.%d]*"
local ZONE = { "", "Z", "[+-]%d%d", "[+-]%d%d:?%d%d" }

---A clock (HH:MM:SS[.f], hours past 24 and negative for a duration), then a zone or none.
local function is_clock(v)
  for _, z in ipairs(ZONE) do
    if v:match("^%-?%d" .. CLOCK .. z .. "$") then
      return true
    end
  end
  return false
end

local function is_datetime(v)
  local date, sep, rest = v:match("^(%-?%d%d%d%d+%-%d%d%-%d%d)([ T])(.+)$")
  return date ~= nil and sep ~= nil and rest:match("^%-") == nil and is_clock(rest)
end

local function numeric_text(v)
  return v:match("^[-+]?%d+%.?%d*$") ~= nil
    or v:match("^[-+]?%d*%.%d+$") ~= nil
    or v:match("^[-+]?%d+%.?%d*[eE][-+]?%d+$") ~= nil
    or v == "NaN"
    or v == "Infinity"
    or v == "-Infinity"
end

---@type table<dbdash.db.LogicalType, fun(v: any): boolean>
M.VALUES = {
  null = function()
    return true
  end,
  unknown = function()
    return true
  end,
  integer = function(v)
    return (type(v) == "number" and v == math.floor(v))
      or (type(v) == "string" and v:match("^[-+]?%d+$") ~= nil)
  end,
  number = function(v)
    return type(v) == "number"
  end,
  decimal = function(v)
    return type(v) == "string" and numeric_text(v)
  end,
  boolean = function(v)
    return type(v) == "boolean"
  end,
  string = function(v)
    return type(v) == "string"
  end,
  bytes = function(v)
    return type(v) == "string"
  end,
  date = function(v)
    return type(v) == "string" and v:match(DATE) ~= nil
  end,
  time = function(v)
    return type(v) == "string" and is_clock(v)
  end,
  datetime = function(v)
    return type(v) == "string" and is_datetime(v)
  end,
  uuid = function(v)
    return type(v) == "string"
      and v:lower()
          :match("^%x%x%x%x%x%x%x%x%-%x%x%x%x%-%x%x%x%x%-%x%x%x%x%-%x%x%x%x%x%x%x%x%x%x%x%x$")
        ~= nil
  end,
  json = function()
    return true
  end,
  array = function(v)
    return type(v) == "table" and vim.islist(v)
  end,
}

-- How each type's values are written (the messages of a value that is not).
M.WRITTEN = {
  integer = "an integer (a number, or its digits as a string past 2^53)",
  number = "a number",
  decimal = 'a decimal as a string ("12.50")',
  boolean = "true or false",
  string = "a string",
  bytes = "a string of bytes",
  date = '"YYYY-MM-DD"',
  time = '"HH:MM:SS" (fractions and a zone may follow)',
  datetime = '"YYYY-MM-DD HH:MM:SS" (or T; fractions and a zone may follow)',
  uuid = '"xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx"',
  array = "a list",
}

---Is `v` a value of the logical type `t` (NULL is one of every type)?
function M.valid(t, v)
  if v == M.NULL then
    return true
  end
  local f = M.VALUES[t]
  return f ~= nil and f(v)
end

---The columns of a source whose types are its values' (SQLite without a declared type,
---Redis, MongoDB), set by one value: a column whose values are not all of its type is a
---number (integers and other numbers) or unknown. Returns warnings saying which.
---@param columns dbdash.db.Column[]
---@param rows any[][]
---@return string[]
function M.settle(columns, rows)
  local warnings = {}
  for i, c in ipairs(columns) do
    local all, numbers = true, true
    for _, row in ipairs(rows) do
      local v = row[i]
      all = all and M.valid(c.type, v)
      numbers = numbers and (v == M.NULL or type(v) == "number")
    end
    if not all then
      local t = c.type == "integer" and numbers and "number" or "unknown"
      if t == "unknown" then
        warnings[#warnings + 1] = ("column %s: not every value is %s; its type is unknown"):format(
          c.name,
          c.type
        )
      end
      c.type = t
    end
  end
  return warnings
end

---Convert a logical-typed value to a number for charts; nil when not numeric.
function M.tonumber(v)
  if type(v) == "number" then
    return v
  elseif type(v) == "string" then
    return tonumber(v)
  elseif type(v) == "boolean" then
    return v and 1 or 0
  end
end

return M
