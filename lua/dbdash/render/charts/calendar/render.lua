-- What a calendar's renderers share: the month line, the rows of weekdays with their
-- labels, the cells (each renderer's), and the scale under them (a heat map's).
local K = require("dbdash.render.charts.calendar.common")
local H = require("dbdash.render.charts.heatmap.common")
local W = require("dbdash.util.width")

local M = {}

---@param o { lines: integer, cw: integer, cell: function, label_row: function }
function M.render(rs, show, ctx, o)
  local out = { lines = {}, hl = {} }
  local function add(text, spans)
    out.lines[#out.lines + 1] = text
    for _, sp in ipairs(spans or {}) do
      out.hl[#out.hl + 1] = { row = #out.lines - 1, col_s = sp[1], col_e = sp[2], group = sp[3] }
    end
  end
  local days = K.days(rs, show)
  if not days then
    local msg = "(no days with a value)"
    add(msg, { { 0, #msg, ctx.css:hl("note") } })
    return out
  end
  local scale =
    require("dbdash.render.charts.lib.colorscale").colors(show, { lo = days.lo, hi = days.hi }, ctx)
  local function color_of(d)
    local v = days.values[d]
    return v and scale.color(v) or nil
  end
  local empty_style = ctx.css:get("cell", { classes = { "empty" } })
  local empty = {
    text = type(empty_style.content) == "string" and empty_style.content or "·",
    group = ctx.css:hl("cell", { classes = { "empty" } }),
  }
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
  local month_group, weekday_group = ctx.css:hl("month"), ctx.css:hl("weekday")
  -- the month line: each month's name over the week of its 1st
  local placed = {} -- { col, label, fallback }
  for w = first_week, weeks - 1 do
    local col = left + (w - first_week) * o.cw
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
    spans[#spans + 1] = { #month - #p.label, #month, month_group }
  end
  add(month, spans)
  for r = 0, o.lines - 1 do
    local line = labels[r] .. string.rep(" ", left - W.width(labels[r]))
    local row_spans = labels[r] ~= "" and { { 0, #labels[r], weekday_group } } or {}
    for w = first_week, weeks - 1 do
      local text, group = o.cell(days, w, r, color_of, empty)
      local s = #line
      line = line .. text
      if group then
        row_spans[#row_spans + 1] = { s, s + #(text:gsub(" +$", "")), group }
      end
    end
    add((line:gsub(" +$", "")), row_spans)
  end
  return H.legend(ctx, out, { lo = days.lo, hi = days.hi }, left, scale, show)
end

return M
