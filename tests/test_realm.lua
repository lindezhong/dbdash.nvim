-- A config's runtimepath (ARCHITECTURE.md#realms): as `set runtimepath+=` for that config
-- only. Its directories' modules, drivers, chart types and validators are found in the
-- dashboard's realm, its own first; another config has none of them. Only their lua/ is
-- read, checked against what was trusted.
local sched = require("dbdash.dashboard")
local trust = require("dbdash.trust")
local registry = require("dbdash.render.registry")
local realm = require("dbdash.util.realm")
local eq = MiniTest.expect.equality

local root, asked, asked_files, answer
local real_ask = trust.ask
local real_notify = vim.notify
local T = MiniTest.new_set({
  hooks = {
    pre_case = function()
      root = vim.fs.normalize(vim.fn.tempname())
      vim.fn.mkdir(root, "p")
      os.remove(trust.file())
      asked, asked_files, answer = 0, nil, "allow"
      ---@diagnostic disable-next-line: duplicate-set-field (replaced for the test)
      trust.ask = function(_, files)
        asked = asked + 1
        asked_files = files
        return answer
      end
      ---@diagnostic disable-next-line: duplicate-set-field (quiet)
      vim.notify = function() end
      require("dbdash").setup({ dashboard = { pause_hidden = false } })
    end,
    post_case = function()
      trust.ask = real_ask
      vim.notify = real_notify
      for _, d in ipairs(sched.list()) do
        sched.stop(d.path)
      end
      require("dbdash").setup({})
      os.remove(trust.file())
    end,
  },
})

---Write `files` (relative path -> lines or text) under `dir` (relative to the case's root).
local function tree(dir, files)
  local base = root .. "/" .. dir
  for rel, content in pairs(files) do
    local path = base .. "/" .. rel
    vim.fn.mkdir(vim.fs.dirname(path), "p")
    vim.fn.writefile(type(content) == "table" and content or vim.split(content, "\n"), path)
  end
  return base
end

---A chart type `name` whose one renderer draws `text` (and a helper's value when asked).
local function chart_type(name, text, extra)
  return {
    ["lua/dbdash/render/charts/" .. name .. "/init.lua"] = ([[
local M = {
  renderers = { "plain" },
  parts = { key = function() return {} end, build = function(chart) return chart end },
  style = { ["chart.%s"] = { color = "Normal" } },
  %s
}
return M]]):format(name, extra or ""),
    ["lua/dbdash/render/charts/" .. name .. "/plain.lua"] = ([[
local M = {}
function M.render()
  local ok, h = pcall(require, "helpers")
  local line = %q .. (ok and (" " .. h.f()) or "")
  return { lines = { line }, hl = {} }
end
return M]]):format(text),
  }
end

---Start the config at `path`; its dashboard once its first panel has a result (or error).
local function start(path)
  require("dbdash.view.dashboard").start(path, { no_show = true })
  local d = sched.get(sched.normalize(path))
  if d then
    vim.wait(5000, function()
      local st = d.panels[1].state
      return st.result ~= nil or st.error ~= nil
    end, 10)
  end
  return d
end

---The dashboard's first panel drawn.
local function drawn(d)
  require("dbdash.view.dashboard").redraw(d)
  return table.concat(vim.api.nvim_buf_get_lines(d.buf, 0, -1, false), "\n")
end

local function config(dir, lines)
  local path = root .. "/" .. dir .. "/board.yaml"
  vim.fn.mkdir(vim.fs.dirname(path), "p")
  vim.fn.writefile(lines, path)
  return path
end

T["a config's modules: its Lua code requires them; another config does not see them"] = function()
  tree("a/ext", { ["lua/helpers.lua"] = 'return { f = function() return "from a" end }' })
  tree("b/ext", { ["lua/helpers.lua"] = 'return { f = function() return "from b" end }' })
  local function lua_config(dir)
    return config(dir, {
      "runtimepath: [ext]",
      "database: { url: 'lua://' }",
      "query:",
      "  sql: |",
      '    {% lua %}local h = require("helpers"){% endlua %}',
      "    return { columns = { { name = 'x', type = 'unknown' } }, rows = { { require('helpers').f() } } }",
      "  transform: |",
      "    return { columns = { rs.columns[1], { name = 'y', type = 'string' } },",
      "             rows = { { rs.rows[1][1], require('helpers').f() } } }",
    })
  end
  local a, b = start(lua_config("a")), start(lua_config("b"))
  assert(a and b)
  eq(
    { a.panels[1].state.result.rows[1][1], a.panels[1].state.result.rows[1][2] },
    { "from a", "from a" }
  )
  eq(b.panels[1].state.result.rows[1][1], "from b")
  -- a config without a runtimepath has no such module
  local c = assert(start(config("c", {
    "database: { url: 'lua://' }",
    "query: { sql: \"return { columns = { { name = 'x', type = 'string' } }, rows = { { require('helpers').f() } } }\" }",
  })))
  eq(
    tostring(c.panels[1].state.error and c.panels[1].state.error.message):find("helpers") ~= nil,
    true
  )
end

T["Neovim's runtimepath is the end of every realm; a config's own module hides one of it"] = function()
  local rtp = tree("rtp", {
    ["lua/rtp_only.lua"] = 'return { f = function() return "rtp" end }',
    ["lua/helpers.lua"] = 'return { f = function() return "rtp helpers" end }',
  })
  tree("a/ext", { ["lua/helpers.lua"] = 'return { f = function() return "own" end }' })
  vim.opt.runtimepath:append(rtp)
  local ok, err = pcall(function()
    local d = assert(start(config("a", {
      "runtimepath: [ext]",
      "database: { url: 'lua://' }",
      "query: { sql: \"return { columns = { { name = 'x', type = 'string' }, { name = 'y', type = 'string' } }, rows = { { require('helpers').f(), require('rtp_only').f() } } }\" }",
    })))
    eq(
      { d.panels[1].state.result.rows[1][1], d.panels[1].state.result.rows[1][2] },
      { "own", "rtp" }
    )
  end)
  vim.opt.runtimepath:remove(rtp)
  package.loaded.rtp_only, package.loaded.helpers = nil, nil
  assert(ok, err)
end

T["chart types: a config's own, isolated; one of a built-in's name hides it, for it"] = function()
  tree("a/ext", chart_type("mini", "MINI A"))
  tree("b/ext", chart_type("mini", "MINI B"))
  tree("s/ext", chart_type("text", "MY TEXT"))
  local function chart(dir, t)
    return config(dir, {
      "runtimepath: [ext]",
      "database: { url: 'sqlite:///:memory:' }",
      "query: { sql: SELECT 1 AS x }",
      "show: { type: " .. t .. " }",
    })
  end
  eq(drawn(assert(start(chart("a", "mini")))):find("MINI A", 1, true) ~= nil, true)
  eq(drawn(assert(start(chart("b", "mini")))):find("MINI B", 1, true) ~= nil, true)
  -- the same type in a config without them: unknown
  local _, err = require("dbdash.config").load(config("c", {
    "database: { url: 'sqlite:///:memory:' }",
    "query: { sql: SELECT 1 AS x }",
    "show: { type: mini }",
  }))
  eq(err and err.message:find("[chart] unknown chart type 'mini'", 1, true) ~= nil, true)
  -- shadowing: the config's text, and the built-in one elsewhere
  eq(drawn(assert(start(chart("s", "text")))):find("MY TEXT", 1, true) ~= nil, true)
  local plain = assert(start(config("p", {
    "database: { url: 'sqlite:///:memory:' }",
    "query: { sql: SELECT 'plain text' AS x }",
    "show: { type: text }",
  })))
  local t = drawn(plain)
  eq({ t:find("MY TEXT", 1, true) == nil, t:find("plain text", 1, true) ~= nil }, { true, true })
end

T["a type's style and properties are its realm's documents' only"] = function()
  local dir = tree(
    "a/ext",
    chart_type(
      "mini",
      "MINI",
      [[
  properties = {
    ["--mini-mode"] = {
      inherited = false,
      initial = "a",
      parse = require("dbdash.css.properties").syntax.enum("a", "b"),
      damage = "repaint",
    },
  },]]
    )
  )
  -- configs rewritten below: no trust question in this case (its directories always load)
  require("dbdash").setup({ dashboard = { pause_hidden = false }, lua = { confirm = false } })
  local own = realm.new({ dir })
  eq(registry.css(own).properties["--mini-mode"].initial, "a")
  eq(registry.css(realm.new()).properties["--mini-mode"], nil)
  local d = assert(start(config("a", {
    "runtimepath: [ext]",
    "database: { url: 'sqlite:///:memory:' }",
    "query: { sql: SELECT 1 AS x }",
    "show: { type: mini }",
  })))
  eq(d.doc.properties["--mini-mode"] ~= nil, true)
  -- its value is checked with the config's line, in its realm
  local _, err = require("dbdash.config").load(config("a", {
    "runtimepath: [ext]",
    "database: { url: 'sqlite:///:memory:' }",
    "query: { sql: SELECT 1 AS x }",
    "show: { type: mini }",
    "style:",
    "  chart:",
    "    --mini-mode: c",
  }))
  eq(
    err and err.message:find(":7:%d+: %[chart%] %-%-mini%-mode: expected one of a, b") ~= nil,
    true
  )
  -- setup's sheet too: only where the type is (a config without it does not mind)
  require("dbdash").setup({
    lua = { confirm = false },
    style = { chart = { ["--mini-mode"] = "c" } },
  })
  _, err = require("dbdash.config").load(config("a", {
    "runtimepath: [ext]",
    "database: { url: 'sqlite:///:memory:' }",
    "query: { sql: SELECT 1 AS x }",
    "show: { type: mini }",
  }))
  eq(err and err.message:find("setup's style", 1, true) ~= nil, true)
  eq(require("dbdash.config").load(config("c", {
    "database: { url: 'sqlite:///:memory:' }",
    "query: { sql: SELECT 1 AS x }",
  })) ~= nil, true)
end

T["runtimepath: dir/* every directory with a lua/; a directory without one is an error"] = function()
  tree("a/plugins/one", { ["lua/one.lua"] = "return 1" })
  tree("a/plugins/two", { ["lua/two.lua"] = "return 2" })
  tree("a/plugins/notes", { ["README"] = "no lua here" })
  tree("a/plain", { ["README"] = "no lua here" })
  local cfg = assert(require("dbdash.config").read(config("a", {
    "runtimepath: [plugins/*]",
    "database: { url: 'sqlite:///:memory:' }",
  })))
  eq(vim.tbl_map(vim.fs.basename, cfg.runtimepath), { "one", "two" })
  local _, err = require("dbdash.config").read(config("a", {
    "database: { url: 'sqlite:///:memory:' }",
    "runtimepath:",
    "  - plain",
  }))
  eq(
    err and err.message:find(":3:5: runtimepath: plain has no lua/ directory", 1, true) ~= nil,
    true
  )
  _, err = require("dbdash.config").read(config("a", { "runtimepath: [nowhere]" }))
  eq(err and err.message:find("no directory nowhere", 1, true) ~= nil, true)
end

T["trust: one question for the config and its directories, each recorded on its own"] = function()
  tree("a/ext", { ["lua/helpers.lua"] = 'return { f = function() return "a" end }' })
  local lua = {
    "runtimepath: [ext]",
    "database: { url: 'lua://' }",
    "query: { sql: \"return { columns = { { name = 'x', type = 'string' } }, rows = { { require('helpers').f() } } }\" }",
  }
  local path = config("a", lua)
  assert(start(path))
  eq(asked, 1)
  local kinds = vim.tbl_map(function(f)
    return vim.fs.basename(f.path) .. (f.dir and " (dir)" or "")
  end, asked_files)
  eq(kinds, { "board.yaml", "helpers.lua (dir)" })
  sched.stop(sched.normalize(path))
  -- trusted: not asked again
  assert(start(path))
  eq(asked, 1)
  sched.stop(sched.normalize(path))
  -- a file of the directory changes: asked again, about the directory only, its file marked
  tree("a/ext", { ["lua/helpers.lua"] = 'return { f = function() return "a2" end }' })
  local d = assert(start(path))
  eq(asked, 2)
  eq(
    vim.tbl_map(function(f)
      return vim.fs.basename(f.path) .. ":" .. tostring(f.status)
    end, asked_files),
    { "helpers.lua:changed" }
  )
  eq(d.panels[1].state.result.rows[1][1], "a2")
  sched.stop(d.path)
  -- denied: it does not start
  tree("a/ext", { ["lua/helpers.lua"] = 'return { f = function() return "a3" end }' })
  answer = "deny"
  eq(start(path), nil)
end

T["a file changed after it was trusted is refused when loaded"] = function()
  tree("a/ext", { ["lua/helpers.lua"] = 'return { f = function() return "a" end }' })
  local dir = root .. "/a/ext"
  local file = dir .. "/lua/helpers.lua"
  -- the file as written (writefile ends it with a newline)
  local r = realm.new({ dir }, { [file] = vim.fn.sha256(io.open(file, "rb"):read("*a")) })
  eq(r:require("helpers").f(), "a")
  local changed = realm.new({ dir }, { [file] = vim.fn.sha256("something else") })
  local ok, err = pcall(changed.require, changed, "helpers")
  eq(ok, false)
  eq(
    tostring(err and (err.message or err)):find("changed since it was trusted", 1, true) ~= nil,
    true
  )
end

T["only lua/ is read: plugin/, ftplugin/ never run; Neovim's runtimepath stays"] = function()
  vim.g.dbdash_test_ftplugin = nil
  tree("a/ext", {
    ["lua/helpers.lua"] = "return { f = function() return 1 end }",
    ["ftplugin/yaml.lua"] = "vim.g.dbdash_test_ftplugin = true",
    ["plugin/x.lua"] = "vim.g.dbdash_test_ftplugin = true",
  })
  local before = vim.o.runtimepath
  local path = config("a", {
    "runtimepath: [ext]",
    "database: { url: 'lua://' }",
    "query: { sql: \"return { columns = { { name = 'x', type = 'string' } }, rows = { { require('helpers').f() } } }\" }",
  })
  assert(start(path))
  vim.cmd("edit " .. vim.fn.fnameescape(path))
  vim.cmd("bwipeout!")
  eq({ vim.g.dbdash_test_ftplugin, vim.o.runtimepath == before }, { nil, true })
  -- what it asked about: its lua/ files only
  eq(
    vim.tbl_map(function(f)
      return vim.fs.basename(f.path)
    end, asked_files),
    { "board.yaml", "helpers.lua" }
  )
end

T["a chart type's highlight groups are named after it"] = function()
  local dir =
    tree("a/ext", chart_type("bad", "BAD", "highlights = { Wrong = { link = 'Normal' } },"))
  local ok, err = pcall(registry.types, realm.new({ dir }))
  eq(ok, false)
  eq(tostring(err):find("must be named DbDashBad", 1, true) ~= nil, true)
end

T["the same path is the same realm; a new Neovim runtimepath finds things again"] = function()
  eq(realm.new() == realm.new({}), true)
  local rtp = tree("rtp", chart_type("later", "LATER"))
  eq(registry.type("later", realm.new()), nil) -- a config loaded before
  vim.opt.runtimepath:append(rtp)
  local ok, err = pcall(function()
    eq(registry.type("later", realm.new()) ~= nil, true)
  end)
  vim.opt.runtimepath:remove(rtp)
  assert(ok, err)
end

return T
