-- Helpers shared by chart styles: column access, series, colors, axes and legends.
local resultset = require("dbdash.db.resultset")
local fmt = require("dbdash.render.format")
local N = require("dbdash.render.charts.lib.numbers")
local S = require("dbdash.render.charts.lib.scales")

local M = {}

local nn = require("dbdash.util.null").nn

---Raise a render error shown in place of the chart.
function M.fail(msg, ...)
  require("dbdash.util.error").raise("render", msg:format(...))
end

---Column index, failing with the available names when missing.
function M.col(rs, name, field)
  if not name then
    M.fail("show.%s is required for this chart", field)
  end
  local i = rs:col_index(name)
  if not i then
    M.fail(
      "column '%s' (show.%s) not found; available: %s",
      name,
      field,
      table.concat(rs:column_names(), ", ")
    )
  end
  return i
end

---Number from a cell, or nil.
function M.num(v)
  if v == nil or v == vim.NIL then
    return nil
  end
  return resultset.tonumber(v)
end

---Text for a cell (labels and categories).
function M.text(v)
  if v == nil or v == vim.NIL then
    return "NULL"
  elseif type(v) == "number" then
    return fmt.number(v)
  elseif type(v) == "boolean" then
    return v and "true" or "false"
  elseif type(v) == "table" then
    local ok, s = pcall(vim.json.encode, v)
    return ok and s or "?"
  end
  return (tostring(v):gsub("\n", " "))
end

local NUMERIC = { integer = true, number = true, decimal = true }

---@class dbdash.render.XAxis
---@field numeric boolean
---@field time boolean? a time axis: values are seconds since the epoch
---@field values number[] x position of each row (row index for categories)
---@field labels string[] label of each row

---X positions for the rows: numeric columns map directly, times (C.is_time) to seconds
---since the epoch, others become categories.
---@return dbdash.render.XAxis
function M.x_axis(rs, show)
  local i = M.col(rs, nn(show.x_column), "x_column")
  local is_time = M.is_time(rs, i, show)
  local numeric = is_time or NUMERIC[rs.columns[i].type] == true
  local values, labels = {}, {}
  for r, row in ipairs(rs.rows) do
    local v = row[i]
    labels[r] = M.text(v)
    if is_time then
      values[r] = M.time_of(v, show)
    elseif numeric then
      values[r] = M.num(v)
    else
      values[r] = r
    end
  end
  if is_time then
    labels = M.time_labels(values, #rs.rows, show)
  end
  return { numeric = numeric, time = is_time, values = values, labels = labels }
end

local TIME_TYPES = { date = true, datetime = true }

---Whether column `i` is a time axis': a date or datetime column, show.time_format, or
---axes.x_axis.scale: time (Chart.js type: time; strings such as SQLite's).
function M.is_time(rs, i, show)
  local xa = nn((nn(show.axes) or {}).x_axis) or {}
  return TIME_TYPES[rs.columns[i].type] == true
    or nn(show.time_format) ~= nil
    or nn(xa.scale) == "time"
end

---Seconds since the epoch of a time cell (util/time: show.time_format, show.time_zone),
---or nil.
---@return number?
function M.time_of(v, show)
  if v == nil or v == vim.NIL then
    return nil
  end
  return (require("dbdash.util.time").parse(v, nn(show.time_format), nn(show.time_zone)))
end

---Labels of the `n` times (nil: ""), in the machine's zone: axes.x_axis.format (os.date), else
---by the smallest step between them (days: %Y-%m-%d, minutes: %m-%d %H:%M, else
---%H:%M:%S).
---@param times (number?)[]
---@param n integer
---@return string[]
function M.time_labels(times, n, show)
  local time = require("dbdash.util.time")
  local f = nn((nn(nn(show.axes) or {}).x_axis or {}).format)
  if not f then
    local sorted = {}
    for _, t in pairs(times) do
      sorted[#sorted + 1] = t
    end
    table.sort(sorted)
    local step = math.huge
    for k = 2, #sorted do
      if sorted[k] > sorted[k - 1] then
        step = math.min(step, sorted[k] - sorted[k - 1])
      end
    end
    f = step >= 86400 and "%Y-%m-%d" or step >= 60 and "%m-%d %H:%M" or "%H:%M:%S"
  end
  local out = {}
  for r = 1, n do
    out[r] = times[r] and time.format(times[r], f) or ""
  end
  return out
end

---@class dbdash.render.LongSeries
---@field label string
---@field points { x: number, y: number }[]

---Long data (one row per x and series, show.series_column) as series: the distinct x
---values in order of appearance, one series per distinct series_column value.
---@return dbdash.render.XAxis xaxis
---@return dbdash.render.LongSeries[] series
function M.long(rs, show)
  local xi = M.col(rs, nn(show.x_column), "x_column")
  local yi = M.col(rs, nn(show.y_column), "y_column")
  local si = M.col(rs, nn(show.series_column), "series_column")
  local is_time = M.is_time(rs, xi, show)
  local numeric = is_time or NUMERIC[rs.columns[xi].type] == true
  local nulls = M.nulls(show)
  local xs, labels, index = {}, {}, {}
  local series, by_name = {}, {}
  for _, row in ipairs(rs.rows) do
    local label = M.text(row[xi])
    local t = is_time and M.time_of(row[xi], show)
    if index[label] == nil and (t or not is_time) then -- a time that does not read: no x
      labels[#labels + 1] = label
      index[label] = t or (numeric and M.num(row[xi])) or #labels
      xs[#xs + 1] = index[label]
    end
    local name = M.text(row[si])
    local s = by_name[name]
    if not s then
      s = { label = name, points = {} }
      by_name[name] = s
      series[#series + 1] = s
    end
    local x, y = index[label], M.num(row[yi])
    if x and not y and nulls == "zero" then
      y = 0
    end
    if x and y then
      s.points[#s.points + 1] = { x = x, y = y, brk = s.gap or nil, label = label }
      s.gap = nil
    elseif x and nulls == "gap" and #s.points > 0 then
      s.gap = true -- the next point starts a new line
    end
  end
  if is_time then
    labels = M.time_labels(xs, #xs, show)
  end
  return { numeric = numeric, time = is_time, values = xs, labels = labels }, series
end

---What a NULL value is (show.nulls, Grafana's null values, Chart.js spanGaps): connect
---(default: left out, the line goes on), gap (it breaks the line) or zero (it is 0).
---@return "connect"|"gap"|"zero"
function M.nulls(show)
  local v = nn(show.nulls)
  return (v == "gap" or v == "zero") and v or "connect"
end

---@class dbdash.render.Series
---@field column string
---@field index integer
---@field label string
---@field negative boolean? transform: negative
---@field stack string? stack_group

---The error of series `s` in `row`: how far below and above its value its error bar goes
---(error_column, else error_low_column / error_high_column); nil without one.
---@return number? below, number? above
function M.error_of(s, row)
  if s.err then
    local e = M.num(row[s.err])
    return e and math.abs(e), e and math.abs(e)
  end
  local lo, hi = s.err_lo and M.num(row[s.err_lo]), s.err_hi and M.num(row[s.err_hi])
  if lo or hi then
    return math.abs(lo or 0), math.abs(hi or 0)
  end
end

---Series from y_columns (list of strings or {column, label, error_column, ...}) or y_column.
---@return dbdash.render.Series[]
function M.series(rs, show)
  local out = {}
  local list = nn(show.y_columns)
  if type(list) == "string" then
    list = { list }
  end
  if not list or #list == 0 then
    local y = nn(show.y_column)
    if not y then
      M.fail("show.y_column or show.y_columns is required for this chart")
    end
    list = { y }
  end
  for _, s in ipairs(list) do
    local col = type(s) == "string" and s or nn(s.column)
    local i = M.col(rs, col, "y_columns")
    local spec = type(s) == "table" and s or {}
    local function col_of(field)
      return nn(spec[field]) and M.col(rs, spec[field], "y_columns." .. field) or nil
    end
    out[#out + 1] = {
      column = col,
      index = i,
      label = nn(spec.label) or col,
      -- error bars: error_column (±), or error_low_column / error_high_column
      err = col_of("error_column"),
      err_lo = col_of("error_low_column"),
      err_hi = col_of("error_high_column"),
      -- transform: negative draws it below zero (Grafana negative-Y; its values stay)
      negative = nn(spec.transform) == "negative",
      stack = nn(spec.stack_group) and tostring(nn(spec.stack_group)) or nil,
    }
  end
  return out
end

---The element of the i-th series / named category: series:nth-child(i), with the name
---as an attribute (series[name="EU"]) and, when it is an identifier, a class (series.EU).
function M.series_spec(i, name, classes)
  local cls = vim.list_extend({}, classes or {})
  if type(name) == "string" and name:match("^[%a_][%w_-]*$") then
    cls[#cls + 1] = name
  end
  return { index = i, classes = cls, attrs = name and { name = tostring(name) } or nil }
end

---The classes of a value: its mapping's class (show.mappings), else its threshold's
---(show.thresholds, show.thresholds_below): stat, gauge and bar gauge values.
---@return string[]
function M.value_classes(v, show)
  local mapped = require("dbdash.render.charts.lib.mappings").match(show.mappings, v)
  if mapped and mapped.class then
    return { mapped.class }
  end
  local list = nn(show.thresholds)
  if list then
    local T = require("dbdash.render.thresholds")
    local below = nn(show.thresholds_below) == true
    local _, step = T.level(v, T.steps(list, below), below)
    return T.classes(step)
  end
  return {}
end

---Highlight group for the i-th series / named category: the color of its series element
---(render/content/chart.lua) in the style sheets, else the palette's i-th color. Without a
---context (building the DOM) there is none.
function M.color(ctx, _, i, _, name)
  if not ctx then
    return nil
  end
  local node = require("dbdash.render.content.find").item(ctx.css.node, "series", i)
  if node then
    return require("dbdash.css").hl_of(node) or ctx.palette(i)
  end
  return ctx.css:hl("series", M.series_spec(i, name)) or ctx.palette(i)
end

---Whether the i-th series (named `name`) is drawn: its element's display is not none
---(series { display: none } hides it: not drawn, not in the legend; Chart.js hidden).
function M.shown(ctx, i, name)
  local node = require("dbdash.render.content.find").item(ctx.css.node, "series", i)
  local st = node and require("dbdash.css.style").get(node)
    or ctx.css:get("series", M.series_spec(i, name))
  return st.display ~= "none"
end

---The regions of things drawn on cells (`cells[row][col]`: the thing there, a slice, a
---node): `hit(thing, row, col, width)` of each run of cells of one thing on a row.
---@return dbdash.render.Hit[]
function M.cell_hits(cells, hit)
  local hits = {}
  for row, cols in pairs(cells) do
    local last = 0
    for c in pairs(cols) do
      last = math.max(last, c)
    end
    local c = 0
    while c <= last do
      local x = cols[c]
      if x then
        local s = c
        while cols[c + 1] == x do
          c = c + 1
        end
        hits[#hits + 1] = hit(x, row, s, c - s + 1)
      end
      c = c + 1
    end
  end
  return hits
end

---Is series i turned off (its legend-item .off: show.hidden_series)? Its legend still has
---it, muted, to turn it on again.
function M.off(ctx, i)
  local node = require("dbdash.render.content.find").item(ctx.css.node, "legend", i)
  return node ~= nil and node:has_class("off")
end

---The legend entry of a series turned off (M.off): muted, without calcs.
function M.off_entry(ctx, i, label)
  return {
    label = label,
    group = "DbDashMuted",
    label_group = M.item_hl(ctx, "legend", i, "legend"),
  }
end

---Highlight group of an item's element (render/content/chart.lua: "legend", "marks", ...),
---else of the chart's part `tag` (charts drawn without their content).
function M.item_hl(ctx, kind, i, tag, child)
  local chart = require("dbdash.render.content.find")
  local node = chart.item(ctx.css.node, kind, i)
  if child then
    node = chart.child(node, child)
  end
  if node then
    return require("dbdash.css").hl_of(node)
  end
  return ctx.css:hl(tag)
end

---A part of the i-th box / item (`child` of its element): shown?, and its highlight
---group (else `fallback`, e.g. the series color).
function M.item_part(ctx, kind, i, child, fallback)
  local st = M.item_style(ctx, kind, i, child, child)
  if st.display == "none" then
    return false
  end
  local g = st.color and M.item_hl(ctx, kind, i, child, child) or nil
  return true, g or fallback
end

---Computed style of an item's element (or of the chart's part `tag`).
function M.item_style(ctx, kind, i, tag, child)
  local chart = require("dbdash.render.content.find")
  local node = chart.item(ctx.css.node, kind, i)
  if child then
    node = chart.child(node, child)
  end
  if node then
    return require("dbdash.css.style").get(node)
  end
  return ctx.css:get(tag)
end

---@class dbdash.render.Axes
---@field xlabel string?
---@field ylabel string?
---@field ymin number?
---@field ymax number?
---@field xmin number?
---@field xmax number?
---@field ynumber dbdash.charts.NumberSpec
---@field xnumber dbdash.charts.NumberSpec
---@field yscale dbdash.charts.Scale
---@field xscale dbdash.charts.Scale
---@field placement { x: string?, y: string? }
---@field ysoft dbdash.charts.Soft
---@field xsoft dbdash.charts.Soft
---@field yticks table?
---@field xticks table?

---@class dbdash.charts.Soft
---@field min number? the range reaches at least down to it (soft_min)
---@field max number? and up to it (soft_max)
---@field centered boolean? zero in the middle (centered_zero)

local function soft_of(a)
  return {
    min = tonumber(nn(a.soft_min)),
    max = tonumber(nn(a.soft_max)),
    centered = nn(a.centered_zero) == true,
  }
end

---The soft limits of a value axis that may be x or y (horizontal charts read x_axis, else
---y_axis).
---@return dbdash.charts.Soft
function M.value_soft(axes)
  local x, y = axes.xsoft, axes.ysoft
  return {
    min = x.min or y.min,
    max = x.max or y.max,
    centered = x.centered or y.centered,
  }
end

---Axis settings from show.axes.{x_axis,y_axis} or x_label/y_label.
---@return dbdash.render.Axes
function M.axes(show)
  local axes = nn(show.axes) or {}
  local xa = nn(axes.x_axis) or {}
  local ya = nn(axes.y_axis) or {}
  return {
    xlabel = nn(show.x_label) or nn(xa.title),
    ylabel = nn(show.y_label) or nn(ya.title),
    ymin = tonumber(nn(ya.min_value)),
    ymax = tonumber(nn(ya.max_value)),
    xmin = tonumber(nn(xa.min_value)),
    xmax = tonumber(nn(xa.max_value)),
    -- lib/numbers specs: the y axis' fields, else the show's (not its mappings: ticks are
    -- numbers); the x axis' own
    ynumber = N.spec(ya, N.spec(show), { mappings = true }),
    xnumber = N.spec(xa),
    -- Chart.js scales: type (linear | log; symlog, Grafana's), reverse, ticks.count (grid
    -- lines are the grid.x / grid.y elements' display); suggestedMin / suggestedMax, and
    -- Grafana's centered zero (lib/scales, C.limits)
    yscale = S.of(nn(ya.scale), tonumber(nn(ya.linear_threshold)), nn(ya.reverse) == true),
    xscale = S.of(nn(xa.scale), tonumber(nn(xa.linear_threshold)), nn(xa.reverse) == true),
    ysoft = soft_of(ya),
    xsoft = soft_of(xa),
    -- where the frame puts them (Grafana axisPlacement)
    placement = { x = nn(xa.placement), y = nn(ya.placement) },
    yticks = tonumber(nn(ya.ticks)),
    xticks = tonumber(nn(xa.ticks)),
  }
end

---Legend position from the legend element: "right" (default), "bottom", "top" or "left"
---(--position), or "none" (display: none, or a single series without a position set).
function M.legend_position(ctx, count)
  local c = ctx.css:get("legend")
  if c.display == "none" or (count < 2 and not c["--position"]) then
    return "none"
  end
  local p = c["--position"]
  return (p == "bottom" or p == "top" or p == "left") and p or "right"
end

---The legend's calculations (show.legend_calcs: reducers of lib/reduce, Grafana
---legend.calcs) of each entry's values (`values[i]`, numbers), written in `number` (a
---lib/numbers spec): each entry's calcs (texts) and calc_values (by id, to sort by); the
---ids, nil without any.
---@return string[]?
function M.legend_calcs(show, legend, values, number)
  local ids = nn(show.legend_calcs)
  if not ids or #ids == 0 then
    return nil
  end
  local R = require("dbdash.render.charts.lib.reduce")
  for _, id in ipairs(ids) do
    if not R.known(id) then
      require("dbdash.util.error").raise("render", ("legend_calcs: unknown reduce '%s'"):format(id))
    end
  end
  for i, e in ipairs(legend) do
    local v = values[i] or {}
    e.calc_values = R.calcs(v, #v, ids)
    e.calcs = {}
    for k, id in ipairs(ids) do
      e.calcs[k] = N.text(e.calc_values[id], number)
    end
  end
  return ids
end

---Numeric y ticks for a canvas with `rows` character rows: labels on rows that are hit,
---written by the number spec `ynumber` when it sets one (else the ticks' own); lo and hi
---in the coordinates of `scale` (lib/scales, default linear; reversed: lo on top).
---@param scale dbdash.charts.Scale?
---@return { row: integer, label: string }[] ticks, string[] all_labels
function M.y_ticks(ctx, lo, hi, rows, ynumber, count, scale)
  scale = scale or S.of("linear")
  local values, labels =
    scale.ticks(ctx, lo, hi, count or math.max(2, math.min(6, math.floor(rows / 2) + 1)))
  local ticks, all = {}, {}
  for i, v in ipairs(values) do
    local label = N.custom(ynumber) and N.text(scale.inv(v), ynumber) or labels[i]
    local frac = (hi == lo) and 0 or (v - lo) / (hi - lo)
    local up = math.floor(frac * (rows - 1) + 0.5) -- rows from the bottom
    ticks[#ticks + 1] = { row = scale.reverse and up or rows - 1 - up, label = label }
    all[#all + 1] = label
  end
  return ticks, all
end

---Data limits over several series, with optional overrides and padding for ticks; `soft`
---widens the data's range to its min and max, or centers it on zero, before the padding.
---@param soft dbdash.charts.Soft?
function M.limits(ctx, lo, hi, override_lo, override_hi, soft)
  if lo and hi and soft then
    lo, hi = math.min(lo, soft.min or lo), math.max(hi, soft.max or hi)
    if soft.centered then
      local m = math.max(math.abs(lo), math.abs(hi))
      lo, hi = -m, m
    end
  end
  lo = override_lo or lo
  hi = override_hi or hi
  if not lo or not hi then
    return 0, 1
  end
  local nlo, nhi = ctx.limits(lo, hi, 5)
  return override_lo or nlo, override_hi or nhi
end

local ARROWS = { "→", "↗", "↑", "↖", "←", "↙", "↓", "↘" }

---The arrow pointing from (x1, y1) to (x2, y2) (y up), by the nearest of eight directions.
function M.arrow(dx, dy)
  local a = math.atan2(dy, dx) -- 0: right, counterclockwise
  local k = math.floor(a / (math.pi / 4) + 0.5) % 8
  return ARROWS[k + 1]
end

return M
