-- Writing (ARCHITECTURE.md#data-sources): operations (insert, update, delete, exec) become a
-- driver's statements with bound parameters; a commit's operations run on one connection,
-- in one transaction where the driver has them (capabilities.transactions). An update or a
-- delete finds its row by its unique key and the values it had when it was read: no row
-- changed is a conflict (the row changed or went since), and nothing is overwritten.
local dberr = require("dbdash.util.error")
local map = require("dbdash.util.map")

local M = {}

---@class dbdash.db.WriteOp
---@field op "insert"|"update"|"delete"|"exec"
---@field table string? insert, update, delete: the table (schema.table)
---@field row table<string, any>? insert: column -> value
---@field key table<string, any>? update, delete: the unique key's columns -> values
---@field values table<string, any>? update: the columns it changes -> their new values
---@field original table<string, any>? update, delete: columns -> the values read (any
---  other row there is a conflict)
---@field returning string[]? insert, update: columns of the row to return
---  (capabilities.returning)
---@field types table<string, string>? columns -> their db_type as read (a result's
---  columns): a driver whose values lose their type in a result binds them back as it
---  (MongoDB: objectId, date, long, double)
---@field stmt string? exec: a statement in the database's language, its placeholders
---@field params any[]? exec: their values

---@class dbdash.db.WriteResult
---@field affected integer the rows the operation wrote (exec: changed or returned)
---@field columns dbdash.db.Column[]? what it returned (returning, an exec's rows)
---@field rows any[][]?

---The columns of a mapping in order: an ordered mapping's own order, else sorted.
local function columns_of(t)
  if map.is_map(t) then
    return map.keys(t)
  end
  local keys = vim.tbl_keys(t)
  table.sort(keys)
  return keys
end

local function is_columns(t)
  if type(t) ~= "table" or (vim.islist(t) and next(t) ~= nil) then
    return false
  end
  for k in pairs(t) do
    if type(k) ~= "string" or k == "" then
      return false
    end
  end
  return true
end

---Check an operation's shape; returns an error message.
---@param op any
---@return string?
function M.check(op)
  if type(op) ~= "table" then
    return "an operation is a table"
  end
  local kind = op.op
  if kind == "exec" then
    if type(op.stmt) ~= "string" or op.stmt == "" then
      return "exec: stmt is a statement (a string)"
    end
    return require("dbdash.db.params").check(op.params)
  elseif kind ~= "insert" and kind ~= "update" and kind ~= "delete" then
    return ("unknown operation %s (insert, update, delete, exec)"):format(vim.inspect(kind))
  end
  if type(op.table) ~= "string" or op.table == "" then
    return kind .. ": table is a table's name"
  end
  local need = kind == "insert" and { "row" }
    or kind == "update" and { "key", "values" }
    or { "key" }
  for _, f in ipairs(need) do
    if not is_columns(op[f]) or next(op[f]) == nil then
      return ("%s: %s is a mapping of columns to values"):format(kind, f)
    end
  end
  if op.original ~= nil and not is_columns(op.original) then
    return kind .. ": original is a mapping of columns to values"
  end
  if op.returning ~= nil and not (vim.islist(op.returning) and #op.returning > 0) then
    return kind .. ": returning is a list of columns"
  end
  if op.types ~= nil then
    if not is_columns(op.types) then
      return kind .. ": types is a mapping of columns to types"
    end
    for _, t in pairs(op.types) do
      if type(t) ~= "string" then
        return kind .. ": types is a mapping of columns to types"
      end
    end
  end
  return nil
end

---The statement and params of an operation in a SQL driver: names quoted by its dialect,
---every value a parameter.
---@param driver dbdash.db.Driver
---@param op dbdash.db.WriteOp
---@return string, any[]
function M.sql(driver, op)
  local q = driver.dialect.quote_ident
  local params = {}
  local function param(v)
    params[#params + 1] = v == nil and vim.NIL or v
    return driver.write.placeholder(#params)
  end
  local function where()
    local conds, seen = {}, {}
    for _, src in ipairs({ op.key, op.original or {} }) do
      for _, c in ipairs(columns_of(src)) do
        if not seen[c] then
          seen[c] = true
          local v = src[c]
          conds[#conds + 1] = (v == nil or v == vim.NIL) and (q(c) .. " IS NULL")
            or (q(c) .. " = " .. param(v))
        end
      end
    end
    return " WHERE " .. table.concat(conds, " AND ")
  end
  local function returning()
    if not op.returning then
      return ""
    end
    if not driver.capabilities.returning then
      dberr.raise("query", driver.name .. ":// cannot return columns of a write")
    end
    local cols = {}
    for i, c in ipairs(op.returning) do
      cols[i] = q(c)
    end
    return " RETURNING " .. table.concat(cols, ", ")
  end
  local t = q(op.table)
  if op.op == "insert" then
    local cols, vals = {}, {}
    for i, c in ipairs(columns_of(op.row)) do
      cols[i], vals[i] = q(c), param(op.row[c])
    end
    return ("INSERT INTO %s (%s) VALUES (%s)%s"):format(
      t,
      table.concat(cols, ", "),
      table.concat(vals, ", "),
      returning()
    ),
      params
  elseif op.op == "update" then
    local sets = {}
    for i, c in ipairs(columns_of(op.values)) do
      sets[i] = q(c) .. " = " .. param(op.values[c])
    end
    local stmt = ("UPDATE %s SET %s"):format(t, table.concat(sets, ", "))
    return stmt .. where() .. returning(), params
  end
  return "DELETE FROM " .. t .. where(), params
end

---The statement and params of an operation for a driver.
---@param driver dbdash.db.Driver
---@param op dbdash.db.WriteOp
---@return string, any[]
function M.statement(driver, op)
  if op.op == "exec" then
    return op.stmt, op.params or {}
  elseif driver.write.statement then
    return driver.write.statement(op)
  end
  return M.sql(driver, op)
end

---What an operation is, for messages: "update of orders".
local function describe(op)
  return op.op == "exec" and "exec" or (op.op .. " of " .. op.table)
end

---Run the operations on a connection (in a task), in one transaction when the driver has
---them; an error rolls it back and names the operation (err.op: its index).
---@param driver dbdash.db.Driver
---@param conn dbdash.db.Connection
---@param ops dbdash.db.WriteOp[]
---@param eo dbdash.db.ExecuteOpts
---@return dbdash.db.WriteResult[]
function M.apply(driver, conn, ops, eo)
  local w = driver.write or {}
  local tx = (driver.capabilities or {}).transactions
  local function run(stmt, params)
    return conn:execute(stmt, vim.tbl_extend("force", eo, { params = params or {} }))
  end
  if tx then
    run(w.begin or "BEGIN")
  end
  local results = {}
  for i, op in ipairs(ops) do
    local ok, res = pcall(function()
      local rs = run(M.statement(driver, op))
      local affected = (op.op ~= "exec" and w.affected and w.affected(rs))
        or rs.affected
        or #rs.rows
      if op.op == "insert" and affected == 0 then -- (a driver's IF NOT EXISTS)
        dberr.raise("conflict", describe(op) .. ": a row with its key exists")
      elseif (op.op == "update" or op.op == "delete") and affected == 0 then
        dberr.raise(
          "conflict",
          describe(op)
            .. ": no row has its key and the values it had when read (changed or deleted since)"
        )
      end
      return {
        affected = affected,
        columns = #rs.columns > 0 and rs.columns or nil,
        rows = #rs.columns > 0 and rs.rows or nil,
      }
    end)
    if not ok then
      if tx then
        pcall(run, w.rollback or "ROLLBACK") -- (the error that ended it is the one to tell)
      end
      local e = dberr.wrap(res, driver.name)
      e.op = i
      if #ops > 1 and not e.message:find("^" .. vim.pesc(describe(op))) then
        e.message = describe(op) .. ": " .. e.message
      end
      error(e, 0)
    end
    results[i] = res
  end
  if tx then
    run(w.commit or "COMMIT")
  end
  return results
end

---Write: the operations on a new connection of the database, in one transaction.
---`callback(err, results)` on the main loop (err.op: the operation that failed). Returns a
---handle: handle:cancel(reason).
---@param raw_url string
---@param ops dbdash.db.WriteOp[]
---@param opts dbdash.db.QueryOpts?
---@param callback fun(err: dbdash.Error?, results: dbdash.db.WriteResult[]?)
---@return { cancel: fun(self, reason: string?) }
function M.commit(raw_url, ops, opts, callback)
  opts = vim.tbl_extend("force", {}, opts or {})
  -- the Lua API's: a realm of no directories (a panel's gives its own), as db.query
  opts.realm = opts.realm or require("dbdash.util.realm").new({})
  local function fail(e)
    vim.schedule(function()
      callback(e)
    end)
    return { cancel = function() end }
  end
  local ok, driver, info = pcall(require("dbdash.db").prepare, raw_url, opts)
  if not ok then
    return fail(dberr.wrap(driver))
  end
  ---@cast driver dbdash.db.Driver
  local caps = driver.capabilities or {}
  if not (caps.write and driver.write and driver.connect) then
    return fail(dberr.new({
      driver = driver.name,
      phase = "config",
      message = driver.name
        .. ":// cannot write: give the panel write.handler (:help dbdash-write)",
    }))
  end
  if type(ops) ~= "table" or not vim.islist(ops) or #ops == 0 then
    return fail(dberr.new({ phase = "query", message = "a write is a list of operations" }))
  end
  for i, op in ipairs(ops) do
    local bad = M.check(op)
    if bad then
      return fail(dberr.new({ phase = "query", message = bad, op = i }))
    end
  end
  return require("dbdash.db.driver").execute(driver, info, function(conn, eo)
    return M.apply(driver, conn, ops, eo)
  end, opts, callback)
end

---M.commit in a task: the results, or it raises.
---@return dbdash.db.WriteResult[]
function M.commit_async(raw_url, ops, opts)
  local err, results = require("dbdash.util.async").await(M.commit, raw_url, ops, opts or {})
  if err then
    error(err, 0)
  end
  return results
end

return M
