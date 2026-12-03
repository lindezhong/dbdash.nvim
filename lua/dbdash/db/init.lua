-- DriverManager (ARCHITECTURE.md#data-sources): driver registry, URL dispatch and the query entry
-- points.
--
-- Every query is: parse url -> connect -> execute -> close (no pooling). close() is always
-- called, the whole operation is bounded by connect_timeout + timeout, and callbacks always
-- run on the main loop. A query can be cancelled (M.query's handle, opts.cancel).
local async = require("dbdash.util.async")
local dberr = require("dbdash.util.error")
local resultset = require("dbdash.db.resultset")
local url = require("dbdash.db.url")
local defaults = require("dbdash.db.defaults")

local M = {}

M.NULL = resultset.NULL
M.Error = dberr

-- Drivers are directories (ARCHITECTURE.md#extending): lua/dbdash/db/drivers/<name>/ on a
-- realm's path (util/realm.lua: a config's own, then Neovim's runtimepath), found by their
-- path and loaded when first used; what a realm has found is kept for it.
local DIR = "lua/dbdash/db/drivers/%s/init.lua"

---@class dbdash.db.Found
---@field drivers table<string, dbdash.db.Driver> by directory name
---@field by_scheme table<string, dbdash.db.Driver>
---@field all boolean every driver of the realm is loaded

local found = setmetatable({}, { __mode = "k" }) ---@type table<dbdash.Realm, dbdash.db.Found>

---@param realm dbdash.Realm
---@return dbdash.db.Found
local function of(realm)
  assert(realm, "db: no realm")
  local f = found[realm]
  if not f then
    f = { drivers = {}, by_scheme = {}, all = false }
    found[realm] = f
  end
  return f
end

---Add a driver to `realm`: one found in a db/drivers/<name>/ directory (and, for tests, a
---stand-in), its init.lua's table completed here (schemes, dialect, capabilities).
---@param driver table
---@param realm dbdash.Realm
function M.add(driver, realm)
  if type(driver) ~= "table" or type(driver.name) ~= "string" then
    error("a driver is a table with a name", 0)
  end
  local connect, produce = type(driver.connect) == "function", type(driver.produce) == "function"
  if connect == produce then
    error(
      ("driver %s: give connect (a database, queried on every tick) or produce (a source that sends data), one of them"):format(
        driver.name
      ),
      0
    )
  end
  driver.schemes = driver.schemes or { driver.name }
  driver.dialect = driver.dialect or require("dbdash.db.dialect").standard
  driver.capabilities = driver.capabilities or { tls = false, sql = true, query_language = "sql" }
  local f = of(realm)
  f.drivers[driver.name] = driver
  for _, s in ipairs(driver.schemes) do
    f.by_scheme[s] = driver
  end
end

---The driver of directory `name` in `realm` (nil: there is none).
local function load(name, realm)
  local f = of(realm)
  if f.drivers[name] then
    return f.drivers[name]
  end
  if #realm:get_runtime_file(DIR:format(name), false) == 0 then
    return nil
  end
  M.add(realm:require("dbdash.db.drivers." .. name), realm)
  return f.drivers[name]
end

---The names of every driver directory on `realm`'s path.
---@param realm dbdash.Realm
---@return string[]
function M.names(realm)
  local out, seen = {}, {}
  for _, f in ipairs(realm:get_runtime_file(DIR:format("*"), true)) do
    local name = vim.fs.basename(vim.fs.dirname(f))
    if not seen[name] then
      seen[name] = true
      out[#out + 1] = name
    end
  end
  for name in pairs(of(realm).drivers) do -- stand-ins of tests
    if not seen[name] then
      seen[name] = true
      out[#out + 1] = name
    end
  end
  table.sort(out)
  return out
end

---Every driver of `realm` (all of them loaded).
---@param realm dbdash.Realm
---@return dbdash.db.Driver[]
function M.drivers(realm)
  local out = {}
  for _, name in ipairs(M.names(realm)) do
    out[#out + 1] = load(name, realm)
  end
  of(realm).all = true
  return out
end

---Driver by scheme or name in `realm`: the directory of that name, else the driver that
---lists the scheme (an alias such as postgresql: every driver is loaded once to find it).
---@param scheme string
---@param realm dbdash.Realm
---@return dbdash.db.Driver
function M.driver(scheme, realm)
  scheme = scheme:lower():gsub("%+.*$", "")
  local f = of(realm)
  local d = f.by_scheme[scheme] or f.drivers[scheme] ---@type dbdash.db.Driver?
  if d then
    return d
  end
  if scheme == "oracle" then
    dberr.raise("config", "Oracle is not supported by dbdash.nvim")
  end
  if scheme:match("^[%w_]+$") then
    d = load(scheme, realm)
    if d then
      return f.by_scheme[scheme] or d
    end
    if not f.all then
      M.drivers(realm)
    end
    d = f.by_scheme[scheme]
    if d then
      return d
    end
  end
  return dberr.raise("config", ("no driver for scheme '%s'"):format(scheme))
end

---Driver for a URL string in `realm` (used by the template engine to pick a dialect).
---@param raw string
---@param realm dbdash.Realm
---@return dbdash.db.Driver
function M.driver_for(raw, realm)
  local scheme = raw:match("^([%a][%w+.-]*)://")
  if not scheme then
    dberr.raise("config", ("invalid database url %q"):format(raw))
  end
  return M.driver(scheme, realm)
end

---Server-side cancels still being sent: Neovim waits for them briefly when it exits.
---@return integer
function M.pending_cancels()
  return require("dbdash.db.driver").pending
end

---Run one query (the Lua API, dbdash.query in Lua code): a run of one tick, its first
---result. `callback(err, rs)` is invoked exactly once, on the main loop; handle:cancel(reason)
---stops the query (the callback gets the error at once, then the server stops it).
---@param raw_url string
---@param query string
---@param opts dbdash.db.QueryOpts?
---@param callback fun(err: dbdash.Error?, rs: dbdash.db.ResultSet?)
---@return { cancel: fun(self, reason: string?) }
function M.query(raw_url, query, opts, callback)
  opts = opts or {}
  -- the Lua API's: a realm of no directories (a panel's Lua code gives its own)
  opts.realm = opts.realm or require("dbdash.util.realm").new({})
  local done, run, unlink = false, nil, nil
  local function finish(err, rs)
    if done then
      return
    end
    done = true
    if unlink then
      unlink()
    end
    callback(err, rs)
  end
  local handle = {
    cancel = function(_, reason)
      reason = reason or "cancelled"
      if not done then
        done = true -- (a result that comes now is dropped)
        if unlink then
          unlink()
        end
        vim.schedule(function()
          callback(dberr.new({ phase = "cancelled", message = "query cancelled: " .. reason }))
        end)
      end
      if run then
        run:stop(reason)
      end
    end,
  }
  local parent = opts.cancel
  if parent and parent.cancelled then
    handle:cancel(parent.reason)
    return handle
  end
  local ropts = vim.tbl_extend("force", {}, opts, { query_only = true })
  ropts.cancel = nil
  run = M.run(raw_url, query, ropts, function(err, rs)
    finish(err, rs)
  end, function(err)
    finish(err or dberr.new({ phase = "internal", message = "the query gave no result" }))
  end)
  if parent then
    unlink = parent:on_cancel(function(reason)
      handle:cancel(reason)
    end)
  end
  return handle
end

---@class dbdash.db.RunHandle a run of db.run
---@field stop fun(self, reason: string?) stop the run
---@field report fun(self, ok: boolean) the consumer took a result (ok or not)
---@field stats { items: integer, truncated: integer, rejected: table<integer, integer> }
---@field status string? what the source is doing

-- Push sources --------------------------------------------------------------------------------

---Cut text at `delimiter` and pass each complete piece to `emit`. Pieces longer than
---`max` bytes are cut there (counted in stats.truncated); empty pieces are skipped.
---@return fun(text: string) write, fun() flush (the rest, at the end)
function M.splitter(delimiter, max, emit, stats)
  delimiter = delimiter or "\n"
  local buf, dropping = "", false
  local function piece(p)
    if delimiter == "\n" and p:sub(-1) == "\r" then
      p = p:sub(1, -2)
    end
    if p ~= "" then
      emit(p)
    end
  end
  local function write(text)
    buf = buf .. text
    while true do
      local i, j = buf:find(delimiter, 1, true)
      if not i then
        break
      end
      if dropping then
        dropping = false -- the rest of a piece that was too long
      else
        piece(buf:sub(1, i - 1))
      end
      buf = buf:sub(j + 1)
    end
    if #buf > max and not dropping then
      -- Too long without a delimiter: pass the first `max` bytes, drop the rest of it.
      stats.truncated = stats.truncated + 1
      piece(buf:sub(1, max))
      dropping = true
    end
    if dropping then
      buf = buf:sub(-(#delimiter - 1)) -- (a delimiter may start at the end)
      if #delimiter == 1 then
        buf = ""
      end
    end
  end
  local function flush()
    if not dropping then
      piece(buf)
    end
    buf, dropping = "", false
  end
  return write, flush
end

---A URL's driver and its connection info (${NAME} expanded, checked, the driver's
---parse_url applied). Raises a config error.
---@param raw_url string
---@param opts dbdash.db.QueryOpts
---@return dbdash.db.Driver, dbdash.db.ConnInfo
function M.prepare(raw_url, opts)
  local expanded, env_err = require("dbdash.db.credentials").expand_env(raw_url)
  if not expanded then
    dberr.raise("config", env_err or "invalid URL")
  end
  ---@cast expanded string
  local d = M.validate(expanded, opts.options, opts.realm)
  local i = url.parse(expanded) --[[@as dbdash.db.ConnInfo]]
  i.options = opts.options or {}
  i.base_dir = opts.base_dir
  if d.parse_url then
    i = d.parse_url(i)
  end
  return d, i
end

---Run a data source. A driver with produce sends results until it returns (on_end(nil)),
---fails (on_end(err)) or is stopped; a driver with connect is queried on every tick of
---opts.wait_tick (once without it) and never ends by itself. handle:stop(reason) or
---opts.cancel stops the run: on_end gets a "cancelled" error.
---Every result goes to on_result(err, value, vars, tag) on the main loop, in order, before
---on_end: a query's error, or a value (a result set, a raw driver result, an item).
---@param query string|fun(): string, any the query, or a function rendering it on each tick
---@param opts dbdash.db.QueryOpts
---@param on_result fun(err: table?, value: any, vars: table?, tag: any)
---@param on_end fun(err: dbdash.Error?)
---@return dbdash.db.RunHandle
function M.run(raw_url, query, opts, on_result, on_end)
  opts = opts or {}
  local token = require("dbdash.db.cancel").new(opts.cancel)
  local stats = { items = 0, truncated = 0, rejected = {} } -- rejected: count by HTTP status
  local ctx
  local handle = {
    stats = stats,
    ---The consumer took a result: ok, or it failed (a database waits for this, and backs
    ---off after failures).
    report = function(_, ok)
      if ctx and ctx.report then
        ctx.report(ok)
      end
    end,
    stop = function(_, reason)
      token:cancel(reason or "stopped")
    end,
  }
  local driver_name
  local done = false
  local stops, flushes = {}, {}
  local function finish(err)
    if done then
      return
    end
    done = true
    token:release()
    for i = #stops, 1, -1 do
      -- (pcall: cleanups: each runs whatever the others do)
      pcall(stops[i])
    end
    vim.schedule(function()
      on_end(err and dberr.wrap(err, driver_name) or nil)
    end)
  end
  token:on_cancel(function(reason)
    finish(dberr.new({
      driver = driver_name,
      phase = "cancelled",
      message = "stream stopped: " .. reason,
    }))
  end)
  local ok, prep = pcall(function()
    local d, i = M.prepare(raw_url, opts)
    driver_name = d.name
    return { driver = d, info = i }
  end)
  if not ok and not opts.wait_tick then
    finish(prep)
    return handle
  elseif not ok then
    -- A ticked run reports what is wrong on every tick, as each query does.
    prep = { error = prep, info = { options = opts.options or {} } }
  elseif opts.query_only and prep.driver.produce then
    finish(dberr.new({
      driver = driver_name,
      phase = "config",
      message = driver_name .. ":// is a push source: it runs as a stream (:help dbdash-push)",
    }))
    return handle
  end
  local max = require("dbdash.util.bytes").parse(defaults.current.max_record) or 1048576
  local lua_result = require("dbdash.db.lua_result")
  local function emit(value, vars, tag)
    if done then
      return
    end
    stats.items = stats.items + 1
    local err
    if not opts.raw and prep.driver and prep.driver.produce then
      -- an item without query.transform: JSON rows (or one record)
      local ok_rows, rows = pcall(function()
        local v = value
        if type(v) == "string" then
          local okj = pcall(vim.json.decode, v)
          if not okj then
            dberr.raise(
              "query",
              ("the item is not JSON rows (%s); add query.transform to read it (:help dbdash-push)"):format(
                vim.trim(v):sub(1, 60)
              )
            )
          end
          v = require("dbdash.util.json").decode(v)
        end
        if require("dbdash.util.map").is_map(v) and v.rows == nil then
          v = { v } -- one record (a form, the parameters of a request)
        end
        local max_rows = opts.max_rows or defaults.current.max_rows
        local rs = lua_result.normalize(v, { max_rows = max_rows, phase = "query", hint = true })
        rs.item = value -- the item as it came (meta.prev.query)
        return rs
      end)
      if ok_rows then
        value = rows
      else
        err, value = rows, nil
      end
    end
    vim.schedule(function()
      if not token.cancelled then
        on_result(err and dberr.wrap(err, driver_name) or nil, value, vars or {}, tag)
      end
    end)
  end
  local function fail(err, tag)
    if done then
      return
    end
    vim.schedule(function()
      if not token.cancelled then
        on_result(dberr.wrap(err, driver_name), nil, nil, tag)
      end
    end)
  end
  local once = true
  local function one_tick()
    local first = once
    once = false
    return first
  end
  ---@type dbdash.db.StreamCtx
  ctx = {
    opts = opts,
    ticked = opts.wait_tick ~= nil,
    prep_error = prep.error,
    emit = emit,
    fail = fail,
    wait_tick = opts.wait_tick or one_tick,
    writer = function(delimiter, vars)
      local write, flush = M.splitter(delimiter, max, function(piece)
        emit(piece, vars)
      end, stats)
      flushes[#flushes + 1] = flush
      return write
    end,
    cancel = token,
    stats = stats,
    set_status = function(text)
      handle.status = text
      if opts.on_status then
        vim.schedule(function()
          if not done then
            opts.on_status(text)
          end
        end)
      end
    end,
    on_stop = function(fn)
      stops[#stops + 1] = fn
    end,
    base_dir = opts.base_dir,
    options = prep.info.options,
    args = opts.args,
    meta = opts.meta,
    lua = opts.lua,
    source = opts.source,
    line = opts.line,
    max_rows = opts.max_rows or defaults.current.max_rows,
    timeout = opts.timeout or prep.info.timeout, -- (luastream: the longest stretch without waiting)
  }
  async.run(function()
    if prep.driver and prep.driver.produce then
      local text = query ---@type any
      if type(query) == "function" then
        text = query() -- (rendered once: a source that sends data runs its query once)
      end
      prep.driver.produce(prep.info, text, ctx)
    else
      local producer = require("dbdash.db.driver").producer(prep.driver)
      producer(prep.driver and prep.info or nil, query, ctx)
    end
  end, function(err)
    if not err then
      for _, flush in ipairs(flushes) do
        flush() -- the last piece without a delimiter
      end
    end
    finish(err)
  end)
  return handle
end

---Coroutine-style query for use inside util.async tasks. Raises an Error (util/error).
---@return dbdash.db.ResultSet
function M.query_async(raw_url, query, opts)
  local err, rs = async.await(M.query, raw_url, query, opts)
  if err then
    error(err, 0)
  end
  return rs
end

---Check a database URL (${NAME} expanded) and its options against its driver: the URL's
---parameters (tls, timeouts...) and the options the driver declares (driver.options).
---Raises a config error; returns the driver.
---@param raw_url string
---@param options table?
---@param realm dbdash.Realm where its driver is found
---@return dbdash.db.Driver
function M.validate(raw_url, options, realm)
  local d = M.driver_for(raw_url, realm)
  url.parse(raw_url)
  if d.options then
    require("dbdash.db.options").check(d.name, options or {}, d.options, {})
  end
  return d
end

return M
