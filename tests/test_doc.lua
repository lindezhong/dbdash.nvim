-- doc/dbdash.txt must stay complete: every command, template filter, test, global
---A realm of no directories: Neovim's runtimepath (util/realm.lua).
local function realm()
  return require("dbdash.util.realm").new()
end
-- and setup option is documented, help tags build, and lines fit in 78 columns.
-- doc/dbdash-schema.txt must match example/dbdash.schema.yaml, and doc/tags the help files
-- (make doc).
local eq = MiniTest.expect.equality
local T = MiniTest.new_set()

local DOC = table.concat(vim.fn.readfile("doc/dbdash.txt"), "\n")

local function missing(names, fmt)
  local out = {}
  for _, n in ipairs(names) do
    if not DOC:find(fmt:format(n), 1, true) then
      out[#out + 1] = n
    end
  end
  table.sort(out)
  return out
end

T["every user command has a help tag"] = function()
  vim.cmd("runtime plugin/dbdash.lua")
  local names = {}
  for name in pairs(vim.api.nvim_get_commands({})) do
    if name:match("^DbDash") or name == "Mksession" then
      names[#names + 1] = name
    end
  end
  eq(#names > 10, true)
  eq(missing(names, "*:%s*"), {})
end

T["every template filter, test and global is documented"] = function()
  require("dbdash.template")
  local R = require("dbdash.template.runtime")
  local names = {}
  for _, tbl in ipairs({ R.filters, R.tests, R.globals }) do
    for k in pairs(tbl) do
      names[#names + 1] = k
    end
  end
  eq(missing(names, "%s"), {})
  local methods = {}
  for _, fns in pairs(require("dbdash.template.methods").by_type) do
    for k in pairs(fns) do
      methods[#methods + 1] = k
    end
  end
  eq(missing(methods, "%s()"), {})
end

T["every setup option is documented"] = function()
  local names = {}
  for k, v in pairs(require("dbdash.options").DEFAULTS) do
    names[#names + 1] = k
    if type(v) == "table" and not vim.islist(v) then
      for sub in pairs(v) do
        names[#names + 1] = sub
      end
    end
  end
  table.insert(names, "height") -- nil by default, so not a key of DEFAULTS.defaults
  eq(missing(names, " %s = "), {})
end

T["every CSS property and element is documented and in the schema"] = function()
  local types = require("dbdash.render.registry").types(realm())
  local props = require("dbdash.css.properties").names(
    require("dbdash.render.registry").css(realm()).properties
  )
  local schema = table.concat(vim.fn.readfile("example/dbdash.schema.yaml"), "\n")
  local not_in_schema = {}
  for _, name in ipairs(props) do
    -- a custom property's name is quoted (YAML)
    local key = name:sub(1, 2) == "--" and ('"' .. name .. '"') or name
    if not schema:find("\n        " .. key .. ":", 1, true) then
      not_in_schema[#not_in_schema + 1] = name
    end
  end
  eq(not_in_schema, {})
  -- and the schema has no property the plugin does not have
  local def = require("dbdash.yaml").parse_file("example/dbdash.schema.yaml").definitions.style
  local stale = {}
  for name in pairs(def.additionalProperties.properties) do
    if not vim.tbl_contains(props, name) then
      stale[#stale + 1] = name
    end
  end
  eq(stale, {})
  -- the properties section of the help names each one
  local section = DOC:match("%*dbdash%-css%-properties%*(.-)%*dbdash%-rendering%*")
  local not_in_help = {}
  for _, name in ipairs(props) do
    if not section:find(name, 1, true) then
      not_in_help[#not_in_help + 1] = name
    end
  end
  eq(not_in_help, {})
  -- every element the default sheet styles is in the element tree of the help
  local elements = DOC:match("%*dbdash%-css%-elements%*(.-)%*dbdash%-css%-properties%*")
  local missing_el = {}
  local sheets = { require("dbdash.css.ua") }
  for _, t in pairs(types) do
    sheets[#sheets + 1] = t.style or {}
  end
  local selectors = {}
  for _, sheet in ipairs(sheets) do
    for sel in pairs(sheet) do
      selectors[sel] = true
    end
  end
  for sel in pairs(selectors) do
    for piece in (sel .. ","):gmatch("([^,]*),") do
      for tag in piece:gmatch("([%a][%w-]*)") do
        if not piece:find("%." .. vim.pesc(tag)) and not elements:find(tag, 1, true) then
          missing_el[#missing_el + 1] = tag
        end
      end
    end
  end
  eq(missing_el, {})
end

T["every highlight group is documented"] = function()
  require("dbdash.render.registry").css(realm()) -- the chart types' groups defined
  local section = DOC:match("%*dbdash%-highlights%*(.-)%*dbdash%-api%*")
  local missing_hl = {}
  for name in pairs(require("dbdash.css.hl").base()) do
    -- DbDashSeries1 ... DbDashSeries8 are written as a range
    if not section:find(name, 1, true) and not name:match("^DbDashSeries%d$") then
      missing_hl[#missing_hl + 1] = name
    end
  end
  table.sort(missing_hl)
  eq(missing_hl, {})
end

T["every chart type and every driver has its own section"] = function()
  local r = realm()
  local missing_tags = {}
  for _, t in ipairs(require("dbdash.render.registry").type_names(r)) do
    if not DOC:find("*dbdash-chart-" .. t .. "*", 1, true) then
      missing_tags[#missing_tags + 1] = "dbdash-chart-" .. t
    end
  end
  for _, name in ipairs(require("dbdash.db").names(r)) do
    if not DOC:find("*dbdash-" .. name .. "*", 1, true) then
      missing_tags[#missing_tags + 1] = "dbdash-" .. name
    end
  end
  eq(missing_tags, {})
end

---The show fields the chart types read (show.<name>, nn(show.<name>)), by the type whose
---directory reads them ("lib" for render/charts/lib).
local function chart_fields()
  local by = {}
  for _, f in ipairs(vim.fn.globpath("lua/dbdash/render/charts", "**/*.lua", false, true)) do
    local dir = f:gsub("\\", "/"):match("render/charts/([^/]+)/")
    local text = table.concat(vim.fn.readfile(f), "\n")
    for name in text:gmatch("show%.([%a_][%w_]*)") do
      by[name] = by[name] or {}
      by[name][dir] = true
    end
  end
  return by
end

---The properties of the schema's show definition.
local function schema_show()
  local schema = require("dbdash.yaml").parse_file("example/dbdash.schema.yaml")
  return schema.definitions.show.properties, schema.definitions.show
end

---A help section from its tag to the next section's ruler.
local function help_section(tag)
  local from = DOC:find("*" .. tag .. "*", 1, true)
  if not from then
    return ""
  end
  local to = DOC:find("\n%-%-%-%-%-%-%-%-%-%-", from) or #DOC
  return DOC:sub(from, to)
end

-- fields of every panel, or read outside the chart types (render, dashboard, config)
local SHARED = {
  type = true,
  title = true,
  subtitle = true,
  buttons = true, -- the title line's (dashboard/commit.lua)
  description = true,
  interval = true,
  refresh_hidden = true,
  args_show = true,
  write = true, -- the panel's write (dashboard/validate.lua, [chart]: its key)
  edits = true, -- its staged edits (Panel:show_config: dashboard/edits.lua)
  columns = true, -- the panel's columns (columns/init.lua: :help dbdash-columns)
  column_state = true, -- what of them its arguments set (Panel:column_state)
  collapsed = true, -- a table's groups, a tree's nodes closed, the view's (p.style)
  root = true, -- a tree's node drilled into, the view's (lib/tree.lua: p.style)
  focus = true, -- a graph's node focused, the view's (lib/links.lua: p.style)
  -- a form's view state (view/form.lua: p.style); its templates' values (view/lookups.lua)
  defaults = true,
  hints = true,
  empty_hint = true, -- (the row form's: view/row_form.lua)
  values = true,
  touched = true,
  checked = true,
  errors = true,
  lookups = true, -- the rows of a chart's queries (view/lookups.lua)
  history = true,
  status = true,
}

T["every show field a chart reads is in the schema and in its type's help section"] = function()
  local props = schema_show()
  local charts = DOC:match("%*dbdash%-charts%*(.-)%*dbdash%-templates%*")
  local shared_sections = help_section("dbdash-chart-numbers")
    .. help_section("dbdash-chart-axes")
    .. help_section("dbdash-chart-time-axes")
    .. help_section("dbdash-chart-series")
  local not_in_schema, not_in_help = {}, {}
  for name, dirs in pairs(chart_fields()) do
    if not props[name] and not SHARED[name] then
      not_in_schema[#not_in_schema + 1] = name
    end
    for dir in pairs(dirs) do
      -- a type's own section, or the sections every type shares (axes, series, time
      -- axes); lib's fields anywhere in the chapter
      local text = dir == "lib" and charts
        or (help_section("dbdash-chart-" .. dir) .. shared_sections)
      if not text:find(name, 1, true) then
        not_in_help[#not_in_help + 1] = dir .. ": " .. name
      end
    end
  end
  table.sort(not_in_schema)
  table.sort(not_in_help)
  eq(not_in_schema, {})
  eq(not_in_help, {})
end

T["the schema's show fields are all read by a chart (or are every panel's)"] = function()
  local read = chart_fields()
  local unread = {}
  for name in pairs(schema_show()) do
    if not read[name] and not SHARED[name] then
      unread[#unread + 1] = name
    end
  end
  table.sort(unread)
  eq(unread, {})
end

T["the charts' overview lists every type; each section names its renderers"] = function()
  local reg = require("dbdash.render.registry")
  local table_text = DOC:match("  type       shows(.-)\n\n")
  local not_listed, no_renderer = {}, {}
  for _, t in ipairs(reg.type_names(realm())) do
    if not table_text:find("\n  " .. t .. " ", 1, true) then
      not_listed[#not_listed + 1] = t
    end
    local text = help_section("dbdash-chart-" .. t)
    for _, r in ipairs(reg.type(t, realm()).renderers) do
      if not text:find("`" .. r .. "`", 1, true) then
        no_renderer[#no_renderer + 1] = t .. ": " .. r
      end
    end
  end
  eq(not_listed, {})
  eq(no_renderer, {})
end

T["the schema has no key twice in a mapping"] = function()
  local lines = vim.fn.readfile("example/dbdash.schema.yaml")
  local stack, dups = {}, {} -- per indentation: the keys seen in the open mapping
  local block -- the indentation of a block scalar's key (its text is not keys)
  for n, l in ipairs(lines) do
    local ind, key = l:match('^(%s*)"?([%w_%-$]+)"?:')
    if block and (l:match("^%s*$") or #l:match("^(%s*)") > block) then
      key = nil -- a line of a block scalar
    else
      block = nil
    end
    if key and l:match(":%s*[>|][-+]?%s*$") then
      block = #ind
    end
    if key and not l:match("^%s*#") and not l:match("^%s*%-") then
      local d = #ind
      for k in pairs(stack) do
        if k > d then
          stack[k] = nil
        end
      end
      stack[d] = stack[d] or {}
      if stack[d][key] then
        dups[#dups + 1] = ("%d: %s"):format(n, key)
      end
      stack[d][key] = true
    elseif l:match("^%s*%-") then
      local d = #l:match("^(%s*)")
      for k in pairs(stack) do
        if k > d then
          stack[k] = nil
        end
      end
    end
  end
  eq(dups, {})
end

---Draw `ty` with columns named `names` (6 rows of small integers); its first line if it
---says a column is missing or required, or the error.
local function draw_failure(ty, show, names)
  local cols = {}
  for _, name in ipairs(names) do
    cols[#cols + 1] = { name = name, type = "integer" }
  end
  local rows = {}
  for i = 1, 6 do
    local row = {}
    for k = 1, #cols do
      row[k] = (i * 7 + k * 3) % 11 + 1
    end
    if ty == "flame" or ty == "sunburst" or ty == "tree" then
      row[1] = "a;b" .. i
    end
    rows[i] = row
  end
  local rs = require("dbdash.db.resultset").new(cols, rows)
  local ok, out = pcall(require("dbdash.render").render, rs, show, { width = 60, height = 14 })
  local first = ok and out.lines[1] or tostring(out)
  if not ok or first:find("not found", 1, true) or first:find("required", 1, true) then
    return ty .. ": " .. first
  end
end

T["each chart type's roles and column properties are in its help section"] = function()
  local reg = require("dbdash.render.registry")
  local absent = {}
  for _, ty in ipairs(reg.type_names(realm())) do
    local t = assert(reg.type(ty, realm()))
    local text = help_section("dbdash-chart-" .. ty)
    local names = vim.list_extend(vim.tbl_keys(t.roles or {}), vim.tbl_keys(t.column_props or {}))
    if t.roles and not text:find("[Rr]oles") then
      absent[#absent + 1] = ty .. ": (no Roles)"
    end
    for _, name in ipairs(names) do
      if not text:find("%f[%w_]" .. vim.pesc(name) .. "%f[^%w_]") then
        absent[#absent + 1] = ty .. ": " .. name
      end
    end
  end
  table.sort(absent)
  eq(absent, {})
end

T["each chart type draws with just the columns of its required roles"] = function()
  local reg = require("dbdash.render.registry")
  local failed = {}
  for _, ty in ipairs(reg.type_names(realm())) do
    local t = assert(reg.type(ty, realm()))
    if t.roles then
      local defs, names = {}, {}
      local roles = vim.tbl_keys(t.roles)
      table.sort(roles)
      for _, role in ipairs(roles) do
        local req = t.roles[role].required
        if req == true or type(req) == "function" and req({ type = ty }) then
          defs[role], names[#names + 1] = { role = role }, role
        end
      end
      for _, role in ipairs((t.role_sets or {})[1] or {}) do
        defs[role], names[#names + 1] = { role = role }, role
      end
      local show = {
        type = ty,
        columns = require("dbdash.columns").validate(defs, "columns", ty, t, { type = ty }),
      }
      failed[#failed + 1] = draw_failure(ty, show, names)
    end
  end
  table.sort(failed)
  eq(failed, {})
end

T["each chart type without roles draws with just the columns its schema requires"] = function()
  local _, show_def = schema_show()
  local reg = require("dbdash.render.registry")
  local failed = {}
  for _, rule in ipairs(show_def.allOf or {}) do
    local t = rule["if"].properties.type
    local types = t.const and { t.const } or t.enum
    local fields = vim.deepcopy(rule["then"].required or {})
    local any = rule["then"].anyOf
    if any then
      vim.list_extend(fields, any[1].required)
    end
    -- a rule within: its fields when its condition is not met by these (heatmap's bins)
    local inner = rule["then"]["then"]
    if inner and inner.required then
      vim.list_extend(fields, inner.required)
    end
    for _, ty in ipairs(types) do
      local show, names = { type = ty }, {}
      for _, f in ipairs(fields) do
        local name = f:gsub("_columns?$", "")
        show[f] = f == "y_columns" and { name } or name
        names[#names + 1] = name
      end
      failed[#failed + 1] = draw_failure(ty, show, names)
    end
  end
  table.sort(failed)
  eq(failed, {})
  eq(#reg.type_names(realm()) > 0, true)
end

T["every chart type's key is in the chart keys' index, under its type"] = function()
  local from = assert(DOC:find("*dbdash-chart-keys*", 1, true))
  local to = assert(DOC:find("*dbdash-keys*", from, true))
  local index = DOC:sub(from, to)
  local out = {}
  for _, f in ipairs(vim.fn.glob("lua/dbdash/render/charts/*/init.lua", false, true)) do
    local name = f:match("charts[/\\]([^/\\]+)[/\\]init%.lua")
    local m = require("dbdash.render.charts." .. name)
    for _, keys in pairs(type(m) == "table" and m.keys or {}) do
      for lhs in pairs(keys) do
        -- its type named in the index, the key in a line that follows it
        local at = index:find("%f[%w]" .. name .. "%f[^%w]")
        if not (at and index:find(lhs, at, true)) then
          out[#out + 1] = name .. " " .. lhs
        end
      end
    end
  end
  table.sort(out)
  eq(out, {})
end

T["help tags build and lines fit in 78 columns"] = function()
  local dir = vim.fn.tempname()
  vim.fn.mkdir(dir .. "/doc", "p")
  for _, f in ipairs({ "dbdash.txt", "dbdash-schema.txt" }) do
    vim.fn.writefile(vim.fn.readfile("doc/" .. f), dir .. "/doc/" .. f)
  end
  vim.cmd("helptags " .. vim.fn.fnameescape(dir .. "/doc")) -- raises on duplicate tags
  local long = {}
  for _, f in ipairs({ "dbdash.txt", "dbdash-schema.txt" }) do
    for i, l in ipairs(vim.fn.readfile("doc/" .. f)) do
      if vim.fn.strdisplaywidth(l) > 78 then
        long[#long + 1] = ("%s:%d"):format(f, i)
      end
    end
  end
  eq(long, {})
end

T["doc/dbdash-schema.txt is generated from the current schema (make doc)"] = function()
  local gen = dofile("scripts/schema_doc.lua")
  local want = gen.render(gen.read(gen.SCHEMA))
  local have = gen.read(gen.HELP):gsub("\r\n", "\n")
  if have ~= want then
    error(gen.HELP .. " is out of date with " .. gen.SCHEMA .. ": run make doc", 0)
  end
end

T["doc/tags is the help tags of the current help files (make doc)"] = function()
  local dir = vim.fn.tempname()
  vim.fn.mkdir(dir .. "/doc", "p")
  for _, f in ipairs({ "dbdash.txt", "dbdash-schema.txt" }) do
    vim.fn.writefile(vim.fn.readfile("doc/" .. f), dir .. "/doc/" .. f)
  end
  vim.cmd("helptags " .. vim.fn.fnameescape(dir .. "/doc"))
  local function lines(path)
    return vim.tbl_map(function(l)
      return (l:gsub("\r$", ""))
    end, vim.fn.readfile(path))
  end
  if not vim.deep_equal(lines("doc/tags"), lines(dir .. "/doc/tags")) then
    error("doc/tags is out of date with the help files: run make doc", 0)
  end
end

T["every schema field has a help tag that jumps to it"] = function()
  local gen = dofile("scripts/schema_doc.lua")
  local schema = vim.split(gen.read(gen.SCHEMA):gsub("\r\n", "\n"), "\n")
  local tags = gen.tags(schema)
  local help = gen.read(gen.HELP)
  -- a sample of each kind, and every top-level field and definition
  for _, t in ipairs({
    "dbdash-schema-panels",
    "dbdash-schema-style.renderer",
    "dbdash-schema-def-show",
    "dbdash-schema-show.interval",
    "dbdash-schema-database.options.lib_path",
    "dbdash-schema-column.label",
    "dbdash-schema-query.sql",
  }) do
    eq({ t, help:find("*" .. t .. "* >yaml", 1, true) ~= nil }, { t, true })
  end
  local top, defs = {}, {}
  local section
  for i, l in ipairs(schema) do
    section = l:match("^(%w+):") or section
    local key = l:match("^  ([%w_]+):")
    if key and section == "properties" then
      top[#top + 1] = { tags[i], "dbdash-schema-" .. key }
    elseif key and section == "definitions" then
      defs[#defs + 1] = { tags[i], "dbdash-schema-def-" .. key }
    end
  end
  for _, pair in ipairs(vim.list_extend(top, defs)) do
    eq(pair[1], pair[2])
  end
  eq(#top > 10, true)
end

T["references lead somewhere: :help tags, |links| and ARCHITECTURE.md sections"] = function()
  local tags = {}
  for _, f in ipairs({ "doc/dbdash.txt", "doc/dbdash-schema.txt" }) do
    for tag in table.concat(vim.fn.readfile(f), "\n"):gmatch("%*(dbdash[%w_.:-]*)%*") do
      tags[tag] = true
    end
  end
  local anchors = {}
  for _, l in ipairs(vim.fn.readfile("ARCHITECTURE.md")) do
    local h = l:match("^## (.+)$")
    if h then
      anchors[h:lower():gsub("[^%w%- ]", ""):gsub(" ", "-")] = true
    end
  end
  local files = vim.fn.globpath("lua", "**/*.lua", false, true)
  vim.list_extend(files, vim.fn.globpath("example", "**/*.yaml", false, true))
  vim.list_extend(files, { "README.md", "doc/dbdash.txt", "ARCHITECTURE.md" })
  local nowhere = {}
  for _, f in ipairs(files) do
    local text = table.concat(vim.fn.readfile(f), "\n")
    for tag in text:gmatch(":help (dbdash[%w_.:-]*[%w_])") do
      if not tags[tag] then
        nowhere[#nowhere + 1] = f .. ": " .. tag
      end
    end
    for tag in text:gmatch("|(dbdash[%w_.:-]*)|") do
      if not tags[tag] then
        nowhere[#nowhere + 1] = f .. ": " .. tag
      end
    end
    for anchor in text:gmatch("ARCHITECTURE%.md#([%w%-]+)") do
      if not anchors[anchor] then
        nowhere[#nowhere + 1] = f .. ": #" .. anchor
      end
    end
  end
  table.sort(nowhere)
  eq(nowhere, {})
end

return T
