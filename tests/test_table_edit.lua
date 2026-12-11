-- Editing a table (write, a key column): i changes a cell's value as a form's field, o adds
-- a row in a form, dd deletes one. Each is written at once (write.autocommit); with
-- autocommit: false they are staged
-- (cell.dirty, row.new, row.deleted; u undoes one) until <C-s> writes them in one
-- transaction, the panel's refreshes held meanwhile (r asks whether to discard them). An
-- error stays on its row; a row is found by what was read when staged.
local sched = require("dbdash.dashboard")
local eq = MiniTest.expect.equality

local dir, db
local T = MiniTest.new_set({
  hooks = {
    pre_case = function()
      dir = vim.fs.normalize(vim.fn.tempname())
      vim.fn.mkdir(dir, "p")
      db = dir .. "/data.db"
      require("dbdash").setup({ lua = { confirm = false } })
      vim.cmd("runtime plugin/dbdash.lua")
    end,
    post_case = function()
      for _, d in ipairs(sched.list()) do
        sched.stop(d.path)
      end
      vim.cmd("silent! only")
      require("dbdash").setup({})
    end,
  },
})

local function exec(sql)
  local err, done
  require("dbdash.db.write").commit(
    "sqlite:///" .. db,
    { { op = "exec", stmt = sql } },
    { options = { create = true } },
    function(e)
      err, done = e, true
    end
  )
  vim.wait(5000, function()
    return done
  end, 5)
  assert(not err, tostring(err))
end

local function settled(d)
  local p = d.panels[1]
  vim.wait(5000, function()
    return (p.state.result ~= nil or p.state.error ~= nil) and not p.running and not p.state.writing
  end, 10)
  require("dbdash.view.dashboard").redraw(d)
end

local function start(extra, autocommit, show, confirm)
  exec("CREATE TABLE items (id INTEGER PRIMARY KEY, name TEXT NOT NULL, qty INTEGER)")
  exec("INSERT INTO items VALUES (1, 'apple', 3), (2, 'pear', 5), (3, 'plum', NULL)")
  local path = dir .. "/board.yaml"
  vim.fn.writefile({
    "title: Items",
    ("database: { url: 'sqlite:///%s' }"):format(db),
    "query: { sql: 'SELECT id, name, qty FROM items ORDER BY id' }",
    "columns: { id: { key: true }, name: {}, qty: {} }",
    ("write: { table: items, autocommit: %s, confirm: %s }"):format(
      tostring(autocommit ~= false),
      tostring(confirm == true)
    ),
    "show: " .. (show or "{ title: Items }"),
    extra or "",
  }, path)
  require("dbdash.view.dashboard").start(path, {})
  local d = assert(sched.get(sched.normalize(path)))
  settled(d)
  return d
end

---The cursor on the first hit of `tag` (and `text`, or a function of the node).
local function goto_node(d, tag, text)
  local h
  for _, x in ipairs(d.hits) do
    local hit = text == nil or x.node.text == text
    if type(text) == "function" then
      hit = text(x.node)
    end
    if x.node.tag == tag and hit then
      h = x
      break
    end
  end
  assert(h, "no " .. tag .. " " .. tostring(text))
  vim.api.nvim_set_current_win(vim.fn.bufwinid(d.buf))
  local line = vim.api.nvim_buf_get_lines(d.buf, h.row_s, h.row_s + 1, false)[1]
  local col = 0
  for k = 0, vim.fn.strchars(line) do
    local c = vim.fn.byteidx(line, k)
    if vim.fn.strdisplaywidth(line:sub(1, c)) >= h.x + 1 then
      col = c
      break
    end
  end
  vim.api.nvim_win_set_cursor(0, { h.row_s + 1, col })
  return h.node
end

local function keys(k)
  vim.api.nvim_feedkeys(vim.keycode(k), "xt", false)
end

---Wait for a form's dialog (i opens it once its field's default is evaluated).
local function wait_form()
  local dialog = require("dbdash.view.dialog")
  vim.wait(2000, function()
    return dialog.form_fields(vim.api.nvim_get_current_buf()) ~= nil
  end, 5)
end

---The form's lines (the float the cursor is in).
local function form()
  wait_form()
  return vim.api.nvim_buf_get_lines(0, 0, -1, false)
end

---Set a form's fields (as typed) and submit it.
local function submit(fields)
  wait_form()
  local dialog = require("dbdash.view.dialog")
  local buf = vim.api.nvim_get_current_buf()
  for _, f in ipairs(assert(dialog.form_fields(buf))) do
    if fields[f.name] then
      dialog.set_field(buf, f.name, fields[f.name])
    end
  end
  keys("<C-s>")
end

---Give a new row's fields (o's form: i on each, its value typed) and add it (<C-s>).
local function add_row(fields)
  local rf = require("dbdash.view.row_form")
  local st
  vim.wait(2000, function()
    st = rf.state(vim.api.nvim_get_current_buf())
    return st ~= nil
  end, 5)
  assert(st, "no row form")
  local win = vim.api.nvim_get_current_win()
  for _, it in ipairs(st.items) do
    local text = fields[it.name]
    if text then
      vim.api.nvim_win_set_cursor(win, { st.rows[it.name] + 1, 0 })
      keys("i")
      submit({ [it.name] = text })
      vim.wait(1000, function()
        return vim.api.nvim_get_current_win() == win
      end, 5)
    end
  end
  keys("<C-s>")
end

local function rows_in_db()
  local out, rs = {}, nil
  require("dbdash.db").query(
    "sqlite:///" .. db,
    "SELECT id, name, qty FROM items ORDER BY id",
    {},
    function(err, r)
      assert(not err, tostring(err))
      rs = r
    end
  )
  vim.wait(5000, function()
    return rs ~= nil
  end, 5)
  ---@cast rs dbdash.db.ResultSet
  for i, r in ipairs(rs.rows) do
    out[i] = table.concat(vim.tbl_map(tostring, r), " ")
  end
  return out
end

local function classes(d, tag)
  local out = {}
  for _, h in ipairs(d.hits) do
    if h.node.tag == tag then
      for _, c in ipairs(h.node.classes or {}) do
        out[c] = (out[c] or 0) + 1
      end
    end
  end
  return out
end

---Wait for the panel's write and the query after it.
local function written(d, before)
  local p = d.panels[1]
  vim.wait(5000, function()
    return p.state.run ~= before and not p.running and not p.state.writing
  end, 10)
  settled(d)
end

T["each change is written at once (autocommit); a failed one shows on its row"] = function()
  local d = start()
  local p = d.panels[1]
  goto_node(d, "cell", "pear")
  keys("i")
  eq(form()[1], "pear")
  local before = p.state.run
  submit({ name = "quince" })
  written(d, before)
  eq(rows_in_db(), { "1 apple 3", "2 quince 5", "3 plum vim.NIL" })
  eq(p.edits, nil)
  -- o: a row added at once; dd: deleted at once
  keys("o")
  before = p.state.run
  add_row({ name = "fig", qty = "7" })
  written(d, before)
  goto_node(d, "cell", "plum")
  before = p.state.run
  keys("dd")
  written(d, before)
  eq(rows_in_db(), { "1 apple 3", "2 quince 5", "4 fig 7" })
  -- no staging keys: u and <C-s> are Vim's
  local ev = require("dbdash.events")
  eq({ ev.key(d, "u"), ev.key(d, "<C-s>") }, { nil, nil })
  -- a NULL name breaks NOT NULL: nothing written, the error on its row
  goto_node(d, "cell", "apple")
  keys("i")
  before = p.state.run
  submit({ name = "" }) -- (empty: NULL)
  written(d, before)
  eq(rows_in_db()[1], "1 apple 3")
  eq(p.edits.errors["1"] ~= nil, true)
  eq(next(p.edits.cells), nil)
  eq(classes(d, "row").error, 1)
end

---The float the cursor goes to (a dialog), its lines; nil when none opens.
local function float_lines()
  vim.wait(1000, function()
    return vim.api.nvim_win_get_config(0).relative ~= ""
  end, 10)
  if vim.api.nvim_win_get_config(0).relative == "" then
    return nil
  end
  return vim.api.nvim_buf_get_lines(0, 0, -1, false)
end

T["edit.confirm: a write shows what it runs first, at once or at <C-s>; Cancel"] = function()
  local d = start(nil, true, nil, true)
  local p = d.panels[1]
  -- at once: the change's statement and values; q drops the change
  goto_node(d, "cell", "pear")
  keys("i")
  submit({ name = "quince" })
  local lines = assert(float_lines())
  eq(table.concat(lines, "\n"):find("UPDATE", 1, true) ~= nil, true)
  eq(table.concat(lines, "\n"):find("'quince'", 1, true) ~= nil, true)
  keys("q")
  settled(d)
  eq(rows_in_db()[2], "2 pear 5")
  eq(p.edits == nil or next(p.edits.cells) == nil, true)
  -- <CR> on Write (the first button): written
  goto_node(d, "cell", "pear")
  keys("i")
  submit({ name = "quince" })
  assert(float_lines())
  local before = p.state.run
  keys("<CR>")
  written(d, before)
  eq(rows_in_db()[2], "2 quince 5")
  sched.stop(d.path)
  exec("DROP TABLE items")
  -- staged: <C-s> asks; Cancel keeps them staged
  d = start(nil, false, nil, true)
  p = d.panels[1]
  goto_node(d, "cell", "apple")
  keys("i")
  submit({ name = "kiwi" })
  settled(d)
  eq(float_lines(), nil) -- (staged: nothing written, nothing asked)
  vim.api.nvim_set_current_win(vim.fn.bufwinid(d.buf))
  keys("<C-s>")
  assert(float_lines())
  keys("q")
  settled(d)
  eq(p.edits.cells["1"], { name = "kiwi" })
  vim.api.nvim_set_current_win(vim.fn.bufwinid(d.buf))
  keys("<C-s>")
  assert(float_lines())
  before = p.state.run
  keys("<CR>")
  written(d, before)
  eq(rows_in_db()[1], "1 kiwi 3")
  eq(p.edits, nil)
end

T["autocommit: false: e, o, dd are staged; u undoes; <C-s> writes them in one transaction"] = function()
  local d = start(nil, false)
  local p = d.panels[1]
  -- i on a cell: a form with its value; staged, .dirty
  goto_node(d, "cell", "pear")
  keys("i")
  submit({ name = "quince" })
  settled(d)
  eq(p.edits.cells["2"], { name = "quince" })
  eq(classes(d, "cell").dirty, 1)
  -- dd on a row: .deleted (and dd again: not)
  goto_node(d, "cell", "plum")
  keys("dd")
  settled(d)
  eq(p.edits.deleted["3"], true)
  -- o: a form, a field per column; empty: not given
  keys("o")
  add_row({ name = "fig", qty = "7" })
  settled(d)
  eq(p.edits.new[1].values, { id = vim.NIL, name = "fig", qty = 7 })
  eq(classes(d, "row").new, 1)
  eq(classes(d, "row").deleted, 1)
  -- u on a staged cell, then again e: staged again
  goto_node(d, "cell", "quince")
  keys("u")
  settled(d)
  eq(p.edits.cells["2"], nil)
  goto_node(d, "cell", "pear")
  keys("i")
  submit({ name = "quince" })
  settled(d)
  -- <C-s>: written at once, no preview
  local before = p.state.run
  keys("<C-s>")
  written(d, before)
  eq(rows_in_db(), { "1 apple 3", "2 quince 5", "3 fig 7" }) -- (the deleted id taken again)
  eq(p.edits, nil)
end

T["autocommit: false: an error stays on its row and nothing is written"] = function()
  local d = start(nil, false)
  local p = d.panels[1]
  goto_node(d, "cell", "apple")
  keys("i")
  submit({ name = "avocado" })
  settled(d)
  goto_node(d, "cell", "pear")
  keys("i")
  submit({ name = "" }) -- (empty: NULL)
  settled(d)
  local before = p.state.run
  keys("<C-s>")
  written(d, before)
  eq(rows_in_db(), { "1 apple 3", "2 pear 5", "3 plum vim.NIL" })
  eq(p.edits.errors["2"] ~= nil, true)
  eq(p.edits.errors["1"], nil)
  eq(p.edits.cells["1"], { name = "avocado" }) -- (still staged)
  eq(classes(d, "row").error, 1)
  eq(classes(d, "cell").error, 1) -- its changed cell
end

T["staged rows are found by what was read: a change made since elsewhere is a conflict"] = function()
  local d = start(nil, false)
  local p = d.panels[1]
  goto_node(d, "cell", "pear")
  keys("i")
  submit({ name = "quince" })
  settled(d)
  exec("UPDATE items SET name = 'nashi' WHERE id = 2") -- (elsewhere)
  local before = p.state.run
  vim.api.nvim_set_current_win(vim.fn.bufwinid(d.buf))
  keys("<C-s>")
  vim.wait(5000, function()
    return not p.state.writing and p.edits ~= nil and next(p.edits.errors) ~= nil
  end, 10)
  -- nothing overwritten: the change made elsewhere stays; the change stays staged
  eq(rows_in_db(), { "1 apple 3", "2 nashi 5", "3 plum vim.NIL" })
  eq(p.edits.errors["2"] ~= nil, true)
  eq(p.edits.cells["2"], { name = "quince" })
  eq(p.state.run, before) -- (still held: not queried again)
end

---Events of the dashboard's bus, in order, as "type arg".
local function record(d, types)
  local seen = {}
  for _, t in ipairs(types) do
    d.events:on(t, function(_, a)
      seen[#seen + 1] = t .. " " .. tostring(a)
    end)
  end
  return seen
end

T["staging holds the panel's refreshes (table:staged -> panel:hold); undone, it refreshes"] = function()
  local d = start(nil, false, "{ title: Items, interval: 1s }")
  local p = d.panels[1]
  local seen = record(d, { "table:staged", "panel:hold", "panel:release" })
  goto_node(d, "cell", "pear")
  keys("i")
  submit({ name = "quince" })
  settled(d)
  table.sort(seen) -- (panel:hold is emitted in table:staged's listener: before it is seen)
  eq(seen, { "panel:hold staged", "table:staged 1" })
  eq(p.state.held, "staged")
  eq(p.state.fetching, false)
  local before = p.state.run
  vim.wait(1600, function()
    return p.state.run ~= before
  end, 20)
  eq(p.state.run, before) -- (the interval passed: no query)
  local status = vim.api.nvim_buf_get_extmarks(d.buf, -1, 0, -1, { details = true })
  local texts = {}
  for _, m in ipairs(status) do
    for _, c in ipairs(m[4].virt_text or {}) do
      texts[#texts + 1] = c[1]
    end
  end
  eq(table.concat(texts, "|"):find("held: staged", 1, true) ~= nil, true)
  -- u undoes the last change: released, and the refresh it missed runs at once
  goto_node(d, "cell", "quince")
  keys("u")
  written(d, before)
  table.sort(seen)
  eq(seen, { "panel:hold staged", "panel:release staged", "table:staged 0", "table:staged 1" })
  eq(p.state.held, nil)
  eq(p.state.run ~= before, true)
end

T["a panel only knows panel:hold / panel:release: held, no tick queries; released, it does"] = function()
  local d = start(nil, nil, "{ title: Items, interval: 1s }")
  local p = d.panels[1]
  p:emit("panel:hold", "test")
  local before = p.state.run
  vim.wait(1600, function()
    return p.state.run ~= before
  end, 20)
  eq(p.state.run, before)
  p:restart("written") -- (another panel's write: held quietly, missed)
  eq(p.state.run, before)
  p:emit("panel:release", "test")
  vim.wait(3000, function()
    return p.state.run ~= before
  end, 20)
  eq(p.state.run ~= before, true)
end

T["r while changes are staged asks: Keep holds them (<C-s> then refreshes), Discard drops"] = function()
  local d = start(nil, false)
  local p = d.panels[1]
  goto_node(d, "cell", "pear")
  keys("i")
  submit({ name = "quince" })
  settled(d)
  local before = p.state.run
  vim.api.nvim_set_current_win(vim.fn.bufwinid(d.buf))
  keys("r")
  vim.wait(1000, function()
    return vim.api.nvim_win_get_config(0).relative ~= ""
  end, 10)
  eq(vim.api.nvim_buf_get_lines(0, 0, 1, false), { "Items: 1 staged change" })
  keys("q") -- Keep
  eq(p.edits.cells["2"], { name = "quince" })
  eq(p.state.run, before)
  -- <C-s>: written, then the refresh it missed
  vim.api.nvim_set_current_win(vim.fn.bufwinid(d.buf))
  keys("<C-s>")
  written(d, before)
  eq(rows_in_db(), { "1 apple 3", "2 quince 5", "3 plum vim.NIL" })
  eq(p.edits, nil)
  -- staged again, r, Discard: dropped, refreshed
  goto_node(d, "cell", "apple")
  keys("i")
  submit({ name = "kiwi" })
  settled(d)
  before = p.state.run
  vim.api.nvim_set_current_win(vim.fn.bufwinid(d.buf))
  keys("r")
  vim.wait(1000, function()
    return vim.api.nvim_win_get_config(0).relative ~= ""
  end, 10)
  keys("<CR>") -- Discard and refresh
  written(d, before)
  eq(p.edits, nil)
  eq(rows_in_db()[1], "1 apple 3")
end

T["an argument changed while changes are staged asks too"] = function()
  local d = start(nil, false)
  local p = d.panels[1]
  goto_node(d, "cell", "pear")
  keys("i")
  submit({ name = "quince" })
  settled(d)
  local asked = 0
  d.events:on("panel:refresh_blocked", function(_, reason)
    asked = asked + (reason == "args" and 1 or 0)
  end)
  d.events:emit("dashboard:args")
  eq(asked, 1)
  vim.wait(1000, function()
    return vim.api.nvim_win_get_config(0).relative ~= ""
  end, 10)
  local floats = vim.tbl_filter(function(w)
    return vim.api.nvim_win_get_config(w).relative ~= ""
  end, vim.api.nvim_list_wins())
  eq(#floats, 1)
  eq(vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(floats[1]), 0, 1, false), {
    "Items: 1 staged change",
  })
  vim.api.nvim_set_current_win(floats[1])
  keys("q")
  eq(p.edits.cells["2"], { name = "quince" })
end

T["a table without write: dd, u, <C-s> are Vim's (i: a note)"] = function()
  local d = start()
  d.panels[1].cfg.write = nil
  d.panels[1].cfg.show.write = nil
  d:commit()
  settled(d)
  goto_node(d, "cell", "pear")
  local ev = require("dbdash.events")
  for _, lhs in ipairs({ "dd", "u", "<C-s>" }) do
    eq({ lhs, ev.key(d, lhs) }, { lhs, nil })
  end
end

T["record: a row down the panel, its values cells (i edits one), its names headers"] = function()
  local d = start("style: { chart: { renderer: record } }")
  local text = table.concat(vim.api.nvim_buf_get_lines(d.buf, 0, -1, false), "\n")
  eq(text:find("─[ 2 ]─", 1, true) ~= nil, true)
  eq(text:find("name │ pear", 1, true) ~= nil, true)
  goto_node(d, "cell", "pear")
  eq(require("dbdash.events").at_cursor(d).text, "pear")
  keys("i")
  eq(form()[1], "pear")
  local before = d.panels[1].state.run
  submit({ name = "quince" })
  written(d, before)
  eq(rows_in_db()[2], "2 quince 5")
  text = table.concat(vim.api.nvim_buf_get_lines(d.buf, 0, -1, false), "\n")
  eq(text:find("name │ quince", 1, true) ~= nil, true)
  local h = goto_node(d, "header", "qty")
  eq(require("dbdash.events").at_cursor(d), h)
end

T["a form is typed as any buffer: in Insert mode, <CR> a newline, empty is NULL"] = function()
  local d = start(nil, false)
  local p = d.panels[1]
  local dialog = require("dbdash.view.dialog")
  goto_node(d, "cell", function(n) -- plum's qty: NULL
    return n.data and n.data.name == "qty" and n.data.value == vim.NIL
  end)
  keys("i")
  eq(form(), { "" }) -- NULL: an empty line, its placeholder virtual text
  local buf = vim.api.nvim_get_current_buf()
  local marks = vim.api.nvim_buf_get_extmarks(buf, -1, 0, -1, { details = true })
  local texts = {}
  for _, m in ipairs(marks) do
    for _, c in ipairs(m[4].virt_text or {}) do
      texts[#texts + 1] = c[1]
    end
  end
  eq(vim.tbl_contains(texts, "NULL"), true)
  keys("<C-s>") -- unchanged: stays NULL (nothing staged)
  settled(d)
  eq(p.edits, nil)
  -- a newline typed in Insert mode is the value's
  -- it opens in Insert mode at the end of the value: what is typed is the value's, <CR> a
  -- newline in it
  goto_node(d, "cell", "pear")
  keys("i")
  wait_form() -- (it opened in a callback: its startinsert! waits for the main loop)
  keys("A<CR>more")
  eq(form(), { "pear", "more" })
  eq(dialog.form_values(vim.api.nvim_get_current_buf()), { name = "pear\nmore" })
  keys("<CR>") -- Normal mode's <CR>: saved
  settled(d)
  eq(p.edits.cells["2"], { name = "pear\nmore" })
  -- emptied: NULL
  goto_node(d, "cell", "apple")
  keys("i")
  wait_form()
  dialog.set_field(vim.api.nvim_get_current_buf(), "name", "")
  keys("<C-s>")
  settled(d)
  eq(p.edits.cells["1"], { name = vim.NIL })
end

T["a preview: a handler's code, then the changes it gets; a source that cannot write: why"] = function()
  local preview = require("dbdash.view.edits").preview
  local op = { op = "update", table = "items", key = { id = 2 }, values = { name = "q" } }
  local lines, ft = preview({
    cfg = { write = { handler = "for _, c in ipairs(changes) do\n  print(c.op)\nend\n" } },
  }, { op })
  eq(ft, "lua")
  eq(lines, {
    "-- write.handler",
    "for _, c in ipairs(changes) do",
    "  print(c.op)",
    "end",
    "-- changes",
    vim.inspect(op, { newline = " ", indent = "" }),
  })
  local none, why = preview({
    cfg = { write = {}, database = { url = "lua://", type = "lua" } },
    query_opts = function()
      return {}
    end,
  }, { op })
  eq(none, nil)
  eq(why:find("cannot write", 1, true) ~= nil, true)
end

---A board of table `t` (made by `sql`): its columns and write as given.
local function board(sql, lines)
  for stmt in sql:gmatch("[^;]+") do
    if vim.trim(stmt) ~= "" then
      exec(stmt)
    end
  end
  local path = dir .. "/board2.yaml"
  vim.fn.writefile(
    vim.list_extend({ "title: T", ("database: { url: 'sqlite:///%s' }"):format(db) }, lines),
    path
  )
  require("dbdash.view.dashboard").start(path, {})
  local d = assert(sched.get(sched.normalize(path)))
  settled(d)
  return d
end

local function query_db(sql)
  local rs
  require("dbdash.db").query("sqlite:///" .. db, sql, {}, function(err, r)
    assert(not err, tostring(err))
    rs = r
  end)
  vim.wait(5000, function()
    return rs ~= nil
  end, 5)
  local out = {}
  for i, r in ipairs(rs.rows) do
    out[i] = table.concat(vim.tbl_map(tostring, r), " ")
  end
  return out
end

---What the notifier said last (its warnings).
local function warned(fn)
  local said
  local n = require("dbdash.view.notifier")
  local orig = n.warn
  n.warn = function(msg) ---@diagnostic disable-line: duplicate-set-field
    said = msg
  end
  local ok, err = pcall(fn)
  n.warn = orig
  assert(ok, err)
  return said
end

T["a key of two columns: a change touches its row only; key, readonly, unlisted columns do not change"] = function()
  local d = board(
    "CREATE TABLE m (a TEXT, b INTEGER, v TEXT, r TEXT, x TEXT, PRIMARY KEY (a, b));"
      .. "INSERT INTO m VALUES ('k', 1, 'one', 'r1', 'x1'), ('k', 2, 'two', 'r2', 'x2')",
    {
      "query: { sql: 'SELECT a, b, v, r, x FROM m ORDER BY b' }",
      "columns: { a: { key: true }, b: { key: true }, v: {}, r: { readonly: true } }",
      "write: { table: m }",
    }
  )
  local p = d.panels[1]
  eq(p.cfg.write.key, { "a", "b" })
  goto_node(d, "cell", "two")
  keys("i")
  local before = p.state.run
  submit({ v = "deux" })
  written(d, before)
  eq(query_db("SELECT a, b, v FROM m ORDER BY b"), { "k 1 one", "k 2 deux" })
  for text, why in pairs({
    k = "column a cannot change (it is a key)",
    r1 = "column r cannot change (readonly)",
    x1 = "column x cannot change (it is not in columns)",
  }) do
    goto_node(d, "cell", text)
    eq(
      warned(function()
        keys("i")
      end),
      why
    )
  end
  -- dd deletes that row only
  goto_node(d, "cell", "one")
  before = p.state.run
  keys("dd")
  written(d, before)
  eq(query_db("SELECT a, b, v FROM m ORDER BY b"), { "k 2 deux" })
end

T["i by field type: a select picks an option, a checkbox toggles, a number is checked"] = function()
  local d = board(
    "CREATE TABLE t (id INTEGER PRIMARY KEY, role TEXT, on_ INTEGER, n INTEGER);"
      .. "INSERT INTO t VALUES (1, 'viewer', 0, 5)",
    {
      "query: { sql: 'SELECT id, role, on_ = 1 AS on_, n FROM t' }",
      "columns:",
      "  id: { key: true }",
      "  role: { options: [admin, viewer] }",
      "  on_: { type: checkbox }",
      "  n: { min: 1 }",
      "write: { table: t, autocommit: false }",
    }
  )
  local p = d.panels[1]
  local ui = vim.ui.select
  local offered
  vim.ui.select = function(items, _, cb) ---@diagnostic disable-line: duplicate-set-field
    offered = vim.tbl_map(function(o)
      return o.value
    end, items)
    cb(items[1])
  end
  goto_node(d, "cell", "viewer")
  keys("i")
  vim.wait(1000, function()
    return offered ~= nil
  end, 5)
  vim.ui.select = ui
  eq(offered, { "admin", "viewer" })
  eq(p.edits.cells["1"], { role = "admin" })
  settled(d)
  goto_node(d, "cell", function(n)
    return n.data and n.data.name == "on_"
  end)
  keys("i")
  vim.wait(1000, function()
    return p.edits.cells["1"].on_ ~= nil
  end, 5)
  eq(p.edits.cells["1"].on_, true)
  settled(d)
  -- a number under its min: the dialog stays, its message after the field
  goto_node(d, "cell", function(n)
    return n.data and n.data.name == "n"
  end)
  keys("i")
  wait_form()
  local buf = vim.api.nvim_get_current_buf()
  require("dbdash.view.dialog").set_field(buf, "n", "0")
  keys("<C-s>")
  eq(vim.api.nvim_get_current_buf(), buf)
  local texts = {}
  for _, m in ipairs(vim.api.nvim_buf_get_extmarks(buf, -1, 0, -1, { details = true })) do
    for _, c in ipairs(m[4].virt_text or {}) do
      texts[#texts + 1] = c[1]
    end
  end
  eq(
    vim.iter(texts):any(function(t) ---@param t string
      return t:find("✗", 1, true) ~= nil
    end),
    true
  )
  require("dbdash.view.dialog").set_field(buf, "n", "12345678901234567890")
  keys("<C-s>")
  settled(d)
  eq(p.edits.cells["1"].n, "12345678901234567890") -- (past 2^53: its digits)
end

T["o: defaults filled (templates, Lua, the fields before), required blocks; hints"] = function()
  local d = board(
    "CREATE TABLE t (id INTEGER PRIMARY KEY, name TEXT, code TEXT, note TEXT, qty INTEGER);"
      .. "INSERT INTO t VALUES (1, 'a', 'c1', NULL, NULL)",
    {
      "query: { sql: 'SELECT id, name, code, note, qty FROM t' }",
      "columns:",
      "  id: { key: true }",
      "  name: { required: true }",
      "  code: { default: \"{% lua %}return 'n-' .. (fields.name or '?'){% endlua %}\" }",
      "  note: { placeholder: \"{{ 'say' }} something\" }",
      "  qty: { default: 7 }",
      "write: { table: t, autocommit: false }",
    }
  )
  local p = d.panels[1]
  local rf = require("dbdash.view.row_form")
  goto_node(d, "cell", "c1")
  keys("o")
  local st
  vim.wait(2000, function()
    st = rf.state(vim.api.nvim_get_current_buf())
    return st ~= nil
  end, 5)
  assert(st)
  eq(st.values.code, "n-?")
  eq(st.values.qty, 7)
  eq(st.hints.note, "say something")
  local text = table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "\n")
  eq(text:find("say something", 1, true) ~= nil, true) -- (its placeholder, muted)
  -- required and empty: not added, its message shows
  local said = warned(function()
    keys("<C-s>")
  end)
  eq(said, "not added: name")
  eq(rf.state(vim.api.nvim_get_current_buf()) ~= nil, true)
  eq(p.edits, nil)
  add_row({ name = "b" })
  settled(d)
  eq(p.edits.new[1].values.name, "b")
  eq(p.edits.new[1].values.code, "n-?")
  eq(p.edits.new[1].values.qty, 7)
  eq(p.edits.new[1].values.note, vim.NIL)
  -- a NULL cell: its hint is its default, its placeholder, else NULL
  local function hint_of(col)
    goto_node(d, "cell", function(n)
      return n.data and n.data.name == col and n.data.value == vim.NIL
    end)
    keys("i")
    wait_form()
    local out = {}
    for _, m in ipairs(vim.api.nvim_buf_get_extmarks(0, -1, 0, -1, { details = true })) do
      for _, c in ipairs(m[4].virt_text or {}) do
        out[#out + 1] = c[1]
      end
    end
    keys("<Esc>q")
    settled(d)
    return out
  end
  eq(vim.tbl_contains(hint_of("note"), "say something"), true)
  eq(vim.tbl_contains(hint_of("qty"), "7"), true)
end

T["a default's Lua sees the panel's store, args and the fields before it"] = function()
  local path = dir .. "/lua.yaml"
  vim.fn.writefile({
    "database: { url: 'lua://' }",
    "args: [{ name: who, default: ann }]",
    "query:",
    "  sql: |",
    "    store.items = store.items or { 1, 2, 3 }",
    "    return { columns = { { name = 'id', type = 'integer' },",
    "      { name = 'by', type = 'string' } }, rows = { { 1, 'x' } } }",
    "columns:",
    "  id: { key: true, default: \"{% lua %}return #store.items + 1{% endlua %}\" }",
    "  by: { default: \"{{ args.who }}-{{ fields.id }}\" }",
    "write: { handler: 'return {}' }",
  }, path)
  require("dbdash.view.dashboard").start(path, {})
  local d = assert(sched.get(sched.normalize(path)))
  settled(d)
  local p = d.panels[1]
  local C = require("dbdash.columns")
  local items = vim.tbl_map(C.item, C.resolve(p.cfg.columns, p.state.result))
  local out
  p:evaluate_async(items, {}, function(r)
    out = r
  end)
  vim.wait(5000, function()
    return out ~= nil
  end, 5)
  eq(out.errors, {})
  eq(out.defaults, { id = 4, by = "ann-4" })
end

return T
