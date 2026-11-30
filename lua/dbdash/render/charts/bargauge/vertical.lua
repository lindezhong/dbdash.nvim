-- Bar gauges side by side, one column each from min (the bottom) to max, the value over
-- it and the label under it (a Grafana bar gauge, vertical). chart { --mode } as the
-- horizontal ones', and --name-placement (left: the names under the bars; top: over the
-- values), --value-mode.
local W = require("dbdash.util.width")
local B = require("dbdash.render.charts.bargauge.common")
local G = require("dbdash.render.charts.gauge.common")

local M = { name = "vertical" }

local EIGHTHS = { "▁", "▂", "▃", "▄", "▅", "▆", "▇", "█" }

function M.render(rs, show, ctx)
  local out = G.out()
  local items = B.items(rs, show)
  if #items == 0 then
    local msg = "(no numeric values)"
    out:add(msg, { { 0, #msg, ctx.css:hl("note") } })
    return out
  end
  local lo, hi = B.range(show, items)
  local slot = math.max(2, math.floor(ctx.width / #items))
  local bw = math.max(1, math.min(slot - 1, math.floor(slot * 0.6)))
  local rows = math.max(2, math.min(ctx.plot_height or 8, ctx.height - 2))
  -- each bar's cells, bottom up (the horizontal cells turned upright)
  local columns = {}
  for i, it in ipairs(items) do
    local cells = B.cells(ctx, show, i, G.fraction(it.value, lo, hi) * rows, rows, lo, hi)
    for _, c in ipairs(cells) do
      local k = 0
      for j, e in ipairs({ "▏", "▎", "▍", "▌", "▋", "▊", "▉" }) do
        if c[1] == e then
          k = j
        end
      end
      if k > 0 then
        c[1] = EIGHTHS[k]
      end
    end
    columns[i] = cells
  end
  local function row_line(cell_of)
    local line, spans = "", {}
    for i = 1, #items do
      local text, group = cell_of(i)
      local pad = math.floor((slot - W.width(text)) / 2)
      line = line .. string.rep(" ", math.max(0, (i - 1) * slot + pad - W.width(line)))
      local s = #line
      line = line .. text
      spans[#spans + 1] = { s, #line, group }
    end
    out:add(line, spans)
  end
  local at, name_group, value_group = B.placement(ctx)
  local names, values = false, false
  for i = 1, #items do
    names, values = names or name_group(i) ~= nil, values or value_group(i) ~= nil
  end
  local function name_line()
    row_line(function(i)
      return name_group(i) and W.truncate(items[i].label, slot - 1) or "", name_group(i)
    end)
  end
  if names and at == "top" then
    name_line()
  end
  if values then
    row_line(function(i)
      return value_group(i) and W.truncate(B.text(items[i].value, show), slot) or "", value_group(i)
    end)
  end
  for r = rows, 1, -1 do
    row_line(function(i)
      local c = columns[i][r]
      return string.rep(c[1], bw), c[2]
    end)
  end
  if names and at ~= "top" then
    name_line()
  end
  return out
end

return M
