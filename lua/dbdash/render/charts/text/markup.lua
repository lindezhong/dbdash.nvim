-- A text chart's markdown and code (show.mode, Grafana's text panel modes): the text parsed
-- by Neovim's treesitter (a string parser, its injections too: markdown's inline parts, a
-- fenced block's language) and highlighted by the language's highlights query, each
-- capture's group "@<capture>.<lang>" as in a buffer; what the query conceals is taken out
-- (or replaced by its character), the lines it conceals left out, as a buffer with
-- conceallevel 2 shows them. Without the language's parser the text stays as it is.
local M = {}

---The rows' ranges of a node's range (a range over rows split at their ends).
---@return { [1]: integer, [2]: integer, [3]: integer }[] rows { row, col_s, col_e }
local function per_row(lines, sr, sc, er, ec)
  local out = {}
  for r = sr, er do
    local line = lines[r + 1]
    if line then
      local s, e = r == sr and sc or 0, r == er and ec or #line
      if e > s or (r == sr and r == er and e == s) then
        out[#out + 1] = { r, s, math.min(e, #line) }
      end
    end
  end
  return out
end

---The captures of `text` in `lang`: highlights { row, col_s, col_e, group }, conceals
---{ row, col_s, col_e, replacement } and the rows left out; nil without a parser.
local function captures(text, lang, lines)
  text = text .. "\n" -- a last line ends (markdown's closing fence is only one then)
  local ok, parser = pcall(vim.treesitter.get_string_parser, text, lang)
  if not ok or not parser or not pcall(parser.parse, parser, true) then
    return nil
  end
  local spans, conceals, drop = {}, {}, {}
  parser:for_each_tree(function(tree, ltree)
    local tlang = ltree:lang()
    local qok, q = pcall(vim.treesitter.query.get, tlang, "highlights")
    if not qok or not q then
      return
    end
    for id, node, md in q:iter_captures(tree:root(), text) do
      local name = q.captures[id]
      local m = md and md[id] or {}
      local conceal = m.conceal or (md and md.conceal)
      local lines_hidden = m.conceal_lines or (md and md.conceal_lines)
      local sr, sc, er, ec = node:range()
      if lines_hidden then
        for r = sr, (ec == 0 and er > sr) and er - 1 or er do
          drop[r] = true
        end
      elseif conceal then
        for _, p in ipairs(per_row(lines, sr, sc, er, ec)) do
          conceals[#conceals + 1] = { p[1], p[2], p[3], conceal }
        end
      elseif
        not name:find("^_")
        and name ~= "spell"
        and name ~= "nospell"
        and name ~= "conceal"
      then
        for _, p in ipairs(per_row(lines, sr, sc, er, ec)) do
          if p[3] > p[2] then
            spans[#spans + 1] = { p[1], p[2], p[3], "@" .. name .. "." .. tlang }
          end
        end
      end
    end
  end)
  return spans, conceals, drop
end

---A row with its conceals applied: its text, and each byte's new column (0..#line).
local function conceal_row(line, list)
  table.sort(list, function(a, b)
    return a[2] < b[2]
  end)
  local parts, map, at, pos = {}, {}, 0, 0
  local function keep(to)
    for c = at, to - 1 do
      map[c] = pos + (c - at)
    end
    if to > at then
      parts[#parts + 1] = line:sub(at + 1, to)
      pos = pos + (to - at)
    end
    at = math.max(at, to)
  end
  for _, c in ipairs(list) do
    if c[2] >= at then
      keep(c[2])
      for k = c[2], c[3] - 1 do
        map[k] = pos
      end
      parts[#parts + 1] = c[4]
      pos = pos + #c[4]
      at = c[3]
    end
  end
  keep(#line)
  map[#line] = pos
  return table.concat(parts), map
end

---`text` highlighted as `lang`: its lines (concealed parts taken out, concealed lines left
---out), each one's row in `text`, and the highlights { row, col_s, col_e, group } of the
---lines returned.
---@return string[] lines
---@return integer[] rows
---@return { [1]: integer, [2]: integer, [3]: integer, [4]: string }[] spans
function M.highlight(text, lang)
  local lines = vim.split(text, "\n", { plain = true })
  local rows = {}
  for r = 1, #lines do
    rows[r] = r - 1
  end
  local spans, conceals, drop = captures(text, lang, lines)
  if not spans or not conceals or not drop then
    return lines, rows, {}
  end
  local by_row = {}
  for _, c in ipairs(conceals) do
    by_row[c[1]] = by_row[c[1]] or {}
    table.insert(by_row[c[1]], c)
  end
  local out, out_rows, maps, new_row = {}, {}, {}, {}
  for r, line in ipairs(lines) do
    if not drop[r - 1] then
      local t, map = conceal_row(line, by_row[r - 1] or {})
      out[#out + 1], out_rows[#out_rows + 1] = t, r - 1
      maps[r - 1], new_row[r - 1] = map, #out - 1
    end
  end
  local out_spans = {}
  for _, s in ipairs(spans) do
    local map = maps[s[1]]
    if map then
      local a, b = map[s[2]], map[s[3]]
      if a and b and b > a then
        out_spans[#out_spans + 1] = { new_row[s[1]], a, b, s[4] }
      end
    end
  end
  return out, out_rows, out_spans
end

return M
