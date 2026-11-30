-- ECMA-262 patterns (JSON Schema's `pattern`) against results recorded from a real
-- ECMAScript engine (tests/util/regex_gen.js). Lookaround, backreferences and Unicode
-- properties other than general categories are refused (by us; they are valid ECMAScript).
local re = require("dbdash.util.ecma_regex")
local eq = MiniTest.expect.equality
local T = MiniTest.new_set()

local cases = vim.json.decode(table.concat(vim.fn.readfile("tests/util/regex_cases.json"), "\n"))

T["matches like ECMAScript"] = function()
  local wrong = {}
  for _, c in ipairs(cases) do
    if not c.error then
      local r, err = re.get(c.pattern)
      local got
      if r then
        got = r:test(c.input)
      else
        got = "error: " .. tostring(err)
      end
      if got ~= c.match then
        wrong[#wrong + 1] = ("%s on %q: %s"):format(c.pattern, c.input, tostring(got))
      end
    end
  end
  eq(wrong, {})
end

T["invalid and unsupported patterns are errors"] = function()
  local accepted = {}
  for _, c in ipairs(cases) do
    if c.error and re.get(c.pattern) then
      accepted[#accepted + 1] = c.pattern
    end
  end
  eq(accepted, {})
  local _, err = re.get("(?=a)")
  eq(assert(err):find("lookaround", 1, true) ~= nil, true)
end

T["long inputs do not overflow the stack"] = function()
  local r = assert(re.get("^[a-z]+$"))
  eq(r:test(("a"):rep(100000)), true)
  eq(assert(re.get("^(ab)*$")):test(("ab"):rep(2000)), true)
end

T["exec: the first match and its groups (JavaScript's results)"] = function()
  local r = assert(re.get("(\\w+)@(\\w+)(\\.org)?"))
  local hit = assert(r:exec("mail: ann@example now"))
  eq({ hit.from, hit.to, hit[1], hit[2], hit[3] }, { 7, 18, "ann", "example", nil })
  eq(r:exec("no at here"), nil)
  -- groups are numbered by their (, named and nested ones too; (?:) is not one
  hit = assert(assert(re.get("((?<y>\\d{4})-(?:\\d\\d))")):exec("on 2026-11 ok"))
  eq({ hit[1], hit[2], hit[3] }, { "2026-11", "2026", nil })
  -- code points: byte ranges of UTF-8 text
  hit = assert(assert(re.get("é(.)")):exec("caféx"))
  eq({ hit.from, hit.to, hit[1] }, { 4, 7, "x" })
  -- a group in a repetition keeps its last iteration
  eq(assert(assert(re.get("(a|b)+")):exec("abba"))[1], "a")
end

T["replace: $1 .. $99, $&, $$, the first match"] = function()
  local r = assert(re.get("^err(\\d+)"))
  eq(r:replace("err42 down", "error $1"), "error 42 down")
  eq(r:replace("ok", "x"), "ok")
  eq(assert(re.get("o")):replace("foo", "0"), "f0o") -- the first only
  eq(assert(re.get("(b)")):replace("abc", "[$&|$$|$1|$2|$0|$12]"), "a[b|$|b|$2|$0|b2]c")
  eq(assert(re.get("(a)?b")):replace("b", "<$1>"), "<>")
end

return T
