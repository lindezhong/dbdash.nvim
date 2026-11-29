-- States of things over time, which timeline and status share (and treemap, its values in
-- cells): rows grouped by thing (series_column), in time order (x_column), each with its
-- state (value_column: a threshold class or its text); each state a series (its color, the
-- legend); a frame spec of a row per thing (row { height }); and a value written in a run
-- of cells on their color.
local C = require("dbdash.render.charts.lib.common")
local X = require("dbdash.render.charts.lib.timeaxis")
local W = require("dbdash.util.width")
local nn = require("dbdash.util.null").nn

local M = {}

---The state of a cell: its mapping's text, else its class (show.mappings), else its
---threshold class when show.thresholds gives it one (numbers), else its text.
function M.state_of(v, show)
  local mapped = require("dbdash.render.charts.lib.mappings").match(show.mappings, v)
  if mapped then
    return mapped.text or mapped.class or C.text(v)
  end
  local n = C.num(v)
  if n and nn(show.thresholds) then
    local cls = C.value_classes(n, show)[1]
    if cls then
      return cls
    end
  end
  return C.text(v)
end

---@class dbdash.render.charts.states.Thing
---@field label string
---@field points { t: number, state: string }[] in time order
---@field spans { from: number, to: number, state: string }[]? a timeline's (timeline/common)

---The things in order of appearance with their points in time order, the states in order
---of appearance, and the time range (nil without rows whose time reads).
---@return dbdash.render.charts.states.Thing[] things, string[] states, number? lo, number? hi
function M.things(rs, show)
  local xi = C.col(rs, nn(show.x_column), "x_column")
  local si = C.col(rs, nn(show.series_column), "series_column")
  local vi = C.col(rs, nn(show.value_column), "value_column")
  local things, by_name, states, seen = {}, {}, {}, {}
  local lo, hi
  for _, row in ipairs(rs.rows) do
    local t = X.parse(row[xi], show)
    if t then
      local name = C.text(row[si])
      local th = by_name[name]
      if not th then
        th = { label = name, points = {} }
        by_name[name] = th
        things[#things + 1] = th
      end
      local st = M.state_of(row[vi], show)
      th.points[#th.points + 1] = { t = t, state = st }
      if not seen[st] then
        seen[st] = true
        states[#states + 1] = st
      end
      lo, hi = math.min(lo or t, t), math.max(hi or t, t)
    end
  end
  for _, th in ipairs(things) do
    table.sort(th.points, function(a, b)
      return a.t < b.t
    end)
  end
  return things, states, lo, hi
end

---The note shown when no row's time reads.
function M.empty(ctx)
  local msg = "(no rows with a time)"
  return {
    lines = { msg },
    hl = { { row = 0, col_s = 0, col_e = #msg, group = ctx.css:hl("note") } },
  }
end

---The frame spec of a row per thing (row { height } lines each, Grafana's row height), the
---legend of the states, the index of each state, and the lines per thing.
---@return table spec, table<string, integer> index, table[] legend, integer rh
function M.spec(ctx, show, things, states)
  local index, legend = {}, {}
  for i, st in ipairs(states) do
    index[st] = i
    legend[i] = {
      label = st,
      group = C.color(ctx, show, i, nil, st),
      label_group = C.item_hl(ctx, "legend", i, "legend"),
    }
  end
  local axes = C.axes(show)
  local rh = math.max(1, tonumber(ctx.css:get("row").height) or 1)
  local labels, yticks = {}, {}
  for i, th in ipairs(things) do
    labels[i] = W.truncate(th.label, math.max(6, math.floor(ctx.width / 4)))
    yticks[i] = { row = (i - 1) * rh + math.floor((rh - 1) / 2), label = labels[i] }
  end
  local spec = {
    xlabel = axes.xlabel,
    ylabel = axes.ylabel,
    placement = axes.placement,
    ylabels = labels,
    yticks = yticks,
    height = #things * rh,
    min_rows = #things * rh,
    legend = legend,
    legend_position = C.legend_position(ctx, #states),
  }
  -- beside the rows the legend has a line per state: more states than rows go under
  if
    spec.legend_position == "right"
    and #states > #things
    and not ctx.css:get("legend")["--position"]
  then
    spec.legend_position = "bottom"
  end
  return spec, index, legend, rh
end

---The value `text` written in the cells from `from` to `to` of line `row`, on their color
---`group` (the i-th state's series > value: text-align, text-overflow: ellipsis writes it
---cut, display: none not at all); nil when it is not written.
---@return { row: integer, col: integer, text: string, group: string }?
function M.value_of(ctx, i, text, from, to, group, row)
  local vs = C.item_style(ctx, "series", i, "value", "value")
  if vs.display == "none" then
    return nil
  end
  local room = to - from + 1
  if W.width(text) > room and vs["text-overflow"] == "ellipsis" then
    text = room >= 2 and W.truncate(text, room) or ""
  end
  local w = W.width(text)
  if w == 0 or w > room then
    return nil
  end
  local align, at = vs["text-align"], from
  if align == "right" then
    at = to - w + 1
  elseif align ~= "left" and align ~= "start" then
    at = from + math.floor((room - w) / 2)
  end
  local vg = require("dbdash.css.hl").group({
    color = vs.color or "DbDashText",
    ["background-color"] = group,
    ["font-weight"] = vs["font-weight"],
    ["text-decoration"] = "none",
  })
  return { row = row, col = at, text = text, group = vg }
end

---Write the values (M.value_of's) into grid `g`.
function M.write(g, texts)
  for _, t in ipairs(texts) do
    local k = 0
    for ch in W.chars(t.text) do
      g:put(t.row, t.col + k, ch, t.group)
      k = k + 1
    end
  end
end

return M
