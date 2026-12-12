-- Table renderer, "record" style (:help dbdash-chart-table; HTML's <dl>, psql's expanded
-- display): each row down the panel, a line per column, its name then its value:
--
--   ─[ 1 ]──────────────
--   id     │ 1
--   name   │ Alice
--   email  │ alice@example.com
--
-- One row (a query of one row, a panel whose argument another panel's link sets) is shown
-- without its "─[ n ]─" line. It draws the same elements as box (charts/table/content.lua):
-- a column's name is its header (header { color }; s sorts, / filters), a value its cell
-- (every cell's style, its keys: i edits it), a group's head is a "─[ ▾ north (3) ]─" line.
-- Values wrap within the panel; newlines start a line.
local W = require("dbdash.util.width")

local M = { name = "record" }

---A line and its highlight spans ({ byte from, byte to, group }) on the output.
local function add(out, line, spans)
  out.lines[#out.lines + 1] = line
  for _, sp in ipairs(spans or {}) do
    out.hl[#out.hl + 1] = { row = #out.lines - 1, col_s = sp[1], col_e = sp[2], group = sp[3] }
  end
end

---A "─[ text ]───" line as wide as `width`.
local function bar(text, width)
  local head = "─[ " .. text .. " ]"
  return head .. ("─"):rep(math.max(0, width - W.width(head)))
end

---A column's lines of a row: its name (its header's region), its value wrapped (its
---cell's); `g` is { name_w, value_w, sep, border }.
local function field(out, g, col, cn, header)
  local style, hl = require("dbdash.css.style"), require("dbdash.css.hl")
  local cs = style.get(cn)
  local text = cn.text or cs.content or ""
  local name = W.truncate(col.label, g.name_w, "…")
  local pad = (" "):rep(g.name_w - W.width(name))
  local wrapped = {}
  for part in (text .. "\n"):gmatch("([^\n]*)\n") do
    vim.list_extend(wrapped, W.wrap(part, g.value_w, "word"))
  end
  if #wrapped == 0 then
    wrapped = { "" }
  end
  local row_s = #out.lines
  for k, piece in ipairs(wrapped) do
    local label = k == 1 and (name .. pad) or (" "):rep(g.name_w)
    local line = label .. g.sep .. piece
    local spans = {
      { #label, #label + #g.sep, g.border },
      { #label + #g.sep, #line, hl.group(cs) },
    }
    if k == 1 then
      table.insert(spans, 1, { 0, #label, header and hl.group(style.get(header)) })
    end
    add(out, line, spans)
  end
  local row_e = #out.lines - 1
  if header then -- its name: the column's header (sort, filter), its marks
    out.hits[#out.hits + 1] =
      { row_s = row_s, row_e = row_s, x = 0, width = g.name_w, node = header }
    require("dbdash.render.charts.table.content").mark_hits(
      out.hits,
      out.lines,
      row_s,
      row_s,
      0,
      g.name_w,
      col.marks or {}
    )
  end
  out.hits[#out.hits + 1] = {
    row_s = row_s,
    row_e = row_e,
    x = g.name_w + W.width(g.sep),
    width = g.value_w,
    node = cn,
  }
end

---@param ctx dbdash.render.Ctx (the result and the show: in the table's elements)
---@return dbdash.render.Output
function M.render(_, _, ctx)
  local style, hl = require("dbdash.css.style"), require("dbdash.css.hl")
  local content = require("dbdash.render.content")
  local tnode = content.root(ctx.css.node)
  if not tnode then
    return { lines = {}, hl = {} }
  end
  local out = { lines = {}, hl = {}, hits = {} }
  local headers = content.list(tnode, "header")
  local cols = vim.deepcopy(tnode.data.columns)
  local label = require("dbdash.render.charts.table.content").header_label
  for c, col in ipairs(cols) do -- its name and its header's marks
    col.label, col.marks = label(col.label, headers[c])
  end
  local rows = content.list(tnode, "row")
  -- the names' column: the longest name, at most a third of the panel
  local name_w = 1
  for _, c in ipairs(cols) do
    name_w = math.max(name_w, W.width(c.label))
  end
  name_w = math.min(name_w, math.max(1, math.floor(ctx.width / 3)))
  local sep = " │ "
  local value_w = math.max(1, ctx.width - name_w - W.width(sep))
  local border = ctx.css:border_hl("table")
  local g = { name_w = name_w, value_w = value_w, sep = sep, border = border }
  local data_rows = 0
  for _, r in ipairs(rows) do
    data_rows = data_rows + (r:has_class("group") and 0 or 1)
  end
  local n = 0
  for _, r in ipairs(rows) do
    local cells = content.list(r, "cell")
    local first = #out.lines
    if r:has_class("group") then -- a group's head: its value and count, a line
      local text = ""
      for _, cn in ipairs(cells) do
        if (cn.text or ""):find("^[▾▸]") then
          text = cn.text or ""
          break
        end
      end
      local line = bar(text, ctx.width)
      add(out, line, { { 0, #line, hl.group(style.get(r)) } })
      out.hits[#out.hits + 1] = { row_s = first, row_e = first, node = r }
    else
      n = n + 1
      if data_rows > 1 then
        local line = bar(tostring(n), ctx.width)
        add(out, line, { { 0, #line, border } })
        first = #out.lines
      end
      for c, col in ipairs(cols) do
        field(out, g, col, cells[c], headers[c])
      end
      out.hits[#out.hits + 1] =
        { row_s = first, row_e = #out.lines - 1, x = 0, width = ctx.width, node = r }
    end
  end
  local page = require("dbdash.render.charts.table.paging").line(tnode, ctx.css:hl("note"))
  if page then
    add(out, page.line, page.spans)
    for _, bt in ipairs(page.buttons) do
      local r = #out.lines - 1
      out.hits[#out.hits + 1] = { row_s = r, row_e = r, x = bt.x, width = bt.width, node = bt.node }
    end
  end
  if tnode.data.total == 0 then
    add(out, "(no rows)", { { 0, #"(no rows)", ctx.css:hl("note") } })
  end
  -- the table: its rows (no sticky header: the names are on every line)
  if #out.lines > 0 then
    out.hits[#out.hits + 1] =
      { row_s = 0, row_e = #out.lines - 1, x = 0, width = ctx.width, node = tnode }
  end
  return out
end

return M
