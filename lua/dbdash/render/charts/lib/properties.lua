-- Custom properties charts share (ARCHITECTURE.md#styles): one definition each, registered
-- by every chart type that reads it (its `properties`).
local syntax = require("dbdash.css.properties").syntax

local M = {}

---legend { --position: right | bottom | top | left }; bar value { --position: end |
---inside }; a tree's label { --position: right | left | top | bottom }; a chord's label {
-----position: outside | inside }.
M.position = {
  inherited = false,
  initial = nil,
  parse = syntax.enum("right", "bottom", "top", "left", "end", "inside", "outside"),
  damage = "relayout",
}

---legend { --display-mode: list | table }: its entries in a line (list), or a table of
---their calcs, a column each (Grafana's legend displayMode).
M["display-mode"] = {
  inherited = false,
  initial = "list",
  parse = syntax.enum("list", "table"),
  damage = "relayout",
}

---legend { --sort: name | <a calc of legend_calcs> }: its entries in that order (Grafana
---sortBy); --sort-desc: true from the largest.
M.sort = { inherited = false, initial = nil, parse = syntax.string, damage = "relayout" }
M["sort-desc"] = { inherited = false, initial = false, parse = syntax.boolean, damage = "relayout" }

---bar { --gap: N }: blank lines (columns) between bars.
M.gap = { inherited = false, initial = nil, parse = syntax.int(0), damage = "relayout" }

---series { --curve }: how a line goes from point to point.
M.curve = {
  inherited = false,
  initial = "linear",
  parse = syntax.enum("linear", "step", "step-before", "step-after", "step-middle"),
  damage = "relayout",
}

---bar { --min-length: N }: a bar of a value but zero at least N cells (ECharts
---barMinHeight).
M["min-length"] = { inherited = false, initial = nil, parse = syntax.int(1), damage = "relayout" }

---bar { --background: <color> }: each bar's track in that color (ECharts showBackground).
M.background = { inherited = false, initial = nil, parse = syntax.color, damage = "repaint" }

---chart { --orientation: horizontal | vertical }: several values side by side or one under
---the other (Grafana's stat orientation).
M.orientation = {
  inherited = false,
  initial = "horizontal",
  parse = syntax.enum("horizontal", "vertical"),
  damage = "relayout",
}

---connector { --connect: between | spanning }: a waterfall's connector between its bars
---or across them (Plotly connector.mode).
M.connect = {
  inherited = false,
  initial = "between",
  parse = syntax.enum("between", "spanning"),
  damage = "repaint",
}

---chart { --color-by: name | self | value }: a flame graph's frames colored by their name,
---or by their own value or their whole along a color scale.
M["color-by"] = {
  inherited = false,
  initial = "name",
  parse = syntax.enum("name", "self", "value"),
  damage = "repaint",
}

---chart { --link-color: source | target }: a flow's band in its source's or its target's
---color (sankey; ECharts lineStyle.color).
M["link-color"] = {
  inherited = false,
  initial = "source",
  parse = syntax.enum("source", "target"),
  damage = "repaint",
}

---series { --lines: true }: a scatter's or bubble chart's points joined in their order
---(Plotly mode: lines+markers).
M.lines = { inherited = false, initial = false, parse = syntax.boolean, damage = "repaint" }

---chart { --grid-shape: polygon | circle }: a radar's rings through the spokes or round
---(ECharts radar shape, Plotly polar.gridshape).
M["grid-shape"] = {
  inherited = false,
  initial = "polygon",
  parse = syntax.enum("polygon", "circle"),
  damage = "repaint",
}

---chart { --rings: N }: how many rings a radar's scale has (ECharts splitNumber).
M.rings = { inherited = false, initial = 2, parse = syntax.int(1), damage = "repaint" }

---chart { --notched: true }: a box narrows at its median's confidence interval (boxplot;
---Plotly notched).
M.notched = { inherited = false, initial = false, parse = syntax.boolean, damage = "repaint" }

---mean { --sd: true }: the mean's standard deviation around it, ‹ and › (boxplot; Plotly
---boxmean: sd).
M.sd = { inherited = false, initial = false, parse = syntax.boolean, damage = "repaint" }

---edge { --arrow: true }: an arrow at each edge's target (graph; ECharts edgeSymbol).
M.arrow = { inherited = false, initial = false, parse = syntax.boolean, damage = "repaint" }

---chart { --tiling }: how a treemap lays its children out (d3's tilings): squarify, binary,
---slice, dice, slice-dice.
M.tiling = {
  inherited = false,
  initial = "squarify",
  parse = syntax.enum("squarify", "binary", "slice", "dice", "slice-dice"),
  damage = "relayout",
}

---chart { --ticks: N }: about how many ticks a gauge has (ECharts splitNumber).
M.ticks = { inherited = false, initial = nil, parse = syntax.int(2), damage = "relayout" }

---chart { --segments: N }: a gauge in N segments, a gap between them (Grafana's
---segments, ECharts splitNumber).
M.segments = { inherited = false, initial = nil, parse = syntax.int(2), damage = "repaint" }

---series { --dash: N }: a dashed line, a pixel every N (Grafana lineStyle: dash).
M.dash = { inherited = false, initial = nil, parse = syntax.int(2), damage = "repaint" }

---series { --fill: true }: fill under the line.
M.fill = { inherited = false, initial = false, parse = syntax.boolean, damage = "relayout" }

---chart { --angle: N }: how far an arc sweeps, 1 to 360 degrees (lib/arc.lua; Plotly
---polar.sector, ECharts endAngle - startAngle); unset, each type's own (pie: 360, gauge:
---180).
M.angle = {
  inherited = false,
  initial = nil,
  parse = function(v)
    local n = tonumber(v)
    if n and n > 0 and n <= 360 then
      return n
    end
    return nil, "expected degrees, more than 0 and up to 360"
  end,
  damage = "relayout",
}

---chart { --pad-angle: N }: degrees left blank between slices (ECharts padAngle).
M["pad-angle"] = { inherited = false, initial = 0, parse = syntax.number, damage = "relayout" }

---chart { --min-angle: N }: the smallest slice's degrees, the others smaller for it
---(ECharts minAngle).
M["min-angle"] = { inherited = false, initial = 0, parse = syntax.number, damage = "relayout" }

---chart { --orient: lr | rl | tb | bt }: which way a chart goes (ECharts orient): a
---tree's root left, right, on top or at the bottom; a pictorial bar's symbols in rows
---(lr) or in columns up (bt, tb).
M.orient = {
  inherited = false,
  initial = nil,
  parse = syntax.enum("lr", "rl", "tb", "bt"),
  damage = "relayout",
}

---chart { --ring: F }: a chord diagram's ring's inner edge, a share of its radius
---(ECharts chord radius).
M.ring = { inherited = false, initial = 0.85, parse = syntax.number, damage = "relayout" }

---series { --pull: F }: a slice moved out from the center by F of the radius (Plotly pull).
M.pull = { inherited = false, initial = 0, parse = syntax.number, damage = "relayout" }

---chart { --start-angle: N }: where an arc's sweep starts, degrees clockwise from 12
---o'clock (ECharts startAngle, Plotly rotation); --direction: clockwise |
---counterclockwise, which way it goes.
M["start-angle"] = { inherited = false, initial = nil, parse = syntax.number, damage = "relayout" }
M.direction = {
  inherited = false,
  initial = "clockwise",
  parse = syntax.enum("clockwise", "counterclockwise"),
  damage = "relayout",
}

---chart { --hole: 0.6 }: a hole in the middle, a share of the radius (a pie's doughnut, a
---sunburst's center).
M.hole = { inherited = false, initial = 0, parse = syntax.number, damage = "relayout" }

---chart { --color-scale: [low, ..., high] }: the colors values go through (heatmap,
---calendar).
M["color-scale"] = {
  inherited = false,
  initial = nil,
  parse = syntax.list_of_strings,
  damage = "repaint",
}

---chart { --color-scheme: name }: a named color scale (lib/colorscale SCHEMES); chart {
-----color-reverse: true }: the scale from high to low.
M["color-scheme"] = {
  inherited = false,
  initial = nil,
  parse = syntax.enum(
    "viridis",
    "magma",
    "plasma",
    "inferno",
    "cividis",
    "turbo",
    "blues",
    "greens",
    "reds",
    "oranges",
    "purples",
    "greys",
    "ylorrd",
    "rdylgn",
    "rdbu",
    "spectral"
  ),
  damage = "repaint",
}
M["color-reverse"] =
  { inherited = false, initial = false, parse = syntax.boolean, damage = "repaint" }

---chart { --color-steps: [{ value, color }, ...] }: a color from each value up (heatmap,
---calendar).
M["color-steps"] = {
  inherited = false,
  initial = nil,
  parse = function(v)
    local nn = require("dbdash.util.null").nn
    if type(v) ~= "table" or #v == 0 then
      return nil, "expected a list of { value, color }"
    end
    for i, st in ipairs(v) do
      if
        type(st) ~= "table"
        or type(nn(st.value)) ~= "number"
        or type(nn(st.color)) ~= "string"
      then
        return nil, ("step %d: expected { value: number, color: string }"):format(i)
      end
    end
    return v
  end,
  damage = "repaint",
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
