-- A table's pages and filters (ARCHITECTURE.md#events): arguments its keys set and its
-- query's template reads.
--   show.paging:  { page: args.page, size: 50 | args.size, count: "<query>" }
--   show.filters: { <column>: args.<name> }
-- The table defines the arguments it names (a page an int, 1 the first; a size an int; a
-- filter a string, empty: no filter) unless the panel or the config declares them.
local nn = require("dbdash.util.null").nn

local M = {}

---The argument an `args.<name>` value names; nil for anything else.
---@return string?
function M.arg(v)
  return type(v) == "string" and v:match("^args%.([%a_][%w_]*)$") or nil
end

---show.paging, checked: { page, size, count }; nil without one. Raises a message.
---@return dbdash.render.Paging?
function M.paging(show)
  local p = nn(show.paging)
  if p == nil then
    return nil
  end
  if type(p) ~= "table" then
    error("show.paging is a mapping: { page: args.page, size: 50, count: <query> }", 0)
  end
  local page = M.arg(nn(p.page))
  if not page then
    error("show.paging.page names the argument of the page: args.<name>", 0)
  end
  local size = nn(p.size) or 50
  if not (M.arg(size) or (type(size) == "number" and size >= 1 and size == math.floor(size))) then
    error("show.paging.size is a number of rows or an argument: args.<name>", 0)
  end
  local count = nn(p.count)
  if count ~= nil and (type(count) ~= "string" or count == "") then
    error("show.paging.count is a query (its first value: the rows of every page)", 0)
  end
  return { page = page, size = M.arg(size) or size, count = count }
end

---show.filters, checked: { column, arg } in the columns' order. Raises a message.
---@return { column: string, arg: string }[]
function M.filters(show)
  local f = nn(show.filters)
  if f == nil then
    return {}
  end
  if type(f) ~= "table" or vim.islist(f) then
    error("show.filters is a mapping of columns to arguments: { status: args.status }", 0)
  end
  local map = require("dbdash.util.map")
  local cols = map.is_map(f) and map.keys(f) or vim.tbl_keys(f)
  if not map.is_map(f) then
    table.sort(cols)
  end
  local out = {}
  for _, c in ipairs(cols) do
    local name = M.arg(nn(f[c]))
    if not name then
      error(("show.filters.%s names an argument: args.<name>"):format(c), 0)
    end
    out[#out + 1] = { column = c, arg = name }
  end
  return out
end

---The line of the page shown (rs.paging): "page 2 of 10 (487 rows)", "page 2" without a
---count (and the count's error); nil without pages.
---@return string?
function M.note(pg)
  if not pg then
    return nil
  end
  local text = ("page %d"):format(pg.page)
  if pg.count and pg.size then
    text = ("page %d of %d (%d rows)"):format(
      pg.page,
      math.max(1, math.ceil(pg.count / pg.size)),
      pg.count
    )
  elseif pg.count_error then
    text = text .. " (count: " .. pg.count_error:gsub("\n.*", "") .. ")"
  end
  return text
end

---The arguments the table defines (render/registry.lua `args`); none when show.paging or
---show.filters is wrong ([chart table] tells).
---@return dbdash.ArgSpec[]
function M.args(show)
  local ok, p = pcall(M.paging, show)
  local okf, filters = pcall(M.filters, show)
  local out = {}
  if ok and p then
    out[#out + 1] = {
      name = p.page,
      type = "int",
      default = 1,
      show = false,
      description = "The page of the table (1 the first)",
    }
    if type(p.size) == "string" then
      out[#out + 1] = {
        name = p.size,
        type = "int",
        default = 50,
        show = false,
        description = "Rows of a page of the table",
      }
    end
  end
  for _, f in ipairs(okf and filters or {}) do
    out[#out + 1] = {
      name = f.arg,
      type = "string",
      show = true,
      description = ("The table's rows whose %s is this (empty: all)"):format(f.column),
    }
  end
  return out
end

return M
