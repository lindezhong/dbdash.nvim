-- Trust for configs that run Lua code. One question covers all the Lua a config would run:
-- its own (lua:// queries, query.transform, write.handler, {% lua %} blocks), the files it
-- imports (.lua modules and templates with {% lua %} blocks), found in its structure before
-- any validator runs, and its runtimepath's directories (ARCHITECTURE.md#realms: every
-- lua/**/*.lua in each). Decisions are stored in stdpath("state")/dbdash/trust.json: a
-- config's by its real path with the hashes of the config and its files (configs sharing a
-- .lua file are asked about separately); a directory's on its own ("dir:" and its real
-- path), with the hash of each of its files, for every config that has it. When a file
-- changes, or a directory's files are not the same any more, the question comes again.
local M = {}

---@class dbdash.trust.File
---@field path string absolute, normalized
---@field kind "config"|"lua"|"template"
---@field text string contents
---@field dir string? the runtimepath directory it is of (its record is the directory's)
---@field status ("new"|"changed")? against the last decision (the View float marks it)

local function read(path)
  local f = io.open(path, "rb")
  if not f then
    return nil
  end
  local s = f:read("*a")
  f:close()
  return s
end

local function real(path)
  return vim.fs.normalize(vim.uv.fs_realpath(path) or path)
end
M.real = real

---True when template text contains a {% lua %} block.
function M.has_lua_block(text)
  return text:find("{%%%-?%s*lua%s*%-?%%}") ~= nil
end

---Targets of {% import '...' %}, {% from '...' import %}, {% include '...' %} (or a list
---of names) and {% extends '...' %} written as string literals.
function M.import_targets(text)
  local out = {}
  for kw, rest in text:gmatch("{%%[-+]?%s*(%a+)%s+(.-)[-+]?%%}") do
    if kw == "import" or kw == "from" or kw == "extends" then
      local target = rest:match("^'([^']*)'") or rest:match('^"([^"]*)"')
      if target then
        out[#out + 1] = target
      end
    elseif kw == "include" then
      local list = rest:match("^%[(.-)%]") or rest:match("^%((.-)%)")
      for _, target in (list or rest:match("^(['\"][^'\"]*['\"])") or ""):gmatch("(['\"])(.-)%1") do
        out[#out + 1] = target
      end
    end
  end
  return out
end

---Resolve an import target like the template loader: relative to the config's directory.
function M.resolve(base_dir, name)
  if name:match("^/") or name:match("^%a:[/\\]") then
    return vim.fs.normalize(name)
  end
  return vim.fs.normalize(vim.fs.joinpath(base_dir, name))
end

---Files reachable from template text through literal imports (recursively, each once):
---{ path, kind = "lua"|"template", text }. `seen` (by resolved path) is shared across calls.
---@param base_dir string the config's directory
---@param text string
---@param seen table<string, boolean>?
---@return { path: string, kind: string, text: string }[]
function M.reachable(base_dir, text, seen)
  seen = seen or {}
  local out = {}
  local function visit(t)
    for _, target in ipairs(M.import_targets(t)) do
      local p = M.resolve(base_dir, target)
      if not seen[p] then
        seen[p] = true
        local ft = read(p)
        if ft then
          if p:match("%.lua$") then
            out[#out + 1] = { path = p, kind = "lua", text = ft }
          else
            out[#out + 1] = { path = p, kind = "template", text = ft }
            visit(ft)
          end
        end
      end
    end
  end
  visit(text)
  return out
end

---Does a curl command (an http(s):// query, before its template) write a file: curl -c /
-----cookie-jar (also in a cluster of short options such as -Lc)?
function M.curl_writes(text)
  text = text or ""
  return text:find("%-%-cookie%-jar") ~= nil or text:find("%f[%S]%-[%a#]*c%f[^%w]") ~= nil
end

local nn = require("dbdash.util.null").nn

---A panel's database as written: its own, else the top-level one; and its type (written,
---else the URL's scheme), lower case.
local function raw_database(cfg, p)
  local db = nn(p.raw.database) or nn(cfg.raw.database)
  if type(db) ~= "table" then
    return nil, nil
  end
  local typ = nn(db.type) or (type(nn(db.url)) == "string" and db.url:match("^([%a][%w+.-]*)://"))
  return db, type(typ) == "string" and typ:lower():gsub("%+.*$", "") or nil
end

---A field of a panel's query as written (nil when it is not a string).
local function raw_query(p, key)
  local q = nn(p.raw.query)
  local v = type(q) == "table" and nn(q[key]) or nil
  return type(v) == "string" and v or nil
end

---Configs whose http(s):// queries write cookie files (curl -c): they need trust like Lua,
---and only these may write (a -c that only a template produces is refused). From the
---config as written (config.read).
function M.writes(cfg)
  for _, p in ipairs(cfg.panels) do
    local _, typ = raw_database(cfg, p)
    if (typ == "http" or typ == "https") and M.curl_writes(raw_query(p, "sql")) then
      return true
    end
  end
  return false
end

---The files of runtimepath directory `dir` a realm may load: every lua/**/*.lua.
---@return dbdash.trust.File[]
function M.dir_files(dir)
  local out = {}
  local found = vim.fn.globpath(dir, "lua/**/*.lua", false, true)
  table.sort(found)
  for _, f in ipairs(found) do
    local path = real(f)
    out[#out + 1] = { path = path, kind = "lua", text = read(path) or "", dir = real(dir) }
  end
  return out
end

---The files whose Lua a config runs, from the config as written (config.read: no code has
---run): the config itself (always first, as the unit of trust), the .lua files and
---{% lua %} templates reachable through literal imports, and the files of its runtimepath
---directories. A config that writes files (curl -c) needs trust too.
---@param path string config path
---@param cfg table the config as read (its structure)
---@return dbdash.trust.File[] files, boolean has_lua
function M.collect(path, cfg)
  local cfg_text = read(path) or ""
  local files = { { path = real(path), kind = "config", text = cfg_text } }
  -- the files it takes from (sheets, templates, embedded dashboards: config/include.lua)
  for _, f in ipairs(cfg.included or {}) do
    files[#files + 1] = { path = real(f), kind = "include", text = read(f) or "" }
  end
  local has_lua = false
  local seen = {}
  local function visit(text)
    for _, f in ipairs(M.reachable(cfg.dir, text, seen)) do
      if f.kind == "lua" or M.has_lua_block(f.text) then
        has_lua = true
        files[#files + 1] = { path = real(f.path), kind = f.kind, text = f.text }
      end
    end
  end
  for _, p in ipairs(cfg.panels) do
    local _, typ = raw_database(cfg, p)
    local sql, transform = raw_query(p, "sql") or "", raw_query(p, "transform")
    -- lua://, luastream:// and exec:// run code or commands from the config
    local runs = typ == "lua" or typ == "luastream" or typ == "exec"
    if runs or transform or M.has_lua_block(sql) or M.has_lua_block(transform or "") then
      has_lua = true
    end
    visit(sql)
    visit(transform or "")
    -- write.handler: Lua that writes a panel's changes
    local e = nn(p.raw.write)
    local handler = type(e) == "table" and nn(e.handler) or nil
    if type(handler) == "string" then
      has_lua = true
      visit(handler)
    end
    -- a column's default and placeholder: templates (their Lua runs as a query's)
    local cols = nn(p.raw.columns)
    for _, def in pairs(type(cols) == "table" and cols or {}) do
      for _, k in ipairs({ "default", "placeholder" }) do
        local v = type(def) == "table" and nn(def[k]) or nil
        if type(v) == "string" then
          has_lua = has_lua or M.has_lua_block(v)
          visit(v)
        end
      end
    end
    local show = nn(p.raw.show)
    local desc = type(show) == "table" and nn(show.description) or nil
    if type(desc) == "string" then
      has_lua = has_lua or M.has_lua_block(desc)
      visit(desc)
    end
  end
  local desc = nn(cfg.raw.description)
  if type(desc) == "string" then
    has_lua = has_lua or M.has_lua_block(desc)
    visit(desc)
  end
  has_lua = has_lua or M.writes(cfg)
  table.sort(files, function(a, b)
    if (a.kind == "config") ~= (b.kind == "config") then
      return a.kind == "config"
    end
    return a.path < b.path
  end)
  for _, dir in ipairs(cfg.runtimepath or {}) do
    for _, f in ipairs(M.dir_files(dir)) do
      has_lua = true
      files[#files + 1] = f
    end
  end
  return files, has_lua
end

---Fingerprint of the files (paths and contents).
function M.fingerprint(files)
  local parts = {}
  for _, f in ipairs(files) do
    parts[#parts + 1] = f.path .. "\0" .. vim.fn.sha256(f.text)
  end
  return vim.fn.sha256(table.concat(parts, "\n"))
end

-- The decisions file -------------------------------------------------------------------------

function M.file()
  return vim.fs.joinpath(vim.fn.stdpath("state"), "dbdash", "trust.json")
end

local function load_db()
  local text = read(M.file())
  if not text or text == "" then
    return {}
  end
  local ok, db = pcall(vim.json.decode, text)
  return ok and type(db) == "table" and db or {}
end

local function save_db(db)
  local file = M.file()
  vim.fn.mkdir(vim.fs.dirname(file), "p")
  local tmp = file .. ".tmp"
  local f = assert(io.open(tmp, "wb"))
  f:write(vim.json.encode(db))
  f:close()
  assert(vim.uv.fs_rename(tmp, file))
end

local function file_hashes(files)
  local out = {}
  for _, f in ipairs(files) do
    out[f.path] = vim.fn.sha256(f.text)
  end
  return out
end

---The files of a config's own (not of a runtimepath directory) and those of each directory.
---@return dbdash.trust.File[] own, table<string, dbdash.trust.File[]> by_dir, string[] dirs
local function parts(files)
  local own, by_dir, dirs = {}, {}, {}
  for _, f in ipairs(files) do
    if f.dir then
      if not by_dir[f.dir] then
        by_dir[f.dir] = {}
        dirs[#dirs + 1] = f.dir
      end
      table.insert(by_dir[f.dir], f)
    else
      own[#own + 1] = f
    end
  end
  return own, by_dir, dirs
end

local function dir_key(dir)
  return "dir:" .. dir
end

---Record a decision for a config: "allow" (for these files) | "deny" | "remove"; its
---runtimepath directories' files go to each directory's record.
---@param config_path string
---@param action "allow"|"deny"|"remove"
---@param files dbdash.trust.File[]?
function M.record(config_path, action, files)
  local db = load_db()
  local own, by_dir, dirs = parts(files or {})
  local function set(key, list)
    if action == "remove" then
      db[key] = nil
    elseif action == "deny" then
      db[key] = { denied = true }
    else
      db[key] = { hash = M.fingerprint(list), files = file_hashes(list) }
    end
  end
  -- only the parts given: the config's when its own files are (or nothing is: deny, remove)
  if #own > 0 or not files then
    set(real(config_path), own)
  end
  for _, dir in ipairs(dirs) do
    set(dir_key(dir), by_dir[dir])
  end
  save_db(db)
end

---"allowed" | "denied" | "unknown" of one record against `list`: its files must have the
---hashes recorded (`exact`: and be all its files, a directory's).
local function state_of(e, list, exact)
  if not e then
    return "unknown"
  elseif e.denied then
    return "denied"
  end
  local n = 0
  for _, f in ipairs(list) do
    n = n + 1
    if not e.files or e.files[f.path] ~= vim.fn.sha256(f.text) then
      return "unknown"
    end
  end
  if exact and vim.tbl_count(e.files or {}) ~= n then
    return "unknown" -- a file was removed
  end
  return "allowed"
end

---Mark each file new or changed against its record (for the question and its View float).
local function mark(e, list)
  for _, f in ipairs(list) do
    local had = e and not e.denied and e.files and e.files[f.path]
    f.status = (had == nil and "new") or (had ~= vim.fn.sha256(f.text) and "changed") or nil
  end
end

---The parts of `files` not trusted yet: the config's own and each directory's, each with
---its files marked; whether one is denied.
---@return { label: string, files: dbdash.trust.File[] }[] parts, boolean denied
function M.untrusted(config_path, files)
  local db = load_db()
  local own, by_dir, dirs = parts(files)
  local out, denied = {}, false
  local function check(key, label, list, exact)
    local st = state_of(db[key], list, exact)
    if st == "denied" then
      denied = true
    end
    if st ~= "allowed" then
      mark(db[key], list)
      out[#out + 1] = { label = label, files = list }
    end
  end
  check(real(config_path), vim.fn.fnamemodify(config_path, ":~:."), own, false)
  for _, dir in ipairs(dirs) do
    check(dir_key(dir), "runtimepath " .. vim.fn.fnamemodify(dir, ":~:."), by_dir[dir], true)
  end
  return out, denied
end

---"allowed" | "denied" | "unknown" (never asked, or a file is new or changed; a directory's
---file removed). A config's decision may cover more files than `files` (ones imported
---through a computed path).
function M.state(config_path, files)
  local left, denied = M.untrusted(config_path, files)
  if denied then
    return "denied"
  end
  return #left == 0 and "allowed" or "unknown"
end

---The hashes of the runtimepath directories' files of `files` (path -> sha256), for the
---realm that loads them (util/realm.lua: a file changed after this is refused).
---@return table<string, string>
function M.hashes(files)
  local out = {}
  for _, f in ipairs(files) do
    if f.dir then
      out[f.path] = vim.fn.sha256(f.text)
    end
  end
  return out
end

---True when `path` (a .lua module or a template loaded while rendering) is part of the
---trusted files of the config, with the same contents.
function M.covers(config_path, path, text)
  local e = load_db()[real(config_path)]
  return e ~= nil and not e.denied and e.files ~= nil and e.files[real(path)] == vim.fn.sha256(text)
end

-- Asking -------------------------------------------------------------------------------------

---What the question names: the config's own files, and each runtimepath directory with how
---many files it has and how many of them are new or changed.
local function names(files)
  local own, by_dir, dirs = parts(files)
  local out = {}
  for _, f in ipairs(own) do
    out[#out + 1] = vim.fn.fnamemodify(f.path, ":~:.")
  end
  for _, dir in ipairs(dirs) do
    local list, new, changed = by_dir[dir], 0, 0
    for _, f in ipairs(list) do
      new = new + (f.status == "new" and 1 or 0)
      changed = changed + (f.status == "changed" and 1 or 0)
    end
    local what = {}
    if new > 0 and new < #list then
      what[#what + 1] = new .. " new"
    end
    if changed > 0 then
      what[#what + 1] = changed .. " changed"
    end
    out[#out + 1] = ("runtimepath %s (%d files%s)"):format(
      vim.fn.fnamemodify(dir, ":~:."),
      #list,
      #what > 0 and (": " .. table.concat(what, ", ")) or ""
    )
  end
  return table.concat(out, ", ")
end

---Ask the user (vim.fn.confirm). Returns "allow" | "view" | "deny" | "cancel".
---Replaceable in tests.
function M.ask(config_path, files)
  local ok, choice = pcall(
    vim.fn.confirm,
    ("dbdash: %s runs Lua code with your permissions, from: %s\nRun it?"):format(
      vim.fn.fnamemodify(config_path, ":~:."),
      names(files)
    ),
    "&Allow\n&View\n&Deny\n&Not now",
    4
  )
  if not ok then
    return "cancel"
  end
  return ({ "allow", "view", "deny" })[choice] or "cancel"
end

---Opens the View float of `files` (set by the UI, see dbdash/init.lua); it calls
---on_decided("allow"|"deny"|"cancel") when the float closes.
---@type fun(config_path: string, files: dbdash.trust.File[], on_decided: fun(answer: string))?
M.viewer = nil

---False when setup turns the trust question off for this config (lua.confirm = false, or
---the config is under one of lua.trusted_dirs).
function M.required(path)
  local o = require("dbdash.options").current.lua
  if o.confirm == false then
    return false
  end
  for _, d in ipairs(o.trusted_dirs or {}) do
    local dir = vim.fs.normalize(vim.fn.fnamemodify(vim.fn.expand(d), ":p")):gsub("/$", "")
    if path:sub(1, #dir + 1) == dir .. "/" then
      return false
    end
  end
  return true
end

---True when the config may run with these files. Asks once about every part not trusted
---yet (the config's own files, each runtimepath directory) and records Allow and Deny for
---each. Otherwise returns false, a message and its level (viewing or
---"Not now" is not an error; no message while the files are being viewed).
---@param config_path string
---@param files dbdash.trust.File[]
---@param on_viewed fun(answer: "allow"|"deny"|"cancel")? the decision made in the View float
---@return boolean ok, string? message, integer? level
function M.check(config_path, files, on_viewed)
  local name = vim.fn.fnamemodify(config_path, ":~:.")
  local hint = (":DbDashTrust allow %s to allow it"):format(vim.fn.fnameescape(name))
  local left, denied = M.untrusted(config_path, files)
  if denied then
    return false, ("%s was denied (%s)"):format(name, hint), vim.log.levels.WARN
  elseif #left == 0 then
    return true
  end
  -- the files of the parts asked about (those trusted already are not)
  local asked = {}
  for _, part in ipairs(left) do
    vim.list_extend(asked, part.files)
  end
  local answer = M.ask(config_path, asked)
  if answer == "allow" then
    M.record(config_path, "allow", asked)
    return true
  elseif answer == "deny" then
    M.record(config_path, "deny", asked)
    return false, ("%s denied; it will not run (%s)"):format(name, hint), vim.log.levels.WARN
  elseif answer == "view" then
    M.viewer(config_path, asked, on_viewed or function() end)
    return false
  end
  return false, ("%s not started (not trusted yet)"):format(name), vim.log.levels.INFO
end

return M
