-- Form renderer, "fields" (:help dbdash-chart-form): a line per field, its label then its
-- value, its message after it; a fieldset's legend a line ("── Address ──") over its
-- fields, indented; the buttons on a line; the status under them.
--
--   Title     │ Write the report
--   Quantity  │ 0               ✗ at least 1
--   Done      │ [ ]
--   ── Where ──
--     City    │ Oslo ▾
--   [ Add ]  [ Reset ]
--
-- Styles: label, input (input.placeholder), message, legend, button (button:focus),
-- field:focus, field:invalid, field.hidden { display: none }, status (.info, .error).
local W = require("dbdash.util.width")

local M = { name = "fields" }

local function add(out, line, spans)
  out.lines[#out.lines + 1] = line
  for _, sp in ipairs(spans or {}) do
    if sp[3] then
      out.hl[#out.hl + 1] = { row = #out.lines - 1, col_s = sp[1], col_e = sp[2], group = sp[3] }
    end
  end
end

---A node's children in the items' order (data.order).
local function ordered(node)
  local kids = {}
  for _, c in ipairs(node.children) do
    if c.data and c.data.order then
      kids[#kids + 1] = c
    end
  end
  table.sort(kids, function(a, b)
    return a.data.order < b.data.order
  end)
  return kids
end

local function child(node, tag)
  for _, c in ipairs(node.children) do
    if c.tag == tag then
      return c
    end
  end
end

---The widest label of the fields (all of them, nested too).
local function label_width(node, depth, w)
  for _, c in ipairs(ordered(node)) do
    if c.tag == "fieldset" then
      w = label_width(c, depth + 1, w)
    elseif c.tag ~= "button" then
      local l = child(c, "label")
      w = math.max(w, W.width(l and l.text or "") + 2 * depth)
    end
  end
  return w
end

---A field's lines: label, value (wrapped: a textarea's lines), message.
local function field(out, c, g, indent)
  local style, hl = require("dbdash.css.style"), require("dbdash.css.hl")
  local label, input, message = child(c, "label"), child(c, "input"), child(c, "message")
  local name = W.truncate(label and label.text or "", g.label_w - #indent, "…")
  local lead = indent .. name .. (" "):rep(g.label_w - #indent - W.width(name))
  local text = input and input.text or ""
  local values = {}
  for part in (text .. "\n"):gmatch("([^\n]*)\n") do
    vim.list_extend(values, W.wrap(part, g.value_w, "char"))
  end
  if #values == 0 then
    values = { "" }
  end
  local row_s = #out.lines
  for k, piece in ipairs(values) do
    local head = k == 1 and lead or (" "):rep(g.label_w)
    local line = head .. g.sep .. piece
    local spans = {
      { 0, #head, k == 1 and label and hl.group(style.get(label)) },
      { #head, #head + #g.sep, g.border },
      { #head + #g.sep, #line, input and hl.group(style.get(input)) },
    }
    if k == 1 and message then
      local m = "  ✗ " .. message.text
      spans[#spans + 1] = { #line, #line + #m, hl.group(style.get(message)) }
      line = line .. m
    end
    add(out, line, spans)
  end
  out.hits[#out.hits + 1] = {
    row_s = row_s,
    row_e = #out.lines - 1,
    x = 0,
    width = g.width,
    node = c,
  }
end

---The items of a node (the form, a fieldset), `indent` before them; buttons on a line.
local function items(out, node, g, indent)
  local style, hl = require("dbdash.css.style"), require("dbdash.css.hl")
  local buttons = {}
  local function flush()
    if #buttons == 0 then
      return
    end
    local parts, spans, x, bytes = {}, {}, #indent, #indent
    parts[1] = indent
    for i, bn in ipairs(buttons) do
      if i > 1 then
        parts[#parts + 1] = "  "
        x, bytes = x + 2, bytes + 2
      end
      local t = "[ " .. (bn.text or "") .. " ]"
      parts[#parts + 1] = t
      spans[#spans + 1] = { bytes, bytes + #t, hl.group(style.get(bn)) }
      out.hits[#out.hits + 1] =
        { row_s = #out.lines, row_e = #out.lines, x = x, width = W.width(t), node = bn }
      x, bytes = x + W.width(t), bytes + #t
    end
    add(out, table.concat(parts), spans)
    buttons = {}
  end
  for _, c in ipairs(ordered(node)) do
    if style.get(c).display ~= "none" then
      if c.tag == "button" then
        buttons[#buttons + 1] = c
      else
        flush()
        if c.tag == "fieldset" then
          local legend = child(c, "legend")
          if legend then
            local line = indent .. "── " .. legend.text .. " ──"
            add(out, line, { { #indent, #line, hl.group(style.get(legend)) } })
          end
          items(out, c, g, indent .. "  ")
        else
          field(out, c, g, indent)
        end
      end
    end
  end
  flush()
end

---@param ctx dbdash.render.Ctx (the result and the show: in the form's elements)
---@return dbdash.render.Output
function M.render(_, _, ctx)
  local content = require("dbdash.render.content")
  local style, hl = require("dbdash.css.style"), require("dbdash.css.hl")
  local form = content.root(ctx.css.node)
  if not form then
    return { lines = {}, hl = {} }
  end
  local out = { lines = {}, hl = {}, hits = {} }
  local sep = " │ "
  local label_w = math.min(label_width(form, 0, 1), math.max(1, math.floor(ctx.width / 3)))
  local g = {
    label_w = label_w,
    sep = sep,
    value_w = math.max(1, ctx.width - label_w - W.width(sep)),
    width = ctx.width,
    border = ctx.css:border_hl("form"),
  }
  items(out, form, g, "")
  local status = child(form, "status")
  if status then
    add(out, status.text, { { 0, #status.text, hl.group(style.get(status)) } })
  end
  if #out.lines > 0 then
    out.hits[#out.hits + 1] =
      { row_s = 0, row_e = #out.lines - 1, x = 0, width = ctx.width, node = form }
  end
  return out
end

return M
