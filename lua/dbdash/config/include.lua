-- What a config takes from other files (ARCHITECTURE.md#startup-and-configuration), as the
-- structure is read (config.lua; no field's meaning): paths are relative to the file that
-- names them, a file that includes itself is an error, every file read is recorded
-- (cfg.included: trust hashes them, they run as the config does).
--   style, keys    a sheet, or a file of one, or a list of them merged in order (HTML's
--                  <link rel=stylesheet>): the dashboard's, a group's, a panel's
--   use, with      an entry (a panel or a group) made from a template (HTML's <template>):
--                  `use: file#name` (or "#name": the file's own) names one of a file's
--                  `templates:`; each { slot: name, default } in it is `with`'s value of
--                  that name (HTML's <slot>); the entry's other fields merge over it
--   embed          a group of another dashboard's panels (HTML's <iframe>): its panels with
--                  its defaults (database, query, show), its style and keys the group's,
--                  its arguments added where this one has none of the name; ids prefixed
--                  by the group's
local map = require("dbdash.util.map")
local nn = require("dbdash.util.null").nn

local M = {}

---An absolute path of `name` written in a file of `dir`.
function M.resolve(name, dir)
  local p = vim.fs.normalize(name)
  if not (p:sub(1, 1) == "/" or p:match("^%a:/")) then
    p = vim.fs.joinpath(dir, p)
  end
  return vim.fs.normalize(p)
end

---Read a YAML file named at `path` (in a file of `dir`; `chain`: the files that included
---the one naming it): its data and where it is.
---@return any data, string file, string dir
function M.read(ctx, cfg, name, dir, path, chain)
  if type(name) ~= "string" or name == "" then
    ctx:fail(path, "a file name")
  end
  local file = M.resolve(name, dir)
  for _, f in ipairs(vim.list_extend(vim.list_slice(cfg.reading or {}), chain or {})) do
    if f == file then
      ctx:fail(path, "%s includes itself", name)
    end
  end
  local data, err = require("dbdash.yaml").parse_file(file)
  if data == nil and err then
    local where = err.line > 0 and (":%d:%d"):format(err.line, err.col) or ""
    ctx:fail(path, "%s%s: %s", file, where, err.message)
  end
  if not vim.tbl_contains(cfg.included, file) then
    cfg.included[#cfg.included + 1] = file
  end
  return data, file, vim.fs.dirname(file)
end

---Run `fn` while `file` is being read (what it includes may not include it).
function M.within(cfg, file, fn)
  cfg.reading = cfg.reading or {}
  table.insert(cfg.reading, file)
  local ok, res = pcall(fn)
  table.remove(cfg.reading)
  if not ok then
    error(res, 0)
  end
  return res
end

---A sheet as written (a mapping), a file of one, or a list of those merged in order.
---@return table? the sheet (selector -> declarations)
function M.sheet(ctx, cfg, v, path, dir, merge)
  v = nn(v)
  if v == nil or map.is_map(v) then
    return v
  end
  if type(v) == "string" then
    local data, file, fdir = M.read(ctx, cfg, v, dir, path)
    return M.within(cfg, file, function()
      return M.sheet(ctx, cfg, data, path, fdir, merge)
    end)
  end
  if type(v) ~= "table" then
    ctx:fail(path, "a sheet, a file of one, or a list of them")
  end
  local out
  for i, x in ipairs(v) do
    out = merge(out, M.sheet(ctx, cfg, x, ("%s[%d]"):format(path, i - 1), dir, merge))
  end
  return out
end

---A template's value with its slots filled from `with`.
local function fill(ctx, v, with, path)
  if map.is_map(v) then
    local slot = nn(v.slot)
    if slot ~= nil and #map.keys(v) <= 2 and (#map.keys(v) == 1 or nn(v.default) ~= nil) then
      local x = with and nn(with[slot])
      if x == nil then
        x = nn(v.default)
      end
      if x == nil then
        ctx:fail(path, "the template's slot '%s' needs a value (with: { %s: ... })", slot, slot)
      end
      return x
    end
    local out = map.new()
    for k, x in map.pairs(v) do
      map.set(out, k, fill(ctx, x, with, path))
    end
    return out
  elseif type(v) == "table" then
    local out = {}
    for i, x in ipairs(v) do
      out[i] = fill(ctx, x, with, path)
    end
    return out
  end
  return v
end

---An entry made from a template (`use`, `with`), the entry's other fields merged over it;
---and the file its own `use`s are relative to.
---@return table entry, table src { dir, templates }
function M.use(ctx, cfg, raw, path, src, merge)
  local use = nn(raw.use)
  if type(use) ~= "string" or not use:find("#", 1, true) then
    ctx:fail(path .. ".use", 'a template: "file.yaml#name" or "#name"')
  end
  ---@cast use string
  local file, name = use:match("^(.-)#(.+)$")
  file = file or ""
  if (src.depth or 0) >= 16 then
    ctx:fail(path .. ".use", "templates use each other too deep (a template using itself?)")
  end
  local templates, tsrc = src.templates, vim.tbl_extend("force", {}, src)
  if file ~= "" then
    local data, abs, dir = M.read(ctx, cfg, file, src.dir, path .. ".use", src.chain)
    templates = map.is_map(data) and nn(data.templates) or nil
    tsrc = { dir = dir, templates = templates, chain = vim.list_extend({ abs }, src.chain or {}) }
  end
  tsrc.depth = (src.depth or 0) + 1
  local t = templates and nn(templates[name])
  if not map.is_map(t) then
    ctx:fail(path .. ".use", "no template '%s' in %s", name, file ~= "" and file or "this file")
  end
  local with = nn(raw.with)
  if with ~= nil and not map.is_map(with) then
    ctx:fail(path .. ".with", "a mapping of slots to values")
  end
  local own = map.new()
  for k, v in map.pairs(raw) do
    if k ~= "use" and k ~= "with" then
      map.set(own, k, v)
    end
  end
  return merge(fill(ctx, t, with, path), own), tsrc
end

---Prefix the ids of embedded entries (panels and groups) by the group's.
local function prefixed(list, prefix)
  local out = {}
  for i, e in ipairs(list) do
    if map.is_map(e) then
      local c = map.new()
      for k, v in map.pairs(e) do
        map.set(c, k, v)
      end
      for _, k in ipairs({ "id", "group" }) do
        if type(nn(e[k])) == "string" then
          map.set(c, k, prefix .. "_" .. e[k])
        end
      end
      if type(nn(e.panels)) == "table" then
        map.set(c, "panels", prefixed(e.panels, prefix))
      end
      out[i] = c
    else
      out[i] = e
    end
  end
  return out
end

---The group an `embed` entry is: the other dashboard's panels (its defaults merged into
---each), its style and keys under the entry's, its arguments added to `data`'s; and the
---file its own `use`s are relative to.
---@return table group, table src
function M.embed(ctx, cfg, raw, path, src, merge)
  local data, file, dir = M.read(ctx, cfg, nn(raw.embed), src.dir, path .. ".embed", src.chain)
  if not map.is_map(data) then
    ctx:fail(path .. ".embed", "%s is not a dashboard (a mapping)", file)
  end
  local id = nn(raw.group)
    or vim.fn.fnamemodify(file, ":t:r"):gsub("[^%w_]", "_"):gsub("^(%d)", "_%1")
  local list = nn(data.panels)
  if list == nil then
    list = { map.new() }
    for _, k in ipairs({ "query", "show", "write", "columns" }) do
      map.set(list[1], k, nn(data[k]))
    end
  elseif type(list) ~= "table" then
    ctx:fail(path .. ".embed", "%s: panels is a list", file)
  end
  -- its defaults into each of its panels (a group's too)
  local function defaults(entries)
    local out = {}
    for i, e in ipairs(entries) do
      if map.is_map(e) and nn(e.panels) ~= nil and nn(e.group) ~= nil then
        local c = merge(map.new(), e)
        map.set(c, "panels", defaults(e.panels))
        out[i] = c
      elseif map.is_map(e) and nn(e.use) == nil and nn(e.embed) == nil then
        local c = merge(map.new(), e)
        map.set(c, "query", merge(nn(data.query), nn(e.query)))
        map.set(c, "show", merge(nn(data.show), nn(e.show)))
        map.set(c, "database", nn(e.database) or nn(data.database))
        out[i] = c
      else
        out[i] = e
      end
    end
    return out
  end
  local group = map.new()
  map.set(group, "group", id)
  map.set(group, "title", nn(raw.title) or nn(data.title) or id)
  for _, k in ipairs({ "collapsed", "hidden" }) do
    map.set(group, k, nn(raw[k]))
  end
  for _, k in ipairs({ "style", "keys" }) do -- the entry's over the dashboard's
    local theirs = M.sheet(ctx, cfg, nn(data[k]), path .. ".embed", dir, merge)
    local own = M.sheet(ctx, cfg, nn(raw[k]), path .. "." .. k, src.dir, merge)
    map.set(group, k, merge(theirs, own))
  end
  map.set(group, "panels", prefixed(defaults(list), id))
  -- its arguments: those this dashboard has none of the name of
  local mine = nn(cfg.raw.args)
  local names = {}
  for _, a in ipairs(type(mine) == "table" and mine or {}) do
    if map.is_map(a) and type(nn(a.name)) == "string" then
      names[a.name] = true
    end
  end
  local added = type(mine) == "table" and vim.list_slice(mine) or {}
  for _, a in ipairs(type(nn(data.args)) == "table" and data.args or {}) do
    if map.is_map(a) and type(nn(a.name)) == "string" and not names[a.name] then
      added[#added + 1] = a
      names[a.name] = true
    end
  end
  if #added > 0 then
    map.set(cfg.raw, "args", added)
  end
  return group,
    {
      dir = dir,
      templates = nn(data.templates),
      chain = vim.list_extend({ file }, src.chain or {}),
      depth = (src.depth or 0) + 1,
    }
end

return M
