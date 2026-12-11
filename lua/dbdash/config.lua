-- Load a dashboard config file (ARCHITECTURE.md#startup-and-configuration), in two steps
-- with the trust question between them: read (the YAML, the structure: the panels, a
-- config without `panels:` being its only one, the top-level defaults merged into each;
-- its runtimepath's directories; it runs no code), then validate (the validators of its
-- realm, config/validators.lua, each given the whole config). This file knows no field's
-- meaning and no validator.
local yaml = require("dbdash.yaml")
local map = require("dbdash.util.map")
local include = require("dbdash.config.include")

local M = {}

local nn = require("dbdash.util.null").nn

---@class dbdash.ConfigDatabase
---@field type string
---@field url string
---@field options table
---@field password_cmd (string|string[])?

---@class dbdash.ConfigQuery
---@field sql string
---@field sql_line integer
---@field transform string?
---@field transform_line integer
---@field autoescape boolean
---@field max_rows integer
---@field timeout integer?
---@field args dbdash.ArgSpec[]
---@field none boolean? no query (a chart that may have none: a form): its result is empty

---@class dbdash.Config
---@field path string absolute path of the YAML file
---@field dir string directory containing the file
---@field positions table<string, {line: integer, col: integer}>
---@field listed boolean the config lists its panels (`panels:`): where its fields are
---@field raw table the config as written (its top level)
---@field panels dbdash.PanelConfig[] the panels (one when the config has no `panels:`), in
---  order (those of groups too)
---@field tree { panel: integer?, section: string? }[] the top level's entries
---@field sections table<string, dbdash.ConfigSection> its groups by id
---@field section_order string[] their ids in order
---@field runtimepath string[] its `runtimepath:` directories (absolute, each with a lua/)
---@field included string[] the files it takes from (config/include.lua), absolute
---@field reading string[] the files being read (config/include.lua: one including itself)
---@field realm dbdash.Realm where its drivers, chart types, validators, modules are found
---The validators' (each fills in its own part):
---@field database dbdash.ConfigDatabase? top-level database: the default of every panel
---@field refresh_all integer? ms: the top-level interval, a refresh of every panel
---@field title string? the dashboard's title (top-level `title`)
---@field description string? the dashboard's description (a template, shown as Markdown)
---@field description_line integer
---@field shared_args dbdash.ArgSpec[] top-level args
---@field args dbdash.ArgSpec[] shared and local arguments, each with its `key`
---@field style_rules dbdash.css.Rule[]? the dashboard's style sheet
---@field key_rules dbdash.css.KeyRule[]? the dashboard's key sheet

---@class dbdash.ConfigSection a group of panels (`group:`; HTML's <details>)
---@field id string
---@field title string
---@field collapsed boolean closed at first
---@field hidden (string|boolean)? a template over the arguments: true hides it
---@field parent string? the group it is in
---@field prefix string where it is written
---@field children { panel: integer?, section: string? }[]
---@field raw { style: table?, keys: table? } its sheets as written
---@field style_rules dbdash.css.Rule[]? its style sheet (inline, scoped to it)
---@field key_rules dbdash.css.KeyRule[]? its key sheet

---@class dbdash.Write a panel's write (dashboard/validate.lua)
---@field table string? the table its rows are of
---@field key string[]? the columns that are a unique key (its columns of `key: true`)
---@field insert boolean rows may be added
---@field delete boolean rows may be deleted
---@field autocommit boolean each change written at once (false: staged until <C-s>)
---@field confirm boolean a dialog shows what a write runs first (as a button's confirm)
---@field handler string? Lua that writes the changes
---@field handler_line integer

---@class dbdash.PanelConfig
---@field index integer
---@field id string `id:` or the index; local arguments are given as <id>.<name>
---@field prefix string where its fields are written: "" or "panels[i]."
---@field raw { database: table?, query: table?, show: table?, style: table?, keys: table?,
---  write: table?, edit: table?, columns: table? }
---  as written, the top-level defaults merged in (query, show; the database only when it has none)
---The validators' (each fills in its own part):
---@field database dbdash.ConfigDatabase
---@field query dbdash.ConfigQuery
---@field show table
---@field args dbdash.ArgSpec[] local arguments (query.args), only for this panel
---@field write dbdash.Write? how its changes are written
---@field columns dbdash.Column[] its columns' definitions, in order ([chart])
---@field visible_args dbdash.ArgSpec[] what `args` holds in this panel: the shared arguments,
---  each shadowed by a local one of the same name
---@field shown_args dbdash.ArgSpec[] the arguments on this panel's args_show line
---@field follows_global boolean no timer of its own: the global refresh (cfg.refresh_all)
---  comes as often or more often than show.interval
---@field style_rules dbdash.css.Rule[]? the panel's style sheet (inline, scoped)
---@field key_rules dbdash.css.KeyRule[]? the panel's key sheet (inline, scoped)
---@field tabindex integer? its place in the <Tab> order (default 0: the document's order;
---  negative: not in it)
---@field accesskey string? a key that focuses it
---@field hidden (string|boolean)? a template over its arguments: true hides it
---@field section string? the group it is in
---@field repeat string? an argument: a copy of the panel per value (dashboard/repeat.lua)
---@field template dbdash.PanelConfig? a copy's: the panel it copies
---@field config_index integer? a dashboard's panel: the index of the config's it is of
---@field repeat_value any a copy's value of the argument

---Parse a duration such as 30, "30s", "5m", "1h", "500ms" into milliseconds.
M.parse_duration = require("dbdash.util.duration").parse

---What a validator is given with the config (config/types.lua): the file, the line of
---every path, and helpers that report a problem with its line.
---@class dbdash.config.Ctx
---@field file string
---@field pos table<string, { line: integer, col: integer }>
---@field validator string? the validator running (its name goes into the errors)
---@field realm dbdash.Realm the config's realm (its drivers, chart types: ARCHITECTURE.md#realms)
local Ctx = {}
Ctx.__index = Ctx
M.Ctx = Ctx

---The document of the config as a dashboard would have it (dashboard/document.lua), for
---rules that need computed styles (the grid).
function Ctx:document(cfg)
  return require("dbdash.dashboard.document").from_config(cfg)
end

---Raise a config error at the line of `path` (or of its nearest parent with one), saying
---which validator found it. It never returns (`return ctx:fail(...)` and
---`x or ctx:fail(...)` keep their code's types).
---@return any
function Ctx:fail(path, msg, ...)
  -- Keys inside a flow mapping ({ a: 1 }) have no position: use the nearest parent's.
  local p, at = self.pos[path], path
  while not p do
    local parent = at:gsub("%[%d+%]$", "", 1)
    if parent == at then
      parent = at:gsub("%.[^.%[]*$", "", 1)
    end
    if parent == at then
      break
    end
    at = parent
    p = self.pos[at]
  end
  local where = p and (":%d:%d"):format(p.line, p.col) or ""
  local who = self.validator and ("[" .. self.validator .. "] ") or ""
  require("dbdash.util.error").raise(
    "config",
    ("%s%s: %s%s"):format(self.file, where, who, msg:format(...))
  )
end

---The value at `path` when it is a `kind` ("map", "list", "integer" or a Lua type); nil
---when it is missing and optional, else an error.
---@param kind string
---@param optional boolean?
---@return any
function Ctx:expect(path, v, kind, optional)
  v = nn(v)
  if v == nil then
    if not optional then
      self:fail(path, "missing required field '%s'", path)
    end
    return nil
  end
  local ok
  if kind == "map" then
    ok = map.is_map(v)
  elseif kind == "list" then
    ok = map.is_list(v)
  elseif kind == "integer" then
    ok = type(v) == "number" and v == math.floor(v)
  else
    ok = type(v) == kind
  end
  if not ok then
    self:fail(path, "'%s' must be a %s", path, kind)
  end
  return v
end

---A duration at `path` in ms (nil when unset), else an error.
function Ctx:duration(path, v)
  local ms, err = M.parse_duration(v)
  if err then
    self:fail(path, "'%s': %s", path, err)
  end
  return ms
end

-- The structure ---------------------------------------------------------------------------

---`b` over `a`: mappings merge key by key (recursively), anything else (lists too) replaces.
function M.merge(a, b)
  if b == nil then
    return a
  end
  if not (map.is_map(a) and map.is_map(b)) then
    return b
  end
  local out = map.new()
  for k, v in map.pairs(a) do
    map.set(out, k, v)
  end
  for k, v in map.pairs(b) do
    map.set(out, k, M.merge(nn(a[k]), v))
  end
  return out
end

---Panel i's id (`id:`, else its index), unique.
local function panel_id(ctx, listed, raw, i, prefix, ids)
  local id = tostring(i)
  if listed and nn(raw.id) ~= nil then
    id = ctx:expect(prefix .. "id", raw.id, "string")
    if not id:match("^[%a_][%w_]*$") then
      ctx:fail(prefix .. "id", "panel id '%s' must be an identifier", id)
    end
  end
  if ids[id] then
    ctx:fail(prefix .. "id", "duplicate panel id '%s' (panels[%d])", id, ids[id])
  end
  ids[id] = i
  return id
end

---A panel's accesskey: a key, of one panel only.
local function accesskey(ctx, v, prefix, keys)
  local k = ctx:expect(prefix .. "accesskey", v, "string", true)
  if k == "" then
    ctx:fail(prefix .. "accesskey", "an accesskey is a key, not empty")
  end
  if k and keys[k] then
    ctx:fail(prefix .. "accesskey", "accesskey '%s' is panels[%d]'s already", k, keys[k])
  end
  if k then
    keys[k] = prefix:match("%[(%d+)%]")
  end
  return k
end

---A group's or panel's `hidden`: a template over the arguments (true hides it), or a boolean.
local function hidden(ctx, v, path)
  v = nn(v)
  if v ~= nil and type(v) ~= "string" and type(v) ~= "boolean" then
    ctx:fail(path, "hidden is a template (true hides it) or a boolean")
  end
  return v
end

---One panel of the list (its prefix: where it is written), the top-level defaults merged
---under its own; its sheets read (config/include.lua: files of them).
local function panel(ctx, cfg, st, raw, prefix, section, src)
  local i = #cfg.panels + 1
  local listed = cfg.listed
  if listed then
    -- Inherited fields report the line of the top-level default.
    for path, p in pairs(ctx.pos) do
      if (path:match("^query%.") or path:match("^show%.")) and ctx.pos[prefix .. path] == nil then
        ctx.pos[prefix .. path] = p
      end
    end
  end
  local id = panel_id(ctx, listed, raw, i, prefix, st.ids)
  if cfg.sections[id] then
    ctx:fail(prefix .. "id", "'%s' is the id of a group", id)
  end
  cfg.panels[i] = {
    index = i,
    id = id,
    tabindex = listed and ctx:expect(prefix .. "tabindex", raw.tabindex, "integer", true) or nil,
    accesskey = listed and accesskey(ctx, raw.accesskey, prefix, st.keys) or nil,
    hidden = listed and hidden(ctx, raw.hidden, prefix .. "hidden") or nil,
    ["repeat"] = listed and ctx:expect(prefix .. "repeat", raw["repeat"], "string", true) or nil,
    section = section,
    prefix = prefix,
    raw = {
      database = nn(raw.database),
      query = M.merge(st.top_query, nn(raw.query)),
      show = M.merge(st.top_show, nn(raw.show)),
      style = listed and include.sheet(ctx, cfg, raw.style, prefix .. "style", src.dir, M.merge)
        or nil,
      keys = listed and include.sheet(ctx, cfg, raw.keys, prefix .. "keys", src.dir, M.merge)
        or nil,
      write = nn(raw.write),
      edit = nn(raw.edit), -- (renamed write: an error)
      columns = nn(raw.columns),
    },
  }
  return i
end

---The entries of a list (`panels:`, a group's `panels`): panels and groups (sections, HTML's
---<details>: `group` its id, `title`, `collapsed`, `hidden`, `style`, `keys`, its own
---`panels`), in order; an entry made from a template (`use`) or another dashboard's
---(`embed`: a group) as it is made (config/include.lua). `src`: the file they are written
---in ({ dir, templates }).
---@return table[] children { panel = index } | { section = id }
local function entries(ctx, cfg, st, list, path, section, src)
  if #list == 0 then
    ctx:fail(path, "%s must not be empty", path)
  end
  local out = {}
  for i, raw in ipairs(list) do
    local at = ("%s[%d]"):format(path, i)
    ctx:expect(at, raw, "map")
    local esrc = src
    for _ = 1, 16 do -- (a template of a template ...)
      if nn(raw.use) ~= nil then
        raw, esrc = include.use(ctx, cfg, raw, at, esrc, M.merge)
      elseif nn(raw.embed) ~= nil then
        raw, esrc = include.embed(ctx, cfg, raw, at, esrc, M.merge)
      else
        break
      end
    end
    if nn(raw.group) ~= nil then
      local id = ctx:expect(at .. ".group", raw.group, "string")
      if not id:match("^[%a_][%w_]*$") then
        ctx:fail(at .. ".group", "group id '%s' must be an identifier", id)
      end
      if st.ids[id] or cfg.sections[id] then
        ctx:fail(at .. ".group", "'%s' is the id of another panel or group", id)
      end
      local sec = {
        id = id,
        title = ctx:expect(at .. ".title", raw.title, "string", true) or id,
        collapsed = ctx:expect(at .. ".collapsed", raw.collapsed, "boolean", true) == true,
        hidden = hidden(ctx, raw.hidden, at .. ".hidden"),
        parent = section,
        prefix = at .. ".",
        raw = {
          style = include.sheet(ctx, cfg, raw.style, at .. ".style", esrc.dir, M.merge),
          keys = include.sheet(ctx, cfg, raw.keys, at .. ".keys", esrc.dir, M.merge),
        },
      }
      cfg.sections[id] = sec
      cfg.section_order[#cfg.section_order + 1] = id
      local list_ = ctx:expect(at .. ".panels", raw.panels, "list")
      sec.children = entries(ctx, cfg, st, list_, at .. ".panels", id, esrc)
      out[#out + 1] = { section = id }
    else
      out[#out + 1] = { panel = panel(ctx, cfg, st, raw, at .. ".", section, esrc) }
    end
  end
  return out
end

---The panels of `data`: `panels:` lists them (and groups of them), else the top level is
---the only one (the same dashboard, written shorter: only where things are written
---differs). Each gets the top-level query and show merged under its own; its database is
---its own (validators give it the top-level one when it has none). cfg.panels: every
---panel in order; cfg.tree: the top level's entries (panels, groups: cfg.sections).
local function panels(ctx, cfg, data)
  local st = {
    ids = {},
    keys = {},
    top_query = cfg.listed and nn(data.query) or nil,
    top_show = cfg.listed and nn(data.show) or nil,
  }
  cfg.sections, cfg.section_order = {}, {}
  local src = { dir = cfg.dir, templates = nn(data.templates) }
  if cfg.listed then
    cfg.tree = entries(ctx, cfg, st, ctx:expect("panels", data.panels, "list"), "panels", nil, src)
  else
    local raw = {
      query = nn(data.query),
      show = nn(data.show),
      write = nn(data.write),
      edit = nn(data.edit),
      columns = nn(data.columns),
    }
    cfg.tree = { { panel = panel(ctx, cfg, st, raw, "", nil, src) } }
  end
end

---The directories of `runtimepath:` (ARCHITECTURE.md#realms): relative to the config's
---directory, ~ expanded, dir/* every directory in dir; each a root with a lua/ (one written
---without * must have one).
---@return string[]
local function runtimepath(ctx, cfg, raw)
  local list = ctx:expect("runtimepath", raw, "list", true)
  local out, seen = {}, {}
  local function add(dir)
    if not seen[dir] then
      seen[dir] = true
      out[#out + 1] = dir
    end
  end
  for i, v in ipairs(list or {}) do
    local path = ("runtimepath[%d]"):format(i)
    local s = ctx:expect(path, v, "string")
    -- not expand(): it globs (a * against the working directory); normalize expands a
    -- leading ~ and drops ./ and ../, the * stays for dir/* below
    local dir = vim.fs.normalize(s)
    if not (dir:sub(1, 1) == "/" or dir:match("^%a:/")) then
      dir = vim.fs.joinpath(cfg.dir, dir)
    end
    dir = vim.fs.normalize(dir):gsub("/$", "")
    local each = dir:match("^(.*)/%*$")
    if each then
      for _, sub in ipairs(vim.fn.globpath(each, "*", false, true)) do
        sub = vim.fs.normalize(sub)
        if vim.fn.isdirectory(sub .. "/lua") == 1 then
          add(sub)
        end
      end
    elseif vim.fn.isdirectory(dir) == 0 then
      ctx:fail(path, "runtimepath: no directory %s", s)
    elseif vim.fn.isdirectory(dir .. "/lua") == 0 then
      ctx:fail(path, "runtimepath: %s has no lua/ directory", s)
    else
      add(dir)
    end
  end
  return out
end

---Read parsed YAML data: its structure and its runtimepath, no validator (M.validate).
---@param data any
---@param file string used in error messages
---@param positions table<string, {line: integer, col: integer}>?
---@return dbdash.Config
function M.structure(data, file, positions)
  local ctx = setmetatable({ file = file, pos = positions or {} }, Ctx)
  if not map.is_map(data) then
    ctx:fail("", "config must be a mapping with database, query and show sections")
  end
  local cfg = {
    path = file,
    dir = vim.fs.dirname(file),
    positions = ctx.pos,
    listed = nn(data.panels) ~= nil,
    raw = data,
    panels = {},
    included = {},
    reading = { file },
  }
  cfg.runtimepath = runtimepath(ctx, cfg, data.runtimepath)
  -- the dashboard's sheets (files of them: config/include.lua)
  map.set(data, "style", include.sheet(ctx, cfg, data.style, "style", cfg.dir, M.merge))
  map.set(data, "keys", include.sheet(ctx, cfg, data.keys, "keys", cfg.dir, M.merge))
  panels(ctx, cfg, data)
  return cfg
end

---Errors of the config phase as a return value; anything else is a bug and goes on.
local function catch(fn, ...)
  local ok, res = pcall(fn, ...)
  if not ok then
    local e = res ---@type any (the error)
    if type(e) == "table" and e.phase then
      return nil, res
    end
    error(res, 0)
  end
  return res
end

---Read a config file: its YAML, structure and runtimepath (no code runs).
---@param path string
---@return dbdash.Config? cfg, {phase: string, message: string}? err
function M.read(path)
  path = vim.fs.normalize(vim.fn.fnamemodify(path, ":p"))
  local data, pos = yaml.parse_file(path)
  if data == nil and pos then
    local where = pos.line > 0 and (":%d:%d"):format(pos.line, pos.col) or ""
    return nil, { phase = "config", message = ("%s%s: %s"):format(path, where, pos.message) }
  end
  return catch(M.structure, data, path, pos)
end

---Validate a config read by M.read in `realm` (cfg.realm): every validator of the realm on
---the whole config.
---@param cfg dbdash.Config
---@param realm dbdash.Realm
---@return dbdash.Config? cfg, {phase: string, message: string}? err
function M.validate(cfg, realm)
  return catch(function()
    cfg.realm = realm
    local ctx = setmetatable({ file = cfg.path, pos = cfg.positions, realm = realm }, Ctx)
    require("dbdash.config.validators").run(cfg, ctx)
    return cfg
  end)
end

---Load a config file without asking (completion, tools, tests): read it, then validate it
---in its realm; its runtimepath's directories only when they need no trust or are trusted
---(nothing of theirs runs otherwise: a type or driver of theirs is then unknown).
---@param path string
---@return dbdash.Config? cfg, {phase: string, message: string}? err
function M.load(path)
  local cfg, err = M.read(path)
  if not cfg then
    return nil, err
  end
  local dirs, hashes = {}, nil
  if #cfg.runtimepath > 0 then
    local trust = require("dbdash.trust")
    local files = trust.collect(cfg.path, cfg)
    if not trust.required(cfg.path) then
      dirs = cfg.runtimepath
    elseif trust.state(cfg.path, files) == "allowed" then
      dirs, hashes = cfg.runtimepath, trust.hashes(files)
    end
  end
  return M.validate(cfg, require("dbdash.util.realm").new(dirs, hashes))
end

return M
