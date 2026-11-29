-- Run by tests/util/test_time.lua in a Neovim whose TZ is set: prints what util/time does
-- in that zone as JSON.
vim.opt.runtimepath:prepend(vim.fn.getcwd())
local time = require("dbdash.util.time")
local jan, jul = 1768478400, 1784116800 -- 2026-01-15 / 2026-07-15 12:00 UTC
local out = {
  offset_jan = time.local_offset(jan),
  offset_jul = time.local_offset(jul),
  utc = time.parse("2026-07-15 12:00"),
  given = time.parse("2026-07-15 12:00", nil, "+08:00"),
  own_zone = time.parse("2026-07-15T12:00:00+05:30", nil, "local"),
  local_jul = time.parse("2026-07-15 12:00", nil, "local"),
  local_jan = time.parse("15/01/2026 12:00", "%d/%m/%Y %H:%M", "local"),
  shown_jul = time.format(assert(time.parse("2026-07-15 12:00", nil, "local")), "%Y-%m-%d %H:%M"),
  shown_jan = time.format(assert(time.parse("2026-01-15 12:00", nil, "local")), "%Y-%m-%d %H:%M"),
}
local _, labels = time.ticks(jul, jul + 6 * 3600, 6)
out.hour_labels = labels
local _, days = time.ticks(jan, jan + 5 * 86400, 5)
out.day_labels = days
io.stdout:write(vim.json.encode(out))
