-- Zooming and panning a time axis (ARCHITECTURE.md#events): show.zoom names the arguments
-- of its range, which its keys set (the panel queries again; its query reads them):
--   show.zoom: { from: args.from, to: args.to, format: "%Y-%m-%d %H:%M:%S" }
-- The chart defines the arguments it names (strings, empty: the whole range) unless the
-- panel or the config declares them. A range not set yet is the result's (its x column's
-- times). The values are written with `format` (os.date) on show.time_zone's clock.
local C = require("dbdash.render.charts.lib.common")
local nn = require("dbdash.util.null").nn
local time = require("dbdash.util.time")

local M = {}

local function arg(v)
  return type(v) == "string" and v:match("^args%.([%a_][%w_]*)$") or nil
end

---show.zoom, checked: { from, to, format }; nil without one. Raises a message.
---@return { from: string, to: string, format: string }?
function M.spec(show)
  local z = nn(show.zoom)
  if z == nil then
    return nil
  end
  if type(z) ~= "table" then
    error("show.zoom is a mapping: { from: args.from, to: args.to }", 0)
  end
  local from, to = arg(nn(z.from)), arg(nn(z.to))
  if not (from and to) then
    error("show.zoom.from and show.zoom.to name the arguments of the range: args.<name>", 0)
  end
  local format = nn(z.format) or "%Y-%m-%d %H:%M:%S"
  if type(format) ~= "string" then
    error("show.zoom.format is an os.date format", 0)
  end
  return { from = from, to = to, format = format }
end

---The arguments show.zoom names (a chart type's `args`).
function M.args(show)
  local ok, z = pcall(M.spec, show)
  if not (ok and z) then
    return {}
  end
  local out = {}
  for _, k in ipairs({ "from", "to" }) do
    out[#out + 1] = {
      name = z[k],
      type = "string",
      show = true,
      description = ("The %s of the chart's time range (empty: the data's)"):format(k),
    }
  end
  return out
end

---The range of the result's x column (seconds), or nil.
local function data_range(rs, show)
  if not (rs and rs.columns) then
    return nil
  end
  local ok, xi = pcall(C.col, rs, nn(show.x_column), "x_column")
  if not ok then
    return nil
  end
  local lo, hi
  for _, row in ipairs(rs.rows) do
    local t = C.time_of(row[xi], show)
    if t then
      lo, hi = math.min(lo or t, t), math.max(hi or t, t)
    end
  end
  return lo, hi
end

---The range shown: the arguments' (each read as the time axis reads its times), else the
---result's.
local function current(ev, p, z)
  local show = p.cfg.show
  local values = require("dbdash.args").resolve_panel(p.cfg, ev.detail.dashboard.arg_state)
  local function read(v)
    return v ~= nil and v ~= vim.NIL and v ~= "" and C.time_of(v, show) or nil
  end
  local lo, hi = read(values[z.from]), read(values[z.to])
  if not (lo and hi) then
    local dlo, dhi = data_range(p.state.result, show)
    lo, hi = lo or dlo, hi or dhi
  end
  return lo, hi
end

---Set the range to [lo, hi].
local function set(ev, p, z, lo, hi)
  local zone = nn(p.cfg.show.time_zone)
  local a, err = time.format_in(lo, z.format, zone)
  local b = a and time.format_in(hi, z.format, zone)
  if not (a and b) then
    return ev.dashboard.warn(err or "zoom: the range cannot be written")
  end
  ev.dashboard.set_panel_args(ev.detail.dashboard, p, { [z.from] = a, [z.to] = b })
end

---The panel's zoom and its range, or a warning.
local function range(ev)
  local p = ev.detail.panel
  local ok, z = pcall(M.spec, p and p.cfg.show or {})
  if not (p and ok and z) then
    ev.dashboard.warn("this chart has no zoom (show.zoom)")
    return nil
  end
  local lo, hi = current(ev, p, z)
  if not (lo and hi and hi > lo) then
    ev.dashboard.warn("zoom: no time range (no times in the result)")
    return nil
  end
  return p, z, lo, hi
end

---Scale the range by `f` (a count: that many times) around the time at the cursor (a
---point's), else its middle.
local function scale(ev, f)
  local p, z, lo, hi = range(ev)
  if not p then
    return
  end
  local datum = ev.detail.datum
  local at = datum and type(datum.time) == "number" and datum.time or (lo + hi) / 2
  f = f ^ math.max(1, ev.detail.count or 0)
  set(ev, p, z, at - (at - lo) * f, at + (hi - at) * f)
end

---Move the range by `share` of its length (a count: that many times).
local function pan(ev, share)
  local p, z, lo, hi = range(ev)
  if not p then
    return
  end
  local d = (hi - lo) * share * math.max(1, ev.detail.count or 0)
  set(ev, p, z, lo + d, hi + d)
end

M.actions = {
  zoom_in = function(ev)
    scale(ev, 0.5)
  end,
  zoom_out = function(ev)
    scale(ev, 2)
  end,
  pan_left = function(ev)
    pan(ev, -0.5)
  end,
  pan_right = function(ev)
    pan(ev, 0.5)
  end,
  zoom_reset = function(ev) -- the whole range again (the arguments empty)
    local p = ev.detail.panel
    local ok, z = pcall(M.spec, p and p.cfg.show or {})
    if not (p and ok and z) then
      return ev.dashboard.warn("this chart has no zoom (show.zoom)")
    end
    ev.dashboard.set_panel_args(ev.detail.dashboard, p, { [z.from] = "", [z.to] = "" })
  end,
}

---A chart type's keys for its zoom (on `chart.<type>[zoom]`).
function M.keys(type)
  return {
    [("chart.%s[zoom]"):format(type)] = {
      ["+"] = "zoom_in",
      ["-"] = "zoom_out",
      ["<"] = "pan_left",
      [">"] = "pan_right",
      ["="] = "zoom_reset",
    },
  }
end

return M
