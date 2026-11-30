-- Nodes and links of rows, which sankey and graph charts share: source_column and
-- target_column name a link's ends, value_column its weight (else 1 per row); the rows of
-- the same pair add up. The nodes are in order of appearance.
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

return M
