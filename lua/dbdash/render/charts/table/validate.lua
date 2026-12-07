-- [chart table] (config/types.lua): the tables of a config: show.paging and show.filters
-- (charts/table/paging.lua).
local paging = require("dbdash.render.charts.table.paging")

local M = {
  name = "chart table",
  checks = "the tables' show.paging and show.filters",
  after = { "chart" },
  validate = function(cfg, ctx)
    for _, p in ipairs(cfg.panels) do
      if p.show.type == "table" then
        for _, f in ipairs({ "paging", "filters" }) do
          local ok, err = pcall(paging[f], p.show)
          if not ok then
            ctx:fail(p.prefix .. "show." .. f, "%s", err)
          end
        end
      end
    end
  end,
}

return M
