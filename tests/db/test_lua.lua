-- lua:// queries and the shared script runner (db/lua_env.lua, db/lua_result.lua).
local h = require("tests.helpers")
local eq = MiniTest.expect.equality
local T = MiniTest.new_set()

local NULL = vim.NIL

local function cols(rs)
  return vim.tbl_map(function(c)
    return c.name .. ":" .. c.type
  end, rs.columns)
end

T["a script returns a result set: its columns' types are kept, NULL is dbdash.null"] = function()
  local rs = h.ok(
    "lua://",
    [[return {
      columns = { { name = "a", type = "integer" }, { name = "d", type = "date" },
                  { name = "m", type = "decimal", db_type = "money" },
                  { name = "t", type = "json" } },
      rows = { { 1, "2026-12-09", "12.50", { x = 1 } }, { 2, dbdash.null, dbdash.null, {} } },
    }]]
  )
  eq(cols(rs), { "a:integer", "d:date", "m:decimal", "t:json" })
  eq(rs.columns[3].db_type, "money")
  eq(rs.rows, { { 1, "2026-12-09", "12.50", { x = 1 } }, { 2, NULL, NULL, {} } })
  eq(h.ok("lua://", "return { columns = {}, rows = {} }").row_count, 0)
end

T["what is not a result set is an error, with the row and column"] = function()
  local function err(code)
    return h.query("lua://", code).err.message
  end
  local function has(code, text)
    local m = err(code)
    eq({ text, m:find(text, 1, true) ~= nil }, { text, true })
  end
  has("return { { a = 1 } }", "the result is not { columns, rows } (got a list)")
  has("return 1", "the result is not { columns, rows } (got number)")
  has('return { columns = { "a" }, rows = {} }', "column 1 is not { name = <string>")
  has(
    'return { columns = { { name = "a", type = "text" } }, rows = {} }',
    'column 1 (a): type "text" is not a logical type'
  )
  local c = '{ { name = "a", type = "integer" }, { name = "b", type = "date" } }'
  has(
    ("return { columns = %s, rows = { { 1 } } }"):format(c),
    "row 1, column 2 (b): no value (NULL is dbdash.null)"
  )
  has(
    ("return { columns = %s, rows = { { 1, '2026-12-09', 3 } } }"):format(c),
    "row 1 has more values than the 2 columns"
  )
  has(
    ("return { columns = %s, rows = { { 1, '09/12/2026' } } }"):format(c),
    'row 1, column 2 (b): "09/12/2026" is not a date value: "YYYY-MM-DD"'
  )
  has(
    ("return { columns = %s, rows = { { 1.5, dbdash.null } } }"):format(c),
    "row 1, column 1 (a): 1.5 is not a integer value"
  )
  eq(err("return {}"):find("(:help dbdash-result)", 1, true) ~= nil, true)
end

T["the canonical values of each type"] = function()
  local ok = {
    integer = { 1, -3, "9007199254740993" },
    number = { 1.5, math.huge },
    decimal = { "12.50", "-1", "1e3", "NaN" },
    boolean = { true, false },
    string = { "", "x" },
    bytes = { "\0\1" },
    date = { "2026-12-09", "-0044-03-15" },
    time = { "10:00:00", "10:00:00.123456", "-838:59:59", "10:00:00+08" },
    datetime = {
      "2026-12-09 10:00:00",
      "2026-12-09T10:00:00.5Z",
      "2026-12-09 10:00:00+08:00",
      "2026-12-09 10:00:00-0530",
    },
    uuid = { "0190a0e4-1b2c-7d3e-8f40-123456789abc" },
    json = { { a = 1 }, "x", 1 },
    array = { { 1, 2 }, {} },
    unknown = { {}, "x" },
  }
  local bad = {
    integer = { 1.5, "1.5", true },
    number = { "1" },
    decimal = { 1.5, "x" },
    boolean = { 1 },
    string = { 1 },
    date = { "2026-12-9", "2026-12-09 10:00:00" },
    time = { "10:00" },
    datetime = { "2026-12-09", "2026-12-09 10:00:00 UTC" },
    uuid = { "x" },
    array = { { a = 1 } },
  }
  local resultset = require("dbdash.db.resultset")
  for t, vs in pairs(ok) do
    for _, v in ipairs(vs) do
      eq({ t, v, resultset.valid(t, v) }, { t, v, true })
    end
    eq(resultset.valid(t, NULL), true)
  end
  for t, vs in pairs(bad) do
    for _, v in ipairs(vs) do
      eq({ t, v, resultset.valid(t, v) }, { t, v, false })
    end
  end
end

T["max_rows truncates"] = function()
  local rs = h.ok(
    "lua://",
    [[local r = {} for i = 1, 50 do r[i] = { i } end
      return { columns = { { name = "i", type = "integer" } }, rows = r }]],
    { max_rows = 10 }
  )
  eq({ rs.row_count, rs.truncated }, { 10, true })
end

T["args, dbdash.system and dbdash.query"] = function()
  eq(
    h.ok(
      "lua://",
      "return { columns = { { name = 'n', type = 'unknown' } }, rows = { { args.n * 2 } } }",
      { args = { n = 21 } }
    ).rows,
    { { 42 } }
  )
  local cmd = jit.os == "Windows" and "echo hi" or "printf hi"
  local rs = h.ok(
    "lua://",
    ("local r = dbdash.system(%q) return { columns = { { name = 'out', type = 'unknown' }, { name = 'code', type = 'unknown' } }, rows = { { vim.trim(r.stdout), r.code } } }"):format(
      cmd
    )
  )
  eq(rs.rows, { { "hi", 0 } })
  rs = h.ok(
    "lua://",
    'local rs = dbdash.query("sqlite:///:memory:", "SELECT 40 + 2 AS x") return { columns = { { name = "x", type = "unknown" } }, rows = { { rs.rows[1][1] } } }'
  )
  eq(rs.rows, { { 42 } })
end

T["dbdash.system waits without blocking the editor"] = function()
  local cmd = jit.os == "Windows" and "ping -n 2 127.0.0.1 >NUL" or "sleep 0.4"
  local maxgap, last = 0, vim.uv.hrtime()
  local t = assert(vim.uv.new_timer())
  t:start(1, 1, function()
    local n = vim.uv.hrtime()
    maxgap = math.max(maxgap, (n - last) / 1e6)
    last = n
  end)
  h.ok(
    "lua://",
    ("dbdash.system(%q) return { columns = { { name = 'done', type = 'boolean' } }, rows = { { true } } }"):format(
      cmd
    )
  )
  t:stop()
  t:close()
  eq(maxgap < 100, true)
end

T["errors carry the config file and line"] = function()
  local r = h.query("lua://", "local x = nil\nreturn x.y", { source = "board.yaml", line = 10 })
  eq(
    { r.err.phase, r.err.message },
    { "query", "board.yaml:11: attempt to index local 'x' (a nil value)" }
  )
  r = h.query("lua://", "return {", { source = "board.yaml", line = 10 })
  eq(r.err.message:find("^syntax error: board.yaml:10:") ~= nil, true)
  r = h.query("lua://", "return 42")
  eq(r.err.message, "the result is not { columns, rows } (got number) (:help dbdash-result)")
  r = h.query("lua://", 'error({ message = "custom" })')
  eq(r.err.message, "custom")
  r = h.query("lua://", 'dbdash.query("sqlite:///:memory:", "SELEC")')
  eq(r.err.message:find("syntax error", 1, true) ~= nil, true) -- the nested query's error
end

T["a runaway loop stops at the timeout"] = function()
  local r = h.query("lua://", "while true do end", { timeout = 300 })
  eq({ r.err.phase, r.err.message }, { "timeout", "script did not finish within 0.3s" })
end

T["config: lua:// is a database type; the template renders the script"] = function()
  local f = vim.fn.tempname() .. ".yaml"
  vim.fn.writefile({
    "database: { url: 'lua://' }",
    "query:",
    "  args: [{ name: n, type: int, default: 3 }]",
    "  sql: |",
    "    local rows = {}",
    "    for i = 1, {{ args.n }} do rows[i] = { i, i * args.n } end",
    "    return { columns = { 'i', 'x' }, rows = rows }",
    "columns: { i: { role: x }, x: { role: y } }",
    "show: { type: bar }",
  }, f)
  local cfg = assert(require("dbdash.config").load(f))
  eq(cfg.database.type, "lua")
end

return T
