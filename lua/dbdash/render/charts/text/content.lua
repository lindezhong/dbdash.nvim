-- A text chart's content as DOM: chart > lines > line, one line element per result row
-- (like one <div> per log entry; the screen lines a long one wraps into are layout's line
-- boxes, not elements), in show.reverse order, with the class of the first show.highlight
-- rule whose pattern matches and of its level (show.level_column: a column of them, or
-- auto: the first level word in the line, as Grafana's). A line's text is its cells joined
-- by show.separator; a NULL cell is the character "\1" there, which layout replaces with
-- cell.null { content }. show.dedup collapses repeated lines (Grafana's dedup), counting
-- them (×N); show.pretty_json indents a line that is JSON. A line's title (its tooltip) is
-- its whole text.
local content = require("dbdash.render.content")
local tbl = require("dbdash.render.format")

local M = {}

M.NULL = "\1"

local nn = require("dbdash.util.null").nn

function M.key(show)
  return {
    show.column_list,
    show.separator,
    show.reverse,
    show.highlight,
    show.level_column,
    show.dedup,
    show.pretty_json,
    show.mode,
    show.code_language,
    show.min_level,
  }
end

-- Grafana's log levels (getLogLevel), the words of each, in order of severity (M.RANK:
-- show.min_level leaves out the lines of a lower one)
local LEVELS = {
  { "critical", { "critical", "crit", "fatal", "emerg", "alert" } },
  { "error", { "error", "err", "eror" } },
  { "warning", { "warning", "warn" } },
  { "info", { "info", "information", "informational", "notice" } },
  { "debug", { "debug", "dbug" } },
  { "trace", { "trace" } },
}

M.RANK = {}
for i, l in ipairs(LEVELS) do
  M.RANK[l[1]] = #LEVELS - i + 1 -- trace 1 .. critical 6
end

---The level of `text`: of its own (a level_column value), or of the first word of a level
---in it (auto); nil when it has none.
function M.level(text)
  local lower = text:lower()
  for _, l in ipairs(LEVELS) do
    for _, w in ipairs(l[2]) do
      if lower:find("%f[%w]" .. w .. "%f[%W]") then
        return l[1]
      end
    end
  end
  return nil
end

---A line's key for show.dedup: exact (as it is), numbers (its numbers as one), signature
---(its letters and numbers dropped: only its shape); nil without dedup.
function M.dedup_key(text, mode)
  if mode == "exact" then
    return text
  elseif mode == "numbers" then
    return (text:gsub("%d+%.?%d*", "0"))
  elseif mode == "signature" then
    return (text:gsub("[%w]+", ""))
  end
  return nil
end

---JSON text indented by two spaces a level (its keys in order), or nil when it is not JSON
---(an object or an array).
function M.pretty_json(text)
  local trimmed = vim.trim(text)
  if not trimmed:match("^[%[{]") then
    return nil
  end
  local ok, v = pcall(require("dbdash.util.json").parse, trimmed)
  if not ok then
    return nil
  end
  local map = require("dbdash.util.map")
  local function show(x, ind)
    if x == vim.NIL or x == nil then
      return "null"
    elseif type(x) == "string" then
      return vim.json.encode(x)
    elseif type(x) ~= "table" then
      return tostring(x)
    end
    local json = require("dbdash.util.json")
    if json.is_double(x) or json.is_int64(x) then -- a number kept as it was written
      return tostring(x)
    end
    local pad, inner = ("  "):rep(ind), ("  "):rep(ind + 1)
    local parts = {}
    if map.is_list(x) then
      for _, e in ipairs(x) do
        parts[#parts + 1] = inner .. show(e, ind + 1)
      end
      return #parts == 0 and "[]" or "[\n" .. table.concat(parts, ",\n") .. "\n" .. pad .. "]"
    end
    for k, e in map.pairs(x) do
      parts[#parts + 1] = inner .. vim.json.encode(tostring(k)) .. ": " .. show(e, ind + 1)
    end
    return #parts == 0 and "{}" or "{\n" .. table.concat(parts, ",\n") .. "\n" .. pad .. "}"
  end
  return show(v, 0)
end

---Column indexes to show: show.column_list (names, or { column = ... }) or all of them.
local function columns(rs, show)
  local list = nn(show.column_list)
  if not list or #list == 0 then
    local all = {}
    for i = 1, #rs.columns do
      all[i] = i
    end
    return all
  end
  local by_name = {}
  for i, c in ipairs(rs.columns) do
    by_name[c.name] = by_name[c.name] or i
  end
  local out = {}
  for _, spec in ipairs(list) do
    local name = type(spec) == "table" and nn(spec.column) or spec
    local i = by_name[tostring(name)]
    if not i then
      require("dbdash.util.error").raise(
        "render",
        ("column_list: no column '%s' in the result"):format(tostring(name))
      )
    end
    out[#out + 1] = i
  end
  return out
end

---A cell as text: strings as they are, other values as the table shows them.
local function cell_text(v, ltype)
  if v == nil or v == vim.NIL then
    return M.NULL
  end
  if type(v) == "string" and ltype ~= "bytes" then
    return v
  end
  return (tbl.value_text(v, ltype, ""))
end

---@return dbdash.dom.Node lines
function M.build(chart, rs, show)
  local root = require("dbdash.css").scope(chart):part("lines")
  local cols = columns(rs, show)
  local sep = nn(show.separator) or " "
  local rules = {}
  for _, r in ipairs(nn(show.highlight) or {}) do
    local ok, re = pcall(vim.regex, tostring(nn(r.pattern) or ""))
    if not ok then
      require("dbdash.util.error").raise(
        "render",
        ("show.highlight: invalid pattern %q"):format(tostring(nn(r.pattern)))
      )
    end
    rules[#rules + 1] = { re = re, class = nn(r.class) or "warning" }
  end
  local rows = rs.rows
  if nn(show.reverse) == true then
    rows = {}
    for k = #rs.rows, 1, -1 do
      rows[#rows + 1] = rs.rows[k]
    end
  end
  local lc = nn(show.level_column)
  local li = lc
    and lc ~= "auto"
    and require("dbdash.render.charts.lib.common").col(rs, lc, "level_column")
  local lines = {} -- { text, level, count }: consecutive repeats collapsed (show.dedup)
  local mode, last_key = nn(show.dedup), nil
  local min = M.RANK[tostring(nn(show.min_level))]
  for _, row in ipairs(rows) do
    local parts = {}
    for k, i in ipairs(cols) do
      parts[k] = cell_text(row[i], rs.columns[i].type)
    end
    local text = table.concat(parts, sep):gsub("\r\n", "\n"):gsub("\r", "")
    if nn(show.pretty_json) == true then
      text = M.pretty_json(text) or text
    end
    local level = li and M.level(tostring(row[li] ~= vim.NIL and row[li] or ""))
      or (lc == "auto" and M.level(text:gsub(M.NULL, "")))
      or nil
    -- below show.min_level: left out (a line of no level stays)
    if not (min and level and M.RANK[level] < min) then
      local key = M.dedup_key(text, mode)
      if key and key == last_key then
        lines[#lines].count = lines[#lines].count + 1
      else
        lines[#lines + 1] = { text = text, level = level, count = 1 }
      end
      last_key = key
    end
  end
  content.set(root, { data = { total = #rs.rows, truncated = rs.truncated or false } })
  content.children(root, "line", lines, function(l)
    local text = l.count > 1 and (l.text .. "  ×" .. l.count) or l.text
    local plain = l.text:gsub(M.NULL, "")
    local classes = { l.level }
    for _, r in ipairs(rules) do
      if r.re:match_str(plain) then
        table.insert(classes, 1, r.class)
        break
      end
    end
    -- its tooltip: the whole line (one cut to the width shown whole)
    return { text = text, classes = #classes > 0 and classes or nil, attrs = { title = plain } }
  end)
  return root
end

return M
