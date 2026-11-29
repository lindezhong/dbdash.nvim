local S = require("dbdash.render.charts.lib.scales")
local eq = MiniTest.expect.equality
local T = MiniTest.new_set()

local function near(a, b)
  return math.abs(a - b) < 1e-9
end

T["linear, log and symlog place values and invert"] = function()
  local lin, log, sym = S.of(nil), S.of("log"), S.of("symlog", 10)
  eq({ lin.name, lin.fwd(-3), lin.rounds }, { "linear", -3, false })
  eq({ log.fwd(1000), log.fwd(0), log.fwd(-1), log.inv(2), log.rounds }, { 3, nil, nil, 100, true })
  eq(
    { sym.fwd(0), near(assert(sym.fwd(90)), 1), near(assert(sym.fwd(-90)), -1) },
    { 0, true, true }
  )
  local a, b = assert(sym.fwd(1234)), assert(sym.fwd(-0.5))
  eq({ near(sym.inv(a), 1234), near(sym.inv(b), -0.5) }, { true, true })
  eq(S.of("time").name, "linear") -- times are placed as they are
  eq(S.of("log", nil, true).reverse, true)
end

T["ticks: powers of ten; symlog at 0 and ±t·10^k"] = function()
  eq({ S.of("log").ticks({}, 0, 3, 5) }, { { 0, 1, 2, 3 }, { "1", "10", "100", "1000" } })
  local sym = S.of("symlog")
  local values, labels = sym.ticks({}, assert(sym.fwd(-100)), assert(sym.fwd(100)), 5)
  eq(labels, { "-100", "-10", "-1", "0", "1", "10", "100" })
  eq(#values, 7)
end

T["the axes' soft limits, centered zero, reverse (C.axes, C.limits)"] = function()
  local C = require("dbdash.render.charts.lib.common")
  local ctx = {
    limits = function(lo, hi)
      return lo, hi
    end,
  }
  eq({ C.limits(ctx, 5, 8, nil, nil, { min = 0, max = 10 }) }, { 0, 10 })
  eq({ C.limits(ctx, 5, 8, nil, nil, { min = 6 }) }, { 5, 8 }) -- soft: never narrower
  eq({ C.limits(ctx, -2, 8, nil, nil, { centered = true }) }, { -8, 8 })
  eq({ C.limits(ctx, 5, 8, 1, nil, { min = 3 }) }, { 1, 8 }) -- min_value wins
  local axes = C.axes({
    axes = { y_axis = { scale = "symlog", linear_threshold = 5, reverse = true, soft_max = 50 } },
  })
  eq({ axes.yscale.name, axes.yscale.reverse, axes.ysoft.max }, { "symlog", true, 50 })
  eq(near(assert(axes.yscale.fwd(45)), 1), true)
end

return T
