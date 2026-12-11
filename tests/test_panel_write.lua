-- A panel's writes (ARCHITECTURE.md#writing): Panel:write through its database (one
-- transaction, then it queries again; inert meanwhile), write.handler instead of it, and
-- dbdash.insert/update/delete/exec/write in its Lua code.
local sched = require("dbdash.dashboard")
local eq = MiniTest.expect.equality

local dir, db
local T = MiniTest.new_set({
  hooks = {
    pre_case = function()
      dir = vim.fs.normalize(vim.fn.tempname())
      vim.fn.mkdir(dir, "p")
      db = dir .. "/data.db"
      require("dbdash").setup({ lua = { confirm = false } })
    end,
    post_case = function()
      for _, d in ipairs(sched.list()) do
        sched.stop(d.path)
      end
      require("dbdash").setup({})
    end,
  },
})

---Run statements on the database (created) and wait.
local function exec(sql)
  local err, done
  require("dbdash.db.write").commit(
    "sqlite:///" .. db,
    { { op = "exec", stmt = sql } },
    { options = { create = true } },
    function(e)
      err, done = e, true
    end
  )
  vim.wait(5000, function()
    return done
  end, 5)
  assert(not err, tostring(err))
end

local function settled(p)
  vim.wait(5000, function()
    return (p.state.result ~= nil or p.state.error ~= nil) and not p.running and not p.state.writing
  end, 10)
end

local function start(lines)
  local path = dir .. "/board.yaml"
  vim.fn.writefile(lines, path)
  require("dbdash.view.dashboard").start(path)
  local d = assert(sched.get(sched.normalize(path)), "dashboard did not start")
  settled(d.panels[1])
  return d
end

---Write and wait: err, results; the panel queried again.
local function write(p, ops)
  local done, err, res
  local before = p.state.run
  p:write(ops, function(e, r)
    done, err, res = true, e, r
  end)
  eq(p.state.writing, true)
  eq(p.node.attrs.inert ~= nil or not p.node.document, true)
  vim.wait(5000, function()
    return done
  end, 5)
  assert(done, "the write did not finish")
  vim.wait(5000, function()
    return p.state.run ~= before and not p.running
  end, 10)
  return err, res
end

T["Panel:write: one transaction on its database, then it queries again"] = function()
  exec("CREATE TABLE t (id INTEGER PRIMARY KEY, name TEXT)")
  local d = start({
    ("database: { url: 'sqlite:///%s' }"):format(db),
    "query: { sql: 'SELECT id, name FROM t ORDER BY id' }",
  })
  local p = d.panels[1]
  eq(#p.state.result.rows, 0)
  local err, res = write(p, {
    { op = "insert", table = "t", row = { id = 1, name = "a" } },
    { op = "insert", table = "t", row = { id = 2, name = "b" } },
  })
  eq(err, nil)
  eq(#res, 2)
  eq(p.state.writing, false)
  eq(p.node.attrs.inert, nil)
  eq(p.state.result.rows, { { 1, "a" }, { 2, "b" } })
  -- a conflict: nothing written, the error names the operation
  err = write(p, {
    { op = "delete", table = "t", key = { id = 1 } },
    {
      op = "update",
      table = "t",
      key = { id = 2 },
      values = { name = "c" },
      original = { name = "x" },
    },
  })
  eq({ err.phase, err.op }, { "conflict", 2 })
  eq(p.state.result.rows, { { 1, "a" }, { 2, "b" } })
end

T["write.handler: Lua given the changes writes them (here: to a log as well)"] = function()
  exec("CREATE TABLE t (id INTEGER PRIMARY KEY, name TEXT); CREATE TABLE log (msg TEXT)")
  local d = start({
    ("database: { url: 'sqlite:///%s' }"):format(db),
    "query: { sql: 'SELECT (SELECT group_concat(name) FROM t) AS names, (SELECT group_concat(msg) FROM log) AS log' }",
    "write:",
    "  handler: |",
    "    for _, c in ipairs(changes) do",
    "      dbdash.insert('log', { msg = c.op .. ' ' .. c.row.name })",
    "    end",
    "    return dbdash.write(changes)",
  })
  local p = d.panels[1]
  local err, res = write(p, { { op = "insert", table = "t", row = { id = 1, name = "ann" } } })
  eq(err, nil)
  eq(res[1].affected, 1)
  eq(p.state.result.rows, { { "ann", "insert ann" } })
end

T["write.handler errors name the config's line; a source that cannot write says so"] = function()
  local d = start({
    "database: { url: 'lua://' }",
    "query: { sql: 'return { { a = 1 } }' }",
    "write:",
    "  handler: |",
    "    error('nope')",
  })
  local err = write(d.panels[1], { { op = "insert", table = "t", row = { a = 1 } } })
  eq(err.phase, "write")
  eq(err.message:find("board.yaml:5: nope", 1, true) ~= nil, true)
  sched.stop(d.path)
  d = start({ "database: { url: 'lua://' }", "query: { sql: 'return { { a = 1 } }' }" })
  err = write(d.panels[1], { { op = "insert", table = "t", row = { a = 1 } } })
  eq(err.message:find("lua:// cannot write: give the panel write.handler", 1, true) ~= nil, true)
end

T["dbdash.insert/update/delete/exec in a panel's Lua: its database"] = function()
  exec("CREATE TABLE t (id INTEGER PRIMARY KEY, name TEXT)")
  local d = start({
    ("database: { url: 'sqlite:///%s' }"):format(db),
    "query: { sql: 'SELECT id, name FROM t ORDER BY id' }",
    "write:",
    "  handler: |",
    "    local n = dbdash.insert('t', { { id = 1, name = 'a' }, { id = 2, name = 'b' } })",
    "    local u = dbdash.update('t', { id = 1 }, { name = 'A' }, { name = 'a' })",
    "    local x = dbdash.delete('t', { id = 2 })",
    "    local rs, k = dbdash.exec('SELECT count(*) AS c FROM t WHERE name = ?', { 'A' })",
    "    return { n, u, x, rs.rows[1][1], k }",
  })
  local err, res = write(d.panels[1], {})
  eq(err, nil)
  eq(res, { 2, 1, 1, 1, 1 })
  eq(d.panels[1].state.result.rows, { { 1, "A" } })
end

return T
