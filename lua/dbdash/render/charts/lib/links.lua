-- Nodes and links of rows, which sankey and graph charts share: source_column and
-- target_column name a link's ends, value_column its weight (else 1 per row); the rows of
-- the same pair add up. The nodes are in order of appearance.
-- A node is a region (M.hit: its name, its weights in and out); <CR> on one focuses it
-- (show.focus: view state, ECharts emphasis focus adjacency): the links and nodes not
-- touching it are muted (M.focus).
local C = require("dbdash.render.charts.lib.common")
local nn = require("dbdash.util.null").nn

local M = {}

---@class dbdash.render.charts.links.Node
---@field name string
---@field index integer in order of appearance
---@field into number the weight of its links in
---@field out number the weight of its links out
---@field ins dbdash.render.charts.links.Link[]
---@field outs dbdash.render.charts.links.Link[]
---@field group string? its color (a chart's layout)
---@field size number? a sankey's: its height's value
---@field x number? its position, in pixels
---@field y number?
---@field a number? a sankey's: where its bar starts along the flow, in pixels
---@field lo number? a sankey's: its bar's ends across the flow, in pixels
---@field hi number?
---@field out_at number? a sankey's: where its next band leaves / arrives
---@field in_at number?

---@class dbdash.render.charts.links.Link
---@field source dbdash.render.charts.links.Node
---@field target dbdash.render.charts.links.Node
---@field value number

---The nodes and the links of the rows (rows without both ends, or with a value that is
---not a positive number, are left out).
---@return dbdash.render.charts.links.Node[] nodes, dbdash.render.charts.links.Link[] links
function M.build(rs, show)
  local si = C.col(rs, nn(show.source_column), "source_column")
  local ti = C.col(rs, nn(show.target_column), "target_column")
  local vi = nn(show.value_column) and C.col(rs, show.value_column, "value_column")
  local nodes, by_name, links, by_pair = {}, {}, {}, {}
  local function node(name)
    local n = by_name[name]
    if not n then
      n = { name = name, index = #nodes + 1, into = 0, out = 0, ins = {}, outs = {} }
      nodes[#nodes + 1], by_name[name] = n, n
    end
    return n
  end
  for _, row in ipairs(rs.rows) do
    local a, b = row[si], row[ti]
    local v = vi and C.num(row[vi]) or (not vi and 1) or nil
    if a ~= nil and a ~= vim.NIL and b ~= nil and b ~= vim.NIL and v and v > 0 then
      local s, t = node(C.text(a)), node(C.text(b))
      local key = s.index .. "\0" .. t.index
      local l = by_pair[key]
      if not l then
        l = { source = s, target = t, value = 0 }
        by_pair[key] = l
        links[#links + 1] = l
        s.outs[#s.outs + 1], t.ins[#t.ins + 1] = l, l
      end
      l.value = l.value + v
      s.out, t.into = s.out + v, t.into + v
    end
  end
  return nodes, links
end

---What show.focus leaves bright: the focused node and its neighbours (by name), the links
---touching it; nil without a focus (or one the data has not).
---@return { nodes: table<string, true>, links: table<table, true> }?
function M.focus(show, nodes)
  local name = nn(show.focus)
  for _, n in ipairs(nodes) do
    if n.name == name then
      local out = { nodes = { [n.name] = true }, links = {} }
      for _, l in ipairs(vim.list_extend(vim.list_slice(n.ins), n.outs)) do
        out.links[l] = true
        out.nodes[l.source.name], out.nodes[l.target.name] = true, true
      end
      return out
    end
  end
end

---The group of a node or a link: muted when a focus leaves it out.
function M.group(focus, group, node, link)
  if focus and ((node and not focus.nodes[node.name]) or (link and not focus.links[link])) then
    return "DbDashMuted"
  end
  return group
end

---A node's region (`node`: the chart's element), its datum: name, its weights in and out.
---@return dbdash.render.Hit
function M.hit(ctx, show, n, row, x, width)
  local N = require("dbdash.render.charts.lib.numbers")
  local f = N.spec(show)
  return {
    row_s = row,
    row_e = row,
    x = x,
    width = width,
    node = ctx.css.node,
    datum = {
      name = n.name,
      value = math.max(n.into, n.out),
      into = n.into,
      out = n.out,
      title = ("%s\nin: %s  out: %s"):format(n.name, N.text(n.into, f), N.text(n.out, f)),
    },
  }
end

-- The actions of graphs, sankeys and chords (their keys: M.keys).
M.actions = {
  -- focus the node at the cursor (its links and neighbours bright), or no more
  focus_node = function(ev)
    local datum, p = ev.detail.datum, ev.detail.panel
    if not (datum and datum.name and p) then
      return ev.dashboard.warn("not on a node")
    end
    local cur = p:show_config().focus
    ev.dashboard.set_style(ev.detail.dashboard, p, "focus", cur ~= datum.name and datum.name or nil)
  end,
}

---A chart type's keys: <CR> on a node focuses it (again: no more).
function M.keys(type)
  return { [("chart.%s"):format(type)] = { ["<CR>"] = "focus_node" } }
end

return M
