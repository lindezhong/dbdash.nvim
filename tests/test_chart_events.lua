-- Events on charts (ARCHITECTURE.md#events): the regions of a chart's data (a series'
-- points, a bar's segments, a legend's items) with their datum: tooltips, copying a value,
-- links over the datum, turning a series off and on from its legend.
local sched = require("dbdash.dashboard")
local eq = MiniTest.expect.equality

local dir
local T = MiniTest.new_set({
  hooks = {
    pre_case = function()
      dir = vim.fs.normalize(vim.fn.tempname())
      vim.fn.mkdir(dir, "p")
      vim.cmd("runtime plugin/dbdash.lua")
    end,
    post_case = function()
      for _, d in ipairs(sched.list()) do
        sched.stop(d.path)
      end
      vim.cmd("silent! only")
    end,
  },
})

local function settled(d)
  for _, p in ipairs(d.panels) do
    vim.wait(5000, function()
      return (p.state.result ~= nil or p.state.error ~= nil) and not p.running
    end, 10)
  end
  require("dbdash.view.dashboard").redraw(d)
end

local function start(lines, name)
  local path = dir .. "/" .. (name or "board") .. ".yaml"
  vim.fn.writefile(vim.list_extend({ "database: { url: 'sqlite:///:memory:' }" }, lines), path)
  require("dbdash.view.dashboard").start(path, {})
  local d = assert(sched.get(sched.normalize(path)))
  settled(d)
  return d
end

---The first region whose node has `tag` (and, when given, whose datum `pred` accepts).
local function region(d, tag, pred)
  for _, h in ipairs(d.hits) do
    if h.node.tag == tag and (not pred or (h.datum and pred(h.datum))) then
      return h
    end
  end
  error(
    "no region of "
      .. tag
      .. " in "
      .. table.concat(vim.api.nvim_buf_get_lines(d.buf, 0, -1, false), "\n")
  )
end

---Put the cursor on a region (its first cell) and press keys.
local function press(d, h, keys)
  vim.api.nvim_set_current_win(vim.fn.bufwinid(d.buf))
  local line = vim.api.nvim_buf_get_lines(d.buf, h.row_s, h.row_s + 1, false)[1]
  local col = 0 -- the byte of display column h.x
  for i = 0, vim.fn.strchars(line) - 1 do
    if vim.fn.strdisplaywidth(vim.fn.strcharpart(line, 0, i)) >= h.x then
      col = vim.fn.byteidx(line, i)
      break
    end
  end
  vim.api.nvim_win_set_cursor(0, { h.row_s + 1, col })
  vim.api.nvim_feedkeys(vim.keycode(keys), "xt", false)
end

local LINE = {
  "args: [{ name: picked, default: none }]",
  "query:",
  "  sql: |",
  "    SELECT 'mon' AS day, 3 AS visits, 1 AS signups UNION ALL",
  "    SELECT 'tue', 7, 2 UNION ALL SELECT 'wed', 5, 4",
  "columns: { day: { role: x }, visits: { role: y }, signups: { role: y } }",
  "show:",
  "  type: line",
  "  legend: right",
  "keys:",
  "  series: { '<C-l>': { set: { picked: '{{ datum.series }}={{ datum.x }}={{ node.value }}' } } }",
}

T["a line's points: regions of its series with their datum, gh shows it"] = function()
  local d = start(LINE)
  local h = region(d, "series", function(x)
    return x.series == "visits" and x.x == "tue"
  end)
  eq(h.datum.value, 7)
  eq(h.datum.title, "visits\ntue: 7")
  press(d, h, "gh")
  local floats = vim.tbl_filter(function(w)
    return vim.api.nvim_win_get_config(w).relative ~= ""
  end, vim.api.nvim_list_wins())
  eq(#floats, 1)
  local text = vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(floats[1]), 0, -1, false)
  eq(vim.trim(table.concat(text, "|")):find("tue: 7", 1, true) ~= nil, true)
end

T["gy copies the value at the cursor; a link's template has the datum"] = function()
  local d = start(LINE)
  local h = region(d, "series", function(x)
    return x.series == "signups" and x.x == "wed"
  end)
  press(d, h, "gy")
  eq(vim.fn.getreg('"'), "4")
  press(d, h, "<C-l>")
  settled(d)
  eq(require("dbdash.args").resolve(d.cfg.shared_args, d.arg_state).picked, "signups=wed=4")
end

T["<CR> on a legend's item turns its series off (muted in the legend), again on"] = function()
  local d = start(LINE)
  local p = d.panels[1]
  local item = region(d, "legend-item")
  local name = item.node.attrs.name
  press(d, item, "<CR>")
  eq(p.style.hidden_series, { name })
  -- no point of it is drawn (no region), its legend's item stays, .off
  for _, h in ipairs(d.hits) do
    eq(h.datum ~= nil and h.datum.series == name, false)
  end
  item = region(d, "legend-item")
  eq(item.node.attrs.name, name)
  eq(item.node:has_class("off"), true)
  press(d, item, "<CR>")
  eq(p.style.hidden_series, {})
  eq(region(d, "legend-item").node:has_class("off"), false)
end

T["every series turned off: the axes and the legend stay, <CR> on an item turns it on"] = function()
  local charts = {
    { "line", "" },
    { "area", "" },
    { "bar", "" },
    { "bar", "chart: { renderer: vertical }" },
    { "combo", "" },
  }
  for i, c in ipairs(charts) do
    local lines = {
      "query:",
      "  sql: \"SELECT 'mon' AS day, 3 AS a, 1 AS b UNION ALL SELECT 'tue', 7, 2\"",
      "columns: { day: { role: x }, a: { role: y }, b: { role: y } }",
      "show:",
      "  type: " .. c[1],
      "  legend: right",
      "  hidden_series: [a, b]",
    }
    if c[2] ~= "" then
      vim.list_extend(lines, { "style: { " .. c[2] .. " }" })
    end
    local d = start(lines, "all_off_" .. i)
    local text = table.concat(vim.api.nvim_buf_get_lines(d.buf, 0, -1, false), "\n")
    eq({ c, text:find("no data", 1, true) }, { c, nil })
    local ok, item = pcall(region, d, "legend-item", nil)
    eq({ c, ok }, { c, true }) -- (which chart: the region's error does not tell)
    eq({ c, item.node:has_class("off") }, { c, true })
    press(d, item, "<CR>")
    eq({ c, #d.panels[1].style.hidden_series }, { c, 1 })
    require("dbdash.dashboard").stop(d.path)
  end
end

T["bars: each segment a region of its bar, its datum category, series and value"] = function()
  local d = start({
    "query:",
    "  sql: |",
    "    SELECT 'a' AS k, 3 AS x, 1 AS y UNION ALL SELECT 'b', 5, 2",
    "columns: { k: { role: x }, x: { role: y }, y: { role: y } }",
    "show: { type: bar }",
  })
  local h = region(d, "bar", function(x)
    return x.category == "b" and x.series == "x"
  end)
  eq(h.datum.value, 5)
  eq(h.node.attrs.category, "b")
  eq(h.datum.title, "b\nx: 5")
  -- horizontal too
  d = start({
    "query: { sql: \"SELECT 'a' AS k, 3 AS v UNION ALL SELECT 'b', 5\" }",
    "columns: { k: { role: x }, v: { role: y } }",
    "show: { type: bar, renderer: horizontal }",
  }, "horizontal")
  h = region(d, "bar", function(x)
    return x.category == "a"
  end)
  eq(h.datum.value, 3)
  eq(h.datum.title, "a: 3")
end

T["a pie's slices and its legend's lines: regions with the slice's datum"] = function()
  local q = {
    "query:",
    "  sql: \"SELECT 'IT' AS dept, 30 AS n UNION ALL SELECT 'HR', 10\"",
  }
  for _, r in ipairs({ "circle", "bar" }) do
    local d = start(
      vim.list_extend(vim.deepcopy(q), {
        "columns: { dept: { role: label }, n: { role: value } }",
        ("show: { type: pie, renderer: %s }"):format(r),
      }),
      r
    )
    local h = region(d, "series", function(x)
      return x.label == "HR"
    end)
    eq(h.datum.value, 10)
    eq(h.datum.title, "HR: 10 (25.0%)")
    h = region(d, "legend-item", function(x)
      return x.label == "IT"
    end)
    eq(h.node.attrs.name, "IT")
    press(d, h, "gy")
    eq(vim.fn.getreg('"'), "30")
  end
end

T["zoom: + - < > = set the arguments of a time axis' range (show.zoom)"] = function()
  local d = start({
    "query:",
    "  sql: |",
    "    WITH t(ts, v) AS (VALUES ('2026-01-01 00:00:00', 1), ('2026-01-01 04:00:00', 5),",
    "      ('2026-01-01 08:00:00', 2))",
    "    SELECT ts, v FROM t WHERE 1 = 1",
    "    {% if args.from %} AND ts >= '{{ args.from }}'{% endif %}",
    "    {% if args.to %} AND ts <= '{{ args.to }}'{% endif %}",
    "columns: { ts: { role: x }, v: { role: y } }",
    "show:",
    "  type: line",
    "  axes: { x_axis: { scale: time } }",
    "  zoom: { from: args.from, to: args.to }",
  }, "zoom")
  local p = d.panels[1]
  local function range()
    local v = require("dbdash.args").resolve_panel(p.cfg, d.arg_state)
    return { v.from, v.to }
  end
  eq(
    p.node:find(function(n)
      return n.tag == "chart"
    end).attrs.zoom,
    ""
  )
  -- at the middle point (04:00): half the range around it
  local h = region(d, "series", function(x)
    return x.value == 5
  end)
  eq(type(h.datum.time), "number")
  press(d, h, "+")
  settled(d)
  eq(range(), { "2026-01-01 02:00:00", "2026-01-01 06:00:00" })
  press(d, region(d, "series"), ">") -- half its length later
  settled(d)
  eq(range(), { "2026-01-01 04:00:00", "2026-01-01 08:00:00" })
  press(d, region(d, "series"), "=")
  settled(d)
  eq(range(), { vim.NIL, vim.NIL })
end

local STACKS = {
  "query:",
  "  sql: |",
  "    SELECT 'main;query;parse' AS stack, 3 AS n UNION ALL SELECT 'main;query;plan', 2",
  "    UNION ALL SELECT 'main;io', 5 UNION ALL SELECT 'other;x', 1",
}

T["trees: a node's region and datum; <CR> drills into it, <BS> back up"] = function()
  for _, t in ipairs({ "flame", "treemap", "sunburst", "tree" }) do
    local d = start(
      vim.list_extend(vim.deepcopy(STACKS), {
        "columns: { stack: { role: path }, n: { role: value } }",
        ("show: { type: %s }"):format(t),
      }),
      t
    )
    local p = d.panels[1]
    local h = region(d, "chart", function(x)
      return x.path == (t == "treemap" and "main/query/plan" or "main/query")
    end)
    if t ~= "treemap" then -- (a treemap's leaves: one level down)
      eq(h.datum.value, 5)
      eq(h.datum.title, "main / query\n5")
    end
    press(d, h, t == "tree" and "<C-]>" or "<CR>")
    eq(p.style.root, t == "treemap" and { "main" } or { "main", "query" })
    -- the drilled-into node is the root: what is not under it is not drawn
    local gone = t == "treemap" and "other/x" or "main/io"
    for _, x in ipairs(d.hits) do
      eq(x.datum ~= nil and x.datum.path == gone, false)
    end
    region(d, "chart", function(x)
      return x.path == "main/query/parse"
    end)
    if t ~= "treemap" then
      press(
        d,
        region(d, "chart", function(x)
          return x.path ~= nil
        end),
        "<BS>"
      )
      eq(p.style.root, { "main" })
    end
    press(
      d,
      region(d, "chart", function(x)
        return x.path ~= nil
      end),
      "<BS>"
    )
    eq(p.style.root, nil)
  end
end

T["tree: <CR> on a node closes it (its hidden count), again opens it"] = function()
  local d = start(
    vim.list_extend(vim.deepcopy(STACKS), {
      "columns: { stack: { role: path }, n: { role: value } }",
      "show: { type: tree }",
    }),
    "toggle"
  )
  local text = function()
    return table.concat(vim.api.nvim_buf_get_lines(d.buf, 0, -1, false), "\n")
  end
  eq(text():find("parse", 1, true) ~= nil, true)
  press(
    d,
    region(d, "chart", function(x)
      return x.path == "main/query"
    end),
    "<CR>"
  )
  eq(d.panels[1].style.collapsed, { ["main/query"] = true })
  eq(text():find("parse", 1, true), nil)
  eq(text():find("▸ 2", 1, true) ~= nil, true)
  local h = region(d, "chart", function(x)
    return x.path == "main/query"
  end)
  eq(h.datum.collapsed, true)
  press(d, h, "<CR>")
  eq(text():find("parse", 1, true) ~= nil, true)
end

T["tree on a canvas: a node's marker, its label and the cells between are one region"] = function()
  local d = start(
    vim.list_extend(vim.deepcopy(STACKS), {
      "columns: { stack: { role: path }, n: { role: value } }",
      "show: { type: tree }",
      "style: { chart: { renderer: horizontal } }",
    }),
    "marker"
  )
  local h = region(d, "chart", function(x)
    return x.path == "main/query"
  end)
  -- one region: the label "query", the cell after it, the marker
  local all = {}
  for _, x in ipairs(d.hits) do
    if x.datum and x.datum.path == "main/query" then
      all[#all + 1] = x
    end
  end
  eq(#all, 1)
  eq(h.width > #"query" + 1, true)
  press(d, { row_s = h.row_s, x = h.x + #"query" }, "<CR>") -- the cell between
  eq(d.panels[1].style.collapsed, { ["main/query"] = true })
end

T["traces: a span's line is its region; <CR> shows its details (tags, events)"] = function()
  local d = start({
    "query:",
    "  sql: |",
    "    SELECT 'a' AS id, NULL AS parent, 'GET /x' AS op, 'web' AS svc,",
    "      '2026-11-30 10:00:00.000' AS start, 240 AS ms, NULL AS events, '{}' AS tags",
    "    UNION ALL SELECT 'b', 'a', 'db query', 'db', '2026-11-30 10:00:00.050', 70,",
    '      \'["2026-11-30 10:00:00.100"]\', \'{"db.system":"postgresql"}\'',
    "columns:",
    "  id: { role: span_id }",
    "  parent: { role: parent }",
    "  op: { role: name }",
    "  svc: { role: service }",
    "  start: { role: start }",
    "  ms: { role: duration }",
    "  events: { role: events }",
    "  tags: { role: tags }",
    "show:",
    "  type: traces",
  }, "traces")
  local h = region(d, "span", function(x)
    return x.name == "db query"
  end)
  eq(h.datum.service, "db")
  eq(math.floor(h.datum.value + 0.5), 70)
  press(d, h, "<CR>")
  local float = vim.tbl_filter(function(w)
    return vim.api.nvim_win_get_config(w).relative ~= ""
  end, vim.api.nvim_list_wins())[1]
  local text =
    table.concat(vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(float), 0, -1, false), "\n")
  eq(text:find("db.system: postgresql", 1, true) ~= nil, true)
  eq(text:find("+50.000 ms", 1, true) ~= nil, true) -- the event, from the span's start
end

T["graph, sankey, chord: <CR> on a node focuses it (the others muted), again: no more"] = function()
  for _, t in ipairs({ "graph", "sankey", "chord" }) do
    local d = start({
      "query:",
      "  sql: |",
      "    SELECT 'a' AS s, 'b' AS t, 3 AS v UNION ALL SELECT 'b', 'c', 2",
      "    UNION ALL SELECT 'x', 'y', 4",
      "columns: { s: { role: source }, t: { role: target }, v: { role: value } }",
      ("show: { type: %s }"):format(t),
    }, "focus_" .. t)
    local p = d.panels[1]
    local h = region(d, "chart", function(x)
      return x.name == "b"
    end)
    eq(h.datum.into, 3)
    eq(h.datum.out, 2)
    eq(d.buf ~= nil, true)
    press(d, h, "<CR>")
    eq(p.style.focus, "b")
    local muted = false
    for _, m in ipairs(vim.api.nvim_buf_get_extmarks(d.buf, -1, 0, -1, { details = true })) do
      muted = muted or m[4].hl_group == "DbDashMuted"
    end
    eq(muted, true)
    press(
      d,
      region(d, "chart", function(x)
        return x.name == "b"
      end),
      "<CR>"
    )
    eq(p.style.focus, nil)
  end
end

T["text: ]e [e jump between errors, gl the lowest level, gd repeated lines"] = function()
  local d = start({
    "query:",
    "  sql: |",
    "    SELECT 'INFO start' AS l UNION ALL SELECT 'ERROR one' UNION ALL SELECT 'DEBUG x'",
    "    UNION ALL SELECT 'DEBUG x' UNION ALL SELECT 'WARN w' UNION ALL SELECT 'ERROR two'",
    "show: { type: text, level: auto, dedup: exact }",
  }, "text")
  local p = d.panels[1]
  local function text()
    return table.concat(vim.api.nvim_buf_get_lines(d.buf, 0, -1, false), "\n")
  end
  local function at()
    return vim.api.nvim_get_current_line()
  end
  eq(text():find("DEBUG x  ×2", 1, true) ~= nil, true)
  press(d, region(d, "line"), "]e")
  eq(at():find("ERROR one", 1, true) ~= nil, true)
  vim.api.nvim_feedkeys("]e", "xt", false)
  eq(at():find("ERROR two", 1, true) ~= nil, true)
  vim.api.nvim_feedkeys("[e", "xt", false)
  eq(at():find("ERROR one", 1, true) ~= nil, true)
  -- gl: from info up (debug left out), then warning, error, all again
  vim.api.nvim_feedkeys("gl", "xt", false)
  eq(p.style.min_level, "info")
  eq(text():find("DEBUG", 1, true), nil)
  eq(text():find("INFO start", 1, true) ~= nil, true)
  press(d, region(d, "line"), "gl")
  press(d, region(d, "line"), "gl")
  eq(p.style.min_level, "error")
  eq(text():find("WARN", 1, true), nil)
  press(d, region(d, "line"), "gl")
  eq(p.style.min_level, nil)
  -- gd: every line, then collapsed again
  press(d, region(d, "line"), "gd")
  eq(p.style.dedup, false)
  eq(text():find("×2", 1, true), nil)
  press(d, region(d, "line"), "gd")
  eq(p.style.dedup, "exact")
  eq(text():find("DEBUG x  ×2", 1, true) ~= nil, true)
end

T["i edits where something edits (a table's cell, a form's field), elsewhere a note"] = function()
  local d = start({
    "panels:",
    "  - query: { sql: \"SELECT 'a' AS k, 1 AS v\" }",
    "  - query: { sql: \"SELECT 'a' AS k, 1 AS v\" }",
    "    columns: { k: { role: x }, v: { role: y } }",
    "    show: { type: bar }",
  }, "edit_note")
  local notes = {}
  local orig = vim.notify
  vim.notify = function(msg)
    notes[#notes + 1] = msg
  end
  local exported = false
  local ui = vim.ui
  vim.ui = setmetatable({
    select = function()
      exported = true
    end,
  }, { __index = ui })
  press(d, region(d, "cell"), "i") -- a table without write: its own note
  press(d, region(d, "bar"), "i") -- a chart that does not edit: the dashboard's
  vim.notify, vim.ui = orig, ui
  eq(exported, false)
  eq(#notes, 2)
  eq(notes[1]:find("cannot change", 1, true) ~= nil, true)
  eq(notes[2]:find("nothing to edit here", 1, true) ~= nil, true)
end

return T
