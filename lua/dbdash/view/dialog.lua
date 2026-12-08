-- Dialogs (ARCHITECTURE.md#events; HTML's <dialog>): a small document of its own drawn in a
-- float, with its sheet and its keys, as a dashboard has them:
--   dialog          the root (its actions: close, yank, focus_next, focus_prev)
--     body          the text: lines and highlights given, or Markdown
--     buttons       a row of them under the text
--       button[name] focusable (tabindex 0); <CR> presses it: its action, then it closes
-- A form (`fields`) is a line per field, "label: value", in a buffer one edits; <C-s> (in
-- Normal or Insert mode, or its button "submit") gives the values to `on_submit`. A value
-- is a line: \n a newline, \\ a backslash, \N alone NULL (as COPY writes them).
-- Keys are key sheets (css/keys.lua): the dialog's defaults, setup's, the caller's. A key is
-- an `action` event at the element under the cursor (events.key), as in a dashboard; the
-- dialog's actions listen on its root, the caller's (`actions`) too. The query, argument,
-- status and description floats, the trust prompt and tooltips are dialogs.
local M = {}

local css = require("dbdash.css")
local ck = require("dbdash.css.keys")
local dom = require("dbdash.dom.node")
local W = require("dbdash.util.width")

M.ns = vim.api.nvim_create_namespace("dbdash_dialog")

---The dialogs' default key sheet.
function M.default_keys()
  local root = {}
  for name, def in pairs(ck.DIALOG) do
    for _, lhs in ipairs(def[1]) do
      root[lhs] = name
    end
  end
  root["<Tab>"], root["<S-Tab>"] = "focus_next", "focus_prev"
  return { dialog = root, button = { ["<CR>"] = "press" } }
end

-- The dialogs' default style.
local UA = {
  button = { color = "DbDashMuted" },
  ["button:focus"] = { color = "DbDashTitle" },
}

local ua_style, ua_keys

---Set the filetype of a float's buffer. The built-in lua and markdown filetype plugins start
---treesitter and fail when Neovim has no parser for the language (seen on Windows); such an
---error in a FileType autocmd is only printed, it cannot be caught. So without a parser
---the filetype is set with FileType ignored and the Vim syntax highlights the text;
---with one, FileType runs as usual (filetype plugins, the user's autocmds).
function M.set_filetype(buf, ft)
  local lang = vim.treesitter.language.get_lang(ft) or ft
  local ok, has_parser = pcall(vim.treesitter.language.add, lang)
  if ok and has_parser then
    vim.bo[buf].filetype = ft
    return
  end
  local ei = vim.o.eventignore
  vim.o.eventignore = "FileType"
  -- (pcall: a filetype plugin's error must not stop the float)
  pcall(function()
    vim.bo[buf].filetype = ft
  end)
  vim.o.eventignore = ei
  vim.bo[buf].syntax = ft
end

---@class dbdash.DialogButton
---@field name string its action (an action of the dialog's `actions`)
---@field label string

---@class dbdash.DialogOpts
---@field title string?
---@field lines string[]? the text (a form: its fields')
---@field hl table[]? its highlights (0-based rows, byte columns; `line`: the whole line)
---@field filetype string?
---@field markdown boolean? wrapped text at most 80 columns wide, highlighted and concealed
---@field buttons dbdash.DialogButton[]? a row under the text; the first is focused
---@field actions table<string, fun(ev: dbdash.events.Event, dlg: dbdash.Dialog)>? the
---  caller's actions (listeners on the root); a button's runs, then the dialog closes
---@field keys table<string, table>? the caller's key sheet (selector -> { key = action })
---@field at "editor"|"cursor"? where it opens (default: the middle of the editor)
---@field enter boolean? the cursor goes into it (default true; a tooltip's stays)
---@field on_close fun()?
---@field fields { name: string, label: string?, value: any }[]? a form: a line per field
---@field on_submit fun(values: table<string, any>)? the form's values (vim.NIL: NULL)
---@field complete string[]? a form's suggestions: Insert mode's <C-x><C-o> (omnifunc)

---@class dbdash.Dialog
---@field doc dbdash.dom.Document
---@field buf integer
---@field win integer
---@field hits table[] its elements' regions (events/)
---@field panels table[] none (events/ asks a document's panels)
---@field lines string[] the text
---@field closed boolean?

-- Form values ---------------------------------------------------------------------------

---A value as a form's line: \N for NULL, newlines and backslashes escaped.
function M.field_text(v)
  if v == nil or v == vim.NIL then
    return "\\N"
  end
  local s = type(v) == "string" and v or require("dbdash.render.charts.table.content").value_text(v)
  return (s:gsub("\\", "\\\\"):gsub("\n", "\\n"))
end

---A form's line back to its value: vim.NIL for \N.
function M.field_value(text)
  if text == "\\N" then
    return vim.NIL
  end
  return (text:gsub("\\(.)", function(c)
    return c == "n" and "\n" or c
  end))
end

---The prefix of a field's line.
local function prefix(f)
  return (f.label or f.name) .. ": "
end

---A form's values as its buffer has them (a line whose prefix was deleted: all of it).
function M.form_values(dlg)
  local lines = vim.api.nvim_buf_get_lines(dlg.buf, 0, #dlg.fields, false)
  local out = {}
  for i, f in ipairs(dlg.fields) do
    local line, pre = lines[i] or "", prefix(f)
    if vim.startswith(line, pre) then
      line = line:sub(#pre + 1)
    end
    out[f.name] = M.field_value(line)
  end
  return out
end

---The document of a dialog: dialog > body, buttons > button.
local function document(o)
  if not ua_style then
    ua_style = assert(require("dbdash.css.parser").sheet(UA))
    ua_keys = assert(ck.parse(M.default_keys()))
  end
  local doc = css.document("dialog")
  doc:set_sheet("ua", ua_style)
  doc:set_keys("ua", ua_keys)
  local user = css.user_key_rules()
  if user then
    doc:set_keys("user", user)
  end
  local keys = o.keys
  if o.fields then -- a form is text one edits: y yanks there
    keys = vim.deepcopy(keys or {})
    keys.dialog = keys.dialog or {}
    if keys.dialog.y == nil then
      keys.dialog.y = false
    end
  end
  if keys then
    doc:set_keys("author", assert(ck.parse(keys)))
  end
  doc.root:append(dom.new("body"))
  local row = doc.root:append(dom.new("buttons"))
  for _, b in ipairs(o.buttons or {}) do
    row:append(dom.new("button", { attrs = { name = b.name, label = b.label, tabindex = "0" } }))
  end
  return doc
end

---The buttons' line: "[ OK ]  [ Cancel ]", each its region and its style's highlight.
local function buttons_line(dlg, row)
  local parts, hl, x, bytes = {}, {}, 0, 0
  dlg.hits = {}
  for i, b in ipairs(dlg.doc.root.children[2].children) do
    if i > 1 then
      parts[#parts + 1] = "  "
      x, bytes = x + 2, bytes + 2
    end
    local text = "[ " .. b.attrs.label .. " ]"
    parts[#parts + 1] = text
    dlg.hits[#dlg.hits + 1] = { row_s = row, row_e = row, x = x, width = W.width(text), node = b }
    local group = css.hl_of(b)
    if group then
      hl[#hl + 1] = { row = row, col_s = bytes, col_e = bytes + #text, group = group }
    end
    x, bytes = x + W.width(text), bytes + #text
  end
  return table.concat(parts), hl
end

---Write the dialog's lines (the text, then its buttons) and highlights.
function M.draw(dlg)
  if dlg.closed or not vim.api.nvim_buf_is_valid(dlg.buf) then
    return
  end
  if dlg.fields and dlg.drawn then -- a form keeps what was typed
    dlg.lines = vim.api.nvim_buf_get_lines(dlg.buf, 0, #dlg.fields, false)
  end
  dlg.drawn = true
  local lines = vim.list_extend({}, dlg.lines)
  local hl = vim.list_extend({}, dlg.hl or {})
  if #dlg.doc.root.children[2].children > 0 then
    lines[#lines + 1] = ""
    local line, bhl = buttons_line(dlg, #lines)
    lines[#lines + 1] = line
    vim.list_extend(hl, bhl)
  end
  vim.bo[dlg.buf].modifiable = true
  vim.api.nvim_buf_set_lines(dlg.buf, 0, -1, false, lines)
  vim.bo[dlg.buf].modifiable = dlg.fields ~= nil
  vim.api.nvim_buf_clear_namespace(dlg.buf, M.ns, 0, -1)
  for _, h in ipairs(hl) do
    -- (pcall: a highlight past the end of a line is skipped)
    local mark = h.line and { line_hl_group = h.group } or { end_col = h.col_e, hl_group = h.group }
    pcall(vim.api.nvim_buf_set_extmark, dlg.buf, M.ns, h.row, h.line and 0 or h.col_s, mark)
  end
end

---The float's size: the text's (Markdown: wrapped at 80), within dialog.max_width /
---max_height and the editor.
local function size(lines, o)
  local longest = 0
  for _, l in ipairs(lines) do
    longest = math.max(longest, W.width(l))
  end
  local opt = require("dbdash.options").current.dialog
  local sz = require("dbdash.util.size")
  local max_w = math.min(sz.resolve(opt.max_width, vim.o.columns), vim.o.columns - 4)
  local max_h = math.min(sz.resolve(opt.max_height, vim.o.lines), vim.o.lines - 6)
  local min_w = o.at == "cursor" and 1 or 60
  local width =
    math.max(1, math.min(math.max(min_w, longest + (o.at == "cursor" and 0 or 4)), max_w))
  local rows = #lines
  if o.markdown then
    width = math.max(1, math.min(80, max_w))
    rows = 0
    for _, l in ipairs(lines) do
      rows = rows + math.max(1, math.ceil(W.width(l) / width))
    end
  end
  return width, math.max(1, math.min(rows, max_h))
end

---Close a dialog.
function M.close(dlg)
  if dlg.closed then
    return
  end
  dlg.closed = true
  if vim.api.nvim_win_is_valid(dlg.win) then
    vim.api.nvim_win_close(dlg.win, true)
  end
  if dlg.on_close then
    dlg.on_close()
  end
end

-- each form buffer's suggestions (M.omnifunc)
local completions = {}

---'omnifunc' of a form: the suggestions that start with what is typed after its label.
function M.omnifunc(findstart, base)
  local buf = vim.api.nvim_get_current_buf()
  if findstart == 1 then
    local line = vim.api.nvim_get_current_line()
    local colon = line:find(": ", 1, true)
    return colon and colon + 1 or 0
  end
  local out = {}
  for _, s in ipairs(completions[buf] or {}) do
    if vim.startswith(s, base) then
      out[#out + 1] = s
    end
  end
  return out
end

---Submit a form: its values to on_submit, then it closes.
local function submit(dlg)
  local values = M.form_values(dlg)
  M.close(dlg)
  if dlg.on_submit then
    dlg.on_submit(values)
  end
end

---The dialog's own actions, on its root: close, yank, press, submit; then the caller's.
local function listen(dlg, actions)
  dlg.doc.root:on("action", function(ev)
    local name = ev.detail.name
    ev:stop_propagation()
    if name == "close" then
      M.close(dlg)
    elseif name == "yank" then
      local text = table.concat(dlg.lines, "\n")
      vim.fn.setreg(ev.detail.register ~= "" and ev.detail.register or '"', text)
      if vim.fn.has("clipboard") == 1 then
        -- (pcall: no clipboard provider: the text is still yanked)
        pcall(vim.fn.setreg, "+", text)
      end
      M.close(dlg)
    elseif name == "focus_next" or name == "focus_prev" then
      local step = math.max(1, ev.detail.count or 0)
      require("dbdash.events").focus_move(dlg, name == "focus_next" and step or -step)
      M.draw(dlg)
    elseif name == "submit" and dlg.fields then
      submit(dlg)
    elseif name == "press" then
      local b = ev.target.tag == "button" and ev.target
      if b and b.attrs.name == "submit" and dlg.fields then
        return submit(dlg)
      end
      local fn = b and actions[b.attrs.name]
      if fn then
        fn(ev, dlg)
      end
      M.close(dlg)
    elseif actions[name] then
      actions[name](ev, dlg)
    end
  end)
end

---Map the keys of the dialog's sheets in its buffer: each an event at the cursor; where the
---sheets give it no action, Vim's own key.
local function map_keys(dlg)
  for _, lhs in ipairs(ck.lhs_list(dlg.doc.key_sheets)) do
    vim.keymap.set("n", lhs, function()
      local count, register = vim.v.count, vim.v.register
      if require("dbdash.events").key(dlg, lhs, { count = count, register = register }) == nil then
        vim.api.nvim_feedkeys((count > 0 and tostring(count) or "") .. vim.keycode(lhs), "n", false)
      end
    end, { buffer = dlg.buf, nowait = true, silent = true })
  end
end

---Open a dialog.
---@param o dbdash.DialogOpts
---@return dbdash.Dialog
function M.open(o)
  local dlg = {
    doc = document(o),
    lines = o.lines,
    hl = o.hl,
    hits = {},
    panels = {},
    on_close = o.on_close,
    fields = o.fields,
    on_submit = o.on_submit,
  }
  if o.fields then -- a form: a line per field, its label highlighted
    dlg.lines, dlg.hl = {}, {}
    for i, f in ipairs(o.fields) do
      dlg.lines[i] = prefix(f) .. M.field_text(f.value)
      dlg.hl[i] = { row = i - 1, col_s = 0, col_e = #prefix(f) - 1, group = "DbDashArgName" }
    end
  end
  dlg.buf = vim.api.nvim_create_buf(false, true)
  vim.bo[dlg.buf].bufhidden = "wipe"
  if o.markdown or o.filetype then
    M.set_filetype(dlg.buf, o.markdown and "markdown" or o.filetype)
  end
  M.draw(dlg)
  local lines = vim.api.nvim_buf_get_lines(dlg.buf, 0, -1, false)
  local width, height = size(lines, o)
  local opt = require("dbdash.options").current.dialog
  local cursor = o.at == "cursor"
  local enter = o.enter ~= false
  dlg.win = vim.api.nvim_open_win(dlg.buf, enter, {
    relative = cursor and "cursor" or "editor",
    width = width,
    height = height,
    row = cursor and 1 or math.floor((vim.o.lines - height) / 2) - 1,
    col = cursor and 0 or math.floor((vim.o.columns - width) / 2),
    style = "minimal",
    border = opt.border,
    title = o.title and (" " .. o.title .. " ") or nil,
    title_pos = o.title and "center" or nil,
    focusable = enter,
  })
  local wo = vim.wo[dlg.win]
  wo.wrap, wo.cursorline = false, enter and not o.markdown
  if o.markdown then
    wo.wrap, wo.linebreak, wo.breakindent = true, true, true
    wo.conceallevel, wo.concealcursor = 2, "n"
    -- Neovim ships the markdown parsers; the markdown syntax is the fallback.
    if not pcall(vim.treesitter.start, dlg.buf, "markdown") then
      vim.bo[dlg.buf].syntax = "markdown"
    end
  end
  listen(dlg, o.actions or {})
  map_keys(dlg)
  if o.complete and #o.complete > 0 then
    completions[dlg.buf] = o.complete
    vim.bo[dlg.buf].omnifunc = "v:lua.require'dbdash.view.dialog'.omnifunc"
    vim.api.nvim_create_autocmd("BufWipeout", {
      buffer = dlg.buf,
      once = true,
      callback = function(a)
        completions[a.buf] = nil
      end,
    })
  end
  if o.fields and enter then -- a form: the cursor at the end of its first value
    vim.api.nvim_win_set_cursor(dlg.win, { 1, math.max(0, #dlg.lines[1] - 1) })
    vim.keymap.set("i", "<C-s>", function()
      vim.cmd("stopinsert")
      submit(dlg)
    end, { buffer = dlg.buf, silent = true })
  end
  -- the first button is focused, the cursor on it (not in a form: on its first field)
  local first = not o.fields and dlg.doc.root.children[2].children[1]
  if first and enter then
    require("dbdash.events").move_to(dlg, first)
    M.draw(dlg)
  end
  vim.api.nvim_create_autocmd("CursorMoved", {
    buffer = dlg.buf,
    callback = function()
      local before = dlg.doc.focus
      require("dbdash.events").focus_cursor(dlg)
      if dlg.doc.focus ~= before then
        M.draw(dlg)
      end
    end,
  })
  vim.api.nvim_create_autocmd("WinLeave", {
    buffer = dlg.buf,
    once = true,
    callback = function()
      M.close(dlg)
    end,
  })
  return dlg
end

---An element's tooltip (the title of the datum at the cursor, a chart's point; else its
---`title` attribute, or its nearest ancestor's) in a dialog at the cursor; the cursor stays
---where it is, a move closes it. Nil when there is none.
---@param node dbdash.dom.Node
---@param datum dbdash.render.Datum?
---@return dbdash.Dialog?
function M.tooltip(node, datum)
  local title = datum and datum.title
  local n = node
  while not title and n do
    if type(n.attrs.title) == "string" and n.attrs.title ~= "" then
      title = n.attrs.title
    end
    n = n.parent
  end
  if not title then
    return nil
  end
  local dlg = M.open({
    lines = vim.split(title, "\n", { plain = true }),
    at = "cursor",
    enter = false,
  })
  local buf = vim.api.nvim_get_current_buf()
  vim.api.nvim_create_autocmd({ "CursorMoved", "BufLeave", "InsertEnter" }, {
    buffer = buf,
    once = true,
    callback = function()
      M.close(dlg)
    end,
  })
  return dlg
end

return M
