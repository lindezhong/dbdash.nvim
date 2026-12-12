-- Clicks in a dashboard, in a child Neovim (its mouse input is processed as typed): a
-- click on an element is the <LeftMouse> key there (the key sheets'), elsewhere Vim's.
local eq = MiniTest.expect.equality
local child = MiniTest.new_child_neovim()

local ROOT = vim.fn.getcwd()

local CFG = {
  "database: { url: 'sqlite:///:memory:' }",
  "query:",
  "  sql: |",
  "    WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM n WHERE i < 5)",
  "    SELECT i, CASE WHEN i % 2 = 0 THEN 'even' ELSE 'odd' END AS kind FROM n",
  "    {% if args.kind %}WHERE kind = '{{ args.kind }}'{% endif %}",
  "columns:",
  "  i: { sortable: true }",
  "  kind: { filter: args.kind }",
  "show: { title: Numbers }",
}

local T = MiniTest.new_set({
  hooks = {
    pre_case = function()
      child.restart({ "-u", "tests/minimal_init.lua" })
      child.o.columns, child.o.lines = 100, 30
      local dir = vim.fn.tempname()
      vim.fn.mkdir(dir, "p")
      vim.fn.writefile(CFG, dir .. "/board.yaml")
      child.lua(([[
        vim.opt.runtimepath:prepend(%q)
        vim.cmd("runtime plugin/dbdash.lua")
        require("dbdash.view.dashboard").start(%q, {})
        _G.d = require("dbdash.dashboard").list()[1]
        _G.settled = function()
          local p = _G.d.panels[1]
          vim.wait(5000, function()
            return (p.state.result ~= nil or p.state.error ~= nil) and not p.running
          end, 10)
          require("dbdash.view.dashboard").redraw(_G.d)
        end
        _G.settled()
      ]]):format(ROOT, dir .. "/board.yaml"))
    end,
    post_once = child.stop,
  },
})

---Click on the first region of `tag` (its first character): its screen place from the child.
local function click(tag)
  local pos = child.lua(
    [[
    local tag = ...
    for _, h in ipairs(_G.d.hits) do
      if h.node.tag == tag then
        local win = vim.fn.bufwinid(_G.d.buf)
        local line = vim.api.nvim_buf_get_lines(_G.d.buf, h.row_s, h.row_s + 1, false)[1]
        for k = 0, vim.fn.strchars(line) do
          local c = vim.fn.byteidx(line, k)
          if vim.fn.strdisplaywidth(line:sub(1, c)) >= h.x then
            return vim.fn.screenpos(win, h.row_s + 1, c + 1)
          end
        end
      end
    end
  ]],
    { tag }
  )
  child.api.nvim_input_mouse("left", "press", "", 0, pos.row - 1, pos.col - 1)
  child.api.nvim_input_mouse("left", "release", "", 0, pos.row - 1, pos.col - 1)
  child.lua("_G.settled()")
end

local function sort_of_i()
  return child.lua([[
    for _, h in ipairs(_G.d.hits) do
      if h.node.tag == "header" and h.node.text == "i" then
        return h.node.attrs.sort
      end
    end
  ]])
end

T["a click on ⇅ sorts, then the other way; on ⌕ asks for the filter"] = function()
  click("sort-mark")
  eq(sort_of_i(), "asc")
  click("sort-mark")
  eq(sort_of_i(), "desc")
  child.lua([[vim.ui.input = function(_, cb) cb("odd") end]])
  click("filter-mark")
  child.lua([[vim.wait(5000, function()
    local rs = _G.d.panels[1].state.result
    return rs and #rs.rows == 3 and not _G.d.panels[1].running
  end, 10)]])
  eq(child.lua_get("#_G.d.panels[1].state.result.rows"), 3)
end

T["a click elsewhere is Vim's: the cursor goes there, nothing sorts"] = function()
  click("cell")
  eq(sort_of_i(), vim.NIL)
  local cur = child.api.nvim_win_get_cursor(0)
  eq(cur[1] > 1, true)
end

return T
