-- Queries a chart's content asks for (ARCHITECTURE.md#events): a form's options and
-- suggestions (charts/form/content.lua: its root's data.queries, key -> { sql, params });
-- and a form's templates (its defaults and placeholders: M.sync_defaults).
-- After a frame each one that changed (its statement or its bound values: a field it
-- reads), and each after a new result of the panel (a refresh), runs on its database;
-- its rows come back as the view's show.lookups[key] (an error: { error }), and the chart
-- is built again. An answer a newer one replaced is dropped.
local nn = require("dbdash.util.null").nn

local M = {}

---Run the panel's lookups that changed; `redraw(d)` draws an answer.
---@param d dbdash.Dashboard
---@param p dbdash.Panel
function M.sync(d, p, redraw)
  local root = p.chart_node and require("dbdash.render.content").root(p.chart_node)
  local queries = root and root.data and root.data.queries
  if not queries then
    return
  end
  if p.lookup_result ~= p.state.result then -- a new result (a refresh): every one again
    p.lookup_keys, p.lookup_result = {}, p.state.result
  end
  for key, q in pairs(queries) do
    local id = vim.inspect({ q.sql, q.params })
    if p.lookup_keys[key] ~= id then
      p.lookup_keys[key] = id
      local opts = p:query_opts()
      opts.params = q.params
      require("dbdash.db").query(p.cfg.database.url, q.sql, opts, function(err, rs)
        if p.lookup_keys[key] ~= id or not vim.api.nvim_buf_is_valid(d.buf or -1) then
          return -- (a newer one asked)
        end
        local lookups = vim.deepcopy(p.style.lookups or {})
        lookups[key] = err and { error = err.message or tostring(err) } or rs.rows
        p.style.lookups = lookups
        d:commit()
        redraw(d)
      end)
    end
  end
end

---A field's options (key "options") or suggestions ("datalist") where no chart keeps them
---(a table's cell, the row form): its own, else its query run now on the panel's database,
---its params bound from `values` (by name). `cb(options)`; an error: none and a warning.
---@param it dbdash.form.Item
---@param key "options"|"datalist"
---@param values table<string, any>
---@param cb fun(options: dbdash.form.Option[])
function M.options_async(p, it, key, values, cb)
  local fixed, q = it[key], it[key .. "_query"]
  if not q then
    return cb(fixed or {})
  end
  local opts = p:query_opts()
  opts.params = {}
  for i, name in ipairs(q.params) do
    local v = values[name]
    opts.params[i] = v == nil and vim.NIL or v
  end
  require("dbdash.db").query(p.cfg.database.url, q.query, opts, function(err, rs)
    vim.schedule(function()
      if err then
        require("dbdash.view.notifier").warn(it.label .. ": " .. (err.message or tostring(err)))
        return cb({})
      end
      local out = {}
      for i, r in ipairs(rs.rows) do
        out[i] = { value = r[1], label = tostring(r[2] == nil and r[1] or r[2]) }
      end
      cb(out)
    end)
  end)
end

---After a frame: a form's defaults and placeholders that are templates evaluated
---(Panel:evaluate_async, with `row` its query's row) once, again after a reset; they come
---back as the view's show.defaults and show.hints, and the form is built again.
---@param d dbdash.Dashboard
---@param p dbdash.Panel
function M.sync_defaults(d, p, redraw)
  local root = p.chart_node and require("dbdash.render.content").root(p.chart_node)
  local fields = root and root.tag == "form" and root.data and root.data.fields
  if not fields or p.style.defaults ~= nil or p.evaluating then
    return
  end
  local templates = vim.tbl_filter(function(it)
    local r = it.raw or {}
    return (
      require("dbdash.render.charts.form.values").literal(nn(r.default)) == nil
      and nn(r.default) ~= nil
    )
      or (
        require("dbdash.render.charts.form.values").literal(nn(r.placeholder)) == nil
        and nn(r.placeholder) ~= nil
      )
  end, fields)
  if #templates == 0 then
    return
  end
  local rs = p.state.result
  local row = {}
  if rs and rs.rows[1] then
    for i, c in ipairs(rs.columns) do
      row[c.name] = rs.rows[1][i]
    end
  end
  p.evaluating = true
  p:evaluate_async(fields, row, function(ev)
    p.evaluating = nil
    if not vim.api.nvim_buf_is_valid(d.buf or -1) then
      return
    end
    local errors = vim.tbl_extend("force", {}, p.style.errors or {})
    for name, msg in pairs(ev.errors) do
      errors[name] = msg
    end
    p.style.defaults, p.style.hints = ev.defaults, ev.hints
    p.style.errors = next(errors) and errors or nil
    d:commit()
    redraw(d)
  end)
end

return M
