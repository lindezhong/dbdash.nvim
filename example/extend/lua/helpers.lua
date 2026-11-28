-- A Lua module of this config's runtimepath (example/extend/extend.yaml): any of its Lua
-- code requires it as require("helpers"), as a module of Neovim's runtimepath; another
-- config does not see it (its own helpers would be another module).
local M = {}

---How many rows of `step` fit under `max` (the panel's description says it).
function M.fit(step, max)
  return math.floor(max / step)
end

return M
