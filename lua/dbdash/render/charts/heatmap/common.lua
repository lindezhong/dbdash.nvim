-- Heat map helpers: grid extraction and the legend of its color scale (lib/colorscale).
local N = require("dbdash.render.charts.lib.numbers")
local C = require("dbdash.render.charts.lib.common")
local CS = require("dbdash.render.charts.lib.colorscale")
local nn = require("dbdash.util.null").nn

local M = {}

---Ordered unique keys of a column: numeric columns sort ascending, others keep row order.
local function keys(rs, i)
  local seen, out, numeric = {}, {}, true
  for _, row in ipairs(rs.rows) do
    local v = row[i]
    local k = C.text(v)
    if not seen[k] then
      seen[k] = true
      out[#out + 1] = { key = k, num = C.num(v) }
      numeric = numeric and type(v) == "number"
    end
  end
  if numeric then
    table.sort(out, function(a, b)
      return a.num < b.num
    end)
  end
  local labels = {}
  for j, e in ipairs(out) do
    labels[j] = e.key
  end
  return labels
end

-- grids by result: the DOM build (render/content/chart.lua) and the renderer share one
local grids = setmetatable({}, { __mode = "k" })

---The grid of the rows: show.filter_min / filter_max leave the cells outside them blank
---(Grafana filterValues), their range of the rest; axes' reverse turns x or y around.
---@return { xs: string[], ys: string[], values: table<string, number>, lo: number, hi: number }
function M.grid(rs, show)
  local key = vim.inspect({
    show.x_column,
    show.y_column,
    show.value_column,
    nn(show.bins),
    show.filter_min,
    show.filter_max,
    show.axes,
  })
  local hit = grids[rs]
  if hit and hit.key == key then
    return hit.grid
  end
  local g = M.compute_grid(rs, show)
  local fmin, fmax = tonumber(nn(show.filter_min)), tonumber(nn(show.filter_max))
  if fmin or fmax then
    local lo, hi
    for k, v in pairs(g.values) do
      if (fmin and v < fmin) or (fmax and v > fmax) then
        g.values[k] = nil
      else
        lo, hi = math.min(lo or v, v), math.max(hi or v, v)
      end
    end
    g.lo, g.hi = lo or 0, hi or 0
  end
  local axes = C.axes(show)
  if axes.xscale.reverse then
    g.xs = vim.fn.reverse(vim.deepcopy(g.xs))
  end
  if axes.yscale.reverse then
    g.ys = vim.fn.reverse(vim.deepcopy(g.ys))
  end
  grids[rs] = { key = key, grid = g }
  return g
end

---The bins of a 2D histogram (show.bins: N, or { nx, ny }) over the numbers of x_column and
---y_column: each cell the sum of value_column in it, else the count of its rows; the labels
---the bins' starts.
local function binned_grid(rs, show)
  local axes = nn(show.axes) or {} -- the bins' labels by their axes' number specs
  local xspec, yspec = N.spec(nn(axes.x_axis)), N.spec(nn(axes.y_axis))
  local bins = nn(show.bins)
  local nx = tonumber(type(bins) == "table" and nn(bins[1]) or bins) or 10
  local ny = tonumber(type(bins) == "table" and nn(bins[2]) or bins) or nx
  nx, ny = math.max(1, math.floor(nx)), math.max(1, math.floor(ny))
  local xi = C.col(rs, nn(show.x_column), "x_column")
  local yi = C.col(rs, nn(show.y_column), "y_column")
  local vi = nn(show.value_column) and C.col(rs, show.value_column, "value_column")
  local pts, xlo, xhi, ylo, yhi = {}, nil, nil, nil, nil
  for _, row in ipairs(rs.rows) do
    local x, y = C.num(row[xi]), C.num(row[yi])
    local v = vi and C.num(row[vi]) or (not vi and 1) or nil
    if x and y and v then
      pts[#pts + 1] = { x, y, v }
      xlo, xhi = math.min(xlo or x, x), math.max(xhi or x, x)
      ylo, yhi = math.min(ylo or y, y), math.max(yhi or y, y)
    end
  end
  local xs, ys, values = {}, {}, {}
  if #pts == 0 then
    return { xs = xs, ys = ys, values = values, lo = 0, hi = 0 }
  end
  local xw = (xhi - xlo) / nx
  local yw = (yhi - ylo) / ny
  xw, yw = xw > 0 and xw or 1, yw > 0 and yw or 1
  for k = 0, nx - 1 do
    xs[k + 1] = N.text(xlo + k * xw, xspec)
  end
  for k = 0, ny - 1 do
    ys[k + 1] = N.text(ylo + k * yw, yspec)
  end
  for _, p in ipairs(pts) do
    local bx = math.min(nx - 1, math.floor((p[1] - xlo) / xw))
    local by = math.min(ny - 1, math.floor((p[2] - ylo) / yw))
    local key = xs[bx + 1] .. "\0" .. ys[by + 1]
    values[key] = (values[key] or 0) + p[3]
  end
  local lo, hi
  for _, v in pairs(values) do
    lo, hi = math.min(lo or v, v), math.max(hi or v, v)
  end
  -- the largest y on top, as a scatter's
  local down = {}
  for k = #ys, 1, -1 do
    down[#down + 1] = ys[k]
  end
  return { xs = xs, ys = down, values = values, lo = lo or 0, hi = hi or 0 }
end

function M.compute_grid(rs, show)
  if nn(show.bins) then
    return binned_grid(rs, show)
  end
  local xi = C.col(rs, nn(show.x_column), "x_column")
  local yi = C.col(rs, nn(show.y_column), "y_column")
  local vi = C.col(rs, nn(show.value_column), "value_column")
  local values, lo, hi = {}, nil, nil
  for _, row in ipairs(rs.rows) do
    local v = C.num(row[vi])
    if v then
      values[C.text(row[xi]) .. "\0" .. C.text(row[yi])] = v
      lo = math.min(lo or v, v)
      hi = math.max(hi or v, v)
    end
  end
  return { xs = keys(rs, xi), ys = keys(rs, yi), values = values, lo = lo or 0, hi = hi or 0 }
end

function M.get(g, x, y)
  return g.values[x .. "\0" .. y]
end

---Scale legend line appended below the chart (legend { display: none } hides it).
function M.legend(ctx, out, g, indent, scale, show)
  if show and C.legend_position(ctx, 2) == "none" then
    return out
  end
  scale = scale or { lo = g.lo, hi = g.hi }
  local f = show and N.spec(show) or nil
  local parts, hl = { string.rep(" ", indent) }, {}
  local pos = indent
  local function put(s, group)
    parts[#parts + 1] = s
    if group then
      hl[#hl + 1] = { col_s = pos, col_e = pos + #s, group = group }
    end
    pos = pos + #s
  end
  if scale.steps then
    for i, st in ipairs(scale.steps) do
      put((i > 1 and "  " or "") .. "█", ctx.color(st.color))
      put(" ≥" .. N.text(st.value, f), ctx.css:hl("legend"))
    end
  else
    put(N.text(scale.lo, f) .. " ", ctx.css:hl("axis"))
    for l = 1, CS.LEVELS do
      put("█", ctx.color(CS.level_hex(l, scale.stops)))
    end
    put(" " .. N.text(scale.hi, f), ctx.css:hl("axis"))
  end
  out.lines[#out.lines + 1] = table.concat(parts)
  for _, h in ipairs(hl) do
    h.row = #out.lines - 1
    out.hl[#out.hl + 1] = h
  end
  return out
end

return M
