-- Shared test helpers.
local M = {}

---Serialize render output as text + highlight markers, readable in diffs:
---  each output line is written as "│<text>", followed by "  ^ <s>-<e> <Group>" lines.
---@param out dbdash.render.Output
---@return string
function M.serialize(out)
  local by_row = {}
  for _, h in ipairs(out.hl) do
    by_row[h.row] = by_row[h.row] or {}
    table.insert(by_row[h.row], h)
  end
  local buf = {}
  for i, line in ipairs(out.lines) do
    buf[#buf + 1] = "│" .. line
    local hs = by_row[i - 1] or {}
    table.sort(hs, function(a, b)
      return a.col_s < b.col_s or (a.col_s == b.col_s and a.group < b.group)
    end)
    for _, h in ipairs(hs) do
      buf[#buf + 1] = ("  ^ %d-%d %s"):format(h.col_s, h.col_e, h.group)
    end
  end
  return table.concat(buf, "\n") .. "\n"
end

---Compare output with tests/golden/<name>.txt. UPDATE_GOLDEN=1 rewrites the file.
---On mismatch the actual output is saved next to it as .actual.
function M.golden(name, out)
  local path = "tests/golden/" .. name .. ".txt"
  local actual = M.serialize(out)
  if vim.env.UPDATE_GOLDEN == "1" or vim.fn.filereadable(path) == 0 then
    vim.fn.mkdir(vim.fs.dirname(path), "p")
    vim.fn.writefile(vim.split(actual, "\n", { plain = true }), path, "b")
    if vim.env.UPDATE_GOLDEN ~= "1" then
      error("golden file created, review and re-run: " .. path)
    end
    return
  end
  local expected = table.concat(vim.fn.readfile(path, "b"), "\n")
  if expected ~= actual then
    vim.fn.writefile(vim.split(actual, "\n", { plain = true }), path:gsub("%.txt$", ".actual"), "b")
    error(
      ("golden mismatch for %s (see %s, update with UPDATE_GOLDEN=1)"):format(
        path,
        path:gsub("%.txt$", ".actual")
      )
    )
  end
end

---True when integration tests should run (make it).
function M.it()
  return vim.env.DBDASH_IT == "1"
end

---Skip the current case unless integration tests are enabled.
function M.require_it()
  if not M.it() then
    MiniTest.skip("integration test (run with make it)")
  end
end

---Run a query through the DriverManager and wait for the result.
---@return { err: dbdash.Error?, rs: dbdash.db.ResultSet? }
function M.query(url, q, opts)
  local res
  require("dbdash.db").query(url, q, opts or {}, function(err, rs)
    res = { err = err, rs = rs }
  end)
  vim.wait(20000, function()
    return res ~= nil
  end, 5)
  assert(res, "query did not complete: " .. q)
  return res
end

---Like query() but fails the test on error.
function M.ok(url, q, opts)
  local r = M.query(url, q, opts)
  if r.err then
    error(tostring(r.err), 2)
  end
  return r.rs
end

---Write operations (db/write.lua) and wait: err, results.
---@return any err, any results
function M.write(url, ops, opts)
  local done, err, res = false, nil, nil
  require("dbdash.db.write").commit(url, ops, opts or {}, function(e, r)
    done, err, res = true, e, r
  end)
  vim.wait(20000, function()
    return done
  end, 5)
  assert(done, "the write did not finish")
  return err, res
end

---The integration check of a database's writes (make it): a table of its own, bound values
---(a quote, NULL), an update by its key and original values, a conflict rolling a whole
---commit back, returning when the driver has it. `ddl` creates `dbdash_w (id, name)`;
---`drop` removes it first.
function M.write_roundtrip(url, drop, ddl, select)
  local eq = MiniTest.expect.equality
  M.write(url, { { op = "exec", stmt = drop } })
  local err = M.write(url, { { op = "exec", stmt = ddl } })
  eq(err, nil)
  err = M.write(url, {
    { op = "insert", table = "dbdash_w", row = { id = 1, name = "it's" } },
    { op = "insert", table = "dbdash_w", row = { id = 2, name = vim.NIL } },
  })
  eq(err, nil)
  err = M.write(url, {
    {
      op = "update",
      table = "dbdash_w",
      key = { id = 1 },
      values = { name = "new" },
      original = { name = "it's" },
    },
  })
  eq(err, nil)
  err = M.write(url, {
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
  local rs = M.ok(url, select)
  eq(#rs.rows, 2) -- the delete was rolled back
  eq(tostring(rs.rows[1][2]), "new")
end

---Fake socket reading from a fixed byte string (protocol unit tests).
function M.fake_socket(bytes)
  local s = { buf = bytes, written = {} }
  function s:read_exact(n)
    assert(#self.buf >= n, "fake socket: out of data")
    local r = self.buf:sub(1, n)
    self.buf = self.buf:sub(n + 1)
    return r
  end
  function s:read_until(d)
    local i = assert(self.buf:find(d, 1, true), "fake socket: delimiter not found")
    local r = self.buf:sub(1, i + #d - 1)
    self.buf = self.buf:sub(i + #d)
    return r
  end
  function s:write(data)
    self.written[#self.written + 1] = data
  end
  return s
end

local function u16(n)
  return string.char(math.floor(n / 256), n % 256)
end
---Build a response for a query with SRV / TXT answers (names compressed to the question).
function M.dns_respond(query, records)
  local id = query:sub(1, 2)
  local qname_end = query:find("\0", 13, true)
  local question = query:sub(13, qname_end + 4)
  local qtype = query:byte(qname_end + 1) * 256 + query:byte(qname_end + 2)
  local answers = {}
  for _, r in ipairs(records) do
    if r.type == qtype then
      local rdata
      if r.type == 33 then
        local target = ""
        for label in r.target:gmatch("[^.]+") do
          target = target .. string.char(#label) .. label
        end
        rdata = u16(r.priority) .. u16(r.weight) .. u16(r.port) .. target .. "\0"
      else
        rdata = ""
        for _, part in ipairs(r.parts) do
          rdata = rdata .. string.char(#part) .. part
        end
      end
      answers[#answers + 1] = "\192\12"
        .. u16(r.type)
        .. u16(1)
        .. "\0\0\0\60"
        .. u16(#rdata)
        .. rdata
    end
  end
  return id
    .. u16(0x8180)
    .. u16(1)
    .. u16(#answers)
    .. u16(0)
    .. u16(0)
    .. question
    .. table.concat(answers)
end

---Fake UDP DNS server answering every query with `records`. Returns server, port.
function M.fake_dns(records)
  local udp = assert(vim.uv.new_udp())
  udp:bind("127.0.0.1", 0)
  udp:recv_start(function(_, data, addr)
    if data and addr then
      udp:send(M.dns_respond(data, records), addr.ip, addr.port, function() end)
    end
  end)
  return udp, assert(udp:getsockname()).port
end

local http_servers = {}

---Start a local HTTP server. `handle(req)` gets { method, target, headers (lower-case),
---body } and returns the raw response bytes (a string) or a list of chunks written with
---a pause between them. Every request is recorded in the returned list.
function M.http_server(handle)
  local seen = {}
  local srv = assert(vim.uv.new_tcp())
  srv:bind("127.0.0.1", 0)
  srv:listen(8, function()
    local c = assert(vim.uv.new_tcp())
    srv:accept(c)
    local buf = ""
    c:read_start(function(err, chunk)
      if err or not chunk then
        if not c:is_closing() then
          c:close()
        end
        return
      end
      buf = buf .. chunk
      local head_end = buf:find("\r\n\r\n", 1, true)
      if not head_end then
        return
      end
      local head = buf:sub(1, head_end - 1)
      local lines = vim.split(head, "\r\n", { plain = true })
      local method, target = lines[1]:match("^(%u+) (%S+) HTTP/1.1$")
      local headers = {}
      for i = 2, #lines do
        local k, v = lines[i]:match("^([^:]+):%s*(.*)$")
        headers[assert(k):lower()] = v
      end
      local need = tonumber(headers["content-length"] or "0") or 0
      if #buf - head_end - 3 < need then
        return
      end
      local req = {
        method = method,
        target = target,
        headers = headers,
        body = buf:sub(head_end + 4, head_end + 3 + need),
      }
      seen[#seen + 1] = req
      c:read_stop()
      local out = handle(req, #seen)
      local parts = type(out) == "table" and out or { out }
      local function write(i)
        if i > #parts then
          return c:shutdown(function()
            if not c:is_closing() then
              c:close()
            end
          end)
        end
        c:write(parts[i], function()
          vim.defer_fn(function()
            write(i + 1)
          end, 5)
        end)
      end
      vim.schedule(function()
        write(1)
      end)
    end)
  end)
  http_servers[#http_servers + 1] = srv
  return "http://127.0.0.1:" .. assert(srv:getsockname()).port, seen
end

---Close the servers started by http_server (post_case hook).
function M.close_http_servers()
  for _, s in ipairs(http_servers) do
    if not s:is_closing() then
      s:close()
    end
  end
  http_servers = {}
end

---A show's columns (columns.validate) written as a list: names, or { column = name, ... }
---(the definition's properties; alias is label). With `rs`, the result's columns not in the
---list follow, hidden (only those listed are shown).
---@return dbdash.Column[]
function M.columns(list, rs)
  local map = require("dbdash.util.map")
  local m, seen = map.new(), {}
  for _, item in ipairs(list) do
    local name, def = item, {}
    if type(item) == "table" then
      def = vim.deepcopy(item)
      name, def.column = def.column, nil
      def.label, def.alias = def.label or def.alias, nil
    end
    map.set(m, name, def)
    seen[name] = true
  end
  for _, c in ipairs(rs and rs.columns or {}) do
    if not seen[c.name] then
      map.set(m, c.name, { hidden = true })
    end
  end
  return require("dbdash.columns").validate(m, "columns", "table", {})
end

---A show written the tests' short way, its columns' roles as show.<role>_column(s) (as
---before roles: y_columns' entries { column, label, error_column, error_low_column,
---error_high_column, transform = "negative", stack_group, mark, axis, ... }), as the
---columns of those roles (show.columns, checked against the chart type). A chart type
---without roles keeps its show as it is.
function M.roles(show, partial)
  local reg = require("dbdash.render.registry")
  local ok, t = pcall(reg.type, show.type or "table", require("dbdash.util.realm").new())
  local short = false
  for k in pairs(show) do
    short = short or (type(k) == "string" and k:match("_columns?$") ~= nil)
  end
  if not (ok and t and t.roles and short) then
    return show
  end
  local map = require("dbdash.util.map")
  local defs = map.new()
  local out = {}
  local function def(name)
    local d = defs[name]
    if not d then
      d = {}
      map.set(defs, name, d)
    end
    return d
  end
  local function add(name, role, extra)
    local d = def(name)
    d.role = d.role == nil and role or (type(d.role) == "table" and d.role or { d.role })
    if type(d.role) == "table" and not vim.tbl_contains(d.role, role) then
      table.insert(d.role, role)
    end
    for k, v in pairs(extra or {}) do
      d[k] = v
    end
  end
  for _, c in ipairs(show.columns or {}) do -- (already columns: as they are)
    for k, v in pairs(c.raw) do
      def(c.name)[k] = v
    end
  end
  for k, v in pairs(show) do
    local role = type(k) == "string" and k:match("^(.-)_columns?$")
    if role == "y" and t.roles.dimension then -- (parallel, splom, parcats)
      role = "dimension"
    end
    local known = role and t.roles[role] ~= nil
    if known and v ~= vim.NIL then -- (vim.NIL: none)
      for _, e in ipairs(type(v) == "table" and v or { v }) do
        if type(e) == "string" then
          add(e, role)
        else
          local extra = {}
          for ek, ev in pairs(e) do
            if ek == "transform" then
              extra.negative = ev == "negative" or nil
            elseif not ek:match("_column$") and ek ~= "column" then
              extra[ek] = ev
            end
          end
          add(e.column, role, extra)
          for _, er in ipairs({ "error", "error_low", "error_high" }) do
            if e[er .. "_column"] then
              add(e[er .. "_column"], er, { of = e.column })
            end
          end
        end
      end
    elseif not known and k ~= "columns" then
      out[k] = v
    end
  end
  -- a show's delta_reference and delta_colors (stat, bullet): its value columns'
  for _, k in ipairs({ "delta_reference", "delta_colors" }) do
    if out[k] ~= nil and (t.column_props or {})[k] then
      for name, d in map.pairs(defs) do
        if d.role == "value" or type(d.role) == "table" and vim.tbl_contains(d.role, "value") then
          def(name)[k] = out[k]
        end
      end
      out[k] = nil
    end
  end
  if partial then -- (a part of a show, given to one function: its roles only)
    local roles = {}
    for r, spec in pairs(t.roles) do
      roles[r] = { multi = spec.multi, of = spec.of }
    end
    t = vim.tbl_extend("force", t, { roles = roles })
    t.role_sets = nil
  end
  local valid, cols = pcall(require("dbdash.columns").validate, defs, "columns", show.type, t, show)
  if not valid then
    local e = cols --[[@as any]]
    error(type(e) == "table" and (e.path .. ": " .. e.message) or e, 2)
  end
  out.columns = cols
  return out
end

---The render module, its charts' shows written the tests' short way (M.roles).
function M.role_render()
  local render = require("dbdash.render")
  return setmetatable({
    render = function(rs, show, o)
      return render.render(rs, M.roles(show), o)
    end,
  }, { __index = render })
end

---A chart module (`name`) whose functions take shows written the tests' short way: an
---argument with show.<role>_column(s) is converted (M.roles) as a show of `chart` (its
---own `type` else).
function M.roles_module(name, chart)
  local mod = require(name)
  return setmetatable({}, {
    __index = function(_, k)
      local f = mod[k]
      if type(f) ~= "function" then
        return f
      end
      return function(...)
        local args = { ... }
        for i = 1, select("#", ...) do
          local a = args[i]
          if type(a) == "table" and getmetatable(a) == nil then
            for key in pairs(a) do
              if type(key) == "string" and key:match("_columns?$") then
                local show = vim.tbl_extend("keep", a, { type = chart })
                local out = M.roles(show, true)
                if out ~= show then
                  out.type = a.type
                  args[i] = out
                end
                break
              end
            end
          end
        end
        return f(unpack(args, 1, select("#", ...)))
      end
    end,
  })
end

---Run `fn` with example/extend on the runtimepath (a driver and a chart type of the
---user's: ARCHITECTURE.md#extending), as a user's ~/.config/nvim would have them; then
---without it again.
function M.with_extend(fn)
  local dir = vim.fn.getcwd() .. "/example/extend"
  -- a new 'runtimepath' is a new realm (util/realm.lua): nothing to forget
  vim.opt.runtimepath:prepend(dir)
  local ok, err = pcall(fn)
  vim.opt.runtimepath:remove(dir)
  if not ok then
    error(err, 0)
  end
end

return M
