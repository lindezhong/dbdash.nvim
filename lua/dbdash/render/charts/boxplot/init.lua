-- The boxplot chart type (ARCHITECTURE.md#extending):
-- the spread of values per category.
local content = require("dbdash.render.content.chart")
local G = require("dbdash.render.charts.lib.groups")
local C = require("dbdash.render.charts.lib.common")

local M = {
  -- the columns' roles (columns/init.lua): value, a box per category
  roles = { value = { required = true }, category = {} },
  renderers = { "boxdraw", "vertical" },
  -- series (a box) > value, outlier, far-outlier, point, mean
  parts = content.parts(function(rs, show)
    local vi = C.role(rs, show, "value")
    local ci = C.role_opt(rs, show, "category")
    local seen, order = {}, {}
    for _, row in ipairs(rs.rows) do
      if C.num(row[vi]) then
        local cat = ci and C.text(row[ci]) or tostring(C.role_name(show, "value"))
        if not seen[cat] then
          seen[cat] = true
          order[#order + 1] = cat
        end
      end
    end
    return { series = order }
  end, { G.series({ "value", "outlier", "far-outlier", "point", "mean" }) }),
  style = {
    ["chart.boxplot value"] = { display = "none" }, -- numbers in boxes
    ["mean"] = { display = "none" }, -- box plot means
    ["chart.boxplot far-outlier"] = { color = "DiagnosticError" }, -- points: suspected
  },
  -- chart { --notched }, mean { --sd }
  properties = require("dbdash.render.charts.lib.properties").pick({ "notched", "sd" }),
}

return M
