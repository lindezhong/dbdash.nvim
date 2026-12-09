-- Every query goes: driver -> query.transform (if any) -> rows check (normalize). There is
-- one result structure (:help dbdash-result), a result set's:
--   { columns = { { name = "day", type = "date", db_type = "DATE" }, ... },
--     rows = { { "2026-12-01", 12 }, { "2026-12-02", dbdash.null } },
--     truncated = false, warnings = {} }
-- Drivers return result sets: a database's rows, and fixed columns for what is not a table
-- (db/items.lua: an HTTP response, a request, a line of text). lua:// and luastream://
-- code return them itself. A script gets a result set as a copy of it (M.to_lua, with
-- rs:index(name) and rs:get(row, name)); what it returns is checked: each column a name
-- and a logical type, each row a value per column (NULL: dbdash.null), each value as its
-- type writes it (db/resultset.lua VALUES).
local resultset = require("dbdash.db.resultset")
local dberr = require("dbdash.util.error")

local M = {}

---@return any (it raises: `x or fail(...)` keeps x's type)
local function fail(o, msg, ...)
  dberr.raise(o.phase or "query", msg:format(...) .. " (:help dbdash-result)")
end

local PlainMT = {}

---The position of a column by name (the first of the name), or nil.
local function index(self, name)
  for i, c in ipairs(self.columns) do
    if c.name == name then
      return i
    end
  end
end
---The value of row `r` in the column named `name` (nil when there is no such column).
local function get(self, r, name)
  local i = index(self, name)
  local row = self.rows[r]
  if i and row then
    return row[i]
  end
end
PlainMT.__index = { index = index, get = get }

local function where(r, c, name)
  return ("row %d, column %d (%s)"):format(r, c, tostring(name))
end

---The columns of a returned result, checked: a list of { name, type, db_type? }.
---@return dbdash.db.Column[]
local function columns_of(o, cols)
  if type(cols) ~= "table" or not vim.islist(cols) then
    fail(o, "the result has no columns: { columns = { { name, type }, ... }, rows = { ... } }")
  end
  local out = {}
  for i, c in ipairs(cols) do
    if type(c) ~= "table" or type(c.name) ~= "string" or c.name == "" then
      fail(o, "column %d is not { name = <string>, type = <logical type> }", i)
    end
    if not resultset.VALUES[c.type] then
      local names = vim.tbl_keys(resultset.VALUES)
      table.sort(names)
      fail(
        o,
        "column %d (%s): type %s is not a logical type (%s)",
        i,
        c.name,
        vim.inspect(c.type),
        table.concat(names, ", ")
      )
    end
    out[i] = { name = c.name, type = c.type, db_type = c.db_type }
  end
  return out
end

---The rows of a returned result, checked against its columns; at most `max` of them.
---@return any[][] rows, boolean truncated
local function rows_of(o, rows, columns, max)
  if type(rows) ~= "table" or not vim.islist(rows) then
    fail(o, "the result's rows must be a list of rows (lists of values)")
  end
  local n = #columns
  local out = {}
  for r, row in ipairs(rows) do
    if r > max then
      return out, true
    end
    if type(row) ~= "table" then
      fail(o, "row %d is a %s, not a list of values", r, type(row))
    end
    if row[n + 1] ~= nil then
      fail(o, "row %d has more values than the %d columns", r, n)
    end
    for c = 1, n do
      local v = row[c]
      if v == nil then
        fail(o, "%s: no value (NULL is dbdash.null)", where(r, c, columns[c].name))
      end
      local t = columns[c].type
      if not resultset.valid(t, v) then
        fail(
          o,
          "%s: %s is not a %s value: %s",
          where(r, c, columns[c].name),
          vim.inspect(v, { newline = " ", indent = "" }),
          t,
          resultset.WRITTEN[t] or t
        )
      end
    end
    out[r] = row
  end
  return out, false
end

---@param v any the script's return value
---@param o { max_rows: integer?, phase: string? }?
---@return dbdash.db.ResultSet
function M.normalize(v, o)
  o = o or {}
  if resultset.is(v) then
    return v
  end
  if type(v) ~= "table" or vim.islist(v) or v.rows == nil then
    local got = type(v) ~= "table" and (v == vim.NIL and "null" or type(v))
      or vim.islist(v) and "a list"
      or "an object without rows"
    fail(o, "the result is not { columns, rows } (got %s)", got)
  end
  local columns = columns_of(o, v.columns)
  local rows, truncated = rows_of(o, v.rows, columns, o.max_rows or math.huge)
  local warnings = {}
  for _, w in ipairs(type(v.warnings) == "table" and v.warnings or {}) do
    warnings[#warnings + 1] = tostring(w)
  end
  return resultset.new(columns, rows, {
    truncated = truncated or v.truncated == true,
    warnings = warnings,
  })
end

---A result set as a script gets it (query.transform, meta.prev): a copy of its structure,
---the same values (NULL: dbdash.null), with rs:index(name).
function M.to_lua(rs)
  local columns, rows = {}, {}
  for i, c in ipairs(rs.columns) do
    columns[i] = { name = c.name, type = c.type, db_type = c.db_type }
  end
  for r, row in ipairs(rs.rows) do
    rows[r] = { unpack(row, 1, #rs.columns) }
  end
  return setmetatable({
    columns = columns,
    rows = rows,
    truncated = rs.truncated == true,
    warnings = vim.list_extend({}, rs.warnings or {}),
  }, PlainMT)
end

return M
