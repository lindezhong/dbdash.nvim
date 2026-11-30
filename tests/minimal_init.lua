-- Minimal init for headless test runs: only this plugin and mini.test on the runtimepath,
-- and Neovim's own treesitter parsers (on Windows in <prefix>/lib/nvim/parser, outside
-- $VIMRUNTIME; a user's own parsers are left out, so the runs are the same everywhere).
local root = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h")
local rtp = { root, root .. "/deps/mini.nvim", vim.env.VIMRUNTIME }
local prefix = vim.fs.normalize(vim.fn.fnamemodify(vim.v.progpath, ":p:h:h"))
for _, dir in ipairs(vim.opt.runtimepath:get()) do
  local d = vim.fs.normalize(dir)
  if d:sub(1, #prefix) == prefix and d ~= vim.fs.normalize(vim.env.VIMRUNTIME) then
    if vim.fn.isdirectory(dir .. "/parser") == 1 then
      rtp[#rtp + 1] = dir
    end
  end
end
vim.opt.runtimepath = rtp
package.path = root .. "/?.lua;" .. root .. "/?/init.lua;" .. package.path
vim.o.swapfile = false
require("mini.test").setup()
