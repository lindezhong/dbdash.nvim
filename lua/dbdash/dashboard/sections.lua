-- Groups and hidden panels (ARCHITECTURE.md#drawing): which panels are in view. A group
-- (section, HTML's <details>) is open unless the config collapses it or one closes it
-- (toggle: d.open, view state); a group or panel whose `hidden` template is true (over the
-- arguments: evaluated again when they change) is [hidden]. A panel inside a closed or
-- hidden group, or hidden itself, is out of view: it neither fetches nor draws, and one
-- that never ran starts once it comes into view (a group opened: its panels query then).
local M = {}

---Is a template's text true?
local function truthy(s)
  s = vim.trim(s)
  return s ~= "" and s ~= "false" and s ~= "False" and s ~= "0" and s ~= "none" and s ~= "None"
end

---A `hidden` value: a boolean, or a template over `specs`' values.
local function is_hidden(d, v, specs, values)
  if type(v) ~= "string" then
    return v == true
  end
  local out, err = require("dbdash.args").render(v, specs, values)
  if not out then -- (shown: a template that fails hides nothing)
    d.events:emit("dashboard:warning", d, "hidden: " .. (err and err.message or "?"))
    return false
  end
  return truthy(out)
end

---Evaluate what is hidden and closed: the elements' [open] and [hidden], each panel's
---out_of_view; a panel that comes into view fetches and draws again (one that waited for
---it starts).
---@param d dbdash.Dashboard
function M.update(d)
  local args = require("dbdash.args")
  local cfg = d.cfg
  d.open = d.open or {}
  local shared = cfg.shared_args and args.resolve(cfg.shared_args, d.arg_state) or {}
  local out = {} -- section id -> out of view
  for _, id in ipairs(cfg.section_order or {}) do -- (a parent comes before its groups)
    local s = cfg.sections[id]
    if d.open[id] == nil then
      d.open[id] = not s.collapsed
    end
    local hidden = is_hidden(d, s.hidden, cfg.shared_args or {}, shared)
    local node = d.section_nodes and d.section_nodes[id]
    if node then
      node:set_attr("open", d.open[id] and "" or nil)
      node:set_attr("hidden", hidden and "" or nil)
      if s.title and node.children[1] then -- its title: a template over the arguments
        node.children[1]:set_text(args.render(s.title, cfg.shared_args or {}, shared) or s.title)
      end
    end
    out[id] = hidden or not d.open[id] or (s.parent ~= nil and out[s.parent]) or false
  end
  for _, p in ipairs(d.panels) do
    local hidden = p.cfg.hidden ~= nil
      and is_hidden(d, p.cfg.hidden, p.cfg.visible_args, args.resolve_panel(p.cfg, d.arg_state))
    if p.node then
      p.node:set_attr("hidden", hidden and "" or nil)
    end
    local was = p.out_of_view
    p.out_of_view = hidden or (p.cfg.section ~= nil and out[p.cfg.section]) or false
    if was ~= p.out_of_view then
      if not p.out_of_view and p.deferred then
        p:start()
      end
      p:set(p:status())
    end
  end
end

---Open or close a group (<CR> on its summary).
---@param d dbdash.Dashboard
---@param id string
function M.toggle(d, id)
  d.open = d.open or {}
  d.open[id] = not d.open[id]
  M.update(d)
end

return M
