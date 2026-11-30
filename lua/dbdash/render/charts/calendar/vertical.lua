-- A calendar turned upright (ECharts calendar orient: vertical): a row per week, a column
-- per weekday, each day a block in the color of its value; each month's name left of the
-- week of its 1st:
--        Mo Tu We Th Fr Sa Su
--   Nov  ■  ■  ■  ■  ■  ■  ■
--        ■  ·  ■  ■  ■  ■  ■
--   0 █████████ 12
-- Days of more than one year are a block a year under its year; month-divider { display:
-- block } puts │ between the last day of a month and the 1st of the next in a week. When
-- the weeks do not fit, the latest ones show.
local K = require("dbdash.render.charts.calendar.common")
local R = require("dbdash.render.charts.calendar.render")

local M = { name = "vertical" }

local SHORT = { "Mo", "Tu", "We", "Th", "Fr", "Sa", "Su" }

---A year's block: the weekdays' header, then a line per week.
local function block(ctx, out, days, d, fit)
  local left = 5 -- a month's name and the gap after it
  local header, wg = (" "):rep(left), ctx.css:hl("weekday")
  for k = 0, 6 do
    header = header .. SHORT[K.weekday(days.start + k) + 1] .. (k < 6 and " " or "")
  end
  out.add(header, { { left, #header, wg } })
  local divider = ctx.css:get("month-divider").display ~= "none"
  local weeks = K.weeks(days)
  local first_week = math.max(0, weeks - fit)
  for w = first_week, weeks - 1 do
    local label = K.month_label(days, w, first_week) or ""
    local line = label .. (" "):rep(left - #label)
    local spans = label ~= "" and { { 0, #label, ctx.css:hl("month") } } or {}
    for k = 0, 6 do
      local day = days.start + w * 7 + k
      local text, group = "  ", nil
      if day >= days.first and day <= days.last then
        local c = d.color_of(day)
        if c then
          text, group = "■", ctx.color(c)
        else
          text, group = d.empty.text, d.empty.group
        end
      end
      local s = #line
      line = line .. text
      if group then
        spans[#spans + 1] = { s, #line, group }
      end
      if k < 6 then
        local split = divider
          and day >= days.first
          and day < days.last
          and K.month(day) ~= K.month(day + 1)
        if split then
          spans[#spans + 1] = { #line, #line + #"│", ctx.css:hl("month-divider") }
          line = line .. "│"
        else
          line = line .. " "
        end
        line = line .. " "
      end
    end
    out.add((line:gsub(" +$", "")), spans)
  end
  return left
end

function M.render(rs, show, ctx)
  local out = R.out()
  local d = R.setup(rs, show, ctx, out)
  if not d then
    return out
  end
  local years = K.years(d.days)
  local fit = math.max(4, (ctx.plot_height or ctx.height) - 2)
  local left = 0
  for i, days in ipairs(years) do
    if #years > 1 then
      local y = tostring(days.year)
      out.add(y, { { 0, #y, ctx.css:hl("year") } })
    end
    left = block(ctx, out, days, d, fit)
    if i < #years then
      out.add("")
    end
  end
  return require("dbdash.render.charts.lib.colorscale").legend(ctx, out, d.scale, left, show)
end

return M
