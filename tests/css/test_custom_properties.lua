-- Custom properties (ARCHITECTURE.md#styles): --name, read with var(); registered by their
-- owners (a chart type's `properties`) with a parse, inheritance, an initial value and a
-- damage.
local dom = require("dbdash.dom.node")
local document = require("dbdash.dom.document")
local parser = require("dbdash.css.parser")
local style = require("dbdash.css.style")
local properties = require("dbdash.css.properties")
local D = properties.DAMAGE
local eq = MiniTest.expect.equality
local T = MiniTest.new_set({
  hooks = {
    post_case = function()
      properties.registered["--test-width"] = nil
      properties.registered["--test-mode"] = nil
    end,
  },
})

---dashboard > chart > series
local function tree(rules)
  local doc = document.new()
  local chart = doc.root:append(dom.new("chart"))
  local series = chart:append(dom.new("series"))
  doc:set_sheet("author", assert(parser.sheet(rules, vim.tbl_keys(rules))))
  return doc, chart, series
end

local WIDTH = {
  inherited = false,
  initial = 2,
  parse = properties.syntax.int(1),
  damage = "relayout",
}

T["an unregistered custom property inherits and keeps its value as written"] = function()
  local _, chart, series =
    tree({ chart = { ["--accent"] = "DiagnosticWarn", ["--list"] = { 1, 2 } } })
  eq(style.get(chart)["--accent"], "DiagnosticWarn")
  eq(style.get(series)["--accent"], "DiagnosticWarn")
  eq(style.get(series)["--list"], { 1, 2 })
end

T["var() reads a custom property, else its fallback"] = function()
  local _, _, series = tree({
    chart = { ["--accent"] = "DiagnosticWarn" },
    series = {
      color = "var(--accent)",
      ["border-color"] = "var(--missing, DiagnosticOk)",
      width = "var(--missing, 3)",
      ["--copy"] = "var(--accent)",
    },
  })
  local c = style.get(series)
  eq(c.color, "DiagnosticWarn")
  eq(c["border-color"], "DiagnosticOk")
  eq(c.width, 3)
  eq(c["--copy"], "DiagnosticWarn")
end

T["a malformed var() and an unknown property are errors"] = function()
  local _, err = parser.sheet({ chart = { color = "var(accent)" } })
  assert(err)
  eq(err.message:find("expected var%(%-%-name%)") ~= nil, true)
  _, err = parser.sheet({ chart = { color = "var(--a" } })
  eq(err ~= nil, true)
  _, err = parser.sheet({ chart = { hole = 0.5 } })
  assert(err)
  eq(err.message:find("unknown property 'hole'") ~= nil, true)
  -- any --name is a custom property
  eq((parser.sheet({ chart = { ["--hole"] = "anything" } })) ~= nil, true)
end

T["a var() that gives a value that does not parse is unset"] = function()
  local _, chart, series = tree({
    chart = { ["--w"] = "wide", color = "Normal" },
    series = { width = "var(--w)", color = "var(--none)" },
  })
  local c = style.get(series)
  eq(c.width, nil) -- not inherited: its initial value
  eq(c.color, style.get(chart).color) -- inherited: the parent's
end

T["a registered property: its parse, initial value and inheritance"] = function()
  properties.register("--test-width", WIDTH)
  local _, chart, series = tree({ chart = { ["--test-width"] = 5 } })
  eq(style.get(chart)["--test-width"], 5)
  eq(style.get(series)["--test-width"], 2) -- not inherited: initial
  properties.register("--test-mode", {
    inherited = true,
    initial = "a",
    parse = properties.syntax.enum("a", "b"),
    damage = "repaint",
  })
  local _, c2, s2 = tree({ chart = { ["--test-mode"] = "b" } })
  eq(style.get(c2)["--test-mode"], "b")
  eq(style.get(s2)["--test-mode"], "b") -- inherited
  -- a value that does not parse: checked with its rule, and unset when computed
  local rules = assert(parser.sheet({ chart = { ["--test-width"] = "x" } }))
  local err = properties.check(rules)
  assert(err)
  eq({ err.key, err.property }, { "chart", "--test-width" })
  eq(err.message:find("expected an integer") ~= nil, true)
  local _, c3 = tree({ chart = { ["--test-width"] = "x" } })
  eq(style.get(c3)["--test-width"], 2)
  eq(vim.tbl_contains(properties.names(), "--test-width"), true)
end

T["registering a name twice: the same definition, else an error"] = function()
  properties.register("--test-width", WIDTH)
  properties.register("--test-width", WIDTH)
  properties.register("--test-width", vim.tbl_extend("force", {}, WIDTH))
  local ok, err =
    pcall(properties.register, "--test-width", vim.tbl_extend("force", WIDTH, { initial = 9 }))
  eq(ok, false)
  eq(tostring(err):find("registered twice") ~= nil, true)
  eq((pcall(properties.register, "test-width", WIDTH)), false)
end

T["damage: a registered property's own, an unregistered one rebuilds"] = function()
  properties.register("--test-mode", {
    inherited = false,
    initial = "a",
    parse = properties.syntax.enum("a", "b"),
    damage = "repaint",
  })
  eq(style.damage({ ["--test-mode"] = "a" }, { ["--test-mode"] = "b" }), D.repaint)
  eq(style.damage({ ["--free"] = 1 }, {}), D.rebuild)
  eq(style.damage({ ["--test-mode"] = "a" }, { ["--test-mode"] = "a" }), D.none)
end

return T
