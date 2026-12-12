-- Dashboard buffer (ARCHITECTURE.md#drawing): scratch buffer named dbdash://<abs path>, content
-- written with extmark highlights; countdown and errors are extmarks, never buffer text.
local M = {}

M.ns = vim.api.nvim_create_namespace("dbdash")
M.ns_status = vim.api.nvim_create_namespace("dbdash_status")

local PREFIX = "dbdash://"

---@param path string absolute config path
function M.name(path)
  return PREFIX .. path
end

---Config path from a buffer name, or nil.
---@param name string
---@return string?
function M.path_of(name)
  local p = name:sub(1, #PREFIX) == PREFIX and name:sub(#PREFIX + 1) or nil
  return p ~= "" and p or nil
end

---Existing buffer with exactly this name.
local function find(name)
  for _, b in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_get_name(b) == name then
      return b
    end
  end
end

---What a key's mapping says it does: the global actions' descriptions, else the names of
---the actions the sheets give it.
local function desc(sheets, lhs)
  local ck = require("dbdash.css.keys")
  local names, seen = {}, {}
  for _, s in ipairs(sheets) do
    for _, rule in ipairs(s.rules) do
      local name = ck.name(rule.keys[lhs])
      if name and not seen[name] then
        seen[name] = true
        names[#names + 1] = ck.GLOBAL[name] and ck.GLOBAL[name][2] or name
      end
    end
  end
  table.sort(names)
  return "dbdash: " .. table.concat(names, ", ")
end

---A click's place, when it is on a line of `buf` in a window: the cursor there (that
---window the current one).
---@return boolean
local function to_mouse(buf)
  local mp = vim.fn.getmousepos()
  if mp.winid == 0 or mp.line == 0 or vim.api.nvim_win_get_buf(mp.winid) ~= buf then
    return false
  end
  vim.api.nvim_set_current_win(mp.winid)
  vim.api.nvim_win_set_cursor(mp.winid, { mp.line, math.max(0, mp.column - 1) })
  return true
end

---(Re)map the keys of a dashboard's key sheets in its buffer (ARCHITECTURE.md#events): every
---key the sheets have, once; a key is an event at the cursor (events.key). Where the sheets
---give it no action, it is Vim's own key.
---@param buf integer
---@param d table the dashboard (its document's key sheets)
function M.apply_keys(buf, d)
  for _, lhs in ipairs(vim.b[buf].dbdash_keys or {}) do
    -- (pcall: a mapping the user already removed)
    pcall(vim.keymap.del, "n", lhs, { buffer = buf })
  end
  local sheets = d.doc and d.doc.key_sheets or {}
  local mapped = {}
  -- an element's accesskey focuses it, a button's presses it too (HTML's: it activates the
  -- element), before the sheets' keys
  local access = require("dbdash.events").accesskeys(d)
  for lhs, node in pairs(access) do
    vim.keymap.set("n", lhs, function()
      local events = require("dbdash.events")
      if events.move_to(d, node) and node.tag == "button" then
        events.fire(d, node, "press", { lhs = lhs, count = vim.v.count })
      end
    end, {
      buffer = buf,
      nowait = true,
      silent = true,
      desc = "dbdash: focus " .. node:describe(),
    })
    mapped[#mapped + 1] = lhs
  end
  local lhss = vim.tbl_filter(function(lhs)
    return not access[lhs]
  end, require("dbdash.css.keys").lhs_list(sheets))
  -- a click's quick repeats (<2-LeftMouse> ...) are that click again, unless the sheets
  -- have them
  local typed, have = {}, {}
  for _, lhs in ipairs(lhss) do
    have[lhs] = true
  end
  for _, lhs in ipairs(lhss) do
    typed[#typed + 1] = { lhs, lhs }
    local button = lhs:match("^<(%a+Mouse)>$")
    for n = 2, button and 4 or 1 do
      local again = ("<%d-%s>"):format(n, button)
      if not have[again] then
        typed[#typed + 1] = { again, lhs }
      end
    end
  end
  for _, t in ipairs(typed) do
    local key, lhs = t[1], t[2]
    local mouse = lhs:find("Mouse>$") ~= nil
    vim.keymap.set("n", key, function()
      local count, register = vim.v.count, vim.v.register
      -- a click: an event where it is (the cursor there first), Vim's own elsewhere
      if mouse and not to_mouse(buf) then
        return vim.api.nvim_feedkeys(vim.keycode(key), "n", false)
      end
      for _, x in ipairs(require("dbdash.dashboard").list()) do
        if x.buf == buf and x.doc then
          if
            require("dbdash.events").key(x, lhs, { count = count, register = register }) ~= nil
          then
            return
          end
          break
        end
      end
      local keys = (count > 0 and tostring(count) or "") .. vim.keycode(key)
      vim.api.nvim_feedkeys(keys, "n", false)
    end, { buffer = buf, nowait = true, silent = true, desc = desc(sheets, lhs) })
    mapped[#mapped + 1] = key
  end
  vim.b[buf].dbdash_keys = mapped
end

---Create (or adopt) the buffer for a dashboard.
---@param path string
---@param buf integer? buffer to adopt (session restore, :edit dbdash://...)
---@return integer buf
function M.create(path, buf)
  local name = M.name(path)
  buf = buf or find(name)
  if not buf or not vim.api.nvim_buf_is_valid(buf) then
    buf = vim.api.nvim_create_buf(true, true)
    vim.api.nvim_buf_set_name(buf, name)
  end
  local bo = vim.bo[buf]
  -- A normal buffer, not nofile/acwrite: :mksession treats those as having no file name
  -- and skips their windows unless 'sessionoptions' has "blank" (often removed). Reads and
  -- writes of dbdash://* go to BufReadCmd / a no-op BufWriteCmd (plugin/dbdash.lua).
  bo.buftype = ""
  bo.bufhidden = "hide"
  bo.swapfile = false
  bo.buflisted = true
  bo.modifiable = false
  bo.modified = false
  bo.filetype = "dbdash"
  vim.b[buf].dbdash_path = path
  return buf
end

-- What each buffer shows (for the diff): row -> signature (text + highlights).
local shown = {}

---Counters of written rows (tests): stats[buf] = { rows = n, draws = n }.
M.stats = {}

local function add_marks(buf, list)
  for _, h in ipairs(list or {}) do
    -- (pcall: a highlight past the end of its line (a cut cell) is skipped)
    pcall(vim.api.nvim_buf_set_extmark, buf, M.ns, h.row, h.col_s, {
      end_col = h.col_e,
      hl_group = h.group,
      priority = h.priority or 100, -- backgrounds (style.background) lie below
    })
  end
end

---Replace buffer content and highlights, writing only the rows that changed (the
---compositor's diff: unchanged lines keep their text and extmarks).
---@param buf integer
---@param lines string[]
---@param hl { row: integer, col_s: integer, col_e: integer, group: string, priority: integer? }[]
function M.draw(buf, lines, hl)
  if not vim.api.nvim_buf_is_valid(buf) then
    return
  end
  local by_row = {}
  for _, h in ipairs(hl) do
    by_row[h.row] = by_row[h.row] or {}
    table.insert(by_row[h.row], h)
  end
  local sig = {}
  for r = 0, #lines - 1 do
    local parts = { lines[r + 1] }
    for _, h in ipairs(by_row[r] or {}) do
      parts[#parts + 1] = ("%d:%d:%s:%s"):format(h.col_s, h.col_e, h.group, tostring(h.priority))
    end
    sig[r] = table.concat(parts, "\0")
  end
  local prev = shown[buf]
  local st = M.stats[buf] or { rows = 0, draws = 0 }
  M.stats[buf] = st
  st.draws = st.draws + 1
  vim.bo[buf].modifiable = true
  if not prev or prev.n ~= #lines or vim.api.nvim_buf_line_count(buf) ~= #lines then
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
    vim.api.nvim_buf_clear_namespace(buf, M.ns, 0, -1)
    add_marks(buf, hl)
    st.rows = st.rows + #lines
  else
    local r = 0
    while r < #lines do
      if sig[r] ~= prev.sig[r] then
        local e = r
        while e + 1 < #lines and sig[e + 1] ~= prev.sig[e + 1] do
          e = e + 1
        end
        vim.api.nvim_buf_set_lines(buf, r, e + 1, false, { unpack(lines, r + 1, e + 1) })
        vim.api.nvim_buf_clear_namespace(buf, M.ns, r, e + 1)
        for row = r, e do
          add_marks(buf, by_row[row])
        end
        st.rows = st.rows + (e - r + 1)
        r = e + 1
      else
        r = r + 1
      end
    end
  end
  vim.bo[buf].modifiable = false
  vim.bo[buf].modified = false
  shown[buf] = { n = #lines, sig = sig }
end

---Forget what a buffer shows (its next draw writes everything).
function M.forget(buf)
  shown[buf] = nil
end

---@class dbdash.view.buffer.StatusMark
---@field row integer 0-based buffer line
---@field col integer window column
---@field text string
---@field hl string highlight group

---The status (countdowns, states): marks drawn over the given window columns of their lines.
---@param buf integer
---@param marks dbdash.view.buffer.StatusMark[]
function M.set_status(buf, marks)
  if not vim.api.nvim_buf_is_valid(buf) then
    return
  end
  vim.api.nvim_buf_clear_namespace(buf, M.ns_status, 0, -1)
  local last = vim.api.nvim_buf_line_count(buf) - 1
  for _, m in ipairs(marks) do
    if m.row <= last then
      vim.api.nvim_buf_set_extmark(buf, M.ns_status, m.row, 0, {
        virt_text = { { m.text, m.hl } },
        virt_text_win_col = math.max(0, m.col),
        priority = 200,
      })
    end
  end
end

---Text area size of the windows showing `buf` (smallest), or the editor size.
---@return integer width, integer height
function M.size(buf)
  local w, h
  for _, win in ipairs(vim.fn.win_findbuf(buf)) do
    local info = vim.fn.getwininfo(win)[1]
    local ww = info.width - info.textoff
    w = w and math.min(w, ww) or ww
    h = h and math.min(h, info.height) or info.height
  end
  return w or vim.o.columns, h or (vim.o.lines - 2)
end

return M
