-- Editing a table (ARCHITECTURE.md#events): a cell's value and a new row in a dialog form,
-- a row deleted, what is staged undone (dashboard/edits.lua), and the commit: the panel
-- writes them in one transaction (Panel:write) and queries again, at once
-- (write.autocommit) or at <C-s>; an error stays on the row it came from. With write.confirm
-- a dialog shows what it writes first (M.confirm, as a button's confirm).
-- While changes are staged (autocommit false: table:staged) the panel's refreshes are held
-- (panel:hold, panel:release): its rows stay those the changes were made on. A refresh the
-- user asks for meanwhile (r, an argument changed: panel:refresh_blocked) asks whether to
-- discard them.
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

---The panel's edit, or a warning (its rows cannot change).
local function editable(p)
  local e = p and edits.editable(p)
  if not e then
    notifier.warn("this table's rows cannot change (a key column and write.table or write.handler)")
  end
  return e
end

---Write what is staged (one transaction), then the panel queries again. An error stays
---on its row (row.error: gh tells it); a change written at once (write.autocommit) that
---failed is unstaged, its row showing the error. Rows no longer in the result (a source
---that sends data: it is never held, its rows change while staged) are written by what was
---read of them (a conflict if they changed): a note says which.
local function commit(d, p)
  local ops, ids, gone = edits.ops(p)
  if #ops == 0 then
    return notifier.warn("nothing to write")
  end
  if #gone > 0 then
    notifier.warn(
      ("%d staged row%s no longer in the result (changed or deleted since read): %s"):format(
        #gone,
        #gone == 1 and " is" or "s are",
        table.concat(gone, ", ")
      )
    )
  end
  local auto = p.cfg.write.autocommit ~= false
  local function write()
    p:write(ops, function(err)
      if err then
        edits.fail(p, err, ids)
        if auto then
          edits.unstage(p)
        end
        notifier.error(err)
      else
        edits.discard(p)
      end
      redraw(d)
    end)
  end
  if not p.cfg.write.confirm then
    return write()
  end
  -- cancelled: a change made to be written at once is dropped, staged ones stay
  M.confirm(p, ops, "Write", write, function()
    if auto then
      edits.unstage(p)
    end
    redraw(d)
  end)
end

---A change staged: written at once (write.autocommit), else drawn until <C-s>.
local function changed(d, p)
  if p.cfg.write.autocommit ~= false then
    return commit(d, p)
  end
  redraw(d)
end

---i on a cell: its value changed as a form's field is (view/field.lua: its
---column's field type, options, checks), then written at once or staged
---(write.autocommit). A column that cannot change (columns.locked) says why. Empty, the
---value shows its default, its placeholder, else NULL (muted).
function M.edit_cell(d, p, node)
  if not editable(p) then
    return
  end
  local _, id = row_of(node)
  if node.tag ~= "cell" or not (id and node.data and node.data.name) then
    return notifier.warn("not on a cell")
  end
  local C = require("dbdash.columns")
  local name = node.data.name
  local c = C.by_name(C.resolve(p.cfg.columns, p.state.result), name)
  local why = c and C.locked(c) or (not c and ("column " .. name .. " cannot change"))
  if why then
    return notifier.warn(why)
  end
  ---@cast c -nil
  local it = C.item(c)
  local row = edits.row(p, id)
  local v = row[name]
  if v == nil then
    v = node.data.value
  end
  local V = require("dbdash.render.charts.form.values")
  local lk = require("dbdash.view.lookups")
  p:evaluate_async({ it }, row, function(ev)
    lk.options_async(p, it, "options", row, function(opts)
      lk.options_async(p, it, "datalist", row, function(suggested)
        require("dbdash.view.field").edit_value(it, v, {
          options = opts,
          complete = vim.tbl_map(function(o)
            return V.text(o.value)
          end, suggested),
          hint = V.hint(it, vim.NIL, ev.defaults, ev.hints, "NULL"), -- (once it is empty)
          validate = true,
        }, function(nv)
          edits.set_cell(p, id, name, nv)
          changed(d, p)
        end)
      end)
    end)
  end)
end

---o: a new row in a form (view/row_form.lua), written at once or staged.
function M.insert_row(d, p)
  local e = editable(p)
  if not e then
    return
  elseif not e.insert then
    return notifier.warn("rows cannot be added here (write.insert: false)")
  end
  if not p.state.result then
    return notifier.warn("no result yet")
  end
  require("dbdash.view.row_form").open(p, e, function(row)
    edits.insert_row(p, row)
    changed(d, p)
  end)
end

---dd on a row: deleted when written (again: deleted no more; a new row goes).
function M.delete_row(d, p, node)
  local e = editable(p)
  if not e then
    return
  elseif not e.delete then
    return notifier.warn("rows cannot be deleted here (write.delete: false)")
  end
  local _, id = row_of(node)
  if not id then
    return notifier.warn("not on a row")
  end
  edits.delete_row(p, id)
  changed(d, p)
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

---The lines that show what writing the operations runs: with write.handler its code, then
---the operations it gets (`changes`, as Lua); else each statement of the database and its
---values. nil and why when the panel cannot write (a source that does not write, no
---handler).
---@return string[]? lines, string filetype_or_error
function M.preview(p, ops)
  local lines = {}
  local handler = p.cfg.write and p.cfg.write.handler
  if handler then
    lines[1] = "-- write.handler"
    vim.list_extend(lines, vim.split(vim.trim(handler), "\n", { plain = true }))
    lines[#lines + 1] = "-- changes"
    for _, op in ipairs(ops) do
      lines[#lines + 1] = vim.inspect(op, { newline = " ", indent = "" })
    end
    return lines, "lua"
  end
  local ok, driver = pcall(require("dbdash.db").prepare, p.cfg.database.url, p:query_opts())
  local caps = ok and driver.capabilities or {}
  if not (ok and caps.write and driver.write) then
    return nil, ("%s cannot write: give the panel write.handler"):format(p.cfg.database.type)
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

---Ask before writing `ops` (a button's confirm, a table's write.confirm): a dialog shows
---what it runs (M.preview); its `label` button calls `write`, Cancel (or closing it)
---`cancel`. A panel that cannot write: an error, neither is called.
---@param write fun()
---@param cancel fun()?
function M.confirm(p, ops, label, write, cancel)
  local lines, ft = M.preview(p, ops)
  if not lines then
    return notifier.error(ft)
  end
  local written = false
  require("dbdash.view.dialog").open({
    title = label,
    lines = lines,
    filetype = ft,
    buttons = { { name = "write", label = label }, { name = "close", label = "Cancel" } },
    actions = {
      write = function()
        written = true
        write()
      end,
    },
    on_close = function()
      if not written and cancel then
        cancel()
      end
    end,
  })
end

---<C-s>: write the staged edits (write.autocommit: false).
function M.write(d, p)
  if editable(p) then
    commit(d, p)
  end
end

-- Holding refreshes while changes are staged ----------------------------------------------

local HOLDER = "staged"

---Ask once for every panel `r` (or an argument) wanted to refresh in this loop's turn.
local asking = {} ---@type table<table, dbdash.Panel[]> dashboard -> panels held

local function ask(d)
  local ps = asking[d]
  asking[d] = nil
  local lines = {}
  for _, p in ipairs(ps) do
    local n = edits.count(p)
    lines[#lines + 1] = ("%s: %d staged change%s"):format(p:title(), n, n == 1 and "" or "s")
  end
  require("dbdash.view.dialog").open({
    title = "Discard staged changes and refresh?",
    lines = lines,
    buttons = {
      { name = "discard", label = "Discard and refresh" },
      { name = "close", label = "Keep" },
    },
    actions = {
      discard = function()
        for _, p in ipairs(ps) do
          edits.discard(p) -- (table:staged 0: released, the refresh it missed runs)
        end
        redraw(d)
      end,
    },
  })
end

---Dashboard `d`'s tables hold their refreshes while they stage changes.
---@param d dbdash.Dashboard
function M.attach(d)
  d.events:on("table:staged", function(p, n)
    local held = p.holds and p.holds[HOLDER]
    if n > 0 and not held and p.cfg.write and p.cfg.write.autocommit == false then
      p:emit("panel:hold", HOLDER)
    elseif n == 0 and held then
      p:emit("panel:release", HOLDER)
    end
  end)
  d.events:on("panel:refresh_blocked", function(p)
    if not (p.holds and p.holds[HOLDER]) then
      return
    end
    if not asking[d] then
      asking[d] = {}
      vim.schedule(function()
        ask(d)
      end)
    end
    if not vim.tbl_contains(asking[d], p) then
      table.insert(asking[d], p)
    end
  end)
end

return M
