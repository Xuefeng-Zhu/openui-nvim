---Serialize a rendered component tree back to positional OpenUI source.
local json = require("openui.lang.json")
local Library = require("openui.lang.library")
local model = require("openui.lang.model")

local M = {}

local function key_text(key)
  if key:match("^[A-Za-z_][A-Za-z0-9_]*$") then
    return key
  end
  return json.quote(key)
end

---Serialize the entry first, child definitions next, and optional state defaults last.
---@param root? OpenUIElement
---@param library? OpenUILibrarySpec
---@param state? table
---@return string
function M.serialize(root, library, state)
  if not root then
    return ""
  end
  library = library or Library.default()
  local statements, used = {}, {}
  local value, expression
  local shadowed = {}

  local function deferred(item, locals)
    local active = setmetatable({}, { __index = item.context.active })
    return expression(item.expr, locals or item.context.locals, item.dependencies, active)
  end

  local function arguments(name, props, render)
    local params, args = library.components[name].params, {}
    local count = #params
    while count > 0 and not params[count].required do
      local prop = props[params[count].name]
      if prop ~= nil and prop ~= json.null then
        break
      end
      count = count - 1
    end
    for i = 1, count do
      args[i] = render(props[params[i].name])
    end
    return name .. "(" .. table.concat(args, ", ") .. ")"
  end

  function value(item)
    if model.is(item, "element") then
      local call = arguments(item.type, item.props, value)
      local id = item.id
      if
        id
        and id ~= "root"
        and id:match("^[A-Za-z_][A-Za-z0-9_]*$")
        and (not used[id] or used[id] == call)
      then
        if not used[id] then
          statements[#statements + 1] = id .. " = " .. call
        end
        used[id] = call
        return id
      end
      return call
    end
    if model.is(item, "binding") then
      if item.write then
        local locals = setmetatable(
          { ["$value"] = shadowed },
          { __index = item.write.context.locals }
        )
        return "(" .. item.name .. " = " .. deferred(item.write, locals) .. ")"
      end
      return item.name
    end
    if model.is(item, "deferred") then
      return deferred(item)
    end
    if model.is(item, "action") then
      local calls = {}
      for i, step in ipairs(item.steps) do
        local args = {}
        for j, arg in ipairs(step.args) do
          if step.name == "Run" or step.name == "Reset" or (step.name == "Set" and j == 1) then
            args[j] = arg
          else
            args[j] = value(arg)
          end
        end
        calls[i] = "@" .. step.name .. "(" .. table.concat(args, ", ") .. ")"
      end
      if #calls == 1 then
        return calls[1]
      end
      return "Action([" .. table.concat(calls, ", ") .. "])"
    end
    local kind = json.kind(item)
    local parts = {}
    if kind == "array" then
      for i, child in ipairs(item) do
        parts[i] = value(child)
      end
      return "[" .. table.concat(parts, ", ") .. "]"
    end
    if kind == "object" then
      for _, key in ipairs(json.keys(item)) do
        parts[#parts + 1] = key_text(key) .. ": " .. value(item[key])
      end
      return "{" .. table.concat(parts, ", ") .. "}"
    end
    return json.encode(item)
  end

  function expression(expr, locals, dependencies, active)
    if not expr then
      return "null"
    end
    local tag = expr.tag
    local function render(part, scope)
      return expression(part, scope or locals, dependencies, active)
    end
    if tag == "literal" then
      return value(expr.value)
    end
    if tag == "ref" then
      local captured = locals[expr.name]
      if captured == shadowed then
        return expr.name
      end
      if captured ~= nil then
        return value(captured)
      end
      local target = dependencies[expr.name]
      if target then
        if active[expr.name] then
          return "null"
        end
        active[expr.name] = true
        local rendered = render(target)
        active[expr.name] = nil
        return rendered
      end
      return expr.name
    end
    if tag == "object" or tag == "array" or tag == "call" then
      local items = {}
      for i, item in ipairs(expr.items or expr.args) do
        if tag == "object" then
          items[i] = key_text(item.name) .. ": " .. render(item.value)
        elseif tag == "call" and expr.prefixed and expr.name == "Each" and i == 3 then
          local variable = expr.args[2]
          local scope = locals
          if variable.tag == "literal" and type(variable.value) == "string" then
            scope = setmetatable({ [variable.value] = shadowed }, { __index = locals })
          end
          items[i] = render(item, scope)
        else
          items[i] = render(item)
        end
      end
      local content = table.concat(items, ", ")
      if tag == "object" then
        return "{" .. content .. "}"
      end
      if tag == "array" then
        return "[" .. content .. "]"
      end
      return (expr.prefixed and "@" or "") .. expr.name .. "(" .. content .. ")"
    end
    if tag == "component" then
      return arguments(expr.name, expr.props, render)
    end
    if tag == "unary" then
      return expr.op .. "(" .. render(expr.value) .. ")"
    end
    if tag == "binary" then
      return "(" .. render(expr.left) .. " " .. expr.op .. " " .. render(expr.right) .. ")"
    end
    if tag == "conditional" then
      return "("
        .. render(expr.condition)
        .. " ? "
        .. render(expr.yes)
        .. " : "
        .. render(expr.no)
        .. ")"
    end
    if tag == "access" then
      local suffix = expr.member and "." .. render(expr.key) or "[" .. render(expr.key) .. "]"
      return "(" .. render(expr.value) .. ")" .. suffix
    end
    if tag == "assign" then
      return "(" .. expr.name .. " = " .. render(expr.value) .. ")"
    end
    return "null"
  end

  local entry = "root = " .. arguments(root.type, root.props, value)
  local declarations = {}
  for _, name in ipairs(json.keys(state or {})) do
    declarations[#declarations + 1] = name .. " = " .. value(state[name])
  end
  for _, declaration in ipairs(declarations) do
    statements[#statements + 1] = declaration
  end
  table.insert(statements, 1, entry)
  return table.concat(statements, "\n")
end

function M.summarize(frame)
  local function summary(value)
    if model.is(value, "element") then
      local props = {}
      for key, prop in pairs(value.props) do
        if prop ~= json.null then
          props[key] = summary(prop)
        end
      end
      return { type = value.type, props = props }
    end
    if model.is(value, "binding") then
      return { ["$binding"] = value.name }
    end
    if model.is(value, "deferred") then
      return summary(frame.evaluator:deferred(value))
    end
    if model.is(value, "action") then
      local steps = json.array()
      for i, step in ipairs(value.steps) do
        local args = json.array()
        for j, arg in ipairs(step.args) do
          args[j] = summary(arg)
        end
        steps[i] = { action = step.name, args = args }
      end
      return { actions = steps }
    end
    if json.is_array(value) then
      local items = json.array()
      for i, item in ipairs(value) do
        items[i] = summary(item)
      end
      return items
    end
    if json.kind(value) == "object" then
      local items = {}
      for key, item in pairs(value) do
        items[key] = summary(item)
      end
      return items
    end
    if
      value == nil or (type(value) == "number" and (value ~= value or math.abs(value) == math.huge))
    then
      return json.null
    end
    return value
  end
  return {
    root = summary(frame.root),
    state = summary(frame.state),
    errors = frame.errors,
    unresolved = frame.program.unresolved,
    orphans = frame.program.orphans,
    incomplete = frame.program.incomplete,
    statements = frame.program.order,
  }
end

return M
