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

---The pager's buttons of the page shown (rs.paging; `n` its rows): Prev ([disabled] on the
---first page), Next ([disabled] on the last: by the count, else a short page); none
---without pages.
---@return table[] fields (render/content: text, classes, attrs)
function M.pager(pg, n)
  if not pg then
    return {}
  end
  local last = pg.count and pg.size and math.max(1, math.ceil(pg.count / pg.size))
  local at_last = (last and pg.page >= last) or (not last and pg.size and n < pg.size)
  return {
    { text = "‹ Prev", classes = { "prev" }, attrs = { disabled = pg.page <= 1 and "" or nil } },
    { text = "Next ›", classes = { "next" }, attrs = { disabled = at_last and "" or nil } },
  }
end

---The page line of table node `tnode`: its pager's buttons about the page's note
---("[ ‹ Prev ]  page 2 of 10 (487 rows)  [ Next › ]"), their regions ({ x, width, node }:
---the caller puts them on its row); nil without pages.
---@return { line: string, spans: table[], buttons: table[] }?
function M.line(tnode, note_hl)
  local text = M.note(tnode.data.paging)
  if not text then
    return nil
  end
  local style, hl, W =
    require("dbdash.css.style"), require("dbdash.css.hl"), require("dbdash.util.width")
  local prev, nxt
  for _, c in ipairs(tnode.children) do
    if c.tag == "button" then
      if c:has_class("prev") then
        prev = c
      elseif c:has_class("next") then
        nxt = c
      end
    end
  end
  local parts, spans, buttons, x, bytes = {}, {}, {}, 0, 0
  local function put(s, group, node)
    parts[#parts + 1] = s
    spans[#spans + 1] = { bytes, bytes + #s, group }
    if node then
      buttons[#buttons + 1] = { x = x, width = W.width(s), node = node }
    end
    x, bytes = x + W.width(s), bytes + #s
  end
  if prev then
    put("[ " .. prev.text .. " ]", hl.group(style.get(prev)), prev)
    put("  ")
  end
  put(text, note_hl)
  if nxt then
    put("  ")
    put("[ " .. nxt.text .. " ]", hl.group(style.get(nxt)), nxt)
  end
  return { line = table.concat(parts), spans = spans, buttons = buttons }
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
