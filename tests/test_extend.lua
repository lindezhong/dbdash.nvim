-- A driver and a chart type of the user's (ARCHITECTURE.md#extending): directories in a
-- config's runtimepath (example/extend/: `runtimepath: [.]`), found as the built-in ones are,
-- with their own validators; or on Neovim's runtimepath, for every config.
local sched = require("dbdash.dashboard")
local h = require("tests.helpers")
local registry = require("dbdash.render.registry")
local eq = MiniTest.expect.equality

local T = MiniTest.new_set({
  hooks = {
    pre_case = function()
      -- no trust question here (tests/test_realm.lua asks it)
      require("dbdash").setup({ dashboard = { pause_hidden = false }, lua = { confirm = false } })
    end,
    post_case = function()
      for _, d in ipairs(sched.list()) do
        sched.stop(d.path)
      end
      require("dbdash").setup({})
    end,
  },
})

local EXAMPLE = "example/extend/extend.yaml"
local DIR = vim.fn.getcwd() .. "/example/extend"

---The error of `text`, a config of example/extend's runtimepath.
local function err_of(text)
  local f = vim.fn.tempname() .. ".yaml"
  vim.fn.writefile(vim.split(("runtimepath: [%q]\n"):format(DIR) .. text, "\n"), f)
  local cfg, err = require("dbdash.config").load(f)
  eq(cfg, nil)
  return assert(err).message
end

---The names of `realm`'s validators.
local function validators(realm)
  return vim.tbl_map(function(v)
    return v.name
  end, require("dbdash.config.validators").list(realm))
end

T["found in the config's realm: the driver, the chart type, their validators"] = function()
  local cfg = assert(require("dbdash.config").load(EXAMPLE))
  local realm = cfg.realm
  eq(realm.dirs, { vim.fs.normalize(DIR) })
  eq(require("dbdash.db").driver("numbers", realm).name, "numbers")
  eq(vim.tbl_contains(registry.type_names(realm), "progress"), true)
  local names = validators(realm)
  eq(
    { vim.tbl_contains(names, "db numbers"), vim.tbl_contains(names, "chart progress") },
    { true, true }
  )
  -- what the type brings: its custom property (its documents') and its highlight group
  eq(registry.css(realm).properties["--track"].initial, "░")
  eq(vim.api.nvim_get_hl(0, { name = "DbDashProgressBar" }).link, "DbDashSeries1")
  -- another config's realm has none of them
  local other = require("dbdash.util.realm").new()
  eq(vim.tbl_contains(registry.type_names(other), "progress"), false)
  eq(registry.css(other).properties["--track"], nil)
  eq(vim.tbl_contains(validators(other), "db numbers"), false)
end

T["on Neovim's runtimepath: every config has them"] = function()
  h.with_extend(function()
    local realm = require("dbdash.util.realm").new()
    eq(require("dbdash.db").driver("numbers", realm).name, "numbers")
    eq(vim.tbl_contains(registry.type_names(realm), "progress"), true)
  end)
  -- gone with the directory (a new 'runtimepath' is a new realm)
  eq(vim.tbl_contains(registry.type_names(require("dbdash.util.realm").new()), "progress"), false)
end

T["a dashboard of them runs and draws"] = function()
  require("dbdash.view.dashboard").start(EXAMPLE, { no_show = true })
  local d = assert(sched.get(sched.normalize(EXAMPLE)))
  eq(
    vim.wait(5000, function()
      return d.panels[1].state.result ~= nil
    end, 10),
    true
  )
  local rs = assert(d.panels[1].state.result)
  eq({ rs.row_count, rs.rows[2][2] }, { 8, 14 }) -- n2 x step 7
  require("dbdash.view.dashboard").redraw(d)
  local text = table.concat(vim.api.nvim_buf_get_lines(d.buf, 0, -1, false), "\n")
  eq(text:find("n8", 1, true) ~= nil and text:find("█", 1, true) ~= nil, true)
  eq(text:find("80%", 1, true) ~= nil, true) -- n8: 56 of 70
  -- the config's chart { --track: "·" }, the type's own property
  eq({ text:find("·", 1, true) ~= nil, text:find("░", 1, true) ~= nil }, { true, false })
  sched.stop(d.path)
end

T["their validators check their parts, and say so"] = function()
  local base = "database: { url: 'numbers://', options: { step: %s } }\n"
    .. "query: { sql: '3' }\ncolumns: { label: { role: label }%s }\n"
    .. "show: { type: progress%s }\n"
  eq(
    err_of(base:format("0", ", value: { role: value }", "")):find(
      "[db numbers] step must be positive",
      1,
      true
    ) ~= nil,
    true
  )
  eq(
    err_of(base:format("1", ", value: { role: value }", ", max: -1")):find(
      "[chart progress] max must be a positive number",
      1,
      true
    ) ~= nil,
    true
  )
  eq(
    err_of(base:format("1", "", "")):find("needs a column with role 'value'", 1, true) ~= nil,
    true
  )
  -- and the driver's options as every driver's: one it does not read
  eq(
    err_of(base:format("1, nope: 1", ", value: { role: value }", "")):find("[db numbers]", 1, true)
      ~= nil,
    true
  )
end

return T
