-- A scatter plot matrix on a pixel canvas (braille by default; Plotly splom): a panel per
-- pair of y_columns' dimensions, row i against column j (j across, i up), the dimensions'
-- names left of the rows and under the columns. y_columns' entries are a column or {
-- column, label, scale: linear | log }; a column that is not numbers is a category axis
-- (its values in order of appearance). chart { --diagonal: histogram | label | none }
-- (Plotly diagonal.visible), --half: both | lower | upper (showlowerhalf, showupperhalf).
-- color_column: a series per value (a legend); color_by_column: each point along a color
-- scale (its scale under the plot); size_column: a circle by the value's square root;
-- point { content }: a marker character, else a dot.
local C = require("dbdash.render.charts.lib.common")
local W = require("dbdash.util.width")
local nn = require("dbdash.util.null").nn

local M = { name = "canvas" }

---The dimensions: { label, values (0..1 a row, nil missing), ticks? (categories) }.
function M.dimensions(rs, show)
  local out = {}
  for _, e in ipairs(nn(show.y_columns) or {}) do
    local col = type(e) == "table" and nn(e.column) or e
    local i = C.col(rs, col, "y_columns")
    local log = type(e) == "table" and nn(e.scale) == "log"
    local raw, numeric = {}, true
    for r, row in ipairs(rs.rows) do
      local v = row[i]
      raw[r] = v
      if v ~= nil and v ~= vim.NIL and not C.num(v) then
        numeric = false
      end
    end
    local d = { label = type(e) == "table" and nn(e.label) or tostring(col), values = {} }
    if numeric then
      local lo, hi
      local nums = {}
      for r, v in pairs(raw) do
        local n = C.num(v)
        if n and log then
          n = n > 0 and math.log10(n) or nil
        end
        nums[r] = n
        if n then
          lo, hi = math.min(lo or n, n), math.max(hi or n, n)
        end
      end
      for r = 1, #rs.rows do
        local n = nums[r]
        d.values[r] = n and (hi > lo and (n - lo) / (hi - lo) or 0.5) or nil
      end
    else -- a category axis: its values in order of appearance
      local index, cats = {}, {}
      for r = 1, #rs.rows do
        local t = (raw[r] ~= nil and raw[r] ~= vim.NIL) and C.text(raw[r]) or nil
        if t and not index[t] then
          cats[#cats + 1] = t
          index[t] = #cats
        end
      end
      for r = 1, #rs.rows do
        local t = (raw[r] ~= nil and raw[r] ~= vim.NIL) and C.text(raw[r]) or nil
        d.values[r] = t and (index[t] - 0.5) / #cats or nil
      end
      d.categories = cats
    end
    out[#out + 1] = d
  end
  return out
end

---Each row's group: its color_column value's series, its color_by_column value's color,
---else the first series'; the series' names (a legend) and the scale (color_by_column).
local function colors(ctx, rs, show)
  local groups, names, scale = {}, nil, nil
  if nn(show.color_column) then
    local ci = C.col(rs, show.color_column, "color_column")
    local index = {}
    names = {}
    for r, row in ipairs(rs.rows) do
      local t = C.text(row[ci])
      if not index[t] then
        names[#names + 1] = t
        index[t] = #names
      end
      groups[r] = C.color(ctx, show, index[t], nil, t)
    end
  elseif nn(show.color_by_column) then
    local vi = C.col(rs, show.color_by_column, "color_by_column")
    local lo, hi
    for _, row in ipairs(rs.rows) do
      local v = C.num(row[vi])
      if v then
        lo, hi = math.min(lo or v, v), math.max(hi or v, v)
      end
    end
    scale = require("dbdash.render.charts.lib.colorscale").colors(
      show,
      { lo = lo or 0, hi = hi or 0 },
      ctx
    )
    for r, row in ipairs(rs.rows) do
      local v = C.num(row[vi])
      groups[r] = v and ctx.color(scale.color(v)) or C.color(ctx, show, 1)
    end
  else
    local g = C.color(ctx, show, 1)
    for r = 1, #rs.rows do
      groups[r] = g
    end
  end
  return groups, names, scale
end

---A dimension's histogram in a panel (the diagonal): its values in a bin per pixel column
---pair, as bars up from the panel's bottom.
local function histogram(canvas, d, x0, y0, w, h, group)
  local bins = math.max(2, math.floor(w * canvas.px_x / 2))
  local counts, top = {}, 0
  for _, v in pairs(d.values) do
    local b = math.min(bins, math.floor(v * bins) + 1)
    counts[b] = (counts[b] or 0) + 1
    top = math.max(top, counts[b])
  end
  for b = 1, bins do
    local c = counts[b] or 0
    if c > 0 then
      local x = x0 + (b - 0.5) / bins * w
      canvas:line(x, y0, x, y0 + c / top * h * 0.9, group)
    end
  end
end

---Whether panel (row i, column j) is drawn (chart { --half }).
local function shown(half, i, j)
  if i == j then
    return true
  end
  return half == "both" or (half == "lower" and i > j) or (half == "upper" and i < j)
end

---Every panel: the diagonal's (a histogram or a name), the pairs' points.
local function draw_panels(ctx, rs, show, canvas, dims, size, groups, diagonal, half)
  local k, pw, ph, rows = #dims, size.pw, size.ph, size.rows
  local _, pg = C.item_part(ctx, "series", 1, "point", nil)
  local marker = C.item_style(ctx, "series", 1, "point", "point").content
  marker = type(marker) == "string" and marker ~= "" and marker or nil
  local sizes, biggest
  if nn(show.size_column) then
    local si = C.col(rs, show.size_column, "size_column")
    sizes, biggest = {}, 0
    for r, row in ipairs(rs.rows) do
      sizes[r] = C.num(row[si])
      biggest = math.max(biggest, math.abs(sizes[r] or 0))
    end
  end
  local lg = ctx.css:hl("label")
  for i = 1, k do -- the rows from the top
    for j = 1, k do
      local x0, y0 = (j - 1) * pw + 0.5, rows - i * ph + 0.5 -- the panel's lower left
      local w, h = pw - 1, ph - 1
      if i == j then
        if diagonal == "histogram" then
          histogram(canvas, dims[i], x0, y0, w, h, ctx.css:hl("diagonal"))
        elseif diagonal == "label" then
          local row, col = canvas:cell_of(x0 + w / 2, y0 + h / 2)
          local text = W.truncate(dims[i].label, math.max(3, math.floor(w)))
          canvas:text(row, math.max(0, col - math.floor(W.width(text) / 2)), text, lg)
        end
      elseif shown(half, i, j) then
        for r = 1, #rs.rows do
          local vx, vy = dims[j].values[r], dims[i].values[r]
          if vx and vy then
            local x, y = x0 + vx * w, y0 + vy * h
            local g = pg or groups[r]
            if sizes and sizes[r] and biggest > 0 then
              canvas:circle(
                x,
                y,
                math.max(1, math.sqrt(math.abs(sizes[r]) / biggest) * canvas.px_y * 1.5),
                g
              )
            end
            if marker then
              local row, col = canvas:cell_of(x, y)
              canvas:text(row, col, marker, g)
            else
              canvas:point(x, y, g)
            end
          end
        end
      end
    end
  end
end

function M.render(rs, show, ctx)
  local dims = M.dimensions(rs, show)
  local k = #dims
  if k < 2 then
    local msg = "(a scatter plot matrix needs two y_columns or more)"
    return {
      lines = { msg },
      hl = { { row = 0, col_s = 0, col_e = #msg, group = ctx.css:hl("note") } },
    }
  end
  local chart = ctx.css:get()
  local diagonal, half = chart["--diagonal"] or "histogram", chart["--half"] or "both"
  local groups, names, scale = colors(ctx, rs, show)
  local outer = diagonal ~= "label" -- the names left of the rows and under the columns
  local lw = 0
  for _, d in ipairs(dims) do
    lw = math.max(lw, W.width(d.label))
  end
  lw = outer and math.min(lw, 12) + 1 or 0
  local lg = ctx.css:hl("label")
  local extra = (names and C.legend_position(ctx, #names) ~= "none" and 1 or 0) + (scale and 1 or 0)
  local rows =
    math.max(k * 2, math.min(ctx.plot_height or 16, ctx.height - (outer and 1 or 0) - extra))
  local cols = math.max(k * 4, ctx.width - lw)
  local canvas = ctx.canvas(cols, rows, { 0, cols }, { 0, rows })
  local pw, ph = cols / k, rows / k -- a panel's cells, a gap of a cell kept
  draw_panels(
    ctx,
    rs,
    show,
    canvas,
    dims,
    { pw = pw, ph = ph, rows = rows },
    groups,
    diagonal,
    half
  )
  local body, body_hl = canvas:render()
  local out = { lines = {}, hl = {} }
  for r, line in ipairs(body) do -- the rows' names at their panels' middles
    local name = ""
    if outer and (r - 1) % math.max(1, math.floor(ph)) == math.floor(ph / 2) then
      local d = dims[math.min(k, math.floor((r - 1) / ph) + 1)]
      name = W.truncate(d.label, lw - 1)
    end
    local pad = name .. (" "):rep(lw - W.width(name))
    out.lines[r] = pad .. line
    if name ~= "" then
      out.hl[#out.hl + 1] = { row = r - 1, col_s = 0, col_e = #name, group = lg }
    end
  end
  for _, h in ipairs(body_hl) do
    local lead = #out.lines[h.row + 1] - #body[h.row + 1]
    out.hl[#out.hl + 1] =
      { row = h.row, col_s = h.col_s + lead, col_e = h.col_e + lead, group = h.group }
  end
  if outer then -- the columns' names under them
    local line = (" "):rep(lw)
    for j = 1, k do
      local text = W.truncate(dims[j].label, math.max(3, math.floor(pw) - 1))
      local at = lw + math.floor((j - 0.5) * pw - W.width(text) / 2)
      line = line .. (" "):rep(math.max(0, at - W.width(line))) .. text
      out.hl[#out.hl + 1] = { row = #out.lines, col_s = #line - #text, col_e = #line, group = lg }
    end
    out.lines[#out.lines + 1] = line
  end
  if names and C.legend_position(ctx, #names) ~= "none" then
    local line, spans = "", {}
    for n, name in ipairs(names) do
      local s = #line + (n > 1 and 2 or 0)
      line = line .. (n > 1 and "  " or "") .. "■"
      spans[#spans + 1] = { s, #line, C.color(ctx, show, n, nil, name) }
      s = #line + 1
      line = line .. " " .. name
      spans[#spans + 1] = { s, #line, C.item_hl(ctx, "legend", n, "legend") }
    end
    out.lines[#out.lines + 1] = line
    for _, sp in ipairs(spans) do
      out.hl[#out.hl + 1] = { row = #out.lines - 1, col_s = sp[1], col_e = sp[2], group = sp[3] }
    end
  end
  if scale then
    return require("dbdash.render.charts.lib.colorscale").legend(ctx, out, scale, lw, show)
  end
  return out
end

return M
