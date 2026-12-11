-- [dashboard] (config/types.lua): what every dashboard and every panel has: the top-level
-- title, description and interval (a refresh of every panel); each panel's query (sql,
-- transform, autoescape, max_rows, timeout; a driver may leave sql out) and its show's
-- common fields (title, description, interval, args_show, refresh_hidden); its write
-- (write.handler); fields of one chart are not top-level defaults when there are panels.
-- Also the intervals (at least a second) and refresh_hidden (not for a source that sends
-- data).
local map = require("dbdash.util.map")
local nn = require("dbdash.util.null").nn

-- Values a config does not set come from setup({ defaults = ... }).
local DEFAULTS = setmetatable({}, {
  __index = function(_, k)
    local options = require("dbdash.options")
    if k == "interval" then
      return options.default_ms("interval")
    end
    return options.current.defaults[k]
  end,
})

-- Fields that describe one chart: with panels they cannot be top-level defaults.
local PANEL_ONLY = {
  query = { sql = true, transform = true, args = true },
  show = {
    type = true,
    title = true,
    subtitle = true,
    description = true,
    x_label = true,
    y_label = true,
  },
}

-- Fields that are gone, and what is written instead (an error says it).
local RETIRED = {
  show = {
    time_format = "times are a result's dates and datetimes: a query.transform makes "
      .. "other values so (:help dbdash-chart-time-axes)",
    column_list = "a panel's columns are `columns: { <name>: { label, width, ... } }` "
      .. "(alias is label; hidden: true leaves one out) (:help dbdash-columns)",
    filters = "a column's filter is `columns: { <name>: { filter: args.<name> } }` "
      .. "(:help dbdash-columns)",
    delta_reference = "a value column's (stat, bullet): `columns: { <name>: { role: value, "
      .. "delta_reference: ... } }` (:help dbdash-chart-stat)",
    delta_colors = "a value column's (stat, bullet): `columns: { <name>: { role: value, "
      .. "delta_colors: ... } }` (:help dbdash-chart-stat)",
  },
}

local RENAMED_EDIT = "edit is renamed write: { table, handler, insert, delete, autocommit, "
  .. "confirm }; a row's key is its columns of `key: true` (:help dbdash-write)"

---A panel's retired fields (top-level defaults too, merged into it) are errors.
local function retired(ctx, p)
  if nn(p.raw.edit) ~= nil then
    ctx:fail(p.prefix .. "edit", "%s", RENAMED_EDIT)
  end
  for section, fields in pairs(RETIRED) do
    local m = nn(p.raw[section])
    for k, instead in pairs(type(m) == "table" and fields or {}) do
      ---@cast m table
      if nn(m[k]) ~= nil then
        ctx:fail(("%s%s.%s"):format(p.prefix, section, k), "%s.%s is gone: %s", section, k, instead)
      end
    end
  end
end

local function panel_only(section, key)
  return PANEL_ONLY[section][key]
    or (section == "show" and type(key) == "string" and key:match("_columns?$") ~= nil)
end

---With panels, the top-level query and show are defaults: fields of one chart are not.
local function check_defaults(ctx, top_query, top_show)
  for section, m in pairs({ query = top_query, show = top_show }) do
    for k in map.pairs(m or map.new()) do
      if panel_only(section, k) then
        local hint = (section == "query" and k == "args")
            and "; shared arguments go in the top-level args"
          or ""
        ctx:fail(
          ("%s.%s"):format(section, k),
          "'%s.%s' belongs to one panel; with panels, set it in each panel%s",
          section,
          k,
          hint
        )
      end
    end
  end
end

---The dashboard-wide fields: interval, title, description.
local function dashboard_fields(ctx, cfg, data)
  cfg.refresh_all = ctx:duration("interval", nn(data.interval))
  if cfg.refresh_all and cfg.refresh_all < 1000 then
    ctx:fail("interval", "interval must be at least 1s")
  end
  cfg.title = ctx:expect("title", data.title, "string", true)
  -- The dashboard's description: a template rendered as Markdown (:DbDashDescribe).
  cfg.description = ctx:expect("description", data.description, "string", true)
  cfg.description_line = (ctx.pos["description"] or {}).line or 1
end

---A panel's query: what the driver runs (webhook:// has no request; http(s):// needs its
---curl command, `curl` alone being a GET of the URL).
---@return dbdash.ConfigQuery
local function query(ctx, p)
  local prefix = p.prefix
  local optional = require("dbdash.db").driver(p.database.type, ctx.realm).query_optional
  local q = p.raw.query
  -- a chart that may have no query (a form): without one, nothing runs (`none`)
  local show = nn(p.raw.show)
  local tname = type(show) == "table" and nn(show.type) or nil
  local chart = type(tname) == "string" and require("dbdash.render.registry").type(tname, ctx.realm)
  local none = nn(q) == nil and chart and chart.query_optional and not optional
  if (optional or none) and nn(q) == nil then
    q = map.new()
  end
  q = ctx:expect(prefix .. "query", q, "map")
  local sql = ctx:expect(prefix .. "query.sql", q.sql, "string", optional or none) or ""
  local sp = ctx.pos[prefix .. "query.sql"]
  local transform = ctx:expect(prefix .. "query.transform", q.transform, "string", true)
  local tp = ctx.pos[prefix .. "query.transform"]
  local autoescape = ctx:expect(prefix .. "query.autoescape", q.autoescape, "boolean", true)
  return {
    sql = sql,
    sql_line = sp and sp.line or 1,
    transform = transform,
    transform_line = tp and tp.line or 1,
    autoescape = autoescape == true,
    max_rows = ctx:expect(prefix .. "query.max_rows", q.max_rows, "integer", true)
      or DEFAULTS.max_rows,
    timeout = ctx:duration(prefix .. "query.timeout", q.timeout),
    args = p.args, -- its own arguments ([args])
    none = none or nil,
  }
end

---A panel's write: how its changes are written (ARCHITECTURE.md#events): `table` (the
---table its rows are of), `insert` and `delete` (rows may be added, deleted: default true),
---`autocommit` (each change written at once: default true), `confirm` (a dialog shows a
---write first), `handler` (Lua given `changes`, a list of operations, instead of
---db.write). Its `key` is the panel's columns of `key: true` ([chart] sets it).
local function write(ctx, p)
  local path = p.prefix .. "write"
  local e = ctx:expect(path, p.raw.write, "map", true)
  if not e then
    return nil
  end
  if nn(e.key) ~= nil then
    ctx:fail(
      path .. ".key",
      "write.key is gone: a row's key is its columns of `key: true` "
        .. "(columns: { id: { key: true } })"
    )
  end
  local tbl = ctx:expect(path .. ".table", e.table, "string", true)
  local insert = ctx:expect(path .. ".insert", e.insert, "boolean", true)
  local delete = ctx:expect(path .. ".delete", e.delete, "boolean", true)
  local autocommit = ctx:expect(path .. ".autocommit", e.autocommit, "boolean", true)
  local confirm = ctx:expect(path .. ".confirm", e.confirm, "boolean", true)
  local handler = ctx:expect(path .. ".handler", e.handler, "string", true)
  local hp = ctx.pos[path .. ".handler"]
  return {
    table = tbl,
    insert = insert ~= false,
    delete = delete ~= false,
    autocommit = autocommit ~= false,
    confirm = confirm == true,
    handler = handler,
    handler_line = hp and hp.line or 1,
  }
end

---A panel's show: every field kept (a chart type reads its own), the common ones
---normalized in place.
local function show(ctx, s, top_interval, prefix)
  s = ctx:expect(prefix .. "show", s, "map", true) or map.new()
  local out = map.new()
  for k, v in map.pairs(s) do
    map.set(out, k, v)
  end
  out.title = ctx:expect(prefix .. "show.title", s.title, "string", true) or ""
  out.description = ctx:expect(prefix .. "show.description", s.description, "string", true)
  out.description_line = (ctx.pos[prefix .. "show.description"] or {}).line or 1
  -- show.interval (the panel's, else the top-level show.interval), else the top-level
  -- interval, else setup's default.
  out.interval = ctx:duration(prefix .. "show.interval", nn(s.interval))
    or ctx:duration("interval", top_interval)
    or DEFAULTS.interval
  if nn(s.interval) == nil and top_interval ~= nil then
    -- the top-level interval's line for the panel's
    ctx.pos[prefix .. "show.interval"] = ctx.pos["interval"]
  end
  if out.interval < 1000 then
    ctx:fail(prefix .. "show.interval", "interval must be at least 1s")
  end
  local as = nn(s.args_show)
  if as ~= nil and type(as) ~= "boolean" then
    local ok = map.is_list(as)
    for _, n in ipairs(ok and as or {}) do
      ok = ok and type(n) == "string"
    end
    if not ok then
      ctx:fail(
        prefix .. "show.args_show",
        "args_show must be true, false or a list of argument names"
      )
    end
  end
  out.args_show = as or false
  out.refresh_hidden = ctx:expect(
    prefix .. "show.refresh_hidden",
    s.refresh_hidden,
    "boolean",
    true
  ) == true
  return out
end

---Arguments a panel's query reads: query.sql, query.transform and the files they import.
---@return table<string, boolean> names, boolean all
local function used_args(dir, q)
  local trust = require("dbdash.trust")
  local arg_refs = require("dbdash.args").arg_refs
  local used, all = {}, false
  local seen = {}
  local function scan(text)
    local names, a = arg_refs(text)
    all = all or a
    for n in pairs(names) do
      used[n] = true
    end
  end
  for _, text in ipairs({ q.sql or "", q.transform or "" }) do
    scan(text)
    for _, f in ipairs(trust.reachable(dir, text, seen)) do
      scan(f.text)
    end
  end
  return used, all
end

---The args_show line: the listed names, or (true) the arguments the panel reads.
local function shown_args(ctx, cfg, p)
  local by_name = {}
  for _, s in ipairs(p.visible_args) do
    by_name[s.name] = s
  end
  local as = p.show.args_show
  p.shown_args = {}
  if type(as) == "table" then
    for i, name in ipairs(as) do
      local s = by_name[name]
      if not s then
        ctx:fail(("%sshow.args_show[%d]"):format(p.prefix, i - 1), "unknown argument '%s'", name)
      end
      p.shown_args[#p.shown_args + 1] = s
    end
  elseif as == true then
    local used, all = used_args(cfg.dir, p.query)
    for _, s in ipairs(p.visible_args) do
      if s.show and (all or used[s.name] or s.panel == p.index) then
        p.shown_args[#p.shown_args + 1] = s
      end
    end
  end
end

---A `hidden` template compiles.
local function hidden(ctx, v, path)
  if type(v) == "string" then
    local ok, e = pcall(require("dbdash.template").compile, v)
    if not ok then
      ctx:fail(path, "hidden: %s", type(e) == "table" and rawget(e, "message") or tostring(e))
    end
  end
end

local M = {
  name = "dashboard",
  checks = "the top-level fields, each panel's query and show's common fields, intervals",
  after = { "db", "args" },
  validate = function(cfg, ctx)
    local data = cfg.raw
    dashboard_fields(ctx, cfg, data)
    if cfg.listed and nn(data.edit) ~= nil then
      ctx:fail("edit", "%s", RENAMED_EDIT)
    end
    for _, k in ipairs({ "write", "columns" }) do
      if cfg.listed and nn(data[k]) ~= nil then
        ctx:fail(k, "'%s' belongs to one panel; with panels, set it in each panel", k)
      end
    end
    if cfg.listed then
      check_defaults(
        ctx,
        ctx:expect("query", data.query, "map", true),
        ctx:expect("show", data.show, "map", true)
      )
    end
    local top_interval = nn(data.interval)
    for _, p in ipairs(cfg.panels) do
      retired(ctx, p)
      p.query = query(ctx, p)
      p.show = show(ctx, p.raw.show, top_interval, p.prefix)
      p.write = write(ctx, p)
      p.show.write = p.write -- (how its rows are written: a chart type reads it)
      p.follows_global = cfg.refresh_all ~= nil and p.show.interval >= cfg.refresh_all
      if
        p.show.refresh_hidden and require("dbdash.db").driver(p.database.type, ctx.realm).produce
      then
        ctx:fail(
          p.prefix .. "show.refresh_hidden",
          "refresh_hidden does not apply to %s:// (push sources keep receiving while hidden)",
          p.database.type
        )
      end
      shown_args(ctx, cfg, p)
      hidden(ctx, p.hidden, p.prefix .. "hidden")
      if p["repeat"] then -- an argument of the panel (dashboard/repeat.lua)
        local known = vim.tbl_map(function(s)
          return s.name
        end, p.visible_args)
        if not vim.tbl_contains(known, p["repeat"]) then
          ctx:fail(
            p.prefix .. "repeat",
            "unknown argument '%s' (known: %s)",
            p["repeat"],
            table.concat(known, ", ")
          )
        end
      end
    end
    for _, id in ipairs(cfg.section_order) do
      local s = cfg.sections[id]
      hidden(ctx, s.hidden, s.prefix .. "hidden")
    end
  end,
}

return M
