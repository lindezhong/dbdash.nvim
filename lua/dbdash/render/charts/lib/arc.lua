-- Arcs on a pixel canvas, which pie circles and gauges share: chart { --angle } is how far
-- they sweep (360 a full circle from 12 o'clock, clockwise; 180 the upper half and 240 a
-- horseshoe, left to right over the top).
local M = {}

---Where pixel offset (dx, dy) from the center (dy up) falls along a sweep of `angle`
---degrees, from 0 to 1; nil outside it.
---@return number?
function M.fraction(dx, dy, angle)
  local a = math.atan2(dx, dy) -- 0 at the top, increasing clockwise
  if angle >= 360 then
    if a < 0 then
      a = a + 2 * math.pi
    end
    return a / (2 * math.pi)
  end
  local half = math.rad(angle) / 2
  if math.abs(a) > half then
    return nil
  end
  return (a + half) / (2 * half)
end

---How many of the `rows` of a circle a sweep of `angle` degrees covers, from the top: half
---of them for 180, all for 360.
---@return integer
function M.rows(rows, angle)
  local below = math.max(0, -math.cos(math.rad(angle) / 2)) -- of the radius, under the center
  return math.min(rows, math.ceil(rows * (1 + below) / 2))
end

return M
