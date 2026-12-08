-- Groups of panels (panels: [{ group, title, collapsed, hidden, panels }]; HTML's
-- <details>) and hidden panels: what is out of view neither queries nor draws.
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
      vim.cmd("silent! only")
    end,
  },
})

local function settled(d)
  for _, p in ipairs(d.panels) do
    vim.wait(5000, function()
      return p.deferred or ((p.state.result ~= nil or p.state.error ~= nil) and not p.running)
    end, 10)
  end
  require("dbdash.view.dashboard").redraw(d)
end

local function start(lines)
  local path = dir .. "/board.yaml"
  vim.fn.writefile(vim.list_extend({ "database: { url: 'sqlite:///:memory:' }" }, lines), path)
  require("dbdash.view.dashboard").start(path, {})
  local d = assert(
    sched.get(sched.normalize(path)),
    vim.api.nvim_exec2("messages", { output = true }).output
  )
  settled(d)
  return d
end

local function buffer(d)
  return table.concat(vim.api.nvim_buf_get_lines(d.buf, 0, -1, false), "\n")
end

local function panel(d, id)
  for _, p in ipairs(d.panels) do
    if p.cfg.id == id then
      return p
    end
  end
end

local function goto_node(d, tag)
  for _, h in ipairs(d.hits) do
    if h.node.tag == tag then
      vim.api.nvim_set_current_win(vim.fn.bufwinid(d.buf))
      vim.api.nvim_win_set_cursor(0, { h.row_s + 1, 0 })
      return h.node
    end
  end
  error("no " .. tag)
end

local GROUPS = {
  "style: { dashboard: { grid-template-columns: 2 } }",
  "panels:",
  "  - id: top",
  "    query: { sql: \"SELECT 'top value' AS v\" }",
  "    show: { type: table, title: Top }",
  "  - group: more",
  "    title: More",
  "    collapsed: true",
  "    panels:",
  "      - id: left",
  "        query: { sql: \"SELECT 'left value' AS v\" }",
  "        show: { type: table, title: Left }",
  "      - id: right",
  "        query: { sql: \"SELECT 'right value' AS v\" }",
  "        show: { type: table, title: Right }",
}

T["a collapsed group: its summary only, its panels query once it opens (<CR>)"] = function()
  local d = start(GROUPS)
  local text = buffer(d)
  eq(text:find("top value", 1, true) ~= nil, true)
  eq(text:find("▸ More", 1, true) ~= nil, true)
  eq(text:find("left value", 1, true), nil)
  eq(panel(d, "left").deferred, true) -- (it never ran)
  eq(panel(d, "left").state.result, nil)
  goto_node(d, "summary")
  vim.api.nvim_feedkeys(vim.keycode("<CR>"), "xt", false)
  settled(d)
  text = buffer(d)
  eq(text:find("▾ More", 1, true) ~= nil, true)
  eq(text:find("left value", 1, true) ~= nil, true)
  -- its grid is the dashboard's (section { grid-template-columns: inherit }): side by side
  local lines = vim.api.nvim_buf_get_lines(d.buf, 0, -1, false)
  local both = false
  for _, l in ipairs(lines) do
    both = both or (l:find("left value", 1, true) and l:find("right value", 1, true)) ~= nil
  end
  eq(both, true)
  -- closed again: out of view (it does not draw)
  goto_node(d, "summary")
  vim.api.nvim_feedkeys(vim.keycode("<CR>"), "xt", false)
  eq(buffer(d):find("left value", 1, true), nil)
  eq(panel(d, "left").state.drawing, false)
end

T["hidden: a template over the arguments, again when they change"] = function()
  local d = start({
    "args: [{ name: mode, default: a }]",
    "panels:",
    "  - id: one",
    "    query: { sql: \"SELECT 'one value' AS v\" }",
    "  - id: two",
    "    hidden: \"{{ args.mode == 'a' }}\"",
    "    query: { sql: \"SELECT 'two value' AS v\" }",
  })
  eq(buffer(d):find("two value", 1, true), nil)
  eq(panel(d, "two").deferred, true)
  d:set_args({ mode = "b" })
  settled(d)
  eq(buffer(d):find("two value", 1, true) ~= nil, true)
  eq(panel(d, "two").node.attrs.hidden, nil)
end

T["titles: templates over the arguments, again when they change; one that fails as written"] = function()
  local d = start({
    "args: [{ name: region, default: North }]",
    "panels:",
    "  - id: a",
    "    query: { sql: SELECT 1 AS x }",
    "    show: { title: 'Orders of {{ args.region }}' }",
    "  - id: b",
    "    query: { sql: SELECT 1 AS x }",
    "    show: { title: 'Broken {{ args.region | nope }}' }",
    "  - group: g",
    "    title: 'Detail of {{ args.region }}'",
    "    panels:",
    "      - query: { sql: SELECT 1 AS x }",
  })
  eq(buffer(d):find("Orders of North", 1, true) ~= nil, true)
  eq(buffer(d):find("Detail of North", 1, true) ~= nil, true)
  eq(buffer(d):find("Broken {{ args.region | nope }}", 1, true) ~= nil, true)
  eq(panel(d, "a"):title(), "Orders of North")
  d:apply_args({ region = "South" })
  settled(d)
  eq(buffer(d):find("Orders of South", 1, true) ~= nil, true)
  eq(buffer(d):find("Detail of South", 1, true) ~= nil, true)
end

T["groups: ids are unique among panels and groups, hidden templates compile"] = function()
  local path = dir .. "/bad.yaml"
  local function err(lines)
    vim.fn.writefile(vim.list_extend({ "database: { url: 'sqlite:///:memory:' }" }, lines), path)
    local _, e = require("dbdash.config").load(path)
    return tostring(e)
  end
  eq(err({
    "panels:",
    "  - { id: a, query: { sql: SELECT 1 } }",
    "  - { group: a, panels: [{ query: { sql: SELECT 1 } }] }",
  }):find("'a' is the id of another panel or group") ~= nil, true)
  eq(err({ "panels:", "  - { group: g, panels: [] }" }):find("must not be empty") ~= nil, true)
  eq(
    err({ "panels:", "  - { query: { sql: SELECT 1 }, hidden: '{{ args.x' }" }):find("hidden:")
      ~= nil,
    true
  )
end

T["repeat: a copy of the panel per value of the argument, made again when they change"] = function()
  local d = start({
    "args: [{ name: hosts, type: list, default: [alpha, beta] }]",
    "panels:",
    "  - id: host",
    "    repeat: hosts",
    "    query: { sql: \"SELECT 'at {{ args.hosts }}' AS v\" }",
    "    show: { type: table, title: Host }",
    "  - id: total",
    "    query: { sql: \"SELECT 'total' AS v\" }",
  })
  eq(
    vim.tbl_map(function(p)
      return p.cfg.id
    end, d.panels),
    { "host_1", "host_2", "total" }
  )
  local text = buffer(d)
  eq(text:find("Host · alpha", 1, true) ~= nil, true)
  eq(text:find("at alpha", 1, true) ~= nil, true)
  eq(text:find("at beta", 1, true) ~= nil, true)
  d:set_args({ hosts = { "alpha", "beta", "gamma" } })
  settled(d)
  eq(#d.panels, 4)
  text = buffer(d)
  eq(text:find("Host · gamma", 1, true) ~= nil, true)
  eq(text:find("at gamma", 1, true) ~= nil, true)
  -- the keys still work on the new document (<CR> mapped again)
  eq(require("dbdash.events").at_cursor(d) ~= nil, true)
end

T["repeat: an argument of the panel"] = function()
  local path = dir .. "/bad.yaml"
  vim.fn.writefile({
    "database: { url: 'sqlite:///:memory:' }",
    "panels:",
    "  - { repeat: nope, query: { sql: SELECT 1 } }",
  }, path)
  local _, e = require("dbdash.config").load(path)
  eq(tostring(e):find("unknown argument 'nope'") ~= nil, true)
end

T["CSS-wide keywords: inherit takes the parent's value, initial the initial one"] = function()
  local css = require("dbdash.css")
  local doc = css.document("t")
  local dom = require("dbdash.dom.node")
  local a = doc.root:append(dom.new("a"))
  local b = a:append(dom.new("b"))
  doc:set_sheet(
    "author",
    assert(require("dbdash.css.parser").sheet({
      a = { ["column-gap"] = 5 },
      b = { ["column-gap"] = "inherit" },
    }))
  )
  local style = require("dbdash.css.style")
  eq(style.get(b)["column-gap"], 5)
  doc:set_sheet(
    "author",
    assert(require("dbdash.css.parser").sheet({
      a = { ["column-gap"] = 5 },
      b = { ["column-gap"] = "initial" },
    }))
  )
  eq(style.get(b)["column-gap"], require("dbdash.css.properties").list["column-gap"].initial)
end

return T
