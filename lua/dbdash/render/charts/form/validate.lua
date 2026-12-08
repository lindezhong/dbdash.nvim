-- [chart form] (config/types.lua): the forms of a config: show.fields (charts/form/spec.lua),
-- show.after.
local nn = require("dbdash.util.null").nn

local M = {
  name = "chart form",
  checks = "the forms' show.fields and show.after; edit.table and edit.key for its buttons",
  after = { "chart", "dashboard" },
  validate = function(cfg, ctx)
    for _, p in ipairs(cfg.panels) do
      if p.show.type == "form" then
        local spec = require("dbdash.render.charts.form.spec")
        local ok, items = pcall(spec.items, p.show)
        if not ok then
          ctx:fail(p.prefix .. "show", "%s", items)
        end
        -- what its buttons write: the panel's edit.table, rows found by edit.key
        require("dbdash.render.buttons").check(ctx, p, ok and spec.buttons(items) or {}, true)
        local after = nn(p.show.after)
        if after ~= nil and type(after) ~= "table" then
          ctx:fail(p.prefix .. "show.after", "a mapping: { refresh, keep, message }")
        end
      end
    end
  end,
}

return M
