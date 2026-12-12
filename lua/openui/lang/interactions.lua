---Renderer-facing lookup and dispatch shared by headless and native controls.
local json = require("openui.lang.json")
local model = require("openui.lang.model")
local values = require("openui.lang.values")

local M = {}
local input_types = {
  Input = true,
  TextArea = true,
  Select = true,
  DatePicker = true,
  Slider = true,
  CheckBoxGroup = true,
  RadioGroup = true,
  SwitchGroup = true,
  Chips = true,
  OptionCards = true,
  EditableTable = true,
}
local button_types = { Button = true, IconButton = true, FollowUpItem = true }

---Walk rendered components in prop order and pass along the closest form scope.
function M.walk(root, visit, form)
  if model.is(root, "element") then
    visit(root, form)
    if root.type == "Form" then
      form = values.string(root.props.name)
    end
    M.walk(root.props, visit, form)
  elseif json.is_array(root) then
    for _, item in ipairs(root) do
      M.walk(item, visit, form)
    end
  elseif
    json.kind(root) == "object"
    and not model.is(root, "action")
    and not model.is(root, "binding")
  then
    for _, key in ipairs(json.keys(root)) do
      M.walk(root[key], visit, form)
    end
  end
end

function M.field(element)
  local props = element.props
  if not input_types[element.type] or type(props.name) ~= "string" then
    return nil
  end
  local value = props.value
  if value == nil then
    value = props.defaultValue
  end
  if value == nil and element.type == "EditableTable" then
    value = props.data
  end
  if value == nil and (element.type == "CheckBoxGroup" or element.type == "SwitchGroup") then
    local defaults = {}
    for _, item in ipairs(props.items or {}) do
      if model.is(item, "element") and item.props.name then
        defaults[item.props.name] = item.props.defaultChecked == true
      end
    end
    if next(defaults) then
      value = defaults
    end
  end
  return {
    name = props.name,
    component_type = element.type:lower(),
    value = value,
    rules = props.rules,
  }
end

function M.fields(root, form)
  local fields = {}
  M.walk(root, function(element, scope)
    if form == scope then
      local field = M.field(element)
      if field then
        fields[#fields + 1] = field
      end
    end
  end)
  return fields
end

function M.find(root, id, predicate)
  local match, scope
  M.walk(root, function(element, form)
    if
      not match
      and (element.id == id or element.statement_id == id)
      and (not predicate or predicate(element))
    then
      match, scope = element, form
    end
  end)
  return match, scope
end

function M.write(runtime, id, value)
  local element, form = M.find(runtime.frame.root, id, function(item)
    return M.field(item) ~= nil
  end)
  assert(element, "No rendered input named " .. id)
  return runtime:write_field(M.field(element), value, form)
end

local function submits_form(runtime, element, action)
  local variant = element.props.variant
  if element.type ~= "Button" or (variant and variant ~= "primary") then
    return false
  end
  if model.is(action, "action") then
    for _, step in ipairs(action.steps) do
      local target = step.name == "Run" and runtime.program.statements[step.args[1]]
      if step.name == "ToAssistant" or step.params or (target and target.kind == "mutation") then
        return true
      end
    end
    return false
  end
  return type(action) == "table" and action.type == "continue_conversation"
end

---Identify the action's component in later frames, including repeated Each items.
function M.action_guard(root, owner, form, action)
  local function matching(tree)
    local nodes = {}
    M.walk(tree, function(element, scope)
      if element.id == owner.id and element.type == owner.type and scope == form then
        nodes[#nodes + 1] = element
      end
    end)
    return nodes
  end
  local prop, index, fallback
  for key, value in pairs(owner.props) do
    if value == action then
      prop = key
      break
    end
  end
  for i, element in ipairs(matching(root)) do
    if element == owner then
      index = i
      break
    end
    if not fallback and json.equal(element.props, owner.props) then
      fallback = i
    end
  end
  index = index or fallback
  return function(before, after)
    local previous, current = matching(before)[index], matching(after)[index]
    if not previous or not current then
      return false
    end
    if prop then
      return current.props[prop] ~= nil and json.equal(previous.props[prop], current.props[prop])
    end
    return json.equal(previous.props, current.props)
  end
end

---Activate the exact element and scope retained by a native button callback.
function M.activate(runtime, element, form, done)
  local action = element.props.action or element.props.share
  if action == nil then
    local label = element.props.label or element.props.text or element.props.name
    if button_types[element.type] then
      action = model.action("ToAssistant", { values.string(label) })
    end
  end
  local fields = M.fields(runtime.frame.root, form)
  if
    runtime.program.final
    and form
    and #fields > 0
    and submits_form(runtime, element, action)
    and not runtime:validate_form(fields, form)
  then
    runtime:render()
    if done then
      done(false)
    end
    return false
  end
  return runtime:dispatch(action, form, fields, done, element)
end

function M.click(runtime, id, done)
  local element, form = M.find(runtime.frame.root, id, function(item)
    return button_types[item.type]
  end)
  assert(element, "No rendered button named " .. id)
  return M.activate(runtime, element, form, done)
end

return M
