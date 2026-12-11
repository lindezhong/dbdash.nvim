-- A field's value changed (ARCHITECTURE.md#events), one logic for a form's field, a
-- table's cell and a new row's field (view/form, view/edits, view/row_form): a checkbox
-- toggles, an option is picked, else the value is typed in a dialog form, read and checked
-- as the field's type (render/charts/form/values.lua).
local V = require("dbdash.render.charts.form.values")
local notifier = require("dbdash.view.notifier")
local nn = require("dbdash.util.null").nn

local M = {}

---@class dbdash.form.EditOpts
---@field options dbdash.form.Option[]? a select's, a radio's
---@field complete string[]? suggestions (<C-x><C-o>)
---@field hint string? what the empty value shows, muted
---@field validate boolean? a value the field does not take is not given (the dialog stays,
---  its message after it): a table's cell; a form shows the message instead
---@field done fun()? called once it is over (given or not)

---A field's value changed (one logic for a form's field, a table's cell and a new row's
---field): a checkbox toggles, an option is picked (a select of one, a radio), else the value
---is asked for in a dialog (its text as typed, its lines too; empty: its hint shows).
---`on_value(v)` gets the new value.
---@param it dbdash.form.Item
---@param o dbdash.form.EditOpts
---@param on_value fun(v: any)
function M.edit_value(it, v, o, on_value)
  local done = o.done or function() end
  if nn(it.raw.readonly) == true or nn(it.raw.disabled) == true then
    done()
    return notifier.warn(it.label .. " cannot change")
  end
  if it.type == "checkbox" then
    done()
    return on_value(v ~= true)
  end
  if (it.type == "select" and nn(it.raw.multiple) ~= true) or it.type == "radio" then
    return vim.ui.select(o.options or {}, {
      prompt = it.label,
      format_item = function(x)
        return (x.group and (x.group .. ": ") or "") .. x.label
      end,
    }, function(x)
      done()
      if x then
        on_value(x.value)
      end
    end)
  end
  local function parse(text)
    text = text == vim.NIL and "" or text
    if it.type == "select" then -- (multiple) the options by commas
      local nv = {}
      for x in tostring(text):gmatch("[^,]+") do
        local opt = V.option(o.options, vim.trim(x))
        nv[#nv + 1] = opt and opt.value or vim.trim(x)
      end
      return nv
    end
    return V.parse(it, text)
  end
  require("dbdash.view.dialog").open({
    title = it.label,
    fields = { { name = it.name, label = it.label, value = V.text(v), placeholder = o.hint } },
    complete = o.complete,
    buttons = { { name = "submit", label = "OK" }, { name = "close", label = "Cancel" } },
    validate = o.validate and function(values)
      local msg = V.invalid(it, parse(values[it.name]), o.options)
      return msg and { [it.name] = msg } or nil
    end or nil,
    on_close = done,
    on_submit = function(values)
      on_value(parse(values[it.name]))
    end,
  })
end

return M
