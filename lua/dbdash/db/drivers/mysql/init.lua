-- MySQL / MariaDB driver (:help dbdash-databases): handshake v10, mysql_native_password and
-- caching_sha2_password (fast path, and full authentication with the server's RSA key on
-- plain-text connections), COM_QUERY text protocol with multiple result sets; with
-- parameters prepared statements (COM_STMT_PREPARE / EXECUTE, binary rows).
local bit = require("bit")
local dberr = require("dbdash.util.error")
local resultset = require("dbdash.db.resultset")
local socket = require("dbdash.net.socket")
local util = require("dbdash.crypto.util")

local M = {
  name = "mysql",
  schemes = { "mysql", "mariadb" },
  -- backslash escapes as well as doubled quotes (sql_mode without NO_BACKSLASH_ESCAPES)
  dialect = require("dbdash.db.dialect").make("mysql", {
    quote_string = function(s)
      local esc = {
        ["\\"] = "\\\\",
        ["'"] = "''",
        ["\0"] = "\\0",
        ["\n"] = "\\n",
        ["\r"] = "\\r",
        ["\26"] = "\\Z",
      }
      return "'" .. s:gsub("[\\'%z\n\r\26]", esc) .. "'"
    end,
    quote_ident = function(s)
      local parts = require("dbdash.db.dialect").ident_parts(s)
      for i, p in ipairs(parts) do
        parts[i] = "`" .. p .. "`"
      end
      return table.concat(parts, ".")
    end,
  }),
  capabilities = {
    tls = true,
    sql = true,
    query_language = "sql",
    write = true,
    transactions = true,
    returning = false,
  },
  write = {
    placeholder = function()
      return "?"
    end,
    begin = "START TRANSACTION",
  },
}

local NULL = vim.NIL

-- Capability flags.
local CLIENT = {
  SSL = 0x800,
  LONG_PASSWORD = 0x1,
  FOUND_ROWS = 0x2,
  LONG_FLAG = 0x4,
  CONNECT_WITH_DB = 0x8,
  PROTOCOL_41 = 0x200,
  TRANSACTIONS = 0x2000,
  SECURE_CONNECTION = 0x8000,
  MULTI_STATEMENTS = 0x10000,
  MULTI_RESULTS = 0x20000,
  PLUGIN_AUTH = 0x80000,
  PLUGIN_AUTH_LENENC = 0x200000,
}
local SERVER_MORE_RESULTS_EXISTS = 0x0008

-- Little-endian helpers ---------------------------------------------------------------------

local function le(n, bytes)
  local out = {}
  for i = 1, bytes do
    out[i] = string.char(n % 256)
    n = math.floor(n / 256)
  end
  return table.concat(out)
end

local function read_le(s, pos, bytes)
  local n = 0
  for i = bytes - 1, 0, -1 do
    n = n * 256 + s:byte(pos + i)
  end
  return n, pos + bytes
end

---Length-encoded integer. Returns nil for the NULL marker (0xFB).
local function read_lenenc(s, pos)
  local b = s:byte(pos)
  if b < 0xfb then
    return b, pos + 1
  elseif b == 0xfb then
    return nil, pos + 1
  elseif b == 0xfc then
    return read_le(s, pos + 1, 2), pos + 3
  elseif b == 0xfd then
    return read_le(s, pos + 1, 3), pos + 4
  end
  return read_le(s, pos + 1, 8), pos + 9
end

local function read_lenenc_str(s, pos)
  local n
  n, pos = read_lenenc(s, pos)
  if n == nil then
    return nil, pos
  end
  return s:sub(pos, pos + n - 1), pos + n
end

local function lenenc(n)
  if n < 251 then
    return string.char(n)
  elseif n < 65536 then
    return "\252" .. le(n, 2)
  elseif n < 16777216 then
    return "\253" .. le(n, 3)
  end
  return "\254" .. le(n, 8)
end

local function cstr(s, pos)
  local z = s:find("\0", pos, true) or (#s + 1)
  return s:sub(pos, z - 1), z + 1
end

-- Auth scrambles ----------------------------------------------------------------------------

---mysql_native_password: SHA1(pw) XOR SHA1(nonce .. SHA1(SHA1(pw))).
function M.native_scramble(password, nonce)
  if password == "" then
    return ""
  end
  local sha1 = require("dbdash.crypto.sha1")
  local h1 = sha1.digest(password)
  return util.xor(h1, sha1.digest(nonce .. sha1.digest(h1)))
end

---caching_sha2_password: SHA256(pw) XOR SHA256(SHA256(SHA256(pw)) .. nonce).
function M.sha2_scramble(password, nonce)
  if password == "" then
    return ""
  end
  local sha256 = require("dbdash.crypto.sha256")
  local h1 = sha256.digest(password)
  return util.xor(h1, sha256.digest(sha256.digest(h1) .. nonce))
end

local function scramble(plugin, password, nonce)
  if plugin == "mysql_native_password" then
    return M.native_scramble(password, nonce)
  elseif plugin == "caching_sha2_password" then
    return M.sha2_scramble(password, nonce)
  elseif plugin == "mysql_clear_password" then
    return password .. "\0"
  end
  dberr.raise("auth", "unsupported authentication plugin " .. tostring(plugin))
end

-- Type mapping ----------------------------------------------------------------------------

local TYPES = {
  [0x01] = "integer",
  [0x02] = "integer",
  [0x03] = "integer",
  [0x08] = "integer",
  [0x09] = "integer",
  [0x0d] = "integer",
  [0x04] = "number",
  [0x05] = "number",
  [0x00] = "decimal",
  [0xf6] = "decimal",
  [0x0a] = "date",
  [0x0e] = "date",
  [0x0b] = "time",
  [0x07] = "datetime",
  [0x0c] = "datetime",
  [0x11] = "datetime",
  [0x12] = "datetime",
  [0xf5] = "json",
  [0x10] = "bytes",
  [0xff] = "bytes",
  [0x06] = "null",
}
local TYPE_NAMES = {
  [0x00] = "DECIMAL",
  [0x01] = "TINYINT",
  [0x02] = "SMALLINT",
  [0x03] = "INT",
  [0x04] = "FLOAT",
  [0x05] = "DOUBLE",
  [0x06] = "NULL",
  [0x07] = "TIMESTAMP",
  [0x08] = "BIGINT",
  [0x09] = "MEDIUMINT",
  [0x0a] = "DATE",
  [0x0b] = "TIME",
  [0x0c] = "DATETIME",
  [0x0d] = "YEAR",
  [0x0f] = "VARCHAR",
  [0x10] = "BIT",
  [0xf5] = "JSON",
  [0xf6] = "DECIMAL",
  [0xf7] = "ENUM",
  [0xf8] = "SET",
  [0xf9] = "TINYBLOB",
  [0xfa] = "MEDIUMBLOB",
  [0xfb] = "LONGBLOB",
  [0xfc] = "BLOB",
  [0xfd] = "VARCHAR",
  [0xfe] = "CHAR",
  [0xff] = "GEOMETRY",
}
local FLAG_UNSIGNED, FLAG_BINARY = 0x20, 0x80
local BINARY_CHARSET = 63

---Logical type from column type, flags and charset.
function M.logical(t, flags, charset)
  local lt = TYPES[t]
  if lt then
    return lt
  end
  if charset == BINARY_CHARSET and bit.band(flags, FLAG_BINARY) ~= 0 then
    return "bytes"
  end
  return "string"
end

local function decode_value(raw, col)
  local t = col.type
  if t == "integer" then
    return resultset.integer(raw)
  elseif t == "number" then
    return tonumber(raw) or raw
  elseif t == "json" then
    return require("dbdash.util.json").decode(raw)
  end
  return raw
end

-- Packets ---------------------------------------------------------------------------------

local Conn = {}
Conn.__index = Conn
M.Conn = Conn -- (protocol tests)

---Read one logical packet (joining 16 MB continuation packets).
function Conn:read_packet()
  local parts = {}
  while true do
    local head = self.sock:read_exact(4)
    local len = read_le(head, 1, 3)
    self.seq = (head:byte(4) + 1) % 256
    parts[#parts + 1] = len > 0 and self.sock:read_exact(len) or ""
    if len < 0xffffff then
      return table.concat(parts)
    end
  end
end

function Conn:write_packet(payload)
  local out = {}
  repeat
    local chunk = payload:sub(1, 0xffffff)
    payload = payload:sub(0xffffff + 1)
    out[#out + 1] = le(#chunk, 3) .. string.char(self.seq) .. chunk
    self.seq = (self.seq + 1) % 256
  until #chunk < 0xffffff
  self.sock:write(table.concat(out))
end

---Parse an ERR packet and raise it.
local function raise_err(p, phase)
  local code = read_le(p, 2, 2)
  local state, msg = nil, p:sub(4)
  if p:sub(4, 4) == "#" then
    state, msg = p:sub(5, 9), p:sub(10)
  end
  if code == 1045 or code == 1044 or code == 1698 or code == 1251 then
    phase = "auth"
  end
  dberr.raise(phase, msg, { code = state and (tostring(code) .. " " .. state) or tostring(code) })
end
M.raise_err = raise_err

---OK packet: affected rows, last insert id, status flags, warnings.
local function parse_ok(p)
  local affected, pos = read_lenenc(p, 2)
  local _
  _, pos = read_lenenc(p, pos)
  local status = read_le(p, pos, 2)
  local warnings = read_le(p, pos + 2, 2)
  return { affected = affected, status = status, warnings = warnings }
end

-- Connection ------------------------------------------------------------------------------

function M.parse_url(info)
  info.host = info.host or "localhost"
  info.port = info.port or 3306
  info.user = info.user or vim.env.USER or "root"
  return info
end

function M.connect(info)
  local sock = socket.connect(
    info.host,
    info.port,
    { connect_timeout = info.connect_timeout, timeout = info.timeout }
  )
  local c = setmetatable({ sock = sock, seq = 0 }, Conn)
  local ok, err = pcall(c.handshake, c, info)
  if not ok then
    sock:close()
    error(err, 0)
  end
  return c
end

---Parse the server's initial handshake packet.
function M.parse_handshake(p)
  local proto = p:byte(1)
  if proto == 0xff then
    raise_err(p, "connect")
  end
  if proto ~= 10 then
    dberr.raise("connect", "unsupported MySQL protocol version " .. proto)
  end
  local hs = {}
  local pos
  hs.version, pos = cstr(p, 2)
  hs.thread_id, pos = read_le(p, pos, 4)
  local part1 = p:sub(pos, pos + 7)
  pos = pos + 9
  local cap_lo
  cap_lo, pos = read_le(p, pos, 2)
  hs.charset = p:byte(pos)
  pos = pos + 1
  hs.status, pos = read_le(p, pos, 2)
  local cap_hi
  cap_hi, pos = read_le(p, pos, 2)
  hs.capabilities = cap_lo + cap_hi * 65536
  local auth_len = p:byte(pos)
  pos = pos + 11
  local part2_len = math.max(13, auth_len - 8)
  local part2 = p:sub(pos, pos + part2_len - 1)
  pos = pos + part2_len
  hs.nonce = (part1 .. part2):gsub("%z$", "")
  hs.plugin = cstr(p, pos)
  if hs.plugin == "" then
    hs.plugin = "mysql_native_password"
  end
  return hs
end

function Conn:handshake(info)
  local hs = M.parse_handshake(self:read_packet())
  self.version = hs.version
  self.thread_id = hs.thread_id -- the connection id, for KILL QUERY (M.cancel)
  local password = info.password or ""
  local caps = bit.bor(
    CLIENT.LONG_PASSWORD,
    CLIENT.FOUND_ROWS,
    CLIENT.LONG_FLAG,
    CLIENT.PROTOCOL_41,
    CLIENT.TRANSACTIONS,
    CLIENT.SECURE_CONNECTION,
    CLIENT.MULTI_STATEMENTS,
    CLIENT.MULTI_RESULTS,
    CLIENT.PLUGIN_AUTH,
    CLIENT.PLUGIN_AUTH_LENENC
  )
  if info.database then
    caps = bit.bor(caps, CLIENT.CONNECT_WITH_DB)
  end
  caps = bit.band(caps, bit.bor(hs.capabilities, CLIENT.CONNECT_WITH_DB))
  local head = function(c)
    return le(c % 4294967296, 4)
      .. le(16777216, 4)
      .. string.char(255) -- utf8mb4_0900_ai_ci (servers without it fall back to the default)
      .. string.rep("\0", 23)
  end
  if info.tls ~= "disable" then
    if bit.band(hs.capabilities, CLIENT.SSL) == 0 then
      dberr.raise("tls", "the server does not support TLS connections")
    end
    caps = bit.bor(caps, CLIENT.SSL)
    self:write_packet(head(caps)) -- SSLRequest
    require("dbdash.net.tls").from_info(self.sock, info)
    self.tls = true
  end
  local plugin = hs.plugin
  local auth = scramble(plugin, password, hs.nonce)
  local body = head(caps)
    .. info.user
    .. "\0"
    .. lenenc(#auth)
    .. auth
    .. (info.database and (info.database .. "\0") or "")
    .. plugin
    .. "\0"
  self:write_packet(body)

  local nonce = hs.nonce
  while true do
    local p = self:read_packet()
    local h = p:byte(1)
    if h == 0x00 then
      return
    elseif h == 0xff then
      raise_err(p, "auth")
    elseif h == 0xfe then
      -- AuthSwitchRequest: plugin name and new nonce.
      local pos
      plugin, pos = cstr(p, 2)
      nonce = p:sub(pos):gsub("%z$", "")
      self:write_packet(scramble(plugin, password, nonce))
    elseif h == 0x01 then
      local data = p:sub(2)
      if plugin == "caching_sha2_password" and data == "\3" then
        -- fast authentication succeeded; OK follows
      elseif plugin == "caching_sha2_password" and data == "\4" and self.tls then
        -- Full authentication over TLS: the password is sent as is.
        self:write_packet(password .. "\0")
      elseif plugin == "caching_sha2_password" and data == "\4" then
        -- Full authentication. Without TLS the password must be RSA-encrypted with the
        -- server's public key (requested with 0x02).
        self:write_packet("\2")
        local kp = self:read_packet()
        if kp:byte(1) == 0xff then
          raise_err(kp, "auth")
        end
        local rsa = require("dbdash.crypto.rsa")
        local key = rsa.from_pem(kp:sub(2))
        local pw = password .. "\0"
        local mask = string.rep(nonce, math.ceil(#pw / #nonce)):sub(1, #pw)
        self:write_packet(rsa.oaep_encrypt(key, util.xor(pw, mask)))
      else
        dberr.raise("auth", "unexpected authentication data from the server")
      end
    else
      dberr.raise("decode", ("unexpected packet 0x%02x during authentication"):format(h))
    end
  end
end

---Read a column definition packet.
local function parse_column(p)
  local pos = 1
  local _, name
  for _ = 1, 4 do -- catalog, schema, table, org_table
    _, pos = read_lenenc_str(p, pos)
  end
  name, pos = read_lenenc_str(p, pos)
  _, pos = read_lenenc_str(p, pos) -- org_name
  pos = pos + 1 -- length of fixed fields (0x0c)
  local charset = read_le(p, pos, 2)
  local t = p:byte(pos + 6)
  local flags = read_le(p, pos + 7, 2)
  local tn = TYPE_NAMES[t] or ("type " .. t)
  if bit.band(flags, FLAG_UNSIGNED) ~= 0 then
    tn = tn .. " UNSIGNED"
  end
  return {
    name = name,
    type = M.logical(t, flags, charset),
    db_type = tn,
    wire = t, -- (binary rows: how the value is written)
    unsigned = bit.band(flags, FLAG_UNSIGNED) ~= 0,
  }
end
M.parse_column = parse_column

local function is_eof(p)
  return p:byte(1) == 0xfe and #p < 9
end

-- Binary values (prepared statements) ------------------------------------------------------

local ffi = require("ffi")
local NumType = ffi.typeof("union { uint8_t b[8]; int64_t i; uint64_t u; double d; float f; }")

---8 bytes seen as an integer, a double or a float.
---@return any
local function Num()
  return NumType()
end

---A 64-bit integer's decimal digits (cdata tostring has an LL / ULL suffix).
local function digits(n)
  return (tostring(n):gsub("U?LL$", ""))
end

---8 bytes (little-endian) of a whole number given as its digits.
local function int64_bytes(s)
  local neg = s:sub(1, 1) == "-"
  local v = ffi.new("int64_t", 0)
  for d in s:gmatch("%d") do
    v = v * 10 + tonumber(d)
  end
  local n = Num()
  n.i = neg and -v or v
  return ffi.string(n.b, 8)
end

---A parameter's type (2 bytes: the type, the unsigned flag) and value; nil value for NULL.
local function param(v)
  local kind, x = require("dbdash.db.params").kind(v)
  if kind == "null" then
    return "\6\0", nil
  elseif kind == "boolean" then
    return "\1\0", x and "\1" or "\0"
  elseif kind == "integer" then
    return "\8\0", int64_bytes(x)
  elseif kind == "number" then
    local n = Num()
    n.d = x
    return "\5\0", ffi.string(n.b, 8)
  end
  return "\253\0", lenenc(#x) .. x -- VAR_STRING (a string, JSON text)
end

---COM_STMT_EXECUTE of a prepared statement with its params.
function M.stmt_execute(stmt_id, params)
  local n = require("dbdash.db.params").count(params)
  local out = { "\23", le(stmt_id, 4), "\0", le(1, 4) }
  if n > 0 then
    local bitmap, types, values = {}, {}, {}
    for i = 1, math.floor((n + 7) / 8) do
      bitmap[i] = 0
    end
    for i = 1, n do
      local t, v = param(params[i])
      types[i] = t
      if v == nil then
        local byte = math.floor((i - 1) / 8) + 1
        bitmap[byte] = bitmap[byte] + 2 ^ ((i - 1) % 8)
      else
        values[#values + 1] = v
      end
    end
    for i, b in ipairs(bitmap) do
      bitmap[i] = string.char(b)
    end
    out[#out + 1] = table.concat(bitmap) .. "\1" .. table.concat(types) .. table.concat(values)
  end
  return table.concat(out)
end

local function two(n)
  return ("%02d"):format(n)
end

---A value of a binary row at `pos` as the text protocol has it; returns it and the next pos.
local function binary_value(r, pos, col)
  local t = col.wire
  local function int(size)
    local n = Num()
    n.u = 0
    for k = 0, size - 1 do
      n.b[k] = r:byte(pos + k)
    end
    local v
    if col.unsigned then
      v = n.u
    elseif size < 8 then -- sign-extend
      local x = tonumber(n.u)
      local half = 2 ^ (size * 8 - 1)
      v = x >= half and x - 2 * half or x
      return tostring(v), pos + size
    else
      v = n.i
    end
    return digits(v), pos + size
  end
  if t == 0x01 then
    return int(1)
  elseif t == 0x02 or t == 0x0d then
    return int(2)
  elseif t == 0x03 or t == 0x09 then
    return int(4)
  elseif t == 0x08 then
    return int(8)
  elseif t == 0x04 or t == 0x05 then
    local n, size = Num(), t == 0x04 and 4 or 8
    for k = 0, size - 1 do
      n.b[k] = r:byte(pos + k)
    end
    local v = size == 4 and n.f or n.d
    return ("%.17g"):format(v), pos + size
  elseif t == 0x0a or t == 0x07 or t == 0x0c or t == 0x0e or t == 0x11 or t == 0x12 then
    local len = r:byte(pos)
    local p = pos + 1
    local y, mo, d, h, mi, s, us = 0, 0, 0, 0, 0, 0, 0
    if len >= 4 then
      y, mo, d = read_le(r, p, 2), r:byte(p + 2), r:byte(p + 3)
    end
    if len >= 7 then
      h, mi, s = r:byte(p + 4), r:byte(p + 5), r:byte(p + 6)
    end
    if len >= 11 then
      us = read_le(r, p + 7, 4)
    end
    local out = ("%04d-%s-%s"):format(y, two(mo), two(d))
    if t ~= 0x0a and t ~= 0x0e then
      out = out .. (" %s:%s:%s"):format(two(h), two(mi), two(s))
      if us > 0 then
        out = out .. (".%06d"):format(us)
      end
    end
    return out, pos + 1 + len
  elseif t == 0x0b then
    local len = r:byte(pos)
    local p = pos + 1
    if len == 0 then
      return "00:00:00", pos + 1
    end
    local neg, days = r:byte(p) == 1, read_le(r, p + 1, 4)
    local h, mi, s = r:byte(p + 5), r:byte(p + 6), r:byte(p + 7)
    local out = ("%s%s:%s:%s"):format(neg and "-" or "", two(days * 24 + h), two(mi), two(s))
    if len >= 12 then
      local us = read_le(r, p + 8, 4)
      if us > 0 then
        out = out .. (".%06d"):format(us)
      end
    end
    return out, pos + 1 + len
  end
  return read_lenenc_str(r, pos) -- decimals, strings, blobs, JSON, bits, enums
end

---A binary result row (0x00, a NULL bitmap offset by 2 bits, the values).
function M.binary_row(r, cols)
  local n = #cols
  local nb = math.floor((n + 7 + 2) / 8)
  local pos = 2 + nb
  local row = {}
  for i = 1, n do
    local bitpos = i - 1 + 2
    local byte = r:byte(2 + math.floor(bitpos / 8))
    if bit.band(byte, bit.lshift(1, bitpos % 8)) ~= 0 then
      row[i] = NULL
    else
      local raw
      raw, pos = binary_value(r, pos, cols[i])
      row[i] = decode_value(raw, cols[i])
    end
  end
  return row
end

-- Queries ---------------------------------------------------------------------------------

---Read the response of a query (COM_QUERY, COM_STMT_EXECUTE): result sets (text or binary
---rows) and OK packets, until none follows.
function Conn:results(max, binary)
  local result, err, warnings = nil, nil, {}
  while true do
    local p = self:read_packet()
    local h = p:byte(1)
    local more
    if h == 0xff then
      -- An error ends the whole multi-statement batch.
      err = p
      break
    elseif h == 0x00 then
      local ok = parse_ok(p)
      if not result then
        result = { columns = {}, rows = {}, affected = ok.affected }
      end
      if ok.warnings > 0 then
        warnings[#warnings + 1] = ok.warnings .. " warning(s)"
      end
      more = bit.band(ok.status, SERVER_MORE_RESULTS_EXISTS) ~= 0
    elseif h == 0xfb then
      dberr.raise("query", "LOAD DATA LOCAL INFILE is not supported")
    else
      local ncols = read_lenenc(p, 1)
      local cols = {}
      for i = 1, ncols do
        cols[i] = parse_column(self:read_packet())
      end
      local eof = self:read_packet()
      if not is_eof(eof) then
        dberr.raise("decode", "expected EOF after column definitions")
      end
      local rs = { columns = cols, rows = {}, truncated = false }
      while true do
        local r = self:read_packet()
        if is_eof(r) then
          local status = read_le(r, 4, 2)
          more = bit.band(status, SERVER_MORE_RESULTS_EXISTS) ~= 0
          break
        elseif r:byte(1) == 0xff then
          err = r
          break
        end
        if #rs.rows >= max then
          rs.truncated = true
        elseif binary then
          rs.rows[#rs.rows + 1] = M.binary_row(r, cols)
        else
          local row, pos = {}, 1
          for i = 1, ncols do
            local v
            v, pos = read_lenenc_str(r, pos)
            row[i] = v == nil and NULL or decode_value(v, cols[i])
          end
          rs.rows[#rs.rows + 1] = row
        end
      end
      if err then
        break
      end
      result = rs -- the last statement with columns wins
    end
    if not more then
      break
    end
  end
  if err then
    raise_err(err, "query")
  end
  result = result or { columns = {}, rows = {} }
  for _, c in ipairs(result.columns) do
    c.wire, c.unsigned = nil, nil
  end
  return resultset.new(
    result.columns,
    result.rows,
    { truncated = result.truncated, affected = result.affected, warnings = warnings }
  )
end

---Prepare a statement: its id (the definitions of its parameters and columns are read and
---left: the rows carry their own).
function Conn:prepare(query)
  self.seq = 0
  self:write_packet("\22" .. query) -- COM_STMT_PREPARE
  local p = self:read_packet()
  if p:byte(1) == 0xff then
    raise_err(p, "query")
  end
  local id = read_le(p, 2, 4)
  local ncols, nparams = read_le(p, 6, 2), read_le(p, 8, 2)
  for _, n in ipairs({ nparams, ncols }) do
    if n > 0 then
      for _ = 1, n do
        self:read_packet()
      end
      self:read_packet() -- EOF
    end
  end
  return id, nparams
end

function Conn:execute(query, opts)
  local max = opts.max_rows or 10000
  local params = opts.params
  local n = require("dbdash.db.params").count(params)
  if n == 0 then
    self.seq = 0
    self:write_packet("\3" .. query)
    return self:results(max, false)
  end
  local id, nparams = self:prepare(query)
  local ok, rs = pcall(function()
    if nparams ~= n then
      dberr.raise("query", ("%d parameters given, the statement has %d"):format(n, nparams))
    end
    self.seq = 0
    self:write_packet(M.stmt_execute(id, params))
    return self:results(max, true)
  end)
  self.seq = 0
  self:write_packet("\25" .. le(id, 4)) -- COM_STMT_CLOSE (no reply)
  if not ok then
    error(rs, 0)
  end
  return rs
end

function Conn:close()
  -- (pcall: closing: COM_QUIT is a courtesy; the socket closes anyway)
  pcall(function()
    self.seq = 0
    self:write_packet("\1") -- COM_QUIT
  end)
  self.sock:close()
end

---Stop the query running on `conn`: KILL QUERY <its connection id> on a new connection
---(a user can always kill the queries of its own connections).
function M.cancel(conn, info)
  if not conn.thread_id then
    return
  end
  local killer = M.connect(info)
  -- (pcall: best effort: the query may have ended meanwhile)
  pcall(killer.execute, killer, ("KILL QUERY %d"):format(conn.thread_id), { max_rows = 1 })
  killer:close()
end

function Conn:server_version()
  return self.version
end

-- database.options: none (dbdash.db.options)
M.options = {}

return M
