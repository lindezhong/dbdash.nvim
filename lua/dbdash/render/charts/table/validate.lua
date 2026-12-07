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
  checks = "the tables' show.paging, show.filters, show.group_by, show.merge; edit.key",
  after = { "chart", "dashboard" },
  validate = function(cfg, ctx)
    for _, p in ipairs(cfg.panels) do
      if p.show.type == "table" then
        for _, f in ipairs({ "paging", "filters", "group_by", "merge" }) do
          local ok, err = pcall(checks[f], p.show)
          if not ok then
            ctx:fail(p.prefix .. "show." .. f, "%s", err)
          end
        end
        -- its rows are edited where they are found by edit.key
        if p.edit and p.edit.table and not p.edit.key then
          ctx:fail(p.prefix .. "edit.key", "a table's rows are found by edit.key: its columns")
        end
      end
    end
  end,
}

return M
