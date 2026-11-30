-- A status history: a row per thing, a cell per time (each distinct time of the rows, in
-- order), in the color of the thing's state at that time (a Grafana status history):
--         ┌────────────────────────────┐
--     api │ up  up  up  down up  up    │ ■ up
--      db │ up  up  slow slow up  up   │ ■ down
--         └────────────────────────────┘ ■ slow
--          09:00   10:00   11:00
-- A state is a series (series.<state> { color }); its value is written in its cells when it
-- fits (series value, as a timeline's); row { height } is a thing's lines; a blank column
-- between cells, else chart { --cell-width: F }: a cell F of its slot (Grafana colWidth;
-- 1: no gap). When the times do not fit, the latest show.
local S = require("dbdash.render.charts.lib.states")
local time = require("dbdash.util.time")
local nn = require("dbdash.util.null").nn

local M = { name = "grid" }

---The distinct times of the things' points, in order.
local function times_of(things)
  local seen, out = {}, {}
  for _, th in ipairs(things) do
    for _, p in ipairs(th.points) do
      if not seen[p.t] then
        seen[p.t] = true
        out[#out + 1] = p.t
      end
    end
  end
  table.sort(out)
  return out
end

function M.render(rs, show, ctx)
  local things, states = S.things(rs, show)
  if #things == 0 then
    return S.empty(ctx)
  end
  local times = times_of(things)
  local spec, index, legend, rh = S.spec(ctx, show, things, states)
  local cols = ctx.frame.plot_size(ctx, spec)
  -- slots at least 3 wide, a cell and the gap after it (a column, else --cell-width), the
  -- latest times that fit
  local slot = math.max(3, math.floor((cols + 1) / #times))
  local f = ctx.css:get()["--cell-width"]
  local cw = f and math.max(1, math.min(slot, math.floor(slot * f + 0.5))) or slot - 1
  local fit = math.max(1, math.floor((cols + slot - cw) / slot))
  local first = math.max(1, #times - fit + 1)
  local col_of = {}
  for k = first, #times do
    col_of[times[k]] = (k - first) * slot
  end
  local g = require("dbdash.render.charts.lib.grid").new(#things * rh, cols)
  local texts = {}
  for r, th in ipairs(things) do
    for _, p in ipairs(th.points) do
      local c0 = col_of[p.t]
      if c0 then
        local i = index[p.state]
        local group = legend[i].group
        for line = 0, rh - 1 do
          for x = c0, math.min(cols - 1, c0 + cw - 1) do
            g:put((r - 1) * rh + line, x, "█", group)
          end
        end
        texts[#texts + 1] = S.value_of(
          ctx,
          i,
          p.state,
          c0,
          c0 + cw - 1,
          group,
          (r - 1) * rh + math.floor((rh - 1) / 2)
        )
      end
    end
  end
  S.write(g, texts)
  -- a label under every k-th cell: its time in the machine's zone (axes.x_axis.format, else
  -- by the span of the times shown)
  local xa = nn((nn(show.axes) or {}).x_axis) or {}
  local span = times[#times] - times[first]
  local fmt = nn(xa.format)
    or (span < 86400 and "%H:%M" or span < 365 * 86400 and "%m-%d" or "%Y-%m")
  local width = #time.format(times[first], fmt)
  local every = math.max(1, math.ceil((width + 2) / slot))
  spec.xticks = {}
  for k = first, #times, every do
    spec.xticks[#spec.xticks + 1] =
      { col = col_of[times[k]] + math.floor((cw - 1) / 2), label = time.format(times[k], fmt) }
  end
  return ctx.frame.render(ctx, spec, g:output())
end

return M
