-- Dates and times.
--
-- Times are seconds since the epoch. Strings are read as ISO 8601 or in a strftime-like
-- format; a string without a zone is in the zone given to parse (UTC when none). What is
-- shown to the user is in the machine's zone (M.local_offset).
local M = {}

---Days since 1970-01-01 of a civil date (proleptic Gregorian).
local function days_from_civil(y, m, d)
  y = m <= 2 and y - 1 or y
  local era = math.floor(y / 400)
  local yoe = y - era * 400
  local doy = math.floor((153 * (m + (m > 2 and -3 or 9)) + 2) / 5) + d - 1
  local doe = yoe * 365 + math.floor(yoe / 4) - math.floor(yoe / 100) + doy
  return era * 146097 + doe - 719468
end

---Seconds since the epoch of a wall-clock time read as UTC.
local function civil(y, mo, d, h, mi, s)
  return days_from_civil(y, mo, d) * 86400 + (h or 0) * 3600 + (mi or 0) * 60 + (s or 0)
end

---Milliseconds since the epoch from an ISO-8601 date string (UTC or with offset); nil and
---a message when it is not one.
---@param s string
---@return number? ms, string? err
function M.iso_to_ms(s)
  local y, mo, d, h, mi, sec, frac, tz =
    s:match("^(%d%d%d%d)%-(%d%d)%-(%d%d)[T ]?(%d?%d?):?(%d?%d?):?(%d?%d?)%.?(%d*)(.*)$")
  if not y then
    return nil, ("cannot parse date %q"):format(s)
  end
  local secs = civil(
    tonumber(y),
    tonumber(mo),
    tonumber(d),
    tonumber(h) or 0,
    tonumber(mi) or 0,
    tonumber(sec) or 0
  )
  local ms = secs * 1000 + (frac ~= "" and math.floor(tonumber("0." .. frac) * 1000 + 0.5) or 0)
  if tz ~= "" and tz ~= "Z" then
    local sign, th, tm = tz:match("^([+-])(%d%d):?(%d%d)$")
    if not sign then
      return nil, ("cannot parse time zone in %q"):format(s)
    end
    local off = (tonumber(th) * 60 + tonumber(tm)) * 60000
    ms = sign == "+" and ms - off or ms + off
  end
  return ms
end

---The offset of the machine's zone from UTC at time `t` (default now), in seconds, daylight
---saving time included. From os.date's local and UTC fields, so it works wherever os.date
---does (on Windows `%z` is the zone's name, not an offset).
---@param t number?
---@return integer
function M.local_offset(t)
  t = math.floor(t or os.time())
  local l = os.date("*t", t) --[[@as osdate]]
  return civil(l.year, l.month, l.day, l.hour, l.min, l.sec) - t
end

---An offset in seconds from "+08:00", "+0800", "+08", "-05:30" or "Z"; nil when it is not one.
local function offset_of(s)
  if s == "Z" or s == "z" then
    return 0
  end
  local sign, h, m = s:match("^([+-])(%d%d):?(%d?%d?)$")
  if not sign or (#m == 1) then
    return nil
  end
  local off = tonumber(h) * 3600 + (tonumber(m) or 0) * 60
  return sign == "-" and -off or off
end

---A zone: "UTC" / "Z" / an offset ("+08:00") / "local" (the machine's).
---@return (integer|"local")? zone, string? err
local function zone_of(zone)
  if zone == nil or zone == "UTC" or zone == "utc" then
    return 0
  elseif zone == "local" then
    return "local"
  end
  local off = type(zone) == "string" and offset_of(zone)
  if off then
    return off
  end
  return nil,
    ("unknown time zone %q: use UTC, an offset such as +08:00, or local (zone names such as Asia/Shanghai are not supported)"):format(
      tostring(zone)
    )
end

---`t` written with an os.date format on the wall clock of `zone` (as M.parse reads it:
---"UTC", default, an offset, "local").
---@param t number
---@param fmt string
---@param zone string?
---@return string? text, string? err
function M.format_in(t, fmt, zone)
  local z, err = zone_of(zone)
  if not z then
    return nil, err
  end
  if z == "local" then
    return tostring(os.date(fmt, math.floor(t)))
  end
  return tostring(os.date("!" .. fmt, math.floor(t) + z))
end

---Seconds since the epoch of a wall-clock time (read as UTC) in `zone`.
local function in_zone(wall, zone)
  if zone ~= "local" then
    return wall - zone
  end
  -- the time whose local wall clock is `wall`: in a daylight saving gap, the later offset
  local t = wall - M.local_offset(wall)
  return wall - M.local_offset(t)
end

local MONTHS = {
  jan = 1,
  feb = 2,
  mar = 3,
  apr = 4,
  may = 5,
  jun = 6,
  jul = 7,
  aug = 8,
  sep = 9,
  oct = 10,
  nov = 11,
  dec = 12,
}

-- strftime directives a format may have: the pattern of each and the field it sets
local DIRECTIVES = {
  Y = { "([+-]?%d%d%d%d)", "year" },
  y = { "(%d%d)", "yy" },
  m = { "(%d%d?)", "month" },
  d = { "(%d%d?)", "day" },
  e = { "%s?(%d%d?)", "day" },
  H = { "(%d%d?)", "hour" },
  M = { "(%d%d)", "min" },
  S = { "(%d%d)", "sec" },
  f = { "(%d+)", "frac" },
  j = { "(%d%d?%d?)", "yday" },
  b = { "(%a%a%a)%a*", "mon" },
  B = { "(%a%a%a)%a*", "mon" },
  z = { "([Zz+-][%d:]*)", "zone" },
}

local compiled = {}

---A format as a Lua pattern and the field of each capture.
local function compile(fmt)
  local hit = compiled[fmt]
  if hit then
    return hit[1], hit[2]
  end
  local pat, fields, i = { "^%s*" }, {}, 1
  while i <= #fmt do
    local c = fmt:sub(i, i)
    if c == "%" then
      local d = fmt:sub(i + 1, i + 1)
      if d == "%" then
        pat[#pat + 1] = "%%"
      elseif d == "T" then
        pat[#pat + 1] = "(%d%d?):(%d%d):(%d%d)"
        vim.list_extend(fields, { "hour", "min", "sec" })
      elseif DIRECTIVES[d] then
        pat[#pat + 1] = DIRECTIVES[d][1]
        fields[#fields + 1] = DIRECTIVES[d][2]
      else
        error(("time_format %q: %%%s is not supported"):format(fmt, d), 0)
      end
      i = i + 2
    else
      pat[#pat + 1] = c:match("%s") and "%s+" or c:gsub("%p", "%%%0")
      i = i + 1
    end
  end
  pat[#pat + 1] = "%s*$"
  local p = table.concat(pat)
  compiled[fmt] = { p, fields }
  return p, fields
end

---The fields of `s` read with `fmt`, or nil.
local function fields_by_format(s, fmt)
  local pat, names = compile(fmt)
  local caps = { s:match(pat) }
  if #caps == 0 then
    return nil
  end
  local f = {}
  for i, name in ipairs(names) do
    f[name] = caps[i]
  end
  return f
end

---The fields of an ISO 8601 string, or nil.
local function fields_by_iso(s)
  local y, mo, d, rest = s:match("^%s*([+-]?%d%d%d%d)%-(%d%d)%-(%d%d)(.-)%s*$")
  if not y then
    return nil
  end
  local f = { year = y, month = mo, day = d }
  if rest == "" then
    return f
  end
  local h, mi, tail = rest:match("^[Tt ](%d%d):(%d%d)(.*)$")
  if not h then
    return nil
  end
  f.hour, f.min = h, mi
  local sec, tail2 = tail:match("^:(%d%d)(.*)$")
  if sec then
    f.sec, tail = sec, tail2
    local frac, tail3 = tail:match("^[.,](%d+)(.*)$")
    if frac then
      f.frac, tail = frac, tail3
    end
  end
  tail = vim.trim(tail)
  if tail ~= "" then
    f.zone = tail
  end
  return f
end

---Seconds since the epoch of a time column's value: a number is seconds since the epoch; a
---string is read with `fmt` (strftime-like: %Y %y %m %d %e %H %M %S %f %j %b %B %z %T %%),
---else as ISO 8601 ("2026-11-29", "2026-11-29 12:00", "2026-11-29T12:00:00.5+08:00"). A
---string without a zone is in `zone`: "UTC" (default), an offset ("+08:00") or "local" (the
---machine's). nil and a message when it is not a time.
---@param v any
---@param fmt string?
---@param zone string?
---@return number? t, string? err
function M.parse(v, fmt, zone)
  if type(v) == "number" then
    return v
  elseif type(v) == "cdata" then
    return tonumber(v)
  elseif type(v) ~= "string" then
    return nil, "not a time"
  end
  local z, zerr = zone_of(zone)
  if z == nil then
    return nil, zerr
  end
  local f
  if fmt then
    f = fields_by_format(v, fmt)
  else
    f = fields_by_iso(v)
  end
  if not f then
    return nil, ("cannot read %q as a time%s"):format(v, fmt and (" in " .. fmt) or "")
  end
  local year = tonumber(f.year)
  if not year and f.yy then
    local yy = tonumber(f.yy)
    year = yy < 69 and 2000 + yy or 1900 + yy -- POSIX %y
  end
  year = year or 1970
  local month = tonumber(f.month)
  if not month and f.mon then
    month = MONTHS[f.mon:lower()]
    if not month then
      return nil, ("cannot read %q as a time: unknown month %q"):format(v, f.mon)
    end
  end
  local day = tonumber(f.day) or 1
  if f.yday and not month then
    month, day = 1, tonumber(f.yday) or 1
  end
  month = month or 1
  local h, mi, s = tonumber(f.hour) or 0, tonumber(f.min) or 0, tonumber(f.sec) or 0
  if month < 1 or month > 12 or day < 1 or (not f.yday and day > 31) or h > 24 or mi > 59 then
    return nil, ("cannot read %q as a time: out of range"):format(v)
  end
  local wall = civil(year, month, day, h, mi, s)
  if f.frac then
    wall = wall + tonumber("0." .. f.frac)
  end
  if f.zone then
    local off = offset_of(f.zone)
    if not off then
      return nil, ("cannot read the time zone of %q"):format(v)
    end
    return wall - off
  end
  return in_zone(wall, z)
end

---Whether `zone` is one parse takes: nil, or a message.
---@return string?
function M.check_zone(zone)
  local _, err = zone_of(zone)
  return err
end

---Whether `fmt` is a format parse takes: nil, or a message.
---@return string?
function M.check_format(fmt)
  local ok, err = pcall(compile, fmt)
  return not ok and tostring(err) or nil
end

---The fields of `t` on the machine's wall clock (os.date's "*t", without isdst).
local function wall_fields(t)
  local w = math.floor(t + M.local_offset(t))
  return os.date("!*t", w), --[[@as osdate]]
    w
end

---`t` shown in the machine's zone with an os.date format ("%Y-%m-%d %H:%M").
---@param t number
---@param fmt string
---@return string
function M.format(t, fmt)
  local _, w = wall_fields(t)
  return os.date("!" .. fmt, w) --[[@as string]]
end

local MINUTE, HOUR, DAY = 60, 3600, 86400

-- tick steps: seconds, or months for calendar steps
local STEPS = {
  { 1 },
  { 2 },
  { 5 },
  { 10 },
  { 15 },
  { 30 },
  { MINUTE },
  { 2 * MINUTE },
  { 5 * MINUTE },
  { 10 * MINUTE },
  { 15 * MINUTE },
  { 30 * MINUTE },
  { HOUR },
  { 2 * HOUR },
  { 3 * HOUR },
  { 6 * HOUR },
  { 12 * HOUR },
  { DAY },
  { 2 * DAY },
  { 7 * DAY, week = true },
  { 30 * DAY, months = 1 },
  { 91 * DAY, months = 3 },
  { 182 * DAY, months = 6 },
  { 365 * DAY, months = 12 },
}

---The label format for ticks `step` seconds apart over `span` seconds.
local function tick_format(step, span)
  if step.months then
    return step.months >= 12 and "%Y" or "%Y-%m"
  elseif step[1] >= DAY then
    return "%m-%d"
  elseif step[1] < MINUTE then
    return "%H:%M:%S"
  end
  return span > DAY and "%m-%d %H:%M" or "%H:%M"
end

---Ticks of a time axis from `lo` to `hi` (seconds), at most about `n`, on round times of
---the machine's wall clock (whole hours, midnights, Mondays, firsts of months).
---@param lo number
---@param hi number
---@param n integer
---@param fmt string? the labels' os.date format (default: by the step)
---@return number[] values, string[] labels
function M.ticks(lo, hi, n, fmt)
  n = math.max(n, 1)
  local span = hi - lo
  local k = #STEPS
  for i, s in ipairs(STEPS) do
    if span / s[1] <= n then
      k = i
      break
    end
  end
  -- a step that falls on fewer than two round times in the range gives way to a finer one
  -- (25 days without a first of a month: weeks)
  local values = M.tick_values(lo, hi, STEPS[k])
  while #values < 2 and k > 1 do
    k = k - 1
    values = M.tick_values(lo, hi, STEPS[k])
  end
  fmt = fmt or tick_format(STEPS[k], span)
  local labels = {}
  for i, t in ipairs(values) do
    labels[i] = M.format(t, fmt)
  end
  return values, labels
end

---The round times of `step` from lo to hi.
---@return number[]
function M.tick_values(lo, hi, step)
  local values = {}
  if step.months then
    local f = wall_fields(lo)
    -- the first month on the step at or after lo
    local idx = math.ceil((f.year * 12 + (f.month - 1)) / step.months) * step.months
    while true do
      local t = in_zone(civil(math.floor(idx / 12), idx % 12 + 1, 1), "local")
      if t > hi then
        break
      end
      if t >= lo then
        values[#values + 1] = t
      end
      idx = idx + step.months
    end
    return values
  end
  local s = step[1]
  local _, w = wall_fields(lo)
  local base = step.week and 4 * DAY or 0 -- 1970-01-05 was a Monday
  local wall = math.ceil((w - base) / s) * s + base
  local off = lo - w
  while wall + off <= hi do
    -- each tick on the wall clock: its own offset (daylight saving time)
    local t = s >= DAY and in_zone(wall, "local") or wall + off
    if t >= lo and t <= hi then
      values[#values + 1] = t
    end
    wall = wall + s
  end
  return values
end

return M
