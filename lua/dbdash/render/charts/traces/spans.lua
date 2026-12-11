-- A trace's spans as a timeline (Grafana's trace view): a line per span in tree order, its
-- name indented by its depth (▌ before it on the critical path), a bar from its start to
-- its end along the trace's time (◆ its events), its duration after it (lib/numbers:
-- unit, decimals; ms without one); the offsets over the bars; a header per trace with
-- a column of role trace; the services in a legend.
--   ┊ 0 ms                    120 ms                   240 ms
--   ▌GET /orders     ██████████████████████████████████████ 240 ms
--   ▌  auth            ████                                 20 ms
--      db query               ███████████◆                   70 ms
-- A span is span (.error, .critical, .match) > its name's color; its bar its service's
-- (series:nth-child(N), series.<service>).
local Tr = require("dbdash.render.charts.traces.common")
local C = require("dbdash.render.charts.lib.common")
local N = require("dbdash.render.charts.lib.numbers")
local W = require("dbdash.util.width")
local nn = require("dbdash.util.null").nn

local M = { name = "spans" }

---The number spec of the durations: the show's, else milliseconds.
local function spec_of(show)
  if nn(show.unit) or nn(show.format) then
    return N.spec(show)
  end
  return N.spec({ unit = "ms", decimals = nn(show.decimals) })
end

---Lines with highlight spans ({ col_s, col_e, group }).
local function new_out()
  local out = { lines = {}, hl = {}, hits = {} }
  function out.add(text, spans)
    out.lines[#out.lines + 1] = text
    for _, sp in ipairs(spans or {}) do
      if sp[3] and sp[2] > sp[1] then
        out.hl[#out.hl + 1] = { row = #out.lines - 1, col_s = sp[1], col_e = sp[2], group = sp[3] }
      end
    end
  end
  return out
end

---The bar of span `s` in `bw` cells of the trace's lo..hi: its cells' characters.
local function bar_cells(s, lo, hi, bw)
  local span = math.max(hi - lo, 1e-9)
  local c0 = math.floor((s.start - lo) / span * bw)
  local c1 = math.max(c0, math.ceil((s.finish - lo) / span * bw) - 1)
  c0, c1 = math.max(0, math.min(bw - 1, c0)), math.max(0, math.min(bw - 1, c1))
  local cells = {}
  for c = 0, bw - 1 do
    cells[c] = (c >= c0 and c <= c1) and "█" or " "
  end
  local events = {}
  for _, t in ipairs(s.events) do
    local c = math.max(0, math.min(bw - 1, math.floor((t - lo) / span * bw)))
    cells[c], events[c] = "◆", true
  end
  return cells, events
end

---One trace: its header (several traces, or a column of role trace), its offsets, its spans.
local function draw_trace(ctx, show, out, t, index, i0)
  local spec = spec_of(show)
  local texts, nw, dw = {}, 0, 0
  for k, s in ipairs(t.spans) do
    local name = (" "):rep(2 * s.depth) .. s.name .. (s.kind and (" (" .. s.kind .. ")") or "")
    texts[k] = { name = name, dur = N.text((s.finish - s.start) * 1000, spec) }
    nw, dw = math.max(nw, W.width(name)), math.max(dw, W.width(texts[k].dur))
  end
  nw = math.min(nw, math.max(8, math.floor(ctx.width * 0.35)))
  local bw = math.max(4, ctx.width - 1 - nw - 1 - dw - 1)
  local ag = ctx.css:hl("axis")
  if C.role_name(show, "trace") then
    local head = ("%s  %d spans  %s"):format(t.id, t.all, N.text((t.finish - t.start) * 1000, spec))
    out.add(head, { { 0, #head, ctx.css:hl("trace") } })
  end
  -- the offsets: the start, the middle and the end of the trace
  local lead = (" "):rep(nw + 2)
  local axis, cells = lead, (" "):rep(bw)
  for _, f in ipairs({ 0, 0.5, 1 }) do -- the start left, the middle centered, the end right
    local text = N.text((t.finish - t.start) * 1000 * f, spec)
    local at = math.floor(f * bw - f * W.width(text))
    at = math.max(0, math.min(bw - W.width(text), at))
    cells = cells:sub(1, at) .. text .. cells:sub(at + #text + 1)
  end
  axis = axis .. cells
  out.add((axis:gsub(" +$", "")), { { 0, #axis, ag } })
  local cg, eg = ctx.css:hl("critical"), ctx.css:hl("event")
  for k, s in ipairs(t.spans) do
    local i = i0 + k
    local name = W.truncate(texts[k].name, nw)
    local mark = s.critical and "▌" or " "
    local line = mark .. name .. (" "):rep(nw - W.width(name) + 1)
    local spans = {
      { 0, #mark, s.critical and cg or nil },
      { #mark, #mark + #name, C.item_hl(ctx, "spans", i, "span") or ctx.css:hl("span") },
    }
    local group = C.color(ctx, show, index[s.service], nil, s.service)
    local bar, events = bar_cells(s, t.start, t.finish, bw)
    for c = 0, bw - 1 do
      local at = #line
      line = line .. bar[c]
      if bar[c] ~= " " then
        spans[#spans + 1] = { at, #line, events[c] and eg or group }
      end
    end
    line = line .. " " .. (" "):rep(dw - W.width(texts[k].dur))
    spans[#spans + 1] = { #line, #line + #texts[k].dur, ctx.css:hl("duration") }
    out.add(line .. texts[k].dur, spans)
    local node = require("dbdash.render.content.find").item(ctx.css.node, "spans", i)
    if node then -- its line: its element, its datum (<CR>: its details)
      out.hits[#out.hits + 1] = {
        row_s = #out.lines - 1,
        row_e = #out.lines - 1,
        x = 0,
        width = W.width(out.lines[#out.lines]),
        node = node,
        datum = Tr.datum(s, t, texts[k].dur),
      }
    end
  end
  return i0 + #t.spans
end

function M.render(rs, show, ctx)
  local out = new_out()
  local traces = Tr.traces(rs, show)
  local any = false
  for _, t in ipairs(traces) do
    any = any or #t.spans > 0
  end
  if not any then
    local msg = "(no spans)"
    out.add(msg, { { 0, #msg, ctx.css:hl("note") } })
    return out
  end
  local services = Tr.services(rs, show)
  local index = {}
  for k, name in ipairs(services) do
    index[name] = k
  end
  local i = 0
  for _, t in ipairs(traces) do
    if #t.spans > 0 then
      i = draw_trace(ctx, show, out, t, index, i)
    end
  end
  if #services > 1 and C.legend_position(ctx, #services) ~= "none" then
    local line, spans = "", {}
    for k, name in ipairs(services) do
      local s = #line + (k > 1 and 2 or 0)
      line = line .. (k > 1 and "  " or "") .. "■"
      spans[#spans + 1] = { s, #line, C.color(ctx, show, k, nil, name) }
      s = #line + 1
      line = line .. " " .. name
      spans[#spans + 1] = { s, #line, C.item_hl(ctx, "legend", k, "legend") }
    end
    out.add(line, spans)
  end
  return out
end

return M
