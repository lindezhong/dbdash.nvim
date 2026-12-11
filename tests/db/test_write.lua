-- Writing (db/write.lua, ARCHITECTURE.md#writing): operations as statements with bound
-- parameters, a commit in one transaction; update and delete by the unique key and the
-- original values (a conflict when no row has them). SQLite end to end.
local write = require("dbdash.db.write")
local eq = MiniTest.expect.equality

local url
local T = MiniTest.new_set({
  hooks = {
    pre_case = function()
      url = "sqlite:///" .. vim.fs.normalize(vim.fn.tempname()) .. ".db"
    end,
  },
})

---Commit and wait: err, results.
---@return any err, any results
local function commit(ops)
  local done, err, res = false, nil, nil
  write.commit(
    url,
    ops,
    { options = url:find("^sqlite") and { create = true } or {} },
    function(e, r)
      done, err, res = true, e, r
    end
  )
  vim.wait(10000, function()
    return done
  end, 5)
  assert(done, "the write did not finish")
  return err, res
end

local function rows(sql)
  local err, res = commit({ { op = "exec", stmt = sql } })
  assert(not err, tostring(err))
  return res[1].rows
end

local function setup_table()
  local err = commit({
    {
      op = "exec",
      stmt = "CREATE TABLE t (id INTEGER PRIMARY KEY, name TEXT, n REAL, b BLOB, flag BOOLEAN)",
    },
  })
  eq(err, nil)
end

T["insert, update, delete: values bound (quotes, NULL, big integers, blobs, booleans)"] = function()
  setup_table()
  local err, res = commit({
    { op = "insert", table = "t", row = { id = 1, name = "it's", n = 1.5, flag = true } },
    { op = "insert", table = "t", row = { id = 2, name = vim.NIL, b = "\255\0x" } },
    {
      op = "insert",
      table = "t",
      row = { id = "9007199254740993", name = "big" },
      returning = { "id", "name" },
    },
  })
  eq(err, nil)
  eq(res[1].affected, 1)
  eq(res[3].rows, { { "9007199254740993", "big" } })
  eq(rows("SELECT id, name, n, hex(b), flag FROM t ORDER BY id"), {
    { 1, "it's", 1.5, "", true },
    { 2, vim.NIL, vim.NIL, "FF0078", vim.NIL },
    { "9007199254740993", "big", vim.NIL, "", vim.NIL },
  })
  err, res = commit({
    {
      op = "update",
      table = "t",
      key = { id = 1 },
      values = { name = "new" },
      original = { name = "it's" },
    },
    { op = "delete", table = "t", key = { id = 2 }, original = { name = vim.NIL } },
  })
  eq(err, nil)
  eq({ res[1].affected, res[2].affected }, { 1, 1 })
  eq(rows("SELECT id, name FROM t ORDER BY id"), { { 1, "new" }, { "9007199254740993", "big" } })
end

T["a conflict (the row changed since it was read) rolls the whole commit back"] = function()
  setup_table()
  commit({ { op = "insert", table = "t", row = { id = 1, name = "a" } } })
  local err = commit({
    { op = "insert", table = "t", row = { id = 5, name = "e" } },
    {
      op = "update",
      table = "t",
      key = { id = 1 },
      values = { name = "b" },
      original = { name = "stale" },
    },
  })
  eq(err.phase, "conflict")
  eq(err.op, 2)
  eq(err.message:find("^update of t: no row has its key") ~= nil, true)
  eq(rows("SELECT id, name FROM t ORDER BY id"), { { 1, "a" } })
  -- a constraint error names its operation too
  err = commit({
    { op = "insert", table = "t", row = { id = 7 } },
    { op = "insert", table = "t", row = { id = 1 } },
  })
  eq(err.op, 2)
  eq(err.message:find("^insert of t: UNIQUE constraint failed") ~= nil, true)
  eq(rows("SELECT count(*) FROM t"), { { 1 } })
end

T["exec: params bound to the placeholders in order, across statements"] = function()
  setup_table()
  local err = commit({
    {
      op = "exec",
      stmt = "INSERT INTO t (id, name) VALUES (?, ?); INSERT INTO t (id, name) VALUES (?, ?)",
      params = { 1, "x'); DROP TABLE t; --", 2, vim.NIL },
    },
  })
  eq(err, nil)
  eq(rows("SELECT id, name FROM t ORDER BY id"), { { 1, "x'); DROP TABLE t; --" }, { 2, vim.NIL } })
  err = commit({ { op = "exec", stmt = "SELECT ?, ?", params = { 1 } } })
  eq(err.message:find("more parameters than the 1 given") ~= nil, true)
  err = commit({ { op = "exec", stmt = "SELECT ?", params = { 1, 2 } } })
  eq(err.message:find("2 parameters given, the statements have 1") ~= nil, true)
end

T["shapes are checked; names are quoted identifiers; drivers that cannot write say so"] = function()
  eq(write.check({ op = "upsert" }), 'unknown operation "upsert" (insert, update, delete, exec)')
  eq(
    write.check({ op = "insert", table = "t", row = {} }),
    "insert: row is a mapping of columns to values"
  )
  eq(
    write.check({ op = "update", table = "t", key = { id = 1 } }),
    "update: values is a mapping of columns to values"
  )
  eq(write.check({ op = "exec", stmt = "x", params = { a = 1 } }), "params is a list of values")
  local err = commit({ { op = "insert", table = "t; DROP TABLE t", row = { a = 1 } } })
  eq(err.message:find("Invalid SQL identifier") ~= nil, true)
  url = "lua://x.lua"
  err = commit({ { op = "insert", table = "t", row = { a = 1 } } })
  eq(err.message:find("lua:// cannot write: give the panel write.handler") ~= nil, true)
end

return T
