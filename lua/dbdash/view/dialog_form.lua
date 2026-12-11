-- A dialog's form (view/dialog.lua `fields`; ARCHITECTURE.md#events): its buffer holds the
-- values only, typed as in any buffer. A field is the lines from its mark (an extmark at
-- the start of its first line) to the next field's: a value may have many lines (Insert
-- mode's <CR> is a newline). Its label is inline virtual text before its first line (blank
-- before the others, so values line up); an empty field shows its placeholder (NULL, a
-- default) after it, muted, as HTML's placeholder: nothing typed; what `validate` says of a
-- value after its last line (DiagnosticError). The buttons are a virtual
-- line under the last field. A change that loses a field (its only line deleted, joined
-- into another) is taken back. Keys: <CR> (Normal mode) and <C-s> (both modes) submit,
-- <Tab> / <S-Tab> (both modes) go to the next / previous field; it opens in Insert mode.
local W = require("dbdash.util.width")

local M = {}

M.ns = vim.api.nvim_create_namespace("dbdash_form") -- each field's mark
local DECO = vim.api.nvim_create_namespace("dbdash_form_deco") -- labels, placeholders, buttons

-- the keys a form's buttons are pressed with (their virtual line tells them)
local FORM_KEYS = { submit = "<C-s>", close = "q" }

---A value as text: as it is (newlines too); NULL (or nothing) empty.
---@return string
function M.text(v)
  if v == nil or v == vim.NIL then
    return ""
  elseif type(v) == "string" then
    return v
  end
  return require("dbdash.render.charts.table.content").value_text(v) or ""
end

---The labels of a form's fields, "label: " each, as wide as the widest; and that width.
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
  return out, w + 2
end

---A form's button as its virtual line shows it: "[ Save <C-s> ]".
function M.button(b)
  local key = FORM_KEYS[b.attrs.name]
  return "[ " .. b.attrs.label .. (key and (" " .. key) or "") .. " ]"
end

---The first rows (0-based) of the fields as their marks have them; nil when they no longer
---make a field each (a field's first line deleted: its mark invalid; a mark not at a
---line's start, not after the one before it).
---@return integer[]?
function M.rows(dlg)
  local rows = {}
  for i, id in ipairs(dlg.marks or {}) do
    local m = vim.api.nvim_buf_get_extmark_by_id(dlg.buf, M.ns, id, { details = true })
    local bad = not m[1]
      or (m[3] and m[3].invalid)
      or m[2] ~= 0
      or (i == 1 and m[1] ~= 0)
      or (i > 1 and m[1] <= rows[i - 1])
    if bad then
      return nil
    end
    rows[i] = m[1]
  end
  return rows
end

---Set the buffer's lines and a mark at each field's first line (`rows`).
local function put(dlg, lines, rows)
  vim.api.nvim_buf_set_lines(dlg.buf, 0, -1, false, lines)
  vim.api.nvim_buf_clear_namespace(dlg.buf, M.ns, 0, -1) -- (new marks: none invalid)
  dlg.marks = {}
  for i, r in ipairs(rows) do
    dlg.marks[i] = vim.api.nvim_buf_set_extmark(
      dlg.buf,
      M.ns,
      r,
      0,
      { right_gravity = false, invalidate = true }
    )
  end
end

---Fill the buffer with the fields' values, a mark at each one's first line.
function M.init(dlg)
  local lines, rows = {}, {}
  for i, f in ipairs(dlg.fields) do
    rows[i] = #lines
    vim.list_extend(lines, vim.split(M.text(f.value), "\n", { plain = true }))
  end
  put(dlg, lines, rows)
  dlg.good = { lines = lines, rows = rows }
end

---The values as the buffer has them: a field's lines joined with newlines; empty: NULL.
---@return table<string, any>
function M.values(dlg)
  local rows = M.rows(dlg) or dlg.good.rows
  local lines = vim.api.nvim_buf_get_lines(dlg.buf, 0, -1, false)
  local out = {}
  for i, f in ipairs(dlg.fields) do
    local s = table.concat(vim.list_slice(lines, rows[i] + 1, rows[i + 1] or #lines), "\n")
    out[f.name] = s == "" and vim.NIL or s
  end
  return out
end

---Set a field's value (its lines), as typing it would: its text replaced (the marks of the
---fields stay where they are).
function M.set(dlg, name, text)
  local rows = assert(M.rows(dlg))
  for i, f in ipairs(dlg.fields) do
    if f.name == name then
      local last = (rows[i + 1] or vim.api.nvim_buf_line_count(dlg.buf)) - 1
      local tail = vim.api.nvim_buf_get_lines(dlg.buf, last, last + 1, false)[1] or ""
      local lines = vim.split(text, "\n", { plain = true })
      vim.api.nvim_buf_set_text(dlg.buf, rows[i], 0, last, #tail, lines)
      return
    end
  end
  error("no field " .. name)
end

---The labels, the placeholders of empty fields and the buttons' line (virtual text).
---@param buttons dbdash.dom.Node[]
---@param hl_of fun(node: dbdash.dom.Node): string?
function M.draw(dlg, buttons, hl_of)
  vim.api.nvim_buf_clear_namespace(dlg.buf, DECO, 0, -1)
  local rows = M.rows(dlg)
  if not rows then
    return
  end
  local n = vim.api.nvim_buf_line_count(dlg.buf)
  local ls, w = labels(dlg.fields)
  local blank = string.rep(" ", w)
  for i, f in ipairs(dlg.fields) do
    local last = (rows[i + 1] or n) - 1
    for r = rows[i], last do
      local first = r == rows[i]
      vim.api.nvim_buf_set_extmark(dlg.buf, DECO, r, 0, {
        virt_text = { { first and ls[i] or blank, first and "DbDashArgName" or "Normal" } },
        virt_text_pos = "inline",
        right_gravity = false,
      })
    end
    local only = vim.api.nvim_buf_get_lines(dlg.buf, rows[i], rows[i] + 1, false)[1]
    if f.placeholder and last == rows[i] and only == "" then
      vim.api.nvim_buf_set_extmark(dlg.buf, DECO, rows[i], 0, {
        virt_text = { { f.placeholder, "DbDashNull" } },
        virt_text_pos = "eol",
      })
    end
    local err = dlg.errors and dlg.errors[f.name] -- (what `validate` said of it)
    if err then
      vim.api.nvim_buf_set_extmark(dlg.buf, DECO, last, 0, {
        virt_text = { { "  ✗ " .. err, "DiagnosticError" } },
        virt_text_pos = "eol",
      })
    end
  end
  local chunks = {}
  for i, b in ipairs(buttons) do
    chunks[#chunks + 1] = { (i > 1 and "  " or ""), "Normal" }
    chunks[#chunks + 1] = { M.button(b), hl_of(b) or "DbDashMuted" }
  end
  if #chunks > 0 then
    vim.api.nvim_buf_set_extmark(dlg.buf, DECO, n - 1, 0, {
      virt_lines = { { { "", "Normal" } }, chunks },
    })
  end
end

---The lines the form shows (its size): each line after its label (or its blank), the
---buttons' line under them.
function M.shown_lines(dlg, buttons)
  local lines = vim.api.nvim_buf_get_lines(dlg.buf, 0, -1, false)
  local rows = M.rows(dlg) or dlg.good.rows
  local ls, w = labels(dlg.fields)
  local out, k = {}, 0
  for r, l in ipairs(lines) do
    if rows[k + 1] == r - 1 then
      k = k + 1
      out[r] = ls[k] .. l .. ((l == "" and dlg.fields[k].placeholder) or "")
    else
      out[r] = string.rep(" ", w) .. l
    end
  end
  local shown = vim.tbl_map(M.button, buttons)
  if #shown > 0 then
    vim.list_extend(out, { "", table.concat(shown, "  ") })
  end
  return out
end

---The field the cursor is in (its index), by the rows of the fields.
local function field_at(rows, row)
  local k = 1
  for i, r in ipairs(rows) do
    if r <= row then
      k = i
    end
  end
  return k
end

---The form's keys and guard; the cursor at the end of its first field, in Insert mode.
---@param submit fun()
---@param redraw fun()
function M.keys(dlg, submit, redraw)
  local rows = assert(M.rows(dlg))
  local last = (rows[2] or vim.api.nvim_buf_line_count(dlg.buf)) - 1
  local line = vim.api.nvim_buf_get_lines(dlg.buf, last, last + 1, false)[1] or ""
  vim.api.nvim_win_set_cursor(dlg.win, { last + 1, #line })
  vim.cmd("startinsert!")
  local opts = { buffer = dlg.buf, silent = true }
  vim.keymap.set({ "n", "i" }, "<C-s>", function()
    vim.cmd("stopinsert")
    submit()
  end, opts)
  vim.keymap.set("n", "<CR>", submit, opts)
  local function go(step)
    local rs = M.rows(dlg)
    if not rs then
      return
    end
    local k = field_at(rs, vim.api.nvim_win_get_cursor(dlg.win)[1] - 1) + step
    k = ((k - 1) % #rs) + 1
    local l = vim.api.nvim_buf_get_lines(dlg.buf, rs[k], rs[k] + 1, false)[1] or ""
    local insert = vim.api.nvim_get_mode().mode:sub(1, 1) == "i"
    vim.api.nvim_win_set_cursor(dlg.win, { rs[k] + 1, insert and #l or math.max(0, #l - 1) })
  end
  vim.keymap.set({ "n", "i" }, "<Tab>", function()
    go(1)
  end, opts)
  vim.keymap.set({ "n", "i" }, "<S-Tab>", function()
    go(-1)
  end, opts)
  -- the guard: each change that keeps a field each is the good state (read at once: the
  -- buffer may change again before the loop runs); one that loses a field is taken back to
  -- the last good one (then, the buffer cannot change in on_lines)
  local restoring, scheduled = false, false
  vim.api.nvim_buf_attach(dlg.buf, false, {
    on_lines = function(_, buf)
      if dlg.closed then
        return true
      end
      if restoring then
        return
      end
      local now = M.rows(dlg)
      local lost = not (now and #now == #dlg.fields)
      if not lost then
        dlg.good = { lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false), rows = now }
      end
      if scheduled then
        return
      end
      scheduled = true
      vim.schedule(function()
        scheduled = false
        if dlg.closed or not vim.api.nvim_buf_is_valid(buf) then
          return
        end
        local back = M.rows(dlg)
        if not (back and #back == #dlg.fields) then
          restoring = true
          put(dlg, dlg.good.lines, dlg.good.rows)
          restoring = false
          require("dbdash.view.notifier").warn("a field lost its line: only values change")
        end
        redraw()
      end)
    end,
  })
end

return M
