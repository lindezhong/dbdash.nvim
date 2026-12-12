-- A table's pages and filters (show.paging, a column's filter): arguments the table defines, its
-- keys set them and the panel queries again; the count query runs with the query, on its
-- connection, when an argument but the page changed (and on a refresh). Its groups' keys,
-- its sticky header.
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
      for _, d in ipairs(sched.list()) do
        sched.stop(d.path)
      end
      vim.cmd("silent! only")
      require("dbdash").setup({})
    end,
  },
})

-- 23 numbers, odd and even; 5 a page
local ROWS = "WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM n WHERE i < 23) "
  .. "SELECT * FROM (SELECT i, CASE WHEN i % 2 = 0 THEN 'even' ELSE 'odd' END AS kind FROM n) "
  .. "{% if args.kind %}WHERE kind = '{{ args.kind }}'{% endif %}"

local CONFIG = {
  "title: Numbers",
  "database: { url: 'sqlite:///:memory:' }",
  "query:",
  '  sql: "' .. ROWS .. ' ORDER BY i LIMIT 5 OFFSET {{ (args.page - 1) * 5 }}"',
  "show:",
  "  title: Numbers",
  "  paging:",
  "    page: args.page",
  "    size: 5",
  '    count: "SELECT count(*) FROM (' .. ROWS .. ')"',
  "columns:",
  "  i: { sortable: true }",
  "  kind: { filter: args.kind }",
}

local function settled(d)
  vim.wait(5000, function()
    local p = d.panels[1]
    return (p.state.result ~= nil or p.state.error ~= nil) and not p.running
  end, 10)
  require("dbdash.view.dashboard").redraw(d)
end

local function start(lines)
  local path = dir .. "/numbers.yaml"
  vim.fn.writefile(lines, path)
  require("dbdash.view.dashboard").start(path, {})
  local d = assert(sched.get(sched.normalize(path)))
  settled(d)
  return d
end

---Press `keys` on the first node of `tag` (and `text`), wait for the panel's next result
---(unless `local_only`: the keys change only what is shown).
local function press(d, tag, text, keys, local_only)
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
  -- the byte of the character at display column h.x + 1 (inside its padding: its text)
  local col = 0
  for k = 0, vim.fn.strchars(line) do
    local c = vim.fn.byteidx(line, k)
    if vim.fn.strdisplaywidth(line:sub(1, c)) >= h.x + 1 then
      col = c
      break
    end
  end
  vim.api.nvim_win_set_cursor(0, { h.row_s + 1, col })
  local before = d.panels[1].state.result
  vim.api.nvim_feedkeys(vim.keycode(keys), "xt", false)
  vim.wait(local_only and 0 or 5000, function()
    return d.panels[1].state.result ~= before and not d.panels[1].running
  end, 10)
  settled(d)
end

local function ids(d)
  local out = {}
  for i, row in ipairs(d.panels[1].state.result.rows) do
    out[i] = row[1]
  end
  return out
end

local function buffer_has(d, text)
  return table.concat(vim.api.nvim_buf_get_lines(d.buf, 0, -1, false), "\n"):find(text, 1, true)
    ~= nil
end

T["pages turn with ]p and [p; the count runs once for them, the filter resets the page"] = function()
  local d = start(CONFIG)
  local p = d.panels[1]
  eq(ids(d), { 1, 2, 3, 4, 5 })
  eq(p.state.result.paging, { page = 1, size = 5, count = 23 })
  eq(buffer_has(d, "page 1 of 5 (23 rows)"), true)
  local key = p.count_key
  press(d, "cell", "3", "]p")
  eq(ids(d), { 6, 7, 8, 9, 10 })
  eq(p.state.result.paging.count, 23) -- kept: only the page changed
  eq(p.count_key, key)
  press(d, "cell", "6", "[p")
  eq(ids(d), { 1, 2, 3, 4, 5 })
  -- a count: that many pages, not past the last
  press(d, "cell", "1", "9]p")
  eq(ids(d), { 21, 22, 23 })
  -- f on a cell: its column's filter, back to the first page; the count runs again
  press(d, "cell", "even", "f")
  eq(ids(d), { 2, 4, 6, 8, 10 })
  eq(p.state.result.paging, { page = 1, size = 5, count = 11 })
  -- F: every filter empty
  press(d, "cell", "2", "F")
  eq(p.state.result.paging.count, 23)
end

T["the pager's buttons: <CR> on Next / Prev turns the page; none there: [disabled]"] = function()
  local d = start(CONFIG)
  local function button(cls)
    for _, h in ipairs(d.hits) do
      if h.node.tag == "button" and h.node:has_class(cls) then
        return h.node
      end
    end
  end
  eq(buffer_has(d, "[ ‹ Prev ]  page 1 of 5 (23 rows)  [ Next › ]"), true)
  eq(button("prev").attrs.disabled, "")
  eq(button("next").attrs.disabled, nil)
  press(d, "button", "Next ›", "<CR>")
  eq(ids(d), { 6, 7, 8, 9, 10 })
  eq(button("prev").attrs.disabled, nil)
  press(d, "button", "‹ Prev", "<CR>")
  eq(ids(d), { 1, 2, 3, 4, 5 })
  press(d, "cell", "1", "9]p")
  eq(button("next").attrs.disabled, "") -- (the last page)
end

T["o on a header sorts by its column, then the other way, then as configured"] = function()
  local d = start(CONFIG)
  press(d, "header", "i", "o", true)
  local function shown()
    local out = {}
    for _, row in
      ipairs(
        require("dbdash.render.content").list(
          require("dbdash.render.content").root(d.panels[1].chart_node),
          "row"
        )
      )
    do
      out[#out + 1] = row.children[1].text
    end
    return out
  end
  eq(shown(), { "1", "2", "3", "4", "5" })
  press(d, "header", "i", "o", true)
  eq(shown(), { "5", "4", "3", "2", "1" })
  press(d, "header", "i", "o", true)
  eq(shown(), { "1", "2", "3", "4", "5" })
end

T["header marks: sortable (⭥ ⭡ ⭣), filterable (⌕), filtered; o, / and f only there"] = function()
  local d = start(CONFIG)
  local function header(text)
    for _, x in ipairs(d.hits) do
      if x.node.tag == "header" and x.node.text == text then
        return x.node
      end
    end
  end
  local i, kind = assert(header("i")), assert(header("kind"))
  eq({ i:has_class("sortable"), i:has_class("filterable") }, { true, false })
  eq({ kind:has_class("sortable"), kind:has_class("filterable") }, { false, true })
  eq(buffer_has(d, "┃ i ⭥ ┃ kind ⌕ ┃"), true)
  press(d, "header", "i", "o", true)
  eq(assert(header("i")).attrs.sort, "asc")
  eq(buffer_has(d, "┃ i ⭡ ┃"), true)
  press(d, "header", "i", "o", true)
  eq(buffer_has(d, "┃ i ⭣ ┃"), true)
  press(d, "header", "i", "o", true)
  -- not sortable: a warning, the rows as they were
  local warned
  local notify = vim.notify
  vim.notify = function(msg)
    warned = msg
  end
  press(d, "header", "kind", "o", true)
  vim.notify = notify
  eq(
    tostring(warned):find("column kind does not sort (columns.kind.sortable: true)", 1, true) ~= nil,
    true
  )
  eq(ids(d), { 1, 2, 3, 4, 5 })
  -- f on a cell of the filtered column, and its header is .filtered
  eq(assert(header("kind")):has_class("filtered"), false)
  press(d, "cell", "even", "f")
  eq(ids(d), { 2, 4, 6, 8, 10 })
  eq(assert(header("kind")):has_class("filtered"), true)
  -- f on a column without a filter is Vim's f (nothing changes)
  press(d, "cell", "2", "f", true)
  eq(ids(d), { 2, 4, 6, 8, 10 })
end

T["<CR> on a header's mark: ⭥ sorts, ⌕ asks for the filter (a click too: tests/ui)"] = function()
  local d = start(CONFIG)
  local function mark(tag)
    for _, x in ipairs(d.hits) do
      if x.node.tag == tag then
        return x
      end
    end
    error("no " .. tag)
  end
  -- each mark its own region, on its character
  for tag, text in pairs({ ["sort-mark"] = "⭥", ["filter-mark"] = "⌕" }) do
    local h = mark(tag)
    local line = vim.api.nvim_buf_get_lines(d.buf, h.row_s, h.row_s + 1, false)[1]
    eq(h.width, 1)
    local s = assert(line:find(text, 1, true))
    eq(vim.fn.strdisplaywidth(line:sub(1, s - 1)), h.x)
  end
  local function sort_of(text)
    for _, x in ipairs(d.hits) do
      if x.node.tag == "header" and x.node.text == text then
        return x.node.attrs.sort
      end
    end
  end
  ---<CR> on the mark's own character
  local function enter(tag)
    local h = mark(tag)
    local line = vim.api.nvim_buf_get_lines(d.buf, h.row_s, h.row_s + 1, false)[1]
    local s = 0
    for k = 0, vim.fn.strchars(line) do
      local c = vim.fn.byteidx(line, k)
      if vim.fn.strdisplaywidth(line:sub(1, c)) >= h.x then
        s = c
        break
      end
    end
    vim.api.nvim_set_current_win(vim.fn.bufwinid(d.buf))
    vim.api.nvim_win_set_cursor(0, { h.row_s + 1, s })
    local before = d.panels[1].state.result
    vim.api.nvim_feedkeys(vim.keycode("<CR>"), "xt", false)
    vim.wait(5000, function()
      return d.panels[1].state.result ~= before and not d.panels[1].running
    end, 10)
    settled(d)
  end
  enter("sort-mark")
  eq({ sort_of("i"), buffer_has(d, "┃ i ⭡ ┃") }, { "asc", true })
  local input = vim.ui.input
  ---@diagnostic disable-next-line: duplicate-set-field (replaced for the test)
  vim.ui.input = function(_, cb)
    cb("odd")
  end
  enter("filter-mark")
  vim.ui.input = input
  eq(ids(d), { 1, 3, 5, 7, 9 })
end

T["the default marks are one cell wide whatever 'ambiwidth' is"] = function()
  local style = require("dbdash.render.charts.table").style
  local marks = {}
  for selector, decl in pairs(style) do
    if selector:find("mark$") then
      marks[#marks + 1] = decl.content
    end
  end
  table.sort(marks)
  eq(marks, { "⌕", "⭡", "⭣", "⭥" })
  local ambi = vim.o.ambiwidth
  for _, aw in ipairs({ "single", "double" }) do
    vim.o.ambiwidth = aw
    for _, m in ipairs(marks) do
      eq({ m, aw, vim.fn.strdisplaywidth(m) }, { m, aw, 1 })
    end
  end
  vim.o.ambiwidth = ambi
end

T["a column that sorts and filters: its marks apart, each its own region"] = function()
  local cfg = vim.deepcopy(CONFIG)
  cfg[#cfg] = "  kind: { filter: args.kind, sortable: true }"
  local d = start(cfg)
  eq(buffer_has(d, "┃ kind ⭥ ⌕ ┃"), true)
  local at = {}
  for _, x in ipairs(d.hits) do
    if x.node.tag == "sort-mark" or x.node.tag == "filter-mark" then
      at[#at + 1] = { x.node.tag, x.node.parent.text, x.x }
    end
  end
  local kind = vim.tbl_filter(function(m)
    return m[2] == "kind"
  end, at)
  eq(#kind, 2)
  eq(math.abs(kind[1][3] - kind[2][3]), 2) -- a space between
end

T["a hidden column: not shown, its value still the row's; a template over the arguments"] = function()
  local lines = vim.deepcopy(CONFIG)
  table.insert(lines, 3, "args: [ { name: wide, type: boolean, default: false } ]")
  lines[#lines + 1] = "  n: { hidden: '{{ not args.wide }}' }"
  lines[#lines + 1] = "  secret: { hidden: true }"
  lines[5] = '  sql: "SELECT i, kind, i * 10 AS n, 0 AS secret FROM ('
    .. ROWS
    .. ') ORDER BY i LIMIT 5 OFFSET {{ (args.page - 1) * 5 }}"'
  local d = start(lines)
  local function headers()
    local out = {}
    local root = require("dbdash.render.content").root(d.panels[1].chart_node)
    for _, h in ipairs(require("dbdash.render.content").list(root, "header")) do
      out[#out + 1] = h.text
    end
    return out
  end
  eq(headers(), { "i", "kind" })
  eq(d.panels[1].state.result.rows[1], { 1, "odd", 10, 0 })
  require("dbdash.commands").set_panel_args(d, d.panels[1], { wide = true })
  settled(d)
  eq(headers(), { "i", "kind", "n" })
end

T["without paging and filters the table's keys are Vim's"] = function()
  local lines = vim.list_slice(CONFIG, 1, 6)
  lines[4] = '  sql: "SELECT 1 AS i"'
  local d = start(lines)
  local ev = require("dbdash.events")
  for _, h in ipairs(d.hits) do
    if h.node.tag == "cell" then
      vim.api.nvim_set_current_win(vim.fn.bufwinid(d.buf))
      local line = vim.api.nvim_buf_get_lines(d.buf, h.row_s, h.row_s + 1, false)[1]
      vim.api.nvim_win_set_cursor(0, { h.row_s + 1, line:find("1", 1, true) - 1 })
      eq(ev.at_cursor(d), h.node)
      for _, lhs in ipairs({ "]p", "[p", "f", "F" }) do
        eq({ lhs, ev.key(d, lhs) }, { lhs, nil }) -- no action: Vim's key
      end
      return
    end
  end
  error("no cell")
end

T["<CR> on a head or za opens and closes a group, zM and zR all of them"] = function()
  local lines = vim.list_slice(CONFIG, 1, 6)
  lines[4] = '  sql: "' .. ROWS:match("^(.-){%%") .. ' ORDER BY i LIMIT 6"'
  lines[#lines + 1] = "  group_by: { column: kind, reduce: max }"
  local d = start(lines)
  local function heads()
    local out = {}
    for _, h in ipairs(d.hits) do
      if h.node.tag == "row" and h.node:has_class("group") then
        out[#out + 1] = h.node.children[2].text .. "|" .. h.node.children[1].text
      end
    end
    return out
  end
  eq(heads(), { "▾ odd (3)|5", "▾ even (3)|6" })
  press(d, "cell", "▾ odd (3)", "za", true)
  eq(heads(), { "▸ odd (3)|5", "▾ even (3)|6" })
  eq(buffer_has(d, "│ 3 "), false)
  press(d, "cell", "▸ odd (3)", "za", true)
  eq(heads(), { "▾ odd (3)|5", "▾ even (3)|6" })
  press(d, "cell", "▾ even (3)", "<CR>", true)
  eq(heads(), { "▾ odd (3)|5", "▸ even (3)|6" })
  press(d, "cell", "▸ even (3)", "<CR>", true)
  eq(heads(), { "▾ odd (3)|5", "▾ even (3)|6" })
  press(d, "cell", "2", "zM", true)
  eq(heads(), { "▸ odd (3)|5", "▸ even (3)|6" })
  press(d, "cell", "▸ odd (3)", "zR", true)
  eq(heads(), { "▾ odd (3)|5", "▾ even (3)|6" })
end

T["a table's header scrolled out of view is the winbar while the cursor is in it"] = function()
  local lines = vim.list_slice(CONFIG, 1, 6)
  lines[4] = '  sql: "' .. ROWS:match("^(.-){%%") .. ' ORDER BY i"'
  local d = start(lines)
  local win = vim.fn.bufwinid(d.buf)
  vim.api.nvim_set_current_win(win)
  eq(vim.wo[win].winbar, "")
  -- the header's line, then rows: scrolled past it, the cursor on a row
  -- the editor's events after a move or a scroll (feedkeys under nvim -l fires none):
  -- what the dashboard listens to (view/sticky.lua attach) updates the winbar
  local function moved(k, event)
    vim.api.nvim_feedkeys(vim.keycode(k), "xt", false)
    vim.api.nvim_exec_autocmds(event, { buffer = d.buf, modeline = false })
  end
  local n = vim.api.nvim_buf_line_count(d.buf)
  moved((n - 3) .. "Gzt", "CursorMoved")
  local bar = vim.wo[win].winbar
  eq(bar:find("kind", 1, true) ~= nil and bar:find("%#", 1, true) ~= nil, true)
  -- back at the top: the header is in view, the winbar as it was
  moved("gg", "CursorMoved")
  eq(vim.wo[win].winbar, "")
  -- scrolled (<C-e>) with the cursor on a row below the header: it sticks again
  moved((n - 3) .. "G", "CursorMoved")
  moved("gg" .. (n - 3) .. "G" .. string.rep("<C-e>", n), "WinScrolled")
  eq(vim.wo[win].winbar ~= "", true)
end

T["winbar: highlights as %#Group#, % escaped"] = function()
  local sticky = require("dbdash.view.sticky")
  eq(
    sticky.winbar({ line = "│ a% │ b │", spans = { { 4, 6, "H" } } }, 2),
    "  │ %#H#a%%%* │ b │"
  )
end

T["config: paging and filters name arguments; one declared must be of the type"] = function()
  local function err(lines)
    local path = dir .. "/bad.yaml"
    vim.fn.writefile(lines, path)
    local _, e = require("dbdash.config").load(path)
    return e and tostring(e) or nil
  end
  local bad = vim.deepcopy(CONFIG)
  bad[8] = "    page: page"
  eq(
    err(bad):find("show.paging.page names the argument of the page: args.<name>", 1, true) ~= nil,
    true
  )
  bad = vim.deepcopy(CONFIG)
  table.insert(bad, 3, "args: [ { name: page, type: string } ]")
  eq(
    err(bad):find("argument 'page' is a int here (the chart's), declared a string", 1, true) ~= nil,
    true
  )
end

return T
