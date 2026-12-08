-- Sticky headers (ARCHITECTURE.md#events; CSS position: sticky): a region whose header
-- scrolled above the window's top while the cursor is in it shows its header in the
-- window's winbar, at the region's column (a table's header line: charts/table/box.lua).
-- The innermost such region under the cursor wins; elsewhere the winbar is what it was.
local W = require("dbdash.util.width")

local M = {}

---The sticky region under the cursor whose header is out of view, or nil.
local function region(d, win)
  local cur = vim.api.nvim_win_get_cursor(win)
  local row = cur[1] - 1
  local line = vim.api.nvim_buf_get_lines(d.buf, row, row + 1, false)[1] or ""
  local dcol = W.width(line:sub(1, cur[2]))
  local top = vim.fn.line("w0", win) - 1
  local best, area
  for _, h in ipairs(d.hits or {}) do
    if h.sticky and row >= h.row_s and row <= h.row_e and top >= h.row_s then
      local x = h.x or 0
      if dcol >= x and dcol < x + (h.width or math.huge) then
        local a = (h.row_e - h.row_s + 1) * (h.width or 0)
        if not area or a < area then
          best, area = h, a
        end
      end
    end
  end
  return best
end

---A header line as a winbar: its highlights as %#Group#, `%` escaped, `pad` cells before.
function M.winbar(sticky, pad)
  local line, parts, pos = sticky.line, { (" "):rep(math.max(0, pad)) }, 0
  local spans = vim.deepcopy(sticky.spans or {})
  table.sort(spans, function(a, b)
    return a[1] < b[1]
  end)
  local function put(s, group)
    s = s:gsub("%%", "%%%%")
    parts[#parts + 1] = group and ("%#" .. group .. "#" .. s .. "%*") or s
  end
  for _, sp in ipairs(spans) do
    if sp[1] >= pos then
      put(line:sub(pos + 1, sp[1]))
      put(line:sub(sp[1] + 1, sp[2]), sp[3])
      pos = sp[2]
    end
  end
  put(line:sub(pos + 1))
  return table.concat(parts)
end

---Show the sticky header the cursor is under in the dashboard's window (or what the
---winbar was).
function M.update(d)
  if not (d.buf and vim.api.nvim_buf_is_valid(d.buf)) then
    return
  end
  local win = vim.api.nvim_get_current_buf() == d.buf and vim.api.nvim_get_current_win()
    or vim.fn.bufwinid(d.buf)
  if win == -1 or not vim.api.nvim_win_is_valid(win) then
    return
  end
  local h = region(d, win)
  local bar
  if h then
    local info = vim.fn.getwininfo(win)[1]
    local leftcol = vim.api.nvim_win_call(win, vim.fn.winsaveview).leftcol
    bar = M.winbar(h.sticky, info.textoff + (h.x or 0) - leftcol)
  end
  local shown = vim.w[win].dbdash_sticky
  if bar == shown then
    return
  end
  if bar and shown == nil then -- the winbar it had, back when none sticks
    vim.w[win].dbdash_winbar = vim.wo[win].winbar
  end
  vim.wo[win].winbar = bar or vim.w[win].dbdash_winbar or ""
  vim.w[win].dbdash_sticky = bar
end

---Follow the cursor and the scrolling in the dashboard's buffer (once per buffer: a
---restarted dashboard keeps it).
function M.attach(d)
  local group = vim.api.nvim_create_augroup("dbdash_sticky_" .. d.buf, { clear = true })
  vim.api.nvim_create_autocmd({ "CursorMoved", "BufWinEnter" }, {
    group = group,
    buffer = d.buf,
    callback = function()
      M.update(d)
    end,
  })
  -- (WinScrolled is the window's: its buffer is checked)
  vim.api.nvim_create_autocmd("WinScrolled", {
    group = group,
    callback = function()
      if vim.api.nvim_buf_is_valid(d.buf) and vim.fn.bufwinid(d.buf) ~= -1 then
        M.update(d)
      end
    end,
  })
  vim.api.nvim_create_autocmd({ "BufDelete", "BufWipeout" }, {
    group = group,
    buffer = d.buf,
    once = true,
    callback = function()
      pcall(vim.api.nvim_del_augroup_by_id, group)
    end,
  })
end

return M
