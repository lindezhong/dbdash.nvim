-- The gauge chart type (ARCHITECTURE.md#extending): one value between min and max, on an
-- arc (the default) or a bar, colored by the thresholds it reaches (a Grafana gauge).
local content = require("dbdash.render.content.chart")
local P = require("dbdash.render.charts.lib.properties")

local M = {
  -- the columns' roles (columns/init.lua): value, a gauge each (none: the first numeric
  -- column); a value column's own neutral (its min and max: any column's)
  roles = { value = { multi = true } },
  column_props = { neutral = "number" },
  renderers = { "arc", "bar" },
  -- what its thresholds reach: the (first) value, by its column's thresholds or the show's
  levels = function(rs, show)
    local stat = require("dbdash.render.charts.stat.common")
    local sub = stat.values(rs, show)[1]
    return require("dbdash.render.thresholds").value_levels(stat.value(rs, sub), sub)
  end,
  -- gauge (one per value: its columns of role value) > track, bar (.<threshold class>), value
  -- (.<threshold class>), unit, label, scale (min and max), threshold (the steps' band,
  -- hidden by default), pointer, sparkline (hidden by default)
  parts = content.parts(function(rs, show)
    local common = require("dbdash.render.charts.gauge.common")
    local gauges = {}
    for i, sub in ipairs(require("dbdash.render.charts.stat.common").values(rs, show)) do
      local v = common.value(rs, sub)
      local classes = type(v) == "number"
          and require("dbdash.render.charts.lib.common").value_classes(v, sub)
        or {}
      gauges[i] = { classes = classes }
    end
    return { gauges = gauges }
  end, {
    {
      kind = "gauges",
      tag = "gauge",
      fields = function()
        return {}
      end,
      parts = function(node, g)
        local tags = {
          "track",
          "bar",
          "value",
          "unit",
          "label",
          "scale",
          "threshold",
          "pointer",
          "sparkline",
          "tick",
          "tick-label",
          "threshold-label",
        }
        for _, tag in ipairs(tags) do
          require("dbdash.render.content").children(node, tag, { 1 }, function()
            return (tag == "bar" or tag == "value") and { classes = g.classes } or {}
          end)
        end
      end,
      -- the class is part of the signature: a value crossing a threshold updates its element
      sig = function(g)
        return table.concat(g.classes, ".")
      end,
    },
  }),
  style = {
    ["chart.gauge bar"] = { color = "DbDashSeries1" },
    ["chart.gauge track"] = { color = "DbDashMuted", content = "░" },
    ["chart.gauge value"] = { color = "DbDashStatValue" },
    ["chart.gauge unit"] = { color = "DbDashMuted" },
    ["chart.gauge label"] = { color = "DbDashMuted" },
    ["chart.gauge scale"] = { color = "DbDashAxis" },
    ["chart.gauge threshold"] = { display = "none", color = "DiagnosticOk" },
    ["chart.gauge pointer"] = { display = "none", color = "DbDashText" },
    ["chart.gauge sparkline"] = { display = "none", color = "DbDashSeries1" },
    ["chart.gauge tick"] = { display = "none", color = "DbDashAxis" },
    ["chart.gauge tick-label"] = { display = "none", color = "DbDashAxis" },
    ["chart.gauge threshold-label"] = { display = "none", color = "DbDashMuted" },
    ["chart.gauge threshold-label.success"] = { color = "DiagnosticOk" },
    ["chart.gauge threshold-label.info"] = { color = "DiagnosticInfo" },
    ["chart.gauge threshold-label.warning"] = { color = "DiagnosticWarn" },
    ["chart.gauge threshold-label.danger"] = { color = "DiagnosticError" },
    ["chart.gauge bar.success, chart.gauge value.success, chart.gauge threshold.success"] = {
      color = "DiagnosticOk",
    },
    ["chart.gauge bar.info, chart.gauge value.info, chart.gauge threshold.info"] = {
      color = "DiagnosticInfo",
    },
    ["chart.gauge bar.warning, chart.gauge value.warning, chart.gauge threshold.warning"] = {
      color = "DiagnosticWarn",
    },
    ["chart.gauge bar.danger, chart.gauge value.danger, chart.gauge threshold.danger"] = {
      color = "DiagnosticError",
    },
  },
  -- chart { --angle: 180 (default) | 240 | 360 }: how far the arc sweeps
  properties = P.pick({ "angle", "segments", "ticks" }),
}

return M
