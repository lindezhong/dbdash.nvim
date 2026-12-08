-- A panel's staged edits (ARCHITECTURE.md#events): a table's cells changed, rows added and
-- deleted, kept until a commit writes them (Panel:write) as operations (db/write.lua):
-- at once (edit.autocommit) or at <C-s>. Rows are known by their key's values (edit.key:
-- charts/table/content.lua row_id); a new row by "+<n>". What a row had when it was
-- staged (its key, its changed cells' values) is kept with it: a commit finds the row by
-- them, so a change made elsewhere since is a conflict, not overwritten. The chart shows
-- them (show.edits: cell.dirty, row.new, row.deleted, row.error), the commit's errors on
-- the rows they came from.
-- Each change of how many are staged is the event `table:staged` (p, n) on the dashboard's
-- events; this module does nothing else with it (view/edits.lua holds the panel's
-- refreshes while some are staged).
local content = require("dbdash.render.charts.table.content")

local M = {}

---@class dbdash.Edits
---@field cells table<string, table<string, any>> row id -> column -> staged value
---@field deleted table<string, true> row ids
---@field new { id: string, values: table<string, any> }[] rows added
---@field errors table<string, string> row id -> the error of the last commit
---@field read table<string, { key: table<string, any>, original: table<string, any> }> row id
---  -> its key's values and its changed cells' values when they were staged
---@field n integer new rows so far

---The panel's edit when its rows can change: a key, and a table or a handler.
---@param p dbdash.Panel
---@return dbdash.Edit?
function M.editable(p)
  local e = p.cfg.edit
  if e and e.key and (e.table or e.handler) then
    return e
  end
end

---@return dbdash.Edits
local function of(p)
  p.edits = p.edits or { cells = {}, deleted = {}, new = {}, errors = {}, read = {}, n = 0 }
  return p.edits
end

---How many changes are staged: cells changed, rows deleted, rows added (errors aside).
---@param p dbdash.Panel
---@return integer
function M.count(p)
  local e, n = p.edits, 0
  if not e then
    return 0
  end
  for _, cells in pairs(e.cells) do
    n = n + vim.tbl_count(cells)
  end
  return n + vim.tbl_count(e.deleted) + #e.new
end

---After every change: nothing staged is no edits at all (what was read of a row goes with
---its last change); a new count is told (table:staged).
local function tidy(p)
  local e = p.edits
  if e then
    for id in pairs(e.read) do
      if not (e.cells[id] or e.deleted[id]) then
        e.read[id] = nil
      end
    end
    if next(e.cells) == nil and next(e.deleted) == nil and #e.new == 0 then
      if next(e.errors) == nil then
        p.edits = nil
      end
    end
  end
  local n = M.count(p)
  if n ~= (p.staged_n or 0) then
    p.staged_n = n
    p:emit("table:staged", n)
  end
end

---The rows of the panel's result by id, and the key's indexes.
local function rows_by_id(p)
  local rs = p.state.result
  local edit = M.editable(p)
  local idx = rs and edit and content.key_index(rs, edit.key)
  local out = {}
  if idx and rs then
    for i, row in ipairs(rs.rows) do
      out[content.row_id(row, idx, i)] = row
    end
  end
  return out, rs, idx
end

---What was read of a row when its first change was staged: its key's values (kept once).
local function read_of(p, e, id, row, rs)
  local r = e.read[id]
  if not r then
    local edit = assert(M.editable(p))
    r = { key = {}, original = {} }
    for _, k in ipairs(edit.key) do
      local v = row[rs:col_index(k)]
      r.key[k] = v == nil and vim.NIL or v
    end
    e.read[id] = r
  end
  return r
end

---A new row of the edits by id.
local function new_row(e, id)
  for i, r in ipairs(e.new) do
    if r.id == id then
      return r, i
    end
  end
end

---A value typed by its column's logical type: numbers and booleans from their text.
function M.typed(v, ltype)
  if type(v) ~= "string" then
    return v
  end
  if ltype == "integer" and v:match("^%s*[-+]?%d+%s*$") then
    return require("dbdash.db.resultset").integer(vim.trim(v))
  elseif (ltype == "number" or ltype == "integer") and tonumber(v) then
    return tonumber(v)
  elseif ltype == "boolean" then
    local l = v:lower()
    if l == "true" or l == "t" or l == "1" then
      return true
    elseif l == "false" or l == "f" or l == "0" then
      return false
    end
  end
  return v
end

---Stage a cell's value (its row's id, its column): the value read again unstages it.
function M.set_cell(p, id, column, v)
  local e = of(p)
  e.errors[id] = nil
  local nr = new_row(e, id)
  if nr then
    nr.values[column] = v
    return tidy(p)
  end
  local r = e.read[id]
  if not (r and r.original[column] ~= nil) then -- (the value it had when first changed)
    local rows, rs = rows_by_id(p)
    local row = rows[id]
    if not (row and rs) then
      return
    end
    r = read_of(p, e, id, row, rs)
    local had = row[rs:col_index(column)]
    r.original[column] = had == nil and vim.NIL or had
  end
  local read = r.original[column]
  local cells = e.cells[id] or {}
  if content.value_text(read) == content.value_text(v) then
    cells[column] = nil
  else
    cells[column] = v
  end
  e.cells[id] = next(cells) and cells or nil
  tidy(p)
end

---A staged value of a cell: the value and true, or nil.
function M.staged(p, id, column)
  local e = p.edits
  if not e then
    return nil
  end
  local nr = new_row(e, id)
  if nr then
    return nr.values[column], true
  end
  local cells = e.cells[id]
  if cells and cells[column] ~= nil then
    return cells[column], true
  end
end

---Add a row (column -> value): its id.
function M.insert_row(p, values)
  local e = of(p)
  e.n = e.n + 1
  local id = "+" .. e.n
  e.new[#e.new + 1] = { id = id, values = values }
  tidy(p)
  return id
end

---Delete a row (a new one goes; a deleted one is deleted no more).
function M.delete_row(p, id)
  local e = of(p)
  local _, i = new_row(e, id)
  if i then
    table.remove(e.new, i)
  elseif e.deleted[id] then
    e.deleted[id] = nil
  else
    local rows, rs = rows_by_id(p)
    if not e.read[id] then
      if not (rows[id] and rs) then
        return
      end
      read_of(p, e, id, rows[id], rs)
    end
    e.deleted[id] = true
  end
  tidy(p)
end

---Undo what is staged for a row (or only its cell of `column`).
function M.undo(p, id, column)
  local e = p.edits
  if not e then
    return
  end
  e.errors[id] = nil
  local nr, i = new_row(e, id)
  if i and not column then
    table.remove(e.new, i)
  elseif nr and column then
    nr.values[column] = nil
  elseif column and e.cells[id] then
    e.cells[id][column] = nil
    e.cells[id] = next(e.cells[id]) and e.cells[id] or nil
  elseif not column then
    e.cells[id], e.deleted[id] = nil, nil
  end
  tidy(p)
end

---Drop every edit (written, or discarded: the panel then refreshes).
function M.discard(p)
  p.edits = nil
  tidy(p)
end

---Drop what is staged but the errors of the last commit (a change written at once that
---failed: its row shows the error, the data stays as read).
function M.unstage(p)
  local e = p.edits
  if e then
    e.cells, e.deleted, e.new, e.read = {}, {}, {}, {}
    tidy(p)
  end
end

---The operations of the edits, and the row id of each: updates and deletes in the rows'
---order (the rows no longer in the result after them, by id), then inserts. A row is found
---by its key's values and its changed cells' values as they were read when staged (a
---change since then, or a row gone, is a conflict); values keep the type their column had
---(types: MongoDB's). `gone`: the ids of the rows no longer in the result.
---@return dbdash.db.WriteOp[] ops, string[] ids, string[] gone
function M.ops(p)
  local e, edit = p.edits, M.editable(p)
  if not (e and edit) then
    return {}, {}, {}
  end
  local rs = p.state.result
  local ops, ids, gone = {}, {}, {}
  local tbl = edit.table or p.cfg.id
  local types = {}
  for _, c in ipairs(rs and rs.columns or {}) do
    types[c.name] = c.db_type
  end
  local function add(op, id)
    op.table, op.types = tbl, types
    local n = #ops + 1
    ops[n], ids[n] = op, id
  end
  local order, seen = {}, {}
  local rows = rows_by_id(p)
  local idx = rs and content.key_index(rs, edit.key)
  for i, row in ipairs((idx and rs) and rs.rows or {}) do
    ---@cast idx -nil
    local id = content.row_id(row, idx, i)
    if e.read[id] and not seen[id] then
      order[#order + 1], seen[id] = id, true
    end
  end
  local rest = {}
  for id in pairs(e.read) do
    if not seen[id] then
      rest[#rest + 1] = id
    end
  end
  table.sort(rest)
  for _, id in ipairs(rest) do
    order[#order + 1] = id
    if not rows[id] then
      gone[#gone + 1] = id
    end
  end
  for _, id in ipairs(order) do
    local r = e.read[id]
    if e.deleted[id] then
      add({ op = "delete", key = vim.deepcopy(r.key) }, id)
    elseif e.cells[id] then
      local values, original = {}, {}
      for col, v in pairs(e.cells[id]) do
        values[col] = v
        original[col] = r.original[col]
      end
      add({ op = "update", key = vim.deepcopy(r.key), values = values, original = original }, id)
    end
  end
  for _, r in ipairs(e.new) do
    local row = {}
    for col, v in pairs(r.values) do
      if v ~= vim.NIL then -- (not given: its default)
        row[col] = v
      end
    end
    if next(row) then
      add({ op = "insert", row = row }, r.id)
    end
  end
  return ops, ids, gone
end

---The commit's error on the row of the operation that failed (err.op), or on every row.
function M.fail(p, err, ids)
  local e = of(p)
  local msg = err.message or tostring(err)
  if err.op and ids[err.op] then
    e.errors[ids[err.op]] = msg
  else
    for _, id in ipairs(ids) do
      e.errors[id] = msg
    end
  end
end

return M
