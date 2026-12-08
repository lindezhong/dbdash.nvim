-- dbdash.nvim entry point: commands, global mappings and autocmds. Modules load lazily.
if vim.g.loaded_dbdash then
  return
end
vim.g.loaded_dbdash = true

if vim.fn.has("nvim-0.12") == 0 then
  vim.notify("dbdash.nvim requires Neovim 0.12 or newer", vim.log.levels.ERROR)
  return
end

local function cmds()
  return require("dbdash.commands")
end

local command = vim.api.nvim_create_user_command

command("DbDashStart", function(o)
  cmds().start(o.fargs, o.bang)
end, {
  nargs = "+",
  bang = true,
  complete = function(a, l)
    return cmds().complete_start(a, l)
  end,
  desc = "Start a dashboard: DbDashStart[!] <config> [name=value ...]",
})
command("DbDashRestart", function()
  cmds().restart()
end, { desc = "Refresh the current dashboard now" })
command("DbDashStop", function(o)
  cmds().stop(o.args)
end, {
  nargs = "?",
  complete = function(a)
    return cmds().complete_running(a)
  end,
  desc = "Stop a dashboard",
})
command("DbDashList", function()
  cmds().list()
end, { desc = "List running dashboards" })
command("DbDashStatus", function()
  cmds().status()
end, { desc = "Show the current dashboard's status" })
command("DbDash", function()
  cmds().browse()
end, { desc = "Open the dbdash sidebar" })
command("DbDashClose", function()
  cmds().close()
end, { desc = "Close the dbdash sidebar" })
command("DbDashShowVariables", function()
  cmds().show_variables()
end, { desc = "Show dashboard arguments" })
command("DbDashModifyVariable", function()
  cmds().modify_variable()
end, { desc = "Modify a dashboard argument" })
command("DbDashUpdateVariable", function(o)
  local name = table.remove(o.fargs, 1)
  cmds().update_variable(name, #o.fargs > 0 and table.concat(o.fargs, " ") or nil)
end, {
  nargs = "+",
  complete = function(a, l)
    return cmds().complete_update(a, l)
  end,
  desc = "Set a dashboard argument: DbDashUpdateVariable <name> <value>",
})
command("DbDashResetVariables", function()
  cmds().reset_variables()
end, { desc = "Reset dashboard arguments to their defaults" })
command("DbDashShowSQL", function()
  cmds().show_sql()
end, { desc = "Show the rendered query" })
command("DbDashInspect", function(o)
  cmds().inspect(o.fargs)
end, {
  nargs = "?",
  complete = function(a)
    return cmds().complete_inspect(a)
  end,
  desc = "Inspect the element under the cursor: matched rules, computed style, box",
})
command("DbDashDescribe", function()
  cmds().describe()
end, { desc = "Show the description of the dashboard or the panel under the cursor" })
command("DbDashExport", function(o)
  cmds().export(o.fargs, o.bang, vim.v.register) -- "x:DbDashExport picks register x
end, {
  nargs = "*",
  bang = true,
  complete = function(a, l)
    return cmds().complete_export(a, l)
  end,
  desc = "Export the result: DbDashExport[!] [csv|tsv|json|markdown] [file]",
})
command("DbDashStyle", function(o)
  cmds().style(o.fargs)
end, {
  nargs = "*",
  complete = function(a, l)
    return cmds().complete_style(a, l)
  end,
  desc = "Runtime style: DbDashStyle <type> [<style>] | canvas <name> | set <selector> <property> <value> | reset",
})
command("DbDashTrust", function(o)
  cmds().trust(o.fargs)
end, {
  nargs = "*",
  complete = function(a, l)
    if #vim.split(l, "%s+", { trimempty = true }) <= (a == "" and 1 or 2) then
      return vim.tbl_filter(function(x)
        return vim.startswith(x, a)
      end, { "allow", "deny", "remove" })
    end
    return vim.fn.getcompletion(a, "file")
  end,
  desc = "Trust a config with Lua code: DbDashTrust [allow|deny|remove] [config]",
})
for _, name in ipairs({ "DbDashMksession", "Mksession" }) do
  command(
    name,
    function(o)
      cmds().mksession(o.bang, o.args)
    end,
    { nargs = "?", bang = true, complete = "file", desc = "Write a session (dashboards included)" }
  )
end
vim.cmd(
  [[cnoreabbrev <expr> mksession (getcmdtype() ==# ':' && getcmdline() ==# 'mksession') ? 'DbDashMksession' : 'mksession']]
)

local group = vim.api.nvim_create_augroup("dbdash", { clear = true })

vim.api.nvim_create_autocmd("BufReadCmd", {
  group = group,
  pattern = "dbdash://*",
  callback = function(ev)
    require("dbdash.view.dashboard").on_read(ev.buf, ev.match)
  end,
})
vim.api.nvim_create_autocmd("BufWriteCmd", {
  group = group,
  pattern = "dbdash://*",
  callback = function(ev)
    vim.bo[ev.buf].modified = false -- dashboards have nothing to write
  end,
})
vim.api.nvim_create_autocmd("SessionLoadPost", {
  group = group,
  callback = function()
    require("dbdash.view.dashboard").adopt_session_buffers()
  end,
})
vim.api.nvim_create_autocmd("VimLeavePre", {
  group = group,
  callback = function()
    if package.loaded["dbdash.dashboard"] then
      require("dbdash.view.dashboard").on_exit()
    end
  end,
})
-- Dashboards not shown in the current tab page pause (dashboard.pause_hidden).
vim.api.nvim_create_autocmd({ "BufWinEnter", "BufWinLeave", "WinClosed", "TabEnter" }, {
  group = group,
  callback = function()
    if package.loaded["dbdash.dashboard"] then
      vim.schedule(function()
        require("dbdash.view.dashboard").update_visibility()
      end)
    end
  end,
})
-- Closing the last window of a dashboard stops it (hiding it only pauses it).
vim.api.nvim_create_autocmd("WinClosed", {
  group = group,
  callback = function(ev)
    local win = tonumber(ev.match)
    if win and package.loaded["dbdash.dashboard"] then
      require("dbdash.view.dashboard").on_win_closed(win)
    end
  end,
})
vim.api.nvim_create_autocmd({ "WinResized", "VimResized" }, {
  group = group,
  callback = function()
    if package.loaded["dbdash.dashboard"] then
      require("dbdash.view.dashboard").on_resize()
    end
  end,
})
-- The element at the cursor is focused (:focus, :focus-within).
vim.api.nvim_create_autocmd("CursorMoved", {
  group = group,
  pattern = "dbdash://*",
  callback = function(ev)
    if package.loaded["dbdash.dashboard"] then
      require("dbdash.view.dashboard").on_cursor(ev.buf)
    end
  end,
})
vim.api.nvim_create_autocmd("ColorScheme", {
  group = group,
  callback = function()
    require("dbdash.css.hl").setup()
  end,
})
-- (the staged edits' colors follow 'background' without a colorscheme too)
vim.api.nvim_create_autocmd("OptionSet", {
  group = group,
  pattern = "background",
  callback = function()
    require("dbdash.css.hl").setup()
  end,
})

require("dbdash.css.hl").setup()
require("dbdash").set_mappings()
