-- A form's layout (ARCHITECTURE.md#events; HTML's <form>): show.fields, a list of
--   <column>        a field: a column's name; its definition is the column's (the panel's
--                   columns: type, label, default, placeholder, readonly, disabled,
--                   required, min, max, step, minlength, maxlength, pattern, options,
--                   datalist, multiple, unchecked, hidden; its type else its logical
--                   type's: columns.field_type)
--   output          a value computed from the others: name, label, value (a template over
--                   `fields`)
--   fieldset        legend and fields (a group of them, nested)
--   button          label and what it does (render/buttons.lua): op (insert, update,
--                   delete, exec, reset), a link (set, open, url) or a global action
-- Without show.fields: a field per column (the panel's columns, then the result's), and a
-- button: Save (update) with a row read and a key, else Add (insert); none without write.
-- Options are values, { value, label } or { group, options } (HTML's <optgroup>), or a
-- query ({ query, params }: its rows' first column the value, the second the label;
-- params the fields bound to its placeholders: it runs again when one changes, a cascade).
-- A text field's `datalist` suggests values the same ways; values written before are
-- suggested too (autocomplete: false: not).
local nn = require("dbdash.util.null").nn

local M = {}

M.INPUTS = {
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

---@class dbdash.form.Option
---@field value any
---@field label string
---@field group string?

---@class dbdash.form.Item
---@field type string
---@field name string? a field's, an output's
---@field label string?
---@field path string where it is (show.fields, columns.<name>: messages)
---@field fields dbdash.form.Item[]? a fieldset's
---@field legend string?
---@field options dbdash.form.Option[]? a select's, a radio's (fixed ones)
---@field options_query { query: string, params: string[] }? options from a query
---@field datalist dbdash.form.Option[]? suggestions
---@field datalist_query { query: string, params: string[] }? suggestions from a query
---@field op string? a button's
---@field link table? a button's link (set, open, url)
---@field action string? a button's global action
---@field raw table the item as written
---@field ltype string? a column's logical type (a column's field: columns.item)

---@return nil
local function fail(path, msg, ...)
  error(path .. ": " .. msg:format(...), 0)
end

---A column's field: its definition's (columns.item), checked as a field. Raises a message.
---@param c dbdash.ResolvedColumn
---@return dbdash.form.Item
local function column_field(c, at)
  local it = require("dbdash.columns").item(c)
  if not M.INPUTS[it.type] then
    fail(c.def.path .. ".type", "unknown field type '%s'", tostring(it.type))
  end
  if (it.type == "select" or it.type == "radio") and not (it.options or it.options_query) then
    fail(c.def.path .. ".options", "a %s has options", it.type)
  end
  it.path = at
  return it
end

---The items of a list (show.fields, a fieldset's fields), checked: a column's name its
---field (`cols`: the columns by name). Raises a message.
---@return dbdash.form.Item[]
local function items(list, path, names, cols)
  if type(list) ~= "table" or not vim.islist(list) then
    fail(path, "a list: column names, outputs, fieldsets and buttons")
  end
  local out = {}
  local function named(name, at)
    if names[name] and not name:find("%[%]$") then
      fail(at, "'%s' is the name of another field", name)
    end
    names[name] = true
  end
  for i, item in ipairs(list) do
    local at = ("%s[%d]"):format(path, i)
    local t = type(item) == "table" and nn(item.type) or nil
    if type(item) == "string" then
      local c = cols[item]
      if not c then
        fail(at, "no column '%s': a field is a column (columns.%s: {})", item, item)
      end
      named(item, at)
      out[#out + 1] = column_field(c, at)
    elseif type(item) ~= "table" then
      fail(at, "a column's name, or an output, a fieldset or a button")
    elseif t == "fieldset" then
      out[#out + 1] = {
        type = t,
        path = at,
        raw = item,
        legend = nn(item.legend) and tostring(item.legend) or nil,
        fields = items(nn(item.fields) or {}, at .. ".fields", names, cols),
      }
    elseif t == "button" then
      local it = { type = t, path = at, raw = item }
      require("dbdash.render.buttons").parse(item, it, at)
      out[#out + 1] = it
    elseif t == "output" then
      local name = nn(item.name)
      if type(name) ~= "string" or name == "" then
        fail(at .. ".name", "an output has a name")
      end
      ---@cast name string
      named(name, at .. ".name")
      if type(nn(item.value)) ~= "string" then
        fail(at .. ".value", "an output's value is a template over fields")
      end
      local label = nn(item.label)
      out[#out + 1] =
        { type = t, path = at, raw = item, name = name, label = tostring(label or name) }
    else
      local name = nn(item.name)
      fail(
        at,
        "a field is a column's name; its definition goes in columns (columns.%s: { ... })",
        type(name) == "string" and name or "<name>"
      )
    end
  end
  return out
end

---The fields of a form without show.fields: a field per column, then its button (Save
---with a row read and a key, else Add; none without write).
local function auto(resolved, show, rs)
  local list = {}
  for _, c in ipairs(resolved) do
    list[#list + 1] = c.name
  end
  local w = nn(show.write)
  if w and (w.table or w.handler) then
    local row = rs and rs.rows and rs.rows[1]
    list[#list + 1] = (row and w.key) and { type = "button", label = "Save", op = "update" }
      or { type = "button", label = "Add", op = "insert" }
  end
  return list
end

---The form's items, checked: its layout (show.fields, else one of its columns), each field
---a column's (show.columns joined to `rs`: columns.resolve). Raises a message.
---@param rs dbdash.db.ResultSet? its result (its columns' logical types; nil: unknown)
---@return dbdash.form.Item[]
function M.items(show, rs)
  local C = require("dbdash.columns")
  local resolved = C.resolve(nn(show.columns) or {}, rs)
  local cols = {}
  for _, c in ipairs(resolved) do
    cols[c.name] = c
  end
  local f = nn(show.fields)
  local list = items(f == nil and auto(resolved, show, rs) or f, "show.fields", {}, cols)
  local empty = nn(show.empty)
  if empty ~= nil and empty ~= "null" and empty ~= "" then
    error('show.empty is null or "" (what an empty field writes)', 0)
  end
  return list
end

---Every field and output, in order (inside fieldsets too).
---@return dbdash.form.Item[]
function M.fields(list, out)
  out = out or {}
  for _, it in ipairs(list) do
    if it.fields then
      M.fields(it.fields, out)
    elseif it.name then
      out[#out + 1] = it
    end
  end
  return out
end

---Every button, in order.
---@return dbdash.form.Item[]
function M.buttons(list, out)
  out = out or {}
  for _, it in ipairs(list) do
    if it.fields then
      M.buttons(it.fields, out)
    elseif it.type == "button" then
      out[#out + 1] = it
    end
  end
  return out
end

return M
