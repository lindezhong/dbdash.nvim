-- Editing a table (show: edit): e changes a cell's value in a form, o adds a row, dd deletes
-- one, u undoes; they are staged (cell.dirty, row.new, row.deleted) until <C-s> shows what
-- they write and Write writes them in one transaction; an error stays on its row.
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

local function start(extra)
  exec("CREATE TABLE items (id INTEGER PRIMARY KEY, name TEXT NOT NULL, qty INTEGER)")
  exec("INSERT INTO items VALUES (1, 'apple', 3), (2, 'pear', 5), (3, 'plum', NULL)")
  local path = dir .. "/board.yaml"
  vim.fn.writefile({
    "title: Items",
    ("database: { url: 'sqlite:///%s' }"):format(db),
    "query: { sql: 'SELECT id, name, qty FROM items ORDER BY id' }",
    "edit: { table: items, key: id }",
    "show: { title: Items }",
    extra or "",
  }, path)
  require("dbdash.view.dashboard").start(path, {})
  local d = assert(sched.get(sched.normalize(path)))
  settled(d)
  return d
end

---The cursor on the first hit of `tag` (and `text`).
local function goto_node(d, tag, text)
  local h
  for _, x in ipairs(d.hits) do
    if x.node.tag == tag and (text == nil or x.node.text == text) then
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

---The form's lines (the float the cursor is in).
local function form()
  return vim.api.nvim_buf_get_lines(0, 0, -1, false)
end

---Set a form's field (its line) and submit it.
local function submit(fields)
  local lines = form()
  for i, l in ipairs(lines) do
    local label = l:match("^([^:]+): ")
    if label and fields[label] then
      vim.api.nvim_buf_set_lines(0, i - 1, i, false, { label .. ": " .. fields[label] })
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

T["e, o, dd are staged; <C-s> shows the SQL and Write writes it in one transaction"] = function()
  local d = start()
  local p = d.panels[1]
  -- e on a cell: a form with its value; staged, .dirty
  goto_node(d, "cell", "pear")
  keys("e")
  eq(form()[1], "name: pear")
  submit({ name = "quince" })
  settled(d)
  eq(p.edits.cells["2"], { name = "quince" })
  eq(classes(d, "cell").dirty, 1)
  -- dd on a row: .deleted (and dd again: not)
  goto_node(d, "cell", "plum")
  keys("dd")
  settled(d)
  eq(p.edits.deleted["3"], true)
  -- o: a form, a field per column; \N not given
  keys("o")
  eq(vim.list_slice(form(), 1, 3), { "id: \\N", "name: \\N", "qty: \\N" })
  submit({ name = "fig", qty = "7" })
  settled(d)
  eq(p.edits.new[1].values, { id = vim.NIL, name = "fig", qty = 7 })
  eq(classes(d, "row").new, 1)
  eq(classes(d, "row").deleted, 1)
  -- <C-s>: what is written, then Write
  goto_node(d, "cell", "apple")
  keys("<C-s>")
  local shown = table.concat(form(), "\n")
  eq(shown:find('UPDATE "items" SET "name" = ?', 1, true) ~= nil, true)
  eq(shown:find("-- values: 'quince', 2, 'pear'", 1, true) ~= nil, true)
  eq(shown:find('DELETE FROM "items"', 1, true) ~= nil, true)
  eq(shown:find('INSERT INTO "items"', 1, true) ~= nil, true)
  local before = p.state.run
  keys("<CR>") -- (the first button: Write)
  vim.wait(5000, function()
    return p.state.run ~= before and not p.running and not p.state.writing
  end, 10)
  settled(d)
  eq(rows_in_db(), { "1 apple 3", "2 quince 5", "3 fig 7" }) -- (the deleted id taken again)
  eq(p.edits, nil)
end

T["u undoes a cell; an error stays on its row and nothing is written"] = function()
  local d = start()
  local p = d.panels[1]
  goto_node(d, "cell", "apple")
  keys("e")
  submit({ name = "apricot" })
  settled(d)
  goto_node(d, "cell", "apricot")
  keys("u")
  settled(d)
  eq(p.edits, nil)
  -- a NULL name breaks NOT NULL: the whole transaction is rolled back
  goto_node(d, "cell", "apple")
  keys("e")
  submit({ name = "avocado" })
  settled(d)
  goto_node(d, "cell", "pear")
  keys("e")
  submit({ name = "\\N" })
  settled(d)
  goto_node(d, "cell", "avocado")
  keys("<C-s>")
  local before = p.state.run
  keys("<CR>")
  vim.wait(5000, function()
    return p.state.run ~= before and not p.running and not p.state.writing
  end, 10)
  settled(d)
  eq(rows_in_db(), { "1 apple 3", "2 pear 5", "3 plum vim.NIL" })
  eq(p.edits.errors["2"] ~= nil, true)
  eq(p.edits.errors["1"], nil)
  eq(classes(d, "row").error, 1)
  eq(classes(d, "cell").error, 1) -- its changed cell
end

T["a table without edit.key: dd, u, <C-s> are Vim's (e: the dashboard's export)"] = function()
  local d = start()
  d.panels[1].cfg.edit = nil
  d.panels[1].cfg.show.edit = nil
  d:commit()
  settled(d)
  goto_node(d, "cell", "pear")
  local ev = require("dbdash.events")
  for _, lhs in ipairs({ "dd", "u", "<C-s>" }) do
    eq({ lhs, ev.key(d, lhs) }, { lhs, nil })
  end
end

T["record: a row down the panel, its values cells (e edits one), its names headers"] = function()
  local d = start("style: { chart: { renderer: record } }")
  local text = table.concat(vim.api.nvim_buf_get_lines(d.buf, 0, -1, false), "\n")
  eq(text:find("─[ 2 ]─", 1, true) ~= nil, true)
  eq(text:find("name │ pear", 1, true) ~= nil, true)
  goto_node(d, "cell", "pear")
  eq(require("dbdash.events").at_cursor(d).text, "pear")
  keys("e")
  eq(form()[1], "name: pear")
  submit({ name = "quince" })
  settled(d)
  eq(d.panels[1].edits.cells["2"], { name = "quince" })
  text = table.concat(vim.api.nvim_buf_get_lines(d.buf, 0, -1, false), "\n")
  eq(text:find("name │ quince", 1, true) ~= nil, true)
  local h = goto_node(d, "header", "qty")
  eq(require("dbdash.events").at_cursor(d), h)
end

T["a form's line: \\N is NULL, \\n a newline, \\\\ a backslash"] = function()
  local dialog = require("dbdash.view.dialog")
  for _, v in ipairs({ "a\nb", "c:\\d", "\\N", "", "x" }) do
    eq(dialog.field_value(dialog.field_text(v)), v)
  end
  eq(dialog.field_text(vim.NIL), "\\N")
  eq(dialog.field_value("\\N"), vim.NIL)
  eq(dialog.field_text(12), "12")
end

return T
