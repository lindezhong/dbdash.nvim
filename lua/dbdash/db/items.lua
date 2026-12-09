-- The results of sources whose data is not a table (:help dbdash-result): what they get is
-- made a result set of fixed columns, one row each, that query.transform reshapes (or that
-- is shown as is). `raw` is always the text as it came (a body before decoding, a line).
--   text (exec://, luastream:// print): raw, stream
--   an HTTP response (http(s)://):      status, headers, raw_headers, body, raw
--   an HTTP request (webhook://):       method, path, params, headers, raw_headers, body, raw
-- headers: lower-case names, repeated ones joined with ", "; raw_headers: { name, value }
-- pairs as they came. body: decoded JSON or form fields (json), text (string), else bytes.
local resultset = require("dbdash.db.resultset")

local M = {}

local function one(columns, row)
  local cols = {}
  for i, c in ipairs(columns) do
    cols[i] = { name = c[1], type = c[2] }
  end
  return resultset.new(cols, { row })
end

---A piece of text output: its line and the stream it came from.
---@param text string
---@param stream string "stdout"|"stderr"
function M.text(text, stream)
  return one({ { "raw", "string" }, { "stream", "string" } }, { text, stream })
end

---The logical type of a decoded body of a kind.
function M.body_type(kind)
  return (kind == "json" or kind == "form") and "json" or kind
end

---Headers as { lower-case name = value } (repeated ones joined) from { name, value } pairs.
---@param raw { name: string, value: string }[]
function M.headers(raw)
  local out = vim.empty_dict()
  for _, h in ipairs(raw) do
    local k = h.name:lower()
    out[k] = out[k] and (out[k] .. ", " .. h.value) or h.value
  end
  return out
end

---An HTTP response.
---@param res { status: integer, raw_headers: { name: string, value: string }[], body: string }
---@param body any the decoded body
---@param body_type string the body's logical type
function M.response(res, body, body_type)
  return one({
    { "status", "integer" },
    { "headers", "json" },
    { "raw_headers", "json" },
    { "body", body_type },
    { "raw", "string" },
  }, { res.status, M.headers(res.raw_headers), res.raw_headers, body, res.body })
end

---A request (or one item of a streamed request body).
---@param req { method: string, path: string, raw_headers: { name: string, value: string }[] }
---@param params table the parameters by where they are: path, query, header, cookie
---@param body any the decoded body (NULL without one)
---@param body_type string the body's logical type
---@param raw string the body as it came ("" without one)
function M.request(req, params, body, body_type, raw)
  return one({
    { "method", "string" },
    { "path", "string" },
    { "params", "json" },
    { "headers", "json" },
    { "raw_headers", "json" },
    { "body", body_type },
    { "raw", "string" },
  }, { req.method, req.path, params, M.headers(req.raw_headers), req.raw_headers, body, raw })
end

return M
