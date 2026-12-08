-- Buttons (HTML's <button>; ARCHITECTURE.md#events): a form's (show.fields) and those of a
-- panel's title line (show.buttons) are written the same: a label, and what pressing one
-- does, one of
--   op       insert, update, delete (a form's fields, through the panel's edit.table and
--            edit.key), exec (stmt, params: the form's fields bound to its placeholders),
--            reset (the form's fields as its query and defaults have them); returning,
--            confirm, message
--   set, open, url   a link (templates over the element, `fields`, `args`)
--   action   a global action: refresh, export, describe, show_sql, modify, show_args,
--            reset (the arguments)
-- and accesskey (a key that presses it), tabindex (its place in <Tab>'s order).
-- Pressing one is view/form.lua's (the `press` action, <CR> on a button).
local nn = require("dbdash.util.null").nn

local M = {}

M.OPS = { insert = true, update = true, delete = true, exec = true, reset = true }

-- the global actions a button may run (css/keys.lua GLOBAL): not those that move the
-- cursor or act on the element itself
M.ACTIONS = {
  refresh = true,
  export = true,
  describe = true,
  show_sql = true,
  modify = true,
  show_args = true,
  reset = true,
}

---@return nil
local function fail(path, msg, ...)
  error(path .. ": " .. msg:format(...), 0)
end

local function sorted(set)
  local out = vim.tbl_keys(set)
  table.sort(out)
  return table.concat(out, ", ")
end

---A button as written (item) into `it`: its label, op, link or action. Raises a message.
---@param item table
---@param it table
---@param path string
function M.parse(item, it, path)
  it.type = "button"
  it.label = tostring(nn(item.label) or nn(item.op) or nn(item.action) or "Submit")
  for _, k in ipairs({ "accesskey", "tabindex" }) do
    local v = nn(item[k])
    if k == "accesskey" and v ~= nil and (type(v) ~= "string" or v == "") then
      fail(path .. ".accesskey", "a key")
    elseif k == "tabindex" and v ~= nil and (type(v) ~= "number" or v ~= math.floor(v)) then
      fail(path .. ".tabindex", "an integer")
    end
  end
  local op = nn(item.op)
  if op ~= nil then
    if not M.OPS[op] then
      fail(path .. ".op", "%s, not %s", sorted(M.OPS), tostring(op))
    end
    it.op = op
    if op == "exec" and type(nn(item.stmt)) ~= "string" then
      fail(path .. ".stmt", "exec runs a statement: stmt")
    end
    return
  end
  local action = nn(item.action)
  if action ~= nil then
    if not M.ACTIONS[action] then
      fail(path .. ".action", "%s, not %s", sorted(M.ACTIONS), tostring(action))
    end
    it.action = action
    return
  end
  for _, k in ipairs({ "set", "open", "url" }) do
    if nn(item[k]) ~= nil then
      it.link = { [k] = item[k], args = nn(item.args) }
      return
    end
  end
  fail(path, "a button has an op (%s), a link (set, open, url) or an action", sorted(M.OPS))
end

---A panel's title-line buttons (show.buttons), checked. Raises a message.
---@return table[]
function M.list(list, path)
  if type(list) ~= "table" or not vim.islist(list) then
    fail(path, "a list of buttons")
  end
  local out = {}
  for i, item in ipairs(list) do
    local at = ("%s[%d]"):format(path, i)
    if type(item) ~= "table" then
      fail(at, "a button is a mapping: { label, op | set | open | url | action }")
    end
    out[i] = { path = at, raw = item }
    M.parse(item, out[i], at)
  end
  return out
end

---What buttons write needs: the panel's edit.table (or a handler), edit.key to find a
---row; a form's fields (`form`: the panel is one).
---@param ctx table the config check's context (ctx:fail)
function M.check(ctx, p, buttons, form)
  local edit = p.edit or {}
  for _, b in ipairs(buttons) do
    local writes = b.op == "insert" or b.op == "update" or b.op == "delete"
    if (writes or b.op == "reset") and not form then
      ctx:fail(b.path or (p.prefix .. "show.buttons"), "%s is a form's (its fields)", b.op)
    elseif writes and not (edit.table or edit.handler) then
      ctx:fail(p.prefix .. "edit", "the %s button writes the panel's edit.table", b.op)
    elseif (b.op == "update" or b.op == "delete") and not edit.key then
      ctx:fail(p.prefix .. "edit.key", "the %s button finds its row by edit.key", b.op)
    end
  end
end

return M
