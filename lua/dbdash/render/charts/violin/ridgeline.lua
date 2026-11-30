-- A ridgeline (joy plot): each category's density as one-sided hills along a shared x axis,
-- a band each from the top down, overlapping the band above (Vega-Lite ridgeline):
--      api │      ⢀⣴⣶⣦⡀
--          │   ⣀⣴⣿⣿⣿⣿⣿⣦⣀  ⢀⣀
--      web │⣀⣠⣴⣿⣿⣿⣿⣿⣿⣿⣿⣿⣿⣿⣷⣿⣿⣷⣄⡀
--          │          ⣀⣠⣤⣤⣶⣿⣷⣶⣤⣄⣀
--      db  │⣀⣀⣀⣀⣠⣤⣴⣶⣿⣿⣿⣿⣿⣿⣿⣿⣿⣿⣿⣿⣿⣶⣦⣤
-- A lower band is drawn over the one above it; the median a line up its hill.
local V = require("dbdash.render.charts.violin.common")
local C = require("dbdash.render.charts.lib.common")
local W = require("dbdash.util.width")

local M = { name = "ridgeline" }

M.OVERLAP = 1.6 -- a hill's height at its peak, in bands

---Clear a pixel of `canvas` (its pixel() only sets them): what a lower hill covers.
local function clear(canvas, px, py)
  px, py = math.floor(px), math.floor(py)
  if px < 0 or py < 0 or px >= canvas.cols * canvas.px_x or py >= canvas.rows * canvas.px_y then
    return
  end
  local top = canvas.rows * canvas.px_y - 1 - py
  local idx = math.floor(top / canvas.px_y) * canvas.cols + math.floor(px / canvas.px_x)
  local b = canvas.bit(px % canvas.px_x, top % canvas.px_y)
  canvas.masks[idx] = bit.band(canvas.masks[idx] or 0, bit.bnot(b))
end

function M.render(rs, show, ctx)
  local order, stats, lo, hi, values = V.data(rs, show)
  if not order then
    local msg = "(no numeric values)"
    return {
      lines = { msg },
      hl = { { row = 0, col_s = 0, col_e = #msg, group = ctx.css:hl("note") } },
    }
  end
  local axes = C.axes(show)
  lo, hi = C.limits(ctx, lo, hi, axes.xmin or axes.ymin, axes.xmax or axes.ymax, C.value_soft(axes))
  local per = 2 -- lines per band
  local labels = {}
  for i, name in ipairs(order) do
    labels[i] = W.truncate(name, math.max(6, math.floor(ctx.width / 4)))
  end
  local spec = {
    xlabel = axes.xlabel,
    ylabel = axes.ylabel,
    placement = axes.placement,
    ylabels = labels,
    height = (#order + 1) * per,
    min_rows = (#order + 1) * per,
  }
  local cols, rows = ctx.frame.plot_size(ctx, spec)
  local canvas = ctx.canvas(cols, rows, { lo, hi }, { 0, rows })
  local wpx = canvas:width_px()
  local dens, top, scale = V.densities(values, stats, show, lo, hi, wpx - 1)
  local spans = V.spans(values, stats, show)
  local band = (rows - per) / #order -- lines per band; the first hill rises into the top
  spec.yticks = {}
  for i, name in ipairs(order) do
    local body, median, _, mean = V.groups(ctx, show, i, name)
    local base_row = per + i * band -- from the top: the band's baseline
    local base = (rows - base_row) * canvas.px_y -- in pixels from the bottom
    local peak = band * canvas.px_y * M.OVERLAP
    for px = 0, wpx - 1 do
      local x = lo + (hi - lo) * px / (wpx - 1)
      local h = top > 0 and dens[i][px] / top * peak or 0
      if x >= spans[i][1] and x <= spans[i][2] then
        -- a lower hill covers the one above it where it is: cleared, then drawn
        for py = math.floor(base), math.floor(base + h) do
          clear(canvas, px, py)
          canvas:pixel(px, py, body)
        end
      end
    end
    local h = V.bandwidth(values[i], show, stats[i])
    local function up(v, group, dash) -- a line up the hill at v
      local hv = V.density(values[i], h, v) * scale[i] / top * band * M.OVERLAP
      canvas:line(v, rows - base_row, v, rows - base_row + hv, group, dash)
    end
    up(stats[i].median, median)
    if mean then
      up(stats[i].mean, mean, 2)
    end
    spec.yticks[i] = { row = math.min(rows - 1, math.floor(base_row) - 1), label = labels[i] }
  end
  spec.xticks = require("dbdash.render.charts.lib.xy").numeric_ticks(
    ctx,
    lo,
    hi,
    cols,
    axes.xnumber,
    axes.xticks
  )
  local body, body_hl = canvas:render()
  return ctx.frame.render(ctx, spec, { lines = body, hl = body_hl })
end

return M
