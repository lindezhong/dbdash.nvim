-- The bullet chart type (ARCHITECTURE.md#extending): a value against its target, over the
-- qualitative ranges it may be in (Stephen Few's bullet graph; Highcharts bullet).
local content = require("dbdash.render.content.chart")

local CLASSES = { "success", "info", "warning", "danger" }

local style = {
  ["chart.bullet bar"] = { color = "DbDashSeries1" },
  ["chart.bullet target"] = { color = "DbDashText" },
  ["chart.bullet range"] = { color = "DbDashMuted" },
  ["chart.bullet label"] = { color = "DbDashLegend" },
  ["chart.bullet value"] = { color = "DbDashStatValue" },
}
for _, c in ipairs(CLASSES) do
  local g = ({
    success = "DiagnosticOk",
    info = "DiagnosticInfo",
    warning = "DiagnosticWarn",
    danger = "DiagnosticError",
  })[c]
  style["chart.bullet bar." .. c .. ", chart.bullet value." .. c] = { color = g }
end

local M = {
  renderers = { "horizontal", "vertical" },
  -- what its thresholds reach: one source per row (its label), the value of the row
  levels = function(rs, show)
    local T = require("dbdash.render.thresholds")
    local out = {}
    for _, it in ipairs(require("dbdash.render.charts.bullet.common").items(rs, show)) do
      local l = T.value_levels(it.value, show).value
      if l then
        out[it.label] = l
      end
    end
    return out
  end,
  -- bullet[name] (one per row) > label, bar (.<threshold class>), target, value; range
  -- (one per show.ranges band: range:nth-child(N))
  parts = content.parts(function(rs, show)
    local classes = require("dbdash.render.charts.lib.common").threshold_classes
    local bullets = {}
    for i, it in ipairs(require("dbdash.render.charts.bullet.common").items(rs, show)) do
      bullets[i] = { name = it.label, classes = classes(it.value, show) }
    end
    return { bullets = bullets }
  end, {
    {
      kind = "bullets",
      tag = "bullet",
      fields = function(b)
        return content.named(b.name)
      end,
      parts = function(node, b)
        for _, tag in ipairs({ "label", "bar", "target", "value" }) do
          require("dbdash.render.content").children(node, tag, { 1 }, function()
            return (tag == "bar" or tag == "value") and { classes = b.classes } or {}
          end)
        end
      end,
      sig = function(b)
        return b.name .. "\2" .. table.concat(b.classes, ".")
      end,
    },
  }),
  style = style,
}

return M
