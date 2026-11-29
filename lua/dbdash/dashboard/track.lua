-- The values chart types keep from their panels' results (their `track`: stat's change and
-- sparkline), each new result their state tells (panel:state); renderers get them as
-- ctx.history.
local M = {}

---@param p dbdash.Panel
---@param rs dbdash.db.ResultSet
local function track(p, rs)
  local show = p.cfg.show
  local nn = require("dbdash.util.null").nn
  local t = require("dbdash.render.registry").type(nn(show.type) or "table", p.d.realm)
  if not (t and t.track) then
    return
  end
  local ok, v, keep = pcall(t.track, rs, show)
  if ok and v ~= nil then
    p.values = p.values or {}
    table.insert(p.values, v)
    while #p.values > math.max(1, tonumber(keep) or 1) do
      table.remove(p.values, 1)
    end
  end
end

---Keep the values of the panels of dashboard `d`.
---@param d dbdash.Dashboard
function M.attach(d)
  d.events:on("panel:state", function(p, st, changed)
    if changed.result then
      track(p, st.result)
    end
  end)
end

return M
