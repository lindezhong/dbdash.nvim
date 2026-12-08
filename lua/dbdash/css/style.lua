-- Style resolution (after Stylo's RecalcStyle traversal): from the document's dirty root
-- (or the whole document when a sheet, the viewport or the theme changed) compute every
-- node's style:
--   1. collect the rules whose selectors match, from every sheet that applies (an inline
--      sheet only inside its scope);
--   2. cascade them: origin (ua < user < author < inline < runtime), then specificity,
--      then order;
--   3. compute: declared value, else the parent's (inherited properties), else initial;
--   4. diff against the previous computed style: the damage is the strongest damage of
--      the properties that changed (css/properties.lua), or rebuild for a new node.
-- The result is stored in node.style_data = { computed, damage, rules }.
local match = require("dbdash.css.match")
local properties = require("dbdash.css.properties")

local M = {}

M.ORIGINS = { ua = 1, user = 2, author = 3, inline = 4, runtime = 5 }

local D = properties.DAMAGE

---Rules of a sheet by the tag of their rightmost compound ("*" for any).
local function index(sheet)
  if sheet.index then
    return sheet.index
  end
  local idx = {}
  for _, r in ipairs(sheet.rules) do
    local parts = r.selector.parts
    local tag = parts[#parts].tag or "*"
    idx[tag] = idx[tag] or {}
    table.insert(idx[tag], r)
  end
  sheet.index = idx
  return idx
end

local function in_scope(n, scope)
  while n do
    if n == scope then
      return true
    end
    n = n.parent
  end
  return false
end

---Matching rules for a node, cascaded (weakest first).
---@return { rule: dbdash.css.Rule, origin: string, sheet: integer }[]
function M.matching(doc, n)
  local out = {}
  for si, sheet in ipairs(doc.sheets) do
    if not sheet.scope or in_scope(n, sheet.scope) then
      local idx = index(sheet)
      for _, list in ipairs({ idx[n.tag] or {}, idx["*"] or {} }) do
        for _, r in ipairs(list) do
          if match.selector(r.selector, n) then
            out[#out + 1] = { rule = r, origin = sheet.origin, sheet = si }
          end
        end
      end
    end
  end
  table.sort(out, function(a, b)
    local oa, ob = M.ORIGINS[a.origin], M.ORIGINS[b.origin]
    if oa ~= ob then
      return oa < ob
    end
    local sa, sb = a.rule.selector.specificity, b.rule.selector.specificity
    for k = 1, 3 do
      if sa[k] ~= sb[k] then
        return sa[k] < sb[k]
      end
    end
    if a.sheet ~= b.sheet then
      return a.sheet < b.sheet
    end
    return a.rule.order < b.rule.order
  end)
  return out
end

---The value of `ref` (a var()) among the custom properties `custom` (their values as
---declared: var() too, resolved here; `seen` stops a cycle), else its fallback.
local function resolve(ref, custom, seen)
  local v = custom[ref.var]
  if properties.is_var(v) then
    if seen[ref.var] then
      v = nil
    else
      seen[ref.var] = true
      v = resolve(v, custom, seen)
    end
  end
  if v == nil then
    return ref.fallback
  end
  return v
end

---Parse `v` as property `name`'s (`def`: its definition); nil when it does not.
local function parse(name, def, v, props)
  if props[name] then
    return (properties.value(name, v, props))
  end
  return (def.parse(v))
end

---The value of property `name` (`def`: its definition, nil for an unregistered custom
---property) from `v` as declared (a base property's parsed already, a registered one's
---as written); what does not parse is unset (CSS: the parent's value for an inherited
---property, else the initial one).
local function value(name, def, v, custom, parent, props)
  if def and properties.KEYWORDS[v] then -- inherit: the parent's; initial
    if v == "inherit" and parent and parent[name] ~= nil then
      return parent[name]
    end
    return def.initial
  end
  if properties.is_var(v) then
    v = resolve(v, custom, {})
    if v ~= nil and def then
      v = parse(name, def, v, props)
    end
  elseif def and props[name] then
    v = parse(name, def, v, props)
  end
  if v == nil and def then
    if def.inherited and parent then
      return parent[name]
    end
    return def.initial
  end
  return v
end

---The computed style of a node from its matching rules and its parent's computed style:
---custom properties first (declared, else the parent's when they inherit: unregistered
---ones do, else initial), then every property, var() resolved with them.
---@return table<string, any> computed, table matched
function M.compute(doc, n, parent)
  local props = doc.properties or {} -- its realm's chart types' registered properties
  local matched = M.matching(doc, n)
  local declared = {}
  for _, m in ipairs(matched) do
    for name, v in pairs(m.rule.decls) do
      declared[name] = v
    end
  end
  -- the custom properties as declared (or inherited), for var()
  local custom = {}
  if parent then
    for name, v in pairs(parent) do
      if properties.is_custom(name) then
        local def = props[name]
        if not def or def.inherited then
          custom[name] = v
        end
      end
    end
  end
  for name, v in pairs(declared) do
    if properties.is_custom(name) then
      custom[name] = v
    end
  end
  local computed = {}
  for name, def in pairs(props) do
    local v = declared[name]
    if v == nil then
      if def.inherited and parent and parent[name] ~= nil then
        computed[name] = parent[name]
      else
        computed[name] = def.initial
      end
    else
      computed[name] = value(name, def, v, custom, parent, props)
    end
  end
  for name, v in pairs(custom) do
    if not props[name] then
      if declared[name] ~= nil then
        v = value(name, nil, v, custom, parent, props)
      end
      computed[name] = v
    end
  end
  for name, p in pairs(properties.list) do
    local v = declared[name]
    if v == nil then
      if p.inherited and parent then
        v = parent[name]
      else
        v = p.initial
      end
    else
      v = value(name, p, v, custom, parent, props)
    end
    computed[name] = v
  end
  return computed, matched
end

---Damage between two computed styles (`props`: the document's registered properties).
function M.damage(old, new, props)
  if not old then
    return D.rebuild
  end
  if old == new then
    return D.none -- the same shared style
  end
  local worst = D.none
  for name in pairs(properties.list) do
    if not vim.deep_equal(old[name], new[name]) then
      worst = math.max(worst, properties.damage(name, props))
    end
  end
  -- custom properties: those of either
  for _, t in ipairs({ old, new }) do
    for name in pairs(t) do
      if properties.is_custom(name) and not vim.deep_equal(old[name], new[name]) then
        worst = math.max(worst, properties.damage(name, props))
      end
    end
  end
  return worst
end

-- Style sharing (Stylo's StyleSharingCache): nodes that are alike for every selector in
-- the sheets get the same computed table. Alike means: the same parent computed table (so
-- the same ancestors, as far as selectors can tell), tag, id, classes and attributes, the
-- same scoped sheets, and the same result for each structural pseudo-class the sheets use
-- (:nth-child(even) and the like). Rows and cells of a table mostly share a handful.

---The structural pseudo-classes used anywhere in the document's sheets, and the names of
---the attributes their selectors test (Stylo's attribute dependencies: only those can
---make two otherwise alike elements style differently).
local function used_pseudos(doc)
  local key = doc.sheets
  if doc.pseudo_cache and doc.pseudo_cache.key == key and doc.pseudo_cache.n == #key then
    local pc = doc.pseudo_cache
    return pc.list, pc.attrs, pc.classes, pc.ids
  end
  local seen, list, attrs, classes, ids = {}, {}, {}, {}, {}
  for _, sheet in ipairs(doc.sheets) do
    for _, r in ipairs(sheet.rules) do
      for _, c in ipairs(r.selector.parts) do
        for _, a in ipairs(c.attrs) do
          attrs[a.name] = true
        end
        for _, cl in ipairs(c.classes) do
          classes[cl] = true
        end
        if c.id then
          ids[c.id] = true
        end
        for _, p in ipairs(c.pseudos) do
          local id = p.name .. "(" .. tostring(p.arg) .. ")"
          if not seen[id] then
            seen[id] = true
            list[#list + 1] = { tag = nil, id = nil, classes = {}, attrs = {}, pseudos = { p } }
          end
        end
      end
    end
  end
  doc.pseudo_cache =
    { key = key, n = #key, list = list, attrs = attrs, classes = classes, ids = ids }
  return list, attrs, classes, ids
end

---Does some selector of the document's sheets use the pseudo-class `name`?
---@param doc dbdash.dom.Document
---@param name string
function M.uses(doc, name)
  for _, c in ipairs((used_pseudos(doc))) do
    if c.pseudos[1].name == name then
      return true
    end
  end
  return false
end

local function sharing_key(n, parent_computed, pseudos, scoped, used_attrs, used_classes, used_ids)
  -- only ids, classes and attributes some selector tests can tell elements apart
  local key = tostring(parent_computed) .. "\0" .. n.tag
  if n.id and used_ids[n.id] then
    key = key .. "\0#" .. n.id
  end
  for _, cl in ipairs(n.classes) do
    if used_classes[cl] then
      key = key .. "\0." .. cl
    end
  end
  local k1, v1 = next(n.attrs)
  if k1 ~= nil then
    if next(n.attrs, k1) == nil then
      if used_attrs[k1] then
        key = key .. "\0[" .. k1 .. "=" .. tostring(v1)
      end
    else
      local names = {}
      for k in pairs(n.attrs) do
        if used_attrs[k] then
          names[#names + 1] = k
        end
      end
      table.sort(names)
      for _, k in ipairs(names) do
        key = key .. "\0[" .. k .. "=" .. tostring(n.attrs[k])
      end
    end
  end
  if #pseudos > 0 then
    local sig = {}
    for i, c in ipairs(pseudos) do
      sig[i] = match.compound(c, n) and "1" or "0"
    end
    key = key .. "\0:" .. table.concat(sig)
  end
  for _, s in ipairs(scoped) do
    if in_scope(n, s.scope) then
      key = key .. "\0s" .. s.index
    end
  end
  return key
end

local function depth(n)
  local d = 0
  while n.parent do
    d, n = d + 1, n.parent
  end
  return d
end

local function restyle_subtree(doc, n, parent_computed, stats)
  local old = n.style_data and n.style_data.computed
  local share = stats.share
  if not share then
    local scoped = {}
    for si, sheet in ipairs(doc.sheets) do
      if sheet.scope then
        scoped[#scoped + 1] = { scope = sheet.scope, index = si }
      end
    end
    local pseudos, attrs, classes, ids = used_pseudos(doc)
    share = {
      cache = {},
      pseudos = pseudos,
      attrs = attrs,
      classes = classes,
      ids = ids,
      scoped = scoped,
    }
    stats.share = share
  end
  local key = sharing_key(
    n,
    parent_computed,
    share.pseudos,
    share.scoped,
    share.attrs,
    share.classes,
    share.ids
  )
  local hit = share.cache[key]
  local computed, matched
  if hit then
    computed, matched = hit[1], hit[2]
    stats.shared = (stats.shared or 0) + 1
  else
    computed, matched = M.compute(doc, n, parent_computed)
    share.cache[key] = { computed, matched }
    stats.computed = (stats.computed or 0) + 1
  end
  local damage = M.damage(old, computed, doc.properties)
  n.style_data = { computed = computed, damage = damage, rules = matched }
  if damage > D.none then
    -- what was painted with the old style is stale; what was laid out only when sizes can
    -- change (Servo: repaint vs relayout damage)
    n:bump(damage == D.repaint)
  end
  stats.nodes = stats.nodes + 1
  stats.damage = math.max(stats.damage, damage)
  for _, c in ipairs(n.children) do
    restyle_subtree(doc, c, computed, stats)
  end
end

---Bring the document's styles up to date.
---@param doc dbdash.dom.Document
---@return { nodes: integer, damage: integer, root: dbdash.dom.Node? } what was restyled
function M.restyle(doc)
  local root, pending, reasons = doc:take_dirty()
  local stats = { nodes = 0, damage = D.none, pending = pending }
  if next(reasons) then
    -- a document-wide reason (sheets, theme): everything
    stats.root = doc.root
    restyle_subtree(doc, doc.root, nil, stats)
  elseif root then
    stats.root = root
    -- only the nodes whose style may have changed (a new node, a class or attribute
    -- change) and their subtrees, shallowest first; a content change needs no restyle
    -- (Servo traverses from the dirty root but skips clean subtrees)
    local list = {}
    for n, kind in pairs(pending) do
      if kind ~= "content" then
        list[#list + 1] = { n = n, depth = depth(n) }
      end
    end
    table.sort(list, function(a, b)
      return a.depth < b.depth
    end)
    local done = {}
    for _, e in ipairs(list) do
      local n = e.n
      -- a node without a styled parent is styled with its nearest unstyled ancestor
      while n.parent and not n.parent.style_data do
        n = n.parent
      end
      local covered, a = false, n
      while a do
        if done[a] then
          covered = true
          break
        end
        a = a.parent
      end
      if not covered and n.document == doc then
        done[n] = true
        local parent = n.parent and n.parent.style_data and n.parent.style_data.computed or nil
        restyle_subtree(doc, n, parent, stats)
      end
    end
  else
    return stats
  end
  -- what restyles did since the last rendering update (a query flushes styles early)
  local acc = doc.restyled or { nodes = 0, damage = D.none, computed = 0, shared = 0 }
  doc.restyled = {
    nodes = acc.nodes + stats.nodes,
    damage = math.max(acc.damage, stats.damage),
    computed = (acc.computed or 0) + (stats.computed or 0), -- distinct styles computed
    shared = (acc.shared or 0) + (stats.shared or 0), -- styles taken from the sharing cache
  }
  stats.share = nil
  return stats
end

---What was restyled since the last call (restyles forced by queries included): the style
---phase of a rendering update reports it.
---@return { nodes: integer, damage: integer }
function M.take_restyled(doc)
  M.restyle(doc)
  local r = doc.restyled or { nodes = 0, damage = D.none }
  doc.restyled = nil
  return r
end

---The computed style of a node, restyling the document first when it is dirty (like
---getComputedStyle forcing a style flush).
---@return table<string, any>
function M.get(n)
  local doc = n.document
  if doc and (doc:needs_update() or not n.style_data) then
    if not n.style_data and not doc:needs_update() then
      doc:note_dirty(n, "other")
    end
    M.restyle(doc)
  end
  return n.style_data and n.style_data.computed or {}
end

return M
