-- A flame graph's functions as a table (Grafana's flame graph table): a line per name,
-- its frames' own values (self) and their wholes (total), the most self first:
--   function      self   total
--   parse           30      30
--   exec            45      45
--   query            0      50
-- header (the first line), label (the names), value (the numbers; show's number fields).
local N = require("dbdash.render.charts.lib.numbers")
local T = require("dbdash.render.charts.lib.tree")
local W = require("dbdash.util.width")

local M = { name = "table" }

function M.render(rs, show, ctx)
  local root = T.build(rs, show, "all")
  local rows = require("dbdash.render.charts.flame.common").functions(root)
  local f = N.spec(show)
  local selfs, totals, nw = {}, {}, W.width("function")
  for i, r in ipairs(rows) do
    selfs[i], totals[i] = N.text(r.self, f), N.text(r.total, f)
    nw = math.max(nw, W.width(r.name))
  end
  local vw = W.width("total")
  for i = 1, #rows do
    vw = math.max(vw, W.width(selfs[i]), W.width(totals[i]))
  end
  nw = math.min(nw, math.max(8, ctx.width - 2 * (vw + 2)))
  local out = { lines = {}, hl = {} }
  local function add(name, a, b, g_name, g_value)
    local n = W.truncate(name, nw)
    local line = n .. string.rep(" ", nw - W.width(n))
    local s1 = #line
    line = line .. "  " .. string.rep(" ", vw - W.width(a)) .. a
    local s2 = #line
    line = line .. "  " .. string.rep(" ", vw - W.width(b)) .. b
    out.lines[#out.lines + 1] = line
    local row = #out.lines - 1
    out.hl[#out.hl + 1] = { row = row, col_s = 0, col_e = #n, group = g_name }
    out.hl[#out.hl + 1] = { row = row, col_s = s1, col_e = #line, group = g_value }
    return s2
  end
  local hg = ctx.css:hl("header")
  add("function", "self", "total", hg, hg)
  local lg, vg = ctx.css:hl("label"), ctx.css:hl("value")
  for i, r in ipairs(rows) do
    if #out.lines >= ctx.height then
      break
    end
    add(r.name, selfs[i], totals[i], lg, vg)
  end
  return out
end

return M
