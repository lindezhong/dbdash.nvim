-- A contour plot on a pixel canvas (Plotly contour, histogram2dcontour): the grid of a heat
-- map (x_column, y_column, value_column; bins: a 2D histogram of points, histfunc,
-- normalize), its contour lines by marching squares (show.levels: N, or { start, end, step
-- }; Plotly ncontours, contours.start / end / size), and its cells' colors behind them
-- (chart { --coloring }: fill, the default, a band's color; heatmap, a cell's value's;
-- lines, the lines in their level's color; none). show.constraint: { op, value } draws one
-- boundary and fills where the values meet it (Plotly contours.type: constraint).
-- connect_gaps fills missing cells from their neighbours. The colors are a heat map's
-- (scale_min, scale_max, scale_mid, chart { --color-scale, --color-scheme, ... }), their
-- scale under the plot; line { display, --dash } the lines, level-label { display: block
-- } each level's value on its line, region { color } a constraint's area.
local H = require("dbdash.render.charts.heatmap.common")
local CS = require("dbdash.render.charts.lib.colorscale")
local C = require("dbdash.render.charts.lib.common")
local N = require("dbdash.render.charts.lib.numbers")
local W = require("dbdash.util.width")
local nn = require("dbdash.util.null").nn

local M = { name = "canvas" }

---The grid as a matrix z[i][j] (x index i from the left, y index j from the bottom), its
---labels; numeric ys put the largest on top. connect_gaps: a missing cell takes the mean
---of its neighbours, over and over until none is missing (Plotly connectgaps).
function M.matrix(g, show)
  local ys = vim.deepcopy(g.ys)
  local numeric = true
  for _, y in ipairs(ys) do
    numeric = numeric and tonumber(y) ~= nil
  end
  if numeric then
    table.sort(ys, function(a, b)
      return tonumber(a) > tonumber(b)
    end)
  end
  local nx, ny = #g.xs, #ys
  local z = {}
  for i, x in ipairs(g.xs) do
    z[i] = {}
    for k, y in ipairs(ys) do
      z[i][ny - k + 1] = H.get(g, x, y) -- the first label on top
    end
  end
  if nn(show.connect_gaps) == true then
    for _ = 1, nx + ny do
      local filled, missing = {}, false
      for i = 1, nx do
        for j = 1, ny do
          if z[i][j] == nil then
            local sum, k = 0, 0
            for _, d in ipairs({ { -1, 0 }, { 1, 0 }, { 0, -1 }, { 0, 1 } }) do
              local v = z[i + d[1]] and z[i + d[1]][j + d[2]]
              if v then
                sum, k = sum + v, k + 1
              end
            end
            if k > 0 then
              filled[#filled + 1] = { i, j, sum / k }
            else
              missing = true
            end
          end
        end
      end
      for _, f in ipairs(filled) do
        z[f[1]][f[2]] = f[3]
      end
      if not missing then
        break
      end
    end
  end
  return z, nx, ny, ys
end

---The levels: show.levels { start, end, step }, else about N of them (default 10) at nice
---values between the smallest and the largest; a constraint's own value(s).
function M.levels(ctx, show, lo, hi)
  local con = nn(show.constraint)
  if con then
    local v = nn(con.value)
    if type(v) == "table" then
      return { tonumber(v[1]), tonumber(v[2]) }
    end
    return { tonumber(v) }
  end
  local spec = nn(show.levels)
  local out = {}
  if type(spec) == "table" then
    local a, b, step = tonumber(nn(spec.start)), tonumber(nn(spec["end"])), tonumber(nn(spec.step))
    a, b = a or lo, b or hi
    step = step and step > 0 and step or (b - a) / 10
    for v = a, b + step * 1e-9, step do
      out[#out + 1] = v
    end
    return out
  end
  local values = ctx.ticks(lo, hi, math.max(2, tonumber(spec) or 10))
  for _, v in ipairs(values) do
    if v > lo and v < hi then
      out[#out + 1] = v
    end
  end
  return out
end

---The value at (x, y) of the matrix (bilinear between the four cells around it), nil
---where one of them is missing.
function M.at(z, nx, ny, x, y)
  local i, j =
    math.max(1, math.min(nx - 1, math.floor(x) + 1)),
    math.max(1, math.min(ny - 1, math.floor(y) + 1))
  local fx, fy = x - (i - 1), y - (j - 1)
  local a, b, c, d = z[i][j], z[i + 1][j], z[i][j + 1], z[i + 1][j + 1]
  if not (a and b and c and d) then
    return nil
  end
  return (a * (1 - fx) + b * fx) * (1 - fy) + (c * (1 - fx) + d * fx) * fy
end

---The segments of level `v` (marching squares): { x1, y1, x2, y2 } in grid coordinates.
function M.segments(z, nx, ny, v)
  local out = {}
  for i = 1, nx - 1 do
    for j = 1, ny - 1 do
      local c = { z[i][j], z[i + 1][j], z[i + 1][j + 1], z[i][j + 1] } -- bl, br, tr, tl
      if c[1] and c[2] and c[3] and c[4] then
        local x0, y0 = i - 1, j - 1
        local pos = { { x0, y0 }, { x0 + 1, y0 }, { x0 + 1, y0 + 1 }, { x0, y0 + 1 } }
        local cross = {} -- where the level crosses each edge
        for e = 1, 4 do
          local a, b = c[e], c[e % 4 + 1]
          if (a < v) ~= (b < v) then
            local t = (v - a) / (b - a)
            local pa, pb = pos[e], pos[e % 4 + 1]
            cross[#cross + 1] = { pa[1] + (pb[1] - pa[1]) * t, pa[2] + (pb[2] - pa[2]) * t }
          end
        end
        for k = 1, #cross - 1, 2 do -- two or four crossings: one or two segments
          out[#out + 1] = { cross[k][1], cross[k][2], cross[k + 1][1], cross[k + 1][2] }
        end
      end
    end
  end
  return out
end

---Whether `v` meets a constraint (Plotly's operations: =, <, >, [], ][).
local function meets(con, v)
  local op, val = nn(con.op) or "=", nn(con.value)
  local a = type(val) == "table" and tonumber(val[1]) or tonumber(val)
  local b = type(val) == "table" and tonumber(val[2]) or a
  if op == "<" then
    return v < a
  elseif op == ">" then
    return v > a
  elseif op == "[]" then
    return v >= a and v <= b
  elseif op == "][" then
    return v < a or v > b
  end
  return false
end

---Each cell's background behind the lines (chart { --coloring }; a constraint's region).
local function paint(ctx, show, canvas, body, z, nx, ny, levels, scale)
  local coloring = ctx.css:get()["--coloring"] or "fill"
  local con = nn(show.constraint)
  if not con and (coloring == "lines" or coloring == "none") then
    return
  end
  local hl, groups = require("dbdash.css.hl"), {}
  local region = ctx.css:get("region").color
  local B = require("dbdash.render.charts.lib.bands")
  for r = 0, canvas.rows - 1 do
    for c = 0, canvas.cols - 1 do
      local x = (c + 0.5) / canvas.cols * (nx - 1)
      local y = (canvas.rows - r - 0.5) / canvas.rows * (ny - 1)
      local v = M.at(z, nx, ny, x, y)
      local color
      if v and con then
        color = meets(con, v) and region or nil
      elseif v and coloring == "heatmap" then
        color = scale.color(v)
      elseif v then -- the band's middle
        local a, b = scale.lo, scale.hi
        for _, l in ipairs(levels) do
          if l <= v then
            a = l
          elseif l < b then
            b = l
          end
        end
        color = scale.color((a + b) / 2)
      end
      if color then
        groups[color] = groups[color] or hl.group({ ["background-color"] = color })
        B.paint(body, r, r, c, c, groups[color])
      end
    end
  end
end

---The lines of the levels (line { display: none } hides them), each level's value on
---its line (level-label { display: block }).
local function draw_lines(ctx, show, canvas, z, nx, ny, levels, scale)
  local lst = ctx.css:get("line")
  if lst.display == "none" then
    return
  end
  local by_level = (ctx.css:get()["--coloring"] or "fill") == "lines" and not nn(show.constraint)
  local labels = ctx.css:get("level-label").display ~= "none"
  local lg = ctx.css:hl("level-label")
  for _, v in ipairs(levels) do
    local g = by_level and ctx.color(scale.color(v)) or ctx.css:hl("line")
    local segs = M.segments(z, nx, ny, v)
    for _, s in ipairs(segs) do
      canvas:line(s[1], s[2], s[3], s[4], g, lst["--dash"])
    end
    local mid = segs[math.ceil(#segs / 2)]
    if labels and mid then
      local row, col = canvas:cell_of((mid[1] + mid[3]) / 2, (mid[2] + mid[4]) / 2)
      local text = N.text(v, N.spec(show))
      canvas:text(row, math.max(0, math.min(canvas.cols - W.width(text), col)), text, lg)
    end
  end
end

function M.render(rs, show, ctx)
  local g = H.grid(rs, show)
  if #g.xs < 2 or #g.ys < 2 then
    local msg = "(a contour needs a grid of 2 x 2 cells or more)"
    return {
      lines = { msg },
      hl = { { row = 0, col_s = 0, col_e = #msg, group = ctx.css:hl("note") } },
    }
  end
  local z, nx, ny, ys = M.matrix(g, show)
  local scale = CS.colors(show, g, ctx)
  local levels = M.levels(ctx, show, g.lo, g.hi)
  local axes = C.axes(show)
  local spec = {
    xlabel = axes.xlabel,
    ylabel = axes.ylabel,
    placement = axes.placement,
    ylabels = ys,
    height = ctx.plot_height,
  }
  local cols, rows = ctx.frame.plot_size(ctx, spec)
  local canvas = ctx.canvas(cols, rows, { 0, nx - 1 }, { 0, ny - 1 })
  draw_lines(ctx, show, canvas, z, nx, ny, levels, scale)
  local lines, hl = canvas:render()
  local body = { lines = lines, hl = hl }
  paint(ctx, show, canvas, body, z, nx, ny, levels, scale)
  -- the labels of the grid, as many as fit
  spec.yticks, spec.xticks = {}, {}
  local every = math.max(1, math.ceil(ny / math.max(1, rows)))
  for k = 1, ny, every do
    local row = canvas:cell_of(0, ny - k)
    spec.yticks[#spec.yticks + 1] = { row = row, label = ys[k] }
  end
  local w = 0
  for _, x in ipairs(g.xs) do
    w = math.max(w, W.width(x))
  end
  local step = math.max(1, math.ceil((w + 2) * nx / math.max(1, cols)))
  for i = 1, nx, step do
    local _, col = canvas:cell_of(i - 1, 0)
    spec.xticks[#spec.xticks + 1] = { col = col, label = g.xs[i] }
  end
  local out = ctx.frame.render(ctx, spec, body)
  local left = 0
  for _, y in ipairs(ys) do
    left = math.max(left, W.width(y))
  end
  return CS.legend(ctx, out, scale, left + 2, show)
end

return M
