-- Dialogs (view/dialog.lua): a document of their own in a float, its sheet and keys; and
-- tooltips: an element's `title` in a dialog at the cursor (gh).
local dialog = require("dbdash.view.dialog")
local sched = require("dbdash.dashboard")
local eq = MiniTest.expect.equality

local dir
local T = MiniTest.new_set({
  hooks = {
    pre_case = function()
      dir = vim.fs.normalize(vim.fn.tempname())
      vim.fn.mkdir(dir, "p")
      require("dbdash").setup({ lua = { confirm = false } })
      vim.cmd("runtime plugin/dbdash.lua")
    end,
    post_case = function()
      for _, w in ipairs(vim.api.nvim_list_wins()) do
        if vim.api.nvim_win_get_config(w).relative ~= "" then
          vim.api.nvim_win_close(w, true)
        end
      end
      for _, d in ipairs(sched.list()) do
        sched.stop(d.path)
      end
      vim.cmd("silent! only")
      require("dbdash").setup({})
    end,
  },
})

local function hl_at(buf, row, col)
  for _, m in ipairs(vim.api.nvim_buf_get_extmarks(buf, dialog.ns, 0, -1, { details = true })) do
    if m[2] == row and m[3] <= col and col < (m[4].end_col or 0) then
      return m[4].hl_group
    end
  end
end

T["buttons: the first focused, <Tab> moves, <CR> presses one (its action), then it closes"] = function()
  local pressed, closed
  local dlg = dialog.open({
    title = "Commit?",
    lines = { "UPDATE t SET a = 1" },
    buttons = { { name = "ok", label = "OK" }, { name = "cancel", label = "Cancel" } },
    actions = {
      ok = function(ev)
        pressed = { "ok", ev.target.attrs.label }
      end,
      cancel = function()
        pressed = { "cancel" }
      end,
    },
    on_close = function()
      closed = true
    end,
  })
  eq(vim.api.nvim_get_current_win(), dlg.win)
  eq(
    vim.api.nvim_buf_get_lines(dlg.buf, 0, -1, false),
    { "UPDATE t SET a = 1", "", "[ OK ]  [ Cancel ]" }
  )
  -- the focused button (:focus) is DbDashTitle, the other DbDashMuted
  eq(dlg.doc.focus.attrs.name, "ok")
  eq({ hl_at(dlg.buf, 2, 0), hl_at(dlg.buf, 2, 8) }, { "DbDashTitle", "DbDashMuted" })
  vim.api.nvim_feedkeys(vim.keycode("<Tab>"), "xt", false)
  eq(dlg.doc.focus.attrs.name, "cancel")
  eq(vim.api.nvim_win_get_cursor(dlg.win), { 3, 8 })
  eq({ hl_at(dlg.buf, 2, 0), hl_at(dlg.buf, 2, 8) }, { "DbDashMuted", "DbDashTitle" })
  vim.api.nvim_feedkeys(vim.keycode("<S-Tab><CR>"), "xt", false)
  eq(pressed, { "ok", "OK" })
  eq(closed, true)
  eq(vim.api.nvim_win_is_valid(dlg.win), false)
end

T["keys: the caller's sheet and actions; q closes; y yanks the text to the register"] = function()
  local got
  local dlg = dialog.open({
    lines = { "one", "two" },
    keys = { dialog = { x = "mine", q = false } },
    actions = {
      mine = function(ev, d)
        got = { ev.detail.count, d.lines[1] }
      end,
    },
  })
  vim.api.nvim_feedkeys("2x", "xt", false)
  eq(got, { 2, "one" })
  -- q is Vim's own here (turned off): it starts recording, the dialog stays
  vim.api.nvim_feedkeys("qaq", "xt", false)
  eq(vim.api.nvim_win_is_valid(dlg.win), true)
  vim.api.nvim_feedkeys('"by', "xt", false)
  eq(vim.fn.getreg("b"), "one\ntwo")
  eq(vim.api.nvim_win_is_valid(dlg.win), false)
end

---Start a config and draw it.
local function start(lines)
  local path = dir .. "/board.yaml"
  vim.fn.writefile(lines, path)
  require("dbdash.view.dashboard").start(path)
  local d = assert(sched.get(sched.normalize(path)), "dashboard did not start")
  vim.wait(5000, function()
    local p = d.panels[1]
    return (p.state.result ~= nil or p.state.error ~= nil) and not p.running
  end, 10)
  require("dbdash.view.dashboard").redraw(d)
  return d
end

local function cursor_on(d, text)
  for i, l in ipairs(vim.api.nvim_buf_get_lines(d.buf, 0, -1, false)) do
    local col = l:find(text, 1, true)
    if col then
      vim.api.nvim_set_current_win(vim.fn.bufwinid(d.buf))
      vim.api.nvim_win_set_cursor(0, { i, col - 1 })
      return
    end
  end
  error("no line shows " .. text)
end

local function floats()
  return vim.tbl_filter(function(w)
    return vim.api.nvim_win_get_config(w).relative ~= ""
  end, vim.api.nvim_list_wins())
end

T["gh: a table row's tooltip, its cells whole; the cursor stays, a move closes it"] = function()
  local d = start({
    "database: { url: 'sqlite:///:memory:' }",
    "query: { sql: \"SELECT 'alpha' AS name, 42 AS n\" }",
  })
  cursor_on(d, "alpha")
  local win = vim.api.nvim_get_current_win()
  vim.api.nvim_feedkeys("gh", "xt", false)
  eq(vim.api.nvim_get_current_win(), win)
  local f = floats()
  eq(#f, 1)
  eq(
    vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(f[1]), 0, -1, false),
    { "name: alpha", "n: 42" }
  )
  vim.api.nvim_win_set_cursor(0, { 1, 0 })
  vim.api.nvim_exec_autocmds("CursorMoved", { buffer = d.buf })
  eq(#floats(), 0)
end

T["gh: a text line's tooltip is the whole line; none where no element has a title"] = function()
  local long = ("word "):rep(60)
  local d = start({
    "title: Logs",
    "database: { url: 'sqlite:///:memory:' }",
    ("query: { sql: \"SELECT '%s' AS line\" }"):format(long),
    "show: { type: text }",
  })
  cursor_on(d, "word word")
  vim.api.nvim_feedkeys("gh", "xt", false)
  local f = floats()
  eq(#f, 1)
  eq(vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(f[1]), 0, -1, false), { long })
  vim.api.nvim_win_close(f[1], true)
  local notes = {}
  local real = vim.notify
  ---@diagnostic disable-next-line: duplicate-set-field (replaced for the test)
  vim.notify = function(msg)
    notes[#notes + 1] = msg
  end
  vim.api.nvim_win_set_cursor(0, { 1, 0 })
  vim.api.nvim_feedkeys("gh", "xt", false)
  vim.notify = real
  eq(notes, { "dbdash: no tooltip here" })
  eq(#floats(), 0)
end

---The virtual texts of a buffer (every namespace), in order: inline and end-of-line
---chunks' text, a virtual line's chunks joined.
local function virtual(buf)
  local out = {}
  for _, m in ipairs(vim.api.nvim_buf_get_extmarks(buf, -1, 0, -1, { details = true })) do
    if m[4].virt_text then
      out[#out + 1] = m[2] .. ":" .. m[4].virt_text[1][1]
    elseif m[4].virt_lines then
      local line = {}
      for _, c in ipairs(m[4].virt_lines[2]) do
        line[#line + 1] = c[1]
      end
      out[#out + 1] = m[2] .. ":" .. table.concat(line)
    end
  end
  return out
end

---Open a dialog from a key, as the dashboard's keys do (its Insert mode then starts), then
---type `keys`.
local function open_typed(opts, keys)
  local dlg
  vim.keymap.set("n", "<F12>", function()
    dlg = dialog.open(opts)
  end)
  vim.api.nvim_feedkeys(vim.keycode("<F12>" .. (keys or "")), "xt", false)
  vim.keymap.del("n", "<F12>")
  return dlg
end

T["a form: its buffer is its values; labels, placeholders and buttons virtual text"] = function()
  local got
  local opts = {
    title = "Edit",
    fields = {
      { name = "name", value = "pear" },
      { name = "qty", label = "Quantity", value = vim.NIL, placeholder = "NULL" },
    },
    buttons = { { name = "submit", label = "Save" }, { name = "close", label = "Cancel" } },
    on_submit = function(v)
      got = v
    end,
  }
  local dlg = dialog.open(opts)
  eq(vim.api.nvim_buf_get_lines(dlg.buf, 0, -1, false), { "pear", "" })
  eq(virtual(dlg.buf), {
    "0:name:     ",
    "1:Quantity: ",
    "1:NULL",
    "1:[ Save <C-s> ]  [ Cancel q ]",
  })
  eq(vim.api.nvim_win_get_height(dlg.win), 4) -- (the fields, a blank, the buttons)
  dialog.close(dlg)
  -- it opens in Insert mode at the end of the first value; <Tab> goes to the next field
  dlg = open_typed(opts, "s<Tab>7<Esc>")
  eq(vim.api.nvim_buf_get_lines(dlg.buf, 0, -1, false), { "pears", "7" })
  vim.wait(200, function() -- (redrawn after the change)
    return virtual(dlg.buf)[3] ~= "1:NULL"
  end, 10)
  eq(virtual(dlg.buf)[3], "1:[ Save <C-s> ]  [ Cancel q ]") -- (typed: no placeholder)
  -- Normal mode's <CR> submits
  vim.api.nvim_feedkeys(vim.keycode("<CR>"), "xt", false)
  eq(got, { name = "pears", qty = "7" })
  eq(dlg.closed, true)
end

T["a form: a value of many lines; a field that loses its line is taken back"] = function()
  local got
  local opts = {
    fields = {
      { name = "note", value = "one\ntwo" },
      { name = "due", value = "2026-12-10" },
    },
    buttons = { { name = "submit", label = "OK" }, { name = "close", label = "Cancel" } },
    on_submit = function(v)
      got = v
    end,
  }
  local dlg = dialog.open(opts)
  eq(vim.api.nvim_buf_get_lines(dlg.buf, 0, -1, false), { "one", "two", "2026-12-10" })
  eq(vim.list_slice(virtual(dlg.buf), 1, 3), { "0:note: ", "1:      ", "2:due:  " })
  dialog.close(dlg)
  -- Insert mode's <CR> (it opens at the end of the first field): a newline of that field
  dlg = open_typed(opts, "<CR>three<Esc>")
  eq(dialog.form_values(dlg.buf), { note = "one\ntwo\nthree", due = "2026-12-10" })
  -- dd on due's only line: taken back, a note
  local notes = {}
  local orig = vim.notify
  vim.notify = function(m)
    notes[#notes + 1] = m
  end
  vim.api.nvim_feedkeys("Gdd", "xt", false)
  vim.wait(200, function()
    return #notes > 0
  end, 10)
  vim.notify = orig
  eq(vim.api.nvim_buf_get_lines(dlg.buf, 0, -1, false), { "one", "two", "three", "2026-12-10" })
  eq(#notes, 1)
  -- emptied: NULL; <C-s> submits in Insert mode too
  dialog.set_field(dlg.buf, "due", "")
  vim.api.nvim_feedkeys(vim.keycode("ggA!<C-s>"), "xt", false)
  eq(got, { note = "one!\ntwo\nthree", due = vim.NIL })
end

return T
