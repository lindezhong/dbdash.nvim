-- The columns model (columns/init.lua, :help dbdash-columns): a panel's `columns` checked
-- against its chart type's roles and properties, and joined to a result.
local C = require("dbdash.columns")
local config = require("dbdash.config")
local resultset = require("dbdash.db.resultset")
local eq = MiniTest.expect.equality

local T = MiniTest.new_set()

-- A chart type of roles: x (required), y (several), label, error (of a column).
local CHART = {
  roles = {
    x = { required = true },
    y = { multi = true },
    label = {},
    error = { of = true, multi = true },
  },
  column_props = { mark = "string" },
}

---What validate raises: "<path>: <message>", or nil when it passes.
local function err(raw, t)
  ---@type boolean, any
  local ok, e = pcall(C.validate, raw, "columns", "demo", t == nil and CHART or t)
  if ok then
    return nil
  end
  return e.path .. ": " .. e.message
end

T["a definition's properties are checked"] = function()
  eq(err({ day = { role = "x", label = "Day", width = 10, sortable = true } }), nil)
  eq(err({ day = { role = "x" }, n = vim.NIL }), nil) -- (no properties: the defaults)
  eq(
    err({ day = { role = "x", colour = "red" } }):match(
      "^columns%.day%.colour: unknown property 'colour' %(known: .*mark.*%)$"
    ) ~= nil,
    true
  )
  eq(
    err({ day = { role = "x", width = 0 } }),
    "columns.day.width: width is an integer of at least 1"
  )
  eq(
    err({ day = { role = "x", align = "middle" } }),
    "columns.day.align: align is left, center or right"
  )
  eq(err({ day = { role = "x", min = true } }), "columns.day.min: min is a number or a string")
  eq(
    err({ day = { role = "x", step = "some" } }),
    'columns.day.step: step is a number above 0, or "any"'
  )
  eq(
    err({ day = { role = "x", type = "hidden" } }):match(
      "^columns%.day%.type: type is a field type: checkbox, "
    ) ~= nil,
    true
  )
  eq(
    err({ day = { role = "x", filter = "role" } }),
    "columns.day.filter: filter is args.<name>: the argument its filter sets"
  )
  eq(err({ day = { role = "x", pattern = "(" } }) ~= nil, true)
  eq(err({ day = { role = "x", hidden = "{% if %}" } }) ~= nil, true)
  eq(err({ day = { role = "x", type = "select" } }), "columns.day.options: a select has options")
  eq(
    err({ day = { role = "x", options = { { label = "A" } } } }),
    "columns.day.options[1]: an option is a value, { value, label } or { group, options }"
  )
  eq(err({ day = "x" }), "columns.day: a column's definition is a mapping of its properties")
  eq(err({ "day" }), "columns: columns is a mapping: a column's name, its definition")
end

T["a chart type's own properties are its own"] = function()
  eq(err({ day = { role = "x", mark = "bar" } }), nil)
  local other = { roles = { x = { required = true } } }
  eq(
    err({ day = { role = "x", mark = "bar" } }, other):match(
      "^columns%.day%.mark: unknown property 'mark'"
    ) ~= nil,
    true
  )
end

T["roles are the chart type's"] = function()
  eq(err({ day = { role = { "x", "label" } }, a = { role = "y" }, b = { role = "y" } }), nil)
  eq(
    err({ day = { role = "z" } }),
    "columns.day.role: chart type 'demo' has no role 'z' (its roles: error, label, x, y)"
  )
  eq(err({ day = { role = {} } }), "columns.day.role: role is a role or a list of roles")
  eq(
    err({ day = { role = "x" }, other = { role = "x" } }),
    "columns.other.role: role 'x' is one column's (day has it)"
  )
  eq(err({ a = { role = "y" } }), "columns: chart type 'demo' needs a column with role 'x'")
  eq(err({}), "columns: chart type 'demo' needs a column with role 'x'")
  eq(
    err({ day = { role = "x" }, e = { role = "error" } }),
    "columns.e.of: role 'error' needs `of`: the column it belongs to"
  )
  eq(
    err({ day = { role = "x" }, e = { role = "error", of = "n" } }),
    "columns.e.of: 'n' is not a column of `columns`"
  )
  eq(err({ day = { role = "x" }, n = { role = "y" }, e = { role = "error", of = "n" } }), nil)
  -- a chart type without roles: none may be written
  eq(err({ day = { role = "x" } }, {}), "columns.day.role: chart type 'demo' has no role 'x'")
end

T["resolve: the defined columns in order, then the others of the result"] = function()
  local defs = C.validate(
    require("dbdash.util.map").from_pairs({
      { "amount", { role = "y", label = "Amount" } },
      { "day", { role = "x" } },
      { "missing", { hidden = true } },
      { "choice", { options = { "a", "b" } } },
    }),
    "columns",
    "demo",
    CHART
  )
  local rs = resultset.new({
    { name = "day", type = "date" },
    { name = "id", type = "integer" },
    { name = "amount", type = "decimal" },
    { name = "choice", type = "string" },
    { name = "flag", type = "boolean" },
    { name = "doc", type = "json" },
  }, {})
  local out = C.resolve(defs, rs)
  local got = {}
  for _, c in ipairs(out) do
    got[#got + 1] = { c.name, c.index or false, c.ltype, c.field, c.label }
  end
  eq(got, {
    { "amount", 3, "decimal", "number", "Amount" },
    { "day", 1, "date", "date", "day" },
    { "missing", false, "unknown", "text", "missing" },
    { "choice", 4, "string", "select", "choice" },
    { "id", 2, "integer", "number", "id" },
    { "flag", 5, "boolean", "checkbox", "flag" },
    { "doc", 6, "json", "textarea", "doc" },
  })
  eq(C.role(out, "x").name, "day")
  eq(
    vim.tbl_map(function(c)
      return c.name
    end, C.roles(out, "y")),
    { "amount" }
  )
  eq(C.role(out, "label"), nil)
  eq(C.by_name(out, "flag").index, 5)
  eq(C.need(out, "x"), 1)
  local ok, e = pcall(C.need, out, "label")
  eq(
    { ok, e },
    { false, "role 'label': no column has it (columns: day, id, amount, choice, flag, doc)" }
  )
end

T["resolve: a role's column not in the result"] = function()
  local defs = C.validate({ when = { role = "x" } }, "columns", "demo", CHART)
  local out = C.resolve(defs, resultset.new({ { name = "day", type = "date" } }, {}))
  local ok, e = pcall(C.need, out, "x")
  eq({ ok, e }, { false, "role 'x': no column 'when' in the result (columns: day)" })
end

-- In a config ------------------------------------------------------------------------------

local function load(text)
  local path = vim.fn.tempname() .. ".yaml"
  vim.fn.writefile(vim.split(text, "\n"), path)
  return config.load(path)
end

local BASE = [[
database:
  url: "sqlite:///:memory:"
query:
  sql: SELECT 1 AS id, 'a' AS name
]]

T["config: columns of a panel, checked by [chart] with the line"] = function()
  local cfg =
    assert(load(BASE .. "columns:\n  id: { key: true, hidden: true }\n  name: { label: Name }\n"))
  eq(
    vim.tbl_map(function(c)
      return c.name
    end, cfg.panels[1].columns),
    { "id", "name" }
  )
  local _, e = load(BASE .. "columns:\n  id: { width: 0 }\n")
  eq(e.message:find(":6:7: [chart] width is an integer of at least 1", 1, true) ~= nil, true)
  _, e = load(BASE .. "columns:\n  id: { role: x }\n")
  eq(e.message:find("[chart] chart type 'table' has no role 'x'", 1, true) ~= nil, true)
  -- a table defines the argument of a filter (charts/table/paging.lua)
  cfg = assert(load(BASE .. "columns:\n  id: { filter: args.who }\n"))
  eq(
    vim.tbl_contains(
      vim.tbl_map(function(a)
        return a.name
      end, cfg.panels[1].visible_args),
      "who"
    ),
    true
  )
  _, e = load(BASE .. "columns:\n  id: { thresholds: 3 }\n")
  eq(e.message:find(":6:7: [chart] thresholds is a list", 1, true) ~= nil, true)
end

T["config: retired fields say what is written instead"] = function()
  local _, e = load(BASE .. "show:\n  time_format: '%Y'\n")
  eq(
    e.message:find(":6:16: [dashboard] show.time_format is gone: times are a result's", 1, true)
      ~= nil,
    true
  )
end

T["config: a chart's show.<role>_column(s) are gone: its columns have roles"] = function()
  local _, e = load(BASE .. "show: { type: line, x_column: day }\n")
  eq(
    e.message:find(
      "[chart] show.x_column is gone: a column's role (columns: { <name>: { role: x } })",
      1,
      true
    ) ~= nil,
    true
  )
  _, e = load(BASE .. "show: { type: parallel, y_columns: [a, b] }\n")
  eq(e.message:find("show.y_columns is gone", 1, true) ~= nil, true)
  eq(e.message:find("role: dimension", 1, true) ~= nil, true)
  -- a heat map's value is required without bins only
  _, e = load(BASE .. "columns: { a: { role: x }, b: { role: y } }\nshow: { type: heatmap }\n")
  eq(e.message:find("needs a column with role 'value'", 1, true) ~= nil, true)
  assert(
    load(BASE .. "columns: { a: { role: x }, b: { role: y } }\nshow: { type: heatmap, bins: 4 }\n")
  )
end

T["config: edit is renamed write; a row's key is its columns of key: true"] = function()
  local _, e = load(BASE .. "edit: { table: t, key: id }\n")
  eq(e.message:find("[dashboard] edit is renamed write", 1, true) ~= nil, true)
  _, e = load(BASE .. "write: { table: t, key: id }\n")
  eq(e.message:find("write.key is gone", 1, true) ~= nil, true)
  _, e = load(BASE .. "write: { table: t }\n")
  eq(e.message:find("a table's rows are found by their key", 1, true) ~= nil, true)
  local cfg = assert(load(BASE .. "columns:\n  name: { key: true }\n  id: { key: true }\n"))
  eq(cfg.panels[1].write.key, { "name", "id" }) -- (a key alone: rows known across refreshes)
  eq(cfg.panels[1].write.table, nil)
end

T["config: with panels, columns belong to one"] = function()
  local text = [[
database:
  url: "sqlite:///:memory:"
columns:
  id: { hidden: true }
panels:
  - query: { sql: SELECT 1 AS id }
]]
  local _, e = load(text)
  eq(
    e.message:find("'columns' belongs to one panel; with panels, set it in each panel", 1, true)
      ~= nil,
    true
  )
  local cfg = assert(load([[
database:
  url: "sqlite:///:memory:"
panels:
  - query: { sql: SELECT 1 AS id }
    columns:
      id: { hidden: true }
  - query: { sql: SELECT 2 AS n }
]]))
  eq(#cfg.panels[1].columns, 1)
  eq(cfg.panels[2].columns, {})
end

return T
