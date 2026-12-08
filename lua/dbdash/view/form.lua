-- Filling in and submitting a form (ARCHITECTURE.md#events): what one types and picks is
-- the panel's view state (p.style: values, touched, checked, errors, status: the show its
-- form is built from); a button writes the values (an insert, an update, a delete, a
-- statement: Panel:write, one transaction; with `confirm` a dialog shows the statements
-- first) or follows a link with them (`fields`). After a write the panels of
-- show.after.refresh query again, the form shows its query's row (or its defaults) again
-- unless show.after.keep, and `returning` columns set arguments; an error the database
-- gives is the field's it names, else the form's status.
local V = require("dbdash.render.charts.form.values")
local C = require("dbdash.render.charts.form.content")
local notifier = require("dbdash.view.notifier")
local nn = require("dbdash.util.null").nn

local M = {}

---Change the view state (name -> value) and draw it again.
local function set(d, p, changes)
  for k, v in pairs(changes) do
    p.style[k] = v ~= vim.NIL and v or nil
  end
  d:commit()
  require("dbdash.view.dashboard").redraw(d)
end

---The form element of a panel.
local function form_of(p)
  local content = require("dbdash.render.content")
  return p.chart_node and content.root(p.chart_node)
end

---Set a field's value (it was touched).
local function put(d, p, name, v)
  local values = vim.deepcopy(p.style.values or {})
  local touched = vim.deepcopy(p.style.touched or {})
  local errors = vim.deepcopy(p.style.errors or {})
  values[name], touched[name], errors[name] = v, true, nil
  set(d, p, { values = values, touched = touched, errors = errors, status = vim.NIL })
end

---A field's options as shown.
local function options(p, it)
  return C.options(it, p:show_config())
end

---<CR> on a field: a checkbox toggles, an option is picked, else its value is asked for
---in a dialog (its text as typed, its lines too; empty: its placeholder shows).
function M.edit(d, p, field)
  local it, v = field.data.item, field.data.value
  if nn(it.raw.readonly) == true or nn(it.raw.disabled) == true then
    return notifier.warn(it.label .. " cannot change")
  end
  if it.type == "checkbox" then
    return put(d, p, it.name, v ~= true)
  end
  if (it.type == "select" and nn(it.raw.multiple) ~= true) or it.type == "radio" then
    local opts = options(p, it)
    return vim.ui.select(opts, {
      prompt = it.label,
      format_item = function(o)
        return (o.group and (o.group .. ": ") or "") .. o.label
      end,
    }, function(o)
      if o then
        put(d, p, it.name, o.value)
      end
    end)
  end
  M.ask(d, p, it, v)
end

---A field's value asked for in a dialog.
function M.ask(d, p, it, v)
  require("dbdash.view.dialog").open({
    title = it.label,
    fields = {
      {
        name = it.name,
        label = it.label,
        value = V.text(v),
        placeholder = nn(it.raw.placeholder) ~= nil and tostring(nn(it.raw.placeholder)) or nil,
      },
    },
    -- its suggestions: <C-x><C-o> (its datalist, the values written before)
    complete = vim.tbl_map(function(o)
      return V.text(o.value)
    end, C.suggestions(it, p:show_config())),
    buttons = { { name = "submit", label = "OK" }, { name = "close", label = "Cancel" } },
    on_submit = function(values)
      local text = values[it.name]
      local nv
      if it.type == "select" then -- (multiple) the options by commas
        nv = {}
        for x in tostring(text == vim.NIL and "" or text):gmatch("[^,]+") do
          local o = V.option(options(p, it), vim.trim(x))
          nv[#nv + 1] = o and o.value or vim.trim(x)
        end
      else
        nv = V.parse(it, text == vim.NIL and "" or text)
      end
      put(d, p, it.name, nv)
    end,
  })
end

---<Space> on a field: a checkbox toggles, a select or radio takes its next option; another
---field is edited.
function M.toggle(d, p, field)
  local it, v = field.data.item, field.data.value
  if (it.type == "select" and nn(it.raw.multiple) ~= true) or it.type == "radio" then
    if nn(it.raw.readonly) == true or nn(it.raw.disabled) == true then
      return notifier.warn(it.label .. " cannot change")
    end
    local opts = options(p, it)
    local at = 0
    for i, o in ipairs(opts) do
      if tostring(o.value) == tostring(v) then
        at = i
      end
    end
    local o = opts[at % #opts + 1]
    if o then
      put(d, p, it.name, o.value)
    end
    return
  end
  M.edit(d, p, field)
end

---<C-r>: the form as its query and defaults have it.
function M.reset(d, p)
  set(d, p, {
    values = vim.NIL,
    touched = vim.NIL,
    checked = vim.NIL,
    errors = vim.NIL,
    status = vim.NIL,
  })
end

---The operation of a button, or an error message.
---@return dbdash.db.WriteOp?, string?
function M.op(p, item, form)
  local show = p:show_config()
  local raw = item.raw
  local edit = p.cfg.edit or {}
  local tbl = edit.table
  local fields, values = form.data.fields, form.data.values
  if item.op == "exec" then
    local params = {}
    for i, name in ipairs(nn(raw.params) or {}) do
      local row = V.encode(fields, values, show, { [name] = true })
      params[i] = row[name] == nil and vim.NIL or row[name]
    end
    return { op = "exec", stmt = raw.stmt, params = params }
  end
  if not tbl then
    return nil, "a form writes the panel's edit.table"
  end
  local row = V.encode(fields, values, show)
  if item.op == "insert" then
    local returning = nn(raw.returning)
    return {
      op = "insert",
      table = tbl,
      row = row,
      returning = returning and vim.tbl_keys(returning),
    }
  end
  local key, rest = {}, {}
  local is_key = {}
  for _, k in ipairs(edit.key or {}) do
    is_key[k] = true
    key[k] = row[k] == nil and vim.NIL or row[k]
  end
  for k, v in pairs(row) do
    if not is_key[k] then
      rest[k] = v
    end
  end
  if item.op == "delete" then
    return { op = "delete", table = tbl, key = key }
  end
  -- an update: the row as read (the query's) for the columns it changes
  local rs = p.state.result
  local read = rs and rs.rows and rs.rows[1]
  local original
  if read then
    original = {}
    for k in pairs(rest) do
      local c = rs:col_index(k)
      if c then
        original[k] = read[c]
      end
    end
  end
  return { op = "update", table = tbl, key = key, values = rest, original = original }
end

---The fields an error names (their names as words in its message).
local function field_errors(form, msg)
  local out, any = {}, false
  for _, it in ipairs(form.data.fields) do
    local base = it.name:match("^[^%[]+")
    if msg:find("%f[%w_]" .. vim.pesc(base) .. "%f[^%w_]") then
      out[it.name], any = msg, true
    end
  end
  return any and out or nil
end

-- the fields whose written values are suggested again (HTML's autocomplete)
local REMEMBERED = { text = true, email = true, url = true, number = true, textarea = true }

---The values written, first in each field's suggestions (the last 10).
local function remember(p, form)
  local history = vim.deepcopy(p.style.history or {})
  for _, it in ipairs(form.data.fields) do
    local v = form.data.values[it.name]
    if REMEMBERED[it.type] and nn(it.raw.autocomplete) ~= false and not V.empty(v) then
      local list = { v }
      for _, x in ipairs(history[it.name] or {}) do
        if x ~= v and #list < 10 then
          list[#list + 1] = x
        end
      end
      history[it.name] = list
    end
  end
  return history
end

---Write a button's operation; then what show.after says.
local function write(d, p, item, op, form, ev)
  local show = p:show_config()
  local after = nn(show.after) or {}
  p:write({ op }, function(err, results)
    if err then
      local msg = err.message or tostring(err)
      set(d, p, {
        errors = field_errors(form, msg) or vim.NIL,
        status = { kind = "error", text = msg },
      })
      return
    end
    local r = results and results[1]
    local text = nn(item.raw.message)
      or nn(after.message)
      or ("%s: %d row%s"):format(
        item.label,
        r and r.affected or 0,
        (r and r.affected == 1) and "" or "s"
      )
    local changes =
      { status = { kind = "info", text = tostring(text) }, history = remember(p, form) }
    if nn(after.keep) ~= true then
      changes.values, changes.touched, changes.checked, changes.errors =
        vim.NIL, vim.NIL, vim.NIL, vim.NIL
    end
    set(d, p, changes)
    for _, id in ipairs(nn(after.refresh) or {}) do
      for _, other in ipairs(d.panels) do
        if other.cfg.id == id then
          other:restart("written")
        end
      end
    end
    local returning = nn(item.raw.returning)
    if returning and r and r.rows and r.rows[1] then
      local set_args = {}
      for i, c in ipairs(r.columns or {}) do
        local arg = require("dbdash.render.charts.table.paging").arg(returning[c.name])
        if arg then
          set_args[arg] = r.rows[1][i]
        end
      end
      ev.dashboard.set_panel_args(d, p, set_args)
    end
  end)
end

---A button pressed (nil: the form submitted: its first button that writes): a form's or
---one of the panel's title line (its form's fields when it is a form's panel, else none).
function M.press(d, p, item, ev)
  local root = form_of(p)
  local form = root and root.tag == "form" and root or nil
  if item and item.action then -- a global action (refresh, export, ...)
    return ev.dashboard.action(d, item.action, ev)
  elseif item and item.link then
    ev.detail.action = item.link
    return ev.dashboard.link(d, ev)
  end
  form = form or { data = { items = {}, fields = {}, values = {}, invalid = {} } }
  if not item then
    for _, b in ipairs(require("dbdash.render.charts.form.spec").buttons(form.data.items)) do
      if b.op and b.op ~= "reset" then
        item = b
        break
      end
    end
    if not item then
      return notifier.warn("this form has no button that writes")
    end
  end
  if item.op == "reset" then
    return M.reset(d, p)
  end
  -- the fields it writes must be valid (a delete's key, a statement's params: only they)
  local uses
  if item.op == "delete" then
    uses = (p.cfg.edit or {}).key or {}
  elseif item.op == "exec" then
    uses = nn(item.raw.params) or {}
  end
  local bad = {}
  for _, name in ipairs(form.data.invalid) do
    if not uses or vim.tbl_contains(uses, name) then
      bad[#bad + 1] = name
    end
  end
  if #bad > 0 then -- (their messages show)
    return set(d, p, {
      checked = true,
      status = { kind = "error", text = "not written: " .. table.concat(bad, ", ") },
    })
  end
  local op, e = M.op(p, item, form)
  if not op then
    return notifier.warn(e or "nothing to write")
  end
  if nn(item.raw.confirm) ~= true then
    return write(d, p, item, op, form, ev)
  end
  local lines, ft = require("dbdash.view.edits").preview(p, { op })
  if not lines then
    return notifier.error(ft)
  end
  require("dbdash.view.dialog").open({
    title = item.label,
    lines = lines,
    filetype = ft,
    buttons = { { name = "write", label = item.label }, { name = "close", label = "Cancel" } },
    actions = {
      write = function()
        write(d, p, item, op, form, ev)
      end,
    },
  })
end

return M
