-- Color scales (ECharts visualMap): a value to a color along "#rrggbb" stops (chart {
-- --color-scale }, else a viridis-like scale), or by steps (chart { --color-steps }); the
-- range of the data, or show.scale_min / scale_max. Heat maps, calendars, bars by value.
local nn = require("dbdash.util.null").nn

local M = {}

-- Sequential scale (viridis-like), low to high.
M.STOPS = {
  { 0x44, 0x01, 0x54 },
  { 0x3b, 0x52, 0x8b },
  { 0x21, 0x91, 0x8c },
  { 0x5e, 0xc9, 0x62 },
  { 0xfd, 0xe7, 0x25 },
}
M.LEVELS = 9

-- Named scales (chart { --color-scheme }): matplotlib's (viridis, magma, plasma, inferno,
-- cividis, turbo) and ColorBrewer's (as d3-scale-chromatic), low to high.
M.SCHEMES = {
  viridis = {
    "#440154",
    "#482878",
    "#3e4989",
    "#31688e",
    "#26828e",
    "#1f9e89",
    "#35b779",
    "#6ece58",
    "#b5de2b",
    "#fde725",
  },
  magma = {
    "#000004",
    "#180f3d",
    "#440f76",
    "#721f81",
    "#9e2f7f",
    "#cd4071",
    "#f1605d",
    "#fd9668",
    "#feca8d",
    "#fcfdbf",
  },
  plasma = {
    "#0d0887",
    "#46039f",
    "#7201a8",
    "#9c179e",
    "#bd3786",
    "#d8576b",
    "#ed7953",
    "#fb9f3a",
    "#fdca26",
    "#f0f921",
  },
  inferno = {
    "#000004",
    "#1b0c41",
    "#4a0c6b",
    "#781c6d",
    "#a52c60",
    "#cf4446",
    "#ed6925",
    "#fb9b06",
    "#f7d13d",
    "#fcffa4",
  },
  cividis = {
    "#00224e",
    "#123570",
    "#3b496c",
    "#575d6d",
    "#707173",
    "#8a8678",
    "#a59c74",
    "#c3b369",
    "#e1cc55",
    "#fee838",
  },
  turbo = {
    "#30123b",
    "#4145ab",
    "#4675ed",
    "#39a2fc",
    "#1bcfd4",
    "#24eca6",
    "#61fc6c",
    "#a4fc3b",
    "#d1e834",
    "#f3c63a",
    "#fe9b2d",
    "#f36315",
    "#d93806",
    "#b11901",
    "#7a0402",
  },
  blues = {
    "#f7fbff",
    "#deebf7",
    "#c6dbef",
    "#9ecae1",
    "#6baed6",
    "#4292c6",
    "#2171b5",
    "#08519c",
    "#08306b",
  },
  greens = {
    "#f7fcf5",
    "#e5f5e0",
    "#c7e9c0",
    "#a1d99b",
    "#74c476",
    "#41ab5d",
    "#238b45",
    "#006d2c",
    "#00441b",
  },
  reds = {
    "#fff5f0",
    "#fee0d2",
    "#fcbba1",
    "#fc9272",
    "#fb6a4a",
    "#ef3b2c",
    "#cb181d",
    "#a50f15",
    "#67000d",
  },
  oranges = {
    "#fff5eb",
    "#fee6ce",
    "#fdd0a2",
    "#fdae6b",
    "#fd8d3c",
    "#f16913",
    "#d94801",
    "#a63603",
    "#7f2704",
  },
  purples = {
    "#fcfbfd",
    "#efedf5",
    "#dadaeb",
    "#bcbddc",
    "#9e9ac8",
    "#807dba",
    "#6a51a3",
    "#54278f",
    "#3f007d",
  },
  greys = {
    "#ffffff",
    "#f0f0f0",
    "#d9d9d9",
    "#bdbdbd",
    "#969696",
    "#737373",
    "#525252",
    "#252525",
    "#000000",
  },
  ylorrd = {
    "#ffffcc",
    "#ffeda0",
    "#fed976",
    "#feb24c",
    "#fd8d3c",
    "#fc4e2a",
    "#e31a1c",
    "#bd0026",
    "#800026",
  },
  rdylgn = {
    "#a50026",
    "#d73027",
    "#f46d43",
    "#fdae61",
    "#fee08b",
    "#ffffbf",
    "#d9ef8b",
    "#a6d96a",
    "#66bd63",
    "#1a9850",
    "#006837",
  },
  rdbu = {
    "#67001f",
    "#b2182b",
    "#d6604d",
    "#f4a582",
    "#fddbc7",
    "#f7f7f7",
    "#d1e5f0",
    "#92c5de",
    "#4393c3",
    "#2166ac",
    "#053061",
  },
  spectral = {
    "#9e0142",
    "#d53e4f",
    "#f46d43",
    "#fdae61",
    "#fee08b",
    "#ffffbf",
    "#e6f598",
    "#abdda4",
    "#66c2a5",
    "#3288bd",
    "#5e4fa2",
  },
}

---"#rrggbb" -> { r, g, b }, or nil.
local function rgb_of(hex)
  local r, g, b = tostring(hex):match("^#(%x%x)(%x%x)(%x%x)$")
  return r and { tonumber(r, 16), tonumber(g, 16), tonumber(b, 16) } or nil
end

---Hex color for t in [0, 1] along `stops` (default the viridis-like scale).
function M.hex(t, stops)
  stops = stops or M.STOPS
  t = math.max(0, math.min(1, t))
  if #stops == 1 then
    return ("#%02x%02x%02x"):format(stops[1][1], stops[1][2], stops[1][3])
  end
  local seg = t * (#stops - 1)
  local i = math.min(math.floor(seg) + 1, #stops - 1)
  local f = seg - (i - 1)
  local a, b = stops[i], stops[i + 1]
  local rgb = {}
  for k = 1, 3 do
    rgb[k] = math.floor(a[k] + (b[k] - a[k]) * f + 0.5)
  end
  return ("#%02x%02x%02x"):format(rgb[1], rgb[2], rgb[3])
end

---Quantized color level (1..LEVELS) for a value.
function M.level(v, lo, hi)
  if hi == lo then
    return math.ceil(M.LEVELS / 2)
  end
  return math.min(M.LEVELS, math.floor((v - lo) / (hi - lo) * (M.LEVELS - 1) + 0.5) + 1)
end

function M.level_hex(l, stops)
  return M.hex((l - 1) / (M.LEVELS - 1), stops)
end

---The colors of a heat map (ECharts visualMap): chart { color-scale } (a list of
---"#rrggbb" stops, continuous) or chart { color-steps } (piecewise: [{value, color}], a
---value takes the color of the highest step it reaches); show.scale_min / scale_max (the
---range of the data mapped onto them); show.scale_mid: the range made even around it, the
---middle of the colors (Plotly zmid; without scale_min and scale_max).
---@return { color: fun(v: number): string?, lo: number, hi: number, stops: table?, steps: table? }
function M.colors(show, g, ctx)
  local chart = ctx.css:get()
  local lo = tonumber(nn(show.scale_min)) or g.lo
  local hi = tonumber(nn(show.scale_max)) or g.hi
  local mid = tonumber(nn(show.scale_mid))
  if mid and not nn(show.scale_min) and not nn(show.scale_max) then
    local d = math.max(math.abs(hi - mid), math.abs(mid - lo))
    lo, hi = mid - d, mid + d
  end
  local stops
  local scale = chart["--color-scale"]
  if not (type(scale) == "table" and #scale > 0) then -- else a named one (--color-scheme)
    scale = M.SCHEMES[chart["--color-scheme"] or ""]
  end
  if type(scale) == "table" and #scale > 0 then
    stops = {}
    for _, c in ipairs(scale) do
      local rgb = rgb_of(c)
      if not rgb then
        require("dbdash.util.error").raise(
          "render",
          ("color-scale: %q is not a #rrggbb color"):format(tostring(c))
        )
      end
      stops[#stops + 1] = rgb
    end
  end
  if chart["--color-reverse"] == true then -- high to low (Plotly reversescale)
    local base = stops or M.STOPS
    stops = {}
    for k = #base, 1, -1 do
      stops[#stops + 1] = base[k]
    end
  end
  local steps = chart["--color-steps"]
  if type(steps) == "table" and #steps > 0 then
    local list = {}
    for _, st in ipairs(steps) do
      list[#list + 1] = { value = tonumber(nn(st.value)) or 0, color = nn(st.color) }
    end
    table.sort(list, function(a, b)
      return a.value < b.value
    end)
    return {
      lo = lo,
      hi = hi,
      steps = list,
      color = function(v)
        local c = M.level_hex(1, stops)
        for _, st in ipairs(list) do
          if v >= st.value then
            c = st.color
          end
        end
        return c
      end,
    }
  end
  return {
    lo = lo,
    hi = hi,
    stops = stops,
    color = function(v)
      v = math.max(lo, math.min(hi, v))
      return M.level_hex(M.level(v, lo, hi), stops)
    end,
  }
end

---A color scale's legend line appended below a chart (`indent` columns in; legend {
---display: none } hides it): its range's colors, or its steps.
function M.legend(ctx, out, scale, indent, show)
  local N, C =
    require("dbdash.render.charts.lib.numbers"), require("dbdash.render.charts.lib.common")
  if show and C.legend_position(ctx, 2) == "none" then
    return out
  end
  local f = show and N.spec(show) or nil
  local parts, hl = { string.rep(" ", indent) }, {}
  local pos = indent
  local function put(s, group)
    parts[#parts + 1] = s
    if group then
      hl[#hl + 1] = { col_s = pos, col_e = pos + #s, group = group }
    end
    pos = pos + #s
  end
  if scale.steps then
    for i, st in ipairs(scale.steps) do
      put((i > 1 and "  " or "") .. "█", ctx.color(st.color))
      put(" ≥" .. N.text(st.value, f), ctx.css:hl("legend"))
    end
  else
    put(N.text(scale.lo, f) .. " ", ctx.css:hl("axis"))
    for l = 1, M.LEVELS do
      put("█", ctx.color(M.level_hex(l, scale.stops)))
    end
    put(" " .. N.text(scale.hi, f), ctx.css:hl("axis"))
  end
  out.lines[#out.lines + 1] = table.concat(parts)
  for _, h in ipairs(hl) do
    h.row = #out.lines - 1
    out.hl[#out.hl + 1] = h
  end
  return out
end

return M
