-- Table renderer, "box" style (:help dbdash-charts), modeled after rich's default table:
--
--   ┏━━━━┳━━━━━━━┓
--   ┃ id ┃ name  ┃
--   ┡━━━━╇━━━━━━━┩
--   │  1 │ Alice │
--   └────┴───────┘
--
-- The table is laid out from its DOM (charts/table/content.lua: table > header, row > cell,
-- built from the result with the panel's columns, show.sort and the thresholds' classes);
-- appearance is each element's computed style:
--   table   border (rich: heavy header, light body), border-color, line-clamp (rows shown)
--   header  color; header[column=name]
--   rule    display: block draws a line between rows
--   row     background-color (row:nth-child(even) stripes), color; row.<threshold class>;
--           row.group a group's head (show.group_by), row.group.collapsed
--   cell    padding, width, height, white-space (nowrap: one line), word-break
--           (break-all: wrap anywhere), vertical-align, text-overflow, color;
--           cell[column=name], cell.null { content: "NULL" }, cell.<threshold class>
-- A cell still longer than its height ends with text-overflow. The table's rows under its
-- header are its region (hits), the header line its sticky header (view/sticky.lua).
local W = require("dbdash.util.width")

local M = { name = "box" }

local MIN_COL = 3

---Shrink columns until the total fits, in order of least damage: text columns first, then
---numeric headers wider than their values, and numbers themselves only as a last resort.
local function fit(widths, budget, cols, data_w)
  local total = 0
  for _, w in ipairs(widths) do
    total = total + w
  end
  local passes = {
    function(i, w)
      return cols[i].align ~= "right" and w > MIN_COL
    end,
    function(i, w)
      return w > math.max(data_w[i], MIN_COL)
    end,
    function(_, w)
      return w > MIN_COL
    end,
  }
  while total > budget do
    local wi
    for _, ok in ipairs(passes) do
      local wv = 0
      for i, w in ipairs(widths) do
        if ok(i, w) and w > wv then
          wi, wv = i, w
        end
      end
      if wi then
        break
      end
    end
    if not wi then
      break
    end
    widths[wi] = widths[wi] - 1
    total = total - 1
  end
end

---What layout needs from a cell's computed style, once per (shared) style.
local function cell_settings(per_style, cs)
  local d = per_style[cs]
  if not d then
    local nowrap = cs["white-space"] == "nowrap"
    d = {
      group = require("dbdash.css.hl").group(cs),
      nowrap = nowrap,
      wrap = not nowrap and (cs["word-break"] == "break-all" and "char" or "word") or nil,
      valign = cs["vertical-align"],
      ellipsis = require("dbdash.css").ellipsis(cs),
      content = cs.content or "",
    }
    per_style[cs] = d
  end
  return d
end

---The width of a cell's text: its longest line.
local function text_width(text, multi)
  if not multi then
    return W.width(text)
  end
  local tw = 0
  for line in (text .. "\n"):gmatch("([^\n]*)\n") do
    tw = math.max(tw, W.width(line))
  end
  return tw
end

---Cell texts (a NULL cell's is its content) and natural widths (t.widths, t.data_w);
---colors are each cell's computed color (inherited from its row: row.danger colors the
---row's cells); rows with a background (t.row_bg).
local function measure(t, row_nodes)
  local style, hl = require("dbdash.css.style"), require("dbdash.css.hl")
  local cols = t.cols
  t.cells, t.row_bg, t.widths, t.data_w = {}, {}, {}, {}
  for c, col in ipairs(cols) do
    t.widths[c] = col.width or W.width(col.label)
    t.data_w[c] = 0
  end
  local per_style, bg_groups = {}, {}
  for r, rn in ipairs(row_nodes) do
    t.cells[r] = {}
    local bg = style.get(rn)["background-color"]
    if bg then
      bg_groups[bg] = bg_groups[bg] or hl.group({ ["background-color"] = bg })
      t.row_bg[r] = bg_groups[bg]
    end
    for c = 1, #cols do
      local cn = rn.children[c]
      local d = cell_settings(per_style, style.get(cn))
      local text = cn.text or d.content
      local multi = text:find("\n", 1, true) ~= nil
      if multi and d.nowrap then
        text = text:gsub("\n", "↵")
        multi = false
      end
      t.cells[r][c] = {
        node = cn,
        text = text,
        null = cn.text == nil,
        group = d.group,
        wrap = d.wrap,
        valign = d.valign,
        ellipsis = d.ellipsis,
      }
      local tw = text_width(text, multi)
      t.data_w[c] = math.max(t.data_w[c], tw)
      if not cols[c].width then
        t.widths[c] = math.max(t.widths[c], tw)
      end
    end
  end
end

---Add a line with its highlight spans ({ col_s, col_e, group }).
local function add(t, line, spans)
  t.lines[#t.lines + 1] = line
  for _, sp in ipairs(spans or {}) do
    t.hl[#t.hl + 1] = { row = #t.lines - 1, col_s = sp[1], col_e = sp[2], group = sp[3] }
  end
end

---One row line from cell texts; returns the line, its highlight spans and each column's
---cells ({ x, width }: its padding and text, for hit testing).
local function row_line(t, texts, groups, vbar)
  local parts, spans, pos, dcol, xs = {}, {}, 0, 0, {}
  local function put(s, group)
    if group then
      spans[#spans + 1] = { pos, pos + #s, group }
    end
    parts[#parts + 1] = s
    pos = pos + #s
    dcol = dcol + W.width(s)
  end
  local sp = string.rep(" ", t.pad)
  local gap = string.rep(" ", math.max(2 * t.pad, 1))
  for c, col in ipairs(t.cols) do
    if t.border then
      put(vbar, t.g_border)
    elseif c > 1 then
      put(gap)
    end
    local x = dcol
    if t.border then
      put(sp)
    end
    put(W.pad(texts[c], t.widths[c], col.align), groups[c])
    if t.border then
      put(sp)
    end
    xs[c] = { x = x, width = dcol - x }
  end
  if t.border then
    put(vbar, t.g_border)
  end
  return table.concat(parts), spans, xs
end

---A rule line across the columns.
local function rule(t, left, fill, mid, right)
  local segs = {}
  for c = 1, #t.cols do
    segs[c] = fill:rep(t.widths[c] + 2 * t.pad)
  end
  local s = left .. table.concat(segs, mid) .. right
  return s, { { 0, #s, t.g_border } }
end

---The lines of a cell in its column: wrapped (or cut) to the width, at most the height.
local function cell_lines(t, cl, c)
  local w, out = t.widths[c], {}
  if not cl.wrap then
    return { W.truncate(cl.text, w, cl.ellipsis) }
  end
  for line in (cl.text .. "\n"):gmatch("([^\n]*)\n") do
    vim.list_extend(out, W.wrap(line, w, cl.wrap))
  end
  return W.clamp(out, t.cols[c].height, w, cl.ellipsis)
end

---The header: its labels wrap like cells (without a height limit), between the top rule
---and the header's rule (rich: heavy).
local function draw_header(t, cell)
  local wrap_mode = cell["white-space"] ~= "nowrap"
      and (cell["word-break"] == "break-all" and "char" or "word")
    or nil
  local ellipsis = require("dbdash.css").ellipsis(cell)
  local head_lines, hgroups, hn = {}, {}, 1
  for c, col in ipairs(t.cols) do
    hgroups[c] = col.header_group
    if wrap_mode then
      head_lines[c] = W.wrap(col.label, t.widths[c], wrap_mode)
    else
      head_lines[c] = { W.truncate(col.label, t.widths[c], ellipsis) }
    end
    hn = math.max(hn, #head_lines[c])
  end
  local function header_rows(vbar)
    local first, xs = #t.lines, nil
    for k = 1, hn do
      local texts = {}
      for c = 1, #t.cols do
        texts[c] = head_lines[c][k] or ""
      end
      local line, spans
      line, spans, xs = row_line(t, texts, hgroups, vbar)
      add(t, line, spans)
      if k == 1 then -- the header line a sticky header shows (the winbar's: view/sticky.lua)
        t.sticky = { line = line, spans = spans }
      end
    end
    for c, col in ipairs(t.cols) do -- each header an element under the cursor, its marks too
      if col.header_node then
        require("dbdash.render.charts.table.content").mark_hits(
          t.hits,
          t.lines,
          first,
          #t.lines - 1,
          xs[c].x,
          xs[c].width,
          col.marks
        )
        t.hits[#t.hits + 1] = {
          row_s = first,
          row_e = #t.lines - 1,
          x = xs[c].x,
          width = xs[c].width,
          node = col.header_node,
        }
      end
    end
  end
  local chars = t.chars
  if t.rich then
    add(t, rule(t, "┏", "━", "┳", "┓"))
    header_rows("┃")
    add(t, rule(t, "┡", "━", "╇", "┩"))
  elseif t.border then
    add(t, rule(t, chars.tl, chars.h, chars.tt, chars.tr))
    header_rows(chars.v)
    add(t, rule(t, chars.lt, chars.h, chars.x, chars.rt))
  else
    header_rows("")
    local segs = {}
    for c = 1, #t.cols do
      segs[c] = ("─"):rep(t.widths[c])
    end
    local s = table.concat(segs, string.rep(" ", math.max(2 * t.pad, 1)))
    add(t, s, { { 0, #s, t.g_border } })
  end
end

---One row: its lines (cells top, middle or bottom aligned), its background; returns the
---row element's lines and its cells' columns (hit testing: a row, a cell).
local function draw_row(t, r, row, vbar)
  local first_line, xs = #t.lines, nil
  local parts, groups, n = {}, {}, 1
  for c, rc in ipairs(row) do
    parts[c] = cell_lines(t, rc, c)
    n = math.max(n, #parts[c])
    groups[c] = rc.group
  end
  for k = 1, n do
    local texts = {}
    for c = 1, #t.cols do
      -- CSS vertical-align of a cell shorter than its row
      local free = n - #parts[c]
      local va = row[c].valign
      local skip = va == "middle" and math.floor(free / 2) or (va == "bottom" and free or 0)
      texts[c] = parts[c][k - skip] or ""
    end
    local line, spans
    line, spans, xs = row_line(t, texts, groups, vbar)
    add(t, line, spans)
    if t.row_bg[r] then
      table.insert(t.hl, {
        row = #t.lines - 1,
        col_s = 0,
        col_e = #t.lines[#t.lines],
        group = t.row_bg[r],
        priority = 50,
      })
    end
  end
  return first_line, #t.lines - 1, xs
end

---A row number column first (row-number { display: block }): "#", each row's number (a
---group's head has none).
local function number_rows(t, css, row_nodes)
  if css:get("row-number").display == "none" then
    return
  end
  local g = css:hl("row-number")
  local w = math.max(1, #tostring(#t.cells))
  table.insert(t.cols, 1, { label = "#", align = "right", header_group = g })
  table.insert(t.widths, 1, w)
  table.insert(t.data_w, 1, w)
  local n = 0
  for r, row in ipairs(t.cells) do
    local head = row_nodes[r] and row_nodes[r]:has_class("group")
    n = head and n or n + 1
    table.insert(row, 1, { text = head and "" or tostring(n), group = g })
  end
  for _, f in ipairs(t.footer or {}) do
    table.insert(f, 1, { text = "", group = g })
  end
end

---The footer's lines (show.footer, charts/table/content.lua): a cell per column, as the
---rows' widths grow to fit them.
local function footer_cells(t, tnode, css)
  local g = css:hl("footer")
  t.footer = {}
  for k, f in ipairs(tnode.data.footer or {}) do
    t.footer[k] = {}
    for c, text in ipairs(f.texts) do
      t.footer[k][c] = { text = text, group = g }
      t.widths[c] = math.max(t.widths[c], W.width(text))
    end
  end
end

---Columns past `frozen` dropped from the right while the table is wider than `budget`
---(frozen_columns: a narrow window keeps the frozen ones); how many were.
local function drop_columns(t, frozen, budget, overhead_of)
  local dropped = 0
  local function total()
    local sum = 0
    for _, w in ipairs(t.widths) do
      sum = sum + w
    end
    return sum + overhead_of(#t.cols)
  end
  while #t.cols > math.max(frozen, 1) and total() > budget do
    local c = #t.cols
    table.remove(t.cols, c)
    table.remove(t.widths, c)
    table.remove(t.data_w, c)
    for _, row in ipairs(t.cells) do
      table.remove(row, c)
    end
    for _, f in ipairs(t.footer) do
      table.remove(f, c)
    end
    dropped = dropped + 1
  end
  return dropped
end

---The rows (rules between them with rule { display: block }), the footer under its rule
---and the bottom rule.
local function draw_body(t, row_nodes, show_lines)
  local chars = t.chars
  local v = t.rich and "│" or (chars and chars.v or "")
  local hits = t.hits
  for r, row in ipairs(t.cells) do
    if show_lines and r > 1 and t.border then
      if t.rich then
        add(t, rule(t, "├", "─", "┼", "┤"))
      else
        add(t, rule(t, chars.lt, chars.h, chars.x, chars.rt))
      end
    end
    local row_s, row_e, xs = draw_row(t, r, row, v)
    hits[#hits + 1] = { row_s = row_s, row_e = row_e, node = row_nodes[r] }
    for c, rc in ipairs(row) do
      if rc.node then
        hits[#hits + 1] =
          { row_s = row_s, row_e = row_e, x = xs[c].x, width = xs[c].width, node = rc.node }
      end
    end
  end
  if #t.footer > 0 then -- the footer under a rule (Grafana's table footer)
    if t.border then
      add(t, rule(t, chars.lt, chars.h, chars.x, chars.rt))
    end
    for _, f in ipairs(t.footer) do
      draw_row(t, #t.cells + 1, f, v)
    end
  end
  if t.border then
    if t.rich then
      add(t, rule(t, "└", "─", "┴", "┘"))
    else
      add(t, rule(t, chars.bl, chars.h, chars.bt, chars.br))
    end
  end
  return hits
end

---The table's width on its rows' regions, and the table's own region: its rows under its
---header, the header line its sticky header (view/sticky.lua).
local function table_region(t, hits, body_s, tnode)
  if #t.lines <= body_s then
    return
  end
  local width = 0
  for _, l in ipairs(t.lines) do
    width = math.max(width, W.width(l))
  end
  for _, h in ipairs(hits) do
    if not h.x then
      h.x, h.width = 0, width
    end
  end
  hits[#hits + 1] =
    { row_s = body_s, row_e = #t.lines - 1, x = 0, width = width, node = tnode, sticky = t.sticky }
end

---The columns with their widths and heights (the first row's cells) and header colors.
local function columns(tnode, row_nodes, header_nodes)
  local style, hl = require("dbdash.css.style"), require("dbdash.css.hl")
  local cols = vim.deepcopy(tnode.data.columns)
  for c, col in ipairs(cols) do
    local cn = row_nodes[1] and row_nodes[1].children[c]
    local cc = cn and style.get(cn) or {}
    col.width = col.width or cc.width
    col.height = col.height or cc.height
    col.header_group = header_nodes[c] and hl.group(style.get(header_nodes[c])) or nil
    col.header_node = header_nodes[c]
    col.label, col.marks =
      require("dbdash.render.charts.table.content").header_label(col.label, col.header_node)
  end
  return cols
end

---@param rs dbdash.db.ResultSet
---@param show table
---@param ctx dbdash.render.Ctx
---@return dbdash.render.Output
function M.render(rs, show, ctx)
  local css = ctx.css
  local style = require("dbdash.css.style")
  local content = require("dbdash.render.content")
  -- the table's DOM (charts/table/content.lua), built from the result before styles
  local tnode = content.root(css.node)
  if not tnode then
    return { lines = {}, hl = {} } -- nothing built (no result yet)
  end
  local tbl = style.get(tnode)
  local row_nodes = content.list(tnode, "row")
  -- table-wide cell settings: the first cell's (a cell part when there are no rows)
  local first = row_nodes[1] and content.list(row_nodes[1], "cell")[1]
  local cell = first and style.get(first) or css:get("cell")
  -- Box-drawing: "rich" (the default) mixes a heavy header with a light body (like rich);
  -- another border style draws all lines with it, none drops them.
  local rich = tbl.border == "rich"
  local chars = tbl.border ~= "none"
      and require("dbdash.render.borders").get(rich and "single" or tbl.border, "single")
    or nil
  local t = {
    cols = columns(tnode, row_nodes, content.list(tnode, "header")),
    lines = {},
    hl = {},
    rich = rich,
    chars = chars,
    border = chars ~= nil,
    pad = cell.padding[2],
    g_border = css:border_hl("table"),
    hits = {},
  }
  if #t.cols == 0 then
    add(t, "(no columns)", { { 0, #"(no columns)", ctx.css:hl("note") } })
    return { lines = t.lines, hl = t.hl }
  end
  -- Rows shown: at most table { line-clamp }.
  local hidden = 0
  local limit = tbl["line-clamp"]
  if limit and #row_nodes > limit then
    hidden = #row_nodes - limit
    row_nodes = { unpack(row_nodes, 1, limit) }
  end
  measure(t, row_nodes)
  footer_cells(t, tnode, css)
  number_rows(t, css, row_nodes)
  -- Overhead: the bars around and between the columns and the padding of every cell.
  local pad = t.pad
  local function overhead_of(n)
    return t.border and (n + 1 + 2 * pad * n) or (math.max(2 * pad, 1) * (n - 1))
  end
  local frozen = tonumber(show.frozen_columns ~= vim.NIL and show.frozen_columns or nil)
  local dropped = 0
  if frozen then -- the row number column (when it shows) is frozen too
    local keep = frozen + (#t.cols - #tnode.data.columns)
    dropped = drop_columns(t, keep, ctx.width, overhead_of)
  end
  local n = #t.cols
  fit(t.widths, math.max(ctx.width - overhead_of(n), MIN_COL * n), t.cols, t.data_w)
  draw_header(t, cell)
  local body_s = #t.lines
  local hits = draw_body(t, row_nodes, css:get("rule").display ~= "none")
  table_region(t, hits, body_s, tnode)
  local page = require("dbdash.render.charts.table.paging").line(tnode, ctx.css:hl("note"))
  if page then
    add(t, page.line, page.spans)
    for _, bt in ipairs(page.buttons) do
      local r = #t.lines - 1
      hits[#hits + 1] = { row_s = r, row_e = r, x = bt.x, width = bt.width, node = bt.node }
    end
  end
  local note
  if tnode.data.total == 0 then
    note = "(no rows)"
  elseif hidden > 0 then
    note = ("… %d more rows (table line-clamp)"):format(hidden)
  elseif rs.truncated then
    note = ("… showing the first %d rows (query.max_rows)"):format(#rs.rows)
  end
  if note then
    add(t, note, { { 0, #note, ctx.css:hl("note") } })
  end
  if dropped > 0 then
    local more = ("… %d more columns (frozen_columns: %d)"):format(dropped, frozen)
    add(t, more, { { 0, #more, ctx.css:hl("note") } })
  end
  return { lines = t.lines, hl = t.hl, hits = hits }
end

return M
