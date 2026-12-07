local redis = require("dbdash.db.drivers.redis")
local h = require("tests.helpers")
local map = require("dbdash.util.map")
local eq = MiniTest.expect.equality
local T = MiniTest.new_set()

local function parse(bytes)
  return redis.read_reply(h.fake_socket(bytes))
end

T["RESP2 and RESP3 replies"] = function()
  eq(parse("+OK\r\n"), "OK")
  eq(parse(":42\r\n"), 42)
  eq(parse(":9007199254740993\r\n"), "9007199254740993")
  eq(parse("$5\r\nhe\r\nl\r\n"), "he\r\nl")
  eq(parse("$-1\r\n"), vim.NIL)
  eq(parse("*3\r\n:1\r\n$1\r\na\r\n*-1\r\n"), { 1, "a", vim.NIL })
  eq(parse("_\r\n"), vim.NIL)
  eq(parse(",3.5\r\n"), 3.5)
  eq(parse("#t\r\n"), true)
  eq(parse("=8\r\ntxt:abcd\r\n"), "abcd")
  eq(parse("(123456789012345678901\r\n"), "123456789012345678901")
  local m = parse("%2\r\n+b\r\n:1\r\n+a\r\n:2\r\n")
  eq(map.keys(m --[[@as table]]), { "b", "a" })
  eq(parse("~2\r\n+x\r\n+y\r\n"), { "x", "y" })
  eq(parse("|1\r\n+meta\r\n+v\r\n:7\r\n"), 7)
  eq(parse("-ERR bad\r\n").redis_error, "ERR bad")
end

T["encode"] = function()
  eq(redis.encode({ "SET", "k", "a b" }), "*3\r\n$3\r\nSET\r\n$1\r\nk\r\n$3\r\na b\r\n")
end

T["tokenize like redis-cli"] = function()
  eq(redis.tokenize([[HGETALL "user:1001"]]), { "HGETALL", "user:1001" })
  eq(redis.tokenize([[SET k "a\nb\x41" 'it\'s' x\ y]]), { "SET", "k", "a\nbA", "it's", "x y" })
  eq(redis.tokenize("  GET   k  "), { "GET", "k" })
  eq(redis.tokenize('SET k ""'), { "SET", "k", "" })
  eq(pcall(redis.tokenize, 'GET "open'), false)
end

T["mappers"] = function()
  local rs = redis.mappers.HGETALL({ "f1", "v1", "f2", "v2" }, { "HGETALL", "h" }, 100)
  eq({ rs:column_names(), rs.rows }, { { "field", "value" }, { { "f1", "v1" }, { "f2", "v2" } } })
  rs = redis.mappers.ZRANGE(
    { "a", "1.5", "b", "2" },
    { "ZRANGE", "z", "0", "-1", "WITHSCORES" },
    100
  )
  eq({ rs.rows, rs.columns[2].type }, { { { "a", 1.5 }, { "b", 2 } }, "number" })
  rs = redis.mappers.INFO(
    "# Server\r\nredis_version:7.4.1\r\nuptime_in_seconds:12\r\n# Clients\r\nconnected_clients:1\r\n",
    { "INFO" },
    100
  )
  eq(rs.rows[1], { "server", "redis_version", "7.4.1" })
  eq(rs.rows[3], { "clients", "connected_clients", 1 })
  rs = redis.mappers.XRANGE(
    { { "1-0", { "temp", "20", "hum", "40" } }, { "2-0", { "temp", "21", "wind", "3" } } },
    { "XRANGE", "s", "-", "+" },
    100
  )
  eq(rs:column_names(), { "id", "temp", "hum", "wind" })
  eq(rs.rows[2], { "2-0", "21", vim.NIL, "3" })
  rs = redis.mappers.LRANGE({ "a", "b", "c" }, { "LRANGE", "l", "0", "-1" }, 2)
  eq({ rs.rows, rs.truncated }, { { { 0, "a" }, { 1, "b" } }, true })
end

T["writes: one script; * the string keys, any other table a hash"] = function()
  local stmt, params = redis.write.statement({
    op = "update",
    table = "user:1",
    key = { field = "name" },
    values = { value = "Bo" },
    original = { field = "name", value = "Ann" },
  })
  eq(stmt:match('^EVAL "') ~= nil and stmt:match(" 1$") ~= nil, true)
  eq(redis.tokenize(stmt)[2]:find("redis.call('HGET', k, f)", 1, true) ~= nil, true)
  eq(params, { "user:1", "1", "name", "1", "Ann", "Bo", "update" })
  eq(
    select(2, redis.write.statement({ op = "insert", table = "*", row = { key = "k", value = 3 } })),
    { "k", "0", "", "0", "", 3, "insert" }
  )
  eq(
    select(
      2,
      redis.write.statement({
        op = "delete",
        table = "*",
        key = { key = "k" },
        original = { value = vim.NIL },
      })
    ),
    { "k", "0", "", "2", "", "", "delete" }
  )
  local ok, e = pcall(
    redis.write.statement,
    { op = "update", table = "*", key = { id = 1 }, values = { value = 1 } }
  )
  eq({ ok, e.message }, { false, "update: the key has columns key (table *: the string keys)" })
end

-- Integration (make it) ---------------------------------------------------------------------

local URL = "redis://:dbdash_pw@127.0.0.1:16379/0"

T["it: commands map to tables"] = function()
  h.require_it()
  h.ok(URL, "DEL user:1 visits list set z stream")
  h.ok(URL, 'HSET user:1 name "Ann Lee" age 30')
  h.ok(URL, "SET visits 42")
  h.ok(URL, "RPUSH list a b c")
  h.ok(URL, "SADD set x")
  h.ok(URL, "ZADD z 1.5 a 2 b")
  h.ok(URL, "XADD stream 1-0 temp 20")
  local rs = h.ok(URL, "HGETALL user:1")
  eq(rs.rows, { { "name", "Ann Lee" }, { "age", "30" } })
  eq(h.ok(URL, "GET visits").rows, { { "visits", "42" } })
  eq(h.ok(URL, "MGET visits nope").rows, { { "visits", "42" }, { "nope", vim.NIL } })
  eq(h.ok(URL, "LRANGE list 1 -1").rows, { { 1, "b" }, { 2, "c" } })
  eq(h.ok(URL, "ZRANGE z 0 -1 WITHSCORES").rows, { { "a", 1.5 }, { "b", 2 } })
  eq(h.ok(URL, "SMEMBERS set").rows, { { "x" } })
  eq(h.ok(URL, "XRANGE stream - +").rows, { { "1-0", "20" } })
  eq(h.ok(URL, "INCR visits").rows, { { 43 } })
  local info = h.ok(URL, "INFO server")
  eq(info:column_names(), { "section", "key", "value" })
end

T["it: SCAN iterates to the end and respects max_rows"] = function()
  h.require_it()
  local args = {}
  for i = 1, 250 do
    args[#args + 1] = "scan:" .. i
    args[#args + 1] = "v"
  end
  h.ok(URL, "MSET " .. table.concat(args, " "))
  local rs = h.ok(URL, "SCAN 0 MATCH scan:* COUNT 50")
  eq(rs.row_count, 250)
  rs = h.ok(URL, "SCAN 0 MATCH scan:* COUNT 50", { max_rows = 30 })
  eq({ rs.row_count, rs.truncated }, { 30, true })
end

T["it: errors"] = function()
  h.require_it()
  local r = h.query("redis://:wrong@127.0.0.1:16379", "PING")
  eq({ r.err.phase, r.err.code }, { "auth", "WRONGPASS" })
  r = h.query(URL, "HGETALL visits")
  eq({ r.err.phase, r.err.code }, { "query", "WRONGTYPE" })
  r = h.query(URL, "NOSUCHCOMMAND x")
  eq(r.err.phase, "query")
  r = h.query("redis://127.0.0.1:1", "PING")
  eq(r.err.phase, "connect")
end

T["it: writes: parameters as arguments, conflicts, string keys and hashes"] = function()
  h.require_it()
  h.ok(URL, "DEL dbdash_w:k dbdash_w:h")
  local err, results = h.write(URL, {
    { op = "exec", stmt = "HSET dbdash_w:h", params = { "name", 'it\'s "x"', "n", 2 } },
  })
  eq({ err, results[1].rows[1][1] }, { nil, 2 })
  err = h.write(URL, {
    { op = "insert", table = "*", row = { key = "dbdash_w:k", value = "a" } },
    {
      op = "update",
      table = "dbdash_w:h",
      key = { field = "name" },
      values = { value = "new" },
      original = { value = 'it\'s "x"' },
    },
  })
  eq(err, nil)
  eq(h.ok(URL, "HGET dbdash_w:h name").rows[1][1], "new")
  err = h.write(URL, { { op = "insert", table = "*", row = { key = "dbdash_w:k", value = "b" } } })
  eq({ err and err.phase }, { "conflict" })
  err = h.write(URL, {
    {
      op = "update",
      table = "*",
      key = { key = "dbdash_w:k" },
      values = { value = "c" },
      original = { value = "stale" },
    },
  })
  eq({ err and err.phase }, { "conflict" })
  err = h.write(URL, {
    { op = "delete", table = "dbdash_w:h", key = { field = "n" }, original = { value = "2" } },
    { op = "delete", table = "*", key = { key = "dbdash_w:k" } },
  })
  eq(err, nil)
  eq(h.ok(URL, "HGETALL dbdash_w:h").rows, { { "name", "new" } })
  eq(h.ok(URL, "EXISTS dbdash_w:k").rows[1][1], 0)
  err = h.write(URL, { { op = "exec", stmt = "SET a", params = { vim.NIL } } })
  eq(err.message, "parameter 1 is NULL: Redis has none")
end

return T
