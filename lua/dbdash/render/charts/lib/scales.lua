-- The scales of numeric axes (Chart.js scale types, Grafana's scale distribution): how a
-- value is placed (fwd: a value to the plot's coordinate, nil when it cannot be shown;
-- inv: back) and its ticks:
--   linear   as it is
--   log      log10; values above zero; a tick per power of ten
--   symlog   sign(v) * log10(1 + |v| / t), linear around zero up to the threshold t
--            (axes.*.linear_threshold, default 1; Grafana's symlog); zero and negative
--            values too; ticks at 0 and ±t·10^k
-- An axis' `reverse` (Chart.js reverse, ECharts inverse) draws it from its end.
local fmt = require("dbdash.render.format")

local M = {}

---@class dbdash.charts.Scale
---@field name "linear"|"log"|"symlog"
---@field reverse boolean
---@field rounds boolean the range is rounded out to whole steps (log, symlog)
---@field fwd fun(v: number): number?
---@field inv fun(t: number): number
---@field ticks fun(ctx: table?, lo: number, hi: number, count: integer?): number[], string[]

local function sign(v)
  return v < 0 and -1 or 1
end

---The scale `name` (linear when nil) with its threshold (symlog) and reverse.
---@param name string?
---@param threshold number?
---@param reverse boolean?
---@return dbdash.charts.Scale
function M.of(name, threshold, reverse)
  local t = (threshold and threshold > 0) and threshold or 1
  local s = { name = name or "linear", reverse = reverse == true, rounds = false }
  if s.name == "log" then
    s.rounds = true
    s.fwd = function(v)
      return v > 0 and math.log10(v) or nil
    end
    s.inv = function(e)
      return 10 ^ e
    end
    s.ticks = function(_, lo, hi)
      local values, labels = {}, {}
      for e = math.ceil(lo - 1e-9), math.floor(hi + 1e-9) do
        values[#values + 1] = e
        labels[#labels + 1] = fmt.number(10 ^ e)
      end
      return values, labels
    end
  elseif s.name == "symlog" then
    s.rounds = true
    s.fwd = function(v)
      return sign(v) * math.log10(1 + math.abs(v) / t)
    end
    s.inv = function(y)
      return sign(y) * t * (10 ^ math.abs(y) - 1)
    end
    s.ticks = function(_, lo, hi)
      local values, labels = {}, {}
      local function add(v)
        local y = s.fwd(v)
        if y >= lo - 1e-9 and y <= hi + 1e-9 then
          values[#values + 1] = y
          labels[#labels + 1] = fmt.number(v)
        end
      end
      for k = 12, 0, -1 do
        add(-t * 10 ^ k)
      end
      add(0)
      for k = 0, 12 do
        add(t * 10 ^ k)
      end
      return values, labels
    end
  else
    s.name = "linear"
    s.fwd = function(v)
      return v
    end
    s.inv = s.fwd
    s.ticks = function(ctx, lo, hi, count)
      return ctx.ticks(lo, hi, count)
    end
  end
  return s
end

return M
