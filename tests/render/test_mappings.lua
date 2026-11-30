local M = require("dbdash.render.charts.lib.mappings")
local eq = MiniTest.expect.equality
local T = MiniTest.new_set()
local NULL = vim.NIL

local MAPS = {
  { value = 1, text = "on", class = "success" },
  { value = "maint", text = "maintenance" },
  { range = { 90, NULL }, text = "high", class = "danger" },
  { range = { NULL, 0 }, class = "info" },
  { pattern = "^err.*", text = "error", class = "danger" },
  { special = "null", text = "unknown" },
  { special = "empty", text = "(empty)" },
  { special = "true", text = "yes" },
}

T["the first mapping that matches"] = function()
  eq(M.match(MAPS, 1), { text = "on", class = "success" })
  eq(M.match(MAPS, "1"), { text = "on", class = "success" }) -- values as text
  eq(M.match(MAPS, "maint"), { text = "maintenance" })
  eq(M.match(MAPS, 95), { text = "high", class = "danger" })
  eq(M.match(MAPS, 90), { text = "high", class = "danger" }) -- from and to are in it
  eq(M.match(MAPS, -3), { class = "info" })
  eq(M.match(MAPS, "error 42"), { text = "error", class = "danger" })
  -- a pattern's text replaces its match, $1 its groups (Grafana: value.replace)
  eq(
    M.match({ { pattern = "^(\\w+)@.*", text = "user $1" } }, "ann@example.org"),
    { text = "user ann" }
  )
  eq(M.match({ { pattern = "\\d+", text = "N" } }, "err 42 at 7"), { text = "err N at 7" })
  eq(M.match(MAPS, NULL), { text = "unknown" })
  eq(M.match(MAPS, nil), { text = "unknown" })
  eq(M.match(MAPS, ""), { text = "(empty)" })
  eq({ M.match(MAPS, true), M.match(MAPS, "true") }, { { text = "yes" }, { text = "yes" } })
  eq(M.match(MAPS, 50), nil)
  eq(M.match(nil, 1), nil)
  eq(M.match({ { special = "nan", text = "NaN!" } }, 0 / 0), { text = "NaN!" })
  eq(M.match({ { special = "null+nan", text = "-" } }, NULL), { text = "-" })
end

T["a bad pattern is an error"] = function()
  local ok, err = pcall(M.match, { { pattern = "(" } }, "x")
  eq(ok, false)
  eq(tostring((err --[[@as table]]).message):find("mappings: pattern (", 1, true) ~= nil, true)
end

T["a mapped text is the whole text; its class before the thresholds'"] = function()
  local N = require("dbdash.render.charts.lib.numbers")
  local C = require("dbdash.render.charts.lib.common")
  local show = {
    unit = "ms",
    mappings = { { value = 0, text = "idle" }, { range = { 1000, NULL }, class = "slow" } },
    thresholds = { { value = 500, class = "warning" } },
  }
  eq(N.text(0, N.spec(show)), "idle")
  eq(N.text(1500, N.spec(show)), "1.50 s") -- a mapping without a text keeps the value's
  eq(C.value_classes(1500, show), { "slow" })
  eq(C.value_classes(700, show), { "warning" })
  eq(
    N.text(vim.NIL, N.spec({ no_value = "–", mappings = { { special = "null", text = "?" } } })),
    "?"
  )
  -- a y axis' ticks are numbers: the show's mappings are not its
  eq(C.axes(show).ynumber.mappings, nil)
  eq(C.axes(show).ynumber.unit, "ms")
end

return T
