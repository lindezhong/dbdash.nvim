-- The progress chart type (an example of a chart type of your own, :help dbdash-extend): a
-- bar per row, its column of role value out of show.max, labelled by its column of role
-- label. It shows how a type is written; the built-in bargauge draws such bars with
-- thresholds and display modes. A chart type is a directory render/charts/<type>/ on the runtimepath: this init.lua (its renderers, parts,
-- style, custom properties and highlight groups), its renderers and (optionally) its
-- validate.lua.
local content = require("dbdash.render.content.chart")
local C = require("dbdash.render.charts.lib.common")

local M = {
  -- the parts its columns play (a panel's columns: { <name>: { role: label } }), checked
  -- with the config; its renderers read them with C.role
  roles = { label = { required = true }, value = { required = true } },
  -- its renderers (bar.lua next to this file), the first the default
  renderers = { "bar" },
  -- its content as DOM: one bar per row (bar[category] > value), styled by sheets
  parts = content.parts(function(rs, show)
    local li = C.role(rs, show, "label")
    local bars = {}
    for i, row in ipairs(rs.rows) do
      bars[i] = { category = C.text(row[li]), series = C.role_name(show, "value") }
    end
    return { bars = bars }
  end, { require("dbdash.render.charts.lib.groups").bars() }),
  -- the default style of its parts
  style = {
    ["chart.progress bar"] = { color = "DbDashProgressBar" },
    ["chart.progress value"] = { color = "DbDashMuted" },
  },
  -- its custom properties (CSS's @property): chart { --track: "·" } draws the rest with ·
  properties = {
    ["--track"] = {
      inherited = true,
      initial = "░",
      parse = require("dbdash.css.properties").syntax.string,
      damage = "relayout",
    },
  },
  -- its highlight groups (default=true: :highlight DbDashProgressBar ... wins)
  highlights = {
    DbDashProgressBar = { link = "DbDashSeries1" },
  },
}

return M
