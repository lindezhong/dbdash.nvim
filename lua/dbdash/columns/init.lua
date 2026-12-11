-- The columns of a panel (:help dbdash-columns): `columns`, an ordered mapping from a real
-- column name to its definition, one model for tables, forms and charts. A definition has
-- properties of groups:
--   role        role (one or a list: the parts the column plays in its chart), of (the
--               column an error role belongs to)
--   name        label
--   value       type (its field type), format, unit, decimals, prefix, no_value, mappings,
--               thresholds, thresholds_below, options, min, max
--   input       key, readonly, required, default, placeholder, step, minlength, maxlength,
--               pattern, title, datalist, multiple, unchecked, autocomplete, disabled,
--               tabindex
--   view        hidden (true or a template), sortable, filter (args.<name>), width, height,
--               align, display
--   chart       those of one chart type (its `column_props`: mark, stack_group, ...)
-- A column of the result without a definition has the defaults: shown, not editable, no
-- role. resolve() joins the definitions to a result: each column with its position, its
-- logical type and its field type.
local nn = require("dbdash.util.null").nn

local M = {}

-- Field types (HTML's input types a column may be edited as).
M.FIELD_TYPES = {
  text = true,
  textarea = true,
  password = true,
  number = true,
  range = true,
  date = true,
  time = true,
  ["datetime-local"] = true,
  email = true,
  url = true,
  select = true,
  checkbox = true,
  radio = true,
}

-- The field type of each logical type (a column without `type`).
local BY_LOGICAL = {
  integer = "number",
  number = "number",
  decimal = "number",
  boolean = "checkbox",
  date = "date",
  time = "time",
  datetime = "datetime-local",
  json = "textarea",
  array = "textarea",
}

M.DISPLAYS = {
  "color-text",
  "color-background",
  "gauge",
  "lcd-gauge",
  "gradient-gauge",
  "sparkline",
  "json",
  "pill",
}

---@class dbdash.Column a column's definition (checked)
---@field name string the column's name (the result's)
---@field implicit boolean? not in `columns` (a default: shown, cannot change)
---@field roles string[] the parts it plays in its chart (role)
---@field of string? the column an error role belongs to
---@field label string? its name as shown
---@field type string? its field type, as written
---@field options dbdash.form.Option[]? fixed options
---@field options_query { query: string, params: string[] }? options from a query
---@field datalist dbdash.form.Option[]? suggestions
---@field datalist_query { query: string, params: string[] }? suggestions from a query
---@field key boolean? part of the key that finds a row
---@field readonly boolean?
---@field hidden boolean|string|nil true, or a template (true: hidden)
---@field sortable boolean
---@field filter string? the argument its filter sets (the name after args.)
---@field raw table the definition as written
---@field path string where it is (messages)

---@return nil
local function fail(path, msg, ...)
  error({ path = path, message = msg:format(...) }, 0)
end

---Options as written (def[key]: options, datalist): values, { value, label }, { group,
---options }; or a query { query, params }.
---@return dbdash.form.Option[]? options, { query: string, params: string[] }? query
function M.options(def, path, key)
  local o = nn(def[key])
  path = path .. "." .. key
  if o == nil then
    return nil
  end
  if type(o) == "table" and not vim.islist(o) then
    local params = nn(o.params) or {}
    if type(nn(o.query)) ~= "string" or type(params) ~= "table" then
      fail(path, "a list, or { query, params }")
    end
    return nil, { query = o.query, params = params }
  end
  if type(o) ~= "table" then
    fail(path, "a list, or { query, params }")
  end
  local out = {}
  local function add(v, group, at)
    if type(v) == "table" and nn(v.group) ~= nil then
      if group then
        fail(at, "a group inside a group")
      end
      for k, x in ipairs(nn(v.options) or {}) do
        add(x, tostring(v.group), at .. ".options[" .. k .. "]")
      end
    elseif type(v) == "table" then
      local value = nn(v.value)
      if value == nil then
        fail(at, "an option is a value, { value, label } or { group, options }")
      end
      out[#out + 1] = { value = value, label = tostring(nn(v.label) or value), group = group }
    else
      out[#out + 1] = { value = v, label = tostring(v), group = group }
    end
  end
  for k, v in ipairs(o) do
    add(v, nil, path .. "[" .. k .. "]")
  end
  return out
end

local function is_int(v)
  return type(v) == "number" and v == math.floor(v)
end

-- Each property's check: nil when the value is right, else what it must be.
local CHECKS = {
  role = function(v)
    if type(v) == "string" then
      return
    end
    if type(v) ~= "table" or not vim.islist(v) or #v == 0 then
      return "a role or a list of roles"
    end
    for _, r in ipairs(v) do
      if type(r) ~= "string" then
        return "a role or a list of roles"
      end
    end
  end,
  of = "string",
  label = "string",
  type = function(v)
    if not M.FIELD_TYPES[v] then
      local names = vim.tbl_keys(M.FIELD_TYPES)
      table.sort(names)
      return "a field type: " .. table.concat(names, ", ")
    end
  end,
  format = "string",
  unit = "string",
  decimals = function(v)
    if not is_int(v) or v < 0 or v > 20 then
      return "an integer from 0 to 20"
    end
  end,
  prefix = "string",
  no_value = "string",
  mappings = "list",
  thresholds = "list",
  thresholds_below = "boolean",
  options = "options",
  datalist = "options",
  min = { "number", "string" },
  max = { "number", "string" },
  key = "boolean",
  readonly = "boolean",
  required = "boolean",
  default = "any",
  placeholder = "any",
  step = function(v)
    if not (type(v) == "number" and v > 0) and v ~= "any" then
      return 'a number above 0, or "any"'
    end
  end,
  minlength = "count",
  maxlength = "count",
  pattern = function(v)
    if type(v) ~= "string" then
      return "a regular expression (a string)"
    end
    local _, err = require("dbdash.util.ecma_regex").get(v)
    return err
  end,
  title = "string",
  multiple = "boolean",
  unchecked = "any",
  autocomplete = "boolean",
  disabled = "boolean",
  tabindex = function(v)
    if not is_int(v) then
      return "an integer"
    end
  end,
  hidden = function(v)
    if type(v) == "boolean" then
      return
    elseif type(v) ~= "string" then
      return "true, false or a template"
    end
    local ok, e = pcall(require("dbdash.template").compile, v)
    if not ok then
      return type(e) == "table" and rawget(e, "message") or tostring(e)
    end
  end,
  sortable = "boolean",
  filter = function(v)
    if type(v) ~= "string" or not v:match("^args%.[%a_][%w_]*$") then
      return "args.<name>: the argument its filter sets"
    end
  end,
  width = "positive",
  height = "positive",
  align = function(v)
    if v ~= "left" and v ~= "center" and v ~= "right" then
      return "left, center or right"
    end
  end,
  display = function(v)
    if not vim.tbl_contains(M.DISPLAYS, v) then
      return "one of " .. table.concat(M.DISPLAYS, ", ")
    end
  end,
}

-- What a named check takes.
local KINDS = {
  string = function(v)
    return type(v) == "string", "a string"
  end,
  number = function(v)
    return type(v) == "number", "a number"
  end,
  boolean = function(v)
    return type(v) == "boolean", "true or false"
  end,
  list = function(v)
    return type(v) == "table" and vim.islist(v), "a list"
  end,
  count = function(v)
    return is_int(v) and v >= 0, "an integer of at least 0"
  end,
  positive = function(v)
    return is_int(v) and v >= 1, "an integer of at least 1"
  end,
  any = function()
    return true, ""
  end,
  options = function()
    return true, "" -- (M.options checks them)
  end,
}

---What is wrong with `v` as property `prop` (check: a kind, a list of kinds or a function),
---or nil.
local function wrong(check, v)
  if type(check) == "function" then
    return check(v)
  end
  local kinds = type(check) == "table" and check or { check }
  local said = {}
  for _, k in ipairs(kinds) do
    local ok, what = KINDS[k](v)
    if ok then
      return nil
    end
    said[#said + 1] = what
  end
  return table.concat(said, " or ")
end

---The roles of a definition, as a list.
local function roles_of(v)
  v = nn(v)
  if v == nil then
    return {}
  end
  return type(v) == "string" and { v } or vim.deepcopy(v)
end

---One definition, checked. `props` are the chart type's own properties (name: check).
---@return dbdash.Column
local function column(name, def, path, props)
  if def == nil or def == vim.NIL then
    def = {}
  end
  if type(def) ~= "table" or vim.islist(def) and next(def) ~= nil then
    fail(path, "a column's definition is a mapping of its properties")
  end
  for k, v in pairs(def) do
    local check = CHECKS[k] or props[k]
    if check == nil then
      local known = vim.list_extend(vim.tbl_keys(CHECKS), vim.tbl_keys(props))
      table.sort(known)
      fail(
        path .. "." .. tostring(k),
        "unknown property '%s' (known: %s)",
        k,
        table.concat(known, ", ")
      )
    end
    local why = v ~= vim.NIL and wrong(check, v) or nil
    if why then
      fail(path .. "." .. k, "%s is %s", k, why)
    end
  end
  local c = {
    name = name,
    roles = roles_of(def.role),
    of = nn(def.of),
    label = nn(def.label),
    type = nn(def.type),
    key = nn(def.key),
    readonly = nn(def.readonly),
    hidden = nn(def.hidden),
    sortable = nn(def.sortable) == true,
    filter = nn(def.filter) and def.filter:sub(6) or nil,
    raw = def,
    path = path,
  }
  c.options, c.options_query = M.options(def, path, "options")
  c.datalist, c.datalist_query = M.options(def, path, "datalist")
  if (c.type == "select" or c.type == "radio") and not (c.options or c.options_query) then
    fail(path .. ".options", "a %s has options", c.type)
  end
  return c
end

---The roles a chart type plays its columns in: `roles` { name = { required, multi, of } }
---(required: true, or a function of the show: true when the show needs it); `role_sets`
---alternatives of which one must be there whole ({ { "path" }, { "id", "parent" } }: path,
---or id and parent).
---@param t dbdash.render.ChartType?
---@param show table the show as written
local function check_roles(list, t, chart, path, show)
  local roles = t and t.roles or {}
  local by = {}
  for _, c in ipairs(list) do
    for _, r in ipairs(c.roles) do
      local spec = roles[r]
      if not spec then
        local known = vim.tbl_keys(roles)
        table.sort(known)
        fail(
          c.path .. ".role",
          "chart type '%s' has no role '%s'%s",
          chart,
          r,
          #known > 0 and (" (its roles: " .. table.concat(known, ", ") .. ")") or ""
        )
      end
      by[r] = by[r] or {}
      table.insert(by[r], c)
      if spec.of and not c.of then
        fail(c.path .. ".of", "role '%s' needs `of`: the column it belongs to", r)
      end
    end
    if c.of ~= nil then
      local found = false
      for _, o in ipairs(list) do
        found = found or o.name == c.of
      end
      if not found then
        fail(c.path .. ".of", "'%s' is not a column of `columns`", c.of)
      end
    end
  end
  for r, spec in pairs(roles) do
    local cols = by[r] or {}
    if not spec.multi and #cols > 1 then
      fail(cols[2].path .. ".role", "role '%s' is one column's (%s has it)", r, cols[1].name)
    end
    local required = spec.required
    if type(required) == "function" then
      required = required(show) == true
    end
    if required == true and #cols == 0 then
      fail(path, "chart type '%s' needs a column with role '%s'", chart, r)
    end
  end
  local sets = t and t.role_sets
  if sets and #sets > 0 then
    local texts = {}
    for i, set in ipairs(sets) do
      local whole = true
      for _, r in ipairs(set) do
        whole = whole and by[r] ~= nil
      end
      if whole then
        return
      end
      texts[i] = table.concat(set, " and ")
    end
    fail(path, "chart type '%s' needs columns with roles %s", chart, table.concat(texts, "; or "))
  end
end

---A panel's `columns`, checked against its chart type (its `roles` and `column_props`).
---Raises { path, message }.
---@param raw table? the mapping as written
---@param path string where it is ("columns", "panels[0].columns")
---@param chart string the chart type's name
---@param t table? the chart type
---@param show table? the show as written (a role required by it)
---@return dbdash.Column[] in order
function M.validate(raw, path, chart, t, show)
  local map = require("dbdash.util.map")
  raw = nn(raw)
  local list = {}
  if raw ~= nil then
    if type(raw) ~= "table" or not map.is_map(raw) and next(raw) ~= nil and vim.islist(raw) then
      fail(path, "columns is a mapping: a column's name, its definition")
    end
    for name, def in map.pairs(raw) do
      list[#list + 1] =
        column(tostring(name), def, path .. "." .. tostring(name), t and t.column_props or {})
    end
  end
  check_roles(list, t, chart, path, show or {})
  return list
end

-- Resolving ------------------------------------------------------------------------------

---@class dbdash.ResolvedColumn
---@field name string
---@field index integer? its position in the result (nil: not one of its columns)
---@field ltype string its logical type ("unknown" when not in the result)
---@field field string its field type
---@field label string
---@field hidden boolean|string|nil
---@field roles string[]
---@field def dbdash.Column its definition (the defaults' when it has none)

---The field type of a column: its own, else by its options, else by its logical type.
function M.field_type(def, ltype)
  if def.type then
    return def.type
  elseif def.options or def.options_query then
    return "select"
  end
  return BY_LOGICAL[ltype] or "text"
end

---The definition of a column without one.
local function default(name)
  return {
    name = name,
    roles = {},
    sortable = false,
    raw = {},
    path = "columns." .. name,
    implicit = true, -- (not in `columns`: shown, cannot change)
  }
end

---A panel's columns joined to a result: those of `columns` first, in its order, then the
---other columns of the result, in its order.
---@param defs dbdash.Column[]
---@param rs dbdash.db.ResultSet?
---@return dbdash.ResolvedColumn[]
function M.resolve(defs, rs)
  local pos, out, named = {}, {}, {}
  for i, c in ipairs(rs and rs.columns or {}) do
    pos[c.name] = pos[c.name] or i
  end
  local function add(def, i)
    local ltype = i and rs and rs.columns[i].type or "unknown"
    out[#out + 1] = {
      name = def.name,
      index = i,
      ltype = ltype,
      field = M.field_type(def, ltype),
      label = def.label or def.name,
      hidden = def.hidden,
      roles = def.roles,
      def = def,
    }
  end
  for _, def in ipairs(defs or {}) do
    named[def.name] = true
    add(def, pos[def.name])
  end
  for i, c in ipairs(rs and rs.columns or {}) do
    if not named[c.name] then
      named[c.name] = true
      add(default(c.name), i)
    end
  end
  return out
end

---Is a column hidden? `hidden: true`, or its template true in `state` (the panel's
---show.column_state: Panel:show_config renders the templates over its arguments).
---@param c dbdash.ResolvedColumn
---@param state { hidden: table<string, boolean> }?
function M.is_hidden(c, state)
  if c.hidden == true then
    return true
  end
  return type(c.hidden) == "string" and state ~= nil and state.hidden[c.name] == true
end

---The columns a view shows: show.columns joined to `rs` (M.resolve), those hidden left out
---(their values are still in the rows).
---@return dbdash.ResolvedColumn[]
function M.shown(show, rs)
  local nn_ = require("dbdash.util.null").nn
  local state = nn_(show.column_state)
  return vim.tbl_filter(function(c)
    return not M.is_hidden(c, state)
  end, M.resolve(nn_(show.columns) or {}, rs))
end

---The columns of `defs` that have a filter: { column, arg } in order.
---@param defs dbdash.Column[]?
---@return { column: string, arg: string }[]
function M.filters(defs)
  local out = {}
  for _, c in ipairs(defs or {}) do
    if c.filter then
      out[#out + 1] = { column = c.name, arg = c.filter }
    end
  end
  return out
end

---A column's definition by name in `defs`, or nil.
---@param defs dbdash.Column[]?
---@return dbdash.Column?
function M.def(defs, name)
  for _, c in ipairs(defs or {}) do
    if c.name == name then
      return c
    end
  end
end

---Can a column's values change (a table's cell)? One of `columns`, not a key, not
---readonly, not bytes. Nil, or the reason it cannot.
---@param c dbdash.ResolvedColumn
---@return string? why
function M.locked(c)
  if c.def.implicit then
    return ("column %s cannot change (it is not in columns)"):format(c.name)
  elseif c.def.key then
    return ("column %s cannot change (it is a key)"):format(c.name)
  elseif c.def.readonly then
    return ("column %s cannot change (readonly)"):format(c.name)
  elseif c.ltype == "bytes" then
    return ("column %s cannot change (bytes)"):format(c.name)
  end
end

---A column as a form's field (render/charts/form: one logic for a form and a table's
---edits): its field type, its label, its definition's properties (an integer column steps
---by 1 unless it says otherwise).
---@param c dbdash.ResolvedColumn
---@return dbdash.form.Item
function M.item(c)
  local raw = c.def.raw
  if c.ltype == "integer" and raw.step == nil then
    raw = vim.tbl_extend("force", {}, raw, { step = 1 })
  end
  return {
    type = c.field,
    name = c.name,
    label = c.label,
    path = c.def.path,
    raw = raw,
    ltype = c.ltype,
    options = c.def.options,
    options_query = c.def.options_query,
    datalist = c.def.datalist,
    datalist_query = c.def.datalist_query,
  }
end

---The column of a role (the first), or nil.
---@param resolved dbdash.ResolvedColumn[]
---@return dbdash.ResolvedColumn?
function M.role(resolved, role)
  for _, c in ipairs(resolved) do
    if vim.tbl_contains(c.roles, role) then
      return c
    end
  end
end

---The columns of a role, in order.
---@return dbdash.ResolvedColumn[]
function M.roles(resolved, role)
  return vim.tbl_filter(function(c)
    return vim.tbl_contains(c.roles, role)
  end, resolved)
end

---The column of a name, or nil.
---@return dbdash.ResolvedColumn?
function M.by_name(resolved, name)
  for _, c in ipairs(resolved) do
    if c.name == name then
      return c
    end
  end
end

---The column of a role that must be in the result: its position, or an error naming the
---columns there are (a render error).
---@return integer
function M.need(resolved, role)
  local c = M.role(resolved, role)
  if not (c and c.index) then
    local in_rs = vim.tbl_filter(function(x)
      return x.index ~= nil
    end, resolved)
    table.sort(in_rs, function(a, b)
      return a.index < b.index
    end)
    local names = vim.tbl_map(function(x)
      return x.name
    end, in_rs)
    error(
      ("role '%s': %s (columns: %s)"):format(
        role,
        c and ("no column '" .. c.name .. "' in the result") or "no column has it",
        table.concat(names, ", ")
      ),
      0
    )
  end
  return c.index
end

return M
