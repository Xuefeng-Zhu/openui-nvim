---Runtime values have private metatables so ordinary data cannot imitate them.
local M = {}
local types = {}

function M.new(kind, fields)
  if not types[kind] then
    types[kind] = {}
  end
  return setmetatable(fields, types[kind])
end

function M.is(value, kind)
  local mt = types[kind]
  return mt ~= nil and type(value) == "table" and getmetatable(value) == mt
end

function M.action(name, args, params)
  return M.new("action", { steps = { { name = name, args = args, params = params } } })
end

---@class OpenUIDiagnostic
---@field source "parser"|"runtime"|"query"|"mutation"
---@field code string
---@field message string
---@field statementId? string
---@field component? string
---@field path? string
---@field hint? string
---@field toolName? string
---@field severity? "warning"

function M.diagnostic(source, code, message, statement, component, path, hint)
  return {
    source = source,
    code = code,
    message = message,
    statementId = statement,
    component = component,
    path = path ~= "" and path or nil,
    hint = hint,
  }
end

return M
