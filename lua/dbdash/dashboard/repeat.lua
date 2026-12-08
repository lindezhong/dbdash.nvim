-- Repeated panels (ARCHITECTURE.md#startup-and-configuration; Grafana's repeat): a panel
-- with `repeat: <argument>` is a copy per value of the argument (a list: each item; one
-- value: one copy; none: no copy), each seeing that value as args.<argument>
-- (args.resolve_panel) and titled "<title> · <value>". The copies are the dashboard's
-- panels; when the values change, its panels are made again (Dashboard:sync_panels).
local M = {}

---The values a repeat makes copies for.
local function values_of(v)
  if v == nil or v == vim.NIL then
    return {}
  end
  if type(v) == "table" and vim.islist(v) then
    return v
  end
  return { v }
end

---The value as a title shows it.
local function text(v)
  return require("dbdash.args").format_value(v)
end

---The panels of a config with these argument values: each panel, a repeated one as its
---copies (ids <id>_<n>), in order; their index is their place.
---@param cfg dbdash.Config
---@param state dbdash.ArgState
---@return dbdash.PanelConfig[]
function M.expand(cfg, state)
  local args = require("dbdash.args")
  local out = {}
  for _, pc in ipairs(cfg.panels) do
    if pc["repeat"] then
      local values = args.resolve(pc.visible_args, state)[pc["repeat"]]
      for k, v in ipairs(values_of(values)) do
        local copy = vim.tbl_extend("force", {}, pc) -- (shallow: what it shares, it reads)
        copy.template, copy.repeat_value = pc, v
        copy.id = ("%s_%d"):format(pc.id, k)
        copy.index, copy.config_index = #out + 1, pc.index
        copy.accesskey = nil -- (a key of one element)
        local show = vim.tbl_extend("force", {}, pc.show)
        local title = pc.show.title
        show.title = (title and title ~= "" and (title .. " · ") or "") .. text(v)
        copy.show = show
        out[#out + 1] = copy
      end
    else
      local p = vim.tbl_extend("force", {}, pc)
      p.index, p.config_index = #out + 1, pc.index
      out[#out + 1] = p
    end
  end
  return out
end

---Ids of panel configs: what tells whether the panels must be built again.
function M.key(list)
  return table.concat(
    vim.tbl_map(function(pc)
      return pc.id .. "=" .. vim.inspect(pc.repeat_value)
    end, list),
    "\0"
  )
end

return M
