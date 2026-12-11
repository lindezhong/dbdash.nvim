-- A form's values (HTML's constraint validation and form encoding): a field's value from
-- what one types (by its type), the message of a value a field does not take (required,
-- min, max, step, minlength, maxlength, pattern, email, url, an option), and the row the
-- values write: names with brackets build documents and lists (user[name], items[0][qty],
-- tags[]), an unchecked checkbox writes `unchecked` (default false), an empty value NULL
-- (show.empty: "" keeps it).
local nn = require("dbdash.util.null").nn

local M = {}

local NUMERIC = { number = true, range = true }

local FORMATS = {
  date = { "^%d%d%d%d%-%d%d%-%d%d$", "a date: YYYY-MM-DD" },
  time = { "^%d%d:%d%d$", "a time: HH:MM" },
  ["datetime-local"] = { "^%d%d%d%d%-%d%d%-%d%dT%d%d:%d%d$", "a date and time: YYYY-MM-DDTHH:MM" },
}

---Empty: nil, NULL, "" or an empty list.
function M.empty(v)
  return v == nil or v == vim.NIL or v == "" or (type(v) == "table" and #v == 0)
end

---A value as a field shows it (and as one edits it): a list's items by commas.
function M.text(v)
  if M.empty(v) then
    return ""
  end
  if type(v) == "table" then
    local parts = {}
    for i, x in ipairs(v) do
      parts[i] = tostring(x)
    end
    return table.concat(parts, ", ")
  end
  return tostring(v)
end

---What one typed, as the field's value: a number for number and range (text that is not
---one stays, and is invalid), seconds dropped from a time ("12:30:00"), a date's "T"
---for a space; "" is nothing (NULL).
function M.parse(it, text)
  if type(text) ~= "string" then
    return text
  end
  local t = it.type
  if text == "" then
    return vim.NIL
  elseif NUMERIC[t] then
    local s = vim.trim(text)
    if s:match("^[-+]?%d+$") then -- (an integer past 2^53 keeps its digits)
      return require("dbdash.db.resultset").integer(s)
    end
    return tonumber(s) or text
  elseif t == "time" then
    return (text:gsub("^(%d%d:%d%d):%d%d$", "%1"))
  elseif t == "datetime-local" then
    return (text:gsub("^(%d%d%d%d%-%d%d%-%d%d)[ T](%d%d:%d%d).*$", "%1T%2"))
  end
  return text
end

---A default or placeholder as written, when it is not a template (a string with {{ or {%:
---evaluated when needed, Panel:evaluate_async); nil for a template.
function M.literal(v)
  if type(v) == "string" and (v:find("{{", 1, true) or v:find("{%", 1, true)) then
    return nil
  end
  return v
end

---The fields' defaults and placeholders: the evaluated ones (`defaults`, `hints`: by
---name), else as written when not templates.
---@return table<string, any> defaults, table<string, any> hints
function M.known(fields, defaults, hints)
  local d, h = {}, {}
  for _, it in ipairs(fields) do
    local r = it.raw or {}
    local dv = defaults and defaults[it.name]
    if dv == nil then
      dv = M.literal(nn(r.default))
    end
    local hv = hints and hints[it.name]
    if hv == nil then
      hv = M.literal(nn(r.placeholder))
    end
    d[it.name], h[it.name] = dv, hv
  end
  return d, h
end

---A field's value where it starts: a new row's (or a form's) empty value is its default
---(`defaults`: the field's default evaluated, by name); a value read stays as it is (NULL
---too: its hint shows).
function M.initial(it, v, new, defaults)
  if new and M.empty(v) and type(v) ~= "table" then
    local d = defaults[it.name]
    if d ~= nil then
      return d
    end
  end
  return v
end

---What an empty field shows, muted: its default (what an empty value of a row becomes
---once its default is applied, or the default a new row gets), else its placeholder, else
---`last` ("NULL"; a new row's: "default", the database's). `hints`: the placeholders
---evaluated, by name. Nil when the value is not empty.
---@return string?
function M.hint(it, v, defaults, hints, last)
  if not M.empty(v) then
    return nil
  end
  local d = defaults[it.name]
  if d ~= nil and d ~= vim.NIL then
    return M.text(d)
  end
  local h = hints[it.name]
  if h ~= nil and h ~= vim.NIL then
    return M.text(h)
  end
  return last
end

---The option of a value (selects, radios).
function M.option(opts, v)
  for _, o in ipairs(opts or {}) do
    if tostring(o.value) == tostring(v) then
      return o
    end
  end
end

local function len(s)
  return vim.fn.strchars(tostring(s))
end

---The message of a value a field does not take; nil when it takes it. `opts` are its
---options (from a query too).
---@return string?
function M.invalid(it, v, opts)
  local r = it.raw
  if it.type == "output" or it.type == "hidden" or nn(r.disabled) == true then
    return nil -- (not validated: HTML's barred from constraint validation)
  end
  if M.empty(v) or (it.type == "checkbox" and v ~= true) then
    return nn(r.required) == true and "required" or nil
  end
  local t = it.type
  if NUMERIC[t] then
    if type(v) == "string" and v:match("^[-+]?%d+$") then -- (an integer past 2^53)
      return nil
    elseif type(v) ~= "number" then
      return "a number"
    end
    local min, max, step = tonumber(nn(r.min)), tonumber(nn(r.max)), tonumber(nn(r.step))
    if min and v < min then
      return ("at least %s"):format(min)
    elseif max and v > max then
      return ("at most %s"):format(max)
    elseif step and step > 0 then
      local k = (v - (min or 0)) / step
      if math.abs(k - math.floor(k + 0.5)) > 1e-9 then
        return ("a step of %s from %s"):format(step, min or 0)
      end
    end
    return nil
  end
  local f = FORMATS[t]
  if f then
    if not tostring(v):match(f[1]) then
      return f[2]
    end
    -- the same format: compared as text, as HTML does by value
    local min, max = nn(r.min), nn(r.max)
    if min and tostring(v) < tostring(min) then
      return ("not before %s"):format(min)
    elseif max and tostring(v) > tostring(max) then
      return ("not after %s"):format(max)
    end
    return nil
  end
  if t == "select" or t == "radio" then
    for _, x in ipairs(type(v) == "table" and v or { v }) do
      if not M.option(opts, x) then
        return ("not an option: %s"):format(tostring(x))
      end
    end
    return nil
  end
  if t == "checkbox" then
    return nil
  end
  local s = tostring(v)
  if t == "email" and not s:match("^[^@%s]+@[^@%s]+$") then
    return "an email address"
  elseif t == "url" and not s:match("^%a[%w+.-]*://%S+$") then
    return "a URL"
  end
  local minl, maxl = tonumber(nn(r.minlength)), tonumber(nn(r.maxlength))
  if minl and len(s) < minl then
    return ("at least %d characters"):format(minl)
  elseif maxl and len(s) > maxl then
    return ("at most %d characters"):format(maxl)
  end
  local pattern = nn(r.pattern)
  if pattern ~= nil then
    -- the whole value (HTML: ^(?:pattern)$)
    local re = require("dbdash.util.ecma_regex").get("^(?:" .. tostring(pattern) .. ")$")
    if re and not re:test(s) then
      return nn(r.title) and tostring(r.title) or ("as " .. tostring(pattern))
    end
  end
  return nil
end

---Set `v` at a field name's path in `row`: "a[b][0]" a.b[1], "tags[]" appended.
local function put(row, name, v)
  local head, rest = name:match("^([^%[]+)(.*)$")
  if not head or rest == "" then
    row[name] = v
    return
  end
  local keys = { head }
  for k in rest:gmatch("%[([^%]]*)%]") do
    keys[#keys + 1] = k
  end
  local t = row
  for i = 1, #keys - 1 do
    local k, nxt = keys[i], keys[i + 1]
    if type(t) == "table" and vim.islist(t) and k:match("^%d+$") then
      k = tonumber(k) + 1
    end
    if t[k] == nil then
      t[k] = {}
    end
    t = t[k]
    if nxt == "" or nxt:match("^%d+$") then
      setmetatable(t, nil) -- (a list)
    end
  end
  local last = keys[#keys]
  if last == "" then
    t[#t + 1] = v
  elseif last:match("^%d+$") then
    t[tonumber(last) + 1] = v
  else
    t[last] = v
  end
end

---The row the form writes: each field (not outputs, not disabled ones) by its name, its
---value encoded. `names` limits it to some fields.
---@param fields dbdash.form.Item[]
---@param values table<string, any>
---@return table<string, any>
function M.encode(fields, values, show, names)
  local keep_empty = nn(show.empty) == ""
  local row = {}
  for _, it in ipairs(fields) do
    if it.type ~= "output" and nn(it.raw.disabled) ~= true and (not names or names[it.name]) then
      local v = values[it.name]
      if it.type == "checkbox" then
        local unchecked = nn(it.raw.unchecked)
        if v ~= true then
          v = unchecked
          if v == nil then
            v = false
          end
        end
      elseif M.empty(v) and type(v) ~= "table" then
        v = keep_empty and "" or vim.NIL
      end
      put(row, it.name, v)
    end
  end
  return row
end

return M
