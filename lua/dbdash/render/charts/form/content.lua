-- A form's content as DOM (HTML's <form>): form > fieldset (legend) > field, output,
-- button; then status (what the last submit said).
--   field[name][type]  label, input (the value as it shows), message (what it does not
--                      take); attributes required, disabled, readonly, checked and
--                      validity (valid | invalid: :valid, :invalid), focusable
--   output[name]       label, input (its template over `fields`)
--   button[op]         focusable; its label
-- The fields: show.fields' layout, each a column's (spec.lua). The values: the view's
-- (show.values: what one typed), else the query's first row (a column of the field's
-- name), else the field's default (evaluated: show.defaults; else as written). An empty
-- field shows its hint, muted (values.hint: its default, its placeholder, else NULL;
-- show.empty_hint: the last one). A message shows once a field was
-- changed (show.touched) or a submit tried (show.checked); errors the database gave are a
-- field's (show.errors). The form's data: { items, fields, values, invalid } (its actions
-- read them).
local content = require("dbdash.render.content")
local spec = require("dbdash.render.charts.form.spec")
local V = require("dbdash.render.charts.form.values")
local nn = require("dbdash.util.null").nn

local M = {}

function M.key(show)
  return {
    show.fields,
    show.columns,
    show.column_state,
    show.write,
    show.defaults,
    show.hints,
    show.empty_hint,
    show.values,
    show.touched,
    show.checked,
    show.errors,
    show.lookups,
    show.status,
    show.history,
    show.empty,
  }
end

---The fields as `fields` in templates (outputs, hidden conditions, links, option queries).
function M.template_fields(values)
  local map = require("dbdash.util.map")
  local R = require("dbdash.template.runtime")
  local out = map.new()
  local names = vim.tbl_keys(values)
  table.sort(names)
  for _, k in ipairs(names) do
    local v = values[k]
    map.set(out, k, type(v) == "table" and R.from_lua(v) or v)
  end
  return out
end

---A template over the fields: its text, or "!" and the error.
function M.render_template(src, values)
  local out, e = require("dbdash.template").render(src, { fields = M.template_fields(values) })
  if not out then
    return "! " .. ((e and e.message) or "template error"), true
  end
  return vim.trim(out)
end

---Whether a template's text is true (a hidden condition).
local function truthy(s)
  return s ~= "" and s ~= "false" and s ~= "False" and s ~= "0" and s ~= "none" and s ~= "None"
end

---Each field's value: the view's, the query's, the default.
---@return table<string, any>
function M.values(rs, show, fields)
  local view = nn(show.values) or {}
  local defaults = V.known(fields, nn(show.defaults), nn(show.hints))
  local row = rs and rs.rows and rs.rows[1]
  local out = {}
  for _, it in ipairs(fields) do
    local v = view[it.name]
    if v == nil and row then
      local c = rs:col_index(it.name)
      if c then
        v = row[c]
      end
    end
    if v == nil then
      v = defaults[it.name]
      if v == nil and it.type == "checkbox" then
        v = false
      end
    end
    out[it.name] = v
  end
  for _, it in ipairs(fields) do -- outputs: from the others
    if it.type == "output" then
      out[it.name] = M.render_template(it.raw.value, out)
    end
  end
  return out
end

---Options from a query's rows (show.lookups[key]: the first column the value, the second
---the label).
local function from_rows(rows)
  local out = {}
  for i, r in ipairs(type(rows) == "table" and rows or {}) do
    local v = r[1]
    out[i] = { value = v, label = tostring(r[2] == nil and v or r[2]) }
  end
  return out
end

---A field's options: its own, or its query's (show.lookups, run by view/lookups.lua).
function M.options(it, show)
  if it.options then
    return it.options
  end
  local l = nn(show.lookups)
  return from_rows(l and l[it.name])
end

---A field's suggestions: its datalist (or its query's), then the values written before
---(show.history), each once.
function M.suggestions(it, show)
  local out, seen = {}, {}
  local l = nn(show.lookups)
  local list = vim.list_extend({}, it.datalist or from_rows(l and l[it.name .. "#datalist"]))
  local h = nn(show.history)
  if nn(it.raw.autocomplete) ~= false then
    for _, v in ipairs(h and h[it.name] or {}) do
      list[#list + 1] = { value = v, label = tostring(v) }
    end
  end
  for _, o in ipairs(list) do
    local k = tostring(o.value)
    if not seen[k] then
      seen[k] = true
      out[#out + 1] = o
    end
  end
  return out
end

---The input's text: the value as it shows (passwords hidden, options by their label).
function M.shown(it, v, opts)
  if it.type == "checkbox" then
    return v == true and "[x]" or "[ ]"
  elseif it.type == "password" then
    return ("•"):rep(vim.fn.strchars(V.text(v)))
  elseif it.type == "radio" then
    local parts = {}
    for i, o in ipairs(opts) do
      parts[i] = (tostring(o.value) == tostring(v) and "(•) " or "( ) ") .. o.label
    end
    return table.concat(parts, "  ")
  elseif it.type == "select" then
    local labels = {}
    for _, x in ipairs(type(v) == "table" and v or (V.empty(v) and {} or { v })) do
      local o = V.option(opts, x)
      labels[#labels + 1] = o and o.label or tostring(x)
    end
    return table.concat(labels, ", ") .. " ▾"
  end
  return V.text(v)
end

---The fields of one item's element.
local function item_fields(it, b)
  local r = it.raw
  if it.type == "button" then
    return {
      text = it.label,
      attrs = { op = it.op, tabindex = tostring(nn(r.tabindex) or 0), label = it.label },
      data = { item = it },
    }
  end
  local v = b.values[it.name]
  local attrs = { name = it.name, type = it.type }
  local classes = {}
  if it.type ~= "output" then
    attrs.tabindex = tostring(nn(r.tabindex) or 0) -- (a positive one first: HTML's order)
    for _, k in ipairs({ "required", "disabled", "readonly" }) do
      if nn(r[k]) == true then
        attrs[k] = ""
      end
    end
    if it.type == "checkbox" and v == true then
      attrs.checked = ""
    end
    local msg = b.errors[it.name] or V.invalid(it, v, M.options(it, b.show))
    attrs.validity = msg and "invalid" or "valid"
    if b.checked or b.touched[it.name] or b.errors[it.name] then
      attrs.touched = "" -- (:user-invalid)
    end
    if msg then
      b.invalid[#b.invalid + 1] = it.name
      if b.checked or b.touched[it.name] or b.errors[it.name] then
        attrs.title = msg
        b.messages[it] = msg
      end
    end
  end
  -- hidden: not shown, its value kept; a template over the arguments (show.column_state)
  -- or the fields
  local hide = nn(r.hidden)
  local state = nn(b.show.column_state)
  if
    hide == true
    or (type(hide) == "string" and state and state.hidden[it.name])
    or (type(hide) == "string" and truthy(M.render_template(hide, b.values)))
  then
    classes[#classes + 1] = "hidden" -- (field.hidden { display: none })
  end
  return { classes = classes, attrs = attrs, data = { item = it, value = v } }
end

---The children of a field or output: label, input, message.
local function parts_of(node, it, b)
  if it.type == "button" then
    return
  end
  local v = b.values[it.name]
  local text = M.shown(it, v, M.options(it, b.show))
  local placeholder = it.type ~= "output"
    and it.type ~= "checkbox"
    and V.hint(it, v, b.defaults, b.hints, b.last)
  local kids = {
    { tag = "label", text = it.label },
    {
      tag = "input",
      text = placeholder and tostring(placeholder) or text,
      classes = placeholder and { "placeholder" } or {},
    },
  }
  if b.messages[it] then
    kids[3] = { tag = "message", text = b.messages[it] }
  end
  for _, tag in ipairs({ "label", "input", "message" }) do
    local list = {}
    for _, k in ipairs(kids) do
      if k.tag == tag then
        list[#list + 1] = k
      end
    end
    content.children(node, tag, list, function(k)
      return { text = k.text, classes = k.classes }
    end)
  end
end

---The items of a list as elements of `parent` (fieldsets nested).
local function build_items(parent, list, b)
  -- one children() per tag keeps each tag's elements in order; the renderer draws them
  -- in the items' order (data.order)
  local by_tag = {}
  for i, it in ipairs(list) do
    local tag = it.type == "fieldset" and "fieldset"
      or it.type == "button" and "button"
      or it.type == "output" and "output"
      or "field"
    by_tag[tag] = by_tag[tag] or {}
    table.insert(by_tag[tag], { it = it, order = i })
  end
  for _, tag in ipairs({ "fieldset", "field", "output", "button" }) do
    content.children(parent, tag, by_tag[tag] or {}, function(x)
      if tag == "fieldset" then
        return { data = { item = x.it, order = x.order }, attrs = { legend = x.it.legend } }
      end
      local f = item_fields(x.it, b)
      f.data.order = x.order
      return f
    end, function(node, x)
      if tag == "fieldset" then
        content.children(node, "legend", x.it.legend and { x.it.legend } or {}, function(t)
          return { text = t }
        end)
        build_items(node, x.it.fields, b)
      else
        parts_of(node, x.it, b)
      end
    end)
  end
end

---@param chart dbdash.dom.Node
---@return dbdash.dom.Node form
function M.build(chart, rs, show)
  local ok, list = pcall(spec.items, show, rs)
  if not ok then
    require("dbdash.util.error").raise("render", tostring(list))
  end
  local form = require("dbdash.css").scope(chart):part("form")
  local fields = spec.fields(list)
  local defaults, hints = V.known(fields, nn(show.defaults), nn(show.hints))
  local last = nn(show.empty_hint)
  if last == nil and nn(show.empty) ~= "" then
    last = "NULL" -- (what an empty field writes)
  end
  local b = {
    show = show,
    defaults = defaults,
    hints = hints,
    last = last,
    values = M.values(rs, show, fields),
    errors = nn(show.errors) or {},
    touched = nn(show.touched) or {},
    checked = nn(show.checked) == true,
    invalid = {},
    messages = {},
  }
  build_items(form, list, b)
  -- the queries of options and suggestions, their params bound (view/lookups.lua runs a
  -- changed one; its rows come back as show.lookups[key])
  local queries = {}
  for _, it in ipairs(fields) do
    for key, q in pairs({
      [it.name] = it.options_query,
      [it.name .. "#datalist"] = it.datalist_query,
    }) do
      local params = {}
      for i, name in ipairs(q.params) do
        local v = b.values[name]
        params[i] = (v == nil or V.empty(v)) and vim.NIL or v
      end
      queries[key] = { sql = q.query, params = params }
    end
  end
  local status = nn(show.status)
  content.children(form, "status", status and { status } or {}, function(st)
    return { text = st.text, classes = { st.kind or "info" } }
  end)
  content.set(form, {
    data = {
      items = list,
      fields = fields,
      values = b.values,
      invalid = b.invalid,
      queries = next(queries) and queries or nil,
    },
  })
  return form
end

return M
