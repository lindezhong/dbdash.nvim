-- Configs that run Lua are trusted per config: one question covers the config and every
-- .lua file / {% lua %} template it imports; a change to any of them asks again.
local sched = require("dbdash.dashboard")
local trust = require("dbdash.trust")
local dbdash = require("dbdash")
local eq = MiniTest.expect.equality
local real_notify = vim.notify -- restored after each case (nvim_notify needs 3 arguments)

local dir, notes, levels, asked, asked_files, answer
local real_ask = trust.ask
local T = MiniTest.new_set({
  hooks = {
    pre_case = function()
      dir = vim.fs.normalize(vim.fn.tempname())
      vim.fn.mkdir(dir, "p")
      os.remove(trust.file())
      notes, levels, asked, asked_files, answer = {}, {}, 0, nil, "cancel"
      ---@diagnostic disable-next-line: duplicate-set-field (replaced for the test)
      vim.notify = function(msg, level)
        notes[#notes + 1] = msg
        levels[#levels + 1] = level
      end
      ---@diagnostic disable-next-line: duplicate-set-field (replaced for the test)
      trust.ask = function(_, files)
        asked = asked + 1
        asked_files = vim.tbl_map(function(f)
          return vim.fs.basename(f.path) .. ":" .. f.kind
        end, files)
        return answer
      end
    end,
    post_case = function()
      vim.notify = real_notify
      ---@diagnostic disable-next-line: duplicate-set-field (replaced for the test)
      trust.ask = real_ask
      dbdash.setup({})
      for _, d in ipairs(sched.list()) do
        sched.stop(d.path)
      end
      vim.cmd("silent! only")
      os.remove(trust.file())
    end,
  },
})

local function write(name, lines)
  local path = dir .. "/" .. name
  vim.fn.writefile(lines, path)
  return path
end

local LUA = {
  "database: { url: 'lua://' }",
  'query: { sql: \'return { columns = { { name = "x", type = "integer" } }, rows = { { 1 } } }\' }',
}
local TRANSFORM = {
  "database: { url: 'sqlite:///:memory:' }",
  "query:",
  "  sql: SELECT 1 AS x",
  "  transform: 'return rs'",
}
local PLAIN = { "database: { url: 'sqlite:///:memory:' }", "query: { sql: SELECT 1 AS x }" }
---A SQL config importing a .lua module (and a template that imports nothing with Lua).
local function importing(lua_file)
  return {
    "database: { url: 'sqlite:///:memory:' }",
    "query:",
    "  sql: |",
    ("    {%% import '%s' as h %%}"):format(lua_file),
    "    {% from 'plain.sql' import m %}",
    "    SELECT 1 AS x",
  }
end

local function started(path)
  require("dbdash.view.dashboard").start(path, { no_show = true })
  local ok = sched.get(sched.normalize(path)) ~= nil
  if ok then
    sched.stop(sched.normalize(path))
  end
  return ok
end

T["configs without Lua never ask"] = function()
  write("plain.sql", { "{% macro m() %}1{% endmacro %}" })
  eq(started(write("plain.yaml", PLAIN)), true)
  eq(
    started(write("sql_import.yaml", {
      "database: { url: 'sqlite:///:memory:' }",
      "query:",
      "  sql: \"{% from 'plain.sql' import m %}SELECT {{ m() }}\"",
    })),
    true
  )
  eq(asked, 0)
end

T["collect: the config first, then imported .lua files and {% lua %} templates"] = function()
  write("helpers.lua", { "return {}" })
  write("plain.sql", { "{% macro m() %}1{% endmacro %}" })
  write("deep.lua", { "return {}" })
  write("with_lua.sql", { "{% import 'deep.lua' as d %}{% lua %}return 1{% endlua %}" })
  local path = write("board.yaml", {
    "database: { url: 'sqlite:///:memory:' }",
    "query:",
    "  sql: |",
    "    {% import 'helpers.lua' as h %}{% from \"with_lua.sql\" import x %}{% import 'plain.sql' as p %}",
    "    SELECT 1",
  })
  local files, has_lua = trust.collect(path, assert(require("dbdash.config").load(path)))
  eq(has_lua, true)
  eq(
    vim.tbl_map(function(f)
      return vim.fs.basename(f.path) .. ":" .. f.kind
    end, files),
    { "board.yaml:config", "deep.lua:lua", "helpers.lua:lua", "with_lua.sql:template" }
  )
  -- a {% lua %} block in the config itself
  path = write("block.yaml", PLAIN)
  vim.fn.writefile(
    { "database: { url: 'sqlite:///:memory:' }", "query: { sql: '{% lua %}return 1{% endlua %}' }" },
    path
  )
  files, has_lua = trust.collect(path, assert(require("dbdash.config").load(path)))
  eq({ #files, has_lua }, { 1, true })
end

T["exec:// and luastream:// configs need trust like lua://"] = function()
  for _, url in ipairs({ "exec://", "luastream://" }) do
    local path =
      write("push.yaml", { ("database: { url: '%s' }"):format(url), "query: { sql: 'echo 1' }" })
    local files, needs = trust.collect(path, assert(require("dbdash.config").load(path)))
    eq({ url, needs, files[1].kind }, { url, true, "config" })
    eq(files[1].text:find("echo 1", 1, true) ~= nil, true) -- the View shows the script
  end
end

T["http(s):// configs that write a cookie file (curl -c) need trust"] = function()
  local writes = write(
    "writes.yaml",
    { "database: { url: 'http://127.0.0.1:1' }", "query: { sql: curl -b jar.txt -c jar.txt }" }
  )
  local _, needs = trust.collect(writes, assert(require("dbdash.config").load(writes)))
  eq(needs, true)
  local reads = write(
    "reads.yaml",
    { "database: { url: 'http://127.0.0.1:1' }", "query: { sql: curl -b jar.txt }" }
  )
  _, needs = trust.collect(reads, assert(require("dbdash.config").load(reads)))
  eq(needs, false)
end

T["collect: files reached through include and extends count too"] = function()
  write("base.sql", { "{% block q %}{% endblock %}{% lua %}return ''{% endlua %}" })
  write("part.sql", { "{% lua %}return 'x'{% endlua %}" })
  write("other.sql", { "{% import 'deep.lua' as d %}" })
  write("deep.lua", { "return {}" })
  local path = write("board.yaml", {
    "database: { url: 'sqlite:///:memory:' }",
    "query:",
    "  sql: |",
    "    {% extends 'base.sql' %}",
    "    {% block q %}{% include ['missing.sql', 'part.sql'] ignore missing %}{% include 'other.sql' %}{% endblock %}",
  })
  local files, has_lua = trust.collect(path, assert(require("dbdash.config").load(path)))
  eq(has_lua, true)
  eq(
    vim.tbl_map(function(f)
      return vim.fs.basename(f.path) .. ":" .. f.kind
    end, files),
    { "board.yaml:config", "base.sql:template", "deep.lua:lua", "part.sql:template" }
  )
end

T["an included template with Lua that the trust does not cover asks again"] = function()
  write("part.sql", { "SELECT 1 AS x" })
  local path = write("board.yaml", {
    "database: { url: 'sqlite:///:memory:' }",
    "query:",
    "  sql: \"{% set name = 'part' %}{% include name ~ '.sql' %}\"",
  })
  eq(started(path), true) -- no Lua anywhere: runs without asking
  eq(asked, 0)
  -- The computed include now has Lua: it is checked when it is loaded.
  write("part.sql", { "SELECT {% lua %}return 1{% endlua %} AS x" })
  require("dbdash.view.dashboard").start(path, { no_show = true })
  local d = sched.get(sched.normalize(path))
  vim.wait(3000, function()
    return d.panels[1].state.error ~= nil or d.panels[1].state.result ~= nil
  end, 10)
  eq(asked, 1)
  eq(
    d.panels[1].state.error ~= nil
      and sched.format_error(d.panels[1].state.error):find("not trusted") ~= nil,
    true
  )
end

T["one question per config, listing every file; allowed until any of them changes"] = function()
  write("helpers.lua", { "return {}" })
  write("plain.sql", { "{% macro m() %}1{% endmacro %}" })
  local path = write("board.yaml", importing("helpers.lua"))
  answer = "allow"
  eq(started(path), true)
  eq(asked_files, { "board.yaml:config", "helpers.lua:lua" })
  answer = "cancel"
  eq(started(path), true) -- not asked again
  eq(asked, 1)
  -- the imported file changes: asked again
  write("helpers.lua", { "return { changed = true }" })
  eq(started(path), false)
  eq(asked, 2)
  eq(notes[#notes]:find("board.yaml not started (not trusted yet)", 1, true) ~= nil, true)
  eq(levels[#levels], vim.log.levels.INFO)
  answer = "allow"
  eq(started(path), true)
  -- the config changes: asked again
  vim.fn.writefile(vim.list_extend(importing("helpers.lua"), { "# edited" }), path)
  answer = "cancel"
  eq(started(path), false)
  eq(asked, 4)
end

T["two configs sharing a .lua file are asked about separately"] = function()
  write("helpers.lua", { "return {}" })
  write("plain.sql", { "{% macro m() %}1{% endmacro %}" })
  local a = write("a.yaml", importing("helpers.lua"))
  local b = write("b.yaml", importing("helpers.lua"))
  answer = "allow"
  eq(started(a), true)
  eq(started(b), true)
  eq(asked, 2)
  eq({ trust.state(a, trust.collect(a, assert(require("dbdash.config").load(a)))) }, { "allowed" })
end

T["Deny is remembered; :DbDashTrust allow / remove decide without the question"] = function()
  local path = write("lua.yaml", LUA)
  answer = "deny"
  eq(started(path), false)
  eq(started(path), false)
  eq(asked, 1) -- a denied config is not asked about again
  eq(notes[#notes]:find("lua.yaml was denied (:DbDashTrust allow", 1, true) ~= nil, true)
  eq(levels[#levels], vim.log.levels.WARN)
  require("dbdash.commands").trust({ "allow", path }) -- :DbDashTrust allow <path>
  eq(started(path), true)
  eq(asked, 1)
  require("dbdash.commands").trust({ "remove", path })
  answer = "cancel"
  eq(started(path), false)
  eq(asked, 2)
  require("dbdash.commands").trust({ "deny", path })
  eq(started(path), false)
  eq(asked, 2)
end

---Choose View, then press `key` in the float; returns what the float showed.
local function view_then(path, key)
  answer = "view"
  local before = #vim.api.nvim_list_wins()
  require("dbdash.view.dashboard").start(path, { no_show = true })
  local win = vim.api.nvim_get_current_win()
  local buf = vim.api.nvim_get_current_buf()
  local ns = vim.api.nvim_get_namespaces().dbdash_dialog
  local marks = vim.api.nvim_buf_get_extmarks(buf, ns, 0, -1, { details = true })
  local shown = {
    floating = vim.api.nvim_win_get_config(win).relative ~= "",
    lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false),
    title = vim.api.nvim_win_get_config(win).title,
    separators = vim.tbl_map(function(m)
      return { m[2], m[4].line_hl_group }
    end, marks),
  }
  vim.api.nvim_feedkeys(vim.keycode(key), "xt", false)
  vim.wait(1000, function()
    return #vim.api.nvim_list_wins() == before
  end, 5)
  vim.wait(50, function()
    return false
  end) -- let the scheduled decision run
  return shown
end

T["View: <CR> on the list goes to a file, ]f / [f to the next / previous, gO back"] = function()
  write("helpers.lua", { "return {}", "-- helper" })
  write("plain.sql", { "{% macro m() %}1{% endmacro %}" })
  local path = write("board.yaml", importing("helpers.lua"))
  answer = "view"
  require("dbdash.view.dashboard").start(path, { no_show = true })
  local win = vim.api.nvim_get_current_win()
  eq(
    vim.inspect(vim.api.nvim_win_get_config(win).title):find("<CR> ]f [f gO files", 1, true) ~= nil,
    true
  )
  local lines = vim.api.nvim_buf_get_lines(0, 0, -1, false)
  local function at(keys)
    vim.api.nvim_feedkeys(vim.keycode(keys), "xt", false)
    return lines[vim.api.nvim_win_get_cursor(win)[1]]
  end
  -- the list: board.yaml, helpers.lua; the second line goes to helpers.lua's separator
  eq(at("gg") ~= nil and lines[1]:find("board.yaml (config", 1, true) ~= nil, true)
  eq(at("j<CR>"):find("helpers.lua (Lua", 1, true) ~= nil, true)
  eq(at("gO"), lines[1])
  -- the first line: the config, its first line (it has no separator)
  eq(at("<CR>"), importing("helpers.lua")[1])
  eq(at("]f"):find("helpers.lua (Lua", 1, true) ~= nil, true)
  eq(at("]f"):find("helpers.lua (Lua", 1, true) ~= nil, true) -- the last: it stays
  eq(at("[f"), importing("helpers.lua")[1])
  vim.api.nvim_feedkeys("q", "xt", false)
end

T["View shows every file after a separator naming it; a allows and starts"] = function()
  write("helpers.lua", { "return {}", "-- helper" })
  write("plain.sql", { "{% macro m() %}1{% endmacro %}" })
  local path = write("board.yaml", importing("helpers.lua"))
  local shown = view_then(path, "a")
  eq(shown.floating, true)
  eq(
    vim.inspect(shown.title):find("board.yaml: Lua code - a allow, d deny, q close", 1, true) ~= nil,
    true
  )
  local l = shown.lines
  ---A line of ━ with " ... label " centered (the two sides differ by at most one).
  local function separator(line, label)
    local chars = vim.fn.split(line, "\\zs")
    local lw, rw = 0, 0
    while chars[lw + 1] == "━" do
      lw = lw + 1
    end
    while chars[#chars - rw] == "━" do
      rw = rw + 1
    end
    local middle = table.concat(chars, "", lw + 1, #chars - rw)
    return vim.startswith(middle, " ")
      and vim.endswith(middle, label)
      and lw >= 4
      and math.abs(lw - rw) <= 1
  end
  -- the list of the files first (what each is, new since nothing was decided)
  eq(vim.list_slice(l, 1, 3), {
    ("-- %s (config, new)"):format(vim.fn.fnamemodify(path, ":~:.")),
    ("-- %s (Lua, new)"):format(vim.fn.fnamemodify(vim.fs.dirname(path) .. "/helpers.lua", ":~:.")),
    "",
  })
  -- then the config, without a separator (the title names it); then each imported file
  eq(vim.list_slice(l, 4, 9), importing("helpers.lua"))
  eq(l[10], "")
  eq(separator(l[11], "helpers.lua (Lua, new) "), true)
  eq(vim.list_slice(l, 12, 13), { "return {}", "-- helper" })
  eq(shown.separators, { { 10, "DbDashTrustFile" } })
  eq(trust.state(path, trust.collect(path, assert(require("dbdash.config").load(path)))), "allowed")
  eq(sched.get(sched.normalize(path)) ~= nil, true) -- started after allowing
  eq(asked, 1)
end

T["View: d denies, q closes without deciding (no split window either way)"] = function()
  local path = write("lua.yaml", LUA)
  local wins = #vim.api.nvim_list_wins()
  view_then(path, "d")
  eq(trust.state(path, trust.collect(path, assert(require("dbdash.config").load(path)))), "denied")
  eq(sched.get(sched.normalize(path)), nil)
  eq(levels[#levels], vim.log.levels.WARN)
  eq(#vim.api.nvim_list_wins(), wins)
  local other = write("other.yaml", TRANSFORM)
  view_then(other, "q")
  eq(
    trust.state(other, trust.collect(other, assert(require("dbdash.config").load(other)))),
    "unknown"
  )
  eq(sched.get(sched.normalize(other)), nil)
  eq(notes[#notes]:find("other.yaml not started (not trusted yet)", 1, true) ~= nil, true)
  eq(levels[#levels], vim.log.levels.INFO)
  eq(#vim.api.nvim_list_wins(), wins)
end

---Start and wait for the first refresh; returns the panel.
local function run(path)
  require("dbdash.view.dashboard").start(path, { no_show = true })
  local d = assert(sched.get(sched.normalize(path)), "dashboard did not start")
  local p = d.panels[1]
  vim.wait(5000, function()
    return (p.state.result or p.state.error) ~= nil and not p.running
  end, 10)
  return p
end

T["the same .lua helper works in query.sql and query.transform"] = function()
  write(
    "h.lua",
    { "return { twice = function(x) return x * 2 end, tag = function() return 'v' .. args.n end }" }
  )
  local path = write("both.yaml", {
    "database: { url: 'sqlite:///:memory:' }",
    "query:",
    "  args: [{ name: n, type: int, default: 4 }]",
    "  sql: |",
    "    {% import 'h.lua' as h %}",
    "    SELECT {{ h.twice(args.n) }} AS n, '{{ h.tag() }}' AS tag",
    "  transform: |",
    "    {% import 'h.lua' as h %}",
    "    return { columns = { { name = 'sql_n', type = 'unknown' }, { name = 'sql_tag', type = 'unknown' },",
    "      { name = 'lua_n', type = 'unknown' }, { name = 'lua_tag', type = 'string' } },",
    "      rows = { { rs.rows[1][1], rs.rows[1][2], {{ h.twice(args.n) }}, '{{ h.tag() }}' } } }",
  })
  answer = "allow"
  local p = run(path)
  eq(p.state.error, nil)
  eq(p.state.result.rows, { { 8, "v4", 8, "v4" } })
  eq(asked_files, { "both.yaml:config", "h.lua:lua" })
end

T["a file loaded through a computed path, or changed while running, asks again"] = function()
  write("dyn.lua", { "return { v = function() return 7 end }" })
  local path = write("dyn.yaml", {
    "database: { url: 'sqlite:///:memory:' }",
    "query:",
    "  args: [{ name: mod, default: dyn.lua }]",
    "  sql: |",
    "    {% import args.mod as m %}",
    "    SELECT {{ m.v() }} AS v",
  })
  -- no literal import: nothing to ask about at start; the render asks for dyn.lua
  answer = "deny"
  local p = run(path)
  eq(asked_files, { "dyn.yaml:config", "dyn.lua:lua" })
  eq(
    sched.format_error(p.state.error):find("dyn.yaml denied; it will not run", 1, true) ~= nil,
    true
  )
  sched.stop(sched.normalize(path))
  require("dbdash.commands").trust({ "remove", path })
  answer = "allow"
  p = run(path)
  eq(p.state.error, nil)
  eq(p.state.result.rows, { { 7 } })
  eq(asked, 2)
  -- trusted with dyn.lua now: a restart does not ask
  sched.stop(sched.normalize(path))
  p = run(path)
  eq(asked, 2)
  -- dyn.lua changes while the dashboard runs: the next refresh asks again
  write("dyn.lua", { "return { v = function() return 8 end }" })
  answer = "cancel"
  p:emit("panel:tick")
  vim.wait(5000, function()
    return not p.running
  end, 10)
  eq(asked, 3)
  eq(
    sched.format_error(p.state.error):find("dyn.yaml not started (not trusted yet)", 1, true) ~= nil,
    true
  )
  answer = "allow"
  p:emit("panel:tick")
  vim.wait(5000, function()
    return not p.running and p.state.error == nil
  end, 10)
  eq(p.state.result.rows, { { 8 } })
end

T["confirm = false and trusted_dirs skip the question"] = function()
  local path = write("lua.yaml", LUA)
  trust.record(path, "deny")
  dbdash.setup({ lua = { confirm = false } })
  eq(started(path), true)
  dbdash.setup({ lua = { trusted_dirs = { dir } } })
  eq(started(path), true)
  dbdash.setup({ lua = { trusted_dirs = { dir .. "-other" } } }) -- a prefix is not enough
  eq(started(path), false)
  eq(asked, 0) -- denied earlier: not asked
end

return T
