-- Value mappings (Grafana's): a value to a text and a class, the first entry of
-- show.mappings that matches it:
--   { value: v, text, class }             the value v (a number or a text)
--   { range: [from, to], text, class }    a number in from..to (null: open)
--   { pattern: "re", text, class }        a text the ECMAScript regex re matches; its text
--                                         replaces the match ($1 its groups, Grafana's)
--   { special: null | nan | null+nan | true | false | empty, text, class }
-- The text replaces the value's (no unit); the class goes on its element (as a
-- threshold's, before it).
local nn = require("dbdash.util.null").nn

local M = {}

---@class dbdash.charts.Mapped
---@field text string?
---@field class string?

local SPECIAL = {
  null = function(v)
    return v == nil or v == vim.NIL
  end,
  nan = function(v)
    return type(v) == "number" and v ~= v
  end,
  ["true"] = function(v)
    return v == true or v == "true"
  end,
  ["false"] = function(v)
    return v == false or v == "false"
  end,
  empty = function(v)
    return v == ""
  end,
}
SPECIAL["null+nan"] = function(v)
  return SPECIAL.null(v) or SPECIAL.nan(v)
end

---Whether `m` matches `v`; a pattern's regex too.
local function matches(m, v)
  local special = nn(m.special)
  if special ~= nil then
    return SPECIAL[special] ~= nil and SPECIAL[special](v)
  end
  if v == nil or v == vim.NIL then
    return false
  end
  local value = nn(m.value)
  if value ~= nil then
    return v == value or tostring(v) == tostring(value)
  end
  local range = nn(m.range)
  if range ~= nil then
    local n = tonumber(v)
    if not n or n ~= n then
      return false
    end
    local from, to = tonumber(nn(range[1])), tonumber(nn(range[2]))
    return (not from or n >= from) and (not to or n <= to)
  end
  local pattern = nn(m.pattern)
  if pattern ~= nil and type(v) == "string" then
    local re, err = require("dbdash.util.ecma_regex").get(pattern)
    if re then
      return re:test(v), re
    end
    require("dbdash.util.error").raise("render", ("mappings: pattern %s: %s"):format(pattern, err))
  end
  return false
end

---What the first of `mappings` that matches `v` maps it to; nil when none does.
---@param mappings table[]?
---@param v any
---@return dbdash.charts.Mapped?
function M.match(mappings, v)
  for _, m in ipairs(nn(mappings) or {}) do
    local ok, re = matches(m, v)
    if ok then
      local text, class = nn(m.text), nn(m.class)
      text = text ~= nil and tostring(text) or nil
      if re and text then -- the value with its match replaced (String.replace)
        text = re:replace(v, text)
      end
      return { text = text, class = class }
    end
  end
  return nil
end

return M
