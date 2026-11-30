-- Arcs on a pixel canvas, which pie circles and gauges share: chart { --angle } is how far
-- they sweep (360 a full circle from 12 o'clock, clockwise; 180 the upper half and 240 a
-- horseshoe, left to right over the top); --start-angle where they start (degrees
-- clockwise from 12 o'clock), --direction which way (clockwise, counterclockwise).
local M = {}

---Where pixel offset (dx, dy) from the center (dy up) falls along a sweep of `angle`
---degrees from `start` (degrees clockwise from 12 o'clock; default 0 for a full circle,
---else centered on the top), clockwise unless `ccw`: from 0 to 1; nil outside it.
---@return number?
function M.fraction(dx, dy, angle, start, ccw)
  local a = math.deg(math.atan2(dx, dy)) -- 0 at the top, increasing clockwise
  start = start or (angle >= 360 and 0 or -angle / 2)
  local rel = (ccw and (start - a) or (a - start)) % 360
  if angle >= 360 then
    return rel / 360
  end
  if rel > angle then
    return nil
  end
  return rel / angle
end

---The sweep's start and direction of a chart's computed style (--start-angle,
-----direction): start (nil: the default), ccw.
---@return number? start, boolean ccw
function M.placement(chart)
  return chart["--start-angle"], chart["--direction"] == "counterclockwise"
end

---How many of the `rows` of a circle a sweep of `angle` degrees covers, from the top: half
---of them for 180, all for 360 (and for a sweep that does not start at its default).
---@return integer
function M.rows(rows, angle, start)
  if start then
    return rows
  end
  local below = math.max(0, -math.cos(math.rad(angle) / 2)) -- of the radius, under the center
  return math.min(rows, math.ceil(rows * (1 + below) / 2))
end

return M
