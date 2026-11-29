-- A timeline's data: per thing (series_column), its states (value_column) from the time of
-- each row (x_column) to the next row of the same thing.
local C = require("dbdash.render.charts.lib.common")
local X = require("dbdash.render.charts.lib.timeaxis")
local nn = require("dbdash.util.null").nn

local M = {}

---The state of a cell: its threshold class when show.thresholds gives it one (numbers),
---else its text.
local function state_of(v, show)
  local n = C.num(v)
  if n and nn(show.thresholds) then
    local cls = C.threshold_classes(n, show)[1]
    if cls then
      return cls
    end
  end
  return C.text(v)
end

---The things in order of appearance, each { label, spans = { { from, to, state } } }, the
---states in order of appearance, and the time range (nil without rows).
---@return { label: string, spans: { from: number, to: number, state: string }[] }[] things
---@return string[] states
---@return number? lo
---@return number? hi
function M.rows(rs, show)
  local xi = C.col(rs, nn(show.x_column), "x_column")
  local si = C.col(rs, nn(show.series_column), "series_column")
  local vi = C.col(rs, nn(show.value_column), "value_column")
  local things, by_name, states, seen = {}, {}, {}, {}
  local lo, hi
  for _, row in ipairs(rs.rows) do
    local t = X.parse(row[xi], show)
    if t then
      local name = C.text(row[si])
      local th = by_name[name]
      if not th then
        th = { label = name, points = {} }
        by_name[name] = th
        things[#things + 1] = th
      end
      local st = state_of(row[vi], show)
      th.points[#th.points + 1] = { t = t, state = st }
      if not seen[st] then
        seen[st] = true
        states[#states + 1] = st
      end
      lo, hi = math.min(lo or t, t), math.max(hi or t, t)
    end
  end
  for _, th in ipairs(things) do
    table.sort(th.points, function(a, b)
      return a.t < b.t
    end)
    th.spans = {}
    local merge = nn(show.merge) ~= false
    for i, p in ipairs(th.points) do
      local nxt = th.points[i + 1]
      local last = th.spans[#th.spans]
      if merge and last and last.state == p.state then
        last.to = nxt and nxt.t or hi -- the same state again: one span (Grafana's merge)
      else
        th.spans[#th.spans + 1] = { from = p.t, to = nxt and nxt.t or hi, state = p.state }
      end
    end
  end
  return things, states, lo, hi
end

return M
