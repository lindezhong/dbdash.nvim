-- The View float of a config's trust prompt: every file it would run, `a` allows, `d`
-- denies (recorded in dbdash.trust), `q` closes without deciding.
local trust = require("dbdash.trust")

local M = {}

local KIND = { config = "config", lua = "Lua", template = "template with Lua" }

---What a file is, for its line in the list and its separator: its kind, the runtimepath
---directory it is of, new or changed since the last decision.
local function what(f)
  local w = { KIND[f.kind] }
  if f.dir then
    w[#w + 1] = "runtimepath " .. vim.fn.fnamemodify(f.dir, ":~:.")
  end
  if f.status then
    w[#w + 1] = f.status
  end
  return table.concat(w, ", ")
end

---The lines of the View float: with more than one file, the list of them first (each with
---what it is: new, changed); then the config (the float's title names it), then every
---other file after a separator line naming it. Also the separators' row numbers (0-based)
---for highlighting, and where each file starts (0-based, by its index in `files`: its
---separator, the config's first line) for the keys that go to a file.
---@return string[] lines, integer[] seps, integer[] starts
function M.lines(files, width)
  local lines, seps, starts = {}, {}, {}
  if #files > 1 then
    for _, f in ipairs(files) do
      lines[#lines + 1] = ("-- %s (%s)"):format(vim.fn.fnamemodify(f.path, ":~:."), what(f))
    end
  end
  for i, f in ipairs(files) do
    if #lines > 0 then
      lines[#lines + 1] = ""
    end
    starts[i] = #lines
    if f.kind ~= "config" then
      -- The file name centered in a line of ━ as wide as the float.
      local label = (" %s (%s) "):format(vim.fn.fnamemodify(f.path, ":~:."), what(f))
      local fill = math.max(width - vim.fn.strdisplaywidth(label), 8)
      local left = math.floor(fill / 2)
      seps[#seps + 1] = #lines
      lines[#lines + 1] = ("━"):rep(left) .. label .. ("━"):rep(fill - left)
    end
    for _, l in ipairs(vim.split(f.text:gsub("\n$", ""), "\n", { plain = true })) do
      lines[#lines + 1] = l
    end
  end
  return lines, seps, starts
end

---Put the cursor on row `row` (0-based) of the float, that line at the top.
local function go(win, row)
  vim.api.nvim_win_set_cursor(win, { row + 1, 0 })
  vim.api.nvim_win_call(win, function()
    vim.cmd("normal! zt")
  end)
end

---Show every file in a floating window where the user decides: `a` allows, `d` denies
---(both recorded), `q` / <Esc> close without deciding. To read them: <CR> on a line of the
---list goes to that file, ]f / [f to the next / previous file, gO back to the list.
---`on_decided(answer)` gets "allow", "deny" or "cancel" once the window is closed.
function M.view(config_path, files, on_decided)
  local width = math.min(
    require("dbdash.util.size").resolve(
      require("dbdash.options").current.popup.max_width,
      vim.o.columns
    ),
    vim.o.columns - 4
  )
  local lines, seps, starts = M.lines(files, width - 2)
  local list = #files > 1 -- the list of the files heads the float
  local win, buf = require("dbdash.view.popup").open(lines, {
    title = ("%s: Lua code - a allow, d deny, q close%s"):format(
      vim.fn.fnamemodify(config_path, ":t"),
      list and ", <CR> ]f [f gO files" or ""
    ),
    filetype = "lua",
  })
  local ns = vim.api.nvim_create_namespace("dbdash_trust")
  for _, row in ipairs(seps) do
    vim.api.nvim_buf_set_extmark(buf, ns, row, 0, { line_hl_group = "DbDashTrustFile" })
  end
  local decision = "cancel"
  local function decide(answer)
    decision = answer
    trust.record(config_path, answer, files)
    if vim.api.nvim_win_is_valid(win) then
      vim.api.nvim_win_close(win, true)
    end
  end
  for lhs, answer in pairs({ a = "allow", d = "deny" }) do
    vim.keymap.set("n", lhs, function()
      decide(answer)
    end, { buffer = buf, nowait = true, desc = "dbdash: " .. answer .. " this config" })
  end
  if list then
    local function row()
      return vim.api.nvim_win_get_cursor(win)[1] - 1
    end
    local keys = {
      -- on the list: the file of that line
      ["<CR>"] = function()
        local r = row()
        if r < #files then
          go(win, starts[r + 1])
        end
      end,
      ["]f"] = function()
        local r = row()
        for _, s in ipairs(starts) do
          if s > r then
            return go(win, s)
          end
        end
      end,
      ["[f"] = function()
        local r = row()
        for i = #starts, 1, -1 do
          if starts[i] < r then
            return go(win, starts[i])
          end
        end
      end,
      gO = function()
        go(win, 0)
      end,
    }
    local desc = {
      ["<CR>"] = "go to the file of this line",
      ["]f"] = "next file",
      ["[f"] = "previous file",
      gO = "the list of the files",
    }
    for lhs, fn in pairs(keys) do
      vim.keymap.set("n", lhs, fn, { buffer = buf, nowait = true, desc = "dbdash: " .. desc[lhs] })
    end
  end
  vim.api.nvim_create_autocmd("BufWipeout", {
    buffer = buf,
    once = true,
    callback = function()
      vim.schedule(function()
        on_decided(decision)
      end)
    end,
  })
  return win, buf
end

return M
