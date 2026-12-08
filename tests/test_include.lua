-- What a config takes from other files (config/include.lua): sheets (style, keys), panel
-- templates with slots (use, with), other dashboards (embed); trust covers them.
local sched = require("dbdash.dashboard")
local eq = MiniTest.expect.equality

local dir
local T = MiniTest.new_set({
  hooks = {
    pre_case = function()
      dir = vim.fs.normalize(vim.fn.tempname())
      vim.fn.mkdir(dir, "p")
      vim.cmd("runtime plugin/dbdash.lua")
    end,
    post_case = function()
      for _, d in ipairs(sched.list()) do
        sched.stop(d.path)
      end
    end,
  },
})

local function write(name, lines)
  vim.fn.writefile(lines, dir .. "/" .. name)
  return dir .. "/" .. name
end

local function load(name)
  return require("dbdash.config").load(dir .. "/" .. name)
end

local DB = "database: { url: 'sqlite:///:memory:' }"

T["style and keys: a file of a sheet, or a list merged in order"] = function()
  write("theme.yaml", {
    "panel-title: { color: DiagnosticWarn }",
    "panel: { border: single }",
  })
  write("board.yaml", {
    DB,
    "style: [theme.yaml, { panel: { border: rounded } }]",
    "query: { sql: SELECT 1 }",
  })
  local cfg, err = load("board.yaml")
  eq(err, nil)
  assert(cfg)
  local decls = {}
  for _, r in ipairs(cfg.style_rules) do
    decls[r.key] = r.decls
  end
  eq(decls["panel-title"].color, "DiagnosticWarn")
  eq(decls.panel.border, "rounded") -- (the later wins)
  eq(vim.tbl_contains(cfg.included, dir .. "/theme.yaml"), true)
end

T["use: a template's slots filled by with, the entry's fields over it"] = function()
  write("tpl.yaml", {
    "templates:",
    "  stat:",
    "    query: { sql: { slot: sql } }",
    "    show: { type: stat, title: { slot: title, default: Untitled } }",
  })
  write("board.yaml", {
    DB,
    "templates:",
    "  own: { query: { sql: SELECT 2 AS v }, show: { title: Own } }",
    "panels:",
    "  - { use: 'tpl.yaml#stat', with: { sql: SELECT 1 AS v }, id: one }",
    "  - { use: 'tpl.yaml#stat', with: { sql: SELECT 3 AS v, title: Three } }",
    "  - { use: '#own', show: { subtitle: mine } }",
  })
  local cfg, err = load("board.yaml")
  eq(err, nil)
  assert(cfg)
  eq(cfg.panels[1].id, "one")
  eq(cfg.panels[1].query.sql, "SELECT 1 AS v")
  eq(cfg.panels[1].show.title, "Untitled")
  eq(cfg.panels[2].show.title, "Three")
  eq(cfg.panels[3].show.title, "Own")
  eq(cfg.panels[3].show.subtitle, "mine")
  write("bad.yaml", { DB, "panels:", "  - { use: 'tpl.yaml#stat' }" })
  local _, e = load("bad.yaml")
  eq(tostring(e):find("slot 'sql' needs a value") ~= nil, true)
  write("bad.yaml", { DB, "panels:", "  - { use: 'tpl.yaml#nope' }" })
  _, e = load("bad.yaml")
  eq(tostring(e):find("no template 'nope'") ~= nil, true)
end

T["embed: another dashboard's panels as a group, its defaults, style and arguments"] = function()
  write("other.yaml", {
    DB,
    "title: Other",
    "args: [{ name: who, default: them }, { name: shared, default: theirs }]",
    "style: { panel-title: { color: DiagnosticOk } }",
    "show: { type: table }",
    "panels:",
    "  - id: x",
    "    query: { sql: \"SELECT 'from {{ args.who }} {{ args.shared }}' AS v\" }",
  })
  write("board.yaml", {
    DB,
    "args: [{ name: shared, default: mine }]",
    "panels:",
    "  - query: { sql: \"SELECT 'own' AS v\" }",
    "  - embed: other.yaml",
    "    collapsed: false",
  })
  local cfg, err = load("board.yaml")
  eq(err, nil)
  assert(cfg)
  eq(cfg.sections.other.title, "Other")
  eq(cfg.panels[2].id, "other_x")
  eq(cfg.panels[2].section, "other")
  eq(cfg.panels[2].show.type, "table")
  eq(cfg.sections.other.style_rules[1].key, "panel-title")
  require("dbdash.view.dashboard").start(dir .. "/board.yaml", {})
  local d = assert(sched.get(sched.normalize(dir .. "/board.yaml")))
  vim.wait(5000, function()
    return d.panels[2].state.result ~= nil
  end, 10)
  -- its own argument added, a shared one this dashboard's
  eq(d.panels[2].state.result.rows[1][1], "from them mine")
end

T["a file that includes itself is an error; trust covers what is included"] = function()
  write("a.yaml", { DB, "panels:", "  - embed: b.yaml" })
  write("b.yaml", { DB, "panels:", "  - embed: a.yaml" })
  local _, e = load("a.yaml")
  eq(tostring(e):find("includes itself") ~= nil, true)
  write("lua.yaml", {
    "database: { url: 'lua://' }",
    "query: { sql: 'return { columns = { \"a\" }, rows = { { 1 } } }' }",
  })
  write("board.yaml", { DB, "panels:", "  - embed: lua.yaml" })
  local cfg = assert(require("dbdash.config").read(dir .. "/board.yaml"))
  local files, has_lua = require("dbdash.trust").collect(dir .. "/board.yaml", cfg)
  eq(has_lua, true)
  local paths = vim.tbl_map(function(f)
    return f.path
  end, files)
  -- (trust's paths are normalized: forward slashes on Windows too)
  local real = assert(vim.uv.fs_realpath(dir .. "/lua.yaml"))
  eq(vim.tbl_contains(paths, vim.fs.normalize(real)), true)
end

return T
