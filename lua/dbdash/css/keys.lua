-- Key sheets (ARCHITECTURE.md#events): selector -> { lhs -> action }, parsed and cascaded as
-- style sheets are. A document has them by origin, as its style sheets: the chart types'
-- (`keys` of their init.lua, with the dashboard's own below), setup's ({ keys }), the
-- dashboard's (keys), a panel's (panels[].keys, for its subtree). A key's rule is found
-- from the target up: the first node a rule of the key matches; among the rules there,
-- the most specific, then the latest origin, then the latest written.
--   keys:
--     "table cell": { e: edit }
--     "chart.bar bar": { "<CR>": { set: { region: "{{ node.category }}" } } }
--     dashboard: { r: refresh, K: false }
-- An action is a name, a table of one name and its value ({ set = {...} }) or false (the
-- key keeps Vim's meaning there).
local match = require("dbdash.css.match")
local parser = require("dbdash.css.parser")

local M = {}

---@class dbdash.css.KeyRule
---@field selector dbdash.css.Selector
---@field keys table<string, string|table|false> lhs -> action
---@field order integer
---@field key string the selector list as written

---@class dbdash.css.KeySheet
---@field origin "ua"|"user"|"author"|"inline"
---@field rules dbdash.css.KeyRule[]
---@field scope dbdash.dom.Node? an inline sheet applies to this subtree only

-- The actions of every document (listeners on its root; their descriptions are the
-- mappings'), each with its default key on the dashboard (or on the elements of the
-- selector after it).
M.GLOBAL = {
  modify = { "a", "Modify an argument" },
  show_args = { "A", "Show arguments" },
  refresh = { "r", "Refresh now" },
  reset = { "R", "Reset arguments to defaults" },
  show_sql = { "s", "Show the rendered query" },
  export = { "ge", "Export the result" },
  -- (e edits: a table's cell, a form's field; their charts take it first, elsewhere a note)
  edit = { "e", "Edit the value under the cursor" },
  describe = { "K", "Show the description" },
  focus_next = { "<Tab>", "Focus the next element" },
  focus_prev = { "<S-Tab>", "Focus the previous element" },
  tooltip = { "gh", "Show the tooltip (the title) of the element" },
  copy = { "gy", "Copy the value at the cursor (a cell's, a point's, a bar's)" },
  -- (its key: the chart types' that hide series, <CR> on a legend's item)
  toggle_series = { nil, "Turn the series of a legend's item off or on" },
  press = { "<CR>", "Press the button", "button" }, -- (on buttons: render/buttons.lua)
  toggle_section = { "<CR>", "Open or close the group", "summary" },
  -- links (no default key): their values are templates over the element (ARCHITECTURE.md#events)
  set = { nil, "Set arguments, then refresh" },
  open = { nil, "Open a dashboard" },
  url = { nil, "Open a URL" },
}

-- What an action table may have beside its name: { open = file, args = {...} }.
M.OPTIONS = { open = { args = true } }

-- The actions of every dialog (view/dialog.lua; listeners on its root), each with its
-- default keys there (a button's <CR> presses it).
M.DIALOG = {
  close = { { "q", "<Esc>" }, "Close" },
  yank = { { "y" }, "Yank the text and close" },
  press = { {}, "Press the button" },
  submit = { { "<C-s>" }, "Submit the form" },
}

---The dashboard's own keys (the lowest of the UA origin): the global actions on its root
---(or the elements they are for).
---@return table<string, table<string, string>>
function M.defaults()
  local out = {}
  for name, def in pairs(M.GLOBAL) do
    if def[1] then
      local sel = def[3] or "dashboard"
      out[sel] = out[sel] or {}
      out[sel][def[1]] = name
    end
  end
  return out
end

local RANK = { ua = 1, user = 2, author = 3, inline = 4 }

---The name of an action (nil for false); a table's is its key that is no option.
---@param action string|table|false
---@return string?
function M.name(action)
  if type(action) == "table" then
    for k in pairs(action) do
      if not M.is_option(action, k) then
        return k
      end
    end
    return nil
  end
  return action or nil
end

---Is `k` an option of the action table (args of an open) rather than its name?
function M.is_option(action, k)
  for name, opts in pairs(M.OPTIONS) do
    if action[name] ~= nil and opts[k] then
      return true
    end
  end
  return false
end

---A link's values (ARCHITECTURE.md#events): set a map of argument names to templates, open
---a file (a template) and args, url a template.
---@return string? err
local function check_link(name, action)
  local v = action[name]
  if name == "set" then
    if type(v) ~= "table" or vim.islist(v) or next(v) == nil then
      return 'set is a mapping of arguments to values: { set = { region = "{{ node.value }}" } }'
    end
    for k, x in pairs(v) do
      if
        type(k) ~= "string"
        or not (type(x) == "string" or type(x) == "number" or type(x) == "boolean")
      then
        return "set: each argument's value is a string, a number or a boolean"
      end
    end
  elseif name == "open" or name == "url" then
    if type(v) ~= "string" or v == "" then
      return name .. " is a string (a template)"
    end
    local a = action.args
    if a ~= nil and (type(a) ~= "table" or vim.islist(a) and next(a) ~= nil) then
      return "open's args is a mapping of arguments to values"
    end
  end
end

---Check one action's shape: a name, false, or a table of one name.
---@return string? err
local function check_action(action)
  if action == false or (type(action) == "string" and action ~= "") then
    return nil
  end
  if type(action) == "table" then
    local names = {}
    for k in pairs(action) do
      if not M.is_option(action, k) then
        names[#names + 1] = k
      end
    end
    if #names ~= 1 or type(names[1]) ~= "string" then
      return "an action table has one name: { set = {...} }"
    end
    return check_link(names[1], action)
  end
  return "an action is a name, a table { name = value } or false"
end

---Parse a key sheet (selector -> { lhs -> action }). Errors carry the selector key (and
---the key) so a config can report its line.
---@param sheet table<string, table>
---@param order string[]? the selectors in the order written (default: sorted)
---@return dbdash.css.KeyRule[]?, { key: string, lhs: string?, message: string }? err
function M.parse(sheet, order)
  if type(sheet) ~= "table" then
    return nil, { key = "", message = "must be a key sheet (selector -> { key = action })" }
  end
  if order == nil then
    order = vim.tbl_keys(sheet)
    table.sort(order)
  end
  local rules = {}
  for _, key in ipairs(order) do
    local block = sheet[key]
    if type(block) ~= "table" or vim.islist(block) and next(block) ~= nil then
      return nil, { key = key, message = "expected a mapping of keys to actions" }
    end
    local keys = {}
    for lhs, action in pairs(block) do
      if type(lhs) ~= "string" or lhs == "" then
        return nil, { key = key, message = "a key is a non-empty string" }
      end
      local err = check_action(action)
      if err then
        return nil, { key = key, lhs = lhs, message = err }
      end
      keys[lhs] = action
    end
    for piece in (key .. ","):gmatch("([^,]*),") do
      local sel, err = parser.selector(piece)
      if not sel then
        return nil, { key = key, message = ("selector %q: %s"):format(vim.trim(piece), err) }
      end
      rules[#rules + 1] = { selector = sel, keys = keys, order = #rules + 1, key = key }
    end
  end
  return rules
end

---The first action name of `rules` that is not in `known` (with where it is).
---@param rules dbdash.css.KeyRule[]?
---@param known table<string, any>
---@return { key: string, lhs: string, message: string }?
function M.check_names(rules, known)
  for _, rule in ipairs(rules or {}) do
    local lhss = vim.tbl_keys(rule.keys)
    table.sort(lhss)
    for _, lhs in ipairs(lhss) do
      local name = M.name(rule.keys[lhs])
      if name and not known[name] then
        local names = vim.tbl_keys(known)
        table.sort(names)
        return {
          key = rule.key,
          lhs = lhs,
          message = ("unknown action '%s' (known: %s)"):format(name, table.concat(names, ", ")),
        }
      end
    end
  end
end

---Is the rule `r` (of sheet `rs`) overridden everywhere by an off rule `f` (of sheet `fs`):
---the same selector, the same scope or a wider one, a later origin or a later place?
local function shadows(fs, f, rs, r)
  if f.selector.text ~= r.selector.text or (fs.scope and fs.scope ~= rs.scope) then
    return false
  end
  local fr, rr = RANK[fs.origin] or 0, RANK[rs.origin] or 0
  return fr > rr or (fr == rr and f.order > r.order)
end

---Every key of the sheets with an action somewhere, sorted: a key turned off (false) by a
---later rule of the same selector wherever it has one is not.
---@param sheets dbdash.css.KeySheet[]
---@return string[]
function M.lhs_list(sheets)
  local live = {}
  for _, rs in ipairs(sheets) do
    for _, r in ipairs(rs.rules) do
      for lhs, action in pairs(r.keys) do
        if action and not live[lhs] then
          local off = false
          for _, fs in ipairs(sheets) do
            for _, f in ipairs(fs.rules) do
              if f.keys[lhs] == false and shadows(fs, f, rs, r) then
                off = true
              end
            end
          end
          live[lhs] = not off or nil
        end
      end
    end
  end
  local out = vim.tbl_keys(live)
  table.sort(out)
  return out
end

local function within(n, scope)
  while n do
    if n == scope then
      return true
    end
    n = n.parent
  end
  return false
end

local function better(a, b)
  for i = 1, 3 do
    if a.spec[i] ~= b.spec[i] then
      return a.spec[i] > b.spec[i]
    end
  end
  if a.rank ~= b.rank then
    return a.rank > b.rank
  end
  return a.order > b.order
end

---The action of key `lhs` at `target`: from the target up, the first node a rule of the
---key matches, the best rule there. False when that rule turns the key off; nil when no
---rule has it. The node it was found on is returned too.
---@param sheets dbdash.css.KeySheet[]
---@param target dbdash.dom.Node
---@param lhs string
---@return string|table|false|nil action, dbdash.dom.Node? node
function M.lookup(sheets, target, lhs)
  local n = target
  while n do
    local best
    for _, s in ipairs(sheets) do
      if not s.scope or within(n, s.scope) then
        for _, rule in ipairs(s.rules) do
          local action = rule.keys[lhs]
          if action ~= nil and match.selector(rule.selector, n) then
            local c = {
              action = action,
              spec = rule.selector.specificity,
              rank = RANK[s.origin] or 0,
              order = rule.order,
            }
            if not best or better(c, best) then
              best = c
            end
          end
        end
      end
    end
    if best then
      return best.action, n
    end
    n = n.parent
  end
  return nil
end

return M
