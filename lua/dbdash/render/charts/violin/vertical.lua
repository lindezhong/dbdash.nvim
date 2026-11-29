-- Violins side by side, the values up a y axis (Plotly violin): each category's density
-- mirrored around its middle, its median a line across it; box { display: block } draws
-- the line from its first to its third quartile.
--        ┌──────────────────────┐
--    150 │     ⢀⡀               │
--        │    ⢠⣿⣿⡄       ⢀⡀     │
--    100 │   ⠠⠿⠿⠿⠿⠄     ⢰⣿⣿⡆    │
--        │    ⠙⣿⣿⠋     ⠤⠿⠿⠿⠿⠤   │
--     50 │     ⠈⠁        ⠙⠋     │
--        └──────────────────────┘
--            api          web
local V = require("dbdash.render.charts.violin.common")
local C = require("dbdash.render.charts.lib.common")
local W = require("dbdash.util.width")

local M = { name = "vertical" }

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
  lo, hi = C.limits(ctx, lo, hi, axes.ymin, axes.ymax, axes.ysoft)
  local spec = {
    xlabel = axes.xlabel,
    ylabel = axes.ylabel,
    placement = axes.placement,
    height = ctx.plot_height,
  }
  local _, labels = C.y_ticks(ctx, lo, hi, 15, axes.ynumber)
  spec.ylabels = labels
  local _, rows0 = ctx.frame.plot_size(ctx, spec)
  spec.yticks, spec.ylabels = C.y_ticks(ctx, lo, hi, rows0, axes.ynumber)
  local cols, rows = ctx.frame.plot_size(ctx, spec)
  local canvas = ctx.canvas(cols, rows, { 0, cols }, { lo, hi })
  local hpx = canvas:height_px()
  local dens, top = V.densities(values, stats, show, lo, hi, hpx - 1)
  local slot = cols / #order -- columns per violin
  spec.xticks = {}
  for i, name in ipairs(order) do
    local body, median, box = V.groups(ctx, show, i, name)
    local center = (i - 0.5) * slot * canvas.px_x
    local half = slot * canvas.px_x * 0.45
    for py = 0, hpx - 1 do
      local y = lo + (hi - lo) * py / (hpx - 1)
      local w = top > 0 and dens[i][py] / top * half or 0
      if w >= 0.5 and y >= stats[i].min and y <= stats[i].max then
        for px = math.floor(center - w + 0.5), math.floor(center + w + 0.5) - 1 do
          canvas:pixel(px, py, body)
        end
      end
    end
    local xc = (i - 0.5) * slot
    local mw = slot * 0.3
    canvas:line(xc - mw, stats[i].median, xc + mw, stats[i].median, median)
    if box then
      canvas:line(xc, stats[i].q1, xc, stats[i].q3, box)
    end
    spec.xticks[i] =
      { col = math.floor(xc), label = W.truncate(name, math.max(3, math.floor(slot) - 1)) }
  end
  local body, body_hl = canvas:render()
  return ctx.frame.render(ctx, spec, { lines = body, hl = body_hl })
end

return M
