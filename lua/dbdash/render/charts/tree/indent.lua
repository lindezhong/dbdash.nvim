-- A tree as indented lines (ECharts tree layout orthogonal, orient LR, as text; an EXPLAIN
-- plan's shape): a node a line under its parent, ├─ and └─ before it, │ down from a
-- parent to its last child:
--   ● Hash Join 180
--   ├─ ● Seq Scan on orders 120  ██████▋
--   └─ ● Hash 60                 ███▍
--      └─ ● Seq Scan on users 60 ███▍
-- node { content } its marker (leaf { content, color } a leaf's), value { display: block }
-- its value after its name, bar { display: block } a bar of its share of the root's after
-- them, aligned.
local T = require("dbdash.render.charts.tree.common")
local W = require("dbdash.util.width")

local M = { name = "indent" }

function M.render(rs, show, ctx)
  local top, kids = T.tree(rs, show)
  if not top then
    return T.empty(ctx)
  end
  local eg = ctx.css:hl("edge")
  local tip = ctx.css:get("edge")["--arrow"] == true and "→ " or "─ " -- edge { --arrow }
  local rows = {} -- { text, spans }
  local function walk(n, prefix, connector)
    local marker, mg = T.marker(ctx, n)
    local line, spans = prefix .. connector, {}
    if #line > 0 then
      spans[#spans + 1] = { 0, #line, eg }
    end
    if marker ~= "" then
      spans[#spans + 1] = { #line, #line + #marker, mg }
      line = line .. marker .. " "
    end
    local label, ls = T.label(ctx, show, n, kids)
    for _, sp in ipairs(ls) do
      spans[#spans + 1] = { #line + sp[1], #line + sp[2], sp[3] }
    end
    rows[#rows + 1] = { text = line .. label, spans = spans, node = n }
    local ks = kids(n)
    for i, k in ipairs(ks) do
      local last = i == #ks
      local below = connector == "" and ""
        or (connector:sub(1, #"└") == "└" and "   " or "│  ")
      walk(k, prefix .. below, (last and "└" or "├") .. tip)
    end
  end
  walk(top, "", "")
  local out = { lines = {}, hl = {}, hits = {} }
  local bars = ctx.css:get("bar").display ~= "none"
  local at = 0
  for _, r in ipairs(rows) do
    at = math.max(at, W.width(r.text))
  end
  local bw = math.max(4, math.min(12, ctx.width - at - 2))
  for i, r in ipairs(rows) do
    local line = r.text
    if bars then -- a bar of its share of the root's, the bars in a column
      line = line .. (" "):rep(at - W.width(line) + 2)
      local bar = T.bar(top.value > 0 and r.node.value / top.value or 0, bw)
      r.spans[#r.spans + 1] = { #line, #line + #bar, ctx.css:hl("bar") }
      line = line .. bar
    end
    out.lines[i] = line
    out.hits[i] = T.hit(ctx, show, r.node, kids, i - 1, 0, W.width(line))
    for _, sp in ipairs(r.spans) do
      out.hl[#out.hl + 1] = { row = i - 1, col_s = sp[1], col_e = sp[2], group = sp[3] }
    end
  end
  return out
end

return M
