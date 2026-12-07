-- A table's row groups and merged cells (ARCHITECTURE.md#events; HTML's <tbody> and
-- rowspan):
--   show.group_by: <column> | { column, reduce: sum, collapsed: false }
--   show.merge:    [<column>, ...]
-- Rows of the same value of the group column are together, in the order their first row
-- has, each group under a head row (row.group: "▾ value (n)" in the group column's cell, the
-- group's `reduce` of each number column in its cells, lib/reduce as the footer has it).
-- A collapsed group (row.group.collapsed, "▸") shows its head only; show.collapsed, the
-- view's (:help dbdash-table-groups), maps a group's value to whether it is. A merged
-- column shows a value once while the rows under it have it too (in their group).
local nn = require("dbdash.util.null").nn

local M = {}

---@class dbdash.table.GroupBy
---@field column string
---@field reduce string
---@field collapsed boolean

---show.group_by, checked; nil without one. Raises a message.
---@return dbdash.table.GroupBy?
function M.group_by(show)
  local g = nn(show.group_by)
  if g == nil then
    return nil
  end
  if type(g) == "string" then
    g = { column = g }
  end
  if type(g) ~= "table" or type(nn(g.column)) ~= "string" then
    error("show.group_by is a column, or { column, reduce, collapsed }", 0)
  end
  local reduce = nn(g.reduce) or "sum"
  if not require("dbdash.render.charts.lib.reduce").known(reduce) then
    error(("show.group_by.reduce: unknown reduce '%s'"):format(tostring(reduce)), 0)
  end
  local collapsed = nn(g.collapsed)
  if collapsed ~= nil and type(collapsed) ~= "boolean" then
    error("show.group_by.collapsed is true or false", 0)
  end
  return { column = g.column, reduce = reduce, collapsed = collapsed == true }
end

---show.merge, checked: the columns; {} without it. Raises a message.
---@return string[]
function M.merge(show)
  local m = nn(show.merge)
  if m == nil then
    return {}
  end
  if type(m) == "string" then
    return { m }
  end
  if type(m) ~= "table" or not vim.islist(m) then
    error("show.merge is a list of columns", 0)
  end
  for _, c in ipairs(m) do
    if type(c) ~= "string" then
      error("show.merge is a list of columns", 0)
    end
  end
  return m
end

---Whether a group (its value as text) is collapsed: the view's choice, else the config's.
function M.collapsed(show, g, key)
  local view = nn(show.collapsed)
  if type(view) == "table" and view[key] ~= nil then
    return view[key] == true
  end
  return g.collapsed
end

---@class dbdash.table.Group
---@field key string its value as text ("" for NULL)
---@field value any
---@field rows any[][]
---@field collapsed boolean

---The rows in their groups: each group's rows in their order, the groups in the order of
---their first row. `text` writes a value as text (a cell's value attribute).
---@return dbdash.table.Group[]
function M.arrange(rs, rows, show, g, text)
  local ci = rs:col_index(g.column)
  if not ci then
    error(("show.group_by: no column '%s'"):format(g.column), 0)
  end
  local out, by_key = {}, {}
  for _, row in ipairs(rows) do
    local key = text(row[ci]) or ""
    local grp = by_key[key]
    if not grp then
      grp = { key = key, value = row[ci], rows = {}, collapsed = M.collapsed(show, g, key) }
      by_key[key] = grp
      out[#out + 1] = grp
    end
    grp.rows[#grp.rows + 1] = row
  end
  return out
end

---The cells merged: row -> { column name = true } for a value the row before it (in the
---same run of `rows`) has too.
---@param runs any[][][] lists of rows (the groups, or all rows)
function M.merged(rs, runs, columns, text)
  local out = {}
  if #columns == 0 then
    return out
  end
  local idx = {}
  for i, c in ipairs(columns) do
    idx[i] = rs:col_index(c)
    if not idx[i] then
      error(("show.merge: no column '%s'"):format(c), 0)
    end
  end
  for _, run in ipairs(runs) do
    for r = 2, #run do
      local row, prev = run[r], run[r - 1]
      for i, c in ipairs(columns) do
        -- (a column merges only while the ones before it in the list do: a tree)
        if text(row[idx[i]]) ~= text(prev[idx[i]]) then
          break
        end
        out[row] = out[row] or {}
        out[row][c] = true
      end
    end
  end
  return out
end

return M
