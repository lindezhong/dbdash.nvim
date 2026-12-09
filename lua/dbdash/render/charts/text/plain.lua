-- text/plain: the result as plain text, without a table. Each row is one piece of text:
-- its cells joined by show.separator (" "), NULL as cell.null { content } (""); newlines
-- in a cell start new lines, tabs expand to 8-column stops. The panel's columns order them
-- (hidden: left out), show.reverse puts the last row first, show.highlight gives lines
-- that match a pattern a class.
-- show.mode: markdown or code (code_language) highlight the rows as one text
-- (charts/text/markup.lua; Grafana's text panel modes).
-- Appearance (CSS): line { text-align, white-space (nowrap: cut instead of wrapping),
-- word-break (break-all), text-overflow, color }, line.<class>, line-number { display:
-- block }, chart { line-clamp: N } (lines shown).
local W = require("dbdash.util.width")

local M = { name = "plain" }

---Expand tabs to 8-column stops (by display width).
local function expand_tabs(line)
  if not line:find("\t", 1, true) then
    return line
  end
  local out, col = {}, 0
  for ch in W.chars(line) do
    if ch == "\t" then
      local n = 8 - col % 8
      out[#out + 1] = (" "):rep(n)
      col = col + n
    else
      out[#out + 1] = ch
      col = col + W.width(ch)
    end
  end
  return table.concat(out)
end

---The screen lines of a line `width` wide (wrapped, else cut: line { white-space:
---nowrap }), each { text, at } (its first byte's offset in the line).
local function pieces_of(line, width, ls)
  if ls["white-space"] == "nowrap" then
    -- CSS text-overflow: clip by default (the UA sheet), a string to mark the cut
    return { { text = W.truncate(line, width, require("dbdash.css").ellipsis(ls)), at = 0 } }
  end
  local out, pos = {}, 1
  for _, piece in ipairs(W.wrap(line, width, ls["word-break"] == "break-all" and "char" or "word")) do
    local s = piece ~= "" and line:find(piece, pos, true) or pos
    out[#out + 1] = { text = piece, at = s - 1 }
    pos = s + #piece
  end
  return out
end

---The logical lines of the line elements: { text, n (its element's number), node,
---spans }; show.mode markdown or code: the rows as one text, highlighted (markup.lua).
local function logical_lines(show, line_nodes, null_text)
  local NULL = require("dbdash.render.charts.text.content").NULL
  local out = {}
  for n, ln in ipairs(line_nodes) do
    local text = ln.text or ""
    if text:find(NULL, 1, true) then
      text = text:gsub(NULL, null_text)
    end
    for line in (text .. "\n"):gmatch("([^\n]*)\n") do
      out[#out + 1] = { text = expand_tabs(line), n = n, node = ln, spans = {} }
    end
  end
  local nn = require("dbdash.util.null").nn
  local mode = nn(show.mode) or "plain"
  if mode == "plain" then
    return out
  end
  local doc = {}
  for i, l in ipairs(out) do
    doc[i] = l.text
  end
  local lang = mode == "markdown" and "markdown" or (nn(show.code_language) or "plaintext")
  local lines, rows, spans =
    require("dbdash.render.charts.text.markup").highlight(table.concat(doc, "\n"), tostring(lang))
  local res = {}
  for i, t in ipairs(lines) do
    local src = out[rows[i] + 1]
    res[i] = { text = t, n = src.n, node = src.node, spans = {} }
  end
  for _, sp in ipairs(spans) do
    table.insert(res[sp[1] + 1].spans, { sp[2], sp[3], sp[4] })
  end
  return res
end

---@param _rs dbdash.db.ResultSet
---@param show table
---@param ctx dbdash.render.Ctx
---@return dbdash.render.Output
function M.render(_rs, show, ctx)
  local css = ctx.css
  local style = require("dbdash.css.style")
  local hl = require("dbdash.css.hl")
  -- the lines' DOM (charts/text/content.lua), one line element per row
  local root = require("dbdash.render.content").root(css.node)
  if not root then
    return { lines = {}, hl = {} } -- nothing built (no result yet)
  end
  local line_nodes = require("dbdash.render.content").list(root, "line")
  local null_text = css:get("cell", { classes = { "null" } }).content or ""
  local lines, hls = {}, {}
  if root.data.total == 0 then
    lines[#lines + 1] = "(no rows)"
    hls[#hls + 1] =
      { row = #lines - 1, col_s = 0, col_e = #"(no rows)", group = ctx.css:hl("note") }
    return { lines = lines, hl = hls }
  end
  -- After Bootstrap's text utilities and log viewers: line { text-align, white-space,
  -- word-break, text-overflow, color } per line element, line-number { display: block }
  -- (the lines' marker, like li::marker), chart { line-clamp } ("… N more lines").
  local numbers = css:get("line-number").display ~= "none"
  local body = {} -- { text, group, n, align }
  local nw = numbers and (#tostring(#line_nodes) + 1) or 0
  local width = math.max(ctx.width - nw, 10)
  local seen = {}
  for _, l in ipairs(logical_lines(show, line_nodes, null_text)) do
    local ls = style.get(l.node)
    local group = hl.group(ls)
    local align = ls["text-align"] ~= "start" and ls["text-align"] or "left"
    for _, piece in ipairs(pieces_of(l.text, width, ls)) do
      local spans = {} -- the highlights in the piece
      for _, sp in ipairs(l.spans) do
        local a = math.max(sp[1], piece.at) - piece.at
        local b = math.min(sp[2], piece.at + #piece.text) - piece.at
        if b > a then
          spans[#spans + 1] = { a, b, sp[3] }
        end
      end
      body[#body + 1] = {
        text = piece.text,
        group = group,
        n = not seen[l.n] and l.n or nil,
        align = align,
        node = l.node,
        spans = spans,
      }
      seen[l.n] = true
    end
  end
  local max = css:get()["line-clamp"]
  local hidden = 0
  if max and #body > max then
    hidden = #body - max
    body = { unpack(body, 1, max) }
  end
  local hits = {}
  for _, b in ipairs(body) do
    -- the line element's screen lines (hit testing)
    local last = hits[#hits]
    if last and last.node == b.node then
      last.row_e = #lines
    else
      hits[#hits + 1] = { row_s = #lines, row_e = #lines, node = b.node }
    end
    local prefix = ""
    if numbers then
      prefix = b.n and (string.rep(" ", nw - 1 - #tostring(b.n)) .. b.n .. " ")
        or string.rep(" ", nw)
    end
    local gap = width - W.width(b.text)
    local lead = b.align == "center" and math.floor(gap / 2) or (b.align == "right" and gap or 0)
    local line = prefix .. string.rep(" ", math.max(lead, 0)) .. b.text
    lines[#lines + 1] = line
    if numbers and b.n then
      hls[#hls + 1] =
        { row = #lines - 1, col_s = 0, col_e = #prefix, group = ctx.css:hl("line-number") }
    end
    if b.text ~= "" then
      local s = #line - #b.text
      hls[#hls + 1] = { row = #lines - 1, col_s = s, col_e = #line, group = b.group }
      for _, sp in ipairs(b.spans) do -- markdown, code: over the line's color
        hls[#hls + 1] = { row = #lines - 1, col_s = s + sp[1], col_e = s + sp[2], group = sp[3] }
      end
    end
  end
  if hidden > 0 then
    local note = ("… %d more lines (chart line-clamp)"):format(hidden)
    lines[#lines + 1] = note
    hls[#hls + 1] = { row = #lines - 1, col_s = 0, col_e = #note, group = ctx.css:hl("note") }
  end
  if root.data.truncated then
    local note = ("… showing the first %d rows (query.max_rows)"):format(root.data.total)
    lines[#lines + 1] = note
    hls[#hls + 1] = { row = #lines - 1, col_s = 0, col_e = #note, group = ctx.css:hl("note") }
  end
  return { lines = lines, hl = hls, hits = hits }
end

return M
