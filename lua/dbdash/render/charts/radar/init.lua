-- The radar chart type (ARCHITECTURE.md#extending): several measures of each series as a
-- polygon on spokes, one spoke per measure (ECharts and Chart.js radar).
local content = require("dbdash.render.content.chart")
local G = require("dbdash.render.charts.lib.groups")
local P = require("dbdash.render.charts.lib.properties")

local M = {
  renderers = { "canvas" },
  -- series[name] (one per series) > point, legend > legend-item; spoke, ring, label
  -- (parts of the chart)
  parts = content.parts(function(rs, show)
    local _, series = require("dbdash.render.charts.radar.canvas").data(rs, show)
    local names = vim.tbl_map(function(s)
      return s.label
    end, series)
    return { series = names, legend = names }
  end, { G.series({ "point" }), G.legend() }),
  style = {
    ["chart.radar spoke"] = { color = "DbDashGrid" },
    ["chart.radar ring"] = { color = "DbDashGrid" },
    ["chart.radar label"] = { color = "DbDashAxis" },
    ["chart.radar point"] = { display = "none" }, -- the polygons' vertices
  },
  -- series { --fill: true }: fill each polygon (as a line's area); ring { --fill }: every
  -- other band; chart { --grid-shape, --rings }
  properties = P.pick({ "fill", "grid-shape", "rings" }),
}

return M
