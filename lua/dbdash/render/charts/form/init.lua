-- The form chart type (ARCHITECTURE.md#events; HTML's <form>): fields one fills in, whose
-- values its buttons write to the panel's database (an insert, an update, a delete, a
-- statement) or give to links (set arguments, open a dashboard). A form needs no query; a
-- query fills its fields (its first row, a column by a field's name: a row to update).
local M = {
  renderers = { "fields" },
  query_optional = true,
  -- form > fieldset, field, output, button (charts/form/content.lua)
  parts = require("dbdash.render.charts.form.content"),
  -- (every selector under form: label, legend, button are other charts' and dialogs' too)
  style = {
    ["form label"] = { color = "DbDashArgName" },
    ["form field:focus label"] = { color = "DbDashTitle" },
    ["form field:focus input"] = { color = "DbDashTitle" },
    ["form field:user-invalid label"] = { color = "DbDashError" },
    ["form field:disabled input"] = { color = "DbDashMuted" },
    ["form field:read-only input"] = { color = "DbDashMuted" },
    ["form input.placeholder"] = { color = "DbDashMuted" },
    ["form output input"] = { color = "DbDashArgValue" },
    ["form message"] = { color = "DbDashError" },
    ["form legend"] = { color = "DbDashHeader" },
    ["form field.hidden"] = { display = "none" },
    ["form output.hidden"] = { display = "none" },
    ["form button"] = { color = "DbDashMuted" },
    ["form button:focus"] = { color = "DbDashTitle" },
    ["form status.info"] = { color = "DbDashMuted" },
    ["form status.error"] = { color = "DbDashError" },
  },
  -- filling it in, submitting it (charts/form/actions.lua)
  keys = {
    ["form field"] = { ["<CR>"] = "edit_field", ["<Space>"] = "toggle_field" },
    ["form button"] = { ["<CR>"] = "press_button" },
    ["form"] = { ["<C-s>"] = "submit", ["<C-r>"] = "reset_form" },
  },
  actions = require("dbdash.render.charts.form.actions"),
}

return M
