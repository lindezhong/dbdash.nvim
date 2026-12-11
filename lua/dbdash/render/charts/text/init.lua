-- The text chart type (ARCHITECTURE.md#extending):
-- one line per row (logs, messages).
---The panel's lines of an error (line.error, line.critical).
local function errors(p)
  local out = {}
  p.node:walk(function(n)
    if n.tag == "line" and (n:has_class("error") or n:has_class("critical")) then
      out[#out + 1] = n
    end
  end)
  return out
end

-- show.min_level's steps (gl): all, then from info, warning, error up
local MIN_LEVELS = { "info", "warning", "error" }

local M = {
  -- the columns' roles (columns/init.lua): level, a line's log level
  roles = { level = {} },
  renderers = { "plain" },
  -- ]e [e the next and previous error, gl the lowest level shown (all, info, warning,
  -- error: show.min_level), gd repeated lines collapsed or not (show.dedup): view state
  keys = {
    ["chart.text"] = {
      ["]e"] = "next_error",
      ["[e"] = "prev_error",
      gl = "min_level",
      gd = "toggle_dedup",
    },
  },
  actions = {
    next_error = function(ev)
      local p = ev.detail.panel
      if p then
        ev.dashboard.move_next(ev.detail.dashboard, errors(p), 1, ev.detail.count)
      end
    end,
    prev_error = function(ev)
      local p = ev.detail.panel
      if p then
        ev.dashboard.move_next(ev.detail.dashboard, errors(p), -1, ev.detail.count)
      end
    end,
    min_level = function(ev)
      local p = ev.detail.panel
      if not p then
        return
      end
      local cur, next_ = p:show_config().min_level, MIN_LEVELS[1]
      for i, l in ipairs(MIN_LEVELS) do
        if l == cur then
          next_ = MIN_LEVELS[i + 1] -- (after error: all)
        end
      end
      ev.dashboard.set_style(ev.detail.dashboard, p, "min_level", next_)
      ev.dashboard.info(next_ and ("levels from %s"):format(next_) or "all levels")
    end,
    toggle_dedup = function(ev)
      local p = ev.detail.panel
      if not p then
        return
      end
      local cur = require("dbdash.util.null").nn(p:show_config().dedup)
      local on = require("dbdash.util.null").nn(p.cfg.show.dedup) or "exact"
      local to = on ---@type string|false
      if cur then -- (collapsed: every line)
        to = false
      end
      ev.dashboard.set_style(ev.detail.dashboard, p, "dedup", to)
      ev.dashboard.info(to and ("repeated lines collapsed (%s)"):format(to) or "every line")
    end,
  },
  -- lines > line, line-number (charts/text/content.lua)
  parts = require("dbdash.render.charts.text.content"),
  style = {
    ["line"] = { color = "DbDashText", ["text-overflow"] = "clip" },
    ["line-number"] = { color = "DbDashMuted", display = "none" },
    ["chart.text cell.null"] = { content = "" },
    -- the levels' colors (role level, show.level: auto), as Grafana's logs
    ["chart.text line.critical"] = { color = "DiagnosticError", ["font-weight"] = "bold" },
    ["chart.text line.error"] = { color = "DiagnosticError" },
    ["chart.text line.warning"] = { color = "DiagnosticWarn" },
    ["chart.text line.info"] = { color = "DiagnosticInfo" },
    ["chart.text line.debug"] = { color = "DbDashMuted" },
    ["chart.text line.trace"] = { color = "DbDashMuted" },
  },
}

return M
