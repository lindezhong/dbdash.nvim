-- CSS property registry (after Stylo's longhand definitions): for every property its name,
-- whether it is inherited, its initial value, how a declared value is parsed, and the
-- damage a change of its computed value causes (servo_restyle_damage):
--   repaint   only colors and glyph attributes change: paint again
--   relayout  sizes or positions may change: lay out again
--   rebuild   the boxes themselves change (another renderer, display): rebuild them
-- These are the base properties (ARCHITECTURE.md#styles). Any other is a custom property
-- (--name, as CSS's), read with var(); its owner (a chart type) may register it.
local M = {}

M.DAMAGE = { none = 0, repaint = 1, relayout = 2, rebuild = 3 }

local nn = require("dbdash.util.null").nn

local function enum(...)
  local ok = {}
  for _, v in ipairs({ ... }) do
    ok[v] = true
  end
  local list = table.concat({ ... }, ", ")
  return function(v)
    if type(v) == "string" and ok[v] then
      return v
    end
    return nil, ("expected one of %s"):format(list)
  end
end

local function string_value(v)
  if type(v) == "string" then
    return v
  end
  return nil, "expected a string"
end

local function int(min)
  return function(v)
    if type(v) == "number" and v == math.floor(v) and v >= (min or 0) then
      return v
    end
    return nil, ("expected an integer of at least %d"):format(min or 0)
  end
end

local function number(v)
  if type(v) == "number" then
    return v
  end
  return nil, "expected a number"
end

local function boolean(v)
  if type(v) == "boolean" then
    return v
  end
  return nil, "expected true or false"
end

---A color: "#rrggbb", "#rgb", a color name, or a highlight group name.
local function color(v)
  if type(v) ~= "string" or v == "" then
    return nil, 'expected a color ("#rrggbb", a name, or a highlight group)'
  end
  return v
end

---padding: N, [all], [vertical, horizontal], [top, horizontal, bottom], [t, r, b, l]
local function box4(v)
  if type(v) == "number" and v >= 0 and v == math.floor(v) then
    return { v, v, v, v }
  end
  if type(v) == "table" and #v >= 1 and #v <= 4 then
    local p = {}
    for i, x in ipairs(v) do
      if type(x) ~= "number" or x < 0 or x ~= math.floor(x) then
        return nil, "expected integers of at least 0"
      end
      p[i] = x
    end
    if #p == 1 then
      return { p[1], p[1], p[1], p[1] }
    elseif #p == 2 then
      return { p[1], p[2], p[1], p[2] }
    elseif #p == 3 then
      return { p[1], p[2], p[3], p[2] }
    end
    return p
  end
  return nil, "expected N or a list of 1 to 4 integers (top, right, bottom, left)"
end

---A border line style; true is single, false is none. "rich" (tables): a heavy header
---over a light body.
local BORDER = enum("single", "rounded", "heavy", "double", "dashed", "ascii", "rich", "none")
local function border(v)
  if v == true then
    return "single"
  elseif v == false then
    return "none"
  end
  return BORDER(v)
end

---A track list or a string of tracks (kept as written; layout parses it).
local function tracks(v)
  if type(v) == "number" or type(v) == "string" or type(v) == "table" then
    return v
  end
  return nil, "expected a number, a string or a list of tracks"
end

local function grid_line(v)
  if type(v) == "number" and v >= 1 and v == math.floor(v) then
    return v
  end
  if type(v) == "string" then
    local a = v:match("^(%d+)$")
    local span = v:match("^span%s+(%d+)$")
    local b, c = v:match("^(%d+)%s*/%s*span%s+(%d+)$")
    local e = v:match("^(%d+)%s*/%s*%-1$") -- to the last line
    local ok = (a and tonumber(a) >= 1)
      or (span and tonumber(span) >= 1)
      or (b and tonumber(b) >= 1 and tonumber(c) >= 1)
      or (e and tonumber(e) >= 1)
    if ok then
      return v
    end
  end
  return nil, 'expected N, "span N", "N / span M" or "N / -1" (N, M at least 1)'
end

local function list_of_strings(v)
  if type(v) == "table" then
    for _, x in ipairs(v) do
      if type(x) ~= "string" then
        return nil, "expected a list of strings"
      end
    end
    return v
  end
  return nil, "expected a list of strings"
end

---@class dbdash.css.Property
---@field inherited boolean
---@field initial any
---@field parse fun(v: any): any, string?
---@field damage "repaint"|"relayout"|"rebuild"

---@type table<string, dbdash.css.Property>
M.list = {
  -- colors and glyphs
  ["color"] = { inherited = true, initial = nil, parse = color, damage = "repaint" },
  ["background-color"] = { inherited = false, initial = nil, parse = color, damage = "repaint" },
  ["font-weight"] = {
    inherited = true,
    initial = "normal",
    parse = enum("normal", "bold"),
    damage = "repaint",
  },
  ["font-style"] = {
    inherited = true,
    initial = "normal",
    parse = enum("normal", "italic"),
    damage = "repaint",
  },
  ["text-decoration"] = {
    inherited = false,
    initial = "none",
    parse = enum("none", "underline", "undercurl", "line-through"),
    damage = "repaint",
  },
  ["palette"] = { inherited = true, initial = "theme", parse = string_value, damage = "repaint" },
  -- display and generated content
  ["display"] = {
    inherited = false,
    initial = "block",
    parse = enum("block", "none"),
    damage = "rebuild",
  },
  ["content"] = { inherited = false, initial = nil, parse = string_value, damage = "relayout" },
  -- text
  ["text-align"] = {
    inherited = true,
    initial = "start",
    parse = enum("start", "left", "center", "right"),
    damage = "relayout",
  },
  ["vertical-align"] = {
    inherited = false,
    initial = "top",
    parse = enum("top", "middle", "bottom"),
    damage = "relayout",
  },
  ["white-space"] = {
    inherited = true,
    initial = "normal",
    parse = enum("normal", "nowrap"),
    damage = "relayout",
  },
  ["word-break"] = {
    inherited = true,
    initial = "normal",
    parse = enum("normal", "break-all"),
    damage = "relayout",
  },
  ["text-overflow"] = {
    inherited = false,
    initial = "ellipsis",
    parse = string_value,
    damage = "relayout",
  },
  ["line-clamp"] = { inherited = false, initial = nil, parse = int(1), damage = "relayout" },
  ["font-size"] = {
    inherited = true,
    initial = "normal",
    parse = enum("normal", "big"),
    damage = "relayout",
  },
  ["caption-side"] = {
    inherited = false,
    initial = "top",
    parse = enum("top", "bottom"),
    damage = "relayout",
  },
  -- boxes
  ["border"] = { inherited = false, initial = "none", parse = border, damage = "relayout" },
  ["border-color"] = { inherited = false, initial = nil, parse = color, damage = "repaint" },
  ["padding"] = { inherited = false, initial = { 0, 0, 0, 0 }, parse = box4, damage = "relayout" },
  ["width"] = { inherited = false, initial = nil, parse = int(1), damage = "relayout" },
  ["max-width"] = { inherited = false, initial = nil, parse = int(1), damage = "relayout" },
  ["height"] = { inherited = false, initial = nil, parse = int(1), damage = "relayout" },
  ["min-height"] = { inherited = false, initial = nil, parse = int(1), damage = "relayout" },
  -- grid container and items
  ["grid-template-columns"] = {
    inherited = false,
    initial = 1,
    parse = tracks,
    damage = "relayout",
  },
  ["grid-template-rows"] = { inherited = false, initial = nil, parse = tracks, damage = "relayout" },
  ["grid-auto-rows"] = { inherited = false, initial = "auto", parse = tracks, damage = "relayout" },
  ["grid-template-areas"] = {
    inherited = false,
    initial = nil,
    parse = list_of_strings,
    damage = "relayout",
  },
  ["column-gap"] = { inherited = false, initial = 2, parse = int(0), damage = "relayout" },
  ["row-gap"] = { inherited = false, initial = 1, parse = int(0), damage = "relayout" },
  ["grid-area"] = { inherited = false, initial = nil, parse = string_value, damage = "relayout" },
  ["grid-row"] = { inherited = false, initial = nil, parse = grid_line, damage = "relayout" },
  ["grid-column"] = { inherited = false, initial = nil, parse = grid_line, damage = "relayout" },
  ["justify-self"] = {
    inherited = false,
    initial = "stretch",
    parse = enum("start", "center", "end", "stretch"),
    damage = "relayout",
  },
  ["align-self"] = {
    inherited = false,
    initial = "start",
    parse = enum("start", "center", "end", "stretch"),
    damage = "relayout",
  },
  -- every chart (each chart type's own are custom properties it registers: M.register)
  ["renderer"] = { inherited = true, initial = nil, parse = string_value, damage = "rebuild" },
  ["canvas"] = { inherited = true, initial = nil, parse = string_value, damage = "rebuild" },
}

---The parses of values, for the owners of registered properties (render/charts/<type>).
M.syntax = {
  enum = enum,
  string = string_value,
  int = int,
  number = number,
  boolean = boolean,
  color = color,
  list_of_strings = list_of_strings,
}

-- Custom properties (CSS's --*) --------------------------------------------------------

---Whether `name` is a custom property's (starts with "--").
function M.is_custom(name)
  return type(name) == "string" and name:sub(1, 2) == "--"
end

---Check custom property definitions (CSS's @property: how a value parses, whether it
---inherits, its initial value, what a change of it damages) and add them to `into` (a
---document's properties, render/registry's of a realm). Owners that share one give the
---same definition; another definition of a name in `into` is an error.
---@param defs table<string, dbdash.css.Property>
---@param into table<string, dbdash.css.Property>? (default: a new table)
---@return table<string, dbdash.css.Property> into
function M.define(defs, into)
  into = into or {}
  for name, def in pairs(defs) do
    if not M.is_custom(name) or not name:match("^%-%-[%w_-]+$") then
      error(("custom property '%s': its name must be --<name>"):format(tostring(name)), 0)
    end
    if type(def) ~= "table" or type(def.parse) ~= "function" or not M.DAMAGE[def.damage] then
      error(
        ("custom property '%s': expected { inherited, initial, parse, damage }"):format(name),
        0
      )
    end
    local had = into[name]
    if had and had ~= def then
      local same = had.parse == def.parse
        and had.inherited == def.inherited
        and had.damage == def.damage
        and vim.deep_equal(had.initial, def.initial)
      if not same then
        error(("custom property '%s' is registered twice, differently"):format(name), 0)
      end
    end
    into[name] = had or def
  end
  return into
end

---A var() reference (CSS's var(--name, fallback)) as a declared value.
---@class dbdash.css.Var
---@field var string the custom property
---@field fallback any its value when the property has none
local Var = {}
Var.__index = Var
M.Var = Var

---A fallback as written: a number, true / false, a quoted or bare string.
local function scalar(s)
  s = vim.trim(s)
  if tonumber(s) then
    return tonumber(s)
  elseif s == "true" or s == "false" then
    return s == "true"
  end
  return s:match('^"(.*)"$') or s:match("^'(.*)'$") or s
end

---The var() of a declared value, nil when it is none; an error when it is a malformed one.
---@return dbdash.css.Var? ref, string? err
local function parse_var(v)
  if type(v) ~= "string" or not v:match("^%s*var%(") then
    return nil
  end
  local name, rest = v:match("^%s*var%(%s*(%-%-[%w_-]+)%s*(.-)%)%s*$")
  if not name or (rest ~= "" and rest:sub(1, 1) ~= ",") then
    return nil, "expected var(--name) or var(--name, fallback)"
  end
  local r = { var = name }
  if rest ~= "" then
    r.fallback = scalar(rest:sub(2))
  end
  local ref = setmetatable(r, Var) ---@type dbdash.css.Var
  return ref, nil
end

---Whether a declared value is a var().
function M.is_var(v)
  return getmetatable(v) == Var
end

-- CSS-wide keywords: any property may be `inherit` (its parent's value) or `initial`
M.KEYWORDS = { inherit = true, initial = true }

---Parse a declared value of `name`: a base property's by its parse; a custom property's as
---written (a registered one's is parsed with the computed style, and checked by M.check);
---either may be a var() or a CSS-wide keyword (kept as written: css/style.lua computes it).
---@return any value, string? err
function M.parse(name, v)
  local p = M.list[name]
  if not p and not M.is_custom(name) then
    return nil, ("unknown property '%s'"):format(name)
  end
  v = nn(v)
  if v == nil then
    return nil, ("'%s' needs a value"):format(name)
  end
  if M.KEYWORDS[v] then
    return v
  end
  local ref, err = parse_var(v)
  if err then
    return nil, err
  elseif ref then
    return ref
  end
  if not p then
    return v
  end
  return p.parse(v)
end

---The definition of property `name`: a base one, else one of `props` (a document's
---registered properties); nil for an unregistered custom property.
---@param props table<string, dbdash.css.Property>?
---@return dbdash.css.Property?
function M.get(name, props)
  return M.list[name] or (props and props[name])
end

---The value of a property of `props` (registered) from a value as written (cached), nil
---and the error when it does not parse.
local parsed = setmetatable({}, { __mode = "k" })
function M.value(name, v, props)
  local def = M.get(name, props)
  if not def or M.KEYWORDS[v] then
    return v
  end
  if type(v) == "table" then
    return def.parse(v)
  end
  local cache = parsed[def]
  if not cache then
    cache = {}
    parsed[def] = cache
  end
  local hit = cache[v]
  if hit == nil then
    local ok, err = def.parse(v)
    hit = { ok, err }
    cache[v] = hit
  end
  return hit[1], hit[2]
end

---The first value of a property of `props` (registered) in `rules` that does not parse, as
---parser.sheet reports one: { key, property, message }.
---@param rules dbdash.css.Rule[]?
---@param props table<string, dbdash.css.Property>
---@return { key: string, property: string, message: string }?
function M.check(rules, props)
  for _, r in ipairs(rules or {}) do
    for name, v in pairs(r.decls) do
      if props[name] and not M.is_var(v) then
        local ok, err = M.value(name, v, props)
        if ok == nil and err then
          return { key = r.key, property = name, message = ("%s: %s"):format(name, err) }
        end
      end
    end
  end
end

---The damage level (a number of M.DAMAGE) of a change of `name` (an unregistered custom
---property's: rebuild, what reads it is not known).
function M.damage(name, props)
  local p = M.get(name, props)
  return p and M.DAMAGE[p.damage] or M.DAMAGE.rebuild
end

---Property names, sorted (for completion and documentation): the base ones and those of
---`props` (a document's registered ones).
---@param props table<string, dbdash.css.Property>?
function M.names(props)
  local out = vim.tbl_keys(M.list)
  vim.list_extend(out, vim.tbl_keys(props or {}))
  table.sort(out)
  return out
end

return M
