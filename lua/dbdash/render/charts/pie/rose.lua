-- A stacked rose (Plotly barpolar; the circle renderer with chart { --rose } and
-- series_column): a slice per category (label_column), all of the same angle, each
-- series' value (value_column) a ring of it out from the middle, stacked (show.stacked:
-- false overlays them, the smaller in front; Plotly barmode). The radii follow the values
-- (--rose: radius) or their square roots (area), on chart { --radial-scale: linear | log }
-- (Plotly radialaxis.type); ring { display: block } dashed circles at the scale's ticks
-- (polar.gridshape). --start-angle, --direction, --angle, --hole, --pad-angle as a pie's.
-- The series in the legend, the categories' names round the circle.
local C = require("dbdash.render.charts.lib.common")
local A = require("dbdash.render.charts.lib.arc")
local W = require("dbdash.util.width")
local nn = require("dbdash.util.null").nn

local M = {}

---The categories (in order), the series (in order) and each category's values by series.
---@return string[] cats, string[] series, table<string, table<string, number>> values
function M.data(rs, show)
  local li = C.col(rs, nn(show.label_column), "label_column")
  local si = C.col(rs, nn(show.series_column), "series_column")
  local vi = C.col(rs, nn(show.value_column), "value_column")
  local cats, series, values, seen_c, seen_s = {}, {}, {}, {}, {}
  for _, row in ipairs(rs.rows) do
    local c, s, v = C.text(row[li]), C.text(row[si]), C.num(row[vi])
    if v and v > 0 then
      if not seen_c[c] then
        seen_c[c], cats[#cats + 1], values[c] = true, c, {}
      end
      if not seen_s[s] then
        seen_s[s], series[#series + 1] = true, s
      end
      values[c][s] = (values[c][s] or 0) + v
    end
  end
  return cats, series, values
end

---The radius (0..1) of `v` against the largest, by the rose's kind and the scale.
function M.radius(v, top, rose, log)
  if top <= 0 or v <= 0 then
    return 0
  end
  local f = log and math.log10(1 + v) / math.log10(1 + top) or v / top
  return rose == "area" and math.sqrt(f) or f
end

---Each category's rings: { lo, hi (0..1 of the radius), series index }, stacked or
---overlaid (the largest first, so the smaller draw over it).
local function rings(cats, series, values, stacked, rose, log)
  local top = 0
  for _, c in ipairs(cats) do
    local sum = 0
    for _, s in ipairs(series) do
      local v = values[c][s] or 0
      sum = stacked and sum + v or math.max(sum, v)
    end
    top = math.max(top, sum)
  end
  local out = {}
  for i, c in ipairs(cats) do
    out[i] = {}
    local acc = 0
    for k, s in ipairs(series) do
      local v = values[c][s] or 0
      if v > 0 then
        if stacked then
          out[i][#out[i] + 1] =
            { lo = M.radius(acc, top, rose, log), hi = M.radius(acc + v, top, rose, log), k = k }
          acc = acc + v
        else
          out[i][#out[i] + 1] = { lo = 0, hi = M.radius(v, top, rose, log), k = k }
        end
      end
    end
    if not stacked then
      table.sort(out[i], function(a, b)
        return a.hi < b.hi -- the first that holds a radius: the smallest, in front
      end)
    end
  end
  return out, top
end

---Each pixel of a ring of a category's slice in its series' color (--pad-angle apart).
local function fill(canvas, list, groups, o)
  local wpx, hpx = canvas:width_px(), canvas:height_px()
  local cx, cy, angle, start, ccw = o.cx, o.cy, o.angle, o.start, o.ccw
  for y = 0, hpx - 1 do
    for x = 0, wpx - 1 do
      local dx, dy = x + 0.5 - cx, y + 0.5 - cy
      local d = math.sqrt(dx * dx + dy * dy) / o.R
      local f = d <= 1 and A.fraction(dx, dy, angle, start, ccw)
      if f then
        local i = math.min(o.n, math.floor(f * o.n) + 1)
        local within = f * o.n - (i - 1)
        local r = o.hole -- the scale from the hole out
        if within >= o.pad * o.n and 1 - within >= o.pad * o.n then
          for _, seg in ipairs(list[i]) do
            local lo, hi = r + (1 - o.hole) * seg.lo, r + (1 - o.hole) * seg.hi
            if d >= lo and d <= hi then
              canvas:pixel(x, y, groups[seg.k])
              break
            end
          end
        end
      end
    end
  end
end

---The scale's circles (ring { display: block }, dashed) and the categories' names round
---the circle.
local function decorate(ctx, canvas, cats, o)
  local top, rose, log, hole, R, cx, cy = o.top, o.rose, o.log, o.hole, o.R, o.cx, o.cy
  local angle, start, ccw, lw, rows, cols, hpx =
    o.angle, o.start, o.ccw, o.lw, o.rows, o.cols, o.hpx
  if ctx.css:get("ring").display ~= "none" then -- the scale's circles, dashed
    local rg = ctx.css:hl("ring")
    for _, v in ipairs(ctx.ticks(0, top, 4)) do
      local rr = (hole + (1 - hole) * M.radius(v, top, rose, log)) * R
      if v > 0 and rr > 0 then
        local steps = math.ceil(2 * math.pi * rr)
        for q = 0, steps - 1, 3 do
          local a = 2 * math.pi * q / steps
          canvas:pixel(cx + rr * math.cos(a), cy + rr * math.sin(a), rg)
        end
      end
    end
  end
  local lg = ctx.css:hl("legend")
  for i, c in ipairs(cats) do -- the categories' names round the circle
    local dx, dy = A.direction((i - 0.5) / #cats, angle, start, ccw)
    local x, y = cx + dx * (R + canvas.px_x), cy + dy * (R + canvas.px_y)
    local row = math.max(0, math.min(rows - 1, math.floor((hpx - 1 - y) / canvas.px_y)))
    local col = math.floor(x / canvas.px_x)
    local name = W.truncate(c, lw)
    col = dx < -0.2 and col - W.width(name)
      or (math.abs(dx) <= 0.2 and col - math.floor(W.width(name) / 2) or col + 1)
    canvas:text(row, math.max(0, math.min(cols - W.width(name), col)), name, lg)
  end
end

function M.render(rs, show, ctx)
  local cats, series, values = M.data(rs, show)
  local out = { lines = {}, hl = {} }
  if #cats == 0 then
    local msg = "(no positive values to plot)"
    return {
      lines = { msg },
      hl = { { row = 0, col_s = 0, col_e = #msg, group = ctx.css:hl("note") } },
    }
  end
  local chart = ctx.css:get()
  local rose = chart["--rose"]
  local log = chart["--radial-scale"] == "log"
  local angle, hole = chart["--angle"] or 360, math.max(0, math.min(chart["--hole"] or 0, 0.9))
  local start, ccw = A.placement(chart)
  local stacked = nn(show.stacked) ~= false
  local list, top = rings(cats, series, values, stacked, rose, log)
  local groups = {}
  for k, s in ipairs(series) do
    groups[k] = C.color(ctx, show, k, nil, s)
  end
  local lw = 0
  for _, c in ipairs(cats) do
    lw = math.max(lw, math.min(12, W.width(c)))
  end
  local legend_w = 0
  for _, s in ipairs(series) do
    legend_w = math.max(legend_w, W.width(s) + 2)
  end
  local px = ctx.canvas_type.px_per_char
  local rows = math.max(5, math.min(ctx.plot_height or 12, ctx.height))
  local room = ctx.width - legend_w - 3
  while rows > 5 and math.ceil(rows * px.y / px.x) + 2 * (lw + 1) > room do
    rows = rows - 1
  end
  local cols = math.max(4, math.ceil(rows * px.y / px.x) + 2 * (lw + 1))
  local canvas = ctx.canvas(cols, rows, { 0, 1 }, { 0, 1 })
  local wpx, hpx = canvas:width_px(), canvas:height_px()
  local cx, cy = wpx / 2, hpx / 2
  local R = math.min(hpx / 2, (wpx - 2 * (lw + 1) * canvas.px_x) / 2) - 1
  local pad = #cats > 1 and (chart["--pad-angle"] or 0) / 2 / angle or 0
  fill(canvas, list, groups, {
    R = R,
    cx = cx,
    cy = cy,
    angle = angle,
    start = start,
    ccw = ccw,
    hole = hole,
    pad = pad,
    n = #cats,
  })
  decorate(ctx, canvas, cats, {
    top = top,
    rose = rose,
    log = log,
    hole = hole,
    R = R,
    cx = cx,
    cy = cy,
    angle = angle,
    start = start,
    ccw = ccw,
    lw = lw,
    rows = rows,
    cols = cols,
    hpx = hpx,
  })
  local body, body_hl = canvas:render()
  local first = math.max(0, math.floor((#body - #series) / 2))
  for r, line in ipairs(body) do
    local k = r - first
    local text = line:gsub("⠀+$", "")
    if series[k] then -- the legend beside the circle
      text = text .. (" "):rep(math.max(1, cols - W.width(text)) + 2)
      out.hl[#out.hl + 1] =
        { row = r - 1, col_s = #text, col_e = #text + #"■", group = groups[k] }
      text = text .. "■ " .. series[k]
      out.hl[#out.hl + 1] = {
        row = r - 1,
        col_s = #text - #series[k],
        col_e = #text,
        group = C.item_hl(ctx, "legend", k, "legend"),
      }
    end
    out.lines[r] = text
  end
  for _, h in ipairs(body_hl) do
    out.hl[#out.hl + 1] = h
  end
  return out
end

return M
