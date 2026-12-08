-- A form's actions (ARCHITECTURE.md#events): a field edited (<CR>: its value asked for in
-- a dialog, an option picked, a checkbox toggled), toggled (<Space>: a checkbox, the next
-- option), the form submitted (<C-s>: its first button that writes) or reset (<C-r>). A
-- button is pressed by the global `press` (as the title line's buttons). They act through
-- the dashboard's commands (ev.dashboard: view/form.lua).
local M = {}

---The field (or button) an event is at: its element or its ancestor's.
local function at(ev, tag)
  local n = ev.target
  while n and n.tag ~= tag do
    n = n.parent
  end
  return n
end

function M.edit_field(ev)
  local f = at(ev, "field")
  if not f then
    return ev.dashboard.warn("not on a field")
  end
  ev.dashboard.form_edit(ev.detail.dashboard, ev.detail.panel, f)
end

function M.toggle_field(ev)
  local f = at(ev, "field")
  if not f then
    return ev.dashboard.warn("not on a field")
  end
  ev.dashboard.form_toggle(ev.detail.dashboard, ev.detail.panel, f)
end

function M.submit(ev)
  ev.dashboard.form_press(ev.detail.dashboard, ev.detail.panel, nil, ev)
end

function M.reset_form(ev)
  ev.dashboard.form_reset(ev.detail.dashboard, ev.detail.panel)
end

return M
