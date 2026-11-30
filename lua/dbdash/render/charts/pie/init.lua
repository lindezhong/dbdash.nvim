-- The pie chart type (ARCHITECTURE.md#extending):
-- shares of a whole (a proportional bar by default; circle).
local content = require("dbdash.render.content.chart")
local G = require("dbdash.render.charts.lib.groups")
local P = require("dbdash.render.charts.lib.properties")
local syntax = require("dbdash.css.properties").syntax

local M = {
  renderers = { "bar", "circle" },
  -- series (a slice; .other), legend > legend-item > label, value, percent
  parts = content.parts(function(rs, show)
    local items = require("dbdash.render.charts.pie.common").items(rs, show, nil)
    local names, other = {}, {}
    for i, it in ipairs(items) do
      names[i] = it.label
      other[i] = it.other or false
    end
    return { series = names, other = other, legend = names }
  end, { G.series({}), G.legend({ "label", "value", "percent" }) }),
  style = {
    ["legend-item label"] = { color = "DbDashLegend" }, -- a pie legend's labels
    ["percent"] = { color = "DbDashMuted" },
    ["series.other"] = { color = "DbDashMuted" },
  },
  properties = vim.tbl_extend(
    "error",
    -- chart { --pad-angle, --min-angle }, series { --pull } (circle)
    P.pick({
      "position",
      "angle",
      "hole",
      "start-angle",
      "direction",
      "pad-angle",
      "min-angle",
      "pull",
    }),
    {
      -- chart { --rose: radius | area }: a Nightingale rose (circle; ECharts roseType): the
      -- slices' angles equal, their radii (or areas) following their values
      ["--rose"] = {
        inherited = false,
        initial = "none",
        parse = syntax.enum("none", "radius", "area"),
        damage = "relayout",
      },
    }
  ),
}

return M
