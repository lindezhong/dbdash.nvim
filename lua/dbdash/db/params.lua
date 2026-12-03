-- Values bound to a statement's parameters (ExecuteOpts.params, ARCHITECTURE.md#data-sources):
-- what kind each is, for a driver to bind it in its protocol. The values are those a
-- result holds (db/resultset.lua) and those Lua code gives.
local M = {}

---@alias dbdash.db.ParamKind "null"|"boolean"|"integer"|"number"|"string"|"json"

local MAX_INT = 2 ^ 53

---The kind of a value and the value to bind:
---  null     nil, vim.NIL
---  boolean  true / false
---  integer  a whole number, as its digits (a string: 64 bits fit)
---  number   any other number (a float)
---  string   a string (a big integer of a result is one too: its column says integer)
---  json     a table: its JSON text (a mapping an object, a list an array)
---@param v any
---@return dbdash.db.ParamKind, any
function M.kind(v)
  if v == nil or v == vim.NIL then
    return "null", nil
  end
  local t = type(v)
  if t == "boolean" then
    return "boolean", v
  elseif t == "number" then
    if v == math.floor(v) and math.abs(v) < MAX_INT then
      return "integer", ("%.0f"):format(v)
    end
    return "number", v
  elseif t == "string" then
    return "string", v
  end
  local number = require("dbdash.util.number")
  if number.is_float_box(v) then
    return "number", v.v
  elseif require("dbdash.util.markup").is_safe(v) then
    return "string", v.s
  elseif t == "table" then
    return "json", vim.json.encode(v)
  end
  error(("a parameter cannot be a %s"):format(t), 0)
end

---Check params: a list of values M.kind takes (a hole is nil: NULL). Returns an error.
---@param params any
---@return string?
function M.check(params)
  if params == nil then
    return nil
  end
  if type(params) ~= "table" then
    return "params is a list of values"
  end
  for k, v in pairs(params) do
    if type(k) ~= "number" or k < 1 or k ~= math.floor(k) then
      return "params is a list of values"
    end
    local ok, e = pcall(M.kind, v)
    if not ok then
      return ("params[%d]: %s"):format(k, e)
    end
  end
  return nil
end

---The number of params: the highest index (a hole is a NULL).
function M.count(params)
  return params and table.maxn(params) or 0
end

return M
