-- Pie chart drawn as a filled circle on a pixel canvas (braille by default), with the
-- legend on the right. Each pixel takes the color of the slice its angle falls in
-- (clockwise from 12 o'clock); a character cell shows its last-drawn color, so slice
-- borders are approximate.
local W = require("dbdash.util.width")

local M = { name = "circle" }

---Rows of the circle per row kept of a sweep of `angle` degrees (2 for a half circle).
local function rows_per_kept(angle)
  local below = math.max(0, -math.cos(math.rad(angle) / 2))
  return 2 / (1 + below)
end

local function legend_width(l)
  local w = 0
  for _, x in ipairs(l) do
    w = math.max(w, W.width(x.text))
  end
  return w
end

---The circle's size in cells, and whether the legend fits beside it (else below): the
---height left (at least min-height), then as wide as the room allows.
---@return integer cols, integer rows, boolean beside
local function size(ctx, legend, lw, pos, angle)
  local px = ctx.canvas_type.px_per_char
  local function cols_for(r)
    return math.ceil(r * px.y / px.x)
  end
  -- The legend sits right of the circle when a reasonable circle still fits, else below.
  local beside = pos ~= "bottom" and #legend > 0 and cols_for(6) + 3 + lw <= ctx.width
  local room = beside and (ctx.width - 3 - lw) or ctx.width
  local rows = math.min(
    ctx.plot_height or 12,
    math.floor((ctx.height - 1 - (beside and 0 or #legend)) * rows_per_kept(angle))
  )
  rows = math.max(rows, math.min(ctx.min_plot_height or 3, ctx.plot_height or 12))
  while rows > 3 and cols_for(rows) > room do
    rows = rows - 1
  end
  rows = math.max(rows, 3)
  return cols_for(rows), rows, beside
end

---The slice at (dx, dy) from the center (`r` the circle's radius), or nil: along the
---sweep (o.bounds), inside its radius and out of the hole, off the pad between slices.
local function slice_at(o, dx, dy, r)
  local arc = require("dbdash.render.charts.lib.arc")
  local d2 = dx * dx + dy * dy
  local f = d2 <= r * r
    and d2 >= (o.donut * r) ^ 2
    and arc.fraction(dx, dy, o.angle, o.start, o.ccw)
  if not f then
    return nil
  end
  local slice = #o.bounds
  for i, b in ipairs(o.bounds) do
    if f < b then
      slice = i
      break
    end
  end
  local from = o.bounds[slice - 1] or 0
  if o.pad > 0 and #o.bounds > 1 and (f - from < o.pad or o.bounds[slice] - f < o.pad) then
    return nil -- the pad between slices (--pad-angle), half on each side
  end
  if d2 > (o.radius[slice] * r) ^ 2 then
    return nil
  end
  return slice
end

---Fill the circle: each pixel takes the color of the slice its angle falls in along the
---sweep (lib/arc.lua: clockwise from 12 o'clock; 180 / 240 left to right over the top); a
---hole of donut * r; chart { --pad-angle, --min-angle }; series { --pull } moves a slice
---out (the circle smaller for it).
local function fill(ctx, canvas, items, sum, o)
  local arc = require("dbdash.render.charts.lib.arc")
  local C = require("dbdash.render.charts.lib.common")
  local wpx, hpx = canvas:width_px(), canvas:height_px()
  local cx, cy = wpx / 2, hpx / 2
  -- a rose's slices are equal, their radii following their values (radius) or their areas
  -- (area: the square root)
  local shares, top = {}, 0
  for _, it in ipairs(items) do
    top = math.max(top, it.value)
  end
  o.radius = {}
  for i, it in ipairs(items) do
    shares[i] = o.rose and 1 / #items or it.value / sum
    local share = top > 0 and it.value / top or 0
    o.radius[i] = not o.rose and 1 or (o.rose == "area" and math.sqrt(share) or share)
  end
  o.bounds = arc.bounds(shares, o.angle, o.min_angle)
  o.pad = o.pad_angle / 2 / o.angle
  local pulls, most = {}, 0
  for i = 1, #items do
    local p = tonumber(C.item_style(ctx, "series", i, "series")["--pull"]) or 0
    if p > 0 then
      local mid = ((o.bounds[i - 1] or 0) + o.bounds[i]) / 2
      local ux, uy = arc.direction(mid, o.angle, o.start, o.ccw)
      pulls[#pulls + 1] = { i = i, ux = ux * p, uy = uy * p }
      most = math.max(most, p)
    end
  end
  local r = math.min(cx, cy) / (1 + most)
  for y = 0, hpx - 1 do
    for x = 0, wpx - 1 do
      local dx, dy = x + 0.5 - cx, y + 0.5 - cy
      local slice = slice_at(o, dx, dy, r)
      for _, p in ipairs(pulls) do
        if slice == p.i then
          slice = nil -- not where it was: moved out
        end
      end
      for _, p in ipairs(pulls) do
        if not slice and slice_at(o, dx - p.ux * r, dy - p.uy * r, r) == p.i then
          slice = p.i
        end
      end
      if slice then
        canvas:pixel(x, y, items[slice].group)
        -- its cell's (the last drawn's, as its color)
        local row = canvas.rows - 1 - math.floor(y / canvas.px_y)
        o.cells[row] = o.cells[row] or {}
        o.cells[row][math.floor(x / canvas.px_x)] = slice
      end
    end
  end
end

---The total written in the hole of a doughnut (its middle line), when it fits.
local function total_in_hole(ctx, show, sum, body, body_hl, rows, donut)
  local N = require("dbdash.render.charts.lib.numbers")
  local text = N.text(sum, N.spec(show))
  local mid = math.floor(rows / 2) + 1
  local chars = {}
  for ch in W.chars(body[mid]) do
    chars[#chars + 1] = ch
  end
  local start = math.floor((#chars - #text) / 2)
  if start <= 0 or W.width(text) >= #chars * donut then
    return body_hl
  end
  local byte = #table.concat(chars, "", 1, start)
  for k = 1, #text do
    chars[start + k] = text:sub(k, k)
  end
  body[mid] = table.concat(chars)
  body_hl = vim.tbl_filter(function(h)
    return h.row ~= mid - 1
  end, body_hl)
  body_hl[#body_hl + 1] =
    { row = mid - 1, col_s = byte, col_e = byte + #text, group = ctx.css:hl("value") }
  return body_hl
end

---The circle's lines with the legend beside them (vertically centered), the entries that
---do not fit below.
local function with_legend(out, body, body_hl, legend, rows, beside)
  local first = beside and math.max(0, math.floor((rows - #legend) / 2)) or rows
  local function hit(l, x) -- a legend line's region: its item, its slice's datum
    if l.node then
      out.hits[#out.hits + 1] = {
        row_s = #out.lines - 1,
        row_e = #out.lines - 1,
        x = x,
        width = W.width(l.text),
        node = l.node,
        datum = l.datum,
      }
    end
  end
  for i, line in ipairs(body) do
    local text = line
    local spans = {}
    for _, h in ipairs(body_hl) do
      if h.row == i - 1 then
        spans[#spans + 1] = { h.col_s, h.col_e, h.group }
      end
    end
    local l = legend[i - first]
    if l then
      local shift, x = #text + 3, W.width(text) + 3
      text = text .. "   " .. l.text
      for _, sp in ipairs(l.spans) do
        spans[#spans + 1] = { sp[1] + shift, sp[2] + shift, sp[3] }
      end
      out:add(text, spans)
      hit(l, x)
    else
      out:add(text, spans)
    end
  end
  for i = rows - first + 1, #legend do
    out:add(legend[i].text, legend[i].spans)
    hit(legend[i], 0)
  end
end

---Lines with highlight spans ({ col_s, col_e, group }).
local function new_out()
  local out = { lines = {}, hl = {}, hits = {} }
  function out.add(o, s, spans)
    o.lines[#o.lines + 1] = s
    for _, sp in ipairs(spans or {}) do
      o.hl[#o.hl + 1] = { row = #o.lines - 1, col_s = sp[1], col_e = sp[2], group = sp[3] }
    end
  end
  return out
end

function M.render(rs, show, ctx)
  local rose_kind = ctx.css:get()["--rose"]
  local series = require("dbdash.render.charts.lib.common").role_name(show, "series")
  if rose_kind and rose_kind ~= "none" and series then -- a stacked rose
    return require("dbdash.render.charts.pie.rose").render(rs, show, ctx)
  end
  local P = require("dbdash.render.charts.pie.common")
  local items, sum = P.items(rs, show, ctx)
  local out = new_out()
  if #items == 0 then
    out:add("(no positive values to plot)", { { 0, 28, ctx.css:hl("note") } })
    return { lines = out.lines, hl = out.hl }
  end
  local pos = P.legend_position(ctx)
  local legend = pos == "none" and {} or P.legend(items, sum, show, nil, ctx)
  local lw = legend_width(legend)
  -- chart { hole: 0.5 } (a doughnut: the hole's share of the radius), angle: 180 (half)
  local chart = ctx.css:get()
  local donut = math.max(0, math.min(chart["--hole"] or 0, 0.9))
  local angle = chart["--angle"] or 360
  local rose = chart["--rose"] ~= "none" and chart["--rose"] or nil
  -- --start-angle, --direction (ECharts startAngle, clockwise; Plotly rotation, direction)
  local start, ccw = require("dbdash.render.charts.lib.arc").placement(chart)
  if lw > ctx.width then -- shorten labels until the legend fits the window
    legend = P.legend(items, sum, show, math.max(3, 30 - (lw - ctx.width)), ctx)
    lw = legend_width(legend)
  end
  local cols, rows, beside = size(ctx, legend, lw, pos, start and 360 or angle)
  local canvas = ctx.canvas(cols, rows, { 0, 1 }, { 0, 1 })
  local cells = {} -- row -> col -> the slice drawn there
  fill(ctx, canvas, items, sum, {
    donut = donut,
    angle = angle,
    rose = rose,
    start = start,
    ccw = ccw,
    pad_angle = chart["--pad-angle"] or 0,
    min_angle = chart["--min-angle"] or 0,
    cells = cells,
  })
  local body, body_hl = canvas:render()
  if angle < 360 then -- keep the rows the sweep covers
    local keep = require("dbdash.render.charts.lib.arc").rows(rows, angle, start)
    body = { unpack(body, 1, keep) }
    body_hl = vim.tbl_filter(function(h)
      return h.row < keep
    end, body_hl)
    rows = keep
  end
  if donut >= 0.5 and angle >= 360 then
    body_hl = total_in_hole(ctx, show, sum, body, body_hl, rows, donut)
  end
  for row in pairs(cells) do -- (the rows the sweep covers)
    if row >= rows then
      cells[row] = nil
    end
  end
  out.hits = P.slice_hits(ctx, items, sum, show, cells)
  with_legend(out, body, body_hl, legend, rows, beside)
  return { lines = out.lines, hl = out.hl, hits = out.hits }
end

return M
