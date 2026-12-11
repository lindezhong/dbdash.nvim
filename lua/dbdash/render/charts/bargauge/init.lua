-- The bar gauge chart type (ARCHITECTURE.md#extending): a bar per row between min and
-- max, colored by the thresholds its value reaches (a Grafana bar gauge).
local content = require("dbdash.render.content.chart")
local syntax = require("dbdash.css.properties").syntax

local M = {
  -- the columns' roles (columns/init.lua): a bar's label and value
  roles = { label = { required = true }, value = { required = true } },
  renderers = { "horizontal", "vertical" },
  -- what its thresholds reach: one source per row (its label), the value of the row
  levels = function(rs, show)
    local T = require("dbdash.render.thresholds")
    local out = {}
    for _, it in ipairs(require("dbdash.render.charts.bargauge.common").items(rs, show)) do
      local l = T.value_levels(it.value, show).value
      if l then
        out[it.label] = l
      end
    end
    return out
  end,
  -- gauge[name] (one per row) > label, bar (.<threshold class>), track, value
  -- (.<threshold class>); threshold (.<class>): the colors of gradient and lcd modes
  parts = content.parts(function(rs, show)
    local items = require("dbdash.render.charts.bargauge.common").items(rs, show)
    local classes = require("dbdash.render.charts.lib.common").value_classes
    local gauges = {}
    for i, it in ipairs(items) do
      gauges[i] = { name = it.label, classes = classes(it.value, show) }
    end
    return { gauges = gauges }
  end, {
    {
      kind = "gauges",
      tag = "gauge",
      fields = function(g)
        return content.named(g.name)
      end,
      parts = function(node, g)
        for _, tag in ipairs({ "label", "bar", "track", "value" }) do
          require("dbdash.render.content").children(node, tag, { 1 }, function()
            return (tag == "bar" or tag == "value") and { classes = g.classes } or {}
          end)
        end
      end,
      sig = function(g)
        return g.name .. "\2" .. table.concat(g.classes, ".")
      end,
    },
  }),
  style = {
    ["chart.bargauge bar"] = { color = "DbDashSeries1" },
    ["chart.bargauge track"] = { color = "DbDashMuted", content = "░" },
    ["chart.bargauge label"] = { color = "DbDashLegend" },
    ["chart.bargauge value"] = { color = "DbDashStatValue" },
    ["chart.bargauge threshold"] = { color = "DbDashSeries1" },
    ["chart.bargauge bar.success, chart.bargauge value.success, chart.bargauge threshold.success"] = {
      color = "DiagnosticOk",
    },
    ["chart.bargauge bar.info, chart.bargauge value.info, chart.bargauge threshold.info"] = {
      color = "DiagnosticInfo",
    },
    ["chart.bargauge bar.warning, chart.bargauge value.warning, chart.bargauge threshold.warning"] = {
      color = "DiagnosticWarn",
    },
    ["chart.bargauge bar.danger, chart.bargauge value.danger, chart.bargauge threshold.danger"] = {
      color = "DiagnosticError",
    },
  },
  properties = {
    -- chart { --mode: basic | gradient | lcd } (Grafana displayMode): the bar in its
    -- threshold's color, in the color of each step it passes, or as cells
    ["--mode"] = {
      inherited = false,
      initial = "basic",
      parse = syntax.enum("basic", "gradient", "lcd"),
      damage = "relayout",
    },
    -- chart { --name-placement: left | top | hidden } (Grafana namePlacement): a gauge's
    -- name before its bar, on a line over it, or none
    ["--name-placement"] = {
      inherited = false,
      initial = "left",
      parse = syntax.enum("left", "top", "hidden"),
      damage = "relayout",
    },
    -- chart { --value-mode: color | text | hidden } (Grafana valueMode): the value in its
    -- threshold's color, in the value's own, or none
    ["--value-mode"] = {
      inherited = false,
      initial = "color",
      parse = syntax.enum("color", "text", "hidden"),
      damage = "relayout",
    },
  },
}

return M
