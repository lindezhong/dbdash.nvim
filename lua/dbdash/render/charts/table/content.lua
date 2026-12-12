-- A table's content as DOM, like an HTML table:
--   table[paging][filters] > header[column][sort] (one per column shown: the panel's
--           columns, those hidden left out; .sortable, .filterable, .filtered: its filter
--           set; sort: asc or desc, the column sorted), row (one per result row, in
--           show.sort order; the class of show.row_thresholds) > cell[column][value] (.null
--           for NULL, .filterable, the class of the column's thresholds; value: the value as
--           read, as text; a value of the column's options shows its label)
-- A cell's data: { value (as read), name (its result column) }: links and edits use them.
-- A cell whose value differs from the one the previous result had in its row (the row of
-- the same key, else at the same place) is .changed, its title the value it had (as
-- HTML's <ins> and <del>).
-- Staged edits (show.edits, dashboard/edits.lua): a cell shows its staged value (.dirty, its
-- title the value read), a deleted row is .deleted, a row added is a row.new after the
-- others, a row whose write failed .error (its title the error). A row's data: { id }.
-- A table with pages has its pager: button.prev and button.next (their <CR> turns the page;
-- [disabled] on the first page, the last), drawn on its page line (paging.lua M.line).
-- A row's title (its tooltip) is its cells, "column: text" a line each.
-- The table element keeps the columns' layout data (label, alignment, width / height,
-- type); a cell's text is its formatted value (newlines kept: layout wraps or
-- marks them), a NULL cell has no text (no_value, or cell.null { content }, gives it one).
local content = require("dbdash.render.content")
local T = require("dbdash.render.thresholds")

local M = {}

local NUMERIC = { integer = true, number = true, decimal = true }

local nn = require("dbdash.util.null").nn

---@return any (it raises: `x or fail(...)` keeps x's type)
local function fail(msg, ...)
  require("dbdash.util.error").raise("render", msg:format(...))
end

---The show fields the content depends on.
function M.key(show)
  return {
    show.columns,
    show.column_state,
    show.sort,
    show.row_thresholds,
    show.write,
    show.edits,
    show.group_by,
    show.merge,
    show.collapsed,
  }
end

---A row's identity: its key's values (write.key, their indexes `idx`) as text, else its
---place `i`.
---@param idx integer[]
function M.row_id(row, idx, i)
  if #idx == 0 then
    return tostring(i)
  end
  local parts = {}
  for j, c in ipairs(idx) do
    parts[j] = M.value_text(row[c]) or "\0NULL"
  end
  return table.concat(parts, "\0")
end

---The indexes of the key's columns in a result; nil when one is missing.
---@return integer[]?
function M.key_index(rs, key)
  local idx = {}
  for i, k in ipairs(key or {}) do
    idx[i] = rs:col_index(k)
    if not idx[i] then
      return nil
    end
  end
  return idx
end

---Each row's values as text by column, by the row's identity (M.row_id).
local function values_by_row(rs, rows, key)
  local idx = M.key_index(rs, key)
  if not idx then
    return nil -- (no key column: nothing compared)
  end
  local out, ids = {}, {}
  for i, row in ipairs(rows) do
    local id = M.row_id(row, idx, i)
    local vals = {}
    for c, col in ipairs(rs.columns) do
      vals[col.name] = M.value_text(row[c]) or false
    end
    out[id], ids[row] = vals, id
  end
  return out, ids
end

---Columns to show (the panel's columns, columns.shown): { index, name, label, width?,
---height?, align, number, ltype, thresholds?, below, options?, sortable, filter? }; number
---is the column's lib/numbers spec, each field else the show's.
function M.columns(rs, show)
  local N = require("dbdash.render.charts.lib.numbers")
  local base = N.spec(show)
  local cols = {}
  for _, c in ipairs(require("dbdash.columns").shown(show, rs)) do
    local spec = c.def.raw
    -- a cell display mode (Grafana's): gauge, lcd-gauge, gradient-gauge, sparkline, json,
    -- pill, color-text (the default), color-background
    local display = nn(spec.display)
    local ltype = c.index and c.ltype or nil
    local below = nn(spec.thresholds_below) == true
    cols[#cols + 1] = {
      index = c.index,
      name = c.name,
      label = c.label,
      width = tonumber(nn(spec.width)),
      height = tonumber(nn(spec.height)),
      number = N.spec(spec, base),
      display = display,
      min = tonumber(nn(spec.min)),
      max = tonumber(nn(spec.max)),
      align = nn(spec.align)
        or (display and display:find("gauge") and "left")
        or (NUMERIC[ltype] and "right" or "left"),
      ltype = ltype,
      thresholds = nn(spec.thresholds) and T.steps(spec.thresholds, below) or nil,
      below = below,
      options = c.def.options,
      sortable = c.def.sortable,
      filter = c.def.filter,
    }
  end
  return cols
end

---A header's text: its label and its marks (its sort-mark and filter-mark elements' {
---content }), and the marks: { text, node }.
---@param node dbdash.dom.Node?
---@return string, { text: string, node: dbdash.dom.Node }[]
function M.header_label(label, node)
  local style = require("dbdash.css.style")
  local marks, texts = {}, {}
  for _, c in ipairs(node and node.children or {}) do
    local m = (c.tag == "sort-mark" or c.tag == "filter-mark") and style.get(c).content
    if type(m) == "string" and m ~= "" then
      marks[#marks + 1], texts[#texts + 1] = { text = m, node = c }, m
    end
  end
  -- (apart: each its own place to click)
  return #marks > 0 and (label .. " " .. table.concat(texts, " ")) or label, marks
end

---The hits of a header's marks in the lines it was written on (0-based rows `first` to
---`last`, display columns `x` to `x + width`): each mark an element under the cursor and
---the mouse (sorts, filters).
---@param lines string[]
---@param marks { text: string, node: dbdash.dom.Node }[]
function M.mark_hits(hits, lines, first, last, x, width, marks)
  local W = require("dbdash.util.width")
  for _, m in ipairs(marks) do
    for r = first, last do
      local line, from = lines[r + 1] or "", 1
      local found = false
      while true do
        local s, e = line:find(m.text, from, true)
        if not s then
          break
        end
        local at = W.width(line:sub(1, s - 1))
        if at >= x and at < x + width then
          hits[#hits + 1] = { row_s = r, row_e = r, x = at, width = W.width(m.text), node = m.node }
          found = true
          break
        end
        from = e + 1
      end
      if found then
        break
      end
    end
  end
end

---The label of `v` among a column's options, or nil.
local function option_label(col, v)
  for _, o in ipairs(col.options or {}) do
    if o.value == v or M.value_text(o.value) == M.value_text(v) then
      return o.label
    end
  end
end

---Each column's `rows` reduced by `id` (lib/reduce), written in its number spec; "" for
---a column that is not a number.
---@return string[]
function M.reduced(rs, rows, cols, id)
  local R = require("dbdash.render.charts.lib.reduce")
  local N = require("dbdash.render.charts.lib.numbers")
  local texts = {}
  for c, col in ipairs(cols) do
    local text = ""
    if col.index and NUMERIC[col.ltype] then
      local values, n = R.values({ columns = rs.columns, rows = rows }, col.index)
      local v = R.reduce(values, n, id)
      text = v ~= nil and N.text(v, col.number) or ""
    end
    texts[c] = text
  end
  return texts
end

---show.footer: a line per reducer (lib/reduce; Grafana's table footer) of each column's
---values, written in its number spec; the first column's is the reducer's name when it
---is not a number. nil without one.
---@return { label: string, texts: string[] }[]?
function M.footer(rs, show, cols)
  local ids = nn(show.footer)
  if not ids or #ids == 0 then
    return nil
  end
  local R = require("dbdash.render.charts.lib.reduce")
  local out = {}
  for _, id in ipairs(ids) do
    if not R.known(id) then
      fail("show.footer: unknown reduce '%s'", tostring(id))
    end
    local texts = M.reduced(rs, rs.rows, cols, id)
    if texts[1] == "" then
      texts[1] = id
    end
    out[#out + 1] = { label = id, texts = texts }
  end
  return out
end

local EIGHTHS = { "▏", "▎", "▍", "▌", "▋", "▊", "▉", "█" }

---A gauge cell's bar (10 cells): `f` (0..1) of it filled, eighths at its end (lcd: ▮ and
---▯ cells, a lit one per tenth).
local function gauge_bar(f, lcd)
  f = math.max(0, math.min(1, f))
  if lcd then
    local lit = math.floor(f * 10 + 0.5)
    return ("▮"):rep(lit) .. ("▯"):rep(10 - lit)
  end
  local len = f * 10
  local full = math.floor(len)
  local rest = math.floor((len - full) * 8 + 0.5)
  if rest == 8 then
    full, rest = full + 1, 0
  end
  local bar = ("█"):rep(full) .. (rest > 0 and EIGHTHS[rest] or "")
  return bar .. (" "):rep(10 - full - (rest > 0 and 1 or 0))
end

---The numbers of a sparkline cell: a JSON array, or numbers apart by commas or spaces.
local function numbers_of(v)
  local out = {}
  local ok, list = pcall(vim.json.decode, tostring(v))
  if ok and type(list) == "table" then
    for _, x in ipairs(list) do
      out[#out + 1] = tonumber(x)
    end
    return out
  end
  for x in tostring(v):gmatch("[^,%s%[%]]+") do
    out[#out + 1] = tonumber(x)
  end
  return out
end

---A cell's text by its column's display mode (Grafana's cell display modes); `text` as
---it is for the others. `range` is the column's { lo, hi } (gauges).
function M.display(col, v, n, text, range)
  local mode = col.display
  if (mode == "gauge" or mode == "lcd-gauge" or mode == "gradient-gauge") and n then
    local lo, hi = range[1], range[2]
    local f = hi > lo and (n - lo) / (hi - lo) or 1
    return gauge_bar(f, mode == "lcd-gauge") .. " " .. text
  elseif mode == "sparkline" then
    local nums = numbers_of(v)
    return require("dbdash.render.charts.stat.common").sparkline(nums, math.max(2, #nums)) or text
  elseif mode == "json" then
    if type(v) == "string" then
      return require("dbdash.render.charts.text.content").pretty_json(v) or text
    end
    return vim.json.encode(v)
  elseif mode == "pill" then -- each value a chip
    local items = {}
    for item in tostring(v):gmatch("[^,]+") do
      items[#items + 1] = " " .. vim.trim(item) .. " "
    end
    return table.concat(items, " ")
  end
  return text
end

---Each gauge column's range, by column: its min / max, else from 0 (or its smallest,
---below 0) to its largest value.
local function ranges(rs, cols)
  local out = {}
  for _, col in ipairs(cols) do
    if col.index and col.display and col.display:find("gauge") then
      local lo, hi = 0, 0
      for _, row in ipairs(rs.rows) do
        local n = tonumber(row[col.index])
        if n then
          lo, hi = math.min(lo, n), math.max(hi, n)
        end
      end
      out[col] = { col.min or lo, col.max or hi }
    end
  end
  return out
end

---The result rows in show.sort order (DataTables order; NULLs last).
local function sorted(rs, show)
  local rows = rs.rows
  local sort = nn(show.sort)
  if not sort then
    return rows
  end
  local sc = type(sort) == "table" and nn(sort.column) or sort
  local desc = type(sort) == "table" and nn(sort.order) == "desc"
  local si = rs:col_index(sc)
  if not si then
    fail("show.sort: no column '%s'", tostring(sc))
  end
  rows = vim.list_extend({}, rows)
  local function key(r)
    local v = r[si]
    if v == vim.NIL then
      return nil
    end
    return v
  end
  table.sort(rows, function(a, b)
    local x, y = key(a), key(b)
    if x == nil or y == nil then
      return y == nil and x ~= nil
    end
    if type(x) ~= type(y) then
      x, y = tostring(x), tostring(y)
    end
    if desc then
      return x > y
    end
    return x < y
  end)
  return rows
end

---A value as read, as text (a cell's value attribute): JSON for lists and mappings.
function M.value_text(v)
  if v == nil or v == vim.NIL then
    return nil
  elseif type(v) == "string" then
    return v
  elseif type(v) == "number" then
    return require("dbdash.util.number").numstr(v)
  elseif type(v) == "table" then
    local ok, s = pcall(vim.json.encode, v)
    return ok and s or tostring(v)
  end
  return tostring(v)
end

---The values of the result before this one (another result: a rebuild for the show
---keeps the marks), and each row's identity; this result's values are kept on the table.
local function compare(tbl, rs, rows, show)
  local wr = nn(show.write)
  local now, ids = values_by_row(rs, rows, wr and wr.key)
  local seen = tbl.compared
  local before
  if seen and seen.rs == rs then
    before = seen.before
  elseif seen then
    before = seen.now
  end
  tbl.compared = { rs = rs, now = now, before = before }
  return before, ids
end

---The fields of a row's cell of `col`; `b` is the build's { ranges, before, ids, edits }.
local function cell(b, row, col)
  local fmt = require("dbdash.render.format").value_text
  local N = require("dbdash.render.charts.lib.numbers")
  local Mp = require("dbdash.render.charts.lib.mappings")
  local v
  if col.index then
    v = row[col.index] -- not `and ... or nil`: that turned false into NULL
  end
  local read = v
  local id = b.ids and b.ids[row]
  local staged = b.edits and id and b.edits.cells and b.edits.cells[id]
  local dirty = staged and col.name and staged[col.name] ~= nil
  if dirty then
    ---@cast staged -false
    v = staged[col.name]
  end
  local n = type(v) == "number" and v or (NUMERIC[col.ltype] and tonumber(v)) -- decimals: text
  local mapped = Mp.match(col.number.mappings, n or v) -- a text and a class (mappings)
  -- its value in the previous result (false: NULL)
  local was = b.before and id and b.before[id]
  local old = was and col.name and was[col.name]
  local changed = not dirty and old ~= nil and old ~= (M.value_text(v) or false)
  local err = dirty and b.edits.errors and b.edits.errors[id] -- its write failed
  local function title(shown)
    if dirty then
      local t = col.label .. ": " .. (M.value_text(read) or "NULL") .. " → " .. shown
      return err and (err .. "\n" .. t) or (t .. " (not written)")
    end
    return changed and (col.label .. ": " .. (old or "NULL") .. " → " .. shown) or nil
  end
  local function mark(classes)
    if col.filter then -- (f: its value the filter)
      classes[#classes + 1] = "filterable"
    end
    if changed then
      classes[#classes + 1] = "changed"
    end
    if dirty then
      classes[#classes + 1] = "dirty"
    end
    if err then
      classes[#classes + 1] = "error"
    end
    return classes
  end
  if v == nil or v == vim.NIL then -- no_value its text, else cell.null { content }
    local nv = mapped and mapped.text or col.number.no_value
    local classes = { "null" }
    if mapped and mapped.class then
      classes[#classes + 1] = mapped.class
    end
    return {
      text = nv and tostring(nv),
      classes = mark(classes),
      attrs = { column = col.label, title = title("NULL") },
      data = { value = read, name = col.name },
    }
  end
  local text = fmt(v, col.ltype, "", true)
  local label = option_label(col, v)
  if mapped and mapped.text then
    text = mapped.text
  elseif label then
    text = label
  elseif n and N.custom(col.number) then
    text = N.text(n, col.number)
  end
  text = M.display(col, v, n, text, b.ranges[col])
  local classes
  if mapped and mapped.class then
    classes = { mapped.class }
  elseif col.thresholds then
    local _, step = T.level(v, col.thresholds, col.below)
    classes = T.classes(step)
  end
  if col.display == "color-background" or col.display == "pill" then -- its colors' class
    classes = vim.list_extend({ col.display }, classes or {})
  end
  return {
    text = text,
    classes = mark(classes or {}),
    attrs = { column = col.label, value = M.value_text(v), title = title(text) },
    data = { value = read, name = col.name },
  }
end

---The fields of a group's head row and its cells (charts/table/groups.lua): its value and
---its rows' count in the group column's cell (not shown: the first), the group's reduce of
---each number column in the others.
local function group_head(rs, cols, g, grp)
  local texts = M.reduced(rs, grp.rows, cols, g.reduce)
  local shown = grp.value == vim.NIL and "NULL" or grp.key
  local cells = {}
  for c, col in ipairs(cols) do
    cells[c] = { text = texts[c], attrs = { column = col.label }, data = { name = col.name } }
  end
  local at = 1
  for c, col in ipairs(cols) do
    if col.name == g.column then
      at = c
      break
    end
  end
  cells[at] = {
    text = ("%s %s (%d)"):format(grp.collapsed and "▸" or "▾", shown, #grp.rows),
    attrs = { column = cols[at].label, value = M.value_text(grp.value) },
    data = { value = grp.value, name = g.column },
  }
  local classes = { "group" }
  if grp.collapsed then
    classes[2] = "collapsed"
  end
  return {
    classes = classes,
    attrs = { title = ("%s: %s (%d rows)"):format(g.column, shown, #grp.rows) },
    data = { group = grp.key },
  },
    cells
end

---The table's row elements: the rows, or each group's head and (open) its rows; the runs
---of rows merged cells look in, and the heads (item -> its group).
local function arrange(rs, rows, show)
  local G = require("dbdash.render.charts.table.groups")
  local ok, g = pcall(G.group_by, show)
  if not ok then
    fail("%s", g)
  end
  if not g then
    return rows, { rows }, {}, nil
  end
  local okg, groups = pcall(G.arrange, rs, rows, show, g, M.value_text)
  if not okg then
    fail("%s", groups)
  end
  local items, runs, heads = {}, {}, {}
  for _, grp in ipairs(groups) do
    local head = {}
    items[#items + 1], heads[head] = head, grp
    if not grp.collapsed then
      vim.list_extend(items, grp.rows)
    end
    runs[#runs + 1] = grp.rows
  end
  return items, runs, heads, g
end

---The rows and the rows added (staged edits: after the others, their ids in `ids`).
local function added(rs, rows, ids, edits)
  if not (edits and ids and #(edits.new or {}) > 0) then
    return rows
  end
  rows = vim.list_extend({}, rows)
  for _, nr in ipairs(edits.new) do
    local row = {}
    for c, column in ipairs(rs.columns) do
      local x = nr.values[column.name]
      row[c] = x == nil and vim.NIL or x
    end
    rows[#rows + 1] = row
    ids[row] = nr.id
  end
  return rows
end

---The table's attributes: [paging], [filters], [groups] (its keys for them apply),
---[write] (its rows change: a key, and a table or a handler), [insert], [delete],
---[staging] (write.autocommit: false: changes wait for <C-s>).
local function table_attrs(show, g)
  local attrs = {} ---@type table<string, string>
  if nn(show.paging) ~= nil then
    attrs.paging = ""
  end
  if #require("dbdash.render.charts.table.paging").filters(show) > 0 then
    attrs.filters = ""
  end
  if g then -- [groups]: its keys to open and close them apply
    attrs.groups = ""
  end
  -- [write]: its rows change (a key, and a table or a handler); [insert], [delete]
  local wr = nn(show.write)
  if wr and wr.key and (wr.table or wr.handler) then
    attrs.write = ""
    if wr.insert ~= false then
      attrs.insert = ""
    end
    if wr.delete ~= false then
      attrs.delete = ""
    end
    if wr.autocommit == false then
      attrs.staging = ""
    end
  end
  return attrs
end

---The fields of a row element and (in `cells`) its cells': classes of its thresholds and
---its staged edits, cells merged, its tooltip every cell.
local function row_fields(b, cols, row, cells, merged)
  local edits, ids, rt = b.edits, b.ids, b.row_th
  local classes = {}
  if rt then
    local _, step = T.level(row[rt.col], rt.steps, rt.below)
    classes = T.classes(step)
  end
  local id = ids and ids[row]
  local err = edits and id and edits.errors and edits.errors[id]
  if id and edits then
    if id:sub(1, 1) == "+" then
      classes[#classes + 1] = "new"
    elseif edits.deleted and edits.deleted[id] then
      classes[#classes + 1] = "deleted"
    end
    if err then
      classes[#classes + 1] = "error"
    end
  end
  -- its tooltip: every cell, "column: text" (a cut cell shown whole)
  local fs, title = {}, {}
  for i, col in ipairs(cols) do
    fs[i] = cell(b, row, col)
    title[i] = col.label .. ": " .. (fs[i].text or "")
    if merged[row] and col.name and merged[row][col.name] then -- shown in a row above
      fs[i].text = ""
      table.insert(fs[i].classes, "merged")
    end
  end
  cells[row] = fs
  if err then
    table.insert(title, 1, err)
  end
  return {
    classes = classes,
    attrs = { title = table.concat(title, "\n") },
    data = id and { id = id } or nil,
  }
end

---@param chart dbdash.dom.Node
---@return dbdash.dom.Node table
function M.build(chart, rs, show)
  local tbl = require("dbdash.css").scope(chart):part("table")
  local cols = M.columns(rs, show)
  local rows = sorted(rs, show)
  local row_th = nn(show.row_thresholds)
  local rt -- { col, steps, below }: show.row_thresholds
  if row_th then
    local col = rs:col_index(nn(row_th.column) or "")
    if not col then
      fail("show.row_thresholds: no column '%s'", tostring(nn(row_th.column)))
    end
    local below = nn(row_th.below) == true
    rt = { col = col, steps = T.steps(nn(row_th.steps) or {}, below), below = below }
  end
  local before, ids = compare(tbl, rs, rows, show)
  local edits = nn(show.edits)
  rows = added(rs, rows, ids, edits)
  local items, runs, heads, g = arrange(rs, rows, show)
  local G = require("dbdash.render.charts.table.groups")
  local okm, merged = pcall(function()
    return G.merged(rs, runs, G.merge(show), M.value_text)
  end)
  if not okm then
    fail("%s", merged)
  end
  local b = { ranges = ranges(rs, cols), before = before, ids = ids, edits = edits, row_th = rt }
  content.set(tbl, {
    attrs = table_attrs(show, g),
    data = {
      columns = cols,
      total = #rs.rows,
      truncated = rs.truncated or false,
      footer = M.footer(rs, show, cols),
      paging = rs.paging, -- the page shown (dashboard/panel.lua)
    },
  })
  content.children(
    tbl,
    "button",
    require("dbdash.render.charts.table.paging").pager(rs.paging, #rs.rows),
    function(button)
      return button
    end
  )
  local sort = nn(show.sort)
  local sort_col = type(sort) == "table" and nn(sort.column) or sort
  local sort_order = type(sort) == "table" and nn(sort.order) or "asc"
  local filtered = (nn(show.column_state) or {}).filtered or {}
  local function header(col)
    local classes = {}
    if col.sortable then
      classes[#classes + 1] = "sortable"
    end
    if col.filter then
      classes[#classes + 1] = "filterable"
      if filtered[col.name] then
        classes[#classes + 1] = "filtered"
      end
    end
    return {
      text = col.label,
      classes = classes,
      attrs = { column = col.label, sort = sort_col == col.name and sort_order or nil },
    }
  end
  -- its marks: elements (sort-mark { content }, filter-mark { content }) a key or a click
  -- on sorts or filters
  content.children(tbl, "header", cols, header, function(node, col)
    local none = function()
      return {}
    end
    content.children(node, "sort-mark", col.sortable and { 1 } or {}, none)
    content.children(node, "filter-mark", col.filter and { 1 } or {}, none)
  end)
  local cells = {} -- each row's cells' fields
  content.children(tbl, "row", items, function(row)
    local grp = heads[row]
    if grp then
      local fields
      ---@cast g -nil
      fields, cells[row] = group_head(rs, cols, g, grp)
      return fields
    end
    return row_fields(b, cols, row, cells, merged)
  end, function(node, row)
    content.children(node, "cell", cells[row], function(f)
      return f
    end)
  end)
  return tbl
end

return M
