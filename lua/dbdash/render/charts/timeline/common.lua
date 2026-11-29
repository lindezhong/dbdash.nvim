-- A timeline's data: per thing (series_column), its states (value_column) from the time of
-- each row (x_column) to the next row of the same thing (lib/states.lua groups the rows).
local S = require("dbdash.render.charts.lib.states")
local nn = require("dbdash.util.null").nn

local M = {}

---The things in order of appearance, each { label, spans = { { from, to, state } } }, the
---states in order of appearance, and the time range (nil without rows). The same state in
---consecutive rows is one span (show.merge: false keeps each row's).
---@return { label: string, spans: { from: number, to: number, state: string }[] }[] things
---@return string[] states
---@return number? lo
---@return number? hi
function M.rows(rs, show)
  local things, states, lo, hi = S.things(rs, show)
  local merge = nn(show.merge) ~= false
  for _, th in ipairs(things) do
    th.spans = {}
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
