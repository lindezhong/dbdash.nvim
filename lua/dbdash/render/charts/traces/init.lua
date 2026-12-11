-- The traces chart type (ARCHITECTURE.md#extending): a trace's spans along its time, in
-- tree order (Grafana's traces panel), its critical path marked, show.filter's matches.
local content = require("dbdash.render.content.chart")
local G = require("dbdash.render.charts.lib.groups")

local M = {
  -- the columns' roles (columns/init.lua): a span's span_id, start and end or duration;
  -- parent, name, service, trace, status, kind, events, tags
  roles = {
    span_id = { required = true },
    start = { required = true },
    ["end"] = {},
    duration = {},
    parent = {},
    name = {},
    service = {},
    trace = {},
    status = {},
    kind = {},
    events = {},
    tags = {},
  },
  role_sets = { { "end" }, { "duration" } },
  renderers = { "spans" },
  -- <CR> on a span: its details (tags, events) in a dialog
  keys = { ["chart.traces span"] = { ["<CR>"] = "span_details" } },
  actions = {
    span_details = function(ev)
      local datum = ev.detail.datum
      if not (datum and datum.details) then
        return ev.dashboard.warn("not on a span")
      end
      ev.dashboard.show_text(datum.name, datum.details)
    end,
  },
  -- series[service] (its bars' color), legend; span (one per span shown: .error,
  -- .critical, .match); trace, critical, event, duration, axis (parts of the chart)
  parts = content.parts(function(rs, show)
    local Tr = require("dbdash.render.charts.traces.common")
    local spans = {}
    for _, t in ipairs(Tr.traces(rs, show)) do
      for _, s in ipairs(t.spans) do
        spans[#spans + 1] = s
      end
    end
    local services = Tr.services(rs, show)
    return { series = services, legend = services, spans = spans }
  end, {
    G.series({}),
    G.legend(),
    {
      kind = "spans",
      tag = "span",
      fields = function(s)
        local classes = {}
        for _, c in ipairs({ "error", "critical", "match" }) do
          if s[c] then
            classes[#classes + 1] = c
          end
        end
        return { classes = classes, attrs = { name = s.name, service = s.service } }
      end,
      sig = function(s)
        return table.concat(
          { s.id, tostring(s.error), tostring(s.critical), tostring(s.match) },
          "\2"
        )
      end,
    },
  }),
  style = {
    ["chart.traces span"] = { color = "DbDashText" },
    ["chart.traces span.error"] = { color = "DiagnosticError" },
    ["chart.traces span.match"] = { ["background-color"] = "Search" },
    ["chart.traces critical"] = { color = "DiagnosticWarn" }, -- ▌ on the critical path
    ["chart.traces event"] = { color = "DbDashText" }, -- ◆ a span's events
    ["chart.traces duration"] = { color = "DbDashMuted" },
    ["chart.traces trace"] = { color = "DbDashHeader" }, -- a trace's header
  },
}

return M
