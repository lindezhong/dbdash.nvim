-- Parallel categories on a pixel canvas (braille by default; Plotly parcats): a column per
-- dimension (y_columns), its categories stacked in it as tall as their counts, and the
-- rows' paths through them as bands from one dimension's category to the next's (lib/flows;
-- chart { --shape: curve | linear }). y_columns' entries are a column or { column, label,
-- order: data | asc | desc, categories: [...] } (Plotly categoryorder, categoryarray: those
-- first, in that order). value_column counts each row (default 1). color_column: a series
-- per value, a path in its color (a legend); color_by_column: along a color scale. Within
-- a category the paths are in the order of their categories from the first dimension on
-- (show.sort_paths: forward) or from the last (backward); chart { --bundle-colors: true }
-- keeps a color's paths together (Plotly bundlecolors).
local C = require("dbdash.render.charts.lib.common")
local F = require("dbdash.render.charts.lib.flows")
local W = require("dbdash.util.width")
local nn = require("dbdash.util.null").nn

local M = { name = "canvas" }

---The dimensions: { label, index (its column), categories (in order), at (a category's
---place in them) }.
function M.dimensions(rs, show)
  local out = {}
  for _, e in ipairs(nn(show.y_columns) or {}) do
    local col = type(e) == "table" and nn(e.column) or e
    local i = C.col(rs, col, "y_columns")
    local d = { label = type(e) == "table" and nn(e.label) or tostring(col), index = i }
    local cats, at = {}, {}
    for _, c in ipairs(type(e) == "table" and nn(e.categories) or {}) do
      if not at[tostring(c)] then
        cats[#cats + 1] = tostring(c)
        at[tostring(c)] = #cats
      end
    end
    local seen = {}
    local rest = {}
    for _, row in ipairs(rs.rows) do
      local t = C.text(row[i])
      if not at[t] and not seen[t] then
        seen[t] = true
        rest[#rest + 1] = t
      end
    end
    local order = type(e) == "table" and nn(e.order) or "data"
    if order == "asc" or order == "desc" then
      table.sort(rest, function(a, b)
        local na, nb = tonumber(a), tonumber(b)
        local lt = (na and nb) and na < nb or a < b
        if order == "desc" then
          lt = (na and nb) and na > nb or a > b
        end
        return lt
      end)
    end
    for _, t in ipairs(rest) do
      cats[#cats + 1] = t
      at[t] = #cats
    end
    d.categories, d.at = cats, at
    out[#out + 1] = d
  end
  return out
end

---The paths: the rows with the same categories (and color) as one, { cats (a category
---index per dimension), count, color (a series index or a number) }, in show.sort_paths'
---order (forward: by the first dimension's category, then the next's; backward: from the
---last), a color's together with chart { --bundle-colors }.
function M.paths(rs, show, dims, bundle)
  local vi = nn(show.value_column) and C.col(rs, show.value_column, "value_column")
  local ci = nn(show.color_column) and C.col(rs, show.color_column, "color_column")
  local bi = nn(show.color_by_column) and C.col(rs, show.color_by_column, "color_by_column")
  local by, out, colors, color_at = {}, {}, {}, {}
  for _, row in ipairs(rs.rows) do
    local n = vi and C.num(row[vi]) or (not vi and 1) or nil
    if n and n > 0 then
      local cats = {}
      for k, d in ipairs(dims) do
        cats[k] = d.at[C.text(row[d.index])]
      end
      local color
      if ci then
        local t = C.text(row[ci])
        if not color_at[t] then
          colors[#colors + 1] = t
          color_at[t] = #colors
        end
        color = color_at[t]
      elseif bi then
        color = C.num(row[bi])
      end
      local key = table.concat(cats, ",") .. "|" .. tostring(color)
      local p = by[key]
      if not p then
        p = { cats = cats, count = 0, color = color }
        by[key], out[#out + 1] = p, p
      end
      p.count = p.count + n
    end
  end
  local back = nn(show.sort_paths) == "backward"
  table.sort(out, function(a, b)
    if bundle and a.color ~= b.color and type(a.color) == type(b.color) and a.color then
      return a.color < b.color
    end
    for s = 1, #dims do
      local k = back and #dims - s + 1 or s
      if a.cats[k] ~= b.cats[k] then
        return a.cats[k] < b.cats[k]
      end
    end
    return false
  end)
  return out, ci and colors or nil
end

---Each dimension's categories' places across (from the top): { lo, hi, next (where its
---next path's span starts), count }.
local function place(dims, paths, scale, gap)
  local blocks = {}
  for k, d in ipairs(dims) do
    local counts = {}
    for _, p in ipairs(paths) do
      counts[p.cats[k]] = (counts[p.cats[k]] or 0) + p.count
    end
    blocks[k] = {}
    local at = 0
    for c = 1, #d.categories do
      local h = (counts[c] or 0) * scale
      blocks[k][c] = { lo = at, hi = at + h, next = at, count = counts[c] or 0 }
      at = at + h + (h > 0 and gap or 0)
    end
  end
  return blocks
end

---The output: the dimensions' names over their columns, the plot, the legend.
local function assemble(ctx, show, dims, body, body_hl, names, legend, along, canvas, cols)
  -- the dimensions' names over their columns
  local head, hl = "", {}
  local dg = ctx.css:hl("dimension")
  for k, d in ipairs(dims) do
    local text = W.truncate(d.label, math.max(3, math.floor(cols / #dims) - 1))
    local col = math.floor(along(k) / canvas.px_x)
    if k == #dims then
      col = col + 2 - W.width(text)
    end
    head = head .. (" "):rep(math.max(k > 1 and 1 or 0, col - W.width(head))) .. text
    hl[#hl + 1] = { row = 0, col_s = #head - #text, col_e = #head, group = dg }
  end
  local out = { lines = { head }, hl = hl }
  for i, line in ipairs(body) do
    out.lines[i + 1] = line
  end
  for _, h in ipairs(body_hl) do
    out.hl[#out.hl + 1] = { row = h.row + 1, col_s = h.col_s, col_e = h.col_e, group = h.group }
  end
  if legend and names then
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
  return out
end

function M.render(rs, show, ctx)
  local dims = M.dimensions(rs, show)
  if #dims < 2 then
    local msg = "(parallel categories need two y_columns or more)"
    return {
      lines = { msg },
      hl = { { row = 0, col_s = 0, col_e = #msg, group = ctx.css:hl("note") } },
    }
  end
  local chart = ctx.css:get()
  local paths, names = M.paths(rs, show, dims, chart["--bundle-colors"] == true)
  local total = 0
  for _, p in ipairs(paths) do
    total = total + p.count
  end
  if total <= 0 then
    local msg = "(no rows to count)"
    return {
      lines = { msg },
      hl = { { row = 0, col_s = 0, col_e = #msg, group = ctx.css:hl("note") } },
    }
  end
  local legend = names and C.legend_position(ctx, #names) ~= "none"
  local cols = math.max(8, ctx.width)
  local rows = math.max(3, math.min(ctx.plot_height or 12, ctx.height - 1 - (legend and 1 or 0)))
  local canvas = ctx.canvas(cols, rows, { 0, cols }, { 0, rows })
  local put, cell = F.orient(canvas, false)
  local wpx, hpx = canvas:width_px(), canvas:height_px()
  local thick, gap = canvas.px_x * 2, canvas.px_y * 2
  local most = 0
  for _, d in ipairs(dims) do
    most = math.max(most, #d.categories)
  end
  local scale = math.max(1, hpx * 0.9 - gap * (most - 1)) / total
  -- each dimension's categories: their places across, from the top
  local function along(k)
    return math.floor((k - 1) / (#dims - 1) * (wpx - thick) / canvas.px_x + 0.5) * canvas.px_x
  end
  local blocks = place(dims, paths, scale, gap)
  local cscale
  if nn(show.color_by_column) then
    local lo, hi
    for _, p in ipairs(paths) do
      if p.color then
        lo, hi = math.min(lo or p.color, p.color), math.max(hi or p.color, p.color)
      end
    end
    cscale = require("dbdash.render.charts.lib.colorscale").colors(
      show,
      { lo = lo or 0, hi = hi or 0 },
      ctx
    )
  end
  local shape = chart["--shape"] == "linear" and "linear" or "curve"
  for _, p in ipairs(paths) do -- each path's span in each category, the bands between
    local group = (names and C.color(ctx, show, p.color, nil, names[p.color]))
      or (cscale and p.color and ctx.color(cscale.color(p.color)))
      or C.color(ctx, show, 1)
    local h = p.count * scale
    local spans = {}
    for k = 1, #dims do
      local b = blocks[k][p.cats[k]]
      spans[k] = b.next
      b.next = b.next + h
    end
    for k = 1, #dims - 1 do
      F.band(put, along(k) + thick, along(k + 1), spans[k], spans[k + 1], h, group, shape)
    end
  end
  local cg, lg = ctx.css:hl("category"), ctx.css:hl("label")
  for k, d in ipairs(dims) do
    for c, name in ipairs(d.categories) do
      local b = blocks[k][c]
      if b.count > 0 then
        F.node(put, along(k), thick, b.lo, b.hi, cg)
        local row, col = cell(along(k), (b.lo + b.hi) / 2)
        local text = W.truncate(name, math.max(3, math.floor(cols / (#dims + 1))))
        local at = k == #dims and col - W.width(text) - 1 or col + 3
        canvas:text(math.max(0, math.min(rows - 1, row)), math.max(0, at), text, lg)
      end
    end
  end
  local body, body_hl = canvas:render()
  for i, line in ipairs(body) do
    body[i] = line:gsub("⠀+$", "")
  end
  local out = assemble(ctx, show, dims, body, body_hl, names, legend, along, canvas, cols)
  if cscale then
    return require("dbdash.render.charts.lib.colorscale").legend(ctx, out, cscale, 0, show)
  end
  return out
end

return M
