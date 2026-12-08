-- The View dialog of a config's trust prompt: every file it would run, `a` allows, `d`
-- denies (recorded in dbdash.trust), `q` closes without deciding.
local trust = require("dbdash.trust")

local M = {}

local KIND =
  { config = "config", include = "included", lua = "Lua", template = "template with Lua" }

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

---Show every file in a dialog where the user decides: `a` allows, `d` denies (both
---recorded), `q` / <Esc> close without deciding. To read them: <CR> on a line of the list
---goes to that file, ]f / [f to the next / previous file, gO back to the list (its key
---sheet and actions). `on_decided(answer)` gets "allow", "deny" or "cancel" once it is
---closed.
---@return dbdash.Dialog
function M.view(config_path, files, on_decided)
  local dialog = require("dbdash.view.dialog")
  local width = math.min(
    require("dbdash.util.size").resolve(
      require("dbdash.options").current.dialog.max_width,
      vim.o.columns
    ),
    vim.o.columns - 4
  )
  local lines, seps, starts = M.lines(files, width - 2)
  local list = #files > 1 -- the list of the files heads the float
  local decision = "cancel"
  local dlg
  local function row()
    return vim.api.nvim_win_get_cursor(dlg.win)[1] - 1
  end
  local function decide(answer)
    return function()
      decision = answer
      trust.record(config_path, answer, files)
      dialog.close(dlg)
    end
  end
  local actions = {
    allow = decide("allow"),
    deny = decide("deny"),
    -- on the list: the file of that line
    goto_file = function()
      local r = row()
      if r < #files then
        go(dlg.win, starts[r + 1])
      end
    end,
    next_file = function()
      local r = row()
      for _, st in ipairs(starts) do
        if st > r then
          return go(dlg.win, st)
        end
      end
    end,
    prev_file = function()
      local r = row()
      for i = #starts, 1, -1 do
        if starts[i] < r then
          return go(dlg.win, starts[i])
        end
      end
    end,
    files = function()
      go(dlg.win, 0)
    end,
  }
  local keys = { a = "allow", d = "deny" }
  if list then
    keys["<CR>"], keys["]f"], keys["[f"], keys.gO = "goto_file", "next_file", "prev_file", "files"
  end
  local hl = {}
  for _, r in ipairs(seps) do
    hl[#hl + 1] = { row = r, line = true, group = "DbDashTrustFile" }
  end
  dlg = dialog.open({
    lines = lines,
    hl = hl,
    title = ("%s: Lua code - a allow, d deny, q close%s"):format(
      vim.fn.fnamemodify(config_path, ":t"),
      list and ", <CR> ]f [f gO files" or ""
    ),
    filetype = "lua",
    keys = { dialog = keys },
    actions = actions,
    on_close = function()
      vim.schedule(function()
        on_decided(decision)
      end)
    end,
  })
  return dlg
end

return M
