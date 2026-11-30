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
  local spans = V.spans(values, stats, show)
  local names, split = V.split(rs, show, order)
  local sdens, sgroups
  if split and names then -- a density for each half; the scale the largest of them all
    sdens, top, sgroups = {}, 0, {}
    for k = 1, 2 do
      local list = vim.tbl_map(function(p)
        return p[k]
      end, split)
      local stat = vim.tbl_map(function(vs)
        return #vs > 0 and require("dbdash.render.charts.boxplot.boxdraw").stats(vs) or stats[1]
      end, list)
      local d, t = V.densities(list, stat, show, lo, hi, hpx - 1)
      for i = 1, #order do
        sdens[i] = sdens[i] or {}
        sdens[i][k] = #list[i] > 0 and d[i] or {}
      end
      top = math.max(top, t)
      sgroups[k] = C.color(ctx, show, k, nil, names[k] or "")
    end
    spec.legend, spec.legend_position = {}, C.legend_position(ctx, 2)
    for k, nm in ipairs(names) do
      spec.legend[k] = { label = nm, group = sgroups[k] }
    end
  end
  local slot = cols / #order -- columns per violin
  spec.xticks = {}
  local _, pg = C.item_part(ctx, "series", 1, "point", ctx.css:hl("point"))
  local show_points = C.item_style(ctx, "series", 1, "point", "point").display ~= "none"
  for i, name in ipairs(order) do
    local body, median, box, mean = V.groups(ctx, show, i, name)
    local center = (i - 0.5) * slot * canvas.px_x
    local half = slot * canvas.px_x * 0.45
    for _, h in ipairs(V.halves(show, i, dens, sdens, body, sgroups)) do
      for py = 0, hpx - 1 do
        local y = lo + (hi - lo) * py / (hpx - 1)
        local w = top > 0 and (h.dens[py] or 0) / top * half or 0
        if w >= 0.5 and y >= spans[i][1] and y <= spans[i][2] then
          local a, b = center, center + w
          if h.dir < 0 then
            a, b = center - w, center
          end
          for px = math.floor(a + 0.5), math.floor(b + 0.5) - 1 do
            canvas:pixel(px, py, h.group)
          end
        end
      end
    end
    if show_points then -- the values themselves (Plotly points: all), jittered across
      for k, v in ipairs(values[i]) do
        canvas:pixel(center + V.jitter(k, half), canvas:to_py(v), pg)
      end
    end
    local xc = (i - 0.5) * slot
    local mw = slot * 0.3
    canvas:line(xc - mw, stats[i].median, xc + mw, stats[i].median, median)
    if mean then -- dashed
      canvas:line(xc - mw, stats[i].mean, xc + mw, stats[i].mean, mean, 2)
    end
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
