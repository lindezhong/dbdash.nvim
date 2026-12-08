-- Dialogs (ARCHITECTURE.md#events; HTML's <dialog>): a small document of its own drawn in a
-- float, with its sheet and its keys, as a dashboard has them:
--   dialog          the root (its actions: close, yank, focus_next, focus_prev)
--     body          the text: lines and highlights given, or Markdown
--     buttons       a row of them under the text
--       button[name] focusable (tabindex 0); <CR> presses it: its action, then it closes
-- A form (`fields`) is a line per field in a buffer one edits: only its values are text,
-- its labels inline virtual text before them and its buttons virtual lines under them
-- (their keys: <C-s> submits, q closes), so nothing but a value can be changed; a change
-- of the number of lines is taken back. <C-s> (Normal or Insert mode) or <CR> on the last
-- field gives the values to `on_submit` (<CR> on another: the next field). A value is a
-- line: \n a newline, \\ a backslash, \N alone NULL (as COPY writes them).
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

---The labels of a form's fields, "label: " each, as wide as the widest.
local function labels(fields)
  local w = 0
  for _, f in ipairs(fields) do
    w = math.max(w, W.width(f.label or f.name))
  end
  local out = {}
  for i, f in ipairs(fields) do
    local l = f.label or f.name
    out[i] = l .. ":" .. string.rep(" ", w - W.width(l) + 1)
  end
  return out
end

---A form's values as its buffer has them: a line each.
function M.form_values(dlg)
  local lines = vim.api.nvim_buf_get_lines(dlg.buf, 0, #dlg.fields, false)
  local out = {}
  for i, f in ipairs(dlg.fields) do
    out[f.name] = M.field_value(lines[i] or "")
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

-- the keys a form's buttons are pressed with (their virtual line tells them)
local FORM_KEYS = { submit = "<C-s>", close = "q" }

---A form's button as its virtual line shows it: "[ Save <C-s> ]".
local function form_button(b)
  local key = FORM_KEYS[b.attrs.name]
  return "[ " .. b.attrs.label .. (key and (" " .. key) or "") .. " ]"
end

---A form's labels and buttons: virtual text (its lines are its values only).
local function draw_form(dlg)
  vim.api.nvim_buf_clear_namespace(dlg.buf, M.ns, 0, -1)
  for i, l in ipairs(labels(dlg.fields)) do
    vim.api.nvim_buf_set_extmark(dlg.buf, M.ns, i - 1, 0, {
      virt_text = { { l, "DbDashArgName" } },
      virt_text_pos = "inline",
      right_gravity = false,
    })
  end
  local chunks = {}
  for i, b in ipairs(dlg.doc.root.children[2].children) do
    chunks[#chunks + 1] = { (i > 1 and "  " or ""), "Normal" }
    chunks[#chunks + 1] = { form_button(b), css.hl_of(b) or "DbDashMuted" }
  end
  if #chunks > 0 then
    vim.api.nvim_buf_set_extmark(dlg.buf, M.ns, #dlg.fields - 1, 0, {
      virt_lines = { { { "", "Normal" } }, chunks },
    })
  end
end

---Write the dialog's lines (the text, then its buttons) and highlights.
function M.draw(dlg)
  if dlg.closed or not vim.api.nvim_buf_is_valid(dlg.buf) then
    return
  end
  if dlg.fields then -- a form: its values are the buffer's, as typed
    if not dlg.drawn then
      vim.api.nvim_buf_set_lines(dlg.buf, 0, -1, false, dlg.lines)
      dlg.drawn = true
    end
    return draw_form(dlg)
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

-- the open forms by buffer (M.form_fields)
local forms = {}

---The lines a dialog shows: its buffer's; a form's with its labels before its values and
---its buttons' line under them (virtual text).
local function shown_lines(dlg)
  local lines = vim.api.nvim_buf_get_lines(dlg.buf, 0, -1, false)
  if dlg.fields then
    local ls = labels(dlg.fields)
    for i, l in ipairs(lines) do
      lines[i] = (ls[i] or "") .. l
    end
    local shown = vim.tbl_map(form_button, dlg.doc.root.children[2].children)
    if #shown > 0 then
      vim.list_extend(lines, { "", table.concat(shown, "  ") })
    end
  end
  return lines
end

---The fields of the form in `buf` (its lines are their values, in this order), or nil.
---@return { name: string, label: string? }[]?
function M.form_fields(buf)
  local dlg = forms[buf]
  return dlg and dlg.fields
end

---Close a dialog.
function M.close(dlg)
  if dlg.closed then
    return
  end
  dlg.closed = true
  forms[dlg.buf] = nil
  if vim.api.nvim_win_is_valid(dlg.win) then
    vim.api.nvim_win_close(dlg.win, true)
  end
  if dlg.on_close then
    dlg.on_close()
  end
end

-- each form buffer's suggestions (M.omnifunc)
local completions = {}

---'omnifunc' of a form: the suggestions that start with what is typed (the line's value).
function M.omnifunc(findstart, base)
  local buf = vim.api.nvim_get_current_buf()
  if findstart == 1 then
    return 0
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

---A form's keys and guards: the cursor at the end of its first value; <C-s> submits in
---Insert mode too, <CR> goes to the next field or (on the last) submits; a change that
---adds or deletes lines is taken back (a line per field, only values change).
local function form_keys(dlg)
  vim.api.nvim_win_set_cursor(dlg.win, { 1, math.max(0, #dlg.lines[1] - 1) })
  local opts = { buffer = dlg.buf, silent = true }
  vim.keymap.set("i", "<C-s>", function()
    vim.cmd("stopinsert")
    submit(dlg)
  end, opts)
  local function enter(insert)
    local row = vim.api.nvim_win_get_cursor(dlg.win)[1]
    if row >= #dlg.fields then
      if insert then
        vim.cmd("stopinsert")
      end
      return submit(dlg)
    end
    local next_line = vim.api.nvim_buf_get_lines(dlg.buf, row, row + 1, false)[1] or ""
    vim.api.nvim_win_set_cursor(dlg.win, { row + 1, #next_line })
  end
  vim.keymap.set("n", "<CR>", function()
    enter(false)
  end, opts)
  vim.keymap.set("i", "<CR>", function()
    enter(true)
  end, opts)
  local good, restoring = vim.api.nvim_buf_get_lines(dlg.buf, 0, -1, false), false
  vim.api.nvim_buf_attach(dlg.buf, false, {
    on_lines = function(_, buf)
      if restoring or dlg.closed then
        return dlg.closed
      end
      if vim.api.nvim_buf_line_count(buf) == #dlg.fields then
        good = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
        return
      end
      restoring = true
      vim.schedule(function()
        if vim.api.nvim_buf_is_valid(buf) then
          vim.api.nvim_buf_set_lines(buf, 0, -1, false, good)
          draw_form(dlg)
          require("dbdash.view.notifier").warn("a form has a line per field: only values change")
        end
        restoring = false
      end)
    end,
  })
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
  if o.fields then -- a form: a line per field, its value
    dlg.lines, dlg.hl = {}, {}
    for i, f in ipairs(o.fields) do
      dlg.lines[i] = M.field_text(f.value)
    end
  end
  dlg.buf = vim.api.nvim_create_buf(false, true)
  vim.bo[dlg.buf].bufhidden = "wipe"
  if o.markdown or o.filetype then
    M.set_filetype(dlg.buf, o.markdown and "markdown" or o.filetype)
  end
  M.draw(dlg)
  local width, height = size(shown_lines(dlg), o)
  if dlg.fields then
    forms[dlg.buf] = dlg
  end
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
  if o.fields and enter then
    form_keys(dlg)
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
