-- Nodes and the bands between them, which sankey and parcats charts share: drawn along a
-- flow (left to right, or top down) and across it, in pixels, through `put(a, x, group)`
-- (a pixel `a` along and `x` across). A band is as wide as its value, from one node's side
-- to the next one's, every other pixel (a checker, lighter than the nodes); its shape a
-- smoothstep curve (curve) or straight (linear; Plotly parcats line.shape).
local M = {}

---Smoothstep from a to b at t (0..1): a band's curve.
function M.ease(a, b, t)
  local s = t * t * (3 - 2 * t)
  return a + (b - a) * s
end

---Where a band `shape` (curve, linear) is across at t (0..1) from x0 to x1.
function M.across(shape, x0, x1, t)
  if shape == "linear" then
    return x0 + (x1 - x0) * t
  end
  return M.ease(x0, x1, t)
end

---A band from a0 to a1 along the flow, `h` wide, from x0 to x1 across (its near edge).
function M.band(put, a0, a1, x0, x1, h, group, shape)
  for a = a0, a1 - 1 do
    local lo = M.across(shape, x0, x1, a1 > a0 and (a - a0) / (a1 - a0) or 0)
    for x = math.floor(lo + 0.5), math.floor(lo + h - 0.5) do
      if (a + x) % 2 == 0 then
        put(a, x, group)
      end
    end
  end
end

---A node: from `a` along, `thick` long, from lo to hi across, solid.
function M.node(put, a, thick, lo, hi, group)
  for p = a, a + thick - 1 do
    for x = math.floor(lo + 0.5), math.floor(hi - 0.5) do
      put(p, x, group)
    end
  end
end

---The canvas' pixel and cell of a place along and across: left to right (across from the
---top), else (vertical) top down (across from the left).
---@return fun(a: number, x: number, group: string?) put
---@return fun(a: number, x: number): integer, integer cell
function M.orient(canvas, vertical)
  local hpx = canvas:height_px()
  if vertical then
    return function(a, x, g)
      canvas:pixel(x, hpx - 1 - a, g)
    end, function(a, x)
      return math.floor(a / canvas.px_y), math.floor(x / canvas.px_x)
    end
  end
  return function(a, x, g)
    canvas:pixel(a, hpx - 1 - x, g)
  end, function(a, x)
    return math.floor(x / canvas.px_y), math.floor(a / canvas.px_x)
  end
end

return M
