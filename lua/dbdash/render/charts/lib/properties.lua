-- Custom properties charts share (ARCHITECTURE.md#styles): one definition each, registered
-- by every chart type that reads it (its `properties`).
local syntax = require("dbdash.css.properties").syntax

local M = {}

---legend { --position: right | bottom }; bar value { --position: end | inside }.
M.position = {
  inherited = false,
  initial = nil,
  parse = syntax.enum("right", "bottom", "end", "inside"),
  damage = "relayout",
}

---bar { --gap: N }: blank lines (columns) between bars.
M.gap = { inherited = false, initial = nil, parse = syntax.int(0), damage = "relayout" }

---series { --curve }: how a line goes from point to point.
M.curve = {
  inherited = false,
  initial = "linear",
  parse = syntax.enum("linear", "step", "step-before", "step-after", "step-middle"),
  damage = "relayout",
}

---series { --fill: true }: fill under the line.
M.fill = { inherited = false, initial = false, parse = syntax.boolean, damage = "relayout" }

---chart { --angle: 180 | 240 | 360 }: how far an arc sweeps (lib/arc.lua); unset, each
---type's own (pie: 360, gauge: 180).
M.angle = {
  inherited = false,
  initial = nil,
  parse = function(v)
    if v == 180 or v == 240 or v == 360 then
      return v
    end
    return nil, "expected 180, 240 or 360"
  end,
  damage = "relayout",
}

---The properties of `names` (keys of M), as a chart type's `properties`.
---@param names string[]
---@return table<string, dbdash.css.Property>
function M.pick(names)
  local out = {}
  for _, n in ipairs(names) do
    out["--" .. n] = assert(M[n], n)
  end
  return out
end

return M
