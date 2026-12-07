-- Editing a table (ARCHITECTURE.md#events): a cell's value and a new row in a dialog form,
-- a row deleted, what is staged undone (dashboard/edits.lua), and the commit: a dialog
-- shows what it writes (the statements and their values, or the operations a handler
-- gets), then the panel writes them in one transaction (Panel:write) and queries again; an
-- error stays on the row it came from.
local edits = require("dbdash.dashboard.edits")
local notifier = require("dbdash.view.notifier")

local M = {}

---Show the staged edits: the panel's chart again.
local function redraw(d)
  d:commit()
  require("dbdash.view.dashboard").redraw(d)
end

---The row element of a node (itself, or its ancestor) and its id.
local function row_of(node)
  local n = node
  while n and n.tag ~= "row" do
    n = n.parent
  end
  return n, n and n.data and n.data.id
end

---A column's logical type in the table's columns.
local function ltype_of(row, name)
  for _, c in ipairs(row.parent and row.parent.data and row.parent.data.columns or {}) do
    if c.name == name then
      return c.ltype
    end
  end
end

---The panel's edit, or a warning (its rows cannot change).
local function editable(p)
  local e = p and edits.editable(p)
  if not e then
    notifier.warn("this table's rows cannot change (edit.key and edit.table or edit.handler)")
  end
  return e
end

---e on a cell: its value in a form (staged until a commit).
function M.edit_cell(d, p, node)
  if not editable(p) then
    return
  end
  local row, id = row_of(node)
  if node.tag ~= "cell" or not (row and id and node.data and node.data.name) then
    return notifier.warn("not on a cell")
  end
  local name = node.data.name
  local v, staged = edits.staged(p, id, name)
  if not staged then
    v = node.data.value
  end
  require("dbdash.view.dialog").open({
    title = "Edit " .. name,
    fields = { { name = name, value = v } },
    buttons = { { name = "submit", label = "Save" }, { name = "close", label = "Cancel" } },
    on_submit = function(values)
      edits.set_cell(p, id, name, edits.typed(values[name], ltype_of(row, name)))
      redraw(d)
    end,
  })
end

---o: a new row in a form, a field per column (\N: not given, its default).
function M.insert_row(d, p)
  local e = editable(p)
  if not e then
    return
  elseif not e.insert then
    return notifier.warn("rows cannot be added here (edit.insert: false)")
  end
  local rs = p.state.result
  if not rs then
    return notifier.warn("no result yet")
  end
  local fields, ltypes = {}, {}
  for i, c in ipairs(rs.columns) do
    fields[i] = { name = c.name, value = vim.NIL }
    ltypes[c.name] = c.type
  end
  require("dbdash.view.dialog").open({
    title = "Insert into " .. (e.table or p.cfg.id),
    fields = fields,
    buttons = { { name = "submit", label = "Add" }, { name = "close", label = "Cancel" } },
    on_submit = function(values)
      for k, v in pairs(values) do
        values[k] = edits.typed(v, ltypes[k])
      end
      edits.insert_row(p, values)
      redraw(d)
    end,
  })
end

---dd on a row: deleted when written (again: deleted no more; a new row goes).
function M.delete_row(d, p, node)
  local e = editable(p)
  if not e then
    return
  elseif not e.delete then
    return notifier.warn("rows cannot be deleted here (edit.delete: false)")
  end
  local _, id = row_of(node)
  if not id then
    return notifier.warn("not on a row")
  end
  edits.delete_row(p, id)
  redraw(d)
end

---u: undo what is staged for the cell (or the row) under the cursor.
function M.undo(d, p, node)
  local _, id = row_of(node)
  if not (p and id) then
    return notifier.warn("not on a row")
  end
  edits.undo(p, id, node.tag == "cell" and node.data and node.data.name or nil)
  redraw(d)
end

---The lines that show the operations: each statement and its values (a database that
---writes), or the operation as Lua (a handler gets them).
---@return string[] lines, string filetype
function M.preview(p, ops)
  local lines = {}
  local ok, driver = pcall(require("dbdash.db").prepare, p.cfg.database.url, p:query_opts())
  local caps = ok and driver.capabilities or {}
  if (p.cfg.edit and p.cfg.edit.handler) or not (ok and caps.write and driver.write) then
    for _, op in ipairs(ops) do
      lines[#lines + 1] = vim.inspect(op, { newline = " ", indent = "" })
    end
    return lines, "lua"
  end
  local write = require("dbdash.db.write")
  local literal = driver.dialect and driver.dialect.literal
  if caps.transactions then
    lines[#lines + 1] = (driver.write.begin or "BEGIN") .. ";"
  end
  for _, op in ipairs(ops) do
    local okst, stmt, params = pcall(write.statement, driver, op)
    if not okst then
      lines[#lines + 1] = "-- " .. (type(stmt) == "table" and stmt.message or tostring(stmt))
    else
      vim.list_extend(lines, vim.split(stmt .. ";", "\n", { plain = true }))
      local shown = {}
      for i = 1, require("dbdash.db.params").count(params) do
        local okl, text = pcall(literal or vim.inspect, params[i])
        shown[i] = okl and text or vim.inspect(params[i])
      end
      if #shown > 0 then
        lines[#lines + 1] = "-- values: " .. table.concat(shown, ", ")
      end
    end
  end
  if caps.transactions then
    lines[#lines + 1] = (driver.write.commit or "COMMIT") .. ";"
  end
  return lines, "sql"
end

---<C-s>: what the staged edits write, in a dialog; Write writes them (one transaction),
---then the panel queries again. An error stays on its row (row.error: gh tells it).
function M.write(d, p)
  if not editable(p) then
    return
  end
  local ops, ids = edits.ops(p)
  if #ops == 0 then
    return notifier.warn("nothing to write")
  end
  local lines, ft = M.preview(p, ops)
  require("dbdash.view.dialog").open({
    title = ("Write %d change%s"):format(#ops, #ops == 1 and "" or "s"),
    lines = lines,
    filetype = ft,
    buttons = { { name = "write", label = "Write" }, { name = "close", label = "Cancel" } },
    actions = {
      write = function()
        p:write(ops, function(err)
          if err then
            edits.fail(p, err, ids)
            notifier.error(err)
          else
            edits.clear(p)
          end
          redraw(d)
        end)
      end,
    },
  })
end

return M
