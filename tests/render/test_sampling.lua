local S = require("dbdash.render.charts.lib.sampling")
local eq = MiniTest.expect.equality
local T = MiniTest.new_set()

local function series(n)
  local out = {}
  for i = 1, n do
    out[i] = { x = i, y = math.sin(i / 7) * 10 + (i == 500 and 50 or 0) }
  end
  return out
end

T["fewer points than asked are kept"] = function()
  local pts = series(10)
  eq(S.sample(pts, 20, "lttb"), pts)
  eq(S.sample(series(100), 20, "nope"), series(100))
end

T["lttb keeps the ends and the spike"] = function()
  local out = S.sample(series(1000), 50, "lttb")
  eq(#out, 50)
  eq({ out[1].x, out[#out].x }, { 1, 1000 })
  local spike = false
  for _, p in ipairs(out) do
    spike = spike or p.x == 500
  end
  eq(spike, true)
  for k = 2, #out do
    eq(out[k].x > out[k - 1].x, true)
  end
end

T["max, min, average per bucket"] = function()
  local pts = {
    { x = 1, y = 1 },
    { x = 2, y = 5 },
    { x = 3, y = 2 },
    { x = 4, y = 8 },
    { x = 5, y = 0 },
    { x = 6, y = 4 },
  }
  eq(
    vim.tbl_map(function(p)
      return p.y
    end, S.sample(pts, 3, "max")),
    { 5, 8, 4 }
  )
  eq(
    vim.tbl_map(function(p)
      return p.y
    end, S.sample(pts, 3, "min")),
    { 1, 2, 0 }
  )
  eq(
    vim.tbl_map(function(p)
      return { p.x, p.y }
    end, S.sample(pts, 3, "average")),
    { { 1.5, 3 }, { 3.5, 5 }, { 5.5, 2 } }
  )
end

T["a line chart samples to its pixels"] = function()
  local rows = {}
  for i = 1, 2000 do
    rows[i] = { i, (i * 37) % 101 }
  end
  local rs = require("dbdash.db.resultset").new(
    { { name = "x", type = "integer" }, { name = "y", type = "integer" } },
    rows
  )
  local show = require("tests.helpers").roles({
    type = "line",
    x_column = "x",
    y_column = "y",
    sampling = "lttb",
  })
  local out = require("dbdash.render").render(rs, show, { width = 60, height = 12 })
  eq(#out.lines > 0, true)
  eq(table.concat(out.lines, "\n"):find("error", 1, true), nil) -- (drawn: no render error)
  eq(table.concat(out.lines, "\n"):find("\xe2[\xa0-\xa3]") ~= nil, true) -- braille (U+28xx)
  eq(require("dbdash.render").render(rs, show, { width = 60, height = 12 }).lines, out.lines)
end

return T
