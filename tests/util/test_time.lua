local time = require("dbdash.util.time")
local eq = MiniTest.expect.equality
local T = MiniTest.new_set()

local JAN, JUL = 1768478400, 1784116800 -- 2026-01-15 / 2026-07-15 12:00 UTC

T["numbers are seconds; ISO strings without a zone are UTC"] = function()
  eq(time.parse(JUL), JUL)
  eq(time.parse("2026-07-15 12:00"), JUL)
  eq(time.parse("2026-07-15T12:00:00"), JUL)
  eq(time.parse("2026-07-15T12:00:00.5Z"), JUL + 0.5)
  eq(time.parse("2026-07-15"), JUL - 12 * 3600)
  eq(time.parse("2026-07-15T20:00:00+08:00"), JUL)
  eq(time.parse("2026-07-15T06:30-0530"), JUL)
end

T["a zone for strings without one; a string's own zone wins"] = function()
  eq(time.parse("2026-07-15 20:00", nil, "+08:00"), JUL)
  eq(time.parse("2026-07-15 07:00", nil, "-05"), JUL)
  eq(time.parse("2026-07-15 12:00", nil, "UTC"), JUL)
  eq(time.parse("2026-07-15 12:00Z", nil, "+08:00"), JUL)
  local t, err = time.parse("2026-07-15 12:00", nil, "Asia/Shanghai")
  eq(t, nil)
  eq(tostring(err):find("not supported", 1, true) ~= nil, true)
  eq(time.check_zone("local"), nil)
  eq(time.check_zone("+08:00"), nil)
  eq(time.check_zone("Europe/Paris") ~= nil, true)
end

T["formats"] = function()
  eq(time.parse("15/07/2026 12:00", "%d/%m/%Y %H:%M"), JUL)
  eq(time.parse("Jul 15 2026 12:00:00", "%b %d %Y %T"), JUL)
  eq(time.parse("15 July 26, 20h00 +08:00", "%d %B %y, %Hh%M %z"), JUL)
  eq(time.parse("2026.196 12", "%Y.%j %H"), JUL)
  eq(time.parse("100%", "%%"), nil)
  eq(time.parse("2026-07-15", "%d/%m/%Y"), nil)
  eq(time.parse("2026-13-15"), nil)
  eq(time.check_format("%Y-%m-%d"), nil)
  eq(time.check_format("%Q") ~= nil, true)
  eq(time.parse(true), nil)
end

T["shown in the machine's zone"] = function()
  local real = time.local_offset
  ---@diagnostic disable-next-line: duplicate-set-field (replaced for the test)
  time.local_offset = function()
    return 8 * 3600
  end
  local ok, err = pcall(function()
    eq(time.format(JUL, "%Y-%m-%d %H:%M"), "2026-07-15 20:00")
    eq(time.parse("2026-07-15 20:00", nil, "local"), JUL)
    local values, labels = time.ticks(JUL, JUL + 3 * 3600, 3)
    eq(labels, { "20:00", "21:00", "22:00", "23:00" })
    eq(values[1], JUL)
    local _, days = time.ticks(JUL, JUL + 3 * 86400, 3)
    eq(days, { "07-16", "07-17", "07-18" })
    local _, months = time.ticks(JUL, JUL + 120 * 86400, 4)
    eq(months, { "2026-08", "2026-09", "2026-10", "2026-11" })
    -- 25 days without a first of a month: weeks (Mondays) instead
    local _, weeks =
      time.ticks(assert(time.parse("2026-11-02")) - 8 * 3600, assert(time.parse("2026-11-27")), 3)
    eq(weeks, { "11-02", "11-09", "11-16", "11-23" })
  end)
  time.local_offset = real
  assert(ok, err)
end

---What util/time does in a Neovim whose TZ is `tz`.
local function in_tz(tz)
  local r = vim
    .system({ vim.v.progpath, "--headless", "--clean", "-l", "tests/util/time_zone_child.lua" }, {
      env = { TZ = tz },
      text = true,
    })
    :wait()
  assert(r.code == 0, r.stderr)
  return vim.json.decode(r.stdout)
end

---What the child reports in a zone `jan` / `jul` seconds east of UTC.
local function expected(jan, jul)
  local function hm(t)
    return os.date("!%H:%M", t)
  end
  return {
    offset_jan = jan,
    offset_jul = jul,
    utc = JUL,
    given = JUL - 8 * 3600,
    own_zone = JUL - 19800,
    local_jul = JUL - jul,
    local_jan = JAN - jan,
    shown_jul = "2026-07-15 12:00",
    shown_jan = "2026-01-15 12:00",
    hour_labels = (function()
      -- whole hours of the zone's wall clock from 12:00 UTC to 18:00 UTC
      local out, w = {}, math.ceil((JUL + jul) / 3600) * 3600
      while w <= JUL + jul + 6 * 3600 do
        out[#out + 1] = hm(w)
        w = w + 3600
      end
      return out
    end)(),
    day_labels = { "01-16", "01-17", "01-18", "01-19", "01-20" },
  }
end

-- POSIX zones (glibc and the Windows CRT read them): UTC, +8, +5:30, US Eastern with DST
local ZONES = {
  { "UTC0", 0, 0 },
  { "CST-8", 8 * 3600, 8 * 3600 },
  { "IST-5:30", 19800, 19800 },
  { "EST5EDT", -5 * 3600, -4 * 3600 },
}
if vim.fn.has("win32") == 0 then
  -- zone names, from the system's zone files
  for _, z in ipairs({
    { "America/New_York", -5 * 3600, -4 * 3600 },
    { "Australia/Lord_Howe", 11 * 3600, 10 * 3600 + 1800 }, -- DST of half an hour
  }) do
    if vim.uv.fs_stat("/usr/share/zoneinfo/" .. z[1]) then
      ZONES[#ZONES + 1] = z
    end
  end
end

for _, z in ipairs(ZONES) do
  T["machine zone " .. z[1]] = function()
    local got = in_tz(z[1])
    local want = expected(z[2], z[3])
    eq(got, want)
  end
end

return T
