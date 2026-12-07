-- [chart table] (config/types.lua): the tables of a config: show.paging and show.filters
-- (charts/table/paging.lua), show.group_by and show.merge (charts/table/groups.lua).
local checks = {
  paging = require("dbdash.render.charts.table.paging").paging,
  filters = require("dbdash.render.charts.table.paging").filters,
  group_by = require("dbdash.render.charts.table.groups").group_by,
  merge = require("dbdash.render.charts.table.groups").merge,
}

local M = {
  name = "chart table",
  checks = "the tables' show.paging, show.filters, show.group_by and show.merge",
  after = { "chart" },
  validate = function(cfg, ctx)
    for _, p in ipairs(cfg.panels) do
      if p.show.type == "table" then
        for _, f in ipairs({ "paging", "filters", "group_by", "merge" }) do
          local ok, err = pcall(checks[f], p.show)
          if not ok then
            ctx:fail(p.prefix .. "show." .. f, "%s", err)
          end
        end
      end
    end
  end,
}

return M
