-- [css] (config/types.lua): the style and key sheets of a config parse: the dashboard's
-- (style, keys) and each panel's and group's (panels[].style, panels[].keys); their rules
-- go into cfg.style_rules, cfg.key_rules and each panel's and group's.
local map = require("dbdash.util.map")

---The rules of the sheet at `path` (selector -> properties), in the order written.
---@return dbdash.css.Rule[]?
local function sheet(ctx, raw, path)
  local m = ctx:expect(path, raw, "map", true)
  if not m then
    return nil
  end
  local rules, err = require("dbdash.css.parser").sheet(m, map.keys(m))
  if not rules then
    ---@cast err -nil
    local where = path .. "." .. err.key
    if err.property then
      where = where .. "." .. err.property
    end
    ctx:fail(where, "%s", err.message)
  end
  return rules
end

---The rules of the key sheet at `path` (selector -> { key -> action }), in the order written.
---@return dbdash.css.KeyRule[]?
local function key_sheet(ctx, raw, path)
  local m = ctx:expect(path, raw, "map", true)
  if not m then
    return nil
  end
  local rules, err = require("dbdash.css.keys").parse(m, map.keys(m))
  if not rules then
    ---@cast err -nil
    local where = path .. "." .. err.key
    if err.lhs then
      where = where .. "." .. err.lhs
    end
    ctx:fail(where, "%s", err.message)
  end
  return rules
end

local M = {
  name = "css",
  checks = "style and key sheets parse: the dashboard's (style, keys), each panel's and group's (panels[].style, panels[].keys)",
  validate = function(cfg, ctx)
    cfg.style_rules = sheet(ctx, cfg.raw.style, "style")
    cfg.key_rules = key_sheet(ctx, cfg.raw.keys, "keys")
    for _, p in ipairs(cfg.panels) do
      p.style_rules = sheet(ctx, p.raw.style, p.prefix .. "style")
      p.key_rules = key_sheet(ctx, p.raw.keys, p.prefix .. "keys")
    end
    for _, id in ipairs(cfg.section_order or {}) do -- a group's (an embedded dashboard's)
      local s = cfg.sections[id]
      s.style_rules = sheet(ctx, s.raw.style, s.prefix .. "style")
      s.key_rules = key_sheet(ctx, s.raw.keys, s.prefix .. "keys")
    end
  end,
}

return M
