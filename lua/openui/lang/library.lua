---LibrarySpec signatures and the JSON Schema vocabulary used by OpenUI.
local json = require("openui.lang.json")
local model = require("openui.lang.model")
local regex = require("openui.lang.regex")

---@class OpenUILibrarySpec
---@field root? string
---@field components table<string, OpenUISignature>
---@field functions table<string, OpenUISignature>
---@field actions table<string, OpenUISignature>
---@field definitions table
---@field spec table Original LibrarySpec metadata.
local M = {}
M.__index = M

---@class OpenUIParameter
---@field name string
---@field schema table|boolean
---@field required boolean
---@field default any

---@class OpenUISignature
---@field params OpenUIParameter[]
---@field returns? table|boolean
---@field bindable table<string, boolean>

local function set(text)
  local keys = {}
  for key in text:gmatch("%S+") do
    keys[key] = true
  end
  return keys
end

M.builtins = set("Count First Last Sum Avg Min Max Filter Sort Round Abs Floor Ceil Each")
M.action_names = set("Set Reset Run ToAssistant OpenUrl")
local reserved = set("Action Query Mutation true false null")

function M.ref_name(schema)
  local ref = type(schema) == "table" and schema["$ref"]
  if type(ref) == "string" and ref:sub(1, 8) == "#/$defs/" then
    return (ref:sub(9):gsub("~1", "/"):gsub("~0", "~"))
  end
end

local schema_types = set("null boolean object array number integer string")

local function validate_schema(schema, path)
  if type(schema) == "boolean" then
    return
  end
  assert(json.kind(schema) == "object", path .. " must be a schema object or boolean")
  if schema.type ~= nil then
    local types = type(schema.type) == "string" and { schema.type } or schema.type
    assert(json.is_array(types) and #types > 0, path .. " requires a type or list of types")
    local seen = {}
    for _, kind in ipairs(types) do
      assert(schema_types[kind] and not seen[kind], path .. " has invalid type " .. tostring(kind))
      seen[kind] = true
    end
  end
  if schema["$ref"] ~= nil then
    assert(type(schema["$ref"]) == "string", path .. ".$ref must be a string")
  end
  if schema.enum ~= nil then
    assert(json.is_array(schema.enum) and #schema.enum > 0, path .. ".enum requires values")
  end
  if schema.properties ~= nil then
    assert(json.kind(schema.properties) == "object", path .. ".properties must be an object")
    for key, prop in pairs(schema.properties) do
      assert(type(key) == "string", path .. " requires string property names")
      validate_schema(prop, path .. "." .. key)
    end
  end
  if schema.required ~= nil then
    assert(
      json.is_array(schema.required) or json.equal(schema.required, {}),
      path .. ".required must be a list"
    )
    local seen = {}
    for _, key in ipairs(schema.required) do
      assert(type(key) == "string" and not seen[key], path .. " has an invalid required name")
      seen[key] = true
    end
  end
  for _, key in ipairs({ "items", "additionalProperties" }) do
    if schema[key] ~= nil then
      validate_schema(schema[key], path .. "." .. key)
    end
  end
  for _, key in ipairs({ "anyOf", "oneOf", "allOf" }) do
    local options = schema[key]
    if options ~= nil then
      assert(json.is_array(options) and #options > 0, path .. "." .. key .. " requires schemas")
      for i, option in ipairs(options) do
        validate_schema(option, path .. "." .. key .. "[" .. i .. "]")
      end
    end
  end
end

local function signature(name, schema, doc, returns, order)
  validate_schema(schema, name)
  assert(
    type(schema) == "table" and (schema.type == nil or schema.type == "object"),
    name .. " requires object parameters"
  )
  if returns ~= nil then
    validate_schema(returns, name .. ".returns")
  end
  local required, params, bindable = {}, {}, {}
  for _, key in ipairs(schema.required or {}) do
    assert(
      schema.properties and schema.properties[key] ~= nil,
      name .. " requires unknown parameter " .. key
    )
    required[key] = true
  end
  local props = schema.properties or {}
  for _, key in ipairs(order or json.keys(props)) do
    local prop = props[key]
    assert(prop ~= nil, "Unknown positional parameter " .. key)
    local default
    if type(prop) == "table" then
      default = prop.default
    end
    params[#params + 1] = {
      name = key,
      schema = prop,
      required = required[key] == true,
      default = default,
    }
  end
  if doc then
    for key in doc:gmatch("([A-Za-z_][A-Za-z0-9_]*)%??%s*:%s*%$binding<") do
      bindable[key] = true
    end
  end
  return { params = params, returns = returns, bindable = bindable }
end

---Build from decoded JSON. Host-built tables can pass parameter names in order,
---keyed by component, function or action name.
---@param spec table
---@param order? table<string, string[]>
---@return OpenUILibrarySpec
function M.from_table(spec, order)
  local schema = assert(spec.schema, "LibrarySpec requires a schema")
  local definitions = schema["$defs"] or {}
  local components, functions, actions = {}, {}, {}
  order = order or {}
  for name, prop in pairs(schema.properties or {}) do
    local definition = definitions[M.ref_name(prop) or name] or prop
    local metadata = (spec.components or {})[name] or {}
    components[name] = signature(name, definition, metadata.signature, nil, order[name])
  end
  for name, doc in pairs(schema.functions or {}) do
    functions[name] = signature(name, doc.params, nil, doc.returns, order[name])
  end
  for name, doc in pairs(schema.actions or {}) do
    actions[name] = signature(name, doc.params, nil, nil, order[name])
  end
  local names = {}
  for _, group in ipairs({ components, functions, actions }) do
    for name in pairs(group) do
      assert(not names[name], "Duplicate library name " .. name)
      assert(
        name:match("^[A-Z][A-Za-z0-9_]*$")
          and not reserved[name]
          and not M.builtins[name]
          and not M.action_names[name],
        "Invalid library name " .. name
      )
      names[name] = true
    end
  end
  local root = spec.root
  if root == json.null then
    root = nil
  end
  assert(root == nil or components[root], "Library root must be a component")
  return setmetatable({
    root = root,
    components = components,
    functions = functions,
    actions = actions,
    definitions = definitions,
    spec = spec,
  }, M)
end

function M.from_json(source)
  return M.from_table(json.decode(source, true))
end

function M.load(path)
  local ok, library = pcall(M.from_json, assert(json.read(path)))
  if not ok then
    error("Cannot load " .. path .. ": " .. tostring(library), 0)
  end
  return library
end

local bundled
local bundled_path = debug.getinfo(1, "S").source:sub(2):match("^(.*[/])")
function M.default()
  if not bundled then
    bundled = M.load(bundled_path .. "../spec/library.json")
  end
  return bundled
end

function M:unprefixed()
  local names = {}
  for _, group in ipairs({ M.builtins, M.action_names, self.functions, self.actions }) do
    for name in pairs(group) do
      names[name] = true
    end
  end
  return names
end

function M.hint(name, sig)
  local args = {}
  for i, parameter in ipairs(sig.params) do
    args[i] = parameter.name .. (parameter.required and "*" or "")
  end
  return ("Signature: %s(%s). * marks required"):format(name, table.concat(args, ", "))
end

function M.options(schema)
  return type(schema) == "table" and (schema.anyOf or schema.oneOf) or nil
end

function M:slot(schema)
  local options = M.options(schema)
  if options and #options > 0 then
    local first = self:slot(options[1])
    for i = 2, #options do
      if self:slot(options[i]) ~= first then
        return nil
      end
    end
    return first
  end
  local name = M.ref_name(schema)
  if self.components[name] then
    return "component"
  end
  if
    self.actions[name]
    or name == "ActionExpression"
    or name == "OpenUrl"
    or name == "ToAssistant"
  then
    return "action"
  end
end

function M:data_schema(schema)
  local seen = {}
  local name = M.ref_name(schema)
  while name and not self:slot(schema) and not seen[name] do
    seen[name] = true
    schema = self.definitions[name] or {}
    name = M.ref_name(schema)
  end
  return schema
end

function M.path_at(path, key)
  return path .. "/" .. tostring(key):gsub("~", "~0"):gsub("/", "~1")
end

local function has_type(value, expected)
  local kind = json.kind(value)
  return kind == expected or (expected == "integer" and kind == "number" and value % 1 == 0)
end

function M.scalar_matches(value, schema, final)
  if type(schema) ~= "table" then
    return schema ~= false
  end
  if schema.type then
    local matched = false
    if type(schema.type) == "string" then
      matched = has_type(value, schema.type)
    else
      for _, expected in ipairs(schema.type) do
        matched = matched or has_type(value, expected)
      end
    end
    if not matched then
      return false
    end
  end
  if final and schema.enum then
    local matched = false
    for _, option in ipairs(schema.enum) do
      matched = matched or json.equal(value, option)
    end
    if not matched then
      return false
    end
  end
  if final and schema.const ~= nil and not json.equal(value, schema.const) then
    return false
  end
  local kind, size, suffix = json.kind(value)
  if kind == "number" then
    if value ~= value or math.abs(value) == math.huge then
      return false
    end
    if
      (schema.minimum and value < schema.minimum)
      or (schema.maximum and value > schema.maximum)
      or (schema.exclusiveMinimum and value <= schema.exclusiveMinimum)
      or (schema.exclusiveMaximum and value >= schema.exclusiveMaximum)
    then
      return false
    end
    if schema.multipleOf and schema.multipleOf > 0 then
      local units = value / schema.multipleOf
      if math.abs(units - math.floor(units + 0.5)) > 1e-10 then
        return false
      end
    end
  elseif kind == "string" then
    local _, count = value:gsub("[^\128-\191]", "")
    size, suffix = count, "Length"
    if schema.pattern and regex.matches(value, schema.pattern) ~= true then
      return false
    end
  elseif kind == "array" then
    size, suffix = #value, "Items"
  elseif kind == "object" then
    size, suffix = 0, "Properties"
    for _ in pairs(value) do
      size = size + 1
    end
  end
  if size then
    return size >= (schema["min" .. suffix] or 0) and size <= (schema["max" .. suffix] or math.huge)
  end
  return true
end

local function action_value(value)
  if model.is(value, "action") then
    return true
  end
  if not json.is_array(value) then
    return false
  end
  for _, item in ipairs(value) do
    if not model.is(item, "action") then
      return false
    end
  end
  return true
end

function M:matches(value, schema, final)
  schema = self:data_schema(schema)
  if type(schema) ~= "table" then
    return schema ~= false
  end
  local kind, slot = json.kind(value), self:slot(schema)
  if slot == "component" then
    return model.is(value, "element")
  end
  if slot == "action" then
    if action_value(value) then
      return true
    end
    if kind ~= "object" or type(value.type) ~= "string" then
      return false
    end
    schema = self.definitions[M.ref_name(schema)] or schema
  end
  local options = M.options(schema)
  if options then
    local matched = false
    for _, option in ipairs(options) do
      matched = matched or self:matches(value, option, final)
    end
    if not matched then
      return false
    end
  end
  for _, option in ipairs(schema.allOf or {}) do
    if not self:matches(value, option, final) then
      return false
    end
  end
  if not M.scalar_matches(value, schema, final) then
    return false
  end
  if kind == "array" and schema.items ~= nil then
    for _, item in ipairs(value) do
      if
        not (item == json.null and self:slot(schema.items) == "component")
        and not self:matches(item, schema.items, final)
      then
        return false
      end
    end
  elseif kind == "object" then
    local props = schema.properties or {}
    for _, name in ipairs(schema.required or {}) do
      if value[name] == nil then
        return false
      end
    end
    for name, item in pairs(value) do
      local rule = props[name]
      if rule == nil then
        rule = schema.additionalProperties
      end
      if not self:matches(item, rule, final) then
        return false
      end
    end
  end
  return true
end

return M
