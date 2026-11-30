-- What a calendar's renderers share: the month line, the rows of weekdays with their
-- labels, the cells (each renderer's), and the scale under them (a heat map's). Days of
-- more than one year are a block a year, each under its year (ECharts' calendar a year).
-- month-divider { display: block }: │ between a day and the next week's same weekday of
-- another month (where cells have a blank column after them), a stepped line.
local K = require("dbdash.render.charts.calendar.common")
local W = require("dbdash.util.width")

local M = {}

---The lines and their highlight spans ({ col_s, col_e, group }).
function M.out()
  local out = { lines = {}, hl = {} }
  function out.add(text, spans)
    out.lines[#out.lines + 1] = text
    for _, sp in ipairs(spans or {}) do
      out.hl[#out.hl + 1] = { row = #out.lines - 1, col_s = sp[1], col_e = sp[2], group = sp[3] }
    end
  end
  return out
end

---What every renderer needs of the days: their color scale, a day's color, the look of an
---empty day; nil and a note without days.
function M.setup(rs, show, ctx, out)
  local days = K.days(rs, show)
  if not days then
    local msg = "(no days with a value)"
    out.add(msg, { { 0, #msg, ctx.css:hl("note") } })
    return nil
  end
  local scale =
    require("dbdash.render.charts.lib.colorscale").colors(show, { lo = days.lo, hi = days.hi }, ctx)
  local empty_style = ctx.css:get("cell", { classes = { "empty" } })
  return {
    days = days,
    scale = scale,
    color_of = function(d)
      local v = days.values[d]
      return v and scale.color(v) or nil
    end,
    empty = {
      text = type(empty_style.content) == "string" and empty_style.content or "·",
      group = ctx.css:hl("cell", { classes = { "empty" } }),
    },
  }
end

---The month line over the weeks first_week..weeks-1 (`left` columns in, `cw` a week):
---each month's name over the week of its 1st.
local function month_line(ctx, out, days, first_week, weeks, left, cw)
  local placed = {} -- { col, label, fallback }
  for w = first_week, weeks - 1 do
    local col = left + (w - first_week) * cw
    local label, fallback = K.month_label(days, w, first_week)
    local last = placed[#placed]
    if label and last and col < last.col + W.width(last.label) + 1 and last.fallback then
      placed[#placed] = nil -- the first week's month gives way to the 1st of the next
      last = placed[#placed]
    end
    if label and (not last or col >= last.col + W.width(last.label) + 1) then
      placed[#placed + 1] = { col = col, label = label, fallback = fallback }
    end
  end
  local month, spans = "", {}
  for _, p in ipairs(placed) do
    month = month .. string.rep(" ", p.col - W.width(month)) .. p.label
    spans[#spans + 1] = { #month - #p.label, #month, ctx.css:hl("month") }
  end
  out.add(month, spans)
end

---A year's block: its month line, then its rows of weekdays.
local function block(ctx, out, days, o, d)
  local labels, lw = {}, 0
  for r = 0, o.lines - 1 do
    local k = o.label_row(r)
    labels[r] = k and K.weekday_label(days, k) or ""
    lw = math.max(lw, W.width(labels[r]))
  end
  local left = lw > 0 and lw + 1 or 0
  local weeks = K.weeks(days)
  local fit = math.max(1, math.floor((ctx.width - left) / o.cw))
  local first_week = math.max(0, weeks - fit) -- the latest weeks when they do not fit
  month_line(ctx, out, days, first_week, weeks, left, o.cw)
  local divider = o.cw >= 2 and ctx.css:get("month-divider").display ~= "none"
  local dg = ctx.css:hl("month-divider")
  for r = 0, o.lines - 1 do
    local line = labels[r] .. string.rep(" ", left - W.width(labels[r]))
    local row_spans = labels[r] ~= "" and { { 0, #labels[r], ctx.css:hl("weekday") } } or {}
    for w = first_week, weeks - 1 do
      local text, group = o.cell(days, w, r, d.color_of, d.empty)
      local s = #line
      local day = days.start + w * 7 + r
      local split = divider
        and day >= days.first
        and day + 7 <= days.last
        and w < weeks - 1
        and K.month(day) ~= K.month(day + 7)
      if split and text:sub(-1) == " " then -- the next week's same day is another month's
        text = text:sub(1, -2)
        line = line .. text
        if group then
          row_spans[#row_spans + 1] = { s, #line, group }
        end
        local ds = #line
        line = line .. "│"
        row_spans[#row_spans + 1] = { ds, #line, dg }
      else
        line = line .. text
        if group then
          row_spans[#row_spans + 1] = { s, s + #(text:gsub(" +$", "")), group }
        end
      end
    end
    out.add((line:gsub(" +$", "")), row_spans)
  end
  return left
end

---@param o { lines: integer, cw: integer, cell: function, label_row: function }
function M.render(rs, show, ctx, o)
  local out = M.out()
  local d = M.setup(rs, show, ctx, out)
  if not d then
    return out
  end
  local years = K.years(d.days)
  local left = 0
  for i, days in ipairs(years) do
    if #years > 1 then -- each block under its year
      local y = tostring(days.year)
      out.add(y, { { 0, #y, ctx.css:hl("year") } })
    end
    left = block(ctx, out, days, o, d)
    if i < #years then
      out.add("")
    end
  end
  return require("dbdash.render.charts.lib.colorscale").legend(ctx, out, d.scale, left, show)
end

return M
