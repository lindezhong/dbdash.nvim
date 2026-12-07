local cql = require("dbdash.db.drivers.cassandra")
local u = require("dbdash.crypto.util")
local h = require("tests.helpers")
local map = require("dbdash.util.map")
local eq = MiniTest.expect.equality
local T = MiniTest.new_set()

T["varint"] = function()
  eq(cql.varint("\0"), "0")
  eq(cql.varint("\127"), "127")
  eq(cql.varint("\255"), "-1")
  eq(cql.varint("\128"), "-128")
  eq(cql.varint(u.unhex("00ffffffffffffffffff")), "4722366482869645213695")
end

T["scalar values"] = function()
  local function d(id, hex)
    return cql.decode({ id = id }, u.unhex(hex))
  end
  eq(d(0x02, "7fffffffffffffff"), "9223372036854775807")
  eq(d(0x09, "ffffffff"), -1)
  eq(d(0x07, "3ff8000000000000"), 1.5)
  eq(d(0x06, "00000002" .. "04d2"), "12.34")
  eq(d(0x06, "00000003" .. "fb2e"), "-1.234")
  eq(d(0x0B, "0000000000000000"), "1970-01-01T00:00:00.000Z")
  eq(d(0x11, "80000000"), "1970-01-01")
  eq(d(0x12, "0000034630b8a000"), "01:00:00.000000000")
  eq(d(0x0C, "123e4567e89b12d3a456426614174000"), "123e4567-e89b-12d3-a456-426614174000")
  eq(d(0x10, "7f000001"), "127.0.0.1")
end

T["collections"] = function()
  local list = cql.decode(
    { id = 0x20, sub = { { id = 0x09 } } },
    u.unhex("00000002" .. "00000004" .. "00000001" .. "ffffffff")
  )
  eq(list, { 1, vim.NIL })
  local m = cql.decode(
    { id = 0x21, sub = { { id = 0x0D }, { id = 0x09 } } },
    u.unhex("00000001" .. "00000001" .. "61" .. "00000004" .. "00000007")
  )
  eq({ map.keys(m), m.a }, { { "a" }, 7 })
  eq(
    cql.type_name({ id = 0x21, sub = { { id = 0x0D }, { id = 0x20, sub = { { id = 0x09 } } } } }),
    "map<varchar, list<int>>"
  )
end

T["bound values: encoded by the marker's type, decoded back the same"] = function()
  local function rt(t, v)
    return cql.decode(t, cql.encode(t, v))
  end
  eq(rt({ id = 0x09 }, -5), -5)
  eq(rt({ id = 0x02 }, "9223372036854775807"), "9223372036854775807")
  eq(rt({ id = 0x02 }, "-9223372036854775808"), "-9223372036854775808")
  eq(rt({ id = 0x13 }, -32768), -32768)
  eq(rt({ id = 0x0E }, "-123456789012345678901234"), "-123456789012345678901234")
  eq(rt({ id = 0x0E }, 128), 128)
  eq(u.hex(cql.int_bytes(128)), "0080")
  eq(u.hex(cql.int_bytes(-129)), "ff7f")
  eq(u.hex(cql.int_bytes(-1, 4)), "ffffffff")
  eq(pcall(cql.int_bytes, 128, 1), false)
  eq(rt({ id = 0x06 }, "-1.234"), "-1.234")
  eq(rt({ id = 0x06 }, "12"), "12")
  eq(rt({ id = 0x07 }, 0.25), 0.25)
  eq(rt({ id = 0x08 }, 1.5), 1.5)
  eq(rt({ id = 0x04 }, false), false)
  eq(rt({ id = 0x0D }, "héllo"), "héllo")
  eq(rt({ id = 0x0B }, "2026-11-20T10:00:00.250Z"), "2026-11-20T10:00:00.250Z")
  eq(rt({ id = 0x11 }, "1969-12-31"), "1969-12-31")
  eq(rt({ id = 0x12 }, "23:59:59.000000001"), "23:59:59.000000001")
  eq(
    rt({ id = 0x0C }, "123e4567-e89b-12d3-a456-426614174000"),
    "123e4567-e89b-12d3-a456-426614174000"
  )
  eq(rt({ id = 0x10 }, "10.0.0.1"), "10.0.0.1")
  eq(rt({ id = 0x10 }, "fe80::1"), "fe80:0:0:0:0:0:0:1")
  eq(rt({ id = 0x20, sub = { { id = 0x09 } } }, { 1, vim.NIL, 3 }), { 1, vim.NIL, 3 })
  local m = rt({ id = 0x21, sub = { { id = 0x09 }, { id = 0x0D } } }, { ["7"] = "x" })
  eq(m["7"], "x")
  eq(cql.encode({ id = 0x09 }, vim.NIL), nil)
  eq(select(2, pcall(cql.encode, { id = 0x04 }, "yes")), '"yes" is not a boolean')
  eq(select(2, pcall(cql.encode, { id = 0x15 }, "1d")), "cannot bind a value of type duration")
end

T["writes are lightweight transactions: IF NOT EXISTS, IF <original>, IF EXISTS"] = function()
  local function st(op)
    return { cql.write.statement(op) }
  end
  eq(
    st({ op = "insert", table = "ks.t", row = { id = 1, name = "a" } }),
    { 'INSERT INTO "ks"."t" ("id", "name") VALUES (?, ?) IF NOT EXISTS', { 1, "a" } }
  )
  eq(
    st({
      op = "update",
      table = "t",
      key = { id = 1 },
      values = { name = "b" },
      original = { id = 1, name = "a", n = vim.NIL },
    }),
    {
      'UPDATE "t" SET "name" = ? WHERE "id" = ? IF "n" = ? AND "name" = ?',
      { "b", 1, vim.NIL, "a" },
    }
  )
  eq(
    st({ op = "delete", table = "t", key = { id = 1 } }),
    { 'DELETE FROM "t" WHERE "id" = ? IF EXISTS', { 1 } }
  )
end

-- Integration (make it) ---------------------------------------------------------------------

local BASE = "cassandra://cassandra:cassandra@127.0.0.1:19042"

T["it: types, paging and errors"] = function()
  h.require_it()
  h.ok(
    BASE,
    "CREATE KEYSPACE IF NOT EXISTS dbdash_it WITH replication = {'class': 'SimpleStrategy', 'replication_factor': 1}"
  )
  local URL = BASE .. "/dbdash_it"
  h.ok(
    URL,
    [[CREATE TABLE IF NOT EXISTS t (id int PRIMARY KEY, name text, big bigint, ratio double,
    price decimal, ok boolean, at timestamp, day date, tags list<text>, attrs map<text, int>,
    u uuid, addr inet, vi varint)]]
  )
  h.ok(
    URL,
    [[INSERT INTO t (id, name, big, ratio, price, ok, at, day, tags, attrs, u, addr, vi)
    VALUES (1, 'héllo', 9223372036854775807, 0.25, 12.34, true, '2026-11-20 10:00:00+0000',
    '2026-11-20', ['a', 'b'], {'x': 1}, 123e4567-e89b-12d3-a456-426614174000, '10.0.0.1', 123456789012345678901234)]]
  )
  local rs = h.ok(
    URL,
    "SELECT id, name, big, ratio, price, ok, at, day, tags, attrs, u, addr, vi FROM t WHERE id = 1"
  )
  local types = {}
  for i, c in ipairs(rs.columns) do
    types[i] = c.type
  end
  eq(types, {
    "integer",
    "string",
    "integer",
    "number",
    "decimal",
    "boolean",
    "datetime",
    "date",
    "array",
    "json",
    "uuid",
    "string",
    "integer",
  })
  eq(rs.rows[1], {
    1,
    "héllo",
    "9223372036854775807",
    0.25,
    "12.34",
    true,
    "2026-11-20T10:00:00.000Z",
    "2026-11-20",
    { "a", "b" },
    rs.rows[1][10],
    "123e4567-e89b-12d3-a456-426614174000",
    "10.0.0.1",
    "123456789012345678901234",
  })
  eq(rs.rows[1][10].x, 1)
  eq(rs.columns[10].db_type, "map<varchar, int>")

  -- Paging: more rows than one page.
  h.ok(URL, "CREATE TABLE IF NOT EXISTS p (k int, c int, PRIMARY KEY (k, c))")
  for i = 0, 11 do
    local vals = {}
    for c = i * 100, i * 100 + 99 do
      vals[#vals + 1] = ("INSERT INTO p (k, c) VALUES (1, %d)"):format(c)
    end
    h.ok(URL, "BEGIN UNLOGGED BATCH " .. table.concat(vals, "; ") .. "; APPLY BATCH")
  end
  rs = h.ok(URL, "SELECT c FROM p WHERE k = 1")
  eq(rs.row_count, 1200)
  rs = h.ok(URL, "SELECT c FROM p WHERE k = 1", { max_rows = 10 })
  eq({ rs.row_count, rs.truncated }, { 10, true })

  -- a row read is found again by its values (each type bound back as it was read)
  local cols = { "name", "big", "ratio", "price", "ok", "at", "day", "tags", "u", "addr", "vi" }
  local original = {}
  for i, c in ipairs(cols) do
    original[c] = rs.rows[1][i + 1]
  end
  local err = h.write(URL, {
    {
      op = "update",
      table = "t",
      key = { id = 1 },
      values = { name = "héllo" },
      original = original,
    },
  })
  eq(err, nil)

  local r = h.query(URL, "SELECT * FROM nope")
  eq({ r.err.phase, r.err.code }, { "query", "0x2200" })
  r = h.query("cassandra://cassandra:wrong@127.0.0.1:19042", "SELECT now() FROM system.local")
  eq(r.err.phase, "auth")
end

T["it: writes: bound values, conflicts (no transactions: each stands alone)"] = function()
  h.require_it()
  h.ok(
    BASE,
    "CREATE KEYSPACE IF NOT EXISTS dbdash_it WITH replication = {'class': 'SimpleStrategy', 'replication_factor': 1}"
  )
  local URL = BASE .. "/dbdash_it"
  h.ok(URL, "DROP TABLE IF EXISTS dbdash_w")
  h.ok(URL, "CREATE TABLE dbdash_w (id int PRIMARY KEY, name text)")
  local err = h.write(URL, {
    { op = "insert", table = "dbdash_w", row = { id = 1, name = "it's" } },
    { op = "insert", table = "dbdash_w", row = { id = 2, name = vim.NIL } },
  })
  eq(err, nil)
  err = h.write(URL, { { op = "insert", table = "dbdash_w", row = { id = 1, name = "again" } } })
  eq(
    { err and err.phase, err and err.message },
    { "conflict", "insert of dbdash_w: a row with its key exists" }
  )
  err = h.write(URL, {
    {
      op = "update",
      table = "dbdash_w",
      key = { id = 1 },
      values = { name = "new" },
      original = { name = "it's" },
    },
  })
  eq(err, nil)
  err = h.write(URL, {
    { op = "delete", table = "dbdash_w", key = { id = 2 }, original = { name = vim.NIL } },
    {
      op = "update",
      table = "dbdash_w",
      key = { id = 1 },
      values = { name = "x" },
      original = { name = "stale" },
    },
  })
  eq({ err and err.phase, err and err.op }, { "conflict", 2 })
  local rs = h.ok(URL, "SELECT id, name FROM dbdash_w")
  eq(rs.rows, { { 1, "new" } }) -- (the delete stays: no transaction)
  err = h.write(
    URL,
    { { op = "exec", stmt = "SELECT name FROM dbdash_w WHERE id = ?", params = { 1 } } }
  )
  eq(err, nil)
  err = h.write(
    URL,
    { { op = "exec", stmt = "SELECT name FROM dbdash_w WHERE id = ?", params = { "x" } } }
  )
  eq(err.message, 'value 1 (int): "x" is not an integer')
end

return T
