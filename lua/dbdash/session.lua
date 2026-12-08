-- Sessions: the argument values of dashboards, saved and loaded like :mksession / :source
-- (:help dbdash-session-state). When to save and load is the user's session setup.
local M = {}

---For each running dashboard: its argument values that differ from the config (set on the
---command line, edited, or entered at start), as text, and its view state.
---@return table<string, { args: table<string, string>?, view: table? }> by config path
function M.state()
  local args = require("dbdash.args")
  local out = {}
  for _, d in ipairs(require("dbdash.dashboard").list()) do
    local values = {}
    for _, spec in ipairs(d.cfg.args) do
      local v = args.value(spec, d.arg_state)
      if v ~= nil and not vim.deep_equal(v, spec.default) then
        values[spec.key or spec.name] = args.format_value(v)
      end
    end
    local view = d:view_state()
    if next(values) or view then
      out[d.path] = { args = next(values) and values or nil, view = view }
    end
  end
  return out
end

-- Values for dashboards that are not running yet, applied when they start.
local pending = {}

---Apply what state() gave: running dashboards refresh with it, the others get it when
---they start. Unknown arguments, values that no longer parse, groups and panels the
---config has no more are skipped.
function M.restore(state)
  local sched = require("dbdash.dashboard")
  for path, entry in pairs(state or {}) do
    if type(path) == "string" and type(entry) == "table" then
      path = sched.normalize(path)
      entry = {
        args = type(entry.args) == "table" and entry.args or {},
        view = type(entry.view) == "table" and entry.view or nil,
      }
      local d = sched.get(path)
      if d then
        d:apply_args(entry.args)
        d:restore_view(entry.view)
      else
        pending[path] = entry
      end
    end
  end
end

---Write the changed argument values and the view state of running dashboards to `file`
---(JSON), like
---:mksession writes the windows. Dashboards themselves are restored by the session.
---@param file string
---@return boolean ok, string? err
function M.mksession(file)
  local data = vim.json.encode({ version = 2, dashboards = M.state() })
  local f, err = io.open(vim.fs.normalize(file), "w")
  if not f then
    return false, err
  end
  f:write(data, "\n")
  f:close()
  return true
end

---Load what mksession() wrote to `file`, like :source of a session.
---A missing file is not an error.
---@param file string
---@return boolean ok, string? err
function M.load_session(file)
  local f = io.open(vim.fs.normalize(file), "r")
  if not f then
    return true
  end
  local text = f:read("*a")
  f:close()
  local ok, data = pcall(vim.json.decode, text)
  if not ok or type(data) ~= "table" or data.version ~= 2 or type(data.dashboards) ~= "table" then
    return false, "dbdash: invalid session file " .. file
  end
  M.restore(data.dashboards)
  return true
end

---Values restored for `path` before it was running (consumed).
function M.take_pending(path)
  local v = pending[path]
  pending[path] = nil
  return v
end

return M
