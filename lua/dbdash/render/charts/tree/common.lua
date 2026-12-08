-- What a tree chart's renderers share (ECharts tree): the tree of the rows (lib/tree: a
-- path column, or id and parent columns; label_column, value_column), drawn from its root
-- (the rows' one root, else "all" over several), its children in the rows' order, the
-- nodes deeper than show.max_depth collapsed (ECharts initialTreeDepth: "▸ N", how many
-- are hidden); the places of its nodes (leaves one after another, a parent in the middle
-- of its children), and the texts and groups of its parts.
local N = require("dbdash.render.charts.lib.numbers")
local W = require("dbdash.util.width")
local nn = require("dbdash.util.null").nn

local M = {}

---A node's region (lib/tree.hit), whether it is collapsed (children, none shown).
function M.hit(ctx, show, n, kids, row, x, width)
  local collapsed = #n.children > 0 and #kids(n) == 0
  return require("dbdash.render.charts.lib.tree").hit(ctx, show, n, row, x, width, collapsed)
end

---The tree drawn: its root (show.root's when drilled into), and each node's children shown
---(none for a collapsed one: deeper than show.max_depth, or closed: show.collapsed).
---@return dbdash.render.charts.tree.Node? top, fun(n: table): table[] kids
function M.tree(rs, show)
  local root = require("dbdash.render.charts.lib.tree").build(rs, show, "all")
  if #root.children == 0 then
    return nil, function()
      return {}
    end
  end
  local top = (#root.children == 1 and not root.drilled) and root.children[1] or root
  local max = tonumber(nn(show.max_depth))
  -- show.collapsed (view state: <CR> on a node): path -> collapsed, over max_depth's
  local view = nn(show.collapsed) or {}
  local T = require("dbdash.render.charts.lib.tree")
  local function kids(n)
    local c = view[T.path_text(n)]
    if c == true or (c == nil and max and n.depth - top.depth >= max) then
      return {}
    end
    return n.children
  end
  return top, kids
end

---How many nodes are under `n` (a collapsed node's "▸ N").
function M.hidden(n)
  local c = 0
  for _, k in ipairs(n.children) do
    c = c + 1 + M.hidden(k)
  end
  return c
end

---Each shown node's place: n.slot (leaves 0, 1, ... in order, a parent at the middle of
---its first and last child's) and n.level (the root's 0); the leaves' count and the
---deepest level.
---@return integer leaves, integer deepest, table[] nodes
function M.layout(top, kids)
  local next, deepest, nodes = 0, 0, {}
  local function place(n, level)
    n.level = level
    deepest = math.max(deepest, level)
    nodes[#nodes + 1] = n
    local ks = kids(n)
    if #ks == 0 then
      n.slot = next
      next = next + 1
      return
    end
    for _, k in ipairs(ks) do
      place(k, level + 1)
    end
    n.slot = (ks[1].slot + ks[#ks].slot) / 2
  end
  place(top, 0)
  return next, deepest, nodes
end

---A node's marker and its group: a leaf's (leaf { content, color }, else the node's), else
---node { content, color }.
---@return string marker, string? group
function M.marker(ctx, n)
  local st = ctx.css:get("node")
  local marker, group = st.content, ctx.css:hl("node")
  if #n.children == 0 then
    local ls = ctx.css:get("leaf")
    marker = type(ls.content) == "string" and ls.content ~= "" and ls.content or marker
    group = ls.color and ctx.css:hl("leaf") or group
  end
  marker = type(marker) == "string" and marker or ""
  return marker, group
end

---A node's label: its name, its value (value { display: block }), "▸ N" when collapsed.
---@return string text, { [1]: integer, [2]: integer, [3]: string? }[] spans (from its start)
function M.label(ctx, show, n, kids, width)
  local name = W.truncate(n.name, width or 40)
  local text, spans = name, { { 0, #name, ctx.css:hl("label") } }
  local function add(s, group)
    local at = #text + 1
    text = text .. " " .. s
    spans[#spans + 1] = { at, #text, group }
  end
  if ctx.css:get("value").display ~= "none" then
    add(N.text(n.value, N.spec(show)), ctx.css:hl("value"))
  end
  if #kids(n) == 0 and #n.children > 0 then
    add("▸ " .. M.hidden(n), ctx.css:hl("edge"))
  end
  return text, spans
end

local EIGHTHS = { "▏", "▎", "▍", "▌", "▋", "▊", "▉", "█" }

---A bar `width` cells long, `f` (0..1) of it filled (eighths at its end).
function M.bar(f, width)
  local len = math.max(0, math.min(1, f)) * width
  local full = math.floor(len)
  local rest = math.floor((len - full) * 8 + 0.5)
  if rest == 8 then
    full, rest = full + 1, 0
  end
  return ("█"):rep(full) .. (rest > 0 and EIGHTHS[rest] or "")
end

---The note when there is no tree.
function M.empty(ctx)
  local msg = "(no nodes)"
  return {
    lines = { msg },
    hl = { { row = 0, col_s = 0, col_e = #msg, group = ctx.css:hl("note") } },
  }
end

return M
