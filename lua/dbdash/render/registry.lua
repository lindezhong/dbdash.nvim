-- Registry of render implementations by "category/name" (:help dbdash-styles):
--   chart/<type>/<renderer>, canvas/<name>, ticks/<name>, frame/<name>, palette/<name>
-- Built-ins load on demand; setup({ register = {...} }) adds or replaces entries (a
-- renderer of a chart type, a canvas, ...). Chart types themselves are directories, found
-- in a realm (util/realm.lua: a config's own, then Neovim's runtimepath), with their
-- renderers; what a realm has found is kept for it (M.types).
local M = {}

local items = {}

---The tick algorithm of charts that name none (setup ticks).
M.ticks = "nice"

local MODULES = {
  chart = "dbdash.render.charts.",
  canvas = "dbdash.render.canvas.",
  ticks = "dbdash.render.ticks.",
  frame = "dbdash.render.frame.",
  palette = "dbdash.render.palette.",
}

-- Chart types are directories (ARCHITECTURE.md#extending): render/charts/<type>/init.lua
-- on a realm's path, built-in, the user's or a config's, found by their path.
local TYPE_DIR = "lua/dbdash/render/charts/%s/init.lua"

---@class dbdash.render.Found
---@field types table<string, dbdash.render.ChartType>? every chart type, once found
---@field added table<string, dbdash.render.ChartType> stand-ins of tests (M.add)
---@field renderers table<string, table> chart/<type>/<renderer> loaded in the realm
---@field css dbdash.css.Extra? what its documents have of its types
---@field keys { rules: dbdash.css.KeyRule[], actions: table<string, true> }? its types'
---  keys and the names of the actions of its documents

local found = setmetatable({}, { __mode = "k" }) ---@type table<dbdash.Realm, dbdash.render.Found>

---@param realm dbdash.Realm
---@return dbdash.render.Found
local function of(realm)
  assert(realm, "registry: no realm")
  local f = found[realm]
  if not f then
    f = { added = {}, renderers = {} }
    found[realm] = f
  end
  return f
end

---@class dbdash.render.ChartType
---@field renderers string[] its renderers (charts/<type>/<name>.lua), the first the default
---@field canvas string? a canvas chart's default canvas
---@field parts dbdash.render.ChartParts its content as DOM (render/content builds it with it)
---@field style table<string, table>? the default style of its parts (the UA sheet's)
---@field properties table<string, dbdash.css.Property>? its custom properties (--name),
---  registered with css
---@field highlights table<string, table>? its highlight groups (name -> attributes), base
---  groups of css (default=true)
---@field levels (fun(rs: dbdash.db.ResultSet, show: table): table<string, table>)? what its
---  thresholds reach in a result, by source (render/thresholds.lua)
---@field track (fun(rs: dbdash.db.ResultSet, show: table): any, integer?)? a value of each
---  result its panel keeps, and how many (ctx.history of its renderers)
---@field args (fun(show: table): dbdash.ArgSpec[])? the arguments a chart of it defines
---  (a table's page and filters): its panel's own, unless the panel or the config declares
---  one of the name (args/validate.lua)
---@field paging (fun(show: table): dbdash.render.Paging?)? its pages: the argument of the
---  page, the size, a count query (dashboard/panel.lua runs it, rs.paging tells)
---@field query_optional boolean? its panels may have no query (a form): their result is
---  empty, nothing runs
---@field keys table<string, table>? its default key sheet (the UA origin's; css/keys.lua)
---@field actions table<string, fun(ev: dbdash.events.Event)>? its actions by name: listeners
---  of the `action` event on its charts' nodes (ARCHITECTURE.md#events)
---@field roles table<string, dbdash.RoleSpec>? the parts its columns play (columns/init.lua)
---@field role_sets string[][]? alternatives of roles, one of which must be there whole
---@field column_props table<string, any>? the properties of its columns only it reads

---@class dbdash.RoleSpec
---@field required boolean|(fun(show: table): boolean)|nil needed (by the show: a function)
---@field multi boolean? several columns may have it
---@field of boolean? it belongs to another column (`of`: an error bar's series)

---@class dbdash.render.Paging
---@field page string the argument of the page number (1 the first)
---@field size integer|string rows per page, or the argument of it
---@field count string? a query of the same arguments: its first value the rows of all pages
---@field count_line integer? its line in the config

---@class dbdash.render.ChartParts
---@field key fun(show: table): table the show fields the content depends on
---@field build fun(chart: dbdash.dom.Node, rs: dbdash.db.ResultSet, show: table): dbdash.dom.Node?

local function check_type(name, t)
  if type(t) ~= "table" or type(t.renderers) ~= "table" or not t.renderers[1] then
    error(("chart type %s: needs renderers (a list, the first the default)"):format(name), 0)
  end
  if
    type(t.parts) ~= "table"
    or type(t.parts.build) ~= "function"
    or type(t.parts.key) ~= "function"
  then
    error(("chart type %s: needs parts { key, build }"):format(name), 0)
  end
  for _, field in ipairs({ "style", "properties", "highlights", "keys", "actions" }) do
    if t[field] ~= nil and type(t[field]) ~= "table" then
      error(("chart type %s: %s must be a table"):format(name, field), 0)
    end
  end
  for _, field in ipairs({ "levels", "track", "args", "paging" }) do
    if t[field] ~= nil and type(t[field]) ~= "function" then
      error(("chart type %s: %s must be a function"):format(name, field), 0)
    end
  end
end

---Highlight groups of chart type `name` are named after it (DbDash<Type>...): Neovim's
---groups are global, one set for every realm.
local function check_groups(name, t)
  local prefix = "DbDash" .. name:sub(1, 1):upper() .. name:sub(2):gsub("[_-](%w)", string.upper)
  for group in pairs(t.highlights or {}) do
    if not vim.startswith(group, prefix) then
      error(
        ("chart type %s: highlight group %s must be named %s..."):format(name, group, prefix),
        0
      )
    end
  end
end

---Every chart type of `realm` (found once for it): the directories on its path, its config's
---first (a type of its own hides one of the same name), and stand-ins of tests.
---@param realm dbdash.Realm
---@return table<string, dbdash.render.ChartType>
function M.types(realm)
  local f = of(realm)
  if not f.types then
    local types = {}
    for _, file in ipairs(realm:get_runtime_file(TYPE_DIR:format("*"), true)) do
      local name = vim.fs.basename(vim.fs.dirname(file))
      if not types[name] then
        local t = realm:require("dbdash.render.charts." .. name)
        check_type(name, t)
        check_groups(name, t)
        types[name] = t
      end
    end
    for name, t in pairs(f.added) do
      types[name] = t
    end
    f.types = types
  end
  return f.types
end

---Add a chart type to `realm` (a stand-in of a test), as if found in it.
---@param name string
---@param t dbdash.render.ChartType
---@param realm dbdash.Realm
function M.add(name, t, realm)
  check_type(name, t)
  local f = of(realm)
  f.added[name] = t
  f.types, f.css, f.keys = nil, nil, nil
end

---A chart type of `realm` by name; nil when there is none.
---@param realm dbdash.Realm
---@return dbdash.render.ChartType?
function M.type(name, realm)
  return M.types(realm)[name]
end

---The names of the chart types of `realm`, sorted.
---@param realm dbdash.Realm
---@return string[]
function M.type_names(realm)
  local out = vim.tbl_keys(M.types(realm))
  table.sort(out)
  return out
end

---What the documents of `realm` have of its chart types (ARCHITECTURE.md#styles): the UA
---sheet (css/ua.lua and each type's style), their registered properties; their highlight
---groups are defined (Neovim's, global).
---@param realm dbdash.Realm
---@return dbdash.css.Extra
function M.css(realm)
  local f = of(realm)
  if not f.css then
    local types = M.types(realm)
    local names = vim.tbl_keys(types)
    table.sort(names)
    local ua = vim.deepcopy(require("dbdash.css.ua"))
    local props = {}
    local properties = require("dbdash.css.properties")
    for _, name in ipairs(names) do
      local t = types[name]
      for sel, decls in pairs(t.style or {}) do
        ua[sel] = decls
      end
      local ok, err = pcall(properties.define, t.properties or {}, props)
      if not ok then
        error(("chart type %s: %s"):format(name, err), 0)
      end
      require("dbdash.css.hl").add("chart/" .. name, t.highlights)
    end
    local keys = vim.tbl_keys(ua)
    table.sort(keys)
    f.css = {
      ua = assert(require("dbdash.css.parser").sheet(ua, keys)),
      properties = props,
      realm = realm,
    }
  end
  return f.css
end

---The key sheet of the documents of `realm` (the UA origin: the dashboard's defaults, then
---each type's keys) and every action name they know (the global ones and the types').
---@param realm dbdash.Realm
---@return { rules: dbdash.css.KeyRule[], actions: table<string, true> }
function M.keys(realm)
  local f = of(realm)
  if not f.keys then
    local ck = require("dbdash.css.keys")
    local sheet, order, actions = {}, {}, {}
    local function add(keys)
      local sels = vim.tbl_keys(keys)
      table.sort(sels)
      for _, sel in ipairs(sels) do
        if sheet[sel] == nil then
          order[#order + 1] = sel
          sheet[sel] = {}
        end
        for lhs, action in pairs(keys[sel]) do
          sheet[sel][lhs] = action
        end
      end
    end
    add(ck.defaults())
    for name in pairs(ck.GLOBAL) do
      actions[name] = true
    end
    for name in pairs(ck.DIALOG) do
      actions[name] = true
    end
    local types = M.types(realm)
    local names = vim.tbl_keys(types)
    table.sort(names)
    for _, name in ipairs(names) do
      add(types[name].keys or {})
      for a in pairs(types[name].actions or {}) do
        actions[a] = true
      end
    end
    local rules, err = ck.parse(sheet, order)
    if not rules then
      ---@cast err -nil
      error(("chart types' keys: %s: %s"):format(err.key, err.message), 0)
    end
    f.keys = { rules = rules, actions = actions }
  end
  return f.keys
end

-- Built-in names of the other categories, for completion and documentation.
---@type table<string, string[]>
M.BUILTIN = {
  canvas = { "braille", "quadrant", "block", "halfblock", "ascii" },
  ticks = { "nice", "linear" },
  frame = { "unicodeplots" },
  palette = { "theme", "tableau" },
}

-- What an implementation of each category provides (render/types.lua).
local REQUIRED = {
  chart = { render = "function" },
  canvas = { new = "function", px_per_char = "table" },
  ticks = { ticks = "function", limits = "function" },
  palette = { color = "function" },
  frame = { render = "function", plot_size = "function", apply_style = "function" },
}

---Raise unless `impl` provides what its category requires.
local function check(name, impl)
  local kind = name:match("^(%w+)/.+$")
  local required = kind and REQUIRED[kind]
  if not required then
    error(
      ("registry names are category/name with a category of %s, not %q"):format(
        table.concat(vim.tbl_keys(REQUIRED), ", "),
        name
      ),
      0
    )
  end
  if type(impl) ~= "table" then
    error(("%s must be a table, not a %s"):format(name, type(impl)), 0)
  end
  for field, want in pairs(required) do
    if type(impl[field]) ~= want then
      error(("%s needs %s (a %s)"):format(name, field, want), 0)
    end
  end
  if (kind == "chart" or kind == "canvas") and impl.name == nil then
    impl.name = name:match("([^/]+)$") -- its name in the registry
  end
end

---Register an implementation (built-in ones load on first use, checked the same way).
---@param name string e.g. "chart/bar/mine", "canvas/sextant"
---@param impl table what its category provides (render/types.lua)
function M.register(name, impl)
  check(name, impl)
  items[name] = impl
end

---Look up an implementation; nil when unknown. A chart type's renderer is found in `realm`
---(with its type: a config's own type has its own renderers); the other categories are
---the plugin's and setup's.
---@param realm dbdash.Realm?
function M.get(name, realm)
  local impl = items[name]
  if impl then
    return impl
  end
  local kind, rest = name:match("^(%w+)/(.+)$")
  local prefix = kind and MODULES[kind]
  if not prefix then
    return nil
  end
  local mod = prefix .. rest:gsub("/", ".")
  if kind == "chart" then
    assert(realm, "registry: a renderer is found in a realm")
    local f = of(realm)
    if f.renderers[name] then
      return f.renderers[name]
    end
    local file = "lua/" .. mod:gsub("%.", "/") .. ".lua"
    if #realm:get_runtime_file(file, false) == 0 then
      return nil
    end
    local res = realm:require(mod)
    check(name, res)
    f.renderers[name] = res
    return res
  end
  local ok, res = pcall(require, mod)
  if ok then
    check(name, res)
    items[name] = res
    return res
  end
  if type(res) == "string" and not res:find("module '" .. mod .. "' not found", 1, true) then
    error(res, 0)
  end
  return nil
end

---Registered and built-in names under a prefix ("chart/line/", "canvas/"); the chart
---types' renderers of `realm`.
---@param realm dbdash.Realm
function M.names(prefix, realm)
  local seen, out = {}, {}
  local function add(n)
    if vim.startswith(n, prefix) and not seen[n] then
      seen[n] = true
      out[#out + 1] = n:sub(#prefix + 1)
    end
  end
  for n in pairs(items) do
    add(n)
  end
  for t, def in pairs(M.types(realm)) do
    for _, r in ipairs(def.renderers) do
      add("chart/" .. t .. "/" .. r)
    end
  end
  for kind, list in pairs(M.BUILTIN) do
    for _, n in ipairs(list) do
      add(kind .. "/" .. n)
    end
  end
  table.sort(out)
  return out
end

---Effective renderer and canvas: the chart element's computed renderer / canvas (from
---style sheets: setup({ style }), the dashboard's, the panel's, :DbDashStyle), else the
---defaults of the type (its first renderer, its canvas).
---@param t string chart type
---@param computed table? computed style of the chart element
---@param realm dbdash.Realm where the type is found
---@return string renderer, string canvas
function M.resolve(t, computed, realm)
  computed = computed or {}
  local d = M.type(t, realm) or { renderers = {} }
  return computed.renderer or d.renderers[1] or "canvas", computed.canvas or d.canvas or "braille"
end

---Known names of a kind: "renderer" (of any chart type of `realm`), "canvas", "ticks",
---"palette", "frame".
---@param realm dbdash.Realm
---@return string[]
function M.known(kind, realm)
  if kind == "renderer" then
    local out = {}
    for t in pairs(M.types(realm)) do
      vim.list_extend(out, M.names("chart/" .. t .. "/", realm))
    end
    return out
  end
  return M.names(kind .. "/", realm)
end

return M
