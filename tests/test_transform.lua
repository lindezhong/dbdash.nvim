-- query.transform: Lua that reshapes the result of any database. Every source goes
-- query -> transform -> rows check.
local sched = require("dbdash.dashboard")
local h = require("tests.helpers")
local eq = MiniTest.expect.equality

local dir, notes
local real_notify = vim.notify
local T = MiniTest.new_set({
  hooks = {
    pre_case = function()
      dir = vim.fn.tempname()
      vim.fn.mkdir(dir, "p")
      require("dbdash").setup({ lua = { confirm = false } }) -- trust is tested in test_trust.lua
      notes = {} -- failed refreshes notify (errors.notify = "once"); checked below
      ---@diagnostic disable-next-line: duplicate-set-field (replaced for the test)
      vim.notify = function(msg, level)
        notes[#notes + 1] = { msg = msg, level = level }
      end
    end,
    post_case = function()
      vim.notify = real_notify
      h.close_http_servers()
      require("dbdash").setup({})
      for _, d in ipairs(sched.list()) do
        sched.stop(d.path)
      end
    end,
  },
})

---Start a dashboard from config lines and wait for its first result (or error).
local function run(name, lines)
  local path = dir .. "/" .. name .. ".yaml"
  vim.fn.writefile(lines, path)
  require("dbdash.view.dashboard").start(path, { no_show = true })
  local d = assert(sched.get(sched.normalize(path)), "dashboard did not start")
  local p = d.panels[1]
  vim.wait(20000, function()
    return (p.state.result or p.state.error) ~= nil and not p.running
  end, 10)
  return p
end

-- A transform that doubles the numeric second column and renames it.
local TRANSFORM = {
  "  transform: |",
  "    local out = {}",
  "    for _, r in ipairs(rs.rows) do out[#out + 1] = { r[1], r[2] * args.f } end",
  "    return { columns = { { name = 'k', type = 'string' }, { name = 'v', type = 'integer' } },",
  "             rows = out }",
}

local function board(url, sql)
  local lines = {
    ("database: { url: %q }"):format(url),
    "query:",
    "  args: [{ name: f, type: int, default: 2 }]",
    ("  sql: %q"):format(sql),
  }
  vim.list_extend(lines, TRANSFORM)
  lines[#lines + 1] = "show: { type: table }"
  return lines
end

T["sqlite: the transform's rows replace the result"] = function()
  local p = run("sqlite", board("sqlite:///:memory:", "SELECT 'a' AS name, 21 AS n"))
  eq(p.state.error, nil)
  eq(
    { p.state.result.columns[1].name, p.state.result.columns[2].name, p.state.result.rows },
    { "k", "v", { { "a", 42 } } }
  )
end

T["template in the transform; errors point at the YAML line"] = function()
  local p = run("tpl", {
    "database: { url: 'sqlite:///:memory:' }",
    "query:",
    "  args: [{ name: f, type: int, default: 3 }]",
    "  sql: SELECT 5 AS n",
    "  transform: |",
    "    return { columns = { { name = 'n', type = 'unknown' } }, rows = { { rs.rows[1][1] * {{ args.f }} } } }",
  })
  eq(p.state.result.rows, { { 15 } })
  eq(notes, {}) -- a successful refresh does not notify
  p = run("bad", {
    "database: { url: 'sqlite:///:memory:' }",
    "query:",
    "  sql: SELECT 5 AS n",
    "  transform: |",
    "    local x = nil",
    "    return x.y",
  })
  eq(p.state.error.phase, "transform")
  eq(p.state.error.message:find("bad.yaml:6: attempt to index local 'x'", 1, true) ~= nil, true)
  eq(#notes, 1)
  eq(notes[1].level, vim.log.levels.ERROR)
  eq(
    -- the config file first: which dashboard it is
    notes[1].msg:find("^dbdash: [^\n]*bad%.yaml: transform error: .*bad%.yaml:6: attempt") ~= nil,
    true
  )
end

T["rs is the result set: columns with types, dbdash.null, rs:index and rs:get"] = function()
  local p = run("shape", {
    "database: { url: 'sqlite:///:memory:' }",
    "query:",
    "  sql: SELECT 1 AS a, NULL AS b, DATE('2026-12-09') AS d",
    "  transform: |",
    "    local names = {}",
    "    for _, c in ipairs(rs.columns) do names[#names + 1] = c.name .. ':' .. c.type end",
    "    return {",
    "      columns = { { name = 'cols', type = 'string' }, { name = 'b_null', type = 'boolean' },",
    "                  { name = 'i', type = 'integer' }, { name = 'd', type = 'string' } },",
    "      rows = { { table.concat(names, ','), rs.rows[1][2] == dbdash.null, rs:index('d'),",
    "                 rs:get(1, 'd') } },",
    "    }",
  })
  eq(p.state.error, nil)
  eq(p.state.result.rows, { { "a:integer,b:null,d:string", true, 3, "2026-12-09" } })
  -- returning rs keeps its types; a new column needs its own
  p = run("keep", {
    "database: { url: 'sqlite:///:memory:' }",
    "query:",
    "  sql: SELECT 1.5 AS m, NULL AS b",
    "  transform: |",
    "    table.insert(rs.columns, { name = 'x', type = 'integer' })",
    "    for _, r in ipairs(rs.rows) do r[#r + 1] = 7 end",
    "    return rs",
  })
  eq(p.state.error, nil)
  eq(
    vim.tbl_map(function(c)
      return c.name .. ":" .. c.type
    end, p.state.result.columns),
    { "m:number", "b:null", "x:integer" }
  )
  eq(p.state.result.rows, { { 1.5, vim.NIL, 7 } })
end

T["every source's transform gets a result set; what it returns is checked"] = function()
  -- lua://: the script returns a result set; the transform reshapes it
  local p = run("lua_rs", {
    "database: { url: 'lua://' }",
    "query:",
    [[  sql: 'return { columns = { { name = "n", type = "integer" } }, rows = { { 3 }, { 4 } } }']],
    "  transform: |",
    "    for _, r in ipairs(rs.rows) do r[1] = r[1] * 2 end",
    "    return rs",
  })
  eq(p.state.error, nil)
  eq(p.state.result.rows, { { 6 }, { 8 } })
  -- http: one row of status, headers, raw_headers, body, raw
  local base = h.http_server(function()
    local body = '{"items":[{"name":"a","count":2}]}'
    return "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nX-Page: 1\r\nContent-Length: "
      .. #body
      .. "\r\n\r\n"
      .. body
  end)
  p = run("http", {
    ("database: { url: %q }"):format(base .. "/v1"),
    "query:",
    "  sql: curl items",
    "  transform: |",
    "    local out = {}",
    "    for _, it in ipairs(rs:get(1, 'body').items) do",
    "      local h = rs:get(1, 'headers')",
    "      out[#out + 1] = { it.name, it.count, h['x-page'], rs:get(1, 'status') }",
    "    end",
    "    return {",
    "      columns = { { name = 'name', type = 'string' }, { name = 'n', type = 'integer' },",
    "                  { name = 'page', type = 'string' }, { name = 'status', type = 'integer' } },",
    "      rows = out,",
    "    }",
  })
  eq(p.state.error, nil)
  eq(p.state.result.rows, { { "a", 2, "1", 200 } })
  -- the transform's value is checked
  p = run("http_bad", {
    ("database: { url: %q }"):format(base),
    "query:",
    "  sql: curl",
    [[  transform: 'return rs:get(1, "body").items']],
  })
  local msg = "the result is not { columns, rows } (got a list) (:help dbdash-result)"
  eq(p.state.error.phase, "transform")
  eq(p.state.error.message, msg)
  eq(notes[#notes].level, vim.log.levels.ERROR)
  eq(notes[#notes].msg:match("http_bad%.yaml: (.*)$"), "transform error: " .. msg)
  -- without a transform the response is shown as it is
  p = run("http_plain", { ("database: { url: %q }"):format(base), "query: { sql: curl }" })
  eq(p.state.error, nil)
  eq(p.state.result.rows[1][1], 200)
  eq(#notes, 1) -- one per failing dashboard; the successful ones did not notify
end

T["http: cookies the server sets reach the next refresh through the -c / -b file"] = function()
  local base, seen = h.http_server(function(_, n)
    local set = n == 1 and "Set-Cookie: token=fresh; Path=/\r\n" or ""
    return "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\n"
      .. set
      .. "Content-Length: 2\r\n\r\n[]"
  end)
  local lines = {
    ("database: { url: %q }"):format(base),
    "query:",
    "  sql: curl -b jar.txt -c jar.txt -b 'token=initial; user=me'",
  }
  local p = run("cookies", lines)
  eq(p.state.error, nil)
  p:set({ result = vim.NIL, error = vim.NIL })
  p:emit("panel:tick")
  vim.wait(5000, function()
    return #seen >= 2 and not p.running
  end, 10)
  eq(seen[1].headers.cookie, "token=initial; user=me")
  eq(seen[2].headers.cookie, "token=fresh; user=me") -- the file's cookie wins over -b's
  eq(vim.fn.readfile(dir .. "/cookies.yaml"), lines) -- the config is never written
  eq(vim.fn.filereadable(dir .. "/jar.txt"), 1)
  -- the file outlives the dashboard, as with curl: a new start sends it again
  sched.stop(sched.normalize(dir .. "/cookies.yaml"))
  run("cookies", lines)
  eq(seen[3].headers.cookie, "token=fresh; user=me")
  -- without -b / -c nothing is kept
  local plain = { ("database: { url: %q }"):format(base), "query: { sql: curl }" }
  run("nocookies", plain)
  eq(seen[4].headers.cookie, nil)
end

local DATABASES = {
  {
    "postgres",
    "postgres://dbdash:dbdash_pw@127.0.0.1:15432/dbdash_test",
    "SELECT 'a' AS name, 21 AS n",
  },
  {
    "mysql",
    "mysql://dbdash:dbdash_pw@127.0.0.1:13306/dbdash_test",
    "SELECT 'a' AS name, 21 AS n",
  },
  { "mssql", "mssql://sa:Dbdash_pw1@127.0.0.1:11433/master", "SELECT 'a' AS name, 21 AS n" },
  {
    "cassandra",
    "cassandra://cassandra:cassandra@127.0.0.1:19042/system",
    "SELECT cluster_name, native_protocol_version FROM system.local",
  },
  { "redis", "redis://:dbdash_pw@127.0.0.1:16379/0", "INFO server" },
  {
    "mongodb",
    "mongodb://dbdash:dbdash_pw@127.0.0.1:17017/admin?authSource=admin",
    '{"operation":"aggregate","pipeline":[{"$documents":[{"name":"a","n":21}]}]}',
  },
}

for _, db in ipairs(DATABASES) do
  T["it: transform works on " .. db[1]] = function()
    h.require_it()
    local p = run(db[1], {
      ("database: { url: %q }"):format(db[2]),
      "query:",
      ("  sql: %q"):format(db[3]),
      "  transform: |",
      "    return { columns = { { name = 'columns', type = 'integer' }, { name = 'rows', type = 'integer' },",
      "                         { name = 'first', type = 'string' } },",
      "             rows = { { #rs.columns, #rs.rows, rs.columns[1].name } } }",
    })
    eq(p.state.error, nil)
    eq(p.state.result.columns[1].name, "columns")
    eq(p.state.result.rows[1][1] >= 1 and p.state.result.rows[1][2] >= 1, true)
  end
end

return T
