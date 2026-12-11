-- The table chart type (ARCHITECTURE.md#extending):
-- the rows as they are, sorted, formatted, colored by thresholds.
local paging = require("dbdash.render.charts.table.paging")

local M = {
  renderers = { "box", "record" }, -- (record: a row down the panel, a line per column)
  -- its page and filters: arguments (charts/table/paging.lua)
  args = paging.args,
  -- a header's marks (after its label; "" none): header { --sort-mark, --filter-mark }
  properties = (function()
    local syntax = require("dbdash.css.properties").syntax
    local mark = { inherited = false, initial = "", parse = syntax.string, damage = "relayout" }
    return { ["--sort-mark"] = mark, ["--filter-mark"] = mark }
  end)(),
  paging = function(show)
    local ok, p = pcall(paging.paging, show)
    return ok and p or nil
  end,
  -- what its thresholds reach: each column with thresholds, its most severe cell
  levels = function(rs, show)
    local T = require("dbdash.render.thresholds")
    local nn = require("dbdash.util.null").nn
    local out = {}
    for _, c in ipairs(nn(show.columns) or {}) do
      local th = nn(c.raw.thresholds)
      if th then
        local below = nn(c.raw.thresholds_below) == true
        local steps = T.steps(th, below)
        local idx = rs:col_index(c.name)
        local best = { level = 0, below = below, column = c.name }
        for _, row in ipairs(idx and rs.rows or {}) do
          local level, step = T.level(row[idx], steps, below)
          if level > best.level then
            best = { level = level, step = step, value = row[idx], below = below, column = c.name }
          end
        end
        out[c.name] = best
      end
    end
    return out
  end,
  -- turning pages, filtering (charts/table/actions.lua): where the table has them
  keys = {
    ["table[paging]"] = { ["]p"] = "next_page", ["[p"] = "prev_page" },
    -- its pager's buttons (on the page line)
    ["table[paging] button.next"] = { ["<CR>"] = "next_page" },
    ["table[paging] button.prev"] = { ["<CR>"] = "prev_page" },
    -- (a column's filter: columns.<name>.filter; s: its sortable header)
    ["table[filters]"] = { F = "clear_filters" },
    ["table cell.filterable"] = { f = "filter_by_value" },
    ["table header.filterable"] = { ["/"] = "filter" },
    ["table header"] = { s = "sort" },
    ["table[groups] row"] = { za = "toggle_group" },
    ["table[groups] row.group"] = { ["<CR>"] = "toggle_group" }, -- (its head, as a summary)
    ["table[groups]"] = { zM = "collapse_groups", zR = "expand_groups" },
    -- editing (where its rows change: a key and write.table or write.handler)
    ["table[write] cell"] = { i = "edit" },
    ["table[write][delete] row"] = { dd = "delete_row" },
    ["table[write][insert]"] = { o = "insert_row" },
    -- (write.autocommit: false: changes are staged until <C-s>; u undoes one)
    ["table[write][staging] row"] = { u = "undo_edit" },
    ["table[write][staging]"] = { ["<C-s>"] = "write_edits" },
  },
  actions = require("dbdash.render.charts.table.actions"),
  -- table > header[column], row > cell[column] (charts/table/content.lua)
  parts = require("dbdash.render.charts.table.content"),
  style = {
    ["table"] = { ["border-color"] = "DbDashBorder", border = "rich" },
    ["header"] = { color = "DbDashHeader" },
    -- a header's marks after its label: its column sorts (s), is sorted, has a filter (/)
    ["header.sortable"] = { ["--sort-mark"] = "⇅" },
    ["header[sort=asc]"] = { ["--sort-mark"] = "▲" },
    ["header[sort=desc]"] = { ["--sort-mark"] = "▼" },
    ["header.filterable"] = { ["--filter-mark"] = "⌕" },
    ["header.filtered"] = { color = "DbDashTitle" },
    ["rule"] = { display = "none" }, -- lines between table rows
    ["row-number"] = { display = "none", color = "DbDashMuted" }, -- a column of numbers
    ["footer"] = { color = "DbDashHeader" }, -- show.footer's lines
    -- a column's display: color-background (the class's color behind the text), pill
    ["cell.color-background.success"] = { ["background-color"] = "DiagnosticOk", color = "Normal" },
    ["cell.color-background.info"] = { ["background-color"] = "DiagnosticInfo", color = "Normal" },
    ["cell.color-background.warning"] = {
      ["background-color"] = "DiagnosticWarn",
      color = "Normal",
    },
    ["cell.color-background.danger"] = {
      ["background-color"] = "DiagnosticError",
      color = "Normal",
    },
    ["cell.pill"] = { ["background-color"] = "DbDashSeries1", color = "Normal" },
    -- changed since the last result (its title: the value it had)
    ["cell.changed"] = { ["background-color"] = "DbDashChanged" },
    -- a group's head (show.group_by)
    ["row.group"] = { color = "DbDashHeader" },
    -- the pager's buttons (show.paging): the one there is no page for muted
    ["table button"] = { color = "DbDashArgName" },
    ["table button:focus"] = { color = "DbDashTitle" },
    ["table button[disabled]"] = { color = "DbDashMuted" },
    -- staged edits: a cell changed, rows added and deleted, a row whose write failed
    ["cell.dirty"] = { ["background-color"] = "DbDashDirty" },
    ["row.new"] = { ["background-color"] = "DbDashNew" },
    ["row.deleted"] = { ["background-color"] = "DbDashDeleted" },
    ["row.error"] = { color = "DbDashError" },
    ["cell.error"] = { color = "DbDashError" }, -- a changed cell of it
  },
}

return M
