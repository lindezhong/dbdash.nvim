-- [chart] (config/types.lua): what every chart has: show.type is a chart type (table when
-- unset; render/charts/<type>/), the renderer, canvas and palette names in style sheets
-- exist and the values of the chart types' custom properties parse, the arguments charts
-- define (their type's `args`) are added to their panels', the actions key
-- sheets name exist, thresholds are valid
-- (show.thresholds and those of show.column_list entries). What only one chart type knows
-- is its own validator's ([chart <type>], render/charts/<type>/validate.lua).
local nn = require("dbdash.util.null").nn

---The renderer, canvas and palette a sheet names exist.
local function names(ctx, rules, path)
  local registry = require("dbdash.render.registry")
  for _, rule in ipairs(rules or {}) do
    for _, kind in ipairs({ "renderer", "canvas", "palette" }) do
      local name = rule.decls[kind]
      local known = registry.known(kind, ctx.realm)
      if type(name) == "string" and not vim.tbl_contains(known, name) then
        table.sort(known)
        ctx:fail(
          ("%s.%s.%s"):format(path, rule.key, kind),
          "unknown %s '%s' (known: %s)",
          kind,
          name,
          table.concat(vim.fn.uniq(known) --[[@as string[] ]], ", ")
        )
      end
    end
  end
end

---The values of the custom properties the config's chart types register parse (those of
---its realm: css/properties.lua, render/registry's css).
local function registered(ctx, rules, path)
  local props = require("dbdash.render.registry").css(ctx.realm).properties
  local err = require("dbdash.css.properties").check(rules, props)
  if err then
    ctx:fail(("%s.%s.%s"):format(path, err.key, err.property), "%s", err.message)
  end
end

---The actions a key sheet names exist in the config's realm (the global ones, its chart
---types').
local function actions(ctx, cfg, rules, path)
  local known = require("dbdash.render.registry").keys(ctx.realm).actions
  local err = require("dbdash.css.keys").check_names(rules, known)
  if err then
    ctx:fail(("%s.%s.%s"):format(path, err.key, err.lhs), "%s", err.message)
  end
  -- a link that sets arguments names the config's
  local args = require("dbdash.args")
  for _, rule in ipairs(rules or {}) do
    for lhs, action in pairs(rule.keys) do
      if type(action) == "table" and type(action.set) == "table" then
        for key in pairs(action.set) do
          if #args.match(cfg.args, key) == 0 then
            local keys = args.keys(cfg.args)
            ctx:fail(
              ("%s.%s.%s.set.%s"):format(path, rule.key, lhs, key),
              "unknown argument '%s'%s",
              key,
              #keys > 0 and (" (known: " .. table.concat(keys, ", ") .. ")")
                or " (this config has no args)"
            )
          end
        end
      end
    end
  end
end

---show.thresholds and those of show.column_list entries.
local function thresholds(ctx, show, path)
  local check = require("dbdash.render.thresholds").check
  if nn(show.thresholds) ~= nil then
    local err = check(show.thresholds)
    if err then
      ctx:fail(path .. ".thresholds", "%s", err)
    end
  end
  for i, spec in ipairs(nn(show.column_list) or {}) do
    if type(spec) == "table" and nn(spec.thresholds) ~= nil then
      local err = check(spec.thresholds)
      if err then
        ctx:fail(("%s.column_list[%d].thresholds"):format(path, i - 1), "%s", err)
      end
    end
  end
end

---A panel's columns (columns/init.lua) for its chart type: p.columns, in order; their
---thresholds; the arguments their filters set.
local function columns(ctx, cfg, p, t)
  local C = require("dbdash.columns")
  local path = p.prefix .. "columns"
  local ok, list = pcall(C.validate, p.raw.columns, path, p.show.type, t)
  if not ok then
    local e = list --[[@as any]]
    if type(e) == "table" and e.path then
      ctx:fail(e.path, "%s", e.message)
    end
    error(e, 0)
  end
  p.columns = list
  local check = require("dbdash.render.thresholds").check
  local args = require("dbdash.args")
  for _, c in ipairs(list) do
    if nn(c.raw.thresholds) ~= nil then
      local err = check(c.raw.thresholds)
      if err then
        ctx:fail(c.path .. ".thresholds", "%s", err)
      end
    end
    if c.filter and #args.match(cfg.args, c.filter) == 0 then
      local keys = args.keys(cfg.args)
      ctx:fail(
        c.path .. ".filter",
        "unknown argument '%s'%s",
        c.filter,
        #keys > 0 and (" (known: " .. table.concat(keys, ", ") .. ")")
          or " (this config has no args)"
      )
    end
  end
end

local M = {
  name = "chart",
  checks = "show.type, renderer / canvas / palette names and the values of chart types' properties in style sheets, action names in key sheets, thresholds, show.buttons, columns (their properties and roles)",
  after = { "css", "dashboard" },
  validate = function(cfg, ctx)
    names(ctx, cfg.style_rules, "style")
    registered(ctx, cfg.style_rules, "style")
    -- setup's sheet applies to this dashboard too: its values in this realm
    local user = require("dbdash.css").user_rules()
    local err = user
      and require("dbdash.css.properties").check(
        user,
        require("dbdash.render.registry").css(ctx.realm).properties
      )
    if err then
      ctx:fail("style", "setup's style: %s: %s", err.key, err.message)
    end
    for _, p in ipairs(cfg.panels) do
      local path = p.prefix .. "show"
      p.show.type = ctx:expect(path .. ".type", p.show.type, "string", true) or "table"
      local t = require("dbdash.render.registry").type(p.show.type, ctx.realm)
      if not t then
        ctx:fail(path .. ".type", "unknown chart type '%s'", p.show.type)
      elseif t.args then -- the arguments the chart defines (a table's page and filters)
        local bad = require("dbdash.args.validate").add_chart_args(cfg, p, t.args(p.show))
        if bad then
          ctx:fail(path, "%s", bad)
        end
      end
      thresholds(ctx, p.show, path)
      columns(ctx, cfg, p, t)
      if nn(p.show.buttons) ~= nil then -- the title line's (render/buttons.lua)
        local B = require("dbdash.render.buttons")
        local ok, list = pcall(B.list, p.show.buttons, path .. ".buttons")
        if not ok then
          local at, msg = tostring(list):match("^(.-): (.*)$")
          ctx:fail(at or (path .. ".buttons"), "%s", msg or tostring(list))
        else
          B.check(ctx, p, list, p.show.type == "form")
        end
      end
      names(ctx, p.style_rules, p.prefix .. "style")
      registered(ctx, p.style_rules, p.prefix .. "style")
      actions(ctx, cfg, p.key_rules, p.prefix .. "keys")
    end
    actions(ctx, cfg, cfg.key_rules, "keys") -- (after the charts' arguments)
  end,
}

return M
