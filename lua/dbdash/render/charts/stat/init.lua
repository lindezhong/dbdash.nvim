-- The stat chart type (ARCHITECTURE.md#extending):
-- big values, their change and a sparkline (a Grafana stat).
local content = require("dbdash.render.content.chart")
local nn = require("dbdash.util.null").nn

local M = {
  renderers = { "big" },
  -- stat (one per value) > value (.<threshold class>), unit, label, delta, sparkline
  parts = content.parts(function(rs, show)
    local big = require("dbdash.render.charts.stat.big")
    local common = require("dbdash.render.charts.stat.common")
    local threshold_classes = require("dbdash.render.charts.lib.common").threshold_classes
    local stats = {}
    for i, sub in ipairs(big.values(show)) do
      local v = common.value(rs, sub)
      stats[i] = {
        name = tostring(nn(sub.value_column) or ""),
        classes = v ~= nil and threshold_classes(v, sub) or {},
      }
    end
    return { stats = stats }
  end, {
    {
      kind = "stats",
      tag = "stat",
      fields = function(st)
        return content.named(st.name)
      end,
      parts = function(node, st, i)
        local tags = i == 1 and { "value", "unit", "label", "delta", "sparkline" }
          or { "value", "unit", "label" }
        for _, tag in ipairs(tags) do
          -- the value carries its threshold class
          require("dbdash.render.content").children(node, tag, { 1 }, function()
            return tag == "value" and { classes = st.classes } or {}
          end)
        end
      end,
      -- the class is part of the signature: a value crossing a threshold updates its element
      sig = function(st)
        return st.name .. "\2" .. table.concat(st.classes, ".")
      end,
    },
  }),
  style = {
    ["chart.stat value"] = { color = "DbDashStatValue", ["font-size"] = "big" },
    ["chart.stat label"] = { color = "DbDashMuted" },
    ["chart.stat value.success"] = { color = "DiagnosticOk" },
    ["chart.stat value.info"] = { color = "DiagnosticInfo" },
    ["chart.stat value.warning"] = { color = "DiagnosticWarn" },
    ["chart.stat value.danger"] = { color = "DiagnosticError" },
    ["unit"] = { color = "DbDashMuted" },
    ["delta.up"] = { color = "DbDashStatUp" },
    ["delta.down"] = { color = "DbDashStatDown" },
    ["delta.same"] = { color = "DbDashMuted" },
    ["sparkline"] = { color = "DbDashSeries1" },
  },
  -- its own groups: the value, and its change since the previous refresh
  highlights = {
    DbDashStatValue = { link = "Number" },
    DbDashStatUp = { link = "DiagnosticOk" },
    DbDashStatDown = { link = "DiagnosticError" },
  },
}

return M
