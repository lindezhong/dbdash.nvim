-- Links (ARCHITECTURE.md#events): key sheet actions that set arguments (a drilldown), open a
-- dashboard or a URL; their values are templates over the element under the cursor.
local sched = require("dbdash.dashboard")
local keys = require("dbdash.css.keys")
local eq = MiniTest.expect.equality

local dir
local T = MiniTest.new_set({
  hooks = {
    pre_case = function()
      dir = vim.fs.normalize(vim.fn.tempname())
      vim.fn.mkdir(dir, "p")
      require("dbdash").setup({ lua = { confirm = false } })
      vim.cmd("runtime plugin/dbdash.lua")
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

local function settled(d)
  vim.wait(5000, function()
    for _, p in ipairs(d.panels) do
      if not (p.state.result ~= nil or p.state.error ~= nil) or p.running then
        return false
      end
    end
    return true
  end, 10)
  require("dbdash.view.dashboard").redraw(d)
end

local function start(name, lines, tokens)
  local path = dir .. "/" .. name
  vim.fn.writefile(lines, path)
  require("dbdash.view.dashboard").start(path, { tokens = tokens })
  local d = assert(sched.get(sched.normalize(path)), name .. " did not start")
  settled(d)
  return d
end

local function cursor_on(d, text)
  for i, l in ipairs(vim.api.nvim_buf_get_lines(d.buf, 0, -1, false)) do
    local col = l:find(text, 1, true)
    if col then
      vim.api.nvim_set_current_win(vim.fn.bufwinid(d.buf))
      vim.api.nvim_win_set_cursor(0, { i, col - 1 })
      return
    end
  end
  error("no line shows " .. text)
end

local REGIONS = {
  "title: Regions",
  "database: { url: 'sqlite:///:memory:' }",
  "args: [ { name: region, type: string, default: all } ]",
  "panels:",
  "  - id: list",
  "    query:",
  "      sql: \"SELECT 'north' AS name UNION ALL SELECT 'south'\"",
  "    keys:",
  "      row: { '<CR>': { set: { region: '{{ row.name }}' } } }",
  "  - id: detail",
  "    query: { sql: \"SELECT '{{ args.region }}' AS picked\" }",
}

T["set: a row's value becomes an argument; the panels query again"] = function()
  local d = start("regions.yaml", REGIONS)
  eq(d.panels[2].state.result.rows[1][1], "all")
  cursor_on(d, "south")
  vim.api.nvim_feedkeys(vim.keycode("<CR>"), "xt", false)
  vim.wait(5000, function()
    local rs = d.panels[2].state.result
    return rs ~= nil and rs.rows[1][1] == "south" and not d.panels[2].running
  end, 10)
  eq(d.panels[2].state.result.rows[1][1], "south")
end

T["open: another dashboard, its arguments from the element; url: vim.ui.open"] = function()
  vim.fn.writefile({
    "title: Detail",
    "database: { url: 'sqlite:///:memory:' }",
    "args: [ { name: who, type: string, default: nobody } ]",
    "query: { sql: \"SELECT '{{ args.who }}' AS who\" }",
  }, dir .. "/detail.yaml")
  local opened
  local real = vim.ui.open
  ---@diagnostic disable-next-line: duplicate-set-field (replaced for the test)
  vim.ui.open = function(url)
    opened = url
    return nil, nil
  end
  local d = start("list.yaml", {
    "title: List",
    "database: { url: 'sqlite:///:memory:' }",
    "args: [ { name: page, type: int, default: 2 } ]",
    "query: { sql: \"SELECT 'ann' AS name, 7 AS id, {{ args.page }} AS p\" }",
    "keys:",
    "  row:",
    "    '<CR>': { open: detail.yaml, args: { who: '{{ row.name }}' } }",
    "    gx: { url: 'https://example.com/users/{{ row.id }}?q={{ node.tag }}-{{ node.column }}-{{ node.value }}&{{ args.page }}' }",
  })
  cursor_on(d, "ann")
  vim.api.nvim_feedkeys("gx", "xt", false)
  vim.ui.open = real
  eq(opened, "https://example.com/users/7?q=cell-name-ann&2")
  cursor_on(d, "ann")
  vim.api.nvim_feedkeys(vim.keycode("<CR>"), "xt", false)
  local other = assert(sched.get(sched.normalize(dir .. "/detail.yaml")), "detail did not start")
  settled(other)
  eq(other.panels[1].state.result.rows[1][1], "ann")
end

T["a link's template error is told; the arguments stay"] = function()
  local lines = vim.deepcopy(REGIONS)
  lines[9] = "      row: { '<CR>': { set: { region: '{{ row.name | nofilter }}' } } }"
  local d = start("regions.yaml", lines)
  local errors = {}
  local real = vim.notify
  ---@diagnostic disable-next-line: duplicate-set-field (replaced for the test)
  vim.notify = function(msg, level)
    if level == vim.log.levels.ERROR then
      errors[#errors + 1] = msg
    end
  end
  cursor_on(d, "south")
  vim.api.nvim_feedkeys(vim.keycode("<CR>"), "xt", false)
  vim.notify = real
  eq(#errors, 1)
  eq(errors[1]:find("^dbdash: link: ") ~= nil, true)
  settled(d)
  eq(d.panels[2].state.result.rows[1][1], "all")
end

T["shapes: set a mapping of the config's arguments, open a string and args, url a string"] = function()
  local function shape(action)
    return select(2, keys.parse({ row = { x = action } }))
  end
  eq(shape({ set = { a = "{{ node.value }}" } }), nil)
  eq(shape({ open = "b.yaml", args = { a = 1 } }), nil)
  eq(keys.name({ open = "b.yaml", args = { a = 1 } }), "open")
  eq(shape({ url = "https://x" }), nil)
  eq(shape({ set = 3 }).message:find("^set is a mapping") ~= nil, true)
  eq(
    shape({ set = { a = { 1 } } }).message,
    "set: each argument's value is a string, a number or a boolean"
  )
  eq(
    shape({ open = "b.yaml", args = { 1, 2 } }).message,
    "open's args is a mapping of arguments to values"
  )
  eq(shape({ url = 3 }).message, "url is a string (a template)")
  eq(shape({ set = { a = 1 }, args = {} }).message, "an action table has one name: { set = {...} }")
  local path = dir .. "/bad.yaml"
  local lines = vim.deepcopy(REGIONS)
  lines[9] = "      row: { '<CR>': { set: { nope: x } } }"
  vim.fn.writefile(lines, path)
  local _, e = require("dbdash.config").load(path)
  eq(
    tostring(e):find("bad.yaml:9:%d+: %[chart%] unknown argument 'nope' %(known: region%)") ~= nil,
    true
  )
end

return T
