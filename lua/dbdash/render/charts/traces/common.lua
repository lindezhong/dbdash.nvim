-- A traces chart's spans (Grafana's traces panel; its spans as TraceSpanRow): span_id_column,
-- parent_column (empty: a root), name_column, service_column, start_column (a time),
-- duration_column (milliseconds) or end_column; trace_column (a trace each), status_column
-- (an error's: span.error), kind_column, events_column (a JSON array of times: ◆),
-- tags_column (a JSON object: show.filter's tags). A trace's spans in tree order, each
-- one's children by their start; its critical path (span.critical; Jaeger's: from the
-- root's end back, the child that ends last before it, then before that one's start);
-- show.filter's matches (span.match; Grafana spanFilters), matches_only,
-- critical_path_only.
local C = require("dbdash.render.charts.lib.common")
local X = require("dbdash.render.charts.lib.timeaxis")
local nn = require("dbdash.util.null").nn

local M = {}

---@class dbdash.render.charts.traces.Span
---@field id string
---@field parent string?
---@field name string
---@field service string
---@field start number seconds since the epoch
---@field finish number
---@field kind string?
---@field error boolean
---@field events number[] times, seconds
---@field tags table<string, string>
---@field trace string its trace_column's value ("" without one)
---@field children dbdash.render.charts.traces.Span[]
---@field depth integer
---@field critical boolean?
---@field match boolean?

---A JSON cell's value (an array or an object), else nil.
local function json(v)
  if v == nil or v == vim.NIL then
    return nil
  end
  if type(v) == "table" then
    return v
  end
  local ok, out = pcall(vim.json.decode, tostring(v))
  return ok and type(out) == "table" and out or nil
end

---Whether a status cell is an error's: "error" (any case), OpenTelemetry's 2
---(STATUS_CODE_ERROR), or true.
local function is_error(v)
  if v == true or v == 2 then
    return true
  end
  local s = (v ~= nil and v ~= vim.NIL) and tostring(v):lower() or ""
  return s == "error" or s == "2" or s == "status_code_error"
end

---One span of a row, nil when its id or times are missing.
local function span_of(show, row, ix)
  local id = row[ix.id]
  local start = X.parse(row[ix.start], show)
  if id == nil or id == vim.NIL or not start then
    return nil
  end
  local finish
  if ix.finish then
    finish = X.parse(row[ix.finish], show)
  else
    local d = C.num(row[ix.duration])
    finish = d and start + d / 1000
  end
  if not finish then
    return nil
  end
  local p = ix.parent and row[ix.parent]
  local events = {}
  for _, e in ipairs(ix.events and json(row[ix.events]) or {}) do
    local t = X.parse(type(e) == "table" and (e.timestamp or e.time) or e, show)
    events[#events + 1] = t
  end
  local tags = {}
  for k, v in pairs(ix.tags and json(row[ix.tags]) or {}) do
    tags[tostring(k)] = tostring(v)
  end
  return {
    id = C.text(id),
    parent = (p ~= nil and p ~= vim.NIL and C.text(p) ~= "") and C.text(p) or nil,
    name = ix.name and C.text(row[ix.name]) or C.text(id),
    service = ix.service and C.text(row[ix.service]) or "",
    start = start,
    finish = math.max(start, finish),
    kind = ix.kind and row[ix.kind] ~= vim.NIL and C.text(row[ix.kind]) or nil,
    error = ix.status ~= nil and is_error(row[ix.status]),
    events = events,
    tags = tags,
    trace = ix.trace and C.text(row[ix.trace]) or "",
    children = {},
  }
end

---The columns of the rows' spans.
local function columns(rs, show)
  local function opt(v, field)
    return nn(v) and C.col(rs, v, field) or nil
  end
  return {
    id = C.col(rs, nn(show.span_id_column), "span_id_column"),
    parent = opt(show.parent_column, "parent_column"),
    name = opt(show.name_column, "name_column"),
    service = opt(show.service_column, "service_column"),
    start = C.col(rs, nn(show.start_column), "start_column"),
    finish = opt(show.end_column, "end_column"),
    duration = not nn(show.end_column) and C.col(rs, nn(show.duration_column), "duration_column"),
    trace = opt(show.trace_column, "trace_column"),
    status = opt(show.status_column, "status_column"),
    kind = opt(show.kind_column, "kind_column"),
    events = opt(show.events_column, "events_column"),
    tags = opt(show.tags_column, "tags_column"),
  }
end

---The critical path under `s` up to time `to` (Jaeger's): `s` is on it; going back from
---`to`, the child that ends last at or before the point, then on from its start.
local function critical(s, to)
  s.critical = true
  local kids = vim.list_slice(s.children)
  table.sort(kids, function(a, b)
    return a.finish > b.finish
  end)
  local at = to
  for _, k in ipairs(kids) do
    if k.finish <= at + 1e-9 and k.finish > s.start then
      critical(k, k.finish)
      at = k.start
    end
  end
end

---Whether `text` passes `op` against `want` (=, !=, =~, !~: ECMAScript regexes).
local function compare(text, op, want)
  want = tostring(want)
  if op == "=~" or op == "!~" then
    local ok = require("dbdash.util.ecma_regex").get(want):test(text)
    return (op == "=~") == ok
  elseif op == "!=" then
    return text ~= want
  end
  return text == want
end

---Whether a span passes show.filter (Grafana spanFilters): service and span (its name,
---with service_op, span_op), min_duration / max_duration (milliseconds), tags.
function M.passes(s, filter)
  if not filter then
    return true
  end
  local f = filter
  if nn(f.service) and not compare(s.service, nn(f.service_op) or "=", f.service) then
    return false
  end
  if nn(f.span) and not compare(s.name, nn(f.span_op) or "=", f.span) then
    return false
  end
  local ms = (s.finish - s.start) * 1000
  if (tonumber(nn(f.min_duration)) or -math.huge) > ms then
    return false
  end
  if ms > (tonumber(nn(f.max_duration)) or math.huge) then
    return false
  end
  for _, t in ipairs(nn(f.tags) or {}) do
    local v = s.tags[tostring(nn(t.key))]
    if v == nil or not compare(v, nn(t.op) or "=", nn(t.value) or "") then
      return false
    end
  end
  return true
end

---The traces of the rows (in order of their first span), each { id, spans (tree order),
---start, finish }, its spans' depth, critical and match set; the spans left out
---(matches_only, critical_path_only) are not in them.
---@return { id: string, spans: table[], start: number, finish: number, all: integer }[]
function M.traces(rs, show)
  local ix = columns(rs, show)
  local by_trace, order = {}, {}
  for _, row in ipairs(rs.rows) do
    local s = span_of(show, row, ix)
    if s then
      if not by_trace[s.trace] then
        by_trace[s.trace] = {}
        order[#order + 1] = s.trace
      end
      table.insert(by_trace[s.trace], s)
    end
  end
  local filter = nn(show.filter)
  local only_matches = nn(show.matches_only) == true and filter ~= nil
  local only_critical = nn(show.critical_path_only) == true
  local out = {}
  for _, id in ipairs(order) do
    local spans, by_id, roots = by_trace[id], {}, {}
    for _, s in ipairs(spans) do
      by_id[s.id] = s
    end
    for _, s in ipairs(spans) do
      local p = s.parent and by_id[s.parent]
      table.insert(p and p.children or roots, s)
    end
    local function by_start(a, b)
      return a.start < b.start
    end
    table.sort(roots, by_start)
    local list, lo, hi = {}, math.huge, -math.huge
    local function walk(s, depth)
      s.depth = depth
      table.sort(s.children, by_start)
      s.match = filter ~= nil and M.passes(s, filter)
      list[#list + 1] = s
      lo, hi = math.min(lo, s.start), math.max(hi, s.finish)
      for _, k in ipairs(s.children) do
        walk(k, depth + 1)
      end
    end
    for _, r in ipairs(roots) do
      walk(r, 0)
      critical(r, r.finish)
    end
    local kept = vim.tbl_filter(function(s)
      return (not only_matches or s.match) and (not only_critical or s.critical)
    end, list)
    out[#out + 1] = { id = id, spans = kept, start = lo, finish = hi, all = #list }
  end
  return out
end

---The services of the rows' spans, in order of appearance (the series).
function M.services(rs, show)
  local seen, out = {}, {}
  local all = vim.tbl_extend("force", show, { matches_only = false, critical_path_only = false })
  for _, t in ipairs(M.traces(rs, all)) do
    for _, s in ipairs(t.spans) do
      if not seen[s.service] then
        seen[s.service] = true
        out[#out + 1] = s.service
      end
    end
  end
  return out
end

---A span's datum (its line's region): name, service, id, duration (milliseconds, its
---value); its title the line's, `details` the lines of its details (<CR>: a dialog).
---@param s dbdash.render.charts.traces.Span
---@param t table its trace
---@param dur string its duration's text
---@return dbdash.render.Datum
function M.datum(s, t, dur)
  local ms = (s.finish - s.start) * 1000
  local details = {
    ("%s (%s)"):format(s.name, s.service),
    ("span     %s%s"):format(s.id, s.parent and ("  parent " .. s.parent) or ""),
  }
  if s.kind then
    details[#details + 1] = "kind     " .. s.kind
  end
  details[#details + 1] = ("start    +%s  %s"):format(
    ("%.3f ms"):format((s.start - t.start) * 1000),
    os.date("!%Y-%m-%d %H:%M:%S", math.floor(s.start)) .. " UTC"
  )
  details[#details + 1] = "duration " .. dur .. (s.error and "  error" or "")
  local keys = vim.tbl_keys(s.tags)
  table.sort(keys)
  if #keys > 0 then
    details[#details + 1] = "tags"
    for _, k in ipairs(keys) do
      details[#details + 1] = ("  %s: %s"):format(k, s.tags[k])
    end
  end
  if #s.events > 0 then
    details[#details + 1] = "events"
    for _, e in ipairs(s.events) do
      details[#details + 1] = ("  +%.3f ms"):format((e - s.start) * 1000)
    end
  end
  return {
    name = s.name,
    service = s.service,
    id = s.id,
    value = ms,
    error = s.error,
    title = ("%s (%s)\n%s"):format(s.name, s.service, dur),
    details = details,
  }
end

return M
