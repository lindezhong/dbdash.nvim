-- What a bar gauge's renderers share: its rows (label, value), its range and how a bar is
-- drawn in each mode.
local C = require("dbdash.render.charts.lib.common")
local G = require("dbdash.render.charts.gauge.common")
local nn = require("dbdash.util.null").nn

local M = {}

---The rows: { label, value } of label_column and value_column (rows whose value is not a
---number are left out), sorted by value (show.sort) and cut to show.top.
---@return { label: string, value: number }[]
function M.items(rs, show)
  local li = C.col(rs, nn(show.label_column), "label_column")
  local vi = C.col(rs, nn(show.value_column), "value_column")
  local out = {}
  for _, row in ipairs(rs.rows) do
    local v = C.num(row[vi])
    if v then
      out[#out + 1] = { label = C.text(row[li]), value = v }
    end
  end
  local sort = nn(show.sort)
  if sort == "asc" or sort == "desc" then
    table.sort(out, function(a, b)
      if sort == "asc" then
        return a.value < b.value
      end
      return a.value > b.value
    end)
  end
  local top = tonumber(nn(show.top))
  while top and #out > top do
    table.remove(out)
  end
  return out
end

---The range: show.min (default 0) to show.max (default the largest value).
---@return number lo, number hi
function M.range(show, items)
  local lo = tonumber(nn(show.min)) or 0
  local hi = tonumber(nn(show.max))
  if not hi then
    hi = lo
    for _, it in ipairs(items) do
      hi = math.max(hi, it.value)
    end
  end
  if hi <= lo then
    hi = lo + 1
  end
  return lo, hi
end

---The value's text (lib/numbers).
function M.text(v, show)
  local N = require("dbdash.render.charts.lib.numbers")
  return N.text(v, N.spec(show))
end

local EIGHTHS = { "▏", "▎", "▍", "▌", "▋", "▊", "▉", "█" }

---The cells of a bar `len` cells long in a bar `room` cells long, each { char, group }:
---basic, the bar's group (eighths at its end); gradient, the group of the step each cell
---is in; lcd, cells with a gap, lit in the step's group, the rest in the track's.
---@return { [1]: string, [2]: string? }[]
function M.cells(ctx, show, i, len, room, lo, hi)
  local mode = ctx.css:get()["--mode"] or "basic"
  local _, bar = G.part(ctx, "bar", i)
  local track_style, track = G.part(ctx, "track", i)
  local track_char = type(track_style.content) == "string"
      and track_style.content ~= ""
      and track_style.content
    or "░"
  local bands = mode ~= "basic" and G.bands(show, lo, hi) or nil
  -- the color of the step a cell is in (under the first step, threshold's own)
  local function band_group(f)
    for _, b in ipairs(bands or {}) do
      if f <= b.to then
        return G.band_group(ctx, b.class)
      end
    end
    return G.band_group(ctx, nil)
  end
  local out = {}
  for c = 1, room do
    local f = (c - 0.5) / room
    if mode == "lcd" then
      if c <= math.floor(len + 0.5) then
        out[c] = { "■", band_group(f) }
      else
        out[c] = { "■", track }
      end
    elseif c <= math.floor(len) then
      out[c] = { "█", mode == "gradient" and band_group(f) or bar }
    elseif c == math.floor(len) + 1 and len - math.floor(len) >= 1 / 16 then
      local k = math.floor((len - math.floor(len)) * 8 + 0.5)
      out[c] = { EIGHTHS[math.max(1, k)], mode == "gradient" and band_group(f) or bar }
    else
      out[c] = { track_char, track }
    end
  end
  return out
end

---Where a gauge's name goes (chart { --name-placement }: left, the default, top or hidden;
---label { display: none } hides it too) and how its value shows (chart { --value-mode }:
---color, in its threshold's color; text, the value's own; hidden, also value { display:
---none }), with their groups (Grafana namePlacement, valueMode).
---@return string name_at
---@return fun(i: integer): string? name_group
---@return fun(i: integer): string? value_group
function M.placement(ctx)
  local chart = ctx.css:get()
  local at, mode = chart["--name-placement"] or "left", chart["--value-mode"] or "color"
  local function name_group(i)
    local shown, g = G.part(ctx, "label", i)
    return (shown and at ~= "hidden") and g or nil
  end
  local function value_group(i)
    local shown, g = G.part(ctx, "value", i)
    if not shown or mode == "hidden" then
      return nil
    end
    return mode == "text" and ctx.css:hl("value") or g
  end
  return at, name_group, value_group
end

return M
