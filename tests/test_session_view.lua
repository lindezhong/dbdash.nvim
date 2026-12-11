-- Sessions keep the view state (Dashboard:view_state): groups opened or closed, each
-- panel's p.style (sorts, series turned off, trees drilled into, a form's history) by id;
-- what is the moment's (a form's values, its lookups) is not kept.
local sched = require("dbdash.dashboard")
local session = require("dbdash.session")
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

local BOARD = {
  "database: { url: 'sqlite:///:memory:' }",
  "panels:",
  "  - id: trend",
  '    query: { sql: "SELECT 1 AS x, 2 AS a, 3 AS b UNION ALL SELECT 2, 3, 1" }',
  "    columns: { x: { role: x }, a: { role: y }, b: { role: y } }",
  "    show: { type: line }",
  "  - group: more",
  "    title: More",
  "    collapsed: true",
  "    panels:",
  "      - id: rows",
  "        query: { sql: \"SELECT 'x' AS v\" }",
}

local function settled(d)
  for _, p in ipairs(d.panels) do
    vim.wait(5000, function()
      return p.deferred or ((p.state.result ~= nil or p.state.error ~= nil) and not p.running)
    end, 10)
  end
end

local function start(path)
  require("dbdash.view.dashboard").start(path, {})
  local d = assert(sched.get(sched.normalize(path)))
  settled(d)
  return d
end

local function panel(d, id)
  for _, p in ipairs(d.panels) do
    if p.cfg.id == id then
      return p
    end
  end
end

T["the view state: saved by state(), applied when the dashboard starts"] = function()
  local path = dir .. "/board.yaml"
  vim.fn.writefile(BOARD, path)
  local d = start(path)
  eq(session.state()[d.path], nil) -- (as the config has it: nothing)
  local trend = panel(d, "trend")
  trend.style.hidden_series = { "b" }
  trend.style.lookups = { rows = {} } -- (the moment's: not kept)
  trend.style.values = { a = 1 }
  require("dbdash.dashboard.sections").toggle(d, "more")
  local state = session.state()
  eq(state[d.path], {
    view = { open = { more = true }, panels = { trend = { hidden_series = { "b" } } } },
  })
  -- through JSON, as a session file has it
  state = vim.json.decode(vim.json.encode(state))
  sched.stop(d.path)
  session.restore(state)
  d = start(path)
  eq(d.open.more, true)
  eq(panel(d, "trend").style, { hidden_series = { "b" } })
  eq(panel(d, "rows").out_of_view, false)
  -- the series is off in its content
  local legend = panel(d, "trend").node:find(function(n)
    return n.tag == "legend-item" and n.attrs.name == "b"
  end)
  eq(legend:has_class("off"), true)
end

T["restored into a running dashboard; groups and panels it has no more are skipped"] = function()
  local path = dir .. "/board.yaml"
  vim.fn.writefile(BOARD, path)
  local d = start(path)
  session.restore({
    [d.path] = {
      view = {
        open = { more = true, gone = false },
        panels = { trend = { root = { "x" } }, gone = { sort = {} } },
      },
    },
  })
  eq(d.open.more, true)
  eq(d.open.gone, nil)
  eq(panel(d, "trend").style.root, { "x" })
  settled(d)
  eq(panel(d, "rows").state.result ~= nil, true) -- (it came into view: it ran)
end

return T
