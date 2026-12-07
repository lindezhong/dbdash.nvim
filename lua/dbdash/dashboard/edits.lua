-- A panel's staged edits (ARCHITECTURE.md#events): a table's cells changed, rows added and
-- deleted, kept until a commit writes them (Panel:write) as operations (db/write.lua).
-- Rows are known by their key's values (edit.key: charts/table/content.lua row_id); a new
-- row by "+<n>". The chart shows them (show.edits: cell.dirty, row.new, row.deleted,
-- row.error), the commit's errors on the rows they came from.
local content = require("dbdash.render.charts.table.content")

local M = {}

---@class dbdash.Edits
---@field cells table<string, table<string, any>> row id -> column -> staged value
---@field deleted table<string, true> row ids
---@field new { id: string, values: table<string, any> }[] rows added
---@field errors table<string, string> row id -> the error of the last commit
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
  p.edits = p.edits or { cells = {}, deleted = {}, new = {}, errors = {}, n = 0 }
  return p.edits
end

---Nothing staged: no edits at all.
local function tidy(p)
  local e = p.edits
  if e and next(e.cells) == nil and next(e.deleted) == nil and #e.new == 0 then
    if next(e.errors) == nil then
      p.edits = nil
    end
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
    return
  end
  local rows, rs = rows_by_id(p)
  local row = rows[id]
  if not (row and rs) then
    return
  end
  local read = row[rs:col_index(column)]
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

---Drop every edit.
function M.clear(p)
  p.edits = nil
end

---The operations of the edits, and the row id of each: updates and deletes in the rows'
---order, then inserts. An update finds its row by its key and the values its changed
---cells had when read; values keep the type their column had (types: MongoDB's).
---@return dbdash.db.WriteOp[] ops, string[] ids
function M.ops(p)
  local e, edit = p.edits, M.editable(p)
  if not (e and edit) then
    return {}, {}
  end
  local rs = p.state.result
  local idx = rs and content.key_index(rs, edit.key)
  local ops, ids = {}, {}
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
  for i, row in ipairs((idx and rs) and rs.rows or {}) do
    ---@cast idx -nil
    ---@cast rs -nil
    local id = content.row_id(row, idx, i)
    local key = {}
    for j, k in ipairs(edit.key) do
      key[k] = row[idx[j]]
    end
    if e.deleted[id] then
      add({ op = "delete", key = key }, id)
    elseif e.cells[id] then
      local values, original = {}, {}
      for col, v in pairs(e.cells[id]) do
        values[col] = v
        original[col] = row[rs:col_index(col)]
      end
      add({ op = "update", key = key, values = values, original = original }, id)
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
  return ops, ids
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
