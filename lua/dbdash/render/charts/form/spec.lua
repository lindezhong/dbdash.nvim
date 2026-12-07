-- A form's fields (ARCHITECTURE.md#events; HTML's <form>): show.fields, a list of items each
-- of a `type`:
--   text, textarea, password, number, range, date, time, datetime-local, email, url,
--   select (options, multiple), checkbox (unchecked), radio (options), hidden
--                   a field: name, label, default, placeholder, readonly, disabled,
--                   required, min, max, step, minlength, maxlength, pattern, datalist,
--                   hidden (a template: true hides it)
--   output          a value computed from the others: value, a template over `fields`
--   fieldset        legend and fields (a group of them, nested)
--   button          label and what it does: op (insert, update, delete: the panel's
--                   edit.table, its rows found by edit.key; exec: stmt and params; reset),
--                   returning, confirm, message; or a link (set, open, url: templates
--                   over `fields`)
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
  hidden = true,
}

M.OPS = { insert = true, update = true, delete = true, exec = true, reset = true }

---@class dbdash.form.Option
---@field value any
---@field label string
---@field group string?

---@class dbdash.form.Item
---@field type string
---@field name string? a field's, an output's
---@field label string?
---@field path string where it is in show.fields (messages)
---@field fields dbdash.form.Item[]? a fieldset's
---@field legend string?
---@field options dbdash.form.Option[]? a select's, a radio's (fixed ones)
---@field options_query { query: string, params: string[] }? options from a query
---@field datalist dbdash.form.Option[]? suggestions
---@field datalist_query { query: string, params: string[] }? suggestions from a query
---@field op string? a button's
---@field link table? a button's link (set, open, url)
---@field raw table the item as written

---@return nil
local function fail(path, msg, ...)
  error(path .. ": " .. msg:format(...), 0)
end

---Options as written (item[key]: options, datalist): values, { value, label }, { group,
---options }; or a query { query, params }.
local function options(item, path, key)
  local o = nn(item[key])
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

---A button's action: an op, or a link.
local function button(item, it, path)
  it.label = tostring(nn(item.label) or nn(item.op) or "Submit")
  local op = nn(item.op)
  if op ~= nil then
    if not M.OPS[op] then
      fail(path .. ".op", "insert, update, delete, exec or reset, not %s", tostring(op))
    end
    it.op = op
    if op == "exec" and type(nn(item.stmt)) ~= "string" then
      fail(path .. ".stmt", "exec runs a statement: stmt")
    end
    return
  end
  for _, k in ipairs({ "set", "open", "url" }) do
    if nn(item[k]) ~= nil then
      it.link = { [k] = item[k], args = nn(item.args) }
      return
    end
  end
  fail(path, "a button has an op (insert, update, delete, exec, reset) or a link (set, open, url)")
end

---The items of a list (show.fields, a fieldset's fields), checked. Raises a message.
---@return dbdash.form.Item[]
local function items(list, path, names)
  if type(list) ~= "table" or not vim.islist(list) then
    fail(path, "a list of fields")
  end
  local out = {}
  for i, item in ipairs(list) do
    local at = ("%s[%d]"):format(path, i)
    if type(item) ~= "table" then
      fail(at, "a field is a mapping: { name, type, ... }")
    end
    local t = nn(item.type) or "text"
    local it = { type = t, path = at, raw = item }
    if t == "fieldset" then
      it.legend = nn(item.legend) and tostring(item.legend) or nil
      it.fields = items(nn(item.fields) or {}, at .. ".fields", names)
    elseif t == "button" then
      button(item, it, at)
    elseif M.INPUTS[t] or t == "output" then
      local name = nn(item.name)
      if type(name) ~= "string" or name == "" then
        fail(at .. ".name", "a field has a name")
      end
      ---@cast name string
      if names[name] and not name:find("%[%]$") then
        fail(at .. ".name", "'%s' is the name of another field", name)
      end
      names[name] = true
      it.name = name
      it.label = tostring(nn(item.label) or name)
      if t == "output" and type(nn(item.value)) ~= "string" then
        fail(at .. ".value", "an output's value is a template over fields")
      end
      it.datalist, it.datalist_query = options(item, at, "datalist")
      if t == "select" or t == "radio" then
        it.options, it.options_query = options(item, at, "options")
        if not (it.options or it.options_query) then
          fail(at .. ".options", "a %s has options", t)
        end
      end
      local pattern = nn(item.pattern)
      if pattern ~= nil then
        local _, perr = require("dbdash.util.ecma_regex").get(tostring(pattern))
        if perr then
          fail(at .. ".pattern", "%s", perr)
        end
      end
    else
      fail(at .. ".type", "unknown field type '%s'", tostring(t))
    end
    out[#out + 1] = it
  end
  return out
end

---show.fields, checked: the form's items. Raises a message.
---@return dbdash.form.Item[]
function M.items(show)
  local f = nn(show.fields)
  if f == nil then
    error("show.fields: a form has fields", 0)
  end
  local list = items(f, "show.fields", {})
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
