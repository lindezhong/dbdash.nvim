-- The form chart type (show.type: form): fields filled in with keys, checked as HTML checks
-- them (:invalid), written by its buttons through the panel's database; a query fills them.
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

local function rows_in_db(sql)
  local rs
  require("dbdash.db").query("sqlite:///" .. db, sql, {}, function(err, r)
    assert(not err, tostring(err))
    rs = r
  end)
  vim.wait(5000, function()
    return rs ~= nil
  end, 5)
  ---@cast rs dbdash.db.ResultSet
  local out = {}
  for i, r in ipairs(rs.rows) do
    out[i] = table.concat(vim.tbl_map(tostring, r), " ")
  end
  return out
end

local function settled(d)
  for _, p in ipairs(d.panels) do
    vim.wait(5000, function()
      return (p.state.result ~= nil or p.state.error ~= nil)
        and not p.running
        and not p.state.writing
    end, 10)
  end
  require("dbdash.view.dashboard").redraw(d)
end

local function start(lines)
  exec("CREATE TABLE items (id INTEGER PRIMARY KEY, task TEXT NOT NULL, qty INTEGER, done INTEGER)")
  local path = dir .. "/board.yaml"
  vim.fn.writefile(
    vim.list_extend({ ("database: { url: 'sqlite:///%s' }"):format(db), "title: Items" }, lines),
    path
  )
  require("dbdash.view.dashboard").start(path, {})
  local d = assert(
    sched.get(sched.normalize(path)),
    vim.inspect(vim.api.nvim_exec2("messages", { output = true }).output)
  )
  settled(d)
  return d
end

---The cursor on the first hit of `tag` whose node `pred` takes.
local function goto_node(d, tag, pred)
  for _, h in ipairs(d.hits) do
    if h.node.tag == tag and (not pred or pred(h.node)) then
      vim.api.nvim_set_current_win(vim.fn.bufwinid(d.buf))
      vim.api.nvim_win_set_cursor(0, { h.row_s + 1, 0 })
      if h.x and h.x > 0 then
        local line = vim.api.nvim_get_current_line()
        vim.api.nvim_win_set_cursor(0, { h.row_s + 1, vim.fn.byteidx(line, h.x) })
      end
      return h.node
    end
  end
  error("no " .. tag)
end

local function named(name)
  return function(n)
    return n.attrs.name == name
  end
end

local function keys(k)
  vim.api.nvim_feedkeys(vim.keycode(k), "xt", false)
end

---Type a value into a field (<CR>: its dialog).
local function fill(d, name, text)
  goto_node(d, "field", named(name))
  keys("<CR>")
  vim.api.nvim_buf_set_lines(0, 0, 1, false, { text }) -- (its value: the line)
  keys("<C-s>")
  settled(d)
end

local function field(d, name)
  for _, h in ipairs(d.hits) do
    if h.node.tag == "field" and h.node.attrs.name == name then
      return h.node
    end
  end
end

local function buffer(d)
  return table.concat(vim.api.nvim_buf_get_lines(d.buf, 0, -1, false), "\n")
end

local FORM = {
  "write: { table: items }",
  "columns:",
  "  task: { label: Task, required: true, maxlength: 20 }",
  "  qty: { type: number, min: 1, step: 1, default: 1 }",
  "  done: { type: checkbox, label: Done, unchecked: 0 }",
  "show:",
  "  type: form",
  "  title: New item",
  "  fields:",
  "    - task",
  "    - qty",
  "    - done",
  "    - { name: total, type: output, value: '{{ fields.qty * 2 }}' }",
  "    - { type: button, label: Add, op: insert }",
  "    - { type: button, label: Clear, op: reset }",
}

T["a form without a query: fields, an invalid one, its output; Add inserts"] = function()
  local d = start(FORM)
  local p = d.panels[1]
  eq(p.state.error, nil)
  local text = buffer(d)
  eq(text:find("Task  │", 1, true) ~= nil, true)
  eq(text:find("[ Add ]  [ Clear ]", 1, true) ~= nil, true)
  eq(field(d, "task").attrs.validity, "invalid") -- required, empty
  -- <C-s>: not written while a field is invalid; the messages show
  goto_node(d, "field", named("qty"))
  keys("<C-s>")
  settled(d)
  eq(buffer(d):find("✗ required", 1, true) ~= nil, true)
  eq(rows_in_db("SELECT count(*) FROM items"), { "0" })
  fill(d, "task", "Write")
  fill(d, "qty", "0")
  eq(field(d, "qty").attrs.validity, "invalid")
  eq(buffer(d):find("✗ at least 1", 1, true) ~= nil, true)
  fill(d, "qty", "3")
  eq(buffer(d):find("total │ 6", 1, true) ~= nil, true)
  goto_node(d, "field", named("done"))
  keys("<Space>")
  settled(d)
  eq(field(d, "done").attrs.checked, "")
  goto_node(d, "button", function(n)
    return n.text == "Add"
  end)
  keys("<CR>")
  settled(d)
  eq(rows_in_db("SELECT task, qty, done FROM items"), { "Write 3 1" }) -- (SQLite: true is 1)
  -- the form again as it was; the status says what was written
  eq(field(d, "task").data.value, nil)
  eq(buffer(d):find("Add: 1 row", 1, true) ~= nil, true)
end

T["a query fills the fields; update and delete find the row by its key"] = function()
  local d = start({
    "query: { sql: 'SELECT id, task, qty FROM items WHERE id = 1' }",
    "columns:",
    "  id: { key: true, hidden: true }",
    "  task: { required: true }",
    "  qty: {}",
    "write: { table: items }",
    "show:",
    "  type: form",
    "  fields:",
    "    - id",
    "    - task",
    "    - qty",
    "    - { type: button, label: Save, op: update }",
    "    - { type: button, label: Delete, op: delete, confirm: true }",
  })
  exec("INSERT INTO items VALUES (1, 'old', 2, 0)")
  d.panels[1]:restart()
  settled(d)
  eq(field(d, "task").data.value, "old")
  fill(d, "task", "new")
  goto_node(d, "field", named("task"))
  keys("<C-s>") -- the first button that writes: Save
  settled(d)
  eq(rows_in_db("SELECT id, task, qty FROM items"), { "1 new 2" })
  eq(field(d, "task").data.value, "new") -- the query's row again
  -- a NOT NULL broken: the field it names says so, nothing written
  fill(d, "task", "")
  goto_node(d, "button", function(n)
    return n.text == "Save"
  end)
  keys("<CR>")
  settled(d)
  eq(field(d, "task").attrs.validity, "invalid") -- (required: not sent)
  -- Delete asks first (confirm): the statement, then Delete
  goto_node(d, "button", function(n)
    return n.text == "Delete"
  end)
  keys("<CR>")
  eq(
    table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "\n"):find("DELETE FROM", 1, true)
      ~= nil,
    true
  )
  keys("<CR>")
  settled(d)
  eq(rows_in_db("SELECT count(*) FROM items"), { "0" })
end

T["options from a query, again when a field it binds changes (a cascade)"] = function()
  exec("CREATE TABLE cities (country TEXT, city TEXT)")
  exec("INSERT INTO cities VALUES ('nor', 'Oslo'), ('nor', 'Bergen'), ('ita', 'Rome')")
  local d = start({
    "write: { table: items }",
    "columns:",
    "  country: { type: select, options: [nor, ita], default: nor } # (no: YAML's false)",
    "  task:",
    "    type: select",
    "    options: { query: 'SELECT city FROM cities WHERE country = ? ORDER BY city', params: [country] }",
    "show:",
    "  type: form",
    "  fields: [country, task]",
  })
  local p = d.panels[1]
  vim.wait(3000, function()
    return p.style.lookups and p.style.lookups.task ~= nil
  end, 10)
  settled(d)
  eq(p.style.lookups.task, { { "Bergen" }, { "Oslo" } })
  -- <Space> on country: the next option; the cities follow
  goto_node(d, "field", named("country"))
  keys("<Space>")
  vim.wait(3000, function()
    return p.style.lookups.task[1] and p.style.lookups.task[1][1] == "Rome"
  end, 10)
  eq(p.style.lookups.task, { { "Rome" } })
  settled(d)
  goto_node(d, "field", named("task"))
  keys("<Space>")
  settled(d)
  eq(field(d, "task").data.value, "Rome")
end

T["values written are suggested again"] = function()
  local d = start(FORM)
  local p = d.panels[1]
  fill(d, "task", "Water plants")
  goto_node(d, "field", named("qty"))
  keys("<C-s>")
  settled(d)
  eq(p.style.history.task, { "Water plants" })
  local it = field(d, "task").data.item
  eq(
    require("dbdash.render.charts.form.content").suggestions(it, p:show_config())[1].value,
    "Water plants"
  )
end

T["form { grid-template-columns: 2 }: fields side by side; tabindex orders <Tab>"] = function()
  local lines = vim.deepcopy(FORM)
  lines[#lines + 1] = "style: { form: { grid-template-columns: 2 } }"
  lines[4] = "  qty: { type: number, min: 1, step: 1, default: 1, tabindex: 1 }"
  local d = start(lines)
  local task, qty = field(d, "task"), field(d, "qty")
  local ht, hq
  for _, h in ipairs(d.hits) do
    if h.node == task then
      ht = h
    elseif h.node == qty then
      hq = h
    end
  end
  eq(ht.row_s, hq.row_s) -- one row
  eq(hq.x > ht.x, true)
  -- <Tab> from the top: qty first (tabindex 1), then the others as they come
  vim.api.nvim_set_current_win(vim.fn.bufwinid(d.buf))
  vim.api.nvim_win_set_cursor(0, { 1, 0 })
  keys("<Tab>")
  eq(require("dbdash.events").at_cursor(d), qty)
end

-- the buttons of a panel's title line (show.buttons): any chart's, pressed as a form's
local TITLE_BUTTONS = {
  "query: { sql: 'SELECT id, task FROM items ORDER BY id' }",
  "show:",
  "  title: Items",
  "  buttons:",
  "    - { label: Clean, op: exec, stmt: 'DELETE FROM items WHERE done = 1' }",
  "    - { label: Again, action: refresh, accesskey: gR }",
}

T["title line buttons: drawn after the title, <CR> presses one, accesskey too"] = function()
  local d = start(TITLE_BUTTONS)
  exec("INSERT INTO items (task, qty, done) VALUES ('a', 1, 1), ('b', 1, 0)")
  local p = d.panels[1]
  eq(buffer(d):find("Items [ Clean ] [ Again ]", 1, true) ~= nil, true)
  -- accesskey: the refresh button pressed (the rows inserted show)
  vim.api.nvim_set_current_win(vim.fn.bufwinid(d.buf))
  keys("gR")
  settled(d)
  eq(p.state.result.row_count, 2)
  -- <CR> on Clean: its statement runs
  goto_node(d, "button", function(n)
    return n.attrs.label == "Clean"
  end)
  eq(require("dbdash.events").at_cursor(d).attrs.label, "Clean")
  keys("<CR>")
  settled(d)
  eq(rows_in_db("SELECT task FROM items"), { "b" })
end

T["title line buttons in a border's title are where they are drawn"] = function()
  local lines = vim.deepcopy(TITLE_BUTTONS)
  lines[#lines + 1] = "style: { panel: { border: single } }"
  local d = start(lines)
  local top = vim.api.nvim_buf_get_lines(d.buf, 0, -1, false)
  local h
  for _, x in ipairs(d.hits) do
    if x.node.tag == "button" and x.node.attrs.label == "Again" then
      h = x
    end
  end
  local line = top[h.row_s + 1]
  local cells = vim.fn.strcharpart(line, h.x, h.width) -- (one cell a character here)
  eq(cells, "[ Again ]")
end

T["title line buttons: a write without a form, an unknown action are config errors"] = function()
  local path = dir .. "/bad.yaml"
  local function err(button)
    vim.fn.writefile({
      ("database: { url: 'sqlite:///%s' }"):format(db),
      "query: { sql: SELECT 1 }",
      "show: { buttons: [ " .. button .. " ] }",
    }, path)
    local _, e = require("dbdash.config").load(path)
    return tostring(e)
  end
  eq(err("{ op: insert }"):find("insert is a form's") ~= nil, true)
  eq(err("{ action: nope }"):find("refresh, reset, show_args, show_sql, not nope") ~= nil, true)
  eq(err("{ label: x }"):find("a button has an op") ~= nil, true)
end

T["spec: a field is a column; unknown columns, options, a button without an op are errors"] = function()
  local spec = require("dbdash.render.charts.form.spec")
  local columns = require("dbdash.columns")
  local function defs(raw)
    local map = require("dbdash.util.map")
    local m = map.new()
    for _, kv in ipairs(raw) do
      map.set(m, kv[1], kv[2])
    end
    return columns.validate(m, "columns", "form", {})
  end
  local function err(fields, cols)
    local ok, e = pcall(spec.items, { fields = fields, columns = defs(cols or {}) })
    return not ok and e or nil
  end
  eq(err({ "a" }), "show.fields[1]: no column 'a': a field is a column (columns.a: {})")
  eq(
    err({ { name = "a", type = "text" } }),
    "show.fields[1]: a field is a column's name; its definition goes in columns (columns.a: { ... })"
  )
  local _, ce = pcall(defs, { { "a", { type = "select" } } }) -- (the columns' check)
  eq(ce, { path = "columns.a.options", message = "a select has options" })
  eq(err({ { type = "button", label = "x" } }) ~= nil, true)
  eq(err({ "a", "a" }, { { "a", {} } }), "show.fields[2]: 'a' is the name of another field")
  local items = spec.items({
    fields = { { type = "fieldset", legend = "L", fields = { "x" } } },
    columns = defs({
      {
        "x",
        {
          type = "radio",
          options = { "a", { group = "g", options = { { value = 1, label = "one" } } } },
        },
      },
    }),
  })
  eq(
    items[1].fields[1].options,
    { { value = "a", label = "a" }, { value = 1, label = "one", group = "g" } }
  )
  -- without show.fields: a field per column, then Add (with write)
  local auto = spec.items({
    columns = defs({ { "x", {} }, { "y", { hidden = true } } }),
    write = { table = "t" },
  })
  eq(
    vim.tbl_map(function(it)
      return it.name or it.label
    end, auto),
    { "x", "y", "Add" }
  )
end

T["defaults: templates evaluated (again after a reset); empty: default, placeholder, NULL"] = function()
  local d = start({
    "write: { table: items }",
    "args: [{ name: who, default: ann }]",
    "columns:",
    '  task: { default: "{{ args.who }}\'s task" }',
    "  qty: { type: number, placeholder: \"{{ 'how many' }}\" }",
    "  done: { type: text, placeholder: later, default: 0 }",
    "  id: {}",
    "show:",
    "  type: form",
  })
  local p = d.panels[1]
  vim.wait(3000, function()
    return p.style.defaults ~= nil
  end, 10)
  settled(d)
  eq(field(d, "task").data.value, "ann's task")
  local text = buffer(d)
  eq(text:find("how many", 1, true) ~= nil, true) -- qty: its placeholder
  eq(text:find("NULL", 1, true) ~= nil, true) -- id: nothing else
  eq(text:find("[ Add ]", 1, true) ~= nil, true) -- (no show.fields: a button of its own)
  -- emptied, a field shows its default before its placeholder
  fill(d, "done", "")
  eq(field(d, "done").data.value, vim.NIL)
  eq(buffer(d):find("later", 1, true), nil)
  -- <C-r>: the defaults are evaluated again
  require("dbdash.commands").set_panel_args(d, p, { who = "bo" })
  settled(d)
  goto_node(d, "field", named("task"))
  keys("<C-r>")
  vim.wait(3000, function()
    return p.style.defaults ~= nil and p.style.defaults.task == "bo's task"
  end, 10)
  settled(d)
  eq(field(d, "task").data.value, "bo's task")
end

T["values: parsed by type, checked as HTML checks them, encoded into documents"] = function()
  local V = require("dbdash.render.charts.form.values")
  local function it(t, raw)
    raw = raw or {}
    return { type = t, raw = raw, name = raw.name or "x" }
  end
  eq(V.parse(it("number"), "4.5"), 4.5)
  eq(V.parse(it("time"), "12:30:00"), "12:30")
  eq(V.parse(it("datetime-local"), "2026-01-02 03:04"), "2026-01-02T03:04")
  eq(V.parse(it("text"), ""), vim.NIL)
  eq(V.invalid(it("number", { min = 1, step = 2 }), 2), "a step of 2 from 1")
  eq(V.invalid(it("text", { pattern = "[a-z]+" }), "abc1"), "as [a-z]+")
  eq(V.invalid(it("email"), "a@b"), nil)
  eq(V.invalid(it("url"), "nope"), "a URL")
  eq(V.invalid(it("date", { min = "2026-01-01" }), "2025-12-31"), "not before 2026-01-01")
  eq(V.invalid(it("text", { minlength = 3 }), "ab"), "at least 3 characters")
  local fields = {
    it("text", { name = "user[name]" }),
    it("number", { name = "items[0][qty]" }),
    it("text", { name = "tags[]" }),
    it("text", { name = "tags[]" }),
    it("checkbox", { name = "ok" }),
    it("text", { name = "note" }),
  }
  for _, f in ipairs(fields) do
    f.name = f.raw.name
  end
  local row = V.encode(
    fields,
    { ["user[name]"] = "ann", ["items[0][qty]"] = 2, ["tags[]"] = "a", ok = false },
    {}
  )
  eq(row, {
    user = { name = "ann" },
    items = { { qty = 2 } },
    tags = { "a", "a" },
    ok = false,
    note = vim.NIL,
  })
end

return T
