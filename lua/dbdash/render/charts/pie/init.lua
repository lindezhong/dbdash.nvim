-- The pie chart type (ARCHITECTURE.md#extending):
-- shares of a whole (a proportional bar by default; circle).
local content = require("dbdash.render.content.chart")
local G = require("dbdash.render.charts.lib.groups")
local P = require("dbdash.render.charts.lib.properties")
local syntax = require("dbdash.css.properties").syntax

local M = {
  -- the columns' roles (columns/init.lua): a slice's label and value (without label: a
  -- slice per column of role value, of the first row); series a stacked rose's
  roles = { label = {}, value = { required = true, multi = true }, series = {} },
  renderers = { "bar", "circle" },
  -- series (a slice; .other), legend > legend-item > label, value, percent
  parts = content.parts(function(rs, show)
    if require("dbdash.render.charts.lib.common").role_name(show, "series") then -- a rose's
      local _, series = require("dbdash.render.charts.pie.rose").data(rs, show)
      return { series = series, other = {}, legend = series }
    end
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
    ["chart.pie ring"] = { display = "none", color = "DbDashGrid" }, -- a stacked rose's scale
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
    -- a stacked rose's scale (Plotly radialaxis.type), ring { display } its circles
    {
      -- chart { --rose: radius | area }: a Nightingale rose (circle; ECharts roseType): the
      -- slices' angles equal, their radii (or areas) following their values
      ["--rose"] = {
        inherited = false,
        initial = "none",
        parse = syntax.enum("none", "radius", "area"),
        damage = "relayout",
      },
      ["--radial-scale"] = {
        inherited = false,
        initial = "linear",
        parse = syntax.enum("linear", "log"),
        damage = "relayout",
      },
    }
  ),
}

return M
