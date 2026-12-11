-- [chart table] (config/types.lua): the tables of a config: show.paging
-- (charts/table/paging.lua), show.group_by and show.merge (charts/table/groups.lua).
local checks = {
  paging = require("dbdash.render.charts.table.paging").paging,
  group_by = require("dbdash.render.charts.table.groups").group_by,
  merge = require("dbdash.render.charts.table.groups").merge,
}

local M = {
  name = "chart table",
  checks = "the tables' show.paging, show.group_by, show.merge; a written table's key",
  after = { "chart", "dashboard" },
  validate = function(cfg, ctx)
    for _, p in ipairs(cfg.panels) do
      if p.show.type == "table" then
        for _, f in ipairs({ "paging", "group_by", "merge" }) do
          local ok, err = pcall(checks[f], p.show)
          if not ok then
            ctx:fail(p.prefix .. "show." .. f, "%s", err)
          end
        end
        -- its rows are written where they are found by their key
        if p.write and p.write.table and not p.write.key then
          ctx:fail(
            p.prefix .. "write.table",
            "a table's rows are found by their key: its columns of `key: true` "
              .. "(columns: { id: { key: true } })"
          )
        end
      end
    end
  end,
}

return M
