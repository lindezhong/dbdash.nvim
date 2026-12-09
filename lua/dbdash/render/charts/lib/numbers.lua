-- A value as text, the one way every chart writes its numbers:
--   format    a Python format ("{:,.2f}", "{:.1%}", "{:.0f} ms"; a unit is then written
--             after it as it is, unscaled), else
--   unit      a unit of util/units ("bytes", "ms", "percentunit", "currencyUSD", any text
--             as a suffix), with decimals decimals (else the scaled number's own), else
--   decimals  that many decimals, else a compact number (1.23M);
--   prefix    text before it ("$"); no_value the text of a missing value (default –);
--   mappings  value mappings (lib/mappings): a mapped text is the whole text, first.
-- A spec is read from a show, a value_columns entry, a column's definition or an axis, each field
-- falling back to a base spec (a y axis to the show's, a value_columns entry to the show's).
local fmt = require("dbdash.render.format")
local units = require("dbdash.util.units")
local nn = require("dbdash.util.null").nn

local M = {}

---@class dbdash.charts.NumberSpec
---@field format string?
---@field unit string?
---@field decimals integer?
---@field prefix string?
---@field no_value string?
---@field mappings table[]?

---The spec of `show` (a show, a value_columns entry, a column's definition, an axis), each
---field it does not set from `base`, but those in `own` (only `show`'s).
---@param show table?
---@param base dbdash.charts.NumberSpec?
---@param own table<string, true>?
---@return dbdash.charts.NumberSpec
function M.spec(show, base, own)
  show, base, own = show or {}, base or {}, own or {}
  local function pick(v, b, k)
    v = nn(v)
    if v == nil and not own[k] then
      return b
    end
    return v
  end
  return {
    format = pick(show.format, base.format, "format"),
    unit = pick(show.unit, base.unit, "unit"),
    decimals = tonumber(pick(show.decimals, base.decimals, "decimals")),
    prefix = pick(show.prefix, base.prefix, "prefix"),
    no_value = pick(show.no_value, base.no_value, "no_value"),
    mappings = pick(show.mappings, base.mappings, "mappings"),
  }
end

---Whether `spec` sets how numbers are written (a format, unit, decimals, prefix or
---mappings).
---@param spec dbdash.charts.NumberSpec?
function M.custom(spec)
  return spec ~= nil
    and (spec.format or spec.unit or spec.decimals or spec.prefix or spec.mappings) ~= nil
end

---`v` as its parts: the text with the prefix and the number, and the unit after it ("",
---" s", "%", "K"); a missing value is no_value and no unit.
---@param v any
---@param spec dbdash.charts.NumberSpec?
---@return string text, string unit
function M.parts(v, spec)
  spec = spec or {}
  local mapped = spec.mappings
    and require("dbdash.render.charts.lib.mappings").match(spec.mappings, v)
  if mapped and mapped.text then
    return mapped.text, ""
  end
  if v == nil or v == vim.NIL then
    return spec.no_value and tostring(spec.no_value) or "–", ""
  end
  local pre = spec.prefix and tostring(spec.prefix) or ""
  if type(v) ~= "number" then
    return pre .. tostring(v), ""
  end
  if spec.format then
    local s = fmt.python(v, spec.format)
    if s then
      return pre .. s, spec.unit and (" " .. tostring(spec.unit)) or ""
    end
  end
  if spec.unit then
    local upre, n, post = units.parts(v, spec.unit, spec.decimals)
    return pre .. upre .. n, post
  end
  if spec.decimals then
    return pre .. units.fixed(v, spec.decimals), ""
  end
  return pre .. fmt.number(v), ""
end

---`v` as text (its parts joined).
---@param v any
---@param spec dbdash.charts.NumberSpec?
---@return string
function M.text(v, spec)
  local text, unit = M.parts(v, spec)
  return text .. unit
end

return M
