-- Cassandra driver (:help dbdash-databases): CQL native protocol v4 over TCP or TLS,
-- PasswordAuthenticator (SASL PLAIN), QUERY with paging, RESULT Rows mapped by column type.
-- With parameters: PREPARE (the types of the bind markers), then EXECUTE with the values
-- encoded by those types. Writes are lightweight transactions (IF): [applied] tells.
local bit = require("bit")
local ffi = require("ffi")
local dberr = require("dbdash.util.error")
local map = require("dbdash.util.map")
local resultset = require("dbdash.db.resultset")
local socket = require("dbdash.net.socket")

local M = {
  name = "cassandra",
  schemes = { "cassandra", "cql" },
  dialect = require("dbdash.db.dialect").make("cassandra", {}),
  capabilities = {
    tls = true,
    sql = true,
    query_language = "cql",
    write = true,
    transactions = false, -- (a logged BATCH is atomic, but has no isolation and no LWT across
    -- partitions: each operation stands alone)
    returning = false,
  },
}

local NULL = vim.NIL

local OP = {
  ERROR = 0x00,
  STARTUP = 0x01,
  READY = 0x02,
  AUTHENTICATE = 0x03,
  QUERY = 0x07,
  RESULT = 0x08,
  PREPARE = 0x09,
  EXECUTE = 0x0A,
  AUTH_CHALLENGE = 0x0E,
  AUTH_RESPONSE = 0x0F,
  AUTH_SUCCESS = 0x10,
}

local CONSISTENCY = {
  ANY = 0,
  ONE = 1,
  TWO = 2,
  THREE = 3,
  QUORUM = 4,
  ALL = 5,
  LOCAL_QUORUM = 6,
  EACH_QUORUM = 7,
  SERIAL = 8,
  LOCAL_SERIAL = 9,
  LOCAL_ONE = 10,
}

-- Big-endian primitives ---------------------------------------------------------------------

local function u16(n)
  return string.char(math.floor(n / 256) % 256, n % 256)
end

local function i32(n)
  n = n % 4294967296
  return string.char(
    math.floor(n / 16777216) % 256,
    math.floor(n / 65536) % 256,
    math.floor(n / 256) % 256,
    n % 256
  )
end

local function rd_u16(s, p)
  return s:byte(p) * 256 + s:byte(p + 1), p + 2
end

local function rd_i32(s, p)
  local a, b, c, d = s:byte(p, p + 3)
  local n = ((a * 256 + b) * 256 + c) * 256 + d
  if n >= 2147483648 then
    n = n - 4294967296
  end
  return n, p + 4
end

local function rd_string(s, p)
  local n
  n, p = rd_u16(s, p)
  return s:sub(p, p + n - 1), p + n
end

local function rd_bytes(s, p)
  local n
  n, p = rd_i32(s, p)
  if n < 0 then
    return nil, p
  end
  return s:sub(p, p + n - 1), p + n
end

local function string_map(t)
  local parts = { u16(#vim.tbl_keys(t)) }
  for k, v in pairs(t) do
    parts[#parts + 1] = u16(#k) .. k .. u16(#v) .. v
  end
  return table.concat(parts)
end

-- Value decoding --------------------------------------------------------------------------

---Two's-complement big-endian integer bytes -> decimal string.
function M.varint(b)
  if #b == 0 then
    return "0"
  end
  local bytes = { b:byte(1, -1) }
  local neg = bytes[1] >= 128
  if neg then -- magnitude = two's complement
    local carry = 1
    for i = #bytes, 1, -1 do
      local v = (255 - bytes[i]) + carry
      bytes[i] = v % 256
      carry = math.floor(v / 256)
    end
  end
  local digits = {}
  local function zero()
    for _, x in ipairs(bytes) do
      if x ~= 0 then
        return false
      end
    end
    return true
  end
  repeat
    local rem = 0
    for i = 1, #bytes do
      local cur = rem * 256 + bytes[i]
      bytes[i] = math.floor(cur / 10)
      rem = cur % 10
    end
    table.insert(digits, 1, tostring(rem))
  until zero()
  return (neg and "-" or "") .. table.concat(digits)
end

local function be_int(b)
  -- Exact for up to 8 bytes via the decimal string path when large.
  if #b <= 6 then
    local n = 0
    for i = 1, #b do
      n = n * 256 + b:byte(i)
    end
    if b:byte(1) >= 128 then
      n = n - 2 ^ (8 * #b)
    end
    return n
  end
  return resultset.integer(M.varint(b))
end

local function be_double(b)
  local buf = ffi.new("double[1]")
  ffi.copy(buf, b:reverse(), 8)
  return buf[0]
end

local function be_float(b)
  local buf = ffi.new("float[1]")
  ffi.copy(buf, b:reverse(), 4)
  return tonumber(buf[0])
end

local function uuid(b)
  local h = b:gsub(".", function(c)
    return ("%02x"):format(c:byte())
  end)
  return ("%s-%s-%s-%s-%s"):format(
    h:sub(1, 8),
    h:sub(9, 12),
    h:sub(13, 16),
    h:sub(17, 20),
    h:sub(21, 32)
  )
end

local function inet(b)
  if #b == 4 then
    return ("%d.%d.%d.%d"):format(b:byte(1, 4))
  end
  local parts = {}
  for i = 1, #b, 2 do
    parts[#parts + 1] = ("%x"):format(b:byte(i) * 256 + b:byte(i + 1))
  end
  return table.concat(parts, ":")
end

---Unsigned vint (protocol v5 / duration encoding).
local function rd_vint(s, p)
  local first = s:byte(p)
  local extra = 0
  local mask = 0x80
  while extra < 8 and bit.band(first, mask) ~= 0 do
    extra = extra + 1
    mask = bit.rshift(mask, 1)
  end
  local v = bit.band(first, mask - 1)
  for i = 1, extra do
    v = v * 256 + s:byte(p + i)
  end
  return v, p + 1 + extra
end

local function zigzag(v)
  if v % 2 == 0 then
    return v / 2
  end
  return -(v + 1) / 2
end

---@class dbdash.cql.Type
---@field id integer
---@field sub dbdash.cql.Type[]?
---@field fields { name: string, type: dbdash.cql.Type }[]?

local TYPE_NAMES = {
  [0x01] = "ascii",
  [0x02] = "bigint",
  [0x03] = "blob",
  [0x04] = "boolean",
  [0x05] = "counter",
  [0x06] = "decimal",
  [0x07] = "double",
  [0x08] = "float",
  [0x09] = "int",
  [0x0B] = "timestamp",
  [0x0C] = "uuid",
  [0x0D] = "varchar",
  [0x0E] = "varint",
  [0x0F] = "timeuuid",
  [0x10] = "inet",
  [0x11] = "date",
  [0x12] = "time",
  [0x13] = "smallint",
  [0x14] = "tinyint",
  [0x15] = "duration",
  [0x20] = "list",
  [0x21] = "map",
  [0x22] = "set",
  [0x30] = "udt",
  [0x31] = "tuple",
}

local LOGICAL = {
  ascii = "string",
  varchar = "string",
  bigint = "integer",
  counter = "integer",
  int = "integer",
  smallint = "integer",
  tinyint = "integer",
  varint = "integer",
  blob = "bytes",
  boolean = "boolean",
  decimal = "decimal",
  double = "number",
  float = "number",
  timestamp = "datetime",
  date = "date",
  time = "time",
  uuid = "uuid",
  timeuuid = "uuid",
  inet = "string",
  duration = "string",
  list = "array",
  set = "array",
  tuple = "array",
  map = "json",
  udt = "json",
}

local function read_type(s, p)
  local id
  id, p = rd_u16(s, p)
  local t = { id = id }
  if id == 0x0000 then
    t.custom, p = rd_string(s, p)
  elseif id == 0x20 or id == 0x22 then
    t.sub = {}
    t.sub[1], p = read_type(s, p)
  elseif id == 0x21 then
    t.sub = {}
    t.sub[1], p = read_type(s, p)
    t.sub[2], p = read_type(s, p)
  elseif id == 0x30 then
    t.keyspace, p = rd_string(s, p)
    t.udt, p = rd_string(s, p)
    local n
    n, p = rd_u16(s, p)
    t.fields = {}
    for i = 1, n do
      local name
      name, p = rd_string(s, p)
      local ft
      ft, p = read_type(s, p)
      t.fields[i] = { name = name, type = ft }
    end
  elseif id == 0x31 then
    local n
    n, p = rd_u16(s, p)
    t.sub = {}
    for i = 1, n do
      t.sub[i], p = read_type(s, p)
    end
  end
  return t, p
end
M.read_type = read_type

local function type_name(t)
  local n = TYPE_NAMES[t.id]
    or (t.custom and ("custom " .. t.custom))
    or ("0x" .. ("%04x"):format(t.id))
  if t.sub then
    local subs = {}
    for i, st in ipairs(t.sub) do
      subs[i] = type_name(st)
    end
    n = n .. "<" .. table.concat(subs, ", ") .. ">"
  elseif t.udt then
    n = t.keyspace .. "." .. t.udt
  end
  return n
end
M.type_name = type_name

local decode

local function same(b)
  return b
end

---decimal: an int scale, then the unscaled value as a varint.
local function decimal(b)
  local scale = rd_i32(b, 1)
  local digits = M.varint(b:sub(5))
  local neg = digits:sub(1, 1) == "-"
  digits = digits:gsub("^%-", "")
  if scale > 0 then
    digits = string.rep("0", math.max(0, scale - #digits + 1)) .. digits
    digits = digits:sub(1, #digits - scale) .. "." .. digits:sub(#digits - scale + 1)
  elseif scale < 0 then
    digits = digits .. string.rep("0", -scale)
  end
  return (neg and "-" or "") .. digits
end

---date: days since the epoch, centered on 2^31.
local function date(b)
  local days = 0
  for i = 1, 4 do
    days = days * 256 + b:byte(i)
  end
  days = days - 2 ^ 31
  return require("dbdash.db.bson").ms_to_iso(days * 86400000):sub(1, 10)
end

---time: nanoseconds since midnight.
local function time(b)
  local ns = tonumber(be_int(b)) or 0
  local secs = math.floor(ns / 1e9)
  local frac = ns - secs * 1e9
  return ("%02d:%02d:%02d.%09d"):format(
    math.floor(secs / 3600),
    math.floor(secs % 3600 / 60),
    secs % 60,
    frac
  )
end

---A list or set: its elements.
local function list(t, b)
  local n, p = rd_i32(b, 1)
  local out = {}
  for i = 1, n do
    local e
    e, p = rd_bytes(b, p)
    out[i] = e == nil and NULL or decode(t.sub[1], e)
  end
  return out
end

---A map: keys as text (non-text keys written as Python would).
local function map_of(t, b)
  local n, p = rd_i32(b, 1)
  local out = map.new()
  for _ = 1, n do
    local kb, vb
    kb, p = rd_bytes(b, p)
    vb, p = rd_bytes(b, p)
    local k = kb and decode(t.sub[1], kb) or "null"
    if type(k) ~= "string" then
      k = require("dbdash.util.pystr").str(k)
    end
    map.set(out, k, vb == nil and NULL or decode(t.sub[2], vb))
  end
  return out
end

---A user-defined type: its fields by name (later fields may be missing).
local function udt(t, b)
  local out, p = map.new(), 1
  for _, f in ipairs(t.fields) do
    if p > #b then
      break
    end
    local fb
    fb, p = rd_bytes(b, p)
    map.set(out, f.name, fb == nil and NULL or decode(f.type, fb))
  end
  return out
end

local function tuple(t, b)
  local out, p = {}, 1
  for i, st in ipairs(t.sub) do
    local eb
    eb, p = rd_bytes(b, p)
    out[i] = eb == nil and NULL or decode(st, eb)
  end
  return out
end

-- Decoders by type name: fun(b) for simple types, fun(t, b) (COMPOSITE) for the others.
local DECODE = {
  ascii = same,
  varchar = same,
  blob = same,
  bigint = be_int,
  counter = be_int,
  int = be_int,
  smallint = be_int,
  tinyint = be_int,
  varint = function(b)
    return resultset.integer(M.varint(b))
  end,
  boolean = function(b)
    return b:byte(1) ~= 0
  end,
  double = be_double,
  float = be_float,
  decimal = decimal,
  timestamp = function(b)
    return require("dbdash.db.bson").ms_to_iso(tonumber(be_int(b)) or 0)
  end,
  date = date,
  time = time,
  uuid = uuid,
  timeuuid = uuid,
  inet = inet,
  duration = function(b)
    local mo, d, ns, p
    mo, p = rd_vint(b, 1)
    d, p = rd_vint(b, p)
    ns = rd_vint(b, p)
    return ("%dmo%dd%dns"):format(zigzag(mo), zigzag(d), zigzag(ns))
  end,
}
local COMPOSITE = { list = list, set = list, map = map_of, udt = udt, tuple = tuple }

---Decode a value of type t from bytes b (b is never nil here); custom and unknown types
---give the raw bytes as text.
function decode(t, b)
  local name = TYPE_NAMES[t.id]
  local composite = COMPOSITE[name]
  if composite then
    return composite(t, b)
  end
  local f = DECODE[name]
  if f then
    return f(b)
  end
  return b
end
M.decode = decode

-- Value encoding (bound values: the inverse of decoding) --------------------------------

local function bytes_of(b)
  return b == nil and i32(-1) or (i32(#b) .. b)
end

---A decimal digit string (or a number) -> its magnitude as big-endian bytes and its sign.
local function magnitude(v)
  local s = type(v) == "number" and ("%.0f"):format(v) or tostring(v)
  local neg = s:sub(1, 1) == "-"
  local digits = s:gsub("^[-+]", "")
  if not digits:match("^%d+$") then
    error(("%q is not an integer"):format(s), 0)
  end
  local dec = { digits:byte(1, -1) }
  for i, c in ipairs(dec) do
    dec[i] = c - 48
  end
  local out = {}
  repeat
    local rem, q, nonzero = 0, {}, false
    for i = 1, #dec do
      local cur = rem * 10 + dec[i]
      q[i] = math.floor(cur / 256)
      rem = cur % 256
      nonzero = nonzero or q[i] ~= 0
    end
    table.insert(out, 1, rem)
    dec = q
  until not nonzero
  return out, neg
end

---Two's complement big-endian bytes of an integer: `size` bytes, or the fewest (varint).
function M.int_bytes(v, size)
  local mag, neg = magnitude(v)
  if neg then -- two's complement of the magnitude
    local carry = 1
    for i = #mag, 1, -1 do
      local x = (255 - mag[i]) + carry
      mag[i] = x % 256
      carry = math.floor(x / 256)
    end
  end
  local pad = neg and 255 or 0
  if size then
    if #mag > size then
      local keep = true
      for i = 1, #mag - size do
        keep = keep and mag[i] == pad
      end
      if not keep or (mag[#mag - size + 1] >= 128) ~= neg then
        error(("%s does not fit in %d bytes"):format(tostring(v), size), 0)
      end
      mag = { unpack(mag, #mag - size + 1) }
    end
    while #mag < size do
      table.insert(mag, 1, pad)
    end
    if (mag[1] >= 128) ~= neg and not (v == 0 or v == "0") then
      error(("%s does not fit in %d bytes"):format(tostring(v), size), 0)
    end
  else
    if (mag[1] >= 128) ~= neg then
      table.insert(mag, 1, pad)
    end
    while #mag > 1 and mag[1] == pad and (mag[2] >= 128) == neg do
      table.remove(mag, 1)
    end
  end
  return string.char(unpack(mag))
end

local function be_number(ctype, size, v)
  local buf = ffi.new(ctype .. "[1]", tonumber(v))
  return ffi.string(buf, size):reverse()
end

local function hex_bytes(h)
  return (h:gsub("%x%x", function(x)
    return string.char(tonumber(x, 16))
  end))
end

local function inet_bytes(s)
  local a, b, c, d = s:match("^(%d+)%.(%d+)%.(%d+)%.(%d+)$")
  if a then
    return string.char(
      tonumber(a) --[[@as integer]],
      tonumber(b) --[[@as integer]],
      tonumber(c) --[[@as integer]],
      tonumber(d) --[[@as integer]]
    )
  end
  local head, tail = s:match("^(.-)::(.*)$")
  local function groups(x)
    local out = {}
    for g in x:gmatch("[^:]+") do
      out[#out + 1] = tonumber(g, 16)
    end
    return out
  end
  local hs, ts = groups(head or s), head and groups(tail) or {}
  local all = vim.list_extend(vim.list_extend({}, hs), vim.fn["repeat"]({ 0 }, 8 - #hs - #ts))
  vim.list_extend(all, ts)
  if #all ~= 8 then
    error(("%q is not an IP address"):format(s), 0)
  end
  local out = {}
  for i, g in ipairs(all) do
    out[i] = string.char(math.floor(g / 256), g % 256)
  end
  return table.concat(out)
end

local encode

---Text of a value bound to a text column.
local function text(v)
  local kind, x = require("dbdash.db.params").kind(v)
  if kind == "boolean" then
    return x and "true" or "false"
  elseif kind == "number" then
    return ("%.17g"):format(x)
  end
  return x
end

local ENCODE = {
  ascii = text,
  varchar = text,
  blob = text,
  bigint = function(v)
    return M.int_bytes(v, 8)
  end,
  counter = function(v)
    return M.int_bytes(v, 8)
  end,
  int = function(v)
    return M.int_bytes(v, 4)
  end,
  smallint = function(v)
    return M.int_bytes(v, 2)
  end,
  tinyint = function(v)
    return M.int_bytes(v, 1)
  end,
  varint = function(v)
    return M.int_bytes(v)
  end,
  boolean = function(v)
    if type(v) ~= "boolean" then
      error(("%s is not a boolean"):format(vim.inspect(v)), 0)
    end
    return string.char(v and 1 or 0)
  end,
  double = function(v)
    return be_number("double", 8, v)
  end,
  float = function(v)
    return be_number("float", 4, v)
  end,
  decimal = function(v)
    local s = type(v) == "number" and ("%.17g"):format(v) or tostring(v)
    local int, frac = s:match("^([-+]?%d*)%.?(%d*)$")
    if not int then
      error(("%q is not a decimal"):format(s), 0)
    end
    local unscaled = int .. frac
    return i32(#frac) .. M.int_bytes(unscaled == "-" and "0" or unscaled)
  end,
  timestamp = function(v)
    local ms = v
    if type(v) == "string" then
      local e
      ms, e = require("dbdash.util.time").iso_to_ms(v)
      if not ms then
        error(e, 0)
      end
    end
    return M.int_bytes(ms, 8)
  end,
  date = function(v)
    local ms, e = require("dbdash.util.time").iso_to_ms(tostring(v))
    if not ms then
      error(e, 0)
    end
    return i32(math.floor(ms / 86400000) + 2 ^ 31)
  end,
  time = function(v)
    local h, m, sec, frac = tostring(v):match("^(%d+):(%d+):(%d+)%.?(%d*)$")
    if not h then
      error(("%q is not a time"):format(tostring(v)), 0)
    end
    local ns = ffi.new("int64_t", (tonumber(h) * 3600 + tonumber(m) * 60 + tonumber(sec)))
        * 1000000000
      + (tonumber((frac .. "000000000"):sub(1, 9)))
    return M.int_bytes((tostring(ns):gsub("LL$", "")), 8)
  end,
  uuid = function(v)
    local h = tostring(v):gsub("-", "")
    if not h:match("^%x+$") or #h ~= 32 then
      error(("%q is not a UUID"):format(tostring(v)), 0)
    end
    return hex_bytes(h)
  end,
  inet = function(v)
    return inet_bytes(tostring(v))
  end,
}
ENCODE.timeuuid = ENCODE.uuid

local function is_null(v)
  return v == nil or v == NULL
end

local ENCODE_COMPOSITE = {
  list = function(t, v)
    local out = { i32(#v) }
    for i, e in ipairs(v) do
      out[i + 1] = bytes_of(encode(t.sub[1], e))
    end
    return table.concat(out)
  end,
  map = function(t, v)
    local keys = map.is_map(v) and map.keys(v) or vim.tbl_keys(v)
    local out = { i32(#keys) }
    for _, k in ipairs(keys) do
      local kt = TYPE_NAMES[t.sub[1].id]
      local key = (type(k) == "string" and LOGICAL[kt] == "integer" and k)
        or (type(k) == "string" and LOGICAL[kt] == "number" and tonumber(k))
        or k
      out[#out + 1] = bytes_of(encode(t.sub[1], key)) .. bytes_of(encode(t.sub[2], v[k]))
    end
    return table.concat(out)
  end,
  udt = function(t, v)
    local out = {}
    for i, f in ipairs(t.fields) do
      out[i] = bytes_of(encode(f.type, v[f.name]))
    end
    return table.concat(out)
  end,
  tuple = function(t, v)
    local out = {}
    for i, st in ipairs(t.sub) do
      out[i] = bytes_of(encode(st, v[i]))
    end
    return table.concat(out)
  end,
}
ENCODE_COMPOSITE.set = ENCODE_COMPOSITE.list

---Encode a value for a bind marker of type t: its bytes, nil for NULL.
---@param t dbdash.cql.Type
---@param v any
---@return string?
function encode(t, v)
  if is_null(v) then
    return nil
  end
  local name = TYPE_NAMES[t.id]
  local composite = ENCODE_COMPOSITE[name]
  if composite then
    if type(v) ~= "table" then
      error(("%s is not a %s"):format(vim.inspect(v), name), 0)
    end
    return composite(t, v)
  end
  local f = ENCODE[name]
  if not f then
    error(("cannot bind a value of type %s"):format(type_name(t)), 0)
  end
  return f(v)
end
M.encode = encode

-- Connection ------------------------------------------------------------------------------

local Conn = {}
Conn.__index = Conn

function Conn:send(opcode, body)
  self.stream = (self.stream + 1) % 32768
  self.sock:write(
    string.char(0x04, 0, math.floor(self.stream / 256), self.stream % 256, opcode)
      .. i32(#body)
      .. body
  )
end

---Read one response frame: opcode, body.
function Conn:recv()
  local h = self.sock:read_exact(9)
  local flags = h:byte(2)
  local opcode = h:byte(5)
  local len = rd_i32(h, 6)
  local body = len > 0 and self.sock:read_exact(len) or ""
  if bit.band(flags, 0x01) ~= 0 then
    dberr.raise("decode", "compressed frames are not supported")
  end
  local p = 1
  if bit.band(flags, 0x02) ~= 0 then -- tracing id
    p = p + 16
  end
  if bit.band(flags, 0x08) ~= 0 then -- warnings: [string list]
    local n
    n, p = rd_u16(body, p)
    self.warnings = {}
    for i = 1, n do
      self.warnings[i], p = rd_string(body, p)
    end
  end
  if bit.band(flags, 0x04) ~= 0 then -- custom payload: [bytes map]
    local n
    n, p = rd_u16(body, p)
    for _ = 1, n do
      local _
      _, p = rd_string(body, p)
      _, p = rd_bytes(body, p)
    end
  end
  return opcode, body:sub(p)
end

local function raise_error(body, phase)
  local code = rd_i32(body, 1)
  local msg = rd_string(body, 5)
  if code == 0x0100 then
    phase = "auth"
  elseif code == 0x1001 or code == 0x1100 or code == 0x1200 then
    phase = "timeout"
  end
  dberr.raise(phase, msg, { code = ("0x%04x"):format(code % 65536) })
end

function M.parse_url(info)
  info.host = info.host or "localhost"
  info.port = info.port or 9042
  local c = (info.params.consistency or "ONE"):upper()
  if not CONSISTENCY[c] then
    dberr.raise("config", "unknown consistency level " .. c)
  end
  info.consistency = CONSISTENCY[c]
  return info
end

function M.connect(info)
  local sock = socket.connect(
    info.host,
    info.port,
    { connect_timeout = info.connect_timeout, timeout = info.timeout }
  )
  local c = setmetatable({ sock = sock, stream = 0, consistency = info.consistency or 1 }, Conn)
  local ok, err = pcall(function()
    if info.tls ~= "disable" then
      require("dbdash.net.tls").from_info(sock, info)
    end
    c:send(OP.STARTUP, string_map({ CQL_VERSION = "3.0.0" }))
    local op, body = c:recv()
    if op == OP.AUTHENTICATE then
      if not info.user then
        dberr.raise("auth", "the server requires authentication (" .. rd_string(body, 1) .. ")")
      end
      local token = "\0" .. info.user .. "\0" .. (info.password or "")
      c:send(OP.AUTH_RESPONSE, i32(#token) .. token)
      op, body = c:recv()
      if op == OP.AUTH_CHALLENGE then
        dberr.raise("auth", "unsupported authentication challenge")
      end
      if op == OP.ERROR then
        raise_error(body, "auth")
      elseif op ~= OP.AUTH_SUCCESS then
        dberr.raise("auth", "unexpected response to authentication")
      end
    elseif op == OP.ERROR then
      raise_error(body, "connect")
    elseif op ~= OP.READY then
      dberr.raise("connect", "unexpected response to STARTUP")
    end
    if info.database then
      c:query({ cql = 'USE "' .. info.database:gsub('"', '""') .. '"' }, 1, nil)
    end
  end)
  if not ok then
    sock:close()
    error(err, 0)
  end
  return c
end

---Column specs (a metadata's): name and type each; global keyspace and table first when
---`global`.
local function col_specs(body, p, n, global)
  local cols = {}
  if global then
    local _
    _, p = rd_string(body, p)
    _, p = rd_string(body, p)
  end
  for i = 1, n do
    if not global then
      local _
      _, p = rd_string(body, p)
      _, p = rd_string(body, p)
    end
    local name, t
    name, p = rd_string(body, p)
    t, p = read_type(body, p)
    cols[i] = { name = name, t = t }
  end
  return cols, p
end

local function result(self)
  local op, body = self:recv()
  if op == OP.ERROR then
    raise_error(body, "query")
  elseif op ~= OP.RESULT then
    dberr.raise("decode", "unexpected response opcode " .. op)
  end
  return body
end

---The query parameters of a QUERY or an EXECUTE: consistency, values, page size, paging
---state.
local function query_params(self, values, page_size, paging_state)
  local flags = 0x04
  local extra = ""
  if values then
    flags = flags + 0x01
    extra = u16(#values)
    for i = 1, #values do
      extra = extra .. bytes_of(values[i] or nil)
    end
  end
  extra = extra .. i32(page_size)
  if paging_state then
    flags = flags + 0x08
    extra = extra .. i32(#paging_state) .. paging_state
  end
  return u16(self.consistency) .. string.char(flags) .. extra
end

---PREPARE a statement (kept for the connection): its id and the types of its markers.
---@return string id, dbdash.cql.Type[] types
function Conn:prepare(cql)
  self.prepared = self.prepared or {}
  local hit = self.prepared[cql]
  if hit then
    return hit.id, hit.types
  end
  self:send(OP.PREPARE, i32(#cql) .. cql)
  local body = result(self)
  local kind, p = rd_i32(body, 1)
  if kind ~= 4 then
    dberr.raise("decode", "PREPARE gave a result of kind " .. kind)
  end
  local n, id, flags, ncols, npk
  n, p = rd_u16(body, p)
  id, p = body:sub(p, p + n - 1), p + n
  flags, p = rd_i32(body, p)
  ncols, p = rd_i32(body, p)
  npk, p = rd_i32(body, p)
  p = p + 2 * npk
  local cols = col_specs(body, p, ncols, bit.band(flags, 0x0001) ~= 0)
  local types = {}
  for i, c in ipairs(cols) do
    types[i] = c.t
  end
  self.prepared[cql] = { id = id, types = types }
  return id, types
end

---Run one page of a statement: a QUERY, or an EXECUTE of a prepared one (stmt.id, its
---encoded values). Returns kind and parsed result.
---@param stmt { cql: string?, id: string?, values: (string|false)[]? }
---@return integer kind, table? result (rows: kind 2)
function Conn:query(stmt, page_size, paging_state)
  local qp = query_params(self, stmt.values, page_size, paging_state)
  if stmt.id then
    self:send(OP.EXECUTE, u16(#stmt.id) .. stmt.id .. qp)
  else
    self:send(OP.QUERY, i32(#stmt.cql) .. stmt.cql .. qp)
  end
  local body = result(self)
  local kind, p = rd_i32(body, 1)
  if kind ~= 2 then
    return kind
  end
  -- Rows metadata.
  local mflags, ncols
  mflags, p = rd_i32(body, p)
  ncols, p = rd_i32(body, p)
  local state
  if bit.band(mflags, 0x0002) ~= 0 then
    state, p = rd_bytes(body, p)
  end
  local cols = {}
  if bit.band(mflags, 0x0004) == 0 then
    cols, p = col_specs(body, p, ncols, bit.band(mflags, 0x0001) ~= 0)
  end
  local nrows
  nrows, p = rd_i32(body, p)
  local rows = {}
  for r = 1, nrows do
    local row = {}
    for i = 1, ncols do
      local b
      b, p = rd_bytes(body, p)
      row[i] = b == nil and NULL or decode(cols[i].t, b)
    end
    rows[r] = row
  end
  return kind, { cols = cols, rows = rows, paging_state = state }
end

function Conn:execute(query, opts)
  local max = opts.max_rows or 10000
  local cql = vim.trim(query):gsub(";%s*$", "")
  local page = math.min(max + 1, 5000)
  local stmt = { cql = cql }
  local params = require("dbdash.db.params")
  local n = params.count(opts.params)
  if n > 0 then
    local id, types = self:prepare(cql)
    if #types ~= n then
      dberr.raise("query", ("the statement has %d bind markers, %d values given"):format(#types, n))
    end
    local values = {}
    for i, t in ipairs(types) do
      local ok, b = pcall(encode, t, opts.params[i])
      if not ok then
        dberr.raise("query", ("value %d (%s): %s"):format(i, type_name(t), b))
      end
      values[i] = b or false
    end
    stmt = { id = id, values = values }
  end
  local kind, res = self:query(stmt, page, nil)
  if kind ~= 2 then
    return resultset.new({}, {})
  end
  ---@cast res -nil (rows: kind 2)
  local cols, rows = res.cols, res.rows
  while res.paging_state and #rows <= max do
    res = select(2, self:query(stmt, page, res.paging_state))
    vim.list_extend(rows, res.rows)
  end
  local truncated = #rows > max or res.paging_state ~= nil
  while #rows > max do
    rows[#rows] = nil
  end
  local columns = {}
  for i, c in ipairs(cols) do
    local tn = TYPE_NAMES[c.t.id] or "custom"
    columns[i] = { name = c.name, type = LOGICAL[tn] or "unknown", db_type = type_name(c.t) }
  end
  -- a lightweight transaction (IF): [applied] says whether it wrote its row
  local affected
  if columns[1] and columns[1].name == "[applied]" and rows[1] then
    affected = rows[1][1] == true and 1 or 0
  end
  return resultset.new(
    columns,
    rows,
    { truncated = truncated, warnings = self.warnings, affected = affected }
  )
end

function Conn:close()
  self.sock:close()
end

---A write's CQL (db/write.lua): lightweight transactions, so that, as in SQL, an insert does
---not overwrite a row and an update or a delete finds its row as it was read: INSERT ... IF
---NOT EXISTS, UPDATE / DELETE ... WHERE <key> IF <original> (IF EXISTS without one).
M.write = {
  statement = function(op)
    local q = M.dialect.quote_ident
    local params = {}
    local function param(v)
      params[#params + 1] = v == nil and NULL or v
      return "?"
    end
    local function cols(t)
      local out = map.is_map(t) and map.keys(t) or vim.tbl_keys(t)
      if not map.is_map(t) then
        table.sort(out)
      end
      return out
    end
    local t = q(op.table)
    if op.op == "insert" then
      local names, marks = {}, {}
      for i, c in ipairs(cols(op.row)) do
        names[i], marks[i] = q(c), param(op.row[c])
      end
      return ("INSERT INTO %s (%s) VALUES (%s) IF NOT EXISTS"):format(
        t,
        table.concat(names, ", "),
        table.concat(marks, ", ")
      ),
        params
    end
    local head = "DELETE FROM " .. t
    if op.op == "update" then
      local sets = {}
      for i, c in ipairs(cols(op.values)) do
        sets[i] = q(c) .. " = " .. param(op.values[c])
      end
      head = ("UPDATE %s SET %s"):format(t, table.concat(sets, ", "))
    end
    local where = {}
    for i, c in ipairs(cols(op.key)) do
      where[i] = q(c) .. " = " .. param(op.key[c])
    end
    local conds = {}
    for _, c in ipairs(cols(op.original or {})) do
      if op.key[c] == nil then -- (a key column cannot have a condition)
        conds[#conds + 1] = q(c) .. " = " .. param(op.original[c])
      end
    end
    return ("%s WHERE %s IF %s"):format(
      head,
      table.concat(where, " AND "),
      #conds > 0 and table.concat(conds, " AND ") or "EXISTS"
    ),
      params
  end,
}

-- database.options: none (dbdash.db.options)
M.options = {}

return M
