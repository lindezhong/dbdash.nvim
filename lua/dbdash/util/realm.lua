-- A realm (ARCHITECTURE.md#realms): a dashboard's search path, its config's `runtimepath:`
-- directories, then Neovim's 'runtimepath'. It has Neovim's two ways to find a thing on
-- it: get_runtime_file (as nvim_get_runtime_file) and require (as require). It knows no
-- driver, chart type or validator: each module finds its own with these two.
--
-- A directory of the config's is read by the realm's own loader, never added to Neovim's
-- 'runtimepath' (nothing in its plugin/, ftplugin/ and the like runs): only its lua/, each
-- file checked against the hash it was trusted with, its modules kept in the realm (not
-- package.loaded). What is not in them is Neovim's: the native require.
local M = {}

---@class dbdash.Realm
---@field dirs string[] the config's directories, in its order
---@field hashes table<string, string>? path -> sha256 of the trusted files (nil: unchecked)
---@field modules table<string, any> modules loaded from its directories
---@field loading table<string, boolean>
local Realm = {}
Realm.__index = Realm

-- the same directories (and the same 'runtimepath') are the same realm
local realms = {} ---@type table<string, dbdash.Realm>

---The realm of `dirs` (absolute directories, each with a lua/), checked against `hashes`
---(path -> sha256; nil: not checked). The same dirs and 'runtimepath' give the same realm;
---a new 'runtimepath' a new one (it finds its things again).
---@param dirs string[]?
---@param hashes table<string, string>?
---@return dbdash.Realm
function M.new(dirs, hashes)
  dirs = dirs or {}
  local key = table.concat(dirs, "\0") .. "\1" .. vim.o.runtimepath
  local r = realms[key]
  if r and (r.hashes == hashes or vim.deep_equal(r.hashes, hashes)) then
    return r
  end
  r = setmetatable({ dirs = dirs, hashes = hashes, modules = {}, loading = {} }, Realm)
  realms[key] = r
  return r
end

---As nvim_get_runtime_file(pattern, all) on the realm's path: the files that match, its
---directories' first, in its order. It runs nothing.
---@param pattern string relative to each directory, e.g. "lua/dbdash/**/validate.lua"
---@param all boolean every match (else the first)
---@return string[]
function Realm:get_runtime_file(pattern, all)
  local out = {}
  for _, dir in ipairs(self.dirs) do
    local found = vim.fn.globpath(dir, pattern, false, true)
    table.sort(found)
    for _, f in ipairs(found) do
      out[#out + 1] = vim.fs.normalize(f)
      if not all then
        return out
      end
    end
  end
  for _, f in ipairs(vim.api.nvim_get_runtime_file(pattern, all)) do
    out[#out + 1] = vim.fs.normalize(f)
    if not all then
      break
    end
  end
  return out
end

---The file of module `mod` in the realm's directories (nil: none of theirs).
local function find(self, mod)
  local rel = mod:gsub("%.", "/")
  for _, dir in ipairs(self.dirs) do
    for _, f in ipairs({ "/lua/" .. rel .. ".lua", "/lua/" .. rel .. "/init.lua" }) do
      local path = vim.fs.normalize(dir .. f)
      if vim.uv.fs_stat(path) then
        return path
      end
    end
  end
end

local function fail(msg, ...)
  require("dbdash.util.error").raise("config", msg:format(...))
end

---As require(mod) on the realm's path: a module of its directories (checked, loaded once
---in the realm, its own `require` the realm's), else the native require.
---@param mod string
---@return any
function Realm:require(mod)
  local have = self.modules[mod]
  if have ~= nil then
    return have
  end
  local path = find(self, mod)
  if not path then
    return require(mod)
  end
  if self.loading[mod] then
    fail("%s: module '%s' requires itself", path, mod)
  end
  local f = assert(io.open(path, "rb"))
  local text = f:read("*a")
  f:close()
  if self.hashes and self.hashes[path] ~= vim.fn.sha256(text) then
    fail("runtimepath: %s changed since it was trusted", vim.fn.fnamemodify(path, ":~:."))
  end
  local env = setmetatable({}, { __index = _G })
  env.require = function(m)
    return self:require(m)
  end
  local chunk, err = load(text, "@" .. path, "t", env)
  if not chunk then
    error(err, 0)
  end
  self.loading[mod] = true
  local ok, res = pcall(chunk, mod, path)
  self.loading[mod] = nil
  if not ok then
    error(res, 0)
  end
  if res == nil then
    res = true
  end
  self.modules[mod] = res
  return res
end

---The realm's require as a function (the `require` of the Lua code it runs).
---@return fun(mod: string): any
function Realm:requirer()
  return function(mod)
    return self:require(mod)
  end
end

M.Realm = Realm

return M
