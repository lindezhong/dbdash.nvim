-- A radar chart on a pixel canvas (braille by default): a spoke per measure from the
-- center, rings at half and the whole of the scale (ring { display: none } hides them), and each
-- series as a closed polygon through its values (ECharts and Chart.js radar):
--               speed
--            ⢀⠔⠉⠉⠉⠒⠢⡀
--    price ⡰⠁   ⢀⣀⣀  ⠈⢆ power
--          ⢣    ⠣⠤⠜   ⡸
--           ⠑⢄⣀⣀⣀⣀⣀⠔⠉
--               range
-- The measures are label_column's rows; the series y_columns (or y_column with
-- series_column: one per value of it). The scale is 0 to show.max (default the largest
-- value). series { --fill: true } fills a polygon; point { display: block } marks its
-- vertices (content: the marker, ●). chart { --grid-shape: polygon | circle } (ECharts
-- radar shape), --rings: N (splitNumber, default 2); ring { --fill: true } fills every
-- other band between rings (splitArea).
local C = require("dbdash.render.charts.lib.common")
local W = require("dbdash.util.width")
local nn = require("dbdash.util.null").nn

local M = { name = "canvas" }

---The measures (label_column's rows, in order) and the series: { label, values } with a
---value per measure (nil when missing): y_columns (wide) or y_column by series_column
---(long).
---@return string[] measures, { label: string, values: (number?)[] }[] series
function M.data(rs, show)
  local li = C.col(rs, nn(show.label_column), "label_column")
  local measures, index = {}, {}
  for _, row in ipairs(rs.rows) do
    local m = C.text(row[li])
    if not index[m] then
      measures[#measures + 1] = m
      index[m] = #measures
    end
  end
  local series = {}
  if nn(show.series_column) then
    local si = C.col(rs, show.series_column, "series_column")
    local yi = C.col(rs, nn(show.y_column), "y_column")
    local by = {}
    for _, row in ipairs(rs.rows) do
      local name = C.text(row[si])
      if not by[name] then
        by[name] = { label = name, values = {} }
        series[#series + 1] = by[name]
      end
      by[name].values[index[C.text(row[li])]] = C.num(row[yi])
    end
  else
    for _, s in ipairs(C.series(rs, show)) do
      local values = {}
      for _, row in ipairs(rs.rows) do
        values[index[C.text(row[li])]] = C.num(row[s.index])
      end
      series[#series + 1] = { label = s.label, values = values }
    end
  end
  return measures, series
end

---Each measure's range { lo, hi } (ECharts indicator min / max): 0 to the shared max (show.max,
---else the largest value), or show.axes_range's entry of its label ({ label, min, max }),
---or max_column's value in its row.
---@return { [1]: number, [2]: number }[]
function M.ranges(rs, show, measures, max)
  local out, by = {}, {}
  for _, e in ipairs(nn(show.axes_range) or {}) do
    by[tostring(nn(e.label))] = e
  end
  local mi = nn(show.max_column) and C.col(rs, show.max_column, "max_column")
  local row_max = {}
  if mi then
    local li = C.col(rs, nn(show.label_column), "label_column")
    for _, row in ipairs(rs.rows) do
      local m = C.text(row[li])
      row_max[m] = row_max[m] or C.num(row[mi])
    end
  end
  for k, m in ipairs(measures) do
    local e = by[m] or {}
    local lo = tonumber(nn(e.min)) or 0
    local hi = tonumber(nn(e.max)) or row_max[m] or max
    out[k] = { lo, hi > lo and hi or lo + 1 }
  end
  return out
end

---Whether pixel (x, y) is inside the polygon `pts` ({ { x, y } ... }).
function M.inside(pts, x, y)
  local yes, j = false, #pts
  for i = 1, #pts do
    local a, b = pts[i], pts[j]
    if (a[2] > y) ~= (b[2] > y) and x < (b[1] - a[1]) * (y - a[2]) / (b[2] - a[2]) + a[1] then
      yes = not yes
    end
    j = i
  end
  return yes
end

---The points of a ring at radius r: the spokes' (polygon), else around a circle.
local function ring_points(n, at, r, circle)
  local pts = {}
  local steps = circle and 48 or n
  for k = 1, steps do
    if circle then
      local a = 2 * math.pi * (k - 1) / steps
      pts[k] = { r * math.sin(a), r * math.cos(a) }
    else
      pts[k] = { at(k, r) }
    end
  end
  return pts
end

---Every other band between rings filled (ring { --fill: true }), from the center's.
local function fill_bands(canvas, n, at, rings, circle, group)
  local wpx, hpx = canvas:width_px(), canvas:height_px()
  local polys = {}
  for k = 1, rings do
    local ppx = {}
    for i, p in ipairs(ring_points(n, at, k / rings, circle)) do
      ppx[i] = { canvas:to_px(p[1]), canvas:to_py(p[2]) }
    end
    polys[k] = ppx
  end
  for y = 0, hpx - 1 do
    for x = 0, wpx - 1 do
      for k = 1, rings do
        if M.inside(polys[k], x + 0.5, y + 0.5) then
          if k % 2 == 1 then
            canvas:pixel(x, y, group)
          end
          break
        end
      end
    end
  end
end

---The grid: chart { --rings } rings over the scale (dotted but the outer one; polygons or,
-----grid-shape: circle, circles), the spokes (dotted).
local function draw_grid(ctx, canvas, n, at)
  local spoke, ring = ctx.css:hl("spoke"), ctx.css:hl("ring")
  local chart = ctx.css:get()
  local circle = chart["--grid-shape"] == "circle"
  local rings = math.max(1, chart["--rings"] or 2)
  local rs = ctx.css:get("ring")
  if rs.display ~= "none" then
    if rs["--fill"] == true then
      fill_bands(canvas, n, at, rings, circle, ring)
    end
    for k = 1, rings do
      local r = k / rings
      local pts = ring_points(n, at, r, circle)
      for i = 1, #pts do
        local a, b = pts[i], pts[i % #pts + 1]
        canvas:line(a[1], a[2], b[1], b[2], ring, r < 1 and 3 or nil)
      end
    end
  end
  if ctx.css:get("spoke").display ~= "none" then
    for k = 1, n do
      local x, y = at(k, 1)
      canvas:line(0, 0, x, y, spoke, 3)
    end
  end
end

---The measures' names around the polygon: over or under a spoke's end at the top or the
---bottom, else beside it; in grid `g` (the canvas at column `ox`, line 1).
local function write_labels(ctx, g, canvas, measures, at, lw, ox, rows)
  local lg = ctx.css:hl("label")
  for k, m in ipairs(measures) do
    local x, y = at(k, 1)
    local row, col = canvas:cell_of(x, y)
    local text = W.truncate(m, lw)
    local w = W.width(text)
    local r, c
    if math.abs(x) < 0.2 then -- top or bottom: centered over or under the spoke's end
      r, c = y > 0 and 0 or rows + 1, ox + col - math.floor(w / 2)
    elseif x > 0 then
      r, c = 1 + row, ox + col + 2
    else
      r, c = 1 + row, ox + col - 1 - w
    end
    local i = 0
    for ch in W.chars(text) do
      g:put(r, math.max(0, c) + i, ch, lg)
      i = i + 1
    end
  end
end

---The legend on a line under the chart.
local function add_legend(ctx, out, legend)
  local line, spans = "", {}
  for i, e in ipairs(legend) do
    if i > 1 then
      line = line .. "  "
    end
    local s = #line
    line = line .. "■"
    spans[#spans + 1] = { s, #line, e.group }
    s = #line
    line = line .. " " .. e.label
    spans[#spans + 1] = { s + 1, #line, C.item_hl(ctx, "legend", i, "legend") }
  end
  out.lines[#out.lines + 1] = line
  for _, sp in ipairs(spans) do
    out.hl[#out.hl + 1] = { row = #out.lines - 1, col_s = sp[1], col_e = sp[2], group = sp[3] }
  end
end

---Each series' polygon (filled with series { --fill }) and its vertices (point); the
---legend's entries.
local function draw_series(ctx, show, canvas, series, ranges, at)
  local n = #ranges
  local legend = {}
  for i, s in ipairs(series) do
    local group = C.color(ctx, show, i, nil, s.label)
    legend[i] = { label = s.label, group = group }
    local pts = {}
    for k = 1, n do
      local lo, hi = ranges[k][1], ranges[k][2]
      local x, y = at(k, math.max(0, math.min(1, ((s.values[k] or lo) - lo) / (hi - lo))))
      pts[k] = { x, y }
    end
    if C.item_style(ctx, "series", i, "series")["--fill"] then
      local wpx, hpx = canvas:width_px(), canvas:height_px()
      local ppx = {}
      for k, p in ipairs(pts) do
        ppx[k] = { canvas:to_px(p[1]), canvas:to_py(p[2]) }
      end
      for y = 0, hpx - 1 do
        for x = 0, wpx - 1 do
          if M.inside(ppx, x + 0.5, y + 0.5) then
            canvas:pixel(x, y, group)
          end
        end
      end
    end
    for k = 1, n do
      local a, b = pts[k], pts[k % n + 1]
      canvas:line(a[1], a[2], b[1], b[2], group)
    end
    local shown, pg = C.item_part(ctx, "series", i, "point", group)
    if shown then -- its vertices (ECharts symbol)
      local marker = C.item_style(ctx, "series", i, "point", "point").content
      marker = type(marker) == "string" and marker ~= "" and marker or "●"
      for _, p in ipairs(pts) do
        local row, col = canvas:cell_of(p[1], p[2])
        canvas:text(row, col, marker, pg)
      end
    end
  end
  return legend
end

function M.render(rs, show, ctx)
  local measures, series = M.data(rs, show)
  if #measures < 3 then
    local msg = "(a radar needs three measures or more)"
    return {
      lines = { msg },
      hl = { { row = 0, col_s = 0, col_e = #msg, group = ctx.css:hl("note") } },
    }
  end
  local max = tonumber(nn(show.max))
  if not max then
    max = 0
    for _, s in ipairs(series) do
      for k = 1, #measures do
        max = math.max(max, s.values[k] or 0)
      end
    end
  end
  max = max > 0 and max or 1
  local ranges = M.ranges(rs, show, measures, max)
  local lw = 0
  for _, m in ipairs(measures) do
    lw = math.max(lw, W.width(m))
  end
  lw = math.min(lw, 16)
  local legend_pos = C.legend_position(ctx, #series)
  -- a square canvas between the labels: as tall as the plot allows
  local px = ctx.canvas_type.px_per_char
  local rows =
    math.max(5, math.min(ctx.plot_height or 12, ctx.height - 2 - (legend_pos ~= "none" and 1 or 0)))
  local cols = math.ceil(rows * px.y / px.x)
  while rows > 5 and cols + 2 * (lw + 1) > ctx.width do
    rows = rows - 1
    cols = math.ceil(rows * px.y / px.x)
  end
  local canvas = ctx.canvas(cols, rows, { -1, 1 }, { -1, 1 })
  local n = #measures
  local function at(k, r) -- measure k at radius r (0..1): its data point
    local a = 2 * math.pi * (k - 1) / n
    return r * math.sin(a), r * math.cos(a)
  end
  draw_grid(ctx, canvas, n, at)
  local legend = draw_series(ctx, show, canvas, series, ranges, at)
  -- the canvas between margins for the labels, a line over and under it
  local g = require("dbdash.render.charts.lib.grid").new(rows + 2, cols + 2 * (lw + 1))
  local ox = lw + 1
  for idx, mask in pairs(canvas.masks) do
    if mask ~= 0 then
      g:put(1 + math.floor(idx / cols), ox + idx % cols, canvas.glyph(mask), canvas.colors[idx])
    end
  end
  for idx, ch in pairs(canvas.texts) do -- the markers over the dots
    g:put(1 + math.floor(idx / cols), ox + idx % cols, ch, canvas.colors[idx])
  end
  write_labels(ctx, g, canvas, measures, at, lw, ox, rows)
  local out = g:output()
  for i, l in ipairs(out.lines) do
    out.lines[i] = l:gsub(" +$", "")
  end
  while #out.lines > 0 and out.lines[#out.lines] == "" do -- the lines the polygon left empty
    out.lines[#out.lines] = nil
  end
  if legend_pos ~= "none" then
    add_legend(ctx, out, legend)
  end
  return out
end

return M
