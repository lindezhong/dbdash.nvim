-- A gauge as an arc on a pixel canvas (braille by default), the value under it between min
-- and max (a Grafana gauge):
--     ⢀⣠⣴⣶⣿⣿⣿⣿⣶⣦⣄⡀
--   ⣠⣾⣿⣿⡿⠟⠋⠉⠉⠙⠛⠛⠷⣦⣄
--  ⣼⣿⣿⠋          ⠙⢷⣧
--  0       85 %      100
-- The bar part fills the arc from min to the value, the track the rest; threshold
-- { display: block } draws the thresholds' bands on its outer edge. chart { --angle } is
-- how far it sweeps: 180 (default), 240 or 360.
local W = require("dbdash.util.width")
local arc = require("dbdash.render.charts.lib.arc")
local G = require("dbdash.render.charts.gauge.common")

local M = { name = "arc" }

---The circle's rows and columns: as tall as the plot allows (the lines under it left
---free), at most as wide as the window.
local function size(ctx, angle, under)
  local px = ctx.canvas_type.px_per_char
  local function cols_for(r)
    return math.ceil(r * px.y / px.x)
  end
  local room = math.max(2, math.min(ctx.plot_height or 8, ctx.height - under))
  local rows = room
  while arc.rows(rows + 1, angle) <= room do
    rows = rows + 1
  end
  while rows > 2 and (arc.rows(rows, angle) > room or cols_for(rows) > ctx.width) do
    rows = rows - 1
  end
  return cols_for(rows), rows
end

---Draw the ring: the track, the bar from fraction `a` to `b` over it (G.filled), and the
---thresholds' bands on the outer edge when they show; chart { --segments } gaps blank.
local function fill(ctx, canvas, a, b, angle, bands)
  local segments = ctx.css:get()["--segments"]
  local wpx, hpx = canvas:width_px(), canvas:height_px()
  local cx, cy = wpx / 2, hpx / 2
  local r = math.min(cx, cy)
  local inner, outer = 0.6 * r, r
  local band_from
  if bands then
    band_from, outer = 0.88 * r, 0.8 * r
    inner = 0.52 * r
  end
  local _, track = G.part(ctx, "track")
  local _, bar = G.part(ctx, "bar")
  local band_groups = {}
  for i, band in ipairs(bands or {}) do
    band_groups[i] = G.band_group(ctx, band.class)
  end
  -- two passes: a cell shows its last color, so the bar wins over the track at its end
  for pass = 1, 2 do
    for y = 0, hpx - 1 do
      for x = 0, wpx - 1 do
        local dx, dy = x + 0.5 - cx, y + 0.5 - cy
        local d = math.sqrt(dx * dx + dy * dy)
        local f = arc.fraction(dx, dy, angle)
        if f and G.in_gap(f, segments, 0.06) then
          f = nil
        end
        if f then
          if d >= inner and d <= outer then
            local on = f >= a and f <= b
            if pass == 1 and not on then
              canvas:pixel(x, y, track)
            elseif pass == 2 and on then
              canvas:pixel(x, y, bar)
            end
          elseif pass == 1 and band_from and d >= band_from and d <= r then
            for i, band in ipairs(bands) do
              if f >= band.from and f <= band.to then
                canvas:pixel(x, y, band_groups[i])
                break
              end
            end
          end
        end
      end
    end
  end
end

---The pointer (pointer { display: block }; ECharts pointer): a line from the center to
---the ring at fraction f.
local function pointer(ctx, canvas, f, angle)
  local st, g = G.part(ctx, "pointer")
  if st.display == "none" then
    return
  end
  local wpx, hpx = canvas:width_px(), canvas:height_px()
  local cx, cy = wpx / 2, hpx / 2
  local r = math.min(cx, cy)
  local start = angle >= 360 and 0 or -angle / 2
  local a = math.rad(start + f * angle)
  for t = 0, math.floor(0.85 * r) do
    canvas:pixel(math.floor(cx + t * math.sin(a)), math.floor(cy + t * math.cos(a)), g)
  end
end

local function one(rs, show, ctx)
  local out = G.out()
  local v, err = G.value(rs, show)
  if err or type(v) ~= "number" then
    return G.no_number(ctx, out, show, v, err)
  end
  local angle = ctx.css:get()["--angle"] or 180
  local lo, hi = G.range(show)
  local threshold = G.part(ctx, "threshold")
  local bands = threshold.display ~= "none" and G.bands(show, lo, hi) or nil
  local under = require("dbdash.util.null").nn(show.label) and 2 or 1
  local cols, rows = size(ctx, angle, under)
  local canvas = ctx.canvas(cols, rows, { 0, 1 }, { 0, 1 })
  local a, b = G.filled(show, v, lo, hi)
  fill(ctx, canvas, a, b, angle, bands)
  pointer(ctx, canvas, G.fraction(v, lo, hi), angle)
  local body, body_hl = canvas:render()
  local keep = arc.rows(rows, angle)
  for i = 1, keep do
    local spans = {}
    for _, h in ipairs(body_hl) do
      if h.row == i - 1 then
        spans[#spans + 1] = { h.col_s, h.col_e, h.group }
      end
    end
    out:add(body[i], spans)
  end
  G.value_line(ctx, out, show, v, W.width(body[1] or ""))
  G.sparkline(ctx, out, show, W.width(body[1] or ""))
  return G.center(out, ctx.width)
end

function M.render(rs, show, ctx)
  return G.each(rs, show, ctx, one)
end

return M
