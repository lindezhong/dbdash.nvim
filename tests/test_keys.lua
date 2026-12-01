-- Key sheets (ARCHITECTURE.md#events): selector -> { key -> action }, cascaded as style
-- sheets; a key at the cursor is an `action` event at the node there, run by the listeners
-- of its action (a chart type's on its chart, the global ones on the root).
local sched = require("dbdash.dashboard")
local keys = require("dbdash.css.keys")
local dom = require("dbdash.dom.node")
local eq = MiniTest.expect.equality

local dir
local T = MiniTest.new_set({
  hooks = {
    pre_case = function()
      dir = vim.fs.normalize(vim.fn.tempname())
      vim.fn.mkdir(dir, "p")
      require("dbdash").setup({ lua = { confirm = false } })
      vim.cmd("runtime plugin/dbdash.lua")
      _G.poked = nil
    end,
    post_case = function()
      for _, d in ipairs(sched.list()) do
        sched.stop(d.path)
      end
      vim.cmd("silent! only")
      require("dbdash").setup({})
    end,
  },
})

local function sheet(origin, src, scope)
  return { origin = origin, rules = assert(keys.parse(src)), scope = scope }
end

T["parse: selectors, keys, action shapes; errors name the selector and the key"] = function()
  local rules = assert(keys.parse({ ["panel, chart.bar"] = { x = "refresh", y = false } }))
  eq(#rules, 2)
  eq(rules[1].keys, { x = "refresh", y = false })
  eq(select(2, keys.parse({ panel = { x = 1 } })), {
    key = "panel",
    lhs = "x",
    message = "an action is a name, a table { name = value } or false",
  })
  eq(
    select(2, keys.parse({ panel = { x = { set = {}, open = "a" } } })).message,
    "an action table has one name: { set = {...} }"
  )
  eq(select(2, keys.parse({ ["panel["] = { x = "refresh" } })).key, "panel[")
  eq(keys.name({ set = { a = 1 } }), "set")
  eq(keys.name(false), nil)
  eq(keys.check_names(rules, { refresh = true }), nil)
  eq(keys.check_names(assert(keys.parse({ panel = { x = "nope" } })), { refresh = true }), {
    key = "panel",
    lhs = "x",
    message = "unknown action 'nope' (known: refresh)",
  })
end

T["lookup: the nearest node a rule matches; there the most specific, then the latest origin"] = function()
  local root = dom.new("dashboard")
  local panel = root:append(dom.new("panel", { id = "p", classes = { "bar" } }))
  local chart = panel:append(dom.new("chart", { classes = { "bar" } }))
  local bar = chart:append(dom.new("bar"))
  local sheets = {
    sheet("ua", { dashboard = { r = "refresh", K = "describe" }, ["chart.bar"] = { e = "edit" } }),
    sheet("user", { dashboard = { r = "reset" }, chart = { e = "export" } }),
  }
  -- the root's rule: user's beats ua's (same specificity)
  eq({ keys.lookup(sheets, bar, "r") }, { "reset", root })
  -- on the chart: ua's chart.bar is more specific than user's chart
  eq({ keys.lookup(sheets, bar, "e") }, { "edit", chart })
  eq(keys.lookup(sheets, bar, "z"), nil)
  -- a panel's sheet applies within it only; false turns a key off there
  sheets[#sheets + 1] = sheet("inline", { bar = { K = false } }, panel)
  eq(keys.lookup(sheets, bar, "K"), false)
  eq(keys.lookup(sheets, panel, "K"), "describe")
  local other = root:append(dom.new("panel", { id = "q" }))
  sheets[#sheets + 1] = sheet("inline", { panel = { x = "refresh" } }, other)
  eq(keys.lookup(sheets, bar, "x"), nil)
  eq(keys.lookup(sheets, other, "x"), "refresh")
end

T["lhs_list: every key with an action; one a later rule of its selector turns off is not"] = function()
  local p = dom.new("panel")
  local sheets = {
    sheet("ua", { dashboard = { r = "refresh", s = "show_sql" }, chart = { e = "edit" } }),
    sheet("user", { dashboard = { s = false }, panel = { e = false } }),
    sheet("inline", { dashboard = { r = false } }, p),
  }
  -- s: off for the same selector; e: off for another one; r: off in one panel only
  eq(keys.lhs_list(sheets), { "e", "r" })
end

---A config of its own with a chart type `clicker` (an action `poke`, its key `x` on its
---charts) and two panels of it.
local function start(extra)
  local ext = dir .. "/ext/lua/dbdash/render/charts/clicker"
  vim.fn.mkdir(ext, "p")
  vim.fn.writefile(
    vim.split(
      [[
return {
  renderers = { "plain" },
  parts = {
    key = function() return {} end,
    build = function(chart)
      local dom = require("dbdash.dom.node")
      local root = dom.child(chart, "buttons")
      root:set_children({
        dom.new("button", { attrs = { name = "A" } }),
        dom.new("button", { attrs = { name = "B" } }),
      })
      return root
    end,
  },
  keys = { ["chart.clicker"] = { x = "poke" } },
  actions = {
    poke = function(ev)
      _G.poked = {
        panel = ev.detail.panel.cfg.id,
        count = ev.detail.count,
        lhs = ev.detail.lhs,
        tag = ev.target.tag,
        name = ev.target.attrs.name,
        api = type(ev.dashboard.restart),
      }
    end,
  },
}]],
      "\n"
    ),
    ext .. "/init.lua"
  )
  -- two buttons on its line, each a region of its own: "CLICK [A] [B]"
  vim.fn.writefile({
    "return { render = function(_, _, ctx)",
    "  local root = require('dbdash.render.content').root(ctx.css.node)",
    "  local b = root.children",
    "  return { lines = { 'CLICK [A] [B]' }, hl = {}, hits = {",
    "    { row_s = 0, row_e = 0, x = 6, width = 3, node = b[1] },",
    "    { row_s = 0, row_e = 0, x = 10, width = 3, node = b[2] },",
    "  } }",
    "end }",
  }, ext .. "/plain.lua")
  local path = dir .. "/board.yaml"
  local lines = {
    "runtimepath: [ext]",
    "database: { url: 'sqlite:///:memory:' }",
    "panels:",
    "  - { id: one, query: { sql: SELECT 1 AS x }, show: { type: clicker } }",
    "  - id: two",
    "    query: { sql: SELECT 1 AS x }",
    "    show: { type: clicker }",
  }
  vim.list_extend(lines, extra or {})
  vim.fn.writefile(lines, path)
  require("dbdash.view.dashboard").start(path)
  local d = assert(sched.get(sched.normalize(path)), "dashboard did not start")
  vim.wait(5000, function()
    for _, p in ipairs(d.panels) do
      if not (p.state.result or p.state.error) or p.running then
        return false
      end
    end
    return true
  end, 10)
  require("dbdash.view.dashboard").redraw(d)
  return d
end

---Put the cursor on the `n`th line showing `text`.
local function cursor_on(d, text, n)
  local seen = 0
  for i, l in ipairs(vim.api.nvim_buf_get_lines(d.buf, 0, -1, false)) do
    local col = l:find(text, 1, true)
    if col then
      seen = seen + 1
      if seen == (n or 1) then
        vim.api.nvim_set_current_win(vim.fn.bufwinid(d.buf))
        vim.api.nvim_win_set_cursor(0, { i, col - 1 })
        return
      end
    end
  end
  error("no line shows " .. text)
end

T["a chart type's key runs its action on its chart: the panel, the count, the API"] = function()
  local d = start()
  cursor_on(d, "CLICK", 2)
  vim.api.nvim_feedkeys("3x", "xt", false)
  eq(_G.poked, { panel = "two", count = 3, lhs = "x", tag = "chart", api = "function" })
  -- off a chart, the type's key is Vim's own (the buffer is not modifiable: nothing happens)
  _G.poked = nil
  vim.api.nvim_win_set_cursor(0, { 1, 0 })
  vim.api.nvim_feedkeys("x", "xt", false)
  eq(_G.poked, nil)
end

T["an element's region in a chart: its columns, the key's target"] = function()
  local d = start()
  cursor_on(d, "[B]", 1)
  vim.api.nvim_feedkeys("x", "xt", false)
  eq({ _G.poked.tag, _G.poked.name, _G.poked.panel }, { "button", "B", "one" })
  cursor_on(d, "[A]", 2)
  vim.api.nvim_feedkeys("x", "xt", false)
  eq({ _G.poked.tag, _G.poked.name, _G.poked.panel }, { "button", "A", "two" })
  -- between them: the chart
  cursor_on(d, "] [", 2)
  vim.api.nvim_feedkeys("lx", "xt", false)
  eq(_G.poked.tag, "chart")
end

T["a panel's keys apply in it only; an inert panel takes no keys"] = function()
  local d = start({ "    keys: { chart: { y: poke } }" })
  eq(vim.fn.maparg("y", "n", false, true).buffer, 1)
  cursor_on(d, "CLICK", 1)
  vim.api.nvim_feedkeys("y", "xt", false)
  eq(_G.poked, nil)
  cursor_on(d, "CLICK", 2)
  vim.api.nvim_feedkeys("y", "xt", false)
  eq(_G.poked.panel, "two")
  _G.poked = nil
  d.panels[2].node:set_attr("inert", "")
  vim.api.nvim_feedkeys("x", "xt", false)
  eq(_G.poked, nil)
end

T["a config's key sheet: unknown actions and bad shapes fail with their line"] = function()
  local path = dir .. "/bad.yaml"
  vim.fn.writefile({
    "database: { url: 'sqlite:///:memory:' }",
    "query: { sql: SELECT 1 AS x }",
    "keys:",
    "  panel: { x: nope }",
  }, path)
  local _, err = require("dbdash.config").load(path)
  eq(tostring(err):find("bad.yaml:4:%d+: %[chart%] unknown action 'nope'") ~= nil, true)
  vim.fn.writefile({
    "database: { url: 'sqlite:///:memory:' }",
    "query: { sql: SELECT 1 AS x }",
    "keys:",
    "  panel: { x: 3 }",
  }, path)
  _, err = require("dbdash.config").load(path)
  eq(tostring(err):find("bad.yaml:4:%d+: %[css%] an action is a name") ~= nil, true)
end

T["setup({ keys }): checked; a dashboard's keys follow a later setup()"] = function()
  local errors = require("dbdash.options").validate({ keys = { dashboard = { x = "nope" } } })
  eq(#errors, 1)
  eq(errors[1]:find("dashboard.x: unknown action 'nope'") ~= nil, true)
  local d = start()
  eq(vim.fn.maparg("r", "n", false, true).desc, "dbdash: Refresh now")
  require("dbdash").setup({ lua = { confirm = false }, keys = { dashboard = { r = false } } })
  require("dbdash.view.dashboard").start(d.path)
  eq(vim.fn.maparg("r", "n"), "")
end

---The panel the dashboard's focus is in (its id), and the cursor's line.
local function focused(d)
  local p = require("dbdash.events").panel_of(d, d.doc.focus)
  return p and p.cfg.id
end

T["the element at the cursor is focused: :focus-within restyles the panels it leaves and enters"] = function()
  local d = start({ "style:", "  'panel:focus-within': { color: Error }" })
  local style = require("dbdash.css.style")
  cursor_on(d, "CLICK", 2)
  vim.api.nvim_exec_autocmds("CursorMoved", { buffer = d.buf })
  eq(focused(d), "two")
  eq(d.doc.focus.tag, "chart")
  require("dbdash.view.dashboard").redraw(d)
  eq(style.get(d.panels[2].node).color, "Error")
  eq(style.get(d.panels[1].node).color ~= "Error", true)
  cursor_on(d, "CLICK", 1)
  vim.api.nvim_exec_autocmds("CursorMoved", { buffer = d.buf })
  require("dbdash.view.dashboard").redraw(d)
  eq(focused(d), "one")
  eq(style.get(d.panels[1].node).color, "Error")
  eq(style.get(d.panels[2].node).color ~= "Error", true)
end

T["<Tab> and <S-Tab> move between panels by tabindex; an accesskey focuses its panel"] = function()
  local path_lines = {
    "    tabindex: 0",
    "    accesskey: g2",
  }
  local d = start(path_lines)
  -- panel two is first by tabindex 0? both are 0: the document's order
  vim.api.nvim_win_set_cursor(0, { 1, 0 })
  vim.api.nvim_feedkeys(vim.keycode("<Tab>"), "xt", false)
  eq(focused(d), "one")
  vim.api.nvim_feedkeys(vim.keycode("<Tab>"), "xt", false)
  eq(focused(d), "two")
  vim.api.nvim_feedkeys(vim.keycode("<Tab>"), "xt", false)
  eq(focused(d), "one") -- round at the end
  vim.api.nvim_feedkeys(vim.keycode("<S-Tab>"), "xt", false)
  eq(focused(d), "two")
  vim.api.nvim_win_set_cursor(0, { 1, 0 })
  vim.api.nvim_feedkeys("g2", "xt", false)
  eq(focused(d), "two")
  eq(vim.fn.maparg("g2", "n", false, true).desc, "dbdash: focus panel#two.clicker")
end

T["tabindex: positive ones first by their value; a negative one is not in the order"] = function()
  local d = start({ "    tabindex: 1" })
  vim.api.nvim_win_set_cursor(0, { 1, 0 })
  vim.api.nvim_feedkeys(vim.keycode("<Tab>"), "xt", false)
  eq(focused(d), "two")
  vim.api.nvim_feedkeys(vim.keycode("<Tab>"), "xt", false)
  eq(focused(d), "one")
  sched.stop(d.path)
  d = start({ "    tabindex: -1" })
  vim.api.nvim_feedkeys(vim.keycode("2<Tab>"), "xt", false)
  eq(focused(d), "one")
end

T["accesskey: a key of one panel only"] = function()
  local path = dir .. "/dup.yaml"
  vim.fn.writefile({
    "database: { url: 'sqlite:///:memory:' }",
    "panels:",
    "  - { query: { sql: SELECT 1 }, accesskey: x }",
    "  - { query: { sql: SELECT 1 }, accesskey: x }",
  }, path)
  local _, err = require("dbdash.config").load(path)
  eq(tostring(err):find("accesskey 'x' is panels%[1%]'s already") ~= nil, true)
end

return T
