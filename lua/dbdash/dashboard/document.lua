-- The document of a dashboard (the HTML parser's place in Servo; dashboard/commit.lua
-- writes the dashboard's state into it): a dashboard is
--   dashboard
--     header            title, ⓘ, the global countdown
--     panel#<id>.<type> one per panel (id: the panel's id), with its title, ⓘ, the
--                       buttons of its title line (panel-buttons > button), args line,
--       chart.<type>    error and the chart; the chart's parts hang below it
--     section#<id>      a group of panels (HTML's <details>; [open] unless collapsed,
--       summary         [hidden]): its title line, then its panels and groups
--       panel, section
-- Parts of the view and of charts are created when they are first styled (css.scope).
local css = require("dbdash.css")
local dom = require("dbdash.dom.node")

local M = {}

---Build (or rebuild) the document of a dashboard: d.doc, d.header_node, and for every
---panel p.node and p.chart_node.
---@param d table the dashboard
function M.dashboard(d)
  -- the dashboard's realm: its chart types' style and properties (ARCHITECTURE.md#styles)
  local doc = css.document("dashboard", require("dbdash.render.registry").css(d.realm))
  d.doc = doc
  d.header_node = doc.root:append(dom.new("header"))
  -- the config's sheets: the dashboard's (author origin), each panel's (inline, scoped)
  if d.cfg.style_rules then
    doc:set_sheet("author", d.cfg.style_rules)
  end
  local registry = require("dbdash.render.registry")
  -- key sheets alike: the chart types' (UA), setup's, the dashboard's, each panel's
  doc:set_keys("ua", registry.keys(d.realm).rules)
  local user = css.user_key_rules()
  if user then
    doc:set_keys("user", user)
  end
  if d.cfg.key_rules then
    doc:set_keys("author", d.cfg.key_rules)
  end
  -- the groups (sections) where the config has them, each panel's parent its group
  local parent_of = {}
  local function build(parent, children)
    for _, c in ipairs(children) do
      if c.section then
        local s = d.cfg.sections[c.section]
        local node = parent:append(dom.new("section", { id = s.id, attrs = { open = "" } }))
        if s.style_rules then -- its own sheets (an embedded dashboard's), scoped to it
          doc:set_sheet("inline", s.style_rules, node)
        end
        if s.key_rules then
          doc:set_keys("inline", s.key_rules, node)
        end
        -- its title line: focusable, <CR> opens or closes it (toggle_section)
        node:append(dom.new("summary", { text = s.title, attrs = { tabindex = "0" } }))
        d.section_nodes[s.id] = node
        build(node, s.children)
      else
        parent_of[c.panel] = parent
      end
    end
  end
  d.section_nodes = {}
  build(doc.root, d.cfg.tree or {})
  for _, p in ipairs(d.panels) do
    local t = p.cfg.show.type
    -- a panel is focusable: in the <Tab> order by default (ARCHITECTURE.md#events)
    p.node = (parent_of[p.cfg.config_index or p.cfg.index] or doc.root):append(dom.new("panel", {
      id = p.cfg.id,
      classes = { t },
      attrs = { tabindex = tostring(p.cfg.tabindex or 0), accesskey = p.cfg.accesskey },
    }))
    p.chart_node = p.node:append(dom.new("chart", { classes = { t }, attrs = { type = t } }))
    if p.cfg.style_rules then
      doc:set_sheet("inline", p.cfg.style_rules, p.node)
    end
    if p.cfg.key_rules then
      doc:set_keys("inline", p.cfg.key_rules, p.node)
    end
    -- the chart type's actions listen on its chart's node (ARCHITECTURE.md#events)
    local actions = (registry.type(t, d.realm) or {}).actions
    if actions then
      p.chart_node:on("action", function(ev)
        local fn = actions[ev.detail.name]
        if fn then
          ev:stop_propagation()
          fn(ev)
        end
      end)
    end
  end
  return doc
end

---The header shows ⓘ for the dashboard's description (a panel's is on its own title line).
function M.header_icon(d)
  return d.cfg.description ~= nil
end

---The document of a config without running it (config checks, tests, tools): a stand-in
---dashboard { cfg, doc, header_node, panels = { { cfg, node, chart_node } } }.
function M.from_config(cfg)
  local d = { cfg = cfg, realm = cfg.realm, panels = {} }
  for i, pc in ipairs(cfg.panels) do
    d.panels[i] = { cfg = pc }
  end
  M.dashboard(d)
  return d
end

return M
