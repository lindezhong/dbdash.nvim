-- The text chart type (ARCHITECTURE.md#extending):
-- one line per row (logs, messages).
local M = {
  renderers = { "plain" },
  -- lines > line, line-number (charts/text/content.lua)
  parts = require("dbdash.render.charts.text.content"),
  style = {
    ["line"] = { color = "DbDashText", ["text-overflow"] = "clip" },
    ["line-number"] = { color = "DbDashMuted", display = "none" },
    ["chart.text cell.null"] = { content = "" },
    -- the levels' colors (level_column), as Grafana's logs
    ["chart.text line.critical"] = { color = "DiagnosticError", ["font-weight"] = "bold" },
    ["chart.text line.error"] = { color = "DiagnosticError" },
    ["chart.text line.warning"] = { color = "DiagnosticWarn" },
    ["chart.text line.info"] = { color = "DiagnosticInfo" },
    ["chart.text line.debug"] = { color = "DbDashMuted" },
    ["chart.text line.trace"] = { color = "DbDashMuted" },
  },
}

return M
