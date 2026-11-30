-- A calendar's days: the value of each day of the machine's calendar (the rows of a day
-- added up), the weeks they are in, and their labels.
local C = require("dbdash.render.charts.lib.common")
local X = require("dbdash.render.charts.lib.timeaxis")
local time = require("dbdash.util.time")
local nn = require("dbdash.util.null").nn

local M = {}

local DAY = 86400

---The day of time `t` on the machine's calendar: days since 1970-01-01.
function M.day_of(t)
  return math.floor((t + time.local_offset(t)) / DAY)
end

---The weekday of a day: 0 Monday ... 6 Sunday (1970-01-01 was a Thursday).
function M.weekday(d)
  return (d + 3) % 7
end

---@class dbdash.render.charts.calendar.Days
---@field values table<integer, number> the value of each day with data
---@field first integer the first day shown
---@field last integer the last day shown
---@field lo number the smallest value
---@field hi number the largest value
---@field start integer the first day of the first week

---The days of the rows: x_column (a time; the day it is in) and value_column (added up per
---day), from the first to the last (show.range: [from, to]); nil without rows.
---@return dbdash.render.charts.calendar.Days?
function M.days(rs, show)
  local xi = C.col(rs, nn(show.x_column), "x_column")
  local vi = C.col(rs, nn(show.value_column), "value_column")
  local values, first, last = {}, nil, nil
  for _, row in ipairs(rs.rows) do
    local t, v = X.parse(row[xi], show), C.num(row[vi])
    if t and v then
      local d = M.day_of(t)
      values[d] = (values[d] or 0) + v
      first, last = math.min(first or d, d), math.max(last or d, d)
    end
  end
  local range = nn(show.range)
  if type(range) == "table" then
    local from, to = X.value(nn(range[1]), show), X.value(nn(range[2]), show)
    first = from and M.day_of(from) or first
    last = to and M.day_of(to) or last
  end
  if not first or not last or last < first then
    return nil
  end
  local lo, hi
  for d, v in pairs(values) do
    if d >= first and d <= last then
      lo, hi = math.min(lo or v, v), math.max(hi or v, v)
    end
  end
  local week_start = nn(show.week_start) == "sunday" and 6 or 0
  local start = first - (M.weekday(first) - week_start) % 7
  return {
    values = values,
    first = first,
    last = last,
    lo = lo or 0,
    hi = hi or 0,
    start = start,
    week_start = week_start,
  }
end

---How many weeks from the first's to the last's.
function M.weeks(days)
  return math.floor((days.last - days.start) / 7) + 1
end

-- The labels are English abbreviations, as GitHub's, whatever the machine's language
-- (os.date's %a and %b follow it: "周一", "11月").
local WEEKDAYS = { "Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun" }
local MONTHS =
  { "Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec" }

---The label of the row of day `r` of a week (Mon, Wed, Fri; with Sunday first Sun, Tue,
---Thu, Sat: every other day).
function M.weekday_label(days, r)
  return WEEKDAYS[M.weekday(days.start + r) + 1]
end

---The year, month and day of day number `d` (days since 1970-01-01, before it too:
---Windows' os.date has no times before 1970), Howard Hinnant's civil_from_days.
---@return integer year, integer month, integer day
function M.civil(d)
  local z = d + 719468
  local era = math.floor(z / 146097)
  local doe = z - era * 146097
  local yoe = math.floor(
    (doe - math.floor(doe / 1460) + math.floor(doe / 36524) - math.floor(doe / 146096)) / 365
  )
  local doy = doe - (365 * yoe + math.floor(yoe / 4) - math.floor(yoe / 100))
  local mp = math.floor((5 * doy + 2) / 153)
  local day = doy - math.floor((153 * mp + 2) / 5) + 1
  local month = mp < 10 and mp + 3 or mp - 9
  return yoe + era * 400 + (month <= 2 and 1 or 0), month, day
end

---Day number of a year, month and day (Howard Hinnant's days_from_civil).
function M.day_number(y, m, d)
  y = m <= 2 and y - 1 or y
  local era = math.floor(y / 400)
  local yoe = y - era * 400
  local mp = m > 2 and m - 3 or m + 9
  local doy = math.floor((153 * mp + 2) / 5) + d - 1
  local doe = yoe * 365 + math.floor(yoe / 4) - math.floor(yoe / 100) + doy
  return era * 146097 + doe - 719468
end

---The month (1..12) of day number `d`.
function M.month(d)
  return select(2, M.civil(d))
end

---The days split by year (a block each, ECharts' calendar per year): each its own first,
---last and week start, and its year; the days themselves when they are in one year.
---@return (dbdash.render.charts.calendar.Days|{ year: integer })[]
function M.years(days)
  local y0, y1 = M.civil(days.first), M.civil(days.last)
  local out = {}
  for y = y0, y1 do
    local b = setmetatable({
      year = y,
      first = math.max(days.first, M.day_number(y, 1, 1)),
      last = math.min(days.last, M.day_number(y, 12, 31)),
    }, { __index = days })
    b.start = b.first - (M.weekday(b.first) - days.week_start) % 7
    out[#out + 1] = b
  end
  return out
end

---The month whose 1st is in the week at column `w` ("Nov"), else for the first week shown
---its own month (and true: it gives way to the next label), else nil.
---@return string? label, boolean? fallback
function M.month_label(days, w, first_week)
  local function month(d)
    return MONTHS[select(2, M.civil(d))]
  end
  local d0 = days.start + w * 7
  for k = 0, 6 do -- a 1st among the days shown (not the next year's of a year's block)
    local d = d0 + k
    if d >= days.first and d <= days.last and select(3, M.civil(d)) == 1 then
      return month(d), false
    end
  end
  if w == first_week then
    return month(math.max(d0, days.first)), true
  end
  return nil, nil
end

return M
