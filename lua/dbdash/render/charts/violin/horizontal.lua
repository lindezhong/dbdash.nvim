-- Violins one above the other, the values along an x axis (Plotly violin, orientation h):
-- each category's density mirrored around its middle line, its median a line across it;
-- box { display: block } draws the line from its first to its third quartile.
local V = require("dbdash.render.charts.violin.common")
local C = require("dbdash.render.charts.lib.common")
local W = require("dbdash.util.width")

local M = { name = "horizontal" }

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
  local per = 3 -- lines per violin
  local labels = {}
  for i, name in ipairs(order) do
    labels[i] = W.truncate(name, math.max(6, math.floor(ctx.width / 4)))
  end
  local spec = {
    xlabel = axes.xlabel,
    ylabel = axes.ylabel,
    placement = axes.placement,
    ylabels = labels,
    height = #order * per,
    min_rows = #order * per,
  }
  local cols, rows = ctx.frame.plot_size(ctx, spec)
  local canvas = ctx.canvas(cols, rows, { lo, hi }, { 0, rows })
  local wpx = canvas:width_px()
  local dens, top = V.densities(values, stats, show, lo, hi, wpx - 1)
  local slot = rows / #order
  spec.yticks = {}
  for i, name in ipairs(order) do
    local body, median, box = V.groups(ctx, show, i, name)
    local yc = rows - (i - 0.5) * slot -- the middle line, from the bottom
    local center, half = yc * canvas.px_y, slot * canvas.px_y * 0.45
    for px = 0, wpx - 1 do
      local x = lo + (hi - lo) * px / (wpx - 1)
      local h = top > 0 and dens[i][px] / top * half or 0
      if h >= 0.5 and x >= stats[i].min and x <= stats[i].max then
        for py = math.floor(center - h + 0.5), math.floor(center + h + 0.5) - 1 do
          canvas:pixel(px, py, body)
        end
      end
    end
    local mh = slot * 0.3
    canvas:line(stats[i].median, yc - mh, stats[i].median, yc + mh, median)
    if box then
      canvas:line(stats[i].q1, yc, stats[i].q3, yc, box)
    end
    spec.yticks[i] = { row = math.floor((i - 0.5) * slot), label = labels[i] }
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
