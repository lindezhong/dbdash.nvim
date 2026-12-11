-- Sampling (show.sampling, lib/sampling) makes a line of many points cheaper to draw: a
-- line of 100000 points, sampled to the plot's pixels, renders in less time than drawn
-- whole, and within a budget (about 3x the time measured, 115 ms). DBDASH_PERF=0 skips it.
local H = require("tests.perf.helpers")
local render = require("dbdash.render")
local eq = MiniTest.expect.equality

local T = MiniTest.new_set()

T["a sampled line of 100000 points: faster than drawn whole, within its budget"] = function()
  if not H.timing_enabled() then
    MiniTest.skip("DBDASH_PERF=0")
  end
  local rows = {}
  for i = 1, 100000 do
    rows[i] = { i, (i * 37) % 101 }
  end
  local rs = require("dbdash.db.resultset").new(
    { { name = "x", type = "integer" }, { name = "y", type = "integer" } },
    rows
  )
  local function draw(sampling)
    return H.measure(function()
      render.render(
        rs,
        require("tests.helpers").roles({
          type = "line",
          x_column = "x",
          y_column = "y",
          sampling = sampling,
        }),
        { width = 120, height = 30 }
      )
    end, 3)
  end
  local whole, sampled = draw(nil), draw("lttb")
  MiniTest.add_note(("100000 points: %.0f ms whole, %.0f ms sampled (lttb)"):format(whole, sampled))
  eq(sampled < whole, true)
  eq(sampled < 350, true)
end

return T
