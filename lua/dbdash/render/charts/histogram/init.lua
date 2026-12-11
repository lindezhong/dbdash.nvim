-- The histogram chart type (ARCHITECTURE.md#extending):
-- the values of one column counted in bins.
local content = require("dbdash.render.content.chart")
local G = require("dbdash.render.charts.lib.groups")
local P = require("dbdash.render.charts.lib.properties")
local C = require("dbdash.render.charts.lib.common")
local nn = require("dbdash.util.null").nn

local M = {
  -- the columns' roles (columns/init.lua): value binned; series a set of bins per value;
  -- y what histfunc sums of each bin
  roles = { value = { required = true }, series = {}, y = {} },
  renderers = { "horizontal", "vertical" },
  -- bar (one per bin) > value, mark
  parts = content.parts(function(rs, show)
    local bins = require("dbdash.render.charts.lib.bars").bins(rs, show)
    local bars = {}
    for i, b in ipairs(bins) do
      bars[i] = { category = b.label, series = C.role_name(show, "value") }
    end
    return {
      series = { C.role_name(show, "value") },
      bars = bars,
      marks = nn(show.mark_lines) or {},
    }
  end, { G.series({ "point" }), G.marks(), G.bars() }),
  style = {},
  properties = P.pick({ "gap", "position", "display-mode", "sort", "sort-desc" }),
}

return M
