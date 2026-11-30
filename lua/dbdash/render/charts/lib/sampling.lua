-- Downsampling of a series (ECharts sampling) to about `n` points, for more points than a
-- plot has pixels: points in order, split into n buckets of consecutive points.
--   lttb     Largest-Triangle-Three-Buckets (Steinarsson): the point of each bucket that
--            makes the largest triangle with the one kept before and the next bucket's
--            mean; the first and the last points kept
--   max      each bucket's point of the largest y (min: the smallest)
--   average  each bucket's mean x and y
local M = {}

M.METHODS = { lttb = true, max = true, min = true, average = true }

---The buckets of points[from..to] split n ways: { first, last } indexes.
local function buckets(from, to, n)
  local out, size = {}, (to - from + 1) / n
  for b = 0, n - 1 do
    local a = from + math.floor(b * size)
    local z = math.min(to, from + math.floor((b + 1) * size) - 1)
    if z >= a then
      out[#out + 1] = { a, z }
    end
  end
  return out
end

local function lttb(points, n)
  local out = { points[1] }
  local bs = buckets(2, #points - 1, n - 2)
  local prev = points[1]
  for k, b in ipairs(bs) do
    local nb = bs[k + 1]
    local mx, my, c = 0, 0, 0
    if nb then
      for i = nb[1], nb[2] do
        mx, my, c = mx + points[i].x, my + points[i].y, c + 1
      end
      mx, my = mx / c, my / c
    else
      mx, my = points[#points].x, points[#points].y
    end
    local best, area = nil, -1
    for i = b[1], b[2] do
      local p = points[i]
      local a = math.abs((prev.x - mx) * (p.y - prev.y) - (prev.x - p.x) * (my - prev.y))
      if a > area then
        best, area = p, a
      end
    end
    out[#out + 1] = best
    prev = best
  end
  out[#out + 1] = points[#points]
  return out
end

---`points` ({ x, y, ... }, in x order) sampled by `method` to about `n`; as they are when
---there are not more than n (or no method).
function M.sample(points, n, method)
  n = math.max(3, math.floor(n))
  if not M.METHODS[method] or #points <= n then
    return points
  end
  if method == "lttb" then
    return lttb(points, n)
  end
  local out = {}
  for _, b in ipairs(buckets(1, #points, n)) do
    if method == "average" then
      local x, y, c = 0, 0, 0
      for i = b[1], b[2] do
        x, y, c = x + points[i].x, y + points[i].y, c + 1
      end
      local p = vim.deepcopy(points[b[1]])
      p.x, p.y = x / c, y / c
      p.real, p.value = p.real and p.y, p.value and p.y
      out[#out + 1] = p
    else
      local best = points[b[1]]
      for i = b[1] + 1, b[2] do
        local p = points[i]
        if (method == "max" and p.y > best.y) or (method == "min" and p.y < best.y) then
          best = p
        end
      end
      out[#out + 1] = best
    end
  end
  return out
end

return M
