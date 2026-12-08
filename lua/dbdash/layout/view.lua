-- Layout of a dashboard view (Servo's layout: box tree -> fragment tree), from the
-- dashboard's document and computed styles:
--   view     the header block, then the panels in the grid formatting context
--            (layout/grid.lua; a dashboard of one panel is a grid of one)
--   panel    a block box (padding, border: paint/box.lua settings) stacking its rows:
--            the title line (inline: title, ⓘ; the status goes on it), the error (whole,
--            wrapped), the subtitle, the argument line, and the chart
--   chart    a replaced element: laid out at the size it gets; its raster comes from the
--            chart code (layout/replaced.lua)
-- The result is a tree of fragments; painting them is paint/init.lua's job.
local W = require("dbdash.util.width")
local box = require("dbdash.paint.box")
local css = require("dbdash.css")
local replaced = require("dbdash.layout.replaced")

local M = {}

---@class dbdash.layout.FragmentRow
---@field node dbdash.dom.Node?
---@field out dbdash.render.Output

---@class dbdash.layout.Fragment
---@field node dbdash.dom.Node?
---@field x integer
---@field y integer
---@field width integer
---@field height integer? nil: as tall as its content
---@field rows dbdash.layout.FragmentRow[]? block children (text rows), in order
---@field chart { node: dbdash.dom.Node, out: dbdash.render.Output }? the replaced element
---@field box table? box settings (padding, border, background, alignment)
---@field border_title table? the title drawn in the top border
---@field caption_bottom boolean?
---@field after dbdash.layout.FragmentRow? a row after the chart (caption-side: bottom)
---@field title_line { used: integer }? the panel has a title line; `used` cells of it show
---  the title and ⓘ (the rest is for its status)
---@field painted dbdash.render.Output? its display list item (paint/)

local function child(node, tag)
  return require("dbdash.dom.node").child(node, tag)
end

local function text(n)
  return n and n.text or nil
end

---The header of the view: the dashboard title and ⓘ, then an empty line; none without
---either (the global countdown is an overlay on its line).
---@return dbdash.render.Output
function M.header(d)
  local title = text(child(d.header_node, "header-title")) or ""
  local icon_node = child(d.header_node, "description-icon")
  local icon = text(icon_node)
  local countdown = require("dbdash.css").countdown(d.header_node) and d.cfg.refresh_all
  if not (d.cfg.title or countdown or icon) then
    return { lines = {}, hl = {} }
  end
  local line, hl =
    title, {
      {
        row = 0,
        col_s = 0,
        col_e = #title,
        group = css.hl_of(child(d.header_node, "header-title")),
      },
    }
  if icon then
    line = title ~= "" and (title .. " ") or ""
    hl[#hl + 1] = { row = 0, col_s = #line, col_e = #line + #icon, group = css.hl_of(icon_node) }
    line = line .. icon
  end
  return { lines = { line, "" }, hl = hl }
end

---The argument line of a panel (inline: arg-name=arg-value pairs), cut to `width`.
---@return dbdash.render.Output?
function M.args_line(p, width)
  local args = child(p.node, "args")
  if #args.children == 0 then
    return nil
  end
  local parts, spans, pos = {}, {}, 0
  local function put(str, group)
    if group then
      spans[#spans + 1] = { pos, pos + #str, group }
    end
    parts[#parts + 1] = str
    pos = pos + #str
  end
  for i = 1, #args.children, 2 do
    local name, value = args.children[i], args.children[i + 1]
    if i > 1 then
      put("  ")
    end
    put(name.text, css.hl_of(name))
    put("=")
    put(value.text, css.hl_of(value))
  end
  local line = W.truncate(table.concat(parts), width)
  local hl = {}
  for _, sp in ipairs(spans) do
    if sp[1] < #line then
      hl[#hl + 1] = { row = 0, col_s = sp[1], col_e = math.min(sp[2], #line), group = sp[3] }
    end
  end
  return { lines = { line }, hl = hl }
end

---The buttons of a panel's title line (show.buttons): "[ Label ]" each, shown ones.
---@return { text: string, node: dbdash.dom.Node }[]
local function title_buttons(p)
  local style = require("dbdash.css.style")
  local out = {}
  for _, b in ipairs(child(p.node, "panel-buttons").children) do
    if b.tag == "button" and style.get(b).display ~= "none" then
      out[#out + 1] = { text = "[ " .. (b.text or "") .. " ]", node = b }
    end
  end
  return out
end

---The title line of a panel: the title aligned in the room ⓘ and the buttons leave, then
---ⓘ, then the buttons. Empty when the panel has none of them (its status,
---view/dashboard.lua, may still go on the line). Hits: the buttons' cells in the line.
---@return string line, table[] spans, table[] hits
local function title_line(p, st, iw)
  local title_node, icon_node = child(p.node, "panel-title"), child(p.node, "description-icon")
  local name, icon = text(title_node) or "", text(icon_node)
  local buttons = title_buttons(p)
  local bw = 0
  for _, b in ipairs(buttons) do
    bw = bw + W.width(b.text) + 1
  end
  local room = math.max(iw - (icon and (W.width(icon) + 1) or 0) - bw, 1)
  local head, s0, e0 = box.title_line(name, room, st.title_align or "left", st.ellipsis)
  local spans = { { s0, e0, st.title_group } }
  if icon then
    head = (name ~= "" and head .. " " or "") .. icon
    spans[#spans + 1] = { #head - #icon, #head, css.hl_of(icon_node) }
  end
  local hits = {}
  for _, b in ipairs(buttons) do
    head = vim.trim(head) == "" and "" or (head:gsub("%s+$", "") .. " ")
    hits[#hits + 1] =
      { row_s = 0, row_e = 0, x = W.width(head), width = W.width(b.text), node = b.node }
    spans[#spans + 1] = { #head, #head + #b.text, css.hl_of(b.node) }
    head = head .. b.text
  end
  return head, spans, hits
end

---Has the panel a title line: a title or ⓘ, or a status to show on it (a source that sends
---data has a state; a countdown its style shows). Known without its current status, so
---a status that changes does not lay the panel out again.
local function has_title_line(p, head)
  return vim.trim(head) ~= "" or p.sends == true or (require("dbdash.css").countdown(p.node))
end

---The error of a panel, whole: "✗ " and its lines wrapped to `width`.
---@return dbdash.render.Output?
local function error_rows(p, width)
  local node = child(p.node, "error")
  local err = text(node)
  if not err then
    return nil
  end
  local group = css.hl_of(node)
  local out = { lines = {}, hl = {} }
  for i, line in ipairs(vim.split(err, "\n", { plain = true })) do
    local prefix = i == 1 and "✗ " or "  "
    for _, piece in ipairs(W.wrap(line, math.max(width - 2, 1), "word")) do
      local l = prefix .. piece
      out.lines[#out.lines + 1] = l
      out.hl[#out.hl + 1] = { row = #out.lines - 1, col_s = 0, col_e = #l, group = group }
      prefix = "  "
    end
  end
  return out
end

local layout_panel

---The cache key of a panel's layout: what it depends on (Servo keys its layout caches on
---the containing block; here also the data, the panel's subtree version and its show
---config, which still carries per-panel overrides).
local function panel_key(p, width, height, fill, exact)
  return table.concat({
    width,
    height or "",
    tostring(fill),
    tostring(exact),
    p.node and p.node.version or 0,
    p.values and #p.values or 0,
    vim.json.encode(p:show_config()),
  }, "|")
end

---Lay out a panel of a grid in a `width` x `height` cell. `fill`: the chart fills the
---cell (a fixed or fr row); `exact`: the box is `height` lines (else as tall as its
---content, for measuring min-content / max-content). The fragment is reused while
---nothing it depends on changed.
---@return dbdash.layout.Fragment
---A fragment from the panel's layout cache, else laid out by `build` and kept.
local function cached(p, kind, width, height, fill, exact, build)
  p.layout_cache = p.layout_cache or { n = 0, entries = {} }
  local cache = p.layout_cache
  local key = kind .. "|" .. panel_key(p, width, height, fill, exact)
  local hit = cache.entries[key]
  if hit and hit.rs == p.chart_node.result then
    M.stats.hits = M.stats.hits + 1
    return hit.frag
  end
  M.stats.misses = M.stats.misses + 1
  local frag = build()
  if cache.n > 16 then -- sizes come and go with the window: keep the cache small
    cache.entries, cache.n = {}, 0
  end
  -- keyed on the version after layout: styling parts the first time bumps it
  cache.entries[kind .. "|" .. panel_key(p, width, height, fill, exact)] =
    { rs = p.chart_node.result, frag = frag }
  cache.n = cache.n + 1
  return frag
end

function M.panel(p, width, height, fill, exact)
  return cached(p, "grid", width, height, fill, exact, function()
    return layout_panel(p, width, height, fill, exact)
  end)
end

---Layout cache counters (tests).
M.stats = { hits = 0, misses = 0 }

layout_panel = function(p, width, height, fill, exact)
  local show = vim.deepcopy(p:show_config())
  local scope = css.scope(p.node)
  local st = box.settings(scope)
  show.title = nil -- in the title line (or the box's top border) instead
  local iw, ih = box.inner(st, width, height)
  local head, spans, hits = title_line(p, st, iw)
  local frag = {
    node = p.node,
    x = 0,
    y = 0,
    width = width,
    height = exact and height or nil,
    box = st,
    rows = {},
  }
  local header = { lines = {}, hl = {} }
  if has_title_line(p, head) then
    -- the status (view/dashboard.lua) goes on this line after what it shows
    frag.title_line = { used = W.width((head:gsub("%s+$", ""))) }
    header.title_line = true -- (paint/: where the line is)
    header.lines[1] = head
    header.hits = hits
    for _, sp in ipairs(spans) do
      header.hl[#header.hl + 1] = { row = 0, col_s = sp[1], col_e = sp[2], group = sp[3] }
    end
  end
  if st.border then
    -- fieldset style: ╭─ Title ⓘ ──╮
    local lead = #head - #(head:gsub("^%s+", ""))
    frag.border_title = { text = vim.trim(head), spans = {}, hits = {} }
    for _, sp in ipairs(spans) do
      frag.border_title.spans[#frag.border_title.spans + 1] = { sp[1] - lead, sp[2] - lead, sp[3] }
    end
    for _, h in ipairs(hits) do -- (x: from the title's first cell; paint/ places it)
      local bh = vim.deepcopy(h)
      bh.x = h.x - lead
      frag.border_title.hits[#frag.border_title.hits + 1] = bh
    end
    header = nil
  end
  local sub_node = child(p.node, "subtitle")
  if sub_node.text and header then
    local sl, ss, se = box.title_line(sub_node.text, iw, st.title_align or "left", st.ellipsis)
    local row = #header.lines
    header.lines[row + 1] = sl
    header.hl[#header.hl + 1] = { row = row, col_s = ss, col_e = se, group = css.hl_of(sub_node) }
  end
  if header and #header.lines == 0 then
    header = nil
  end
  show.subtitle = nil
  local errors = error_rows(p, iw)
  local args_line = M.args_line(p, iw)
  local bh = ih
    - (header and #header.lines or 0)
    - (errors and #errors.lines or 0)
    - (args_line and 1 or 0)
  local body = replaced.raster(p, show, iw, bh, fill)
  body = box.position(body, st, iw, exact and bh or nil)
  -- the title under the chart
  frag.caption_bottom = scope:get("panel-title")["caption-side"] == "bottom"
  if header and not frag.caption_bottom then
    frag.rows[#frag.rows + 1] = { node = p.node, out = header }
  end
  if errors then
    frag.rows[#frag.rows + 1] = { node = child(p.node, "error"), out = errors }
  end
  if args_line then
    frag.rows[#frag.rows + 1] = { node = child(p.node, "args"), out = args_line }
  end
  frag.chart = { node = p.chart_node, out = body }
  if header and frag.caption_bottom then
    frag.after = { node = p.node, out = header }
  end
  return frag
end

---A panel's heights at `width` (CSS min-content / max-content): laid out and painted with
---its smallest plot and with its full plot. Cached until its result, error, style or width
---change (Servo caches intrinsic sizes per box the same way).
---@return integer hmin, integer hmax
function M.measure(p, width)
  local paint = require("dbdash.paint")
  local show = p:show_config()
  local key = vim.json.encode({
    width,
    show,
    child(p.node, "error").text or false,
    p.node and p.node.layout_version or 0,
  })
  local m = p.measured
  if not (m and m.rs == p.chart_node.result and m.key == key) then
    m = {
      rs = p.chart_node.result,
      key = key,
      hmin = #paint.fragment(M.panel(p, width, 0)).lines,
      hmax = #paint.fragment(M.panel(p, width, 100000)).lines,
    }
    p.measured = m
  end
  return m.hmin, m.hmax
end

---The items of a grid container (the dashboard, a group): its panels and groups that are
---displayed (not [hidden]), in order.
---@return { node: dbdash.dom.Node, panel: dbdash.Panel? }[]
local function items_of(d, node)
  local style = require("dbdash.css.style")
  local panel_of = {}
  for _, p in ipairs(d.panels) do
    panel_of[p.node] = p
  end
  local out = {}
  for _, c in ipairs(node.children) do
    if (c.tag == "panel" or c.tag == "section") and style.get(c).display ~= "none" then
      out[#out + 1] = { node = c, panel = panel_of[c] }
    end
  end
  return out
end

local measure_section

---A grid container's tracks and placement (layout/grid.lua) and its items' sizes at
---their cells: { lay, items, cells, wanted, tracks, nrows } or nil and the error.
local function plan(d, node, width)
  local L = require("dbdash.layout.grid")
  local style = require("dbdash.css.style")
  local items = items_of(d, node)
  local styles = {}
  for i, it in ipairs(items) do
    styles[i] = style.get(it.node)
  end
  local lay, err = L.from_styles(style.get(node), styles)
  if not lay then
    ---@cast err -nil
    local msg = ("style: %s%s: %s"):format(
      err.index and ("panel %d "):format(err.index) or "",
      err.field,
      err.message
    )
    return nil, msg
  end
  local cols = L.columns(lay.columns, width, lay.gap)
  local nrows = 0
  for _, pl in ipairs(lay.places) do
    nrows = math.max(nrows, pl.row + pl.row_span - 1)
  end
  local tracks = {}
  for r = 1, nrows do
    tracks[r] = lay.rows[r] or lay.auto_row
  end
  local cells, wanted = {}, {}
  for i, it in ipairs(items) do
    local pl = lay.places[i]
    local first, last = cols[pl.col], cols[pl.col + pl.span - 1]
    local w = last.x + last.width - first.x
    local hmin, hmax
    if it.panel then
      hmin, hmax = M.measure(it.panel, w)
    else
      hmin, hmax = measure_section(d, it.node, w)
    end
    cells[i] = { x = first.x, width = w }
    wanted[i] = { row = pl.row, row_span = pl.row_span, hmin = hmin, hmax = hmax }
  end
  return { lay = lay, items = items, cells = cells, wanted = wanted, tracks = tracks, nrows = nrows }
end

---Row heights of a plan in `avail` lines: heights, which fill, the rows' tops.
local function rows_of(g, avail)
  local L = require("dbdash.layout.grid")
  local gap = g.lay.row_gap
  local heights, fill = L.rows(g.tracks, g.wanted, avail - gap * math.max(g.nrows - 1, 0), gap)
  local top, y = {}, 0
  for r = 1, g.nrows do
    top[r] = y
    y = y + heights[r] + gap
  end
  return heights, fill, top, math.max(0, y - gap)
end

---A group's heights at `width` (min-content, max-content): its summary line, and its grid
---when it is open.
measure_section = function(d, node, width)
  if node.attrs.open == nil then
    return 1, 1
  end
  local g = plan(d, node, width)
  if not g then
    return 2, 2 -- (its error: a line)
  end
  local most = 0
  for _, w in ipairs(g.wanted) do
    most = most + w.hmax + g.lay.row_gap
  end
  local _, _, _, hmin = rows_of(g, 0)
  local _, _, _, hmax = rows_of(g, most)
  return 1 + hmin, 1 + math.max(hmin, hmax)
end

---A group's summary line as a fragment: ▾ / ▸ and its title.
local function summary_fragment(node, width)
  local summary = child(node, "summary")
  local line = W.truncate((node.attrs.open and "▾ " or "▸ ") .. (summary.text or ""), width)
  return {
    node = summary,
    width = width,
    height = 1,
    box = { pad = { 0, 0, 0, 0 } },
    rows = {
      {
        node = summary,
        out = {
          lines = { line },
          hl = { { row = 0, col_s = 0, col_e = #line, group = css.hl_of(summary) } },
        },
      },
    },
  }
end

---Lay out a grid container's items in `width` x `avail` at (ox, oy): panels in their
---cells, a group's summary line then its own grid (when open); fragments into `frags`.
---@return string? err
local function grid_at(d, node, width, avail, ox, oy, frags)
  local g, err = plan(d, node, width)
  if not g then
    return err
  end
  local heights, fill, top = rows_of(g, avail)
  for i, it in ipairs(g.items) do
    local pl, c = g.lay.places[i], g.cells[i]
    local h, f = g.lay.row_gap * (pl.row_span - 1), false
    for r = pl.row, pl.row + pl.row_span - 1 do
      h = h + heights[r]
      f = f or fill[r]
    end
    local x, y = ox + c.x, oy + top[pl.row]
    if it.panel then
      local frag = M.panel(it.panel, c.width, h, f, true)
      frag.x, frag.y, frag.height = x, y, h
      frags[#frags + 1] = frag
    else
      local frag = summary_fragment(it.node, c.width)
      frag.x, frag.y = x, y
      frags[#frags + 1] = frag
      if it.node.attrs.open ~= nil then
        local e = grid_at(d, it.node, c.width, h - 1, x, y + 1, frags)
        if e then
          return e
        end
      end
    end
  end
end

---The grid formatting context: tracks, placement, row sizing (layout/grid.lua), then each
---panel laid out in its cell; a group (section) is an item of its own (a row: section {
---grid-column: 1 / -1 }) with its summary line over its own grid (its tracks the
---dashboard's: inherit).
---@return { fragments: dbdash.layout.Fragment[], error: string? }
function M.grid(d, width, avail)
  local frags = {}
  local err = grid_at(d, d.doc.root, width, avail, 0, 0, frags)
  if err then
    return { fragments = {}, error = err }
  end
  return { fragments = frags }
end

---@class dbdash.layout.View
---@field header dbdash.render.Output
---@field grid { fragments: dbdash.layout.Fragment[], error: string? }

---Lay out the whole view at `width` x `height`.
---@return dbdash.layout.View
function M.reflow(d, width, height)
  local header = M.header(d)
  local avail = height - #header.lines
  return { header = header, grid = M.grid(d, width, avail) }
end

return M
