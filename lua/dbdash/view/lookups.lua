-- Queries a chart's content asks for (ARCHITECTURE.md#events): a form's options and
-- suggestions (charts/form/content.lua: its root's data.queries, key -> { sql, params }).
-- After a frame each one that changed (its statement or its bound values: a field it
-- reads), and each after a new result of the panel (a refresh), runs on its database;
-- its rows come back as the view's show.lookups[key] (an error: { error }), and the chart
-- is built again. An answer a newer one replaced is dropped.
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

return M
