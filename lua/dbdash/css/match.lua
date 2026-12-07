-- Selector matching (after the `selectors` crate): right to left, the rightmost compound
-- against the node, the others against its ancestors (descendant combinator).
local M = {}

-- A form control's states (HTML's pseudo-classes): from its attributes, set by its content
-- (charts/form/content.lua: validity, touched, required, disabled, readonly, checked).
local STATE = {
  valid = function(n)
    return n.attrs.validity == "valid"
  end,
  invalid = function(n)
    return n.attrs.validity == "invalid"
  end,
  -- invalid once one changed it, or tried to submit it (HTML's :user-invalid)
  ["user-invalid"] = function(n)
    return n.attrs.validity == "invalid" and n.attrs.touched ~= nil
  end,
  required = function(n)
    return n.attrs.required ~= nil
  end,
  optional = function(n)
    return n.attrs.validity ~= nil and n.attrs.required == nil
  end,
  disabled = function(n)
    return n.attrs.disabled ~= nil
  end,
  enabled = function(n)
    return n.attrs.validity ~= nil and n.attrs.disabled == nil
  end,
  checked = function(n)
    return n.attrs.checked ~= nil
  end,
  ["read-only"] = function(n)
    return n.attrs.readonly ~= nil
  end,
}

-- The pseudo-classes known (the parser rejects others).
M.PSEUDO = {
  ["first-child"] = true,
  ["last-child"] = true,
  focus = true,
  ["focus-within"] = true,
  ["nth-child"] = true,
}
for name in pairs(STATE) do
  M.PSEUDO[name] = true
end

---Does a compound selector match the node?
---@param c dbdash.css.Compound
---@param n dbdash.dom.Node
function M.compound(c, n)
  if c.tag and c.tag ~= n.tag then
    return false
  end
  if c.id and c.id ~= n.id then
    return false
  end
  for _, cls in ipairs(c.classes) do
    if not n:has_class(cls) then
      return false
    end
  end
  for _, a in ipairs(c.attrs) do
    local v = n.attrs[a.name]
    if v == nil or (a.value ~= nil and tostring(v) ~= a.value) then
      return false
    end
  end
  for _, p in ipairs(c.pseudos) do
    local index, count = n:position()
    if p.name == "first-child" then
      if index ~= 1 then
        return false
      end
    elseif p.name == "last-child" then
      if index ~= count then
        return false
      end
    elseif p.name == "focus" then
      if not (n.document and n.document.focus == n) then
        return false
      end
    elseif p.name == "focus-within" then
      local f = n.document and n.document.focus
      while f and f ~= n do
        f = f.parent
      end
      if not f then
        return false
      end
    elseif STATE[p.name] then
      if not STATE[p.name](n) then
        return false
      end
    elseif p.name == "nth-child" then
      if p.arg == "odd" then
        if index % 2 ~= 1 then
          return false
        end
      elseif p.arg == "even" then
        if index % 2 ~= 0 then
          return false
        end
      elseif index ~= p.arg then
        return false
      end
    end
  end
  return true
end

---Does a selector match the node?
---@param sel dbdash.css.Selector
---@param n dbdash.dom.Node
function M.selector(sel, n)
  local parts = sel.parts
  if not M.compound(parts[#parts], n) then
    return false
  end
  local k, a = #parts - 1, n.parent
  while k >= 1 do
    while a and not M.compound(parts[k], a) do
      a = a.parent
    end
    if not a then
      return false
    end
    k, a = k - 1, a.parent
  end
  return true
end

return M
