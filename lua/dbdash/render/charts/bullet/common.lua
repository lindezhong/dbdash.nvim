-- What a bullet chart's renderers share: its rows (label, value, target), its range, its
-- bands and the groups of its parts.
local C = require("dbdash.render.charts.lib.common")
local nn = require("dbdash.util.null").nn

local M = {}

---The bands' characters, from the first range up (their colors are range:nth-child(N)).
M.BANDS = { "░", "▒", "▓" }

---The rows: { label, value, target?, ref?, colors? } of the columns of roles label, value
---and target, and the value column's delta_reference (a number, or a column: the row's
---value) and delta_colors (rows whose value is not a number are left out).
---@return { label: string, value: number, target: number?, ref: number?, colors: string? }[]
function M.items(rs, show)
  local li = C.role(rs, show, "label")
  local vi = C.role(rs, show, "value")
  local ti = C.role_opt(rs, show, "target")
  local raw = C.role_cols(rs, show, "value")[1].def.raw
  local ref = nn(raw.delta_reference)
  local ri = type(ref) == "string" and C.named(rs, ref, "delta_reference")
  local out = {}
  for _, row in ipairs(rs.rows) do
    local v = C.num(row[vi])
    if v then
      out[#out + 1] = {
        label = C.text(row[li]),
        value = v,
        target = ti and C.num(row[ti]) or nil,
        ref = ri and C.num(row[ri]) or tonumber(ref),
        colors = nn(raw.delta_colors),
      }
    end
  end
  return out
end

---A row's change from its reference (its value column's delta_reference; as a stat's:
---show.delta_mode, the column's delta_colors): { text, class } (up, down, same), nil
---without one.
function M.delta(it, show)
  if not it.ref then
    return nil
  end
  local S = require("dbdash.render.charts.stat.common")
  local N = require("dbdash.render.charts.lib.numbers")
  local d = S.delta({ it.ref, it.value }, nn(show.delta_mode), N.spec(show))
  return d and { text = d.text, class = S.delta_class(d.dir, it.colors) }
end

---The bands' upper ends (show.ranges, sorted).
---@return number[]
function M.ranges(show)
  local out = {}
  for _, v in ipairs(nn(show.ranges) or {}) do
    local n = tonumber(nn(v))
    if n then
      out[#out + 1] = n
    end
  end
  table.sort(out)
  return out
end

---The range: show.min (default 0) to show.max (default the largest value, target or
---band end).
---@return number lo, number hi
function M.range(show, items)
  local lo = tonumber(nn(show.min)) or 0
  local hi = tonumber(nn(show.max))
  if not hi then
    hi = lo
    for _, it in ipairs(items) do
      hi = math.max(hi, it.value, it.target or hi)
    end
    for _, r in ipairs(M.ranges(show)) do
      hi = math.max(hi, r)
    end
  end
  if hi <= lo then
    hi = lo + 1
  end
  return lo, hi
end

---The band (1..#ranges) a value is in, or nil beyond the last.
function M.band_of(v, ranges)
  for i, r in ipairs(ranges) do
    if v <= r then
      return i
    end
  end
end

---The group of part `tag` of the i-th bullet (else the chart's part).
function M.part(ctx, i, tag)
  local find = require("dbdash.render.content.find")
  local node = find.child(find.item(ctx.css.node, "bullets", i), tag)
  if node then
    return require("dbdash.css").hl_of(node)
  end
  return ctx.css:hl(tag)
end

---The value's text (lib/numbers).
function M.text(v, show)
  local N = require("dbdash.render.charts.lib.numbers")
  return N.text(v, N.spec(show))
end

---The cells of a bullet `room` long, each { char, group }: the bands, the bar up to the
---value over them, the target's ┃ (`target_char` in vertical bullets).
function M.cells(ctx, show, i, it, room, lo, hi, target_char)
  local ranges = M.ranges(show)
  local function at(v)
    return math.max(0, math.min(1, (v - lo) / (hi - lo))) * room
  end
  local bar_group, target_group = M.part(ctx, i, "bar"), M.part(ctx, i, "target")
  local len = math.floor(at(it.value) + 0.5)
  local tc = it.target and math.min(room, math.max(1, math.floor(at(it.target) + 0.5)))
  local out = {}
  for c = 1, room do
    local v = lo + (c - 0.5) / room * (hi - lo)
    local band = #ranges > 0 and (M.band_of(v, ranges) or #ranges)
    if c == tc then
      out[c] = { target_char or "┃", target_group }
    elseif c <= len then
      out[c] = { "█", bar_group }
    elseif band then
      out[c] = { M.BANDS[(band - 1) % #M.BANDS + 1], ctx.css:hl("range", { index = band }) }
    else
      out[c] = { " " }
    end
  end
  return out
end

return M
