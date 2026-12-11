-- A table's new row as a form (ARCHITECTURE.md#events): `o` on a table that takes rows opens
-- a dialog whose text is a form chart's (render/charts/form: its content and its renderer),
-- a field per column that can be given (columns.locked: none of them, or a key: given by
-- hand), in the columns' order. Its fields work as a form's (view/field.lua): i or
-- <CR> changes the one under the cursor (an option picked, a checkbox toggled, else a value
-- typed), <Space> toggles a checkbox, <Tab> / <S-Tab> go from field to field, <C-s> (or the
-- Add button) adds the row. A field starts at its default (evaluated now: a template over
-- the arguments, the fields before it); empty, it shows its default, its placeholder, else
-- "default" (the database's), muted. A field that does not take its value keeps the row
-- out: every message shows.
local C = require("dbdash.columns")
local V = require("dbdash.render.charts.form.values")
local spec = require("dbdash.render.charts.form.spec")
local notifier = require("dbdash.view.notifier")

local M = {}

-- the open forms' states by buffer (M.state)
local open = {}

---The form's show: a field per item, each its column's (shown: a key column too, though
---hidden in the table), the values and what the form says of them; `rs`: the result's
---columns without its rows (their logical types).
local function show_of(st)
  local defs, names = {}, {}
  for i, it in ipairs(st.items) do
    local def = vim.tbl_extend("force", {}, st.defs[it.name])
    def.hidden, def.raw = nil, vim.tbl_extend("force", {}, def.raw)
    def.raw.hidden = nil
    defs[i], names[i] = def, it.name
  end
  local rs = st.p.state.result
  return {
    type = "form",
    columns = defs,
    fields = names,
    values = st.values,
    touched = st.touched,
    checked = st.checked or nil,
    errors = st.errors,
    lookups = st.lookups,
    defaults = st.defaults,
    hints = st.hints,
    empty_hint = "default", -- (not given: the database's default)
  },
    require("dbdash.db.resultset").new(rs and rs.columns or {}, {})
end

---The fields' messages: what each does not take (nil: none).
local function invalid(st)
  local out = {}
  for _, it in ipairs(st.items) do
    local msg = st.errors[it.name] or V.invalid(it, st.values[it.name], st.options[it.name])
    if msg then
      out[#out + 1] = it.name
    end
  end
  return #out > 0 and out or nil
end

---Draw the form into the dialog's text: the form chart's lines, highlights and fields' rows.
local function draw(st)
  local width = st.dlg
      and vim.api.nvim_win_is_valid(st.dlg.win)
      and vim.api.nvim_win_get_width(st.dlg.win)
    or 60
  local show, rs = show_of(st)
  local out = require("dbdash.render").render(rs, show, {
    width = math.max(20, width - 2),
    realm = st.p.d.realm,
  })
  st.rows = {} -- the first row of each field, by name; in order: st.order
  st.order = {}
  for _, h in ipairs(out.hits or {}) do
    local n = h.node
    while n and n.tag ~= "field" do
      n = n.parent
    end
    local name = n and n.attrs and n.attrs.name
    if name and st.rows[name] == nil then
      st.rows[name] = h.row_s
      st.order[#st.order + 1] = name
    end
  end
  table.sort(st.order, function(a, b)
    return st.rows[a] < st.rows[b]
  end)
  return out.lines, out.hl
end

---Draw it again (the dialog open).
local function redraw(st)
  if st.dlg.closed then
    return
  end
  st.dlg.lines, st.dlg.hl = draw(st)
  require("dbdash.view.dialog").draw(st.dlg)
  if vim.api.nvim_win_is_valid(st.dlg.win) then -- (its messages may take more lines)
    local n = vim.api.nvim_buf_line_count(st.dlg.buf)
    local h = math.max(1, math.min(n, vim.o.lines - 6))
    vim.api.nvim_win_set_config(st.dlg.win, { height = h })
  end
end

---The field at the cursor (its item), or nil.
local function at_cursor(st)
  local row = vim.api.nvim_win_get_cursor(st.dlg.win)[1] - 1
  local found
  for _, name in ipairs(st.order) do
    if st.rows[name] <= row then
      found = name
    end
  end
  for _, it in ipairs(st.items) do
    if it.name == found then
      return it
    end
  end
end

---Run the options' queries of the fields (their params from the values), then `cb`.
local function lookups(st, cb)
  local lk = require("dbdash.view.lookups")
  local pending = 1
  local function one()
    pending = pending - 1
    if pending == 0 then
      cb()
    end
  end
  for _, it in ipairs(st.items) do
    for _, key in ipairs({ "options", "datalist" }) do
      pending = pending + 1
      lk.options_async(st.p, it, key, st.values, function(opts)
        if key == "options" then
          st.options[it.name] = opts
        else
          st.complete[it.name] = vim.tbl_map(function(o)
            return V.text(o.value)
          end, opts)
        end
        if it[key .. "_query"] then -- (the form chart reads a query's rows here)
          st.lookups[it.name .. (key == "datalist" and "#datalist" or "")] = vim.tbl_map(function(o)
            return { o.value, o.label }
          end, opts)
        end
        one()
      end)
    end
  end
  one()
end

---Change the field at the cursor (`toggle`: <Space>: a checkbox only, else as i).
local function change(st, toggle)
  local it = at_cursor(st)
  if not it then
    return notifier.warn("not on a field")
  end
  if toggle and it.type ~= "checkbox" then
    return change(st, false)
  end
  local dialog = require("dbdash.view.dialog")
  dialog.hold(st.dlg, function(done)
    require("dbdash.view.field").edit_value(it, st.values[it.name], {
      options = st.options[it.name],
      complete = st.complete[it.name],
      hint = V.hint(it, vim.NIL, st.defaults, st.hints, "default"), -- (once it is empty)
      done = done,
    }, function(v)
      st.values[it.name], st.touched[it.name], st.errors[it.name] = v, true, nil
      lookups(st, function()
        redraw(st)
      end)
    end)
  end)
end

---Go `step` fields on (from the cursor's).
local function move(st, step)
  local it = at_cursor(st)
  local at = 0
  for i, name in ipairs(st.order) do
    if it and name == it.name then
      at = i
    end
  end
  local name = st.order[(at - 1 + step) % #st.order + 1]
  if name then
    vim.api.nvim_win_set_cursor(st.dlg.win, { st.rows[name] + 1, 0 })
  end
end

---Add the row (every field takes its value: else their messages show and it stays open).
local function add(st)
  local bad = invalid(st)
  if bad then
    st.checked = true
    redraw(st)
    notifier.warn("not added: " .. table.concat(bad, ", "))
    return false
  end
  local show, rs = show_of(st)
  local fields = spec.fields(spec.items(show, rs))
  st.on_add(V.encode(fields, st.values, show))
  require("dbdash.view.dialog").close(st.dlg)
end

---Open the form of a new row of panel `p` (its write `w`); `on_add(row)` gets the values
---by column (empty: NULL, not given: the database's default).
---@param on_add fun(row: table<string, any>)
function M.open(p, w, on_add)
  local items, defs = {}, {}
  for _, c in ipairs(C.resolve(p.cfg.columns, p.state.result)) do
    if not c.def.implicit and (c.def.key or not C.locked(c)) then
      items[#items + 1] = C.item(c)
      defs[c.name] = c.def
    end
  end
  if #items == 0 then
    return notifier.warn("no column of a new row can be given (columns lists none that can)")
  end
  p:evaluate_async(items, {}, function(ev)
    if ev.errors[""] then
      return notifier.error(ev.errors[""])
    end
    local st = {
      p = p,
      items = items,
      defs = defs,
      defaults = ev.defaults,
      hints = ev.hints,
      errors = ev.errors, -- (a template that failed: its field's message)
      values = {},
      touched = {},
      options = {},
      complete = {},
      lookups = {},
      on_add = on_add,
    }
    for _, it in ipairs(items) do
      st.values[it.name] = V.initial(it, nil, true, ev.defaults)
      if st.values[it.name] == nil and it.type == "checkbox" then
        st.values[it.name] = false
      end
    end
    lookups(st, function()
      local lines, hl = draw(st)
      st.dlg = require("dbdash.view.dialog").open({
        title = "Insert into " .. (w.table or p.cfg.id),
        lines = lines,
        hl = hl,
        buttons = { { name = "add", label = "Add" }, { name = "close", label = "Cancel" } },
        keys = {
          dialog = {
            i = "change",
            ["<CR>"] = "change",
            ["<Space>"] = "toggle",
            ["<Tab>"] = "next_field",
            ["<S-Tab>"] = "prev_field",
            ["<C-s>"] = "add",
          },
        },
        actions = {
          change = function()
            change(st, false)
          end,
          toggle = function()
            change(st, true)
          end,
          next_field = function()
            move(st, 1)
          end,
          prev_field = function()
            move(st, -1)
          end,
          add = function()
            return add(st)
          end,
        },
        on_close = function()
          open[st.dlg.buf] = nil
        end,
      })
      open[st.dlg.buf] = st
      if st.order[1] then
        vim.api.nvim_win_set_cursor(st.dlg.win, { st.rows[st.order[1]] + 1, 0 })
      end
    end)
  end)
end

---The state of the row form in `buf` (its fields' rows, values: tests), or nil.
function M.state(buf)
  return open[buf]
end

return M
