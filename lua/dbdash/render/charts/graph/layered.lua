-- A graph in layers from left to right (Sugiyama's layered drawing, as dagre's rankdir LR):
-- a node in the layer of its longest path from a node without links in (links that go
-- back round a cycle are left out of it), the nodes of a layer one over the other, ordered
-- by where their links come from (the barycenter, two sweeps) to cross less.
local Gr = require("dbdash.render.charts.graph.common")

local M = { name = "layered" }

---The links that go back round a cycle: depth-first along the links out, from the nodes
---in order of appearance, a link to a node on the path.
local function back_links(nodes)
  local back, state = {}, {}
  local function visit(n)
    state[n] = "open"
    for _, link in ipairs(n.outs) do
      if state[link.target] == "open" then
        back[link] = true
      elseif not state[link.target] then
        visit(link.target)
      end
    end
    state[n] = "done"
  end
  for _, n in ipairs(nodes) do
    if not state[n] then
      visit(n)
    end
  end
  return back
end

---Each node's layer: its longest path from a node without links in, over the links that
---do not go back round a cycle.
---@return table<table, integer> layer, integer last
function M.layers(nodes)
  local back = back_links(nodes)
  local layer, last = {}, 0
  local function visit(n)
    if layer[n] then
      return layer[n]
    end
    local l = 0
    for _, link in ipairs(n.ins) do
      if not back[link] then
        l = math.max(l, visit(link.source) + 1)
      end
    end
    layer[n], last = l, math.max(last, l)
    return l
  end
  for _, n in ipairs(nodes) do
    visit(n)
  end
  return layer, last
end

---The nodes of each layer, in order: first as they appear, then (two sweeps) by the mean
---place of the nodes their links come from in the layers before.
---@return table[][]
function M.order(nodes, layer, last)
  local by = {}
  for l = 0, last do
    by[l] = {}
  end
  for _, n in ipairs(nodes) do
    table.insert(by[layer[n]], n)
  end
  local place = {}
  local function number(l)
    for i, n in ipairs(by[l]) do
      place[n] = i
    end
  end
  number(0)
  for _ = 1, 2 do
    for l = 1, last do
      local center = {}
      for i, n in ipairs(by[l]) do
        local sum, k = 0, 0
        for _, link in ipairs(n.ins) do
          if place[link.source] and layer[link.source] < l then
            sum, k = sum + place[link.source] / #by[layer[link.source]], k + 1
          end
        end
        center[n] = k > 0 and sum / k or i / #by[l]
      end
      table.sort(by[l], function(a, b)
        if center[a] ~= center[b] then
          return center[a] < center[b]
        end
        return a.index < b.index
      end)
      number(l)
    end
  end
  return by
end

function M.render(rs, show, ctx)
  local nodes, links, note = Gr.data(rs, show, ctx)
  if not nodes then
    return note
  end
  local layer, last = M.layers(nodes)
  for l, list in pairs(M.order(nodes, layer, last)) do
    for i, n in ipairs(list) do
      n.x = last > 0 and l / last or 0.5
      n.y = 1 - i / (#list + 1) -- the first on top
    end
  end
  local cols, rows, lw = Gr.size(ctx, nodes)
  return Gr.draw(ctx, show, nodes, links, cols, rows, lw, rs)
end

return M
