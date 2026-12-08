-- Trees of rows, which flame graphs and sunbursts share: from a path column (folded stacks:
-- "main;query;parse", show.separator, default ";") or from id and parent columns (an
-- adjacency list: parent empty for a root); a node's value is its own (value_column, else
-- 1 per row) plus its children's. A layout gives each node its share of its parent's span.
-- A node's path is its names from under the root; show.root (a path: view state, the
-- drilled-into node) makes that node the root. Their regions' datum is the node's (M.hit):
-- the keys of these charts (M.actions) drill into a node, back up, open or close one.
local C = require("dbdash.render.charts.lib.common")
local nn = require("dbdash.util.null").nn

local M = {}

---@class dbdash.render.charts.tree.Node
---@field name string
---@field self number its own value
---@field value number its own and its descendants'
---@field children dbdash.render.charts.tree.Node[] in order of appearance
---@field depth integer the root's 0
---@field parent dbdash.render.charts.tree.Node?
---@field from number? its span (M.layout): a share of the root's, from 0 to 1
---@field to number?
---@field path string[] its names from under the whole tree's root
---@field drilled boolean? the root drilled into (show.root)

local function node(name, parent)
  local n = { name = name, self = 0, value = 0, children = {}, by_name = {}, parent = parent }
  n.depth = parent and parent.depth + 1 or 0
  return n
end

---Children and values, bottom-up: a node's value is its own plus its children's
---(branch_values remainder, the default), or its own when it is more (total: a branch's
---row holds its whole; Plotly branchvalues), its own the rest.
local function sum(n, total)
  local v = 0
  for _, c in ipairs(n.children) do
    v = v + sum(c, total)
  end
  if total and #n.children > 0 and n.self > 0 then
    n.value = math.max(n.self, v)
    n.self = n.value - v
  else
    n.value = n.self + v
  end
  n.by_name = nil
  return n.value
end

---The node of `steps` (names, from the root's child down) under `root`, made as needed;
---`v` adds to its own value.
local function add_path(root, steps, v)
  local at = root
  for _, step in ipairs(steps) do
    local child = at.by_name[step]
    if not child then
      child = node(step, at)
      at.by_name[step] = child
      at.children[#at.children + 1] = child
    end
    at = child
  end
  at.self = at.self + v
end

---The tree of path_column: a node per path's step (the same path's rows add up).
local function from_paths(rs, show, root)
  local pi = C.col(rs, nn(show.path_column), "path_column")
  local vi = nn(show.value_column) and C.col(rs, show.value_column, "value_column")
  local sep = nn(show.separator) or ";"
  for _, row in ipairs(rs.rows) do
    local v = vi and C.num(row[vi]) or (not vi and 1) or nil
    local path = row[pi]
    if v and v > 0 and path ~= nil and path ~= vim.NIL then
      local steps = {}
      for step in (C.text(path) .. sep):gmatch("(.-)" .. vim.pesc(sep)) do
        if step ~= "" then
          steps[#steps + 1] = step
        end
      end
      add_path(root, steps, v)
    end
  end
end

---The tree of id_column / parent_column (label_column names a node, else its id).
local function from_parents(rs, show, root)
  local ii = C.col(rs, nn(show.id_column), "id_column")
  local pi = C.col(rs, nn(show.parent_column), "parent_column")
  local li = nn(show.label_column) and C.col(rs, show.label_column, "label_column")
  local vi = nn(show.value_column) and C.col(rs, show.value_column, "value_column")
  local nodes, parent_of, row_of, order = {}, {}, {}, {}
  for r, row in ipairs(rs.rows) do
    local id = C.text(row[ii])
    if not nodes[id] then
      order[#order + 1] = id
    end
    nodes[id] = node(li and C.text(row[li]) or id)
    nodes[id].self = (vi and C.num(row[vi])) or (not vi and 1) or 0
    local p = row[pi]
    parent_of[id] = (p ~= nil and p ~= vim.NIL and C.text(p) ~= "") and C.text(p) or nil
    row_of[id] = r
  end
  for _, id in ipairs(order) do
    local p = parent_of[id]
    local parent = p and nodes[p] or (not p and root) or nil
    if not parent then
      C.fail("row %d: parent %q of %q is not an id of the rows", row_of[id], p, id)
    end
    -- a cycle: following the parents comes back to this node
    local seen, q = { [id] = true }, p
    while q do
      if seen[q] then
        C.fail("row %d: %q is its own ancestor", row_of[id], id)
      end
      seen[q], q = true, parent_of[q]
    end
    nodes[id].parent = parent
    parent.children[#parent.children + 1] = nodes[id]
  end
  local function depths(n)
    for _, c in ipairs(n.children) do
      c.depth = n.depth + 1
      depths(c)
    end
  end
  depths(root)
end

---The tree of the rows: path_column, else id_column and parent_column (else `paths`: a
---list of { steps, value } its caller made, a treemap's groups and labels). Its root is
---named `root_name` ("all"); show.branch_values: remainder (default) or total.
---@param paths { steps: string[], value: number }[]?
---@return dbdash.render.charts.tree.Node root
function M.build(rs, show, root_name, paths)
  local root = node(root_name or "all")
  if paths and not nn(show.path_column) and not nn(show.id_column) then
    for _, p in ipairs(paths) do
      add_path(root, p.steps, p.value)
    end
  elseif nn(show.path_column) or not nn(show.id_column) then
    from_paths(rs, show, root)
  else
    from_parents(rs, show, root)
  end
  sum(root, nn(show.branch_values) == "total")
  local function walk(n, path)
    n.path = path
    for _, c in ipairs(n.children) do
      local p = vim.list_slice(path)
      p[#p + 1] = c.name
      walk(c, p)
    end
  end
  walk(root, {})
  -- drilled into (show.root): that node is the root, its depths from 0
  local top = root
  for _, name in ipairs(nn(show.root) or {}) do
    local next_
    for _, c in ipairs(top.children) do
      if c.name == tostring(name) then
        next_ = c
      end
    end
    if not next_ then -- (gone from the data: the whole tree)
      return root
    end
    top = next_
  end
  if top ~= root then
    top.parent, top.drilled = nil, true
    local function depths(n, d)
      n.depth = d
      for _, c in ipairs(n.children) do
        depths(c, d + 1)
      end
    end
    depths(top, 0)
  end
  return top
end

---A node's path as text: its names joined by "/" (show.collapsed's keys).
function M.path_text(n)
  return table.concat(n.path or {}, "/")
end

---A node's region (`node`: the chart's element), its datum: name, path, value, and
---whether it is collapsed (a tree's).
---@return dbdash.render.Hit
function M.hit(ctx, show, n, row, x, width, collapsed)
  local N = require("dbdash.render.charts.lib.numbers")
  local path = M.path_text(n)
  return {
    row_s = row,
    row_e = row,
    x = x,
    width = width,
    node = ctx.css.node,
    datum = {
      name = n.name,
      path = path,
      value = n.value,
      collapsed = collapsed or nil,
      title = (path ~= "" and path:gsub("/", " / ") or n.name)
        .. "\n"
        .. N.text(n.value, N.spec(show)),
    },
  }
end

---The regions of nodes drawn on cells (`cells[row][col]`: the node there): a run of
---cells of one node on a row each.
---@return dbdash.render.Hit[]
function M.cell_hits(ctx, show, cells)
  local hits = {}
  for row, cols in pairs(cells) do
    local last = 0
    for c in pairs(cols) do
      last = math.max(last, c)
    end
    local c = 0
    while c <= last do
      local n = cols[c]
      if n then
        local s = c
        while cols[c + 1] == n do
          c = c + 1
        end
        hits[#hits + 1] = M.hit(ctx, show, n, row, s, c - s + 1)
      end
      c = c + 1
    end
  end
  return hits
end

---The node of a region's datum (an event's), or a warning.
local function node_at(ev)
  local datum = ev.detail.datum
  if not (datum and datum.path and ev.detail.panel) then
    ev.dashboard.warn("not on a node")
    return nil
  end
  return datum
end

---Split a path text into names.
local function names(text)
  return text == "" and {} or vim.split(text, "/", { plain = true })
end

-- The actions of the trees' charts (their keys: M.keys).
M.actions = {
  -- the node at the cursor as the root (ECharts treemap zoomToNode, sunburst's)
  drill = function(ev)
    local datum = node_at(ev)
    if datum then
      -- (a treemap's leaf: the box of the level under the root it is in, datum.drill)
      local path = datum.drill or datum.path
      if path == "" then
        return ev.dashboard.warn("the root")
      end
      ev.dashboard.set_style(ev.detail.dashboard, ev.detail.panel, "root", names(path))
    end
  end,
  -- back up a level (its parent the root), or the whole tree
  drill_up = function(ev)
    local p = ev.detail.panel
    local root = p and p:show_config().root
    if not (root and #root > 0) then
      return ev.dashboard.warn("the whole tree")
    end
    local up = vim.list_slice(root, 1, #root - 1)
    ev.dashboard.set_style(ev.detail.dashboard, p, "root", #up > 0 and up or nil)
  end,
  -- open a collapsed node, close an open one (show.collapsed: path -> collapsed)
  toggle_node = function(ev)
    local datum = node_at(ev)
    if datum then
      local p = ev.detail.panel
      local view = vim.deepcopy(p:show_config().collapsed or {})
      view[datum.path] = not datum.collapsed
      ev.dashboard.set_style(ev.detail.dashboard, p, "collapsed", view)
    end
  end,
}

---A chart type's keys on its nodes: <CR> drills into one (a tree's: opens or closes it,
---<C-]> drills), <BS> back up.
function M.keys(type)
  local sel = ("chart.%s"):format(type)
  if type == "tree" then
    return { [sel] = { ["<CR>"] = "toggle_node", ["<C-]>"] = "drill", ["<BS>"] = "drill_up" } }
  end
  return { [sel] = { ["<CR>"] = "drill", ["<C-]>"] = "drill", ["<BS>"] = "drill_up" } }
end

---Sort every node's children by `cmp` (else by value, the largest first).
function M.sort(n, cmp)
  cmp = cmp or function(a, b)
    return a.value > b.value
  end
  table.sort(n.children, cmp)
  for _, c in ipairs(n.children) do
    M.sort(c, cmp)
  end
end

---Children in show.sort's order (ECharts treemap and sunburst sort): desc (the default,
---the largest first), asc, or none (as the rows have them).
function M.order(root, show)
  local sort = nn(show.sort) or "desc"
  if sort == "asc" then
    M.sort(root, function(a, b)
      return a.value < b.value
    end)
  elseif sort ~= "none" then
    M.sort(root)
  end
end

---Each node's span: the root's 0 to 1, a child's its share of its parent's, in order.
function M.layout(n, from, to)
  n.from, n.to = from or 0, to or 1
  local at = n.from
  for _, c in ipairs(n.children) do
    local w = n.value > 0 and (n.to - n.from) * c.value / n.value or 0
    M.layout(c, at, at + w)
    at = at + w
  end
end

---Every node depth first (the root first), and the deepest depth.
---@return dbdash.render.charts.tree.Node[] nodes, integer depth
function M.nodes(root)
  local out, deepest = {}, 0
  local function walk(n)
    out[#out + 1] = n
    deepest = math.max(deepest, n.depth)
    for _, c in ipairs(n.children) do
      walk(c)
    end
  end
  walk(root)
  return out, deepest
end

return M
