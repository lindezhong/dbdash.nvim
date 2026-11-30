-- Stat chart: the value in 3-row block digits, the change since the previous refresh and a
-- sparkline of recent refreshes. Falls back to one line when the window is too narrow.
-- Appearance (CSS): value { font-size: big (block digits, the default) | normal, color },
-- value.<threshold class>, unit, label, delta.up / .down / .same, sparkline; delta and
-- sparkline { display: none } leave them out.
--   Active users
--   █▀█ ▄█  ▀▀█
--   █ █  █    █
--   █▄█ ▄█▄   █
--   ↑ 12.5%  ▁▂▄▃▅▇
local C = require("dbdash.render.charts.stat.common")
local W = require("dbdash.util.width")
local N = require("dbdash.render.charts.lib.numbers")

local M = { name = "big" }

-- 3-row glyphs; every row of a glyph has the same display width.
local FONT = {
  ["0"] = { "█▀█", "█ █", "█▄█" },
  ["1"] = { "▄█ ", " █ ", "▄█▄" },
  ["2"] = { "▀▀█", "█▀▀", "█▄▄" },
  ["3"] = { "▀▀█", " ▀█", "▄▄█" },
  ["4"] = { "█ █", "▀▀█", "  █" },
  ["5"] = { "█▀▀", "▀▀█", "▄▄█" },
  ["6"] = { "█▀▀", "█▀█", "█▄█" },
  ["7"] = { "▀▀█", "  █", "  █" },
  ["8"] = { "█▀█", "█▀█", "█▄█" },
  ["9"] = { "█▀█", "▀▀█", "▄▄█" },
  ["."] = { " ", " ", "▄" },
  [","] = { " ", " ", "▄" },
  [":"] = { " ", "▀", "▀" },
  ["-"] = { "   ", "▀▀▀", "   " },
  ["+"] = { "   ", "▄█▄", " ▀ " },
  ["%"] = { "█ ▄", "▄▀ ", "▀ █" },
  ["k"] = { "█  ", "█▄▀", "█ █" },
  ["M"] = { "█▄ ▄█", "█ ▀ █", "█   █" },
  ["G"] = { "█▀▀▀", "█ ▀█", "█▄▄█" },
  ["T"] = { "▀█▀", " █ ", " █ " },
  [" "] = { " ", " ", " " },
  ["$"] = { "▄█▀", "▀█▄", "▀█▀" },
  ["/"] = { "  █", " █ ", "█  " },
}

---The three rows of `s` in the block font, or nil when a character has no glyph.
local function big(s)
  local rows = { {}, {}, {} }
  for _, ch in ipairs(vim.fn.split(s, "\\zs")) do
    local g = FONT[ch]
    if not g then
      return nil
    end
    for r = 1, 3 do
      rows[r][#rows[r] + 1] = g[r]
    end
  end
  return {
    table.concat(rows[1], " "),
    table.concat(rows[2], " "),
    table.concat(rows[3], " "),
  }
end

---The show config of each value: the show itself, or one per show.value_columns entry
---(names or { column, label, format, unit, prefix }).
function M.values(show)
  local cols = show.value_columns ~= vim.NIL and show.value_columns or nil
  if not cols or #cols == 0 then
    return { show }
  end
  local out = {}
  for i, spec in ipairs(cols) do
    local sub = {}
    for k, v in pairs(show) do
      sub[k] = v
    end
    sub.title, sub.value_columns = vim.NIL, vim.NIL
    if type(spec) == "table" then
      for k, v in pairs(spec) do
        sub[k] = v
      end
      sub.value_column = spec.column
      sub.label = spec.label ~= nil and spec.label or spec.column
    else
      sub.value_column, sub.label = spec, spec
    end
    out[i] = sub
  end
  return out
end

---The computed style, group and element of a part of stat `stat` (or of the chart's part).
local function part_of(ctx, stat, tag)
  local node = require("dbdash.render.content.find").child(stat, tag)
  if node then
    return require("dbdash.css.style").get(node), require("dbdash.css").hl_of(node), node
  end
  return ctx.css:get(tag), ctx.css:hl(tag)
end

---The value: three rows of big digits when its font-size asks and they fit (the unit after
---the last), else one line.
local function value_lines(ctx, stat, out, text, unit, vstyle, group)
  local rows = vstyle["font-size"] ~= "normal" and big(text) or nil
  local fits = rows and W.width(rows[1]) + W.width(unit) <= ctx.width
  if not (rows and fits) then
    local s = W.truncate(text .. unit, ctx.width)
    out:add(s, { { 0, math.min(#s, #text), group } })
    return
  end
  for r = 1, 3 do
    local s = rows[r]
    local spans = { { 0, #s, group } }
    if r == 3 and unit ~= "" then
      local at = #s + #unit:match("^ *") -- the unit's own spacing is not colored
      spans[#spans + 1] = { at, #s + #unit, select(2, part_of(ctx, stat, "unit")) }
      s = s .. unit
    end
    out:add(s, spans)
  end
end

---The change since the previous value and the sparkline of the history, on one line.
local function trend_line(ctx, stat, out, show, history, number)
  local parts, spans, pos = {}, {}, 0
  local function put(s, g)
    spans[#spans + 1] = { pos, pos + #s, g }
    parts[#parts + 1] = s
    pos = pos + #s
  end
  local delta_style, _, delta_node = part_of(ctx, stat, "delta")
  if delta_style.display ~= "none" then
    local d = C.delta(history, show.delta_mode ~= vim.NIL and show.delta_mode or nil, number)
    if d then
      -- the direction comes from the panel's history, known here: set it on the element
      -- (the class restyles it) before reading its color
      local class = C.delta_class(d.dir, show.delta_colors ~= vim.NIL and show.delta_colors or nil)
      if delta_node then
        delta_node:set_classes({ class })
        put(d.text, require("dbdash.css").hl_of(delta_node))
      else
        put(d.text, ctx.css:hl("delta", { classes = { class } }))
      end
    end
  end
  if part_of(ctx, stat, "sparkline").display ~= "none" then
    local len = tonumber(show.sparkline_length ~= vim.NIL and show.sparkline_length or nil)
      or C.HISTORY
    local room = ctx.width - (pos > 0 and (W.width(table.concat(parts)) + 2) or 0)
    local spark = C.sparkline(history, math.min(len, room))
    if spark then
      if pos > 0 then
        parts[#parts + 1] = "  "
        pos = pos + 2
      end
      put(spark, select(2, part_of(ctx, stat, "sparkline")))
    end
  end
  if #parts > 0 then
    out:add(table.concat(parts), spans)
  end
end

---One value: the number (big or normal), its label, the change and the sparkline. Its
---parts are the elements of the i-th stat (render/content/chart.lua).
---The values the change is of: the history, or show.delta_reference (a number, or a
---column's value: as the value is reduced) and the value.
local function delta_history(rs, show, v, history)
  local ref = show.delta_reference ~= vim.NIL and show.delta_reference or nil
  if ref == nil then
    return history
  end
  if type(ref) ~= "number" then
    local sub = setmetatable({ value_column = ref }, { __index = show })
    ref = C.value(rs, sub)
  end
  if type(ref) ~= "number" or type(v) ~= "number" then
    return {}
  end
  return { ref, v }
end

local function one(rs, show, ctx, history, i)
  local chart = require("dbdash.render.content.find")
  local stat = chart.item(ctx.css.node, "stats", i or 1)
  local out = { lines = {}, hl = {} }
  function out.add(o, s, spans)
    o.lines[#o.lines + 1] = s
    for _, sp in ipairs(spans or {}) do
      o.hl[#o.hl + 1] = { row = #o.lines - 1, col_s = sp[1], col_e = sp[2], group = sp[3] }
    end
  end
  local v, err = C.value(rs, show)
  if err then
    out:add(err, { { 0, #err, ctx.css:hl("warning") } })
    return { lines = out.lines, hl = out.hl }
  end
  local text, unit = C.text(v, show)
  -- the value element: its threshold class (set when the DOM was built) colors it
  -- (Grafana colorMode is a rule: value.danger { background-color: ... })
  local vstyle, group = part_of(ctx, stat, "value")
  if not chart.child(stat, "value") then
    local classes = require("dbdash.render.charts.lib.common").value_classes(v, show)
    vstyle, group =
      ctx.css:get("value", { classes = classes }), ctx.css:hl("value", { classes = classes })
  end
  -- show.text_mode (Grafana textMode): auto (the value, the label under it), value,
  -- value_and_name (the name over the value), name (the name as the value), none
  local mode = show.text_mode ~= vim.NIL and show.text_mode or "auto"
  local label = show.label ~= vim.NIL and show.label or nil
  local name = tostring(label or (show.value_column ~= vim.NIL and show.value_column) or "")
  local lg = select(2, part_of(ctx, stat, "label"))
  if mode == "value_and_name" and name ~= "" then
    local l = W.truncate(name, ctx.width)
    out:add(l, { { 0, #l, lg } })
  end
  if mode == "name" then
    value_lines(ctx, stat, out, name, "", vstyle, group)
  elseif mode ~= "none" then
    value_lines(ctx, stat, out, text, unit, vstyle, group)
  end
  if label and mode == "auto" then -- a muted line under the value (Grafana stat text)
    local l = W.truncate(tostring(label), ctx.width)
    out:add(l, { { 0, #l, lg } })
  end
  trend_line(ctx, stat, out, show, delta_history(rs, show, v, history or {}), N.spec(show))
  return { lines = out.lines, hl = out.hl }
end

---Several values side by side (show.value_columns: names or { column, label, format,
---unit, prefix }, like a Grafana stat with several fields); the change and sparkline
---follow the first value only.
function M.render(rs, show, ctx)
  local subs = M.values(show)
  if #subs == 1 and subs[1] == show then
    return one(rs, show, ctx, ctx.history, 1)
  end
  if ctx.css:get()["--orientation"] == "vertical" then -- one under the other (Grafana)
    local out = { lines = {}, hl = {} }
    for i, sub in ipairs(subs) do
      local o = one(rs, sub, ctx, i == 1 and ctx.history or {}, i)
      local base = #out.lines + (i > 1 and 1 or 0)
      if i > 1 then
        out.lines[#out.lines + 1] = ""
      end
      vim.list_extend(out.lines, o.lines)
      for _, h in ipairs(o.hl) do
        out.hl[#out.hl + 1] = vim.tbl_extend("force", h, { row = h.row + base })
      end
    end
    return out
  end
  local outs, gap = {}, 4
  local w = math.max(8, math.floor((ctx.width - gap * (#subs - 1)) / #subs))
  for i, sub in ipairs(subs) do
    local sctx = setmetatable({ width = w }, { __index = ctx })
    outs[i] = one(rs, sub, sctx, i == 1 and ctx.history or {}, i)
  end
  return require("dbdash.render.output").beside(outs, w, gap)
end

return M
