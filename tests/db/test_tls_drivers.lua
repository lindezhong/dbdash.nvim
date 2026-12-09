-- Drivers over TLS 1.3 against the compose databases (make it).
local h = require("tests.helpers")
local eq = MiniTest.expect.equality
local T = MiniTest.new_set()

---SHA-256 fingerprint of a fixture certificate: from openssl when it is installed (an
---independent reference), else computed here (e.g. on Windows).
local function fingerprint(cert)
  local path = "tests/fixtures/" .. cert
  local ok, out = pcall(function()
    return vim
      .system({ "openssl", "x509", "-in", path, "-noout", "-fingerprint", "-sha256" }, { text = true })
      :wait()
  end)
  if ok and out.code == 0 then
    return "sha256:" .. out.stdout:match("=(%S+)")
  end
  local pem = table.concat(vim.fn.readfile(path), "\n")
  return require("dbdash.net.tls.x509").fingerprint(
    require("dbdash.net.tls.truststore").pem_certs(pem)[1]
  )
end

local WRONG = "sha256:" .. string.rep("00:", 31) .. "00"

T["it: postgres with tls=require and tls=pin"] = function()
  h.require_it()
  local base = "postgres://dbdash:dbdash_pw@127.0.0.1:15432/dbdash_test"
  eq(
    h.ok(base .. "?tls=require", "SELECT ssl FROM pg_stat_ssl WHERE pid = pg_backend_pid()").rows[1][1],
    true
  )
  eq(
    h.ok(base .. "?tls=require", "SELECT version FROM pg_stat_ssl WHERE pid = pg_backend_pid()").rows[1][1],
    "TLSv1.3"
  )
  eq(h.ok(base .. "?tls=pin&fingerprint=" .. fingerprint("pki/leaf.pem"), "SELECT 1").rows[1][1], 1)
  local r = h.query(base .. "?tls=pin&fingerprint=" .. WRONG, "SELECT 1")
  eq(r.err.phase, "tls")
  eq(r.err.message:find(fingerprint("pki/leaf.pem"), 1, true) ~= nil, true)
  -- md5 user over TLS
  eq(
    h.ok(
      "postgres://md5_user:md5_pw@127.0.0.1:15432/dbdash_test?tls=require",
      "SELECT current_user"
    ).rows[1][1],
    "md5_user"
  )
end

T["it: postgres with tls=verify-full"] = function()
  h.require_it()
  local q = "?tls=verify-full&ca=tests/fixtures/pki/root.pem"
  eq(h.ok("postgres://dbdash:dbdash_pw@localhost:15432/dbdash_test" .. q, "SELECT 1").rows[1][1], 1)
  eq(h.ok("postgres://dbdash:dbdash_pw@127.0.0.1:15432/dbdash_test" .. q, "SELECT 1").rows[1][1], 1)
  local r = h.query(
    "postgres://dbdash:dbdash_pw@127.0.0.1:15432/dbdash_test?tls=verify-full&ca=tests/fixtures/pki/other_root.pem",
    "SELECT 1"
  )
  eq({ r.err.phase, r.err.message:find("unable to find a trusted issuer") ~= nil }, { "tls", true })
  r = h.query(
    "postgres://dbdash:dbdash_pw@127.0.0.1:15432/dbdash_test" .. q .. "&tls_host=db.example.com",
    "SELECT 1"
  )
  eq(r.err.message:find("host name mismatch") ~= nil, true)
end

T["it: mysql with TLS (auto-generated RSA certificate)"] = function()
  h.require_it()
  local base = "mysql://dbdash:dbdash_pw@127.0.0.1:13306/dbdash_test"
  local rs = h.ok(base .. "?tls=require", "SHOW SESSION STATUS LIKE 'Ssl_version'")
  eq(rs.rows[1][2], "TLSv1.3")
  -- Learn the server's fingerprint from a pin mismatch, then pin it.
  local r = h.query(base .. "?tls=pin&fingerprint=" .. WRONG, "SELECT 1")
  eq(r.err.phase, "tls")
  local fp = r.err.message:match("presented (sha256:[%x:]+)")
  eq(fp ~= nil, true)
  eq(h.ok(base .. "?tls=pin&fingerprint=" .. fp, "SELECT 1").rows[1][1], 1)
  -- caching_sha2 full authentication over TLS sends the password in clear (inside TLS).
  h.ok("mysql://root:root_pw@127.0.0.1:13306/", "FLUSH PRIVILEGES")
  eq(h.ok(base .. "?tls=require", "SELECT CURRENT_USER()").rows[1][1], "dbdash@%")
  eq(
    h.ok("mysql://native_user:native_pw@127.0.0.1:13306/dbdash_test?tls=require", "SELECT 1").rows[1][1],
    1
  )
end

T["it: redis over TLS"] = function()
  h.require_it()
  local url = "redis://:dbdash_pw@127.0.0.1:16380/0?tls=pin&fingerprint="
    .. fingerprint("ec_cert.pem")
  h.ok(url, "SET tls_key hello")
  eq(h.ok(url, "GET tls_key").rows, { { "tls_key", "hello" } })
  eq(h.ok("rediss://:dbdash_pw@127.0.0.1:16380/0", "PING").rows[1][1], "PONG")
  local r = h.query("redis://:dbdash_pw@127.0.0.1:16379/0?tls=require&timeout=1s", "PING")
  eq(r.err ~= nil, true) -- plain-text port: no TLS server
end

T["it: https with verify-full (the default), pin, redirects and cookies"] = function()
  h.require_it()
  local ca = "&ca=tests/fixtures/pki/root.pem"
  local base = "https://localhost:18443"
  -- the response's body (decoded JSON) and status
  local function body(url, cmd, opts)
    local rs = h.ok(url, cmd, opts)
    return rs.rows[1][4], rs.rows[1][1] -- (status, headers, raw_headers, body, raw)
  end
  local items = { { name = "a", n = 1 }, { name = "b", n = 2 } }
  eq({ body(base .. "/items?tls=verify-full" .. ca, "curl") }, { items, 200 })
  -- verify-full by default
  eq(body("https://127.0.0.1:18443/items?x=1" .. ca, "curl")[1].name, "a")
  -- not trusted by the system store: verify-full fails without ca=; curl -k does not verify
  local r = h.query(base .. "/items", "curl")
  eq(r.err.phase, "tls")
  eq(body(base .. "/items", "curl -k")[1].n, 1)
  eq(body(base .. "/items?tls=pin&fingerprint=" .. fingerprint("pki/leaf.pem"), "curl")[1].n, 1)
  eq(body(base .. "/old?tls=require", "curl -L")[1].n, 1) -- 301 followed with -L
  -- the session cookie from /login, kept in a cookie file (-c) and sent back by -b
  local dir = vim.fn.tempname()
  vim.fn.mkdir(dir, "p")
  local opts = { base_dir = dir, allow_writes = true }
  h.ok(base .. "/login?tls=require", "curl -b jar.txt -c jar.txt", opts)
  local who = body(base .. "/whoami?tls=require", "curl -b jar.txt -c jar.txt -b lang=zh", opts)
  eq(who[1].cookie, "session=s3cret; lang=zh")
  -- plain http on the same routes
  local wrapped = body("http://127.0.0.1:18080/wrapped", "curl")
  eq({ wrapped.total, wrapped.data.items[1].name }, { 1, "a" })
end

return T
