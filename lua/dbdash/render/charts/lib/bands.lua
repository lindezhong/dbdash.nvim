-- Bands and lines over a plot: show.thresholds drawn on xy and bar charts
-- (show.thresholds_style, Grafana's thresholds style) and mark_areas (ECharts markArea).
-- A band is a background over the plot's cells (under what is drawn: priority 50), in its
-- element's background-color (threshold.<class>, mark-area.<class>); a line is its color.
local nn = require("dbdash.util.null").nn
local W = require("dbdash.util.width")

local M = {}

-- The default colors of the thresholds' classes (an author's sheet overrides them): their
-- lines in the classes' colors, their areas in dark tints of them.
local STYLE = {
  ["threshold"] = { color = "DbDashMuted" },
  ["threshold.success"] = { color = "DiagnosticOk", ["background-color"] = "#1f3326" },
  ["threshold.info"] = { color = "DiagnosticInfo", ["background-color"] = "#1d2b3a" },
  ["threshold.warning"] = { color = "DiagnosticWarn", ["background-color"] = "#3a331d" },
  ["threshold.danger"] = { color = "DiagnosticError", ["background-color"] = "#3a1f22" },
  ["mark-area"] = { color = "DbDashMuted", ["background-color"] = "#2a2a3a" },
  ["mark-area.success"] = { color = "DiagnosticOk", ["background-color"] = "#1f3326" },
  ["mark-area.info"] = { color = "DiagnosticInfo", ["background-color"] = "#1d2b3a" },
  ["mark-area.warning"] = { color = "DiagnosticWarn", ["background-color"] = "#3a331d" },
  ["mark-area.danger"] = { color = "DiagnosticError", ["background-color"] = "#3a1f22" },
}

---Chart type `t`'s style with the bands' defaults (scoped to chart.<t>).
function M.with_style(t, style)
  local out = vim.deepcopy(style or {})
  for sel, decls in pairs(STYLE) do
    out["chart." .. t .. " " .. sel] = out["chart." .. t .. " " .. sel] or decls
  end
  return out
end

---show.thresholds_style's parts: { line, dashed, area, series } (off: none of them).
---@return { line: boolean, dashed: boolean, area: boolean, series: boolean }
function M.style(show)
  local v = nn(show.thresholds_style) or "off"
  local out = {}
  for part in tostring(v):gmatch("[^+]+") do
    out[part] = true
  end
  return out
end

---The steps of show.thresholds as bands: { from, to, class } over the values (from nil:
---from below, to nil: up from it), in value order; thresholds_below: each step's class
---below its value.
---@return { from: number?, to: number?, class: string? }[]
function M.bands(show)
  local T = require("dbdash.render.thresholds")
  local below = nn(show.thresholds_below) == true
  local steps = T.steps(nn(show.thresholds), below)
  table.sort(steps, function(a, b)
    return a.value < b.value
  end)
  local out = {}
  for i, s in ipairs(steps) do
    if below then
      out[#out + 1] = { from = steps[i - 1] and steps[i - 1].value, to = s.value, class = s.class }
    else
      out[#out + 1] = { from = s.value, to = steps[i + 1] and steps[i + 1].value, class = s.class }
    end
  end
  return out
end

---show.mark_areas (ECharts markArea): { from, to, axis ("y" or "x"), label, classes }
---(from or to nil: the axis' end).
---@return { from: any, to: any, axis: string, label: string?, classes: string[] }[]
function M.areas(show)
  local out = {}
  for _, a in ipairs(nn(show.mark_areas) or {}) do
    local class = nn(a.class)
    out[#out + 1] = {
      from = nn(a.from),
      to = nn(a.to),
      axis = nn(a.axis) == "x" and "x" or "y",
      label = nn(a.label) and tostring(nn(a.label)) or nil,
      classes = class and { class } or {},
    }
  end
  return out
end

---The group of element `tag` with `classes`: its color (`what` "color") or its
---background (`what` "background-color") alone; nil without one (a threshold's without a
---class: none, its class is what colors it).
function M.group(ctx, tag, classes, what)
  classes = classes or {}
  if tag == "threshold" and #classes == 0 then
    return nil
  end
  local c = ctx.css:get(tag, { classes = classes })[what]
  return c and require("dbdash.css.hl").group({ [what] = c }) or nil
end

---The byte offset of cell `col` of `line` (its end past the last cell).
local function byte_of(line, col)
  local k, b = 0, 0
  for ch in W.chars(line) do
    if k >= col then
      return b
    end
    k, b = k + W.width(ch), b + #ch
  end
  return b
end

---A band over `body` (lines and hl of a plot): rows r1..r2, cells c1..c2 (0-based, both
---in it), in `group`, under the drawing.
function M.paint(body, r1, r2, c1, c2, group)
  if not group then
    return
  end
  for r = math.max(0, math.min(r1, r2)), math.min(#body.lines - 1, math.max(r1, r2)) do
    local line = body.lines[r + 1]
    local s, e = byte_of(line, math.min(c1, c2)), byte_of(line, math.max(c1, c2) + 1)
    if e > s then
      body.hl[#body.hl + 1] = { row = r, col_s = s, col_e = e, group = group, priority = 50 }
    end
  end
end

return M
