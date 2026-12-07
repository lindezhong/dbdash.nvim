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
        local edit = p.edit or {}
        for _, b in ipairs(ok and spec.buttons(items) or {}) do
          local writes = b.op == "insert" or b.op == "update" or b.op == "delete"
          if writes and not (edit.table or edit.handler) then
            ctx:fail(p.prefix .. "edit", "the form's %s writes the panel's edit.table", b.op)
          elseif (b.op == "update" or b.op == "delete") and not edit.key then
            ctx:fail(p.prefix .. "edit.key", "the form's %s finds its row by edit.key", b.op)
          end
        end
        local after = nn(p.show.after)
        if after ~= nil and type(after) ~= "table" then
          ctx:fail(p.prefix .. "show.after", "a mapping: { refresh, keep, message }")
        end
      end
    end
  end,
}

return M
