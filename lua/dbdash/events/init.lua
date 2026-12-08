-- Events (after Servo's DocumentEventHandler and Event::dispatch): an input at a buffer
-- position is hit-tested against what painting recorded (each panel's region, and in it
-- the rows of its title, argument line and chart) to find the target node; the event then
-- runs the listeners along the path from the document root to the target (capture) and
-- back (bubble). Listeners are added with node:on(type, fn, { capture = true }).
-- A key is an event too (ARCHITECTURE.md#events): its rule in the document's key sheets,
-- found from the target up (css/keys.lua), is dispatched as an `action` event at the
-- target.
local M = {}

---What an action may do (the functions of commands.lua; dbdash/init.lua sets it): a chart
---type's actions get it as `ev.dashboard`.
---@type table?
M.api = nil

---@class dbdash.events.Event
---@field type string
---@field target dbdash.dom.Node
---@field current dbdash.dom.Node? the node whose listener runs
---@field phase "capture"|"target"|"bubble"
---@field detail table? an `action` event's: name, action (the rule's value), lhs, count,
---  register, datum (of the region at the cursor: a chart's point), panel (the
---  dashboard's Panel of the target, if any), dashboard (the running dashboard)
---@field dashboard table? what an action may do (M.api)
---@field stopped boolean
local Event = {}
Event.__index = Event

function Event:stop_propagation()
  self.stopped = true
end

---The node at a buffer position of a dashboard (1-based line, 0-based display column):
---the innermost recorded region that contains it, else the document root; and the datum
---of that region (a chart's point, bar: dbdash.render.Datum), if it has one.
---@return dbdash.dom.Node?, dbdash.render.Datum?
function M.hit_test(d, lnum, dcol)
  if not d.doc then
    return nil
  end
  local row, best, best_area, datum = lnum - 1, nil, math.huge, nil
  for _, r in ipairs(d.hits or {}) do
    if row >= r.row_s and row <= r.row_e and (dcol or 0) >= r.x and (dcol or 0) < r.x + r.width then
      local area = (r.row_e - r.row_s + 1) * r.width
      if area <= best_area then
        best, best_area, datum = r.node, area, r.datum
      end
    end
  end
  return best or d.doc.root, best and datum or nil
end

---Dispatch an event at `target`: capture listeners from the root down, the target's
---listeners, then bubble listeners up to the root, until one stops it.
---@return dbdash.events.Event
function M.dispatch(type, target, detail)
  local ev = setmetatable({ type = type, target = target, detail = detail, stopped = false }, Event)
  return M.dispatch_event(ev)
end

---Dispatch an event made by the caller (its type, target and detail set).
---@param ev dbdash.events.Event
---@return dbdash.events.Event
function M.dispatch_event(ev)
  local type, target = ev.type, ev.target
  local path = target:ancestors() -- target first
  for k = #path, 2, -1 do -- capture: root .. parent
    local n = path[k]
    for _, l in ipairs(n.handlers and n.handlers[type] or {}) do
      if l.capture and not ev.stopped then
        ev.current, ev.phase = n, "capture"
        l.fn(ev)
      end
    end
  end
  for k = 1, #path do -- target, then bubble
    local n = path[k]
    for _, l in ipairs(n.handlers and n.handlers[type] or {}) do
      if (k == 1 or not l.capture) and not ev.stopped then
        ev.current, ev.phase = n, k == 1 and "target" or "bubble"
        l.fn(ev)
      end
    end
    if ev.stopped then
      break
    end
  end
  return ev
end

---The node at the cursor of the current window (a dashboard's buffer), and its datum.
---@return dbdash.dom.Node?, dbdash.render.Datum?
function M.at_cursor(d)
  local cursor = vim.api.nvim_win_get_cursor(0)
  local line = vim.api.nvim_get_current_line()
  return M.hit_test(d, cursor[1], vim.fn.strdisplaywidth(line:sub(1, cursor[2])))
end

---Is `n` in an inert element (a panel writing)?
local function inert(n)
  for x in M.path_up(n) do
    if x.attrs.inert ~= nil then
      return true
    end
  end
  return false
end

---A key pressed in a dashboard's buffer: the node at the cursor, its rule for the key, then
---the `action` event of the rule's action at that node. Nil when the sheets give the key no
---action there (turned off: false), false in an inert element (a panel writing,
---submitting: the key does nothing).
---@param d table the dashboard
---@param lhs string
---@param o { count: integer?, register: string?, lhs: string?, datum: table? }?
---@return dbdash.events.Event|false|nil
function M.key(d, lhs, o)
  o = o or {}
  local target, datum = M.at_cursor(d)
  if not target then
    return nil
  end
  if inert(target) then
    return false
  end
  local keys = require("dbdash.css.keys")
  local action = keys.lookup(d.doc.key_sheets, target, lhs)
  if not action then
    return nil
  end
  o.lhs, o.datum = lhs, datum
  return M.fire(d, target, action, o)
end

---The `action` event of `action` at `target` (a key's; an accesskey's press); false in an
---inert element.
---@return dbdash.events.Event|false
function M.fire(d, target, action, o)
  if inert(target) then
    return false
  end
  local keys = require("dbdash.css.keys")
  local panel = M.panel_of(d, target)
  local ev = setmetatable({
    type = "action",
    target = target,
    dashboard = M.api,
    stopped = false,
  }, Event)
  ev.detail = {
    name = keys.name(action),
    action = action,
    lhs = o.lhs,
    count = o.count or 0,
    register = o.register,
    datum = o.datum,
    panel = panel,
    dashboard = d,
  }
  return M.dispatch_event(ev)
end

---Focus the element at the cursor (CursorMoved; ARCHITECTURE.md#events): elements whose
---:focus or :focus-within changes restyle when the sheets use them.
---@param d table the dashboard
function M.focus_cursor(d)
  if not d.doc then
    return
  end
  M.focus(d, M.at_cursor(d))
end

---Focus `n` in the dashboard's document.
function M.focus(d, n)
  local style = require("dbdash.css.style")
  d.doc:set_focus(n, style.uses(d.doc, "focus") or style.uses(d.doc, "focus-within"))
end

---The first region painting recorded for `n` (rows of the buffer, 0-based).
local function region(d, n)
  for _, r in ipairs(d.hits or {}) do
    if r.node == n then
      return r
    end
  end
end

---The elements <Tab> moves between, in order (HTML's sequential focus navigation): those
---with a positive tabindex by it, then those of tabindex 0 as the document has them; only
---elements that are drawn. A negative tabindex is focusable, not in the order.
---@return dbdash.dom.Node[]
function M.tab_order(d)
  local list = {}
  d.doc.root:walk(function(n)
    local t = tonumber(n.attrs.tabindex)
    if t and t >= 0 and region(d, n) then
      list[#list + 1] = { n = n, t = t, i = #list }
    end
  end)
  table.sort(list, function(a, b)
    if (a.t == 0) ~= (b.t == 0) then
      return b.t == 0
    end
    if a.t ~= b.t then
      return a.t < b.t
    end
    return a.i < b.i
  end)
  return vim.tbl_map(function(e)
    return e.n
  end, list)
end

---Put the cursor on an element (the start of its region) and focus it.
---@return boolean moved
function M.move_to(d, n)
  local r = region(d, n)
  local win = d.buf and vim.fn.bufwinid(d.buf) or -1
  if not r or win == -1 then
    return false
  end
  local lnum = r.row_s + 1
  local line = vim.api.nvim_buf_get_lines(d.buf, r.row_s, lnum, false)[1] or ""
  -- the byte at display column x
  local col, w = 0, 0
  while col < #line and w < r.x do
    local ch = line:match("^[%z\1-\127\194-\244][\128-\191]*", col + 1)
      or line:sub(col + 1, col + 1)
    w, col = w + vim.fn.strdisplaywidth(ch), col + #ch
  end
  vim.api.nvim_win_set_cursor(win, { lnum, math.min(col, math.max(0, #line - 1)) })
  M.focus(d, n)
  return true
end

---Move the focus `step` elements on in the tab order (negative: back), from the focused
---element or the nearest one of the order it is in; round at the ends.
function M.focus_move(d, step)
  local order = M.tab_order(d)
  if #order == 0 then
    return
  end
  local at
  local n = d.doc.focus
  while n and not at do
    for i, x in ipairs(order) do
      if x == n then
        at = i
      end
    end
    n = n.parent
  end
  local i = at and ((at - 1 + step) % #order) + 1 or (step > 0 and 1 or #order)
  M.move_to(d, order[i])
end

---The elements with an accesskey: key -> element (the first in the document).
---@return table<string, dbdash.dom.Node>
function M.accesskeys(d)
  local out = {}
  if d.doc then
    d.doc.root:walk(function(n)
      local k = n.attrs.accesskey
      if type(k) == "string" and k ~= "" and not out[k] then
        out[k] = n
      end
    end)
  end
  return out
end

---The node and its ancestors, nearest first.
function M.path_up(n)
  return function()
    local cur = n
    if cur then
      n = cur.parent
    end
    return cur
  end
end

---The panel of a node (its nearest panel ancestor), as the dashboard's Panel.
function M.panel_of(d, node)
  while node do
    if node.tag == "panel" then
      for _, p in ipairs(d.panels) do
        if p.node == node then
          return p
        end
      end
    end
    node = node.parent
  end
end

return M
