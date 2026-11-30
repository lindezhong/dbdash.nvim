-- What a violin chart's renderers share: the values of each category, their kernel
-- density (Gaussian; the bandwidth by Silverman's rule of thumb, else show.bandwidth), and
-- drawing a violin on a canvas.
local B = require("dbdash.render.charts.boxplot.boxdraw")
local C = require("dbdash.render.charts.lib.common")
local nn = require("dbdash.util.null").nn

local M = {}

---The categories, their statistics, the range of all values and each one's sorted values
---(boxplot's groups); nil without values.
function M.data(rs, show)
  return B.groups(rs, show)
end

---The bandwidth of `values` (sorted): show.bandwidth, else Silverman's rule of thumb
---0.9 min(sd, IQR / 1.34) n^(-1/5); never 0.
function M.bandwidth(values, show, st)
  local given = tonumber(nn(show.bandwidth))
  if given and given > 0 then
    return given
  end
  local n, mean = #values, st.mean
  local var = 0
  for _, v in ipairs(values) do
    var = var + (v - mean) ^ 2
  end
  local sd = n > 1 and math.sqrt(var / (n - 1)) or 0
  local spread = math.min(sd, (st.q3 - st.q1) / 1.34)
  if spread <= 0 then
    spread = sd > 0 and sd or math.max(math.abs(mean) * 0.1, 1)
  end
  return 0.9 * spread * n ^ (-1 / 5)
end

---The density of `values` at y (a Gaussian kernel of bandwidth h).
function M.density(values, h, y)
  local sum = 0
  for _, v in ipairs(values) do
    local z = (y - v) / h
    sum = sum + math.exp(-0.5 * z * z)
  end
  return sum / (#values * h * math.sqrt(2 * math.pi))
end

---Each category's density at `steps` + 1 points from lo to hi, and the largest of all.
---@return number[][] densities, number top
function M.densities(values, stats, show, lo, hi, steps)
  local out, top = {}, 0
  for i, vs in ipairs(values) do
    local h = M.bandwidth(vs, show, stats[i])
    out[i] = {}
    for k = 0, steps do
      local d = M.density(vs, h, lo + (hi - lo) * k / steps)
      out[i][k] = d
      top = math.max(top, d)
    end
  end
  return out, top
end

---The two values of split_column (its first two, in order of appearance) and each
---category's values of each (sorted); nil without split_column (Plotly's split violins).
---@return string[]? names, { [1]: number[], [2]: number[] }[]? values
function M.split(rs, show, order)
  if not nn(show.split_column) then
    return nil
  end
  local si = C.col(rs, show.split_column, "split_column")
  local vi = C.col(rs, nn(show.value_column), "value_column")
  local ci = nn(show.category_column) and C.col(rs, show.category_column, "category_column")
  local names, index, by = {}, {}, {}
  for k, cat in ipairs(order) do
    by[cat] = k
  end
  local out = {}
  for k = 1, #order do
    out[k] = { {}, {} }
  end
  for _, row in ipairs(rs.rows) do
    local v, s = C.num(row[vi]), C.text(row[si])
    if v and not index[s] and #names < 2 then
      names[#names + 1] = s
      index[s] = #names
    end
    local k = by[ci and C.text(row[ci]) or tostring(nn(show.value_column))]
    if v and k and index[s] then
      table.insert(out[k][index[s]], v)
    end
  end
  for _, pair in ipairs(out) do
    table.sort(pair[1])
    table.sort(pair[2])
  end
  return names, out
end

---The halves of a violin drawn: { dens (a density list), dir (-1: the left or lower half,
---1: the other), group }: both of its density (show.side: positive, negative only one),
---or, split, the split's first values on the left, its second's on the right.
function M.halves(show, i, dens, split_dens, body, split_groups)
  if split_dens then
    return {
      { dens = split_dens[i][1], dir = -1, group = split_groups[1] },
      { dens = split_dens[i][2], dir = 1, group = split_groups[2] },
    }
  end
  local side = nn(show.side) or "both"
  local out = {}
  if side ~= "positive" then
    out[#out + 1] = { dens = dens[i], dir = -1, group = body }
  end
  if side ~= "negative" then
    out[#out + 1] = { dens = dens[i], dir = 1, group = body }
  end
  return out
end

---The offset of the k-th of a violin's points across it (points { display: block }): a
---fixed jitter within `half`.
function M.jitter(k, half)
  return ((k * 37) % 19 / 18 - 0.5) * half
end

---The groups of the i-th violin's parts: its body (the series' color), its median and its
---box (false when hidden).
function M.groups(ctx, show, i, name)
  local body = C.color(ctx, show, i, nil, name)
  local _, median = C.item_part(ctx, "series", i, "median", ctx.css:hl("median"))
  local shown, box = C.item_part(ctx, "series", i, "box", ctx.css:hl("box"))
  return body, median, shown and box or false
end

return M
