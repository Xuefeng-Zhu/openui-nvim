---Extend the active LibrarySpec together with its Neovim renderers and action handlers.
local json = require("openui.lang.json")
local Library = require("openui.lang.library")
local M = {}
local registered = { components = {}, actions = {} }

local function parameters(definition)
  assert(definition.schema == nil or definition.props == nil, "Use either schema or props")
  local schema = definition.schema
  if schema == nil then
    schema = { type = "object", properties = definition.props, required = definition.required }
  end
  assert(
    json.kind(schema) == "object" and (schema.type == nil or schema.type == "object"),
    "An OpenUI definition requires a JSON Schema object"
  )
  schema = json.copy(schema)
  if schema.properties == nil then
    schema.properties = {}
  end
  local props, order = schema.properties, definition.order
  assert(json.kind(props) == "object", "Expected a property map")
  if order ~= nil then
    assert(json.is_array(order) or json.equal(order, {}), "Expected a parameter order list")
    local seen = {}
    for _, name in ipairs(order) do
      assert(props[name] ~= nil and not seen[name], "Invalid OpenUI parameter order for " .. name)
      seen[name] = true
    end
    for name in pairs(props) do
      assert(seen[name], "OpenUI parameter order omits " .. name)
    end
    schema.properties = json.object(props, json.copy(order))
  end
  return schema
end

local function keep_order(group, order)
  for name, signature in pairs(group) do
    order[name] = {}
    for i, param in ipairs(signature.params) do
      order[name][i] = param.name
    end
  end
end

function M.library(base)
  base = base or Library.default()
  if not next(registered.components) and not next(registered.actions) then
    return base
  end
  local spec, order = json.copy(base.spec), {}
  keep_order(base.components, order)
  keep_order(base.functions, order)
  keep_order(base.actions, order)
  spec.schema.properties = spec.schema.properties or {}
  spec.schema["$defs"] = spec.schema["$defs"] or {}
  spec.schema.actions = spec.schema.actions or {}
  spec.components, spec.actions = spec.components or {}, spec.actions or {}
  local renderers, handlers = {}, {}
  for kind, group in pairs(registered) do
    for name, definition in pairs(group) do
      assert(
        not base.components[name] and not base.actions[name] and not base.functions[name],
        "OpenUI library already defines " .. name
      )
      local metadata = {
        signature = definition.signature,
        description = definition.description or definition.schema.description,
      }
      if kind == "components" then
        assert(not spec.schema["$defs"][name], "OpenUI library already defines schema " .. name)
        spec.schema.properties[name] = { ["$ref"] = "#/$defs/" .. name }
        spec.schema["$defs"][name] = definition.schema
        spec.components[name] = metadata
        renderers[name] = definition.callback
      else
        spec.schema.actions[name] = { params = definition.schema }
        spec.actions[name] = metadata
        handlers[name] = definition.callback
      end
    end
  end
  local library = Library.from_table(spec, order)
  library.renderers, library.action_handlers = renderers, handlers
  return library
end

function M.register(kind, base, name, definition, callback)
  assert(
    type(name) == "string" and type(definition) == "table",
    "Expected an OpenUI name and definition"
  )
  assert(type(callback) == "function", "Expected an OpenUI callback for " .. name)
  local group = registered[kind]
  assert(
    not registered.components[name] and not registered.actions[name],
    "Duplicate library name " .. name
  )
  group[name] = {
    schema = parameters(definition),
    callback = callback,
    signature = definition.signature,
    description = definition.description,
  }
  local ok, err = pcall(M.library, base)
  if not ok then
    group[name] = nil
    error(err, 0)
  end
end

return M
