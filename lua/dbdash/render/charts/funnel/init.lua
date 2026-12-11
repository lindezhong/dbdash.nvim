-- The funnel chart type (ARCHITECTURE.md#extending): stages that narrow, a centered bar
-- each, with the share kept (ECharts funnel).
local content = require("dbdash.render.content.chart")
local G = require("dbdash.render.charts.lib.groups")
local P = require("dbdash.render.charts.lib.properties")
local syntax = require("dbdash.css.properties").syntax

local M = {
  -- the columns' roles (columns/init.lua): a stage's label and value
  roles = { label = { required = true }, value = { required = true } },
  renderers = { "horizontal", "vertical", "triangle" },
  -- series[name] (one per stage) > label, value, percent; connector (between stages)
  parts = content.parts(function(rs, show)
    local names = {}
    for i, st in ipairs(require("dbdash.render.charts.funnel.common").stages(rs, show)) do
      names[i] = st.label
    end
    return { series = names, connector = { true } }
  end, {
    G.series({ "label", "value", "percent" }),
    {
      kind = "connector",
      tag = "connector",
      fields = function()
        return {}
      end,
      sig = function()
        return "connector"
      end,
    },
  }),
  style = {
    ["chart.funnel label"] = { color = "DbDashLegend" },
    ["chart.funnel value"] = { color = "DbDashText" },
    ["chart.funnel percent"] = { color = "DbDashMuted" },
    ["chart.funnel connector"] = { display = "none", color = "DbDashMuted" },
  },
  properties = vim.tbl_extend("error", P.pick({ "gap" }), {
    -- chart { --min-size, --max-size }: the shares of the room show.min and max take
    -- (ECharts minSize, maxSize)
    ["--min-size"] = { inherited = false, initial = 0, parse = syntax.number, damage = "relayout" },
    -- triangle: the bottom's width, a share of the top's; the height against the width;
    -- the stages' texts inside them or none (Plotly funnelarea baseratio, aspectratio,
    -- textposition)
    ["--base-ratio"] = {
      inherited = false,
      initial = 0.3,
      parse = syntax.number,
      damage = "relayout",
    },
    ["--aspect"] = { inherited = false, initial = 1, parse = syntax.number, damage = "relayout" },
    ["--text-position"] = {
      inherited = false,
      initial = "inside",
      parse = syntax.enum("inside", "none"),
      damage = "relayout",
    },
    ["--max-size"] = { inherited = false, initial = 1, parse = syntax.number, damage = "relayout" },
    -- chart { --align }: where the stages' bars are (ECharts funnelAlign): center (the
    -- default), left or right (horizontal), top or bottom (vertical)
    ["--align"] = {
      inherited = false,
      initial = "center",
      parse = syntax.enum("center", "left", "right", "top", "bottom"),
      damage = "relayout",
    },
  }),
}

return M
