---Map positional syntax to LibrarySpec properties and recover invalid literals.
local Library = require("openui.lang.library")
local json = require("openui.lang.json")
local model = require("openui.lang.model")
local literal = require("openui.lang.syntax").literal

local Compiler = {}
Compiler.__index = Compiler

local function discard()
  return { tag = "discard" }
end

function Compiler.new(library, final)
  return setmetatable({ library = library, final = final, errors = {} }, Compiler)
end

function Compiler:report(code, name, path, signature)
  local names = code == "unknown-component" and self.library.components or self.library:unprefixed()
  local hint = signature and Library.hint(name, signature) or table.concat(json.keys(names), ", ")
  local message = name .. ": " .. code:gsub("-", " ")
  if path then
    message = message .. " at " .. path
  end
  self.errors[#self.errors + 1] = model.diagnostic(
    "parser",
    code,
    message,
    self.statement,
    name,
    path,
    hint ~= "" and hint or nil
  )
end

local function known_value(expr, library)
  if expr.tag == "literal" then
    return expr.value
  end
  if expr.tag == "array" then
    return json.array()
  end
  if expr.tag == "object" then
    return {}
  end
  if expr.tag == "component" then
    return model.new("element", { type = expr.name })
  end
  if
    expr.tag == "call"
    and (expr.name == "Action" or library.actions[expr.name] or Library.action_names[expr.name])
  then
    return model.new("action", {})
  end
end

function Compiler:check(expr, rule, name, path, signature, keep_null)
  if expr.tag == "discard" then
    return expr, false
  end
  if keep_null and expr.tag == "literal" and expr.value == json.null then
    return expr, false
  end
  local value = known_value(expr, self.library)
  if value == nil then
    return expr, false
  end
  rule = self.library:data_schema(rule)
  local function mismatch()
    self:report("type-mismatch", name, path, signature)
    return discard(), true
  end
  if type(rule) ~= "table" then
    if rule == false then
      return mismatch()
    end
    return expr, false
  end
  local slot = self.library:slot(rule)
  local collection = expr.tag == "array" or expr.tag == "object"
  if slot == "action" and collection then
    return expr, false
  end
  if slot then
    if not self.library:matches(value, rule, self.final) then
      return mismatch()
    end
  elseif collection then
    if not Library.scalar_matches(value, { type = rule.type }, self.final) then
      return mismatch()
    end
    if Library.options(rule) then
      return expr, false
    end
  end
  if expr.tag == "array" then
    if rule.items == nil then
      return expr, false
    end
    local items, bad = {}, false
    for i, item in ipairs(expr.items) do
      local checked, failed =
        self:check(item, rule.items, name, Library.path_at(path, i - 1), signature, true)
      items[i], bad = checked, bad or failed
    end
    return { tag = "array", items = items }, bad
  end
  if expr.tag == "object" then
    return self:object(expr, rule, name, path, signature)
  end
  if not self.library:matches(value, rule, self.final) then
    return mismatch()
  end
  return expr, false
end

function Compiler:object(expr, schema, name, path, signature)
  local required, values, order, items, failed = {}, {}, {}, {}, false
  local props = schema.properties or {}
  for _, key in ipairs(schema.required or {}) do
    required[key] = true
  end
  for _, item in ipairs(expr.items) do
    if not values[item.name] then
      order[#order + 1] = item.name
    end
    values[item.name] = item.value
  end
  for _, key in ipairs(order) do
    local rule = props[key]
    if rule == nil then
      rule = schema.additionalProperties
    end
    local item_path = Library.path_at(path, key)
    local checked, bad = self:check(values[key], rule, name, item_path, signature)
    failed = failed or bad
    if checked.tag == "discard" then
      if type(rule) == "table" and rule.default ~= nil then
        checked = literal(rule.default)
      elseif required[key] then
        return discard(), true
      end
    end
    if checked.tag ~= "discard" then
      items[#items + 1] = { name = key, value = checked }
    end
  end
  for _, key in ipairs(schema.required or {}) do
    if not values[key] then
      self:report("missing-required", name, Library.path_at(path, key), signature)
      failed = true
      local rule = props[key]
      if type(rule) ~= "table" or rule.default == nil then
        return discard(), true
      end
      items[#items + 1] = { name = key, value = literal(rule.default) }
    end
  end
  return { tag = "object", items = items }, failed
end

function Compiler:parameters(call, args, signature, action)
  local values, failed = {}, false
  if #call.args > #signature.params then
    self:report("excess-args", call.name, nil, signature)
  end
  for i, parameter in ipairs(signature.params) do
    local arg, name = args[i], parameter.name
    local path = Library.path_at("", name)
    if not arg or (arg.tag == "literal" and arg.value == json.null) then
      if parameter.required then
        self:report(arg and "null-required" or "missing-required", call.name, path, signature)
        failed = failed or parameter.default == nil or (action and arg ~= nil)
      end
      if parameter.default ~= nil then
        values[name] = literal(parameter.default)
      end
    else
      local value, bad = self:check(arg, parameter.schema, call.name, path, signature)
      failed = failed or (action and bad)
      if value.tag == "discard" then
        if parameter.default ~= nil then
          value = literal(parameter.default)
        elseif parameter.required and (bad or self.final) then
          failed = true
        end
      end
      values[name] = value
    end
  end
  return values, failed
end

function Compiler:call(call, position, top)
  local name, args = call.name, {}
  if not call.prefixed and (name == "Query" or name == "Mutation") then
    if position then
      self:report("inline-reserved", name)
      return discard()
    end
    return literal(json.null)
  end
  if call.prefixed or name == "Action" then
    if Library.builtins[name] or Library.action_names[name] or name == "Action" then
      for i, arg in ipairs(call.args) do
        args[i] = self:expr(arg)
      end
    else
      local signature = self.library.functions[name] or self.library.actions[name]
      if not signature then
        self:report("unknown-function", name)
        return literal(json.null)
      end
      for i = 1, math.min(#call.args, #signature.params) do
        args[i] = self:expr(call.args[i])
      end
      local action = self.library.actions[name] ~= nil
      local values, failed = self:parameters(call, args, signature, action)
      if failed then
        if action then
          return { tag = "call", name = "Action", args = { { tag = "array", items = {} } } }
        end
        return literal(json.null)
      end
      for i, parameter in ipairs(signature.params) do
        args[i] = values[parameter.name] or literal(json.null)
      end
    end
    return { tag = "call", name = name, args = args, prefixed = call.prefixed }
  end
  local signature = self.library.components[name]
  if not signature then
    self:report("unknown-component", name)
    return { tag = "discard" }
  end
  local id = self.statement
  if not top then
    id = id .. "." .. self.component_index
    self.component_index = self.component_index + 1
  end
  for i = 1, math.min(#call.args, #signature.params) do
    args[i] = self:expr(call.args[i], true)
  end
  local props, failed = self:parameters(call, args, signature, false)
  if failed then
    return discard()
  end
  return { tag = "component", name = name, props = props, id = id }
end

function Compiler:expr(expr, position, top)
  local tag = expr.tag
  if tag == "call" then
    return self:call(expr, position, top)
  end
  if tag == "array" then
    local items = {}
    for i, item in ipairs(expr.items) do
      items[i] = self:expr(item, true)
    end
    return { tag = tag, items = items }
  end
  if tag == "object" then
    local items = {}
    for i, item in ipairs(expr.items) do
      items[i] = { name = item.name, value = self:expr(item.value) }
    end
    return { tag = tag, items = items }
  end
  if tag == "unary" or tag == "assign" then
    return { tag = tag, op = expr.op, name = expr.name, value = self:expr(expr.value) }
  end
  if tag == "binary" then
    return { tag = tag, op = expr.op, left = self:expr(expr.left), right = self:expr(expr.right) }
  end
  if tag == "conditional" then
    return {
      tag = tag,
      condition = self:expr(expr.condition),
      yes = self:expr(expr.yes),
      no = self:expr(expr.no),
    }
  end
  if tag == "access" then
    return {
      tag = tag,
      value = self:expr(expr.value),
      key = self:expr(expr.key),
      member = expr.member,
    }
  end
  return expr
end

function Compiler:compile(statement)
  self.statement, self.component_index = statement.name, 0
  local expr, value = statement.value
  if statement.kind == "query" or statement.kind == "mutation" then
    local args = {}
    for i, arg in ipairs(expr.args) do
      args[i] = self:expr(arg)
    end
    value = { tag = "call", name = expr.name, prefixed = false, args = args }
  else
    value = self:expr(expr, false, true)
  end
  return { name = statement.name, kind = statement.kind, source = statement.source, value = value }
end

return Compiler
