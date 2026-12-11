-- The stat chart type (ARCHITECTURE.md#extending):
-- big values, their change and a sparkline (a Grafana stat).
local content = require("dbdash.render.content.chart")

local M = {
  -- the columns' roles (columns/init.lua): value, a stat each (none: the first numeric
  -- column); a value column's delta_reference and delta_colors
  roles = { value = { multi = true } },
  column_props = require("dbdash.render.charts.stat.common").COLUMN_PROPS,
  renderers = { "big" },
  -- what its thresholds reach: the (first) value, by its column's thresholds or the show's
  levels = function(rs, show)
    local common = require("dbdash.render.charts.stat.common")
    local sub = common.values(rs, show)[1]
    return require("dbdash.render.thresholds").value_levels(common.value(rs, sub), sub)
  end,
  -- its values over the refreshes: the change and the sparkline (ctx.history)
  track = function(rs, show)
    local common = require("dbdash.render.charts.stat.common")
    local length = tonumber(require("dbdash.util.null").nn(show.sparkline_length))
    return common.track(rs, show), math.max(common.HISTORY, length or 0)
  end,
  -- stat (one per value) > value (.<threshold class>), unit, label, delta, sparkline
  parts = content.parts(function(rs, show)
    local common = require("dbdash.render.charts.stat.common")
    local value_classes = require("dbdash.render.charts.lib.common").value_classes
    local stats = {}
    for i, sub in ipairs(common.values(rs, show)) do
      local v = common.value(rs, sub)
      stats[i] = {
        name = require("dbdash.render.charts.lib.common").role_name(sub, "value") or "",
        classes = v ~= nil and value_classes(v, sub) or {},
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
  -- chart { --orientation }: several values side by side (horizontal) or stacked
  properties = require("dbdash.render.charts.lib.properties").pick({ "orientation" }),
  -- its own groups: the value, and its change since the previous refresh
  highlights = {
    DbDashStatValue = { link = "Number" },
    DbDashStatUp = { link = "DiagnosticOk" },
    DbDashStatDown = { link = "DiagnosticError" },
  },
}

return M
