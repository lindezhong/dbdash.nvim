-- Expected values from Grafana's fieldReducer tests where the reducer is the same.
local R = require("dbdash.render.charts.lib.reduce")
local eq = MiniTest.expect.equality
local T = MiniTest.new_set()
local NULL = vim.NIL

local function red(values, id)
  return (R.reduce(values, #values, id))
end

T["standard calculations"] = function()
  local v = { 10, 20 }
  eq({ red(v, "first"), red(v, "last"), red(v, "mean"), red(v, "count") }, { 10, 20, 15, 2 })
  eq({ red(v, "diffperc"), red(v, "delta"), red(v, "range"), red(v, "sum") }, { 100, 10, 10, 30 })
  eq({ red({ 100, 200, 300, 400 }, "step"), red({ 100, 200, 300, 400 }, "delta") }, { 100, 300 })
  -- a fall is a counter reset: the rise after it does not count, the next ones do
  eq(red({ 1, 5, 2, 4, 6 }, "delta"), 6)
  eq(red({ 0.5, 3, -2, 8 }, "logmin"), 0.5)
end

T["NULLs are ignored, but first and last are the rows'"] = function()
  local v = { NULL, 200, NULL }
  eq({ red(v, "first"), red(v, "last") }, { nil, nil })
  eq({ red(v, "firstNotNull"), red(v, "lastNotNull"), red(v, "diffperc") }, { 200, 200, 0 })
  eq({ red({ 1, NULL, NULL, 1 }, "count"), red({ 1, NULL, NULL, 1 }, "countAll") }, { 2, 4 })
  eq(red({ 3, NULL, 2, 1, 4 }, "median"), 2.5)
  eq(red({ 0 / 0, 200, 0 / 0 }, "firstNotNull"), 200)
end

T["the other reducers"] = function()
  local v = { 10, 20 }
  eq(
    { red(v, "distinctCount"), red(v, "changeCount"), red(v, "variance"), red(v, "stdDev") },
    { 2, 1, 25, 5 }
  )
  eq(red({ 1, 2, 2, 3, 1 }, "uniqueValues"), "[1, 2, 3]")
  eq(red({ "a", "b", "a" }, "allValues"), "[a, b, a]")
  eq(red({ 5, 1, 4, 2, 3 }, "p50"), 3)
  eq(red({ 5, 1, 4, 2, 3 }, "p99"), 5)
  eq(red({ 5, 1, 4, 2, 3 }, "p1"), 1)
end

T["allIsNull, allIsZero"] = function()
  eq({ red({}, "allIsNull"), red({ NULL, NULL }, "allIsNull") }, { true, true })
  eq({ red({}, "allIsZero"), red({ NULL }, "allIsZero"), red({ 0, 0 }, "allIsZero") }, {
    false,
    false,
    true,
  })
end

T["nothing to reduce, unknown ids, numbers needed"] = function()
  eq({ R.reduce({}, 0, "mean") }, {})
  eq({ R.reduce({ NULL }, 1, "max") }, {})
  eq(select(2, R.reduce({ 1 }, 1, "average")), "unknown reduce 'average'")
  eq(select(2, R.reduce({ "a", "b" }, 2, "sum")), "sum needs numbers")
  eq(red({ "a", "b" }, "count"), 2)
  eq({ R.known("p0"), R.known("p100"), R.known("p95"), R.known("lastNotNull") }, {
    false,
    false,
    true,
    true,
  })
end

T["calcs: several at once"] = function()
  eq(
    R.calcs({ 1, 2, 6 }, 3, { "min", "max", "median", "p50" }),
    { min = 1, max = 6, median = 2, p50 = 2 }
  )
end

T["a column's values: numbers from decimals' text"] = function()
  local rs = require("dbdash.db.resultset").new(
    { { name = "d", type = "decimal" }, { name = "s", type = "string" } },
    { { "1.5", "1.5" }, { NULL, "x" } }
  )
  eq({ R.values(rs, 1) }, { { 1.5, NULL }, 2 })
  eq({ R.values(rs, 2) }, { { "1.5", "x" }, 2 })
end

T["the schema lists every reducer"] = function()
  local schema = require("dbdash.yaml").parse_file("example/dbdash.schema.yaml")
  local listed = vim.deepcopy(schema.definitions.reducer.anyOf[1].enum)
  table.sort(listed)
  eq(listed, R.ids())
end

return T
