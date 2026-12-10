---Evaluate AST nodes against one state and data snapshot.
local builtins = require("openui.lang.builtins")
local json = require("openui.lang.json")
local Library = require("openui.lang.library")
local model = require("openui.lang.model")
local refs = require("openui.lang.references")
local values = require("openui.lang.values")

local NULL = json.null
local Evaluator = {}
Evaluator.__index = Evaluator

local function present(value)
  if value == nil then
    return NULL
  end
  return value
end
Evaluator.present = present

local function context(parent, patch)
  return setmetatable(patch, { __index = parent })
end

local function child(ctx, key)
  return context(ctx, { path = Library.path_at(ctx.path, key) })
end

function Evaluator.context(statement)
  return { statement = statement, locals = {}, active = {}, path = "" }
end

function Evaluator.new(library, program, state, options)
  options = options or {}
  return setmetatable({
    library = library,
    program = program,
    state = state,
    functions = options.functions or {},
    tool_result = options.tool_result,
    defaults = options.defaults,
    collate = options.collate,
    final = program.final and not options.defaults,
    errors = {},
  }, Evaluator)
end

function Evaluator:error(ctx, message, hint)
  if self.final then
    self.errors[#self.errors + 1] = model.diagnostic(
      "runtime",
      "runtime-error",
      message,
      ctx.statement,
      ctx.component,
      ctx.path,
      hint
    )
  end
end

function Evaluator:value(expr, ctx)
  if not expr then
    return nil
  end
  local ok, result = pcall(self.evaluate, self, expr, ctx)
  if ok then
    return result
  end
  self:error(ctx, "Could not evaluate expression: " .. tostring(result))
end

function Evaluator:reference(name, ctx)
  local visited, origin = {}, ctx.active
  while true do
    local local_value = ctx.locals[name]
    if local_value ~= nil then
      return local_value
    end
    if refs.is_state(name) then
      return present(self.state[name])
    end
    local stmt = self.program.statements[name]
    if not stmt then
      return nil
    end
    if visited[name] or origin[name] then
      return nil
    end
    if refs.is_tool(stmt) then
      if self.tool_result then
        return self.tool_result(name)
      end
      return NULL
    end
    visited[name] = true
    if stmt.value.tag ~= "ref" then
      return self:value(
        stmt.value,
        context(ctx, {
          statement = name,
          active = setmetatable(visited, { __index = origin }),
        })
      )
    end
    name = stmt.value.name
  end
end

function Evaluator:deferred(value)
  return self:value(value.expr, value.context)
end

function Evaluator:evaluate(expr, ctx)
  local tag = expr.tag
  if tag == "literal" then
    return expr.value
  end
  if tag == "discard" then
    if ctx.visual and expr.unknown_component then
      return model.new("placeholder", { component = expr.unknown_component })
    end
    return nil
  end
  if tag == "ref" then
    return self:reference(expr.name, ctx)
  end
  if tag == "array" then
    local result = json.array()
    for i, item in ipairs(expr.items) do
      local value = self:value(item, child(ctx, i - 1))
      if value ~= nil then
        result[#result + 1] = value
      end
    end
    return result
  end
  if tag == "object" then
    local result, order = {}, {}
    for _, item in ipairs(expr.items) do
      if result[item.name] == nil then
        order[#order + 1] = item.name
      end
      result[item.name] = present(self:value(item.value, child(ctx, item.name)))
    end
    return json.object(result, order)
  end
  -- Only structural expressions carry placeholders. Computations keep their
  -- normal values, including conditions, function arguments and action plans.
  local visual = ctx.visual
  if visual then
    ctx = context(ctx, { visual = false })
  end
  if tag == "access" then
    return values.access(self:value(expr.value, ctx), self:value(expr.key, ctx), expr.member)
  end
  if tag == "conditional" then
    local branch = values.truthy(self:value(expr.condition, ctx)) and expr.yes or expr.no
    if visual then
      ctx = context(ctx, { visual = true })
    end
    return self:value(branch, ctx)
  end
  if tag == "unary" then
    local value = self:value(expr.value, ctx)
    if expr.op == "!" then
      return not values.truthy(value)
    end
    return -values.number(value)
  end
  if tag == "binary" then
    local left = self:value(expr.left, ctx)
    if expr.op == "&&" then
      if values.truthy(left) then
        return present(self:value(expr.right, ctx))
      end
      return present(left)
    end
    if expr.op == "||" then
      if values.truthy(left) then
        return left
      end
      return present(self:value(expr.right, ctx))
    end
    return values.binary(expr.op, left, self:value(expr.right, ctx))
  end
  if tag == "assign" then
    return self:value(expr.value, ctx)
  end
  if tag == "component" then
    if visual then
      ctx = context(ctx, { visual = true })
    end
    return self:component(expr, ctx)
  end
  if tag == "call" then
    return self:call(expr, ctx)
  end
end

function Evaluator:check(value, schema, ctx, keep_null)
  if value == nil or (value == NULL and keep_null) then
    return value, false
  end
  schema = self.library:data_schema(schema)
  if ctx.visual and model.is(value, "placeholder") then
    return value, false
  end
  if
    json.is_array(value)
    and type(schema) == "table"
    and schema.items ~= nil
    and not Library.options(schema)
    and not self.library:slot(schema)
  then
    local filtered, failed = json.array(), false
    for i, item in ipairs(value) do
      local checked, bad = self:check(
        item,
        schema.items,
        child(ctx, i - 1),
        keep_null and self.library:slot(schema.items) == "component"
      )
      if checked ~= nil then
        filtered[#filtered + 1] = checked
      end
      failed = failed or bad
    end
    local array_schema = {}
    for key, rule in pairs(schema) do
      if key ~= "items" then
        array_schema[key] = rule
      end
    end
    if self.library:matches(filtered, array_schema, self.final) then
      return filtered, failed
    end
  elseif self.library:matches(value, schema, self.final) then
    return value, false
  end
  self:error(ctx, "Value does not match the schema", ctx.path ~= "" and ctx.path or nil)
  return nil, true
end

function Evaluator:parameter(value, parameter, ctx, keep_null)
  if value == NULL then
    value = nil
  end
  local checked, bad = self:check(value, parameter.schema, ctx, keep_null)
  if checked == nil and parameter.default ~= nil then
    return json.copy(parameter.default), bad
  end
  return checked, bad
end

function Evaluator:component(expr, ctx)
  local signature = self.library.components[expr.name]
  local props, order = {}, {}
  ctx = context(ctx, { component = expr.name, path = "" })
  for _, param in ipairs(signature.params) do
    local name, prop_ctx = param.name, child(ctx, param.name)
    local prop = expr.props[name]
    local value
    if
      prop
      and signature.bindable[name]
      and ((prop.tag == "ref" and refs.is_state(prop.name)) or prop.tag == "assign")
    then
      value = model.new("binding", { name = prop.name })
    else
      local bad
      if ctx.visual and self.library:slot(param.schema) == "action" then
        prop_ctx = context(prop_ctx, { visual = false })
      end
      value, bad = self:parameter(self:value(prop, prop_ctx), param, prop_ctx, true)
      if value == nil and param.required and (bad or self.final) then
        if not bad and prop and prop.tag ~= "discard" then
          self:error(
            prop_ctx,
            "Required prop " .. name .. " evaluated to null",
            Library.hint(expr.name, signature)
          )
        end
        return nil
      end
    end
    if value ~= nil then
      props[name], order[#order + 1] = value, name
    end
  end
  return model.new("element", {
    type = expr.name,
    props = json.object(props, order),
    statement_id = ctx.statement,
    id = expr.id,
    component_id = expr.id,
  })
end

---Evaluate a display tree with placeholders, leaving the frame and its errors intact.
function Evaluator:view_root()
  local entry = self.program.entry
  if not entry or self.program.statements[entry].kind ~= "value" then
    return nil
  end
  local view = setmetatable({ errors = {} }, { __index = self })
  local ctx = Evaluator.context(entry)
  ctx.visual = true
  return view:reference(entry, ctx)
end

function Evaluator:parameters(expr, signature, ctx, action)
  local result = {}
  for i, parameter in ipairs(signature.params) do
    local value, bad =
      self:parameter(self:value(expr.args[i], ctx), parameter, child(ctx, parameter.name), false)
    if (bad and (action or not self.final)) or (value == nil and parameter.required) then
      return nil
    end
    if value ~= nil then
      result[parameter.name] = value
    end
  end
  return result
end

function Evaluator:action(expr, ctx)
  local name, args = expr.name, expr.args
  if name == "Set" or name == "Reset" or name == "Run" then
    local count = name == "Reset" and #args or math.min(#args, 1)
    local targets = json.array()
    for i = 1, count do
      if args[i].tag ~= "ref" then
        return NULL
      end
      local target = args[i].name
      if name == "Run" then
        if not refs.is_tool(self.program.statements[target]) then
          return NULL
        end
      elseif not refs.is_state(target) then
        return NULL
      end
      targets[i] = target
    end
    if #targets == 0 then
      return NULL
    end
    if name == "Set" then
      if not args[2] then
        return NULL
      end
      targets[2] = model.new("deferred", { expr = args[2], context = ctx })
    end
    return model.action(name, targets)
  end
  if not args[1] then
    return NULL
  end
  local arguments = json.array({ values.string(self:value(args[1], ctx)) })
  if name == "ToAssistant" then
    local value = self:value(args[2], ctx)
    if value ~= nil and value ~= NULL then
      arguments[2] = value
    end
  end
  return model.action(name, arguments)
end

function Evaluator:call(expr, ctx)
  local name, args = expr.name, expr.args
  if name == "Each" then
    local items, variable = self:value(args[1], ctx), self:value(args[2], ctx)
    local result = json.array()
    if not json.is_array(items) or type(variable) ~= "string" then
      return result
    end
    for _, item in ipairs(items) do
      local locals = context(ctx.locals, { [variable] = item })
      local value = self:value(args[3], context(ctx, { locals = locals }))
      if value ~= nil then
        result[#result + 1] = value
      end
    end
    return result
  end
  if Library.builtins[name] then
    local arguments = {}
    for i, arg in ipairs(args) do
      arguments[i] = present(self:value(arg, ctx))
    end
    return builtins.call(name, arguments, self.collate)
  end
  if self.defaults then
    return NULL
  end
  if name == "Action" then
    local steps, actions = {}, self:value(args[1], ctx)
    if json.is_array(actions) then
      for _, action in ipairs(actions) do
        if model.is(action, "action") then
          for _, step in ipairs(action.steps) do
            steps[#steps + 1] = step
          end
        end
      end
    end
    return model.new("action", { steps = steps })
  end
  if Library.action_names[name] then
    return self:action(expr, ctx)
  end
  local action = self.library.actions[name]
  local signature = action or self.library.functions[name]
  if not signature then
    return NULL
  end
  local params = self:parameters(expr, signature, ctx, action ~= nil)
  if not params then
    return NULL
  end
  if action then
    local arguments = json.array()
    for i, param in ipairs(signature.params) do
      arguments[i] = present(params[param.name])
    end
    return model.action(name, arguments, params)
  end
  local fn = self.functions[name]
  if not fn then
    self:error(ctx, "No implementation registered for @" .. name)
    return NULL
  end
  local ok, result = pcall(fn, params)
  result = present(result)
  if not ok then
    self:error(ctx, "@" .. name .. " failed: " .. tostring(result))
    return NULL
  end
  if
    signature.returns ~= nil and not self.library:matches(result, signature.returns, self.final)
  then
    self:error(ctx, "@" .. name .. " returned a value outside its declared schema")
    return NULL
  end
  return result
end

return Evaluator
