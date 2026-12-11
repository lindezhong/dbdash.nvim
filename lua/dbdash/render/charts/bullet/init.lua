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
  -- the change from the value column's delta_reference, as a stat's
  ["chart.bullet delta.up"] = { color = "DiagnosticOk" },
  ["chart.bullet delta.down"] = { color = "DiagnosticError" },
  ["chart.bullet delta.same"] = { color = "DbDashMuted" },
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
  -- the columns' roles (columns/init.lua): a row's label, value and target; the value
  -- column's delta_reference and delta_colors
  roles = { label = { required = true }, value = { required = true }, target = {} },
  column_props = require("dbdash.render.charts.stat.common").COLUMN_PROPS,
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
  -- bullet[name] (one per row) > label, bar (.<threshold class>), target, value, delta
  -- (.up, .down, .same); range (one per show.ranges band: range:nth-child(N))
  parts = content.parts(function(rs, show)
    local classes = require("dbdash.render.charts.lib.common").value_classes
    local B = require("dbdash.render.charts.bullet.common")
    local bullets = {}
    for i, it in ipairs(B.items(rs, show)) do
      local d = B.delta(it, show)
      bullets[i] = { name = it.label, classes = classes(it.value, show), delta = d and d.class }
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
        for _, tag in ipairs({ "label", "bar", "target", "value", "delta" }) do
          require("dbdash.render.content").children(node, tag, { 1 }, function()
            if tag == "delta" then
              return { classes = b.delta and { b.delta } or nil }
            end
            return (tag == "bar" or tag == "value") and { classes = b.classes } or {}
          end)
        end
      end,
      sig = function(b)
        return b.name .. "\2" .. table.concat(b.classes, ".") .. "\2" .. tostring(b.delta)
      end,
    },
  }),
  style = style,
}

return M
