-- Bars as rows of symbols (ECharts pictorialBar): bar { content } the symbol (●), as many
-- as a value takes: chart { --unit: U } a symbol per U of it (symbolRepeat with
-- symbolBoundingData), else { --repeat: N } N for the largest value (symbolRepeat: N),
-- else as many as fill the room for the largest; --symbol-gap blank cells between them
-- (symbolMargin), --clip: true the last one's part as ◐ (symbolClip), --repeat-direction:
-- start | end where the row starts (symbolRepeatDirection). A row per category (several
-- series: a row each under it), its value after it; chart { --orient: bt } columns up from
-- the bottom, the values over them and the categories under them.
--   North  ● ● ● ● ● ● ●  120
--   South  ● ● ● ◐  80
local bars = require("dbdash.render.charts.lib.bars")
local N = require("dbdash.render.charts.lib.numbers")
local C = require("dbdash.render.charts.lib.common")
local W = require("dbdash.util.width")

local M = { name = "pictorial" }

---The rows to draw: { label (the first of a category's), value, group }.
local function rows_of(list)
  local out = {}
  for _, b in ipairs(list) do
    if b.segments then
      for k, s in ipairs(b.segments) do
        out[#out + 1] = { label = k == 1 and b.label or "", value = s.value, group = s.group }
      end
    else
      out[#out + 1] = { label = b.label, value = b.value, group = b.group, text = b.text }
    end
  end
  return out
end

---How many symbols each row takes: a whole count and the last one's part (0..1).
function M.counts(rows, chart, room, step)
  local most = 0
  for _, r in ipairs(rows) do
    most = math.max(most, math.abs(r.value or 0))
  end
  local per -- the value a symbol stands for
  if chart["--unit"] and chart["--unit"] > 0 then
    per = chart["--unit"]
  elseif chart["--repeat"] and chart["--repeat"] > 0 then
    per = most / chart["--repeat"]
  else
    per = most / math.max(1, math.floor((room + step - 1) / step))
  end
  local out = {}
  for i, r in ipairs(rows) do
    local n = per > 0 and math.abs(r.value or 0) / per or 0
    if chart["--clip"] == true then
      local whole = math.floor(n)
      local part = n - whole
      out[i] =
        { whole = whole, half = part >= 0.25 and part < 0.75, extra = part >= 0.75 and 1 or 0 }
      out[i].whole = out[i].whole + out[i].extra
    else
      out[i] = { whole = math.floor(n + 0.5), half = false }
    end
  end
  return out
end

---The symbols of a count, `gap` blank cells apart.
local function symbols(symbol, c, gap)
  local parts = {}
  for _ = 1, c.whole do
    parts[#parts + 1] = symbol
  end
  if c.half then
    parts[#parts + 1] = "◐"
  end
  return table.concat(parts, (" "):rep(gap))
end

local function horizontal(ctx, show, rows, chart, symbol, gap)
  local out = { lines = {}, hl = {} }
  local spec = C.axes(show).ynumber
  local lw, vw, texts = 0, 0, {}
  for i, r in ipairs(rows) do
    lw = math.max(lw, W.width(r.label))
    texts[i] = r.text or N.text(r.value, spec)
    vw = math.max(vw, W.width(texts[i]))
  end
  lw = math.min(lw, math.max(4, math.floor(ctx.width / 3)))
  local sw = W.width(symbol)
  local room = math.max(sw, ctx.width - lw - vw - 4)
  local counts = M.counts(rows, chart, room, sw + gap)
  local at_end = chart["--repeat-direction"] == "end"
  for i, r in ipairs(rows) do
    local label = W.truncate(r.label, lw)
    local line = (" "):rep(lw - W.width(label)) .. label .. "  "
    local spans = { { 0, #line - 2, ctx.css:hl("axis") } }
    local run = symbols(symbol, counts[i], gap)
    run = W.truncate(run, room)
    local lead = at_end and room - W.width(run) or 0
    line = line .. (" "):rep(lead)
    spans[#spans + 1] = { #line, #line + #run, r.group }
    line = line .. run .. (" "):rep(math.max(0, room - lead - W.width(run))) .. "  "
    spans[#spans + 1] = { #line, #line + #texts[i], ctx.css:hl("value") }
    line = line .. texts[i]
    out.lines[i] = line:gsub(" +$", "")
    for _, sp in ipairs(spans) do
      out.hl[#out.hl + 1] = { row = i - 1, col_s = sp[1], col_e = sp[2], group = sp[3] }
    end
  end
  return out
end

local function vertical(ctx, show, rows, chart, symbol, gap)
  local spec = C.axes(show).ynumber
  local slot = math.max(W.width(symbol) + 1, math.floor(ctx.width / math.max(#rows, 1)))
  local height = math.max(3, math.min(ctx.plot_height or 10, ctx.height - 2))
  local counts = M.counts(rows, chart, height, 1 + gap)
  local at_end = chart["--repeat-direction"] == "end"
  local g = require("dbdash.render.charts.lib.grid").new(height + 2, #rows * slot)
  for i, r in ipairs(rows) do
    local c0 = (i - 1) * slot
    local mid = c0 + math.floor((slot - W.width(symbol)) / 2)
    local n = counts[i].whole + (counts[i].half and 1 or 0)
    for k = 1, n do
      local ch = (k == n and counts[i].half) and "◐" or symbol
      local from = at_end and 1 + (k - 1) * (1 + gap) or height - (k - 1) * (1 + gap)
      if from >= 1 and from <= height then
        g:text(from, mid, ch, r.group)
      end
    end
    local text = W.truncate(r.text or N.text(r.value, spec), slot)
    g:text(0, c0 + math.max(0, math.floor((slot - W.width(text)) / 2)), text, ctx.css:hl("value"))
    local label = W.truncate(r.label, slot - 1)
    g:text(
      height + 1,
      c0 + math.max(0, math.floor((slot - W.width(label)) / 2)),
      label,
      ctx.css:hl("axis")
    )
  end
  local o = g:output()
  for i, l in ipairs(o.lines) do
    o.lines[i] = l:gsub(" +$", "")
  end
  return o
end

function M.render(rs, show, ctx)
  local list = bars.from_show(rs, show, ctx)
  local rows = rows_of(list)
  if #rows == 0 then
    local msg = "(no values)"
    return {
      lines = { msg },
      hl = { { row = 0, col_s = 0, col_e = #msg, group = ctx.css:hl("note") } },
    }
  end
  local chart = ctx.css:get()
  local st = ctx.css:get("bar")
  local symbol = type(st.content) == "string" and st.content ~= "" and st.content or "●"
  local gap = math.max(0, chart["--symbol-gap"] or 1)
  if chart["--orient"] == "bt" or chart["--orient"] == "tb" then
    return vertical(ctx, show, rows, chart, symbol, gap)
  end
  return horizontal(ctx, show, rows, chart, symbol, gap)
end

return M
