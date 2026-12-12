-- A table's actions (ARCHITECTURE.md#events): turning pages, filtering by a cell's value
-- or a header's input, clearing the filters (arguments: the panel queries again), sorting
-- by a header's column (the rows shown), opening and closing groups, editing cells and
-- rows. They act through the dashboard's commands (ev.dashboard).
local paging = require("dbdash.render.charts.table.paging")

local M = {}

---A warning (through the dashboard's commands: view/notifier).
local function warn(ev, msg)
  ev.dashboard.warn(msg)
end

---The panel's result and its page (rs.paging), or a warning.
local function pages(ev)
  local p = ev.detail.panel
  local rs = p and p.state.result
  if not (rs and rs.paging) then
    warn(ev, "this table has no pages (show.paging)")
    return nil
  end
  return p, rs
end

---Turn `step` pages (a count: that many), not past the first, nor the last: the count's,
---else a page shorter than its size.
local function turn(ev, step)
  local p, rs = pages(ev)
  if not (p and rs) then
    return
  end
  local pg = rs.paging
  local to = pg.page + step * math.max(1, ev.detail.count or 0)
  if to < 1 then
    to = 1
  end
  local last = pg.count and pg.size and math.max(1, math.ceil(pg.count / pg.size))
  if last and to > last then
    to = last
  elseif not last and step > 0 and pg.size and #rs.rows < pg.size then
    to = pg.page -- (a short page is the last)
  end
  if to == pg.page then
    return warn(ev, step > 0 and "the last page" or "the first page")
  end
  ev.dashboard.set_panel_args(ev.detail.dashboard, p, { [p:paging().page] = to })
end

function M.next_page(ev)
  turn(ev, 1)
end

function M.prev_page(ev)
  turn(ev, -1)
end

---The filter of a column (its columns.<name>.filter), or a warning.
local function filter_of(ev, p, column)
  for _, f in ipairs(paging.filters(p.cfg.show)) do
    if f.column == column then
      return f
    end
  end
  warn(
    ev,
    ("column %s has no filter (columns.%s.filter)"):format(tostring(column), tostring(column))
  )
end

---Set filters (argument -> value), back to the first page.
local function set_filters(ev, p, values)
  local pg = p:paging()
  if pg then
    values[pg.page] = 1
  end
  ev.dashboard.set_panel_args(ev.detail.dashboard, p, values)
end

---A cell: its column's filter is its value.
function M.filter_by_value(ev)
  local cell, p = ev.target, ev.detail.panel
  if cell.tag ~= "cell" or not cell.data then
    return warn(ev, "not on a cell")
  end
  local f = filter_of(ev, p, cell.data.name)
  if f then
    set_filters(ev, p, { [f.arg] = cell.attrs.value or "" })
  end
end

---The result column of a header or of one of its marks (its label may be another).
local function header_column(ev)
  local h = ev.target
  if h.tag == "sort-mark" or h.tag == "filter-mark" then
    h = h.parent
  end
  if h.tag ~= "header" then
    return nil
  end
  local t = h.parent
  for i, c in ipairs(require("dbdash.render.content").list(t, "header")) do
    if c == h then
      return t.data.columns[i].name
    end
  end
end

---A header: its column's filter, asked for (empty: none).
function M.filter(ev)
  local p = ev.detail.panel
  local column = header_column(ev)
  if not column then
    return warn(ev, "not on a header")
  end
  local f = filter_of(ev, p, column)
  if not f then
    return
  end
  local spec = p:arg_spec(f.arg)
  local cur = spec and require("dbdash.args").value(spec, p.d.arg_state)
  vim.ui.input({
    prompt = column .. ": ",
    default = (cur ~= nil and cur ~= vim.NIL) and tostring(cur) or "",
  }, function(text)
    if text then
      set_filters(ev, p, { [f.arg] = text })
    end
  end)
end

---Every filter empty.
function M.clear_filters(ev)
  local p = ev.detail.panel
  local values = {}
  for _, f in ipairs(paging.filters(p.cfg.show)) do
    values[f.arg] = ""
  end
  if next(values) == nil then
    return warn(ev, "this table has no filters (a column's filter)")
  end
  set_filters(ev, p, values)
end

---A header: sort by its column (ascending, descending, as configured).
function M.sort(ev)
  local column = header_column(ev)
  if not column then
    return warn(ev, "not on a header")
  end
  ev.dashboard.sort(ev.detail.dashboard, ev.detail.panel, column)
end

-- Groups (show.group_by): open and closed as the view has them (show.collapsed).

---The groups' values (as text) and whether each is collapsed, as shown.
local function groups_shown(ev)
  local out = {}
  local t = ev.target
  while t and t.tag ~= "table" do
    t = t.parent
  end
  for _, r in ipairs(t and require("dbdash.render.content").list(t, "row") or {}) do
    if r.data and r.data.group then
      out[r.data.group] = r:has_class("collapsed")
    end
  end
  return out
end

---za on a group's head (or a row of it): it opens or closes.
function M.toggle_group(ev)
  local row = ev.target
  while row and row.tag ~= "row" do
    row = row.parent
  end
  local key = row and row.data and row.data.group
  if not key then
    return warn(ev, "not on a group's head")
  end
  local p = ev.detail.panel
  local view = vim.deepcopy(p.style.collapsed or {})
  view[key] = not row:has_class("collapsed")
  ev.dashboard.set_style(ev.detail.dashboard, p, "collapsed", view)
end

---zM / zR: every group closed / open.
local function all_groups(ev, collapsed)
  local view = {}
  for key in pairs(groups_shown(ev)) do
    view[key] = collapsed
  end
  ev.dashboard.set_style(ev.detail.dashboard, ev.detail.panel, "collapsed", view)
end

function M.collapse_groups(ev)
  all_groups(ev, true)
end

function M.expand_groups(ev)
  all_groups(ev, false)
end

-- Editing (view/edits.lua through the dashboard's commands): staged until <C-s> writes.

function M.edit(ev)
  ev.dashboard.edit_cell(ev.detail.dashboard, ev.detail.panel, ev.target)
end

function M.insert_row(ev)
  ev.dashboard.insert_row(ev.detail.dashboard, ev.detail.panel)
end

function M.delete_row(ev)
  ev.dashboard.delete_row(ev.detail.dashboard, ev.detail.panel, ev.target)
end

function M.undo_edit(ev)
  ev.dashboard.undo_edit(ev.detail.dashboard, ev.detail.panel, ev.target)
end

function M.write_edits(ev)
  ev.dashboard.write_edits(ev.detail.dashboard, ev.detail.panel)
end

return M
