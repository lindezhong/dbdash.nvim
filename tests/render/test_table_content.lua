-- The table's content (charts/table/content.lua): cells' values as read, and cells that
-- changed since the result before (.changed, their title the value they had).
local H = require("tests.perf.helpers")
local content = require("dbdash.render.content")
local resultset = require("dbdash.db.resultset")
local eq = MiniTest.expect.equality

local T = MiniTest.new_set()

local function rs(rows)
  return resultset.new(
    { { name = "id", type = "integer" }, { name = "name", type = "string" } },
    rows
  )
end

---Each row's cells: { text, value, changed?, title? }.
local function cells(chart)
  local out = {}
  for _, row in ipairs(content.list(content.root(chart), "row")) do
    local r = {}
    for _, c in ipairs(content.list(row, "cell")) do
      r[#r + 1] = {
        c.text,
        c.data.value,
        vim.tbl_contains(c.classes, "changed") or nil,
        c.attrs.title,
      }
    end
    out[#out + 1] = r
  end
  return out
end

T["cells keep the value as read; a value the row had otherwise is .changed"] = function()
  local _, chart = H.chart("table")
  local show = { type = "table" }
  content.build(chart, rs({ { 1, "a" }, { 2, "b" } }), show)
  eq(cells(chart), { { { "1", 1 }, { "a", "a" } }, { { "2", 2 }, { "b", "b" } } })
  -- by place without a key
  content.build(chart, rs({ { 1, "a" }, { 2, vim.NIL } }), show)
  eq(cells(chart)[2], { { "2", 2 }, { nil, vim.NIL, true, "name: b → NULL" } })
  -- the same result again (a rebuild for the show): the marks stay
  local same = chart.content.rs
  content.build(chart, same, { type = "table", sort = "id" })
  eq(cells(chart)[2][2][3], true)
end

T["with edit.key, rows are matched by their key, not their place"] = function()
  local _, chart = H.chart("table")
  local show = { type = "table", edit = { key = { "id" } } }
  content.build(chart, rs({ { 1, "a" }, { 2, "b" } }), show)
  content.build(chart, rs({ { 3, "c" }, { 1, "a" }, { 2, "x" } }), show)
  local got = cells(chart)
  eq({ got[1][2][3], got[2][2][3], got[3][2][3] }, { nil, nil, true }) -- a new row is not changed
  eq(got[3][2][4], "name: b → x")
end

return T
