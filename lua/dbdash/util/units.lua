-- Values with units, as Grafana writes them (packages/grafana-data/src/valueFormats): a unit
-- id scales the value to a readable magnitude and adds its symbol:
--   format(1536, "bytes")        -> "1.50 KiB"
--   format(1250, "ms")           -> "1.25 s"
--   format(0.257, "percentunit") -> "25.7%"
--   format(98765, "short")       -> "98.8 K"
--   format(3725, "dtdurations")  -> "1 hour"  (decimals 1: "1 hour, 2 minutes")
-- `decimals` fixes the decimals of the scaled number; without it they follow its magnitude
-- (fixed). Custom units: "suffix:<s>", "prefix:<s>", "si:<s>" (SI prefixes before <s>),
-- "count:<s>" (K, M, B, T, then <s>), "currency:<s>" (<s> before, scaled K, M, B, T); any
-- other text is written after the value ("users": "12 users"), as in Grafana.
local M = {}

---The decimals Grafana gives a number without `decimals`: none for integers, else two
---significant digits (three from 2.25 on).
local function auto_decimals(v)
  if v == math.floor(v) then
    return 0
  end
  local a = math.abs(v)
  local dec = -math.floor(math.log10(a)) + 1
  if a / 10 ^ -dec > 2.25 then
    dec = dec + 1
  end
  return math.max(0, dec)
end

---A number with `decimals` decimals (or its own, see auto_decimals), halves rounded up.
---@param v number
---@param decimals integer?
---@return string
function M.fixed(v, decimals)
  if v ~= v then
    return "NaN"
  elseif v == math.huge or v == -math.huge then
    return v > 0 and "∞" or "-∞"
  elseif v ~= 0 and math.abs(v) < 1e-15 and not decimals then
    return ("%g"):format(v)
  end
  local d = decimals and math.max(0, math.min(20, math.floor(decimals))) or auto_decimals(v)
  local f = 10 ^ d
  local s = ("%." .. d .. "f"):format(math.floor(v * f + 0.5) / f)
  return s == "-" .. ("%." .. d .. "f"):format(0) and s:sub(2) or s
end

---v scaled by powers of `factor`: `exts` are the suffixes from the power -`offset` on.
local function scaled(factor, exts, offset)
  offset = offset or 0
  return function(v, decimals)
    local i, a = 0, math.abs(v)
    if a > 0 then
      while i < #exts - offset - 1 and a >= factor ^ (i + 1) do
        i = i + 1
      end
      while i > -offset and a < factor ^ i do
        i = i - 1
      end
    end
    return "", M.fixed(v / factor ^ i, decimals), exts[offset + i + 1]
  end
end

local SI = { "f", "p", "n", "µ", "m", "", "k", "M", "G", "T", "P", "E", "Z", "Y" }
local BIN = { "", "Ki", "Mi", "Gi", "Ti", "Pi", "Ei", "Zi", "Yi" }

local function si(unit, offset)
  return scaled(
    1000,
    vim.tbl_map(function(p)
      return " " .. p .. unit
    end, SI),
    5 + (offset or 0)
  )
end

local function binary(unit, offset)
  return scaled(
    1024,
    vim.tbl_map(function(p)
      return " " .. p .. unit
    end, BIN),
    offset
  )
end

local function suffix(s, prefix)
  return function(v, decimals)
    return prefix and s or "", M.fixed(v, decimals), prefix and "" or s
  end
end

local KMBT = { "", "K", "M", "B", "T" }

local function count(symbol)
  local scale = scaled(1000, KMBT)
  return function(v, decimals)
    local _, n, ext = scale(v, decimals)
    return "", n, ext .. " " .. symbol
  end
end

local function currency(symbol)
  local scale = scaled(1000, KMBT)
  return function(v, decimals)
    local _, n, ext = scale(math.abs(v), decimals)
    return (v < 0 and "-" or "") .. symbol, n, ext
  end
end

-- The time ladder, in seconds; the units from a minute on are plural above 1.
local TIME = {
  { 1e-9, " ns" },
  { 1e-6, " µs" },
  { 1e-3, " ms" },
  { 1, " s" },
  { 60, " min", true },
  { 3600, " hour", true },
  { 86400, " day", true },
  { 604800, " week", true },
  { 31536000, " year", true },
}

---A time in units of `base` seconds, in the largest unit of the ladder it reaches (zero in
---its own).
local function time(base)
  return function(v, decimals)
    local secs, step = math.abs(v) * base, nil
    for _, t in ipairs(TIME) do
      if secs == 0 and t[1] == base or secs > 0 and secs >= t[1] * (1 - 1e-12) then
        step = t
      end
    end
    step = step or TIME[1]
    local n = v * base / step[1]
    return "", M.fixed(n, decimals), step[2] .. ((step[3] and math.abs(n) > 1) and "s" or "")
  end
end

local DURATION = {
  { 31536000, "year" },
  { 2592000, "month" },
  { 604800, "week" },
  { 86400, "day" },
  { 3600, "hour" },
  { 60, "minute" },
  { 1, "second" },
  { 0.001, "millisecond" },
}

---A duration in words, from its largest unit and `decimals` units after it (none by
---default): "1 hour, 2 minutes"; negative ones are "... ago".
local function duration(base, base_name)
  local function words(secs, decimals)
    local out, left = {}, (decimals or 0)
    for _, u in ipairs(DURATION) do
      local n = math.floor(secs / u[1] + 1e-9)
      if left >= 0 and (n >= 1 or #out > 0) then
        out[#out + 1] = n .. " " .. u[2] .. (n ~= 1 and "s" or "")
        secs = secs - n * u[1]
        left = left - 1
      end
    end
    if #out == 0 then
      local ms = M.fixed(secs * 1000, decimals)
      if tonumber(ms) == 0 then
        ms = M.fixed(secs * 1000) -- never a non-zero duration as 0
      end
      return ms .. " millisecond" .. (tonumber(ms) == 1 and "" or "s")
    end
    return table.concat(out, ", ")
  end
  return function(v, decimals)
    if v == 0 then
      return "", "0", " " .. base_name .. "s"
    end
    return "", words(math.abs(v) * base, decimals), v < 0 and " ago" or ""
  end
end

---A clock: "01h:02m:03s:004ms" from the largest part it reaches, `decimals` parts after
---it (all by default).
local function clock(base)
  local PARTS = { { 3600000, "h", 0 }, { 60000, "m", 2 }, { 1000, "s", 2 }, { 1, "ms", 3 } }
  return function(v, decimals)
    local ms = math.floor(math.abs(v) * base * 1000 + 0.5)
    local first = #PARTS
    for i, p in ipairs(PARTS) do
      if ms >= p[1] then
        first = math.min(first, i)
      end
    end
    local last = decimals and math.min(#PARTS, first + math.floor(decimals)) or #PARTS
    local out = {}
    for i = first, last do
      local p = PARTS[i]
      local n = math.floor(ms / p[1])
      ms = ms - n * p[1]
      out[#out + 1] = (i == 1 and tostring(n) or ("%0" .. p[3] .. "d"):format(n)) .. p[2]
    end
    return v < 0 and "-" or "", table.concat(out, ":"), ""
  end
end

local function group_thousands(s)
  local sign, int, rest = s:match("^(-?)(%d+)(.*)$")
  return sign .. int:reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", "") .. rest
end

---Each unit: function(v, decimals) -> prefix, number, suffix.
local UNITS = {
  none = suffix(""),
  short = scaled(1000, { "", " K", " Mil", " Bil", " Tri", " Quadr", " Quint", " Sext", " Sept" }),
  percent = suffix("%"),
  percentunit = function(v, decimals)
    return "", M.fixed(v * 100, decimals), "%"
  end,
  humidity = suffix(" %H"),
  dB = suffix(" dB"),
  ppm = suffix(" ppm"),
  sci = function(v, decimals)
    return "", ("%." .. (decimals or 2) .. "e"):format(v), ""
  end,
  hex = function(v, decimals)
    local n = tonumber(M.fixed(v, decimals)) or 0
    return n < 0 and "-" or "", ("%X"):format(math.floor(math.abs(n))), ""
  end,
  locale = function(v, decimals)
    return "", group_thousands(M.fixed(v, decimals)), ""
  end,
  bytes = binary("B"),
  kbytes = binary("B", 1),
  decbytes = si("B"),
  bits = binary("b"),
  decbits = si("b"),
  bps = si("b/s"),
  Bps = si("B/s"),
  binBps = binary("B/s"),
  hertz = si("Hz"),
  ns = time(1e-9),
  ["µs"] = time(1e-6),
  ms = time(1e-3),
  s = time(1),
  m = time(60),
  h = time(3600),
  d = time(86400),
  dtdurationms = duration(1e-3, "millisecond"),
  dtdurations = duration(1, "second"),
  clockms = clock(1e-3),
  clocks = clock(1),
  ops = count("ops/s"),
  reqps = count("req/s"),
  rps = count("rd/s"),
  wps = count("wr/s"),
  iops = count("io/s"),
  rpm = count("rd/m"),
  currencyUSD = currency("$"),
  currencyEUR = currency("€"),
  currencyGBP = currency("£"),
  currencyJPY = currency("¥"),
  currencyCNY = currency("¥"),
  celsius = suffix(" °C"),
  fahrenheit = suffix(" °F"),
  watt = si("W"),
  kwatt = si("W", 1),
  volt = si("V"),
  amp = si("A"),
  massg = si("g"),
  lengthm = si("m"),
  velocityms = suffix(" m/s"),
  pressurehpa = suffix(" hPa"),
}

local CUSTOM = {
  suffix = function(s)
    return suffix(s)
  end,
  prefix = function(s)
    return suffix(s, true)
  end,
  si = si,
  count = count,
  currency = currency,
}

---The formatter of a unit id: a listed one, a custom "<kind>:<symbol>", else the text
---as a suffix.
local function unit_of(id)
  if UNITS[id] then
    return UNITS[id]
  end
  local kind, s = id:match("^(%a+):(.*)$")
  if kind and CUSTOM[kind] then
    return CUSTOM[kind](s)
  end
  return suffix(" " .. id)
end

---The listed unit ids, sorted.
---@return string[]
function M.ids()
  local ids = vim.tbl_keys(UNITS)
  table.sort(ids)
  return ids
end

---`v` in `unit` as its parts: the text before the number, the number (with `decimals`
---decimals, else its own) and the text after it ("1.25", " s"; "$", "1.53", "K").
---@param v number
---@param unit string
---@param decimals integer?
---@return string prefix, string number, string suffix
function M.parts(v, unit, decimals)
  if v ~= v or v == math.huge or v == -math.huge then
    return "", M.fixed(v), ""
  end
  return unit_of(tostring(unit))(v, decimals)
end

---`v` in `unit`, with `decimals` decimals (else its own).
---@param v number
---@param unit string
---@param decimals integer?
---@return string
function M.format(v, unit, decimals)
  local pre, n, post = M.parts(v, unit, decimals)
  return pre .. n .. post
end

return M
