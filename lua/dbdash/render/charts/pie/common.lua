-- Data and legend shared by the pie styles.
local N = require("dbdash.render.charts.lib.numbers")
local C = require("dbdash.render.charts.lib.common")
local nn = require("dbdash.util.null").nn
local W = require("dbdash.util.width")

local M = {}

---Positive slices from label_column / value_column (else the first row's value_columns:
---wide data), with colors.
---@return { label: string, value: number, group: string, other: boolean? }[] items, number sum
function M.items(rs, show, ctx)
  local items, sum = {}, 0
  local wide = nn(show.value_columns)
  if wide and not nn(show.value_column) then -- wide data: a slice per column of the first row
    local row = rs.rows[1] or {}
    for _, e in ipairs(wide) do
      local col = type(e) == "table" and nn(e.column) or e
      local v = C.num(row[C.col(rs, col, "value_columns")])
      if v and v > 0 then
        items[#items + 1] =
          { label = type(e) == "table" and nn(e.label) or tostring(col), value = v }
        sum = sum + v
      end
    end
  else
    local li = C.col(rs, nn(show.label_column), "label_column")
    local vi = C.col(rs, nn(show.value_column), "value_column")
    local by = {} -- series_column: a category's rows add up (its series a stacked rose's)
    for _, row in ipairs(rs.rows) do
      local v = C.num(row[vi])
      if v and v > 0 then
        local label = C.text(row[li])
        if nn(show.series_column) and by[label] then
          by[label].value = by[label].value + v
        else
          items[#items + 1] = { label = label, value = v }
          by[label] = items[#items]
        end
        sum = sum + v
      end
    end
  end
  -- show.sort (asc / desc by value) and show.top: the first N, the rest as one slice
  -- (show.other_label, default "Other"; styled as series.other), as ECharts examples do.
  local order = nn(show.sort)
  if order == "asc" or order == "desc" then
    table.sort(items, function(a, b)
      if order == "asc" then
        return a.value < b.value
      end
      return a.value > b.value
    end)
  end
  local top = tonumber(nn(show.top))
  if top and #items > top then
    local rest = 0
    for i = top + 1, #items do
      rest = rest + items[i].value
    end
    items = { unpack(items, 1, top) }
    items[#items + 1] = { label = nn(show.other_label) or "Other", value = rest, other = true }
  end
  for i, it in ipairs(items) do
    -- the slice's series element (series.other for the rest)
    it.group = C.color(ctx, show, i, nil, it.label)
  end
  return items, sum
end

---A slice's datum (its regions': the slice's cells, its legend line): label, value,
---percent.
---@return dbdash.render.Datum
function M.datum(it, sum, show)
  local pct = sum > 0 and it.value / sum * 100 or 0
  return {
    label = it.label,
    value = it.value,
    percent = pct,
    title = ("%s: %s (%.1f%%)"):format(it.label, N.text(it.value, N.spec(show)), pct),
  }
end

---The regions of slices on lines: each run of cells of one slice (`cells[row][col]`: its
---number) a region of its series element, its datum.
---@return dbdash.render.Hit[]
function M.slice_hits(ctx, items, sum, show, cells, x0, y0)
  local find = require("dbdash.render.content.find")
  local hits = {}
  for row, cols in pairs(cells) do
    local last = 0
    for c in pairs(cols) do
      last = math.max(last, c)
    end
    local c = 0
    while c <= last do
      local i = cols[c]
      if i then
        local s = c
        while cols[c + 1] == i do
          c = c + 1
        end
        local node = find.item(ctx.css.node, "series", i)
        if node then
          hits[#hits + 1] = {
            row_s = y0 + row,
            row_e = y0 + row,
            x = x0 + s,
            width = c - s + 1,
            node = node,
            datum = M.datum(items[i], sum, show),
          }
        end
      end
      c = c + 1
    end
  end
  return hits
end

---Where the legend goes: "right" (beside the circle, the default), "bottom" or "none".
function M.legend_position(ctx)
  return C.legend_position(ctx, 2)
end

---Legend lines "■ label  value  pct%"; label, value and percent { display: none } leave
---a column out. Spans are byte ranges within each line; each line's node its legend-item,
---its datum the slice's.
---@param max_label integer? label width cap (default 30)
---@return { text: string, spans: table[], node: table?, datum: table }[]
function M.legend(items, sum, show, max_label, ctx)
  local lw, vw = 0, 0
  for _, it in ipairs(items) do
    lw = math.max(lw, W.width(it.label))
    vw = math.max(vw, #N.text(it.value, N.spec(show)))
  end
  lw = math.min(lw, max_label or 30)
  local out = {}
  for i, it in ipairs(items) do
    -- the legend item's own label, value and percent elements
    local show_labels, g_label = C.item_part(ctx, "legend", i, "label", ctx.css:hl("legend"))
    local show_values, g_value = C.item_part(ctx, "legend", i, "value", ctx.css:hl("value"))
    local show_pct, g_pct = C.item_part(ctx, "legend", i, "percent", ctx.css:hl("percent"))
    local b, sp, p = {}, {}, 0
    local function put(s, g)
      if g then
        sp[#sp + 1] = { p, p + #s, g }
      end
      b[#b + 1] = s
      p = p + #s
    end
    put("■", it.group)
    if show_labels then
      put(" " .. W.pad(it.label, lw), g_label)
    end
    if show_values then
      put("  " .. W.pad(N.text(it.value, N.spec(show)), vw, "right"), g_value)
    end
    if show_pct then
      put(("  %5.1f%%"):format(it.value / sum * 100), g_pct)
    end
    out[#out + 1] = {
      text = table.concat(b),
      spans = sp,
      node = require("dbdash.render.content.find").item(ctx.css.node, "legend", i),
      datum = M.datum(it, sum, show),
    }
  end
  return out
end

return M
