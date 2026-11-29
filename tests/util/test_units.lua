-- Expected texts from Grafana's valueFormats tests where the unit is the same.
local units = require("dbdash.util.units")
local eq = MiniTest.expect.equality
local T = MiniTest.new_set()

local function each(cases)
  for _, c in ipairs(cases) do
    eq({ c[1], c[2], c[3], units.format(c[3], c[1], c[2]) }, { c[1], c[2], c[3], c[4] })
  end
end

T["fixed: own decimals from the magnitude, halves up"] = function()
  for _, c in ipairs({
    { 100, nil, "100" },
    { 100.4, nil, "100" },
    { 100.5, nil, "101" },
    { 27.4, nil, "27.4" },
    { -100.5, nil, "-100" },
    { -100.6, nil, "-101" },
    { 3.23, nil, "3.23" },
    { 0.0245, nil, "0.0245" },
    { 1 / 3, nil, "0.333" },
    { 100, 1, "100.0" },
    { 100.37, 1, "100.4" },
    { 100.4, 2, "100.40" },
    { 0, 2, "0.00" },
    { -0.4, 0, "0" },
    { math.huge, nil, "∞" },
  }) do
    eq({ c[1], c[2], units.fixed(c[1], c[2]) }, { c[1], c[2], c[3] })
  end
  eq(units.fixed(0 / 0), "NaN")
end

T["scaled by 1000 or 1024"] = function()
  each({
    { "short", nil, 1000, "1 K" },
    { "short", nil, 1200, "1.20 K" },
    { "short", nil, 1000000, "1 Mil" },
    { "short", nil, 1000120, "1.00 Mil" },
    { "short", nil, 98765, "98.8 K" },
    { "short", nil, 9876543, "9.88 Mil" },
    { "short", nil, 12, "12" },
    { "kbytes", nil, 10000000, "9.54 GiB" },
    { "bytes", nil, 1536, "1.50 KiB" },
    { "bytes", nil, 0, "0 B" },
    { "decbytes", 0, 2500000, "3 MB" },
    { "bps", nil, 1500, "1.50 kb/s" },
    { "watt", nil, 0.002, "2 mW" },
    { "kwatt", 3, 1000, "1.000 MW" },
    { "hertz", 1, 2.4e9, "2.4 GHz" },
  })
end

T["times scale to the largest unit they reach"] = function()
  each({
    { "ms", 0, 100, "100 ms" },
    { "ms", 2, 1250, "1.25 s" },
    { "ms", 1, 10000086.123, "2.8 hours" },
    { "ms", 1, -10000086.123, "-2.8 hours" },
    { "ms", nil, 1000, "1 s" },
    { "ms", 0, 1200, "1 s" },
    { "s", nil, 0, "0 s" },
    { "s", nil, 0.0005, "500 µs" },
    { "s", 0, 90, "2 mins" },
    { "m", nil, 1, "1 min" },
    { "ns", 0, 1500, "2 µs" },
    { "h", nil, 48, "2 days" },
  })
end

T["durations in words, clocks"] = function()
  each({
    { "dtdurationms", 0, 0, "0 milliseconds" },
    { "dtdurationms", 0, 1, "1 millisecond" },
    { "dtdurationms", 0, -1, "1 millisecond ago" },
    { "dtdurationms", 1, 0.5, "0.5 milliseconds" },
    { "dtdurationms", 1, 0.9999, "1.0 millisecond" },
    { "dtdurations", 0, 0.0004, "0.400 milliseconds" },
    { "dtdurations", 0, 1, "1 second" },
    { "dtdurations", 2, 129600, "1 day, 12 hours, 0 minutes" },
    { "dtdurationms", 0, 38898367008, "1 year" },
    { "dtdurationms", 1, 38898367008, "1 year, 2 months" },
    { "dtdurations", nil, 3725, "1 hour" },
    { "clockms", 0, 999, "999ms" },
    { "clockms", nil, 59999, "59s:999ms" },
    { "clockms", 0, 59999, "59s" },
    { "clockms", 1, 3599999, "59m:59s" },
    { "clockms", nil, 7199999, "1h:59m:59s:999ms" },
    { "clockms", 1, 89999999, "24h:59m" },
    { "clocks", 2, 3725, "1h:02m:05s" },
  })
end

T["percents, counts, currencies, symbols"] = function()
  each({
    { "percent", nil, 42.5, "42.5%" },
    { "percentunit", nil, 0.257, "25.7%" },
    { "reqps", nil, 1500, "1.50K req/s" },
    { "ops", nil, 12, "12 ops/s" },
    { "currencyUSD", 2, 1532.82, "$1.53K" },
    { "currencyEUR", 2, -1532.82, "-€1.53K" },
    { "celsius", 1, 21.33, "21.3 °C" },
    { "locale", 0, 1234567, "1,234,567" },
    { "hex", nil, 255, "FF" },
    { "sci", 2, 12345, "1.23e+04" },
    { "none", nil, 3.23, "3.23" },
  })
end

T["custom units"] = function()
  each({
    { "prefix:b", nil, 1532.82, "b1533" },
    { "suffix: d", nil, 1532.82, "1533 d" },
    { "si:Ω", 3, 1000, "1.000 kΩ" },
    { "count:rows", nil, 2500, "2.50K rows" },
    { "currency:CHF ", 0, 1500, "CHF 2K" },
  })
  eq(units.format(1532.82, "a", 0), "1533 a") -- any other text follows the value
  eq(units.format(12, "nope:x"), "12 nope:x")
  eq({ units.parts(1250, "ms", 2) }, { "", "1.25", " s" })
  eq({ units.parts(-1532.82, "currencyUSD", 2) }, { "-$", "1.53", "K" })
end

T["every listed unit formats any number"] = function()
  for _, id in ipairs(units.ids()) do
    for _, v in ipairs({ 0, -1, 0.5, 1e12, -3.25e-7 }) do
      eq({ id, v, type(units.format(v, id)) }, { id, v, "string" })
    end
  end
  eq(#units.ids() >= 50, true)
end

T["the schema lists every unit"] = function()
  local f = assert(io.open("example/dbdash.schema.yaml", "rb"))
  local text = f:read("*a")
  f:close()
  local listed = text:match("Listed ids: (.-)%. Custom:")
  local ids = {}
  for id in listed:gsub("%s+", " "):gmatch("[^%s,;]+") do
    ids[#ids + 1] = id
  end
  table.sort(ids)
  eq(ids, units.ids())
end

return T
