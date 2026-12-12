---Persistent state, reactive frames and action dispatch shared by renderer hosts.
local editing = require("openui.lang.editing")
local Evaluator = require("openui.lang.evaluator")
local interactions = require("openui.lang.interactions")
local json = require("openui.lang.json")
local Library = require("openui.lang.library")
local model = require("openui.lang.model")
local Parser = require("openui.lang.parser")
local Tools = require("openui.lang.tools")
local validate_field = require("openui.lang.validation").validate_field

local NULL = json.null
local present = Evaluator.present
local unpack_args = table.unpack or unpack

---@class OpenUIElement
---@field type string
---@field id string
---@field statement_id string
---@field props table<string, any>

---@class OpenUIField
---@field name string
---@field component_type string
---@field value? any Literal or binding as supplied by the renderer.
---@field rules? table

---@class OpenUIFrame
---@field program OpenUIProgram
---@field root? OpenUIElement
---@field state table
---@field errors OpenUIDiagnostic[]
---@field evaluator table Snapshot used to evaluate deferred values.

---@class OpenUIRuntimeOptions
---@field functions? table<string, fun(args: table): any>
---@field tools? OpenUIToolProvider|table<string, function>
---@field state? table
---@field form_state? table Named forms, with page fields keyed by the null sentinel.
---@field on_event? fun(event: table)
---@field on_errors? fun(errors: OpenUIDiagnostic[])
---@field schedule? fun(seconds: number, callback: function): (fun())?
---@field collate? fun(a: string, b: string): number

---@class OpenUIRuntime
---@field library OpenUILibrarySpec
---@field program OpenUIProgram
---@field frame OpenUIFrame
---@field state table
---@field field_errors table
local Runtime = {}
Runtime.__index = Runtime

---@param library? OpenUILibrarySpec
---@param options? OpenUIRuntimeOptions
---@return OpenUIRuntime
function Runtime.new(library, options)
  options = options or {}
  local self = setmetatable({
    library = library or Library.default(),
    options = options,
    state = json.copy(options.state or {}),
    written = {},
    defaults = {},
    provisional = {},
    forms = {},
    field_errors = {},
    listeners = {},
    last_errors = json.array(),
    render_errors = {},
    event_errors = {},
    action_plans = {},
    epoch = 0,
    program = { order = {}, statements = {}, errors = {}, final = false },
  }, Runtime)
  for key in pairs(self.state) do
    self.written[key] = true
  end
  for scope, fields in pairs(options.form_state or {}) do
    self.forms[scope] = json.copy(fields)
  end
  self.tools = Tools.new(self, options.tools, options.schedule)
  self.tools:load(self.program)
  return self
end

---Subscribe to frame updates. The return value removes the subscription.
function Runtime:subscribe(listener)
  local subscription = { listener = listener }
  self.listeners[#self.listeners + 1] = subscription
  return function()
    subscription.listener = nil
    for i, item in ipairs(self.listeners) do
      if item == subscription then
        table.remove(self.listeners, i)
        break
      end
    end
  end
end

function Runtime:publish_errors(errors)
  if json.equal(errors, self.last_errors) then
    return
  end
  self.last_errors = json.copy(errors)
  if self.options.on_errors then
    pcall(self.options.on_errors, errors)
  end
end

function Runtime:evaluator()
  local program, evaluator = self.program
  local results, mutations, resolving = {}, {}, {}
  for name, query in pairs(self.tools.queries) do
    results[name] = query.result
  end
  for name, work in pairs(self.tools.mutations) do
    mutations[name] = {
      status = work.status,
      data = work.data,
      error = work.error and work.error.message or NULL,
    }
  end
  local function result(name)
    if results[name] ~= nil then
      return results[name]
    end
    if mutations[name] then
      return mutations[name]
    end
    if resolving[name] then
      return NULL
    end
    resolving[name] = true
    local ctx = Evaluator.context(name)
    ctx.active[name] = true
    local value = evaluator:value(program.statements[name].value.args[3], ctx)
    resolving[name] = nil
    return present(value)
  end
  evaluator = Evaluator.new(self.library, program, json.copy(self.state), {
    functions = self.options.functions,
    collate = self.options.collate,
    tool_result = result,
  })
  return evaluator
end

function Runtime:retain_action_plans(previous_frame)
  if not next(self.action_plans) then
    return
  end
  local entry = self.program.entry
  local root = entry and self:evaluator():reference(entry, Evaluator.context(entry))
  for plan in pairs(self.action_plans) do
    local compatible = plan.epoch == self.epoch - 1
      and (not plan.guard or plan.guard(previous_frame.root, root))
    for name, work in pairs(plan.tools) do
      compatible = compatible and work == (self.tools.queries[name] or self.tools.mutations[name])
    end
    if compatible then
      plan.epoch = self.epoch
    end
  end
end

---Replace the program or load a streaming snapshot, keeping user-entered state.
---@param input string|OpenUIProgram
---@param source? string Original text for a finalized snapshot that will be patched later.
---@param patch? boolean Keep compatible in-flight actions when applying a patch.
---@return OpenUIFrame
function Runtime:load(input, source, patch)
  local previous_frame = self.frame
  local program = input
  if type(input) == "string" then
    self.source = input
    program = Parser.parse(input, self.library)
  else
    self.source = source
  end
  if self.program.final and not program.final then
    self.render_error = nil
    self.render_errors = {}
    self:publish_errors(json.array())
  end
  self.epoch = self.epoch + 1
  self.program, self.event_errors = program, {}
  self.tools:load(program)

  local defaults = {}
  local evaluator = Evaluator.new(self.library, program, defaults, {
    defaults = true,
    collate = self.options.collate,
  })
  for _, name in ipairs(program.order) do
    local statement = program.statements[name]
    if statement.kind == "state" then
      local ctx = Evaluator.context(name)
      ctx.active[name] = true
      defaults[name] = present(evaluator:value(statement.value, ctx))
    end
  end
  for name in pairs(program.state_names) do
    if defaults[name] == nil then
      defaults[name] = NULL
    end
  end
  -- A fence or content marker can remove declarations introduced during streaming.
  for name in pairs(self.provisional) do
    if defaults[name] == nil then
      self.state[name], self.provisional[name] = nil, nil
    end
  end
  self.defaults = defaults
  for name, value in pairs(defaults) do
    if
      not self.written[name]
      and (program.statements[name] or self.state[name] == nil or self.provisional[name])
    then
      if self.state[name] == nil and not program.final then
        self.provisional[name] = true
      end
      self.state[name] = json.copy(value)
    end
  end
  if program.final then
    self.provisional = {}
  end
  if patch and previous_frame then
    self:retain_action_plans(previous_frame)
  end
  return self:update()
end

function Runtime:apply_patch(patch)
  local source = self.source
  if not source then
    local parts = {}
    for i, name in ipairs(self.program.order) do
      parts[i] = self.program.statements[name].source
    end
    source = table.concat(parts, "\n")
  end
  local merged = editing.merge(source, patch, self.library)
  if merged == source then
    return self.frame
  end
  return self:load(merged, nil, true)
end

---Enable tool execution. Finalized programs run queries on start and later state changes.
function Runtime:start()
  self.tools.enabled = true
  return self:update()
end

---Invalidate in-flight callbacks and cancel host timers and calls where supported.
function Runtime:close()
  self.epoch = self.epoch + 1
  self.tools:close()
end

function Runtime:query_status(name)
  return self.tools:status(name)
end

function Runtime:tool_status(name)
  return self.tools:lifecycle(name)
end

---Refetch a failed query once, using its current arguments.
function Runtime:retry_tool(name)
  if
    not self.tools.queries[name]
    or self:tool_status(name) ~= "error"
    or not self.tools.enabled
    or not self.program.final
  then
    return false
  end
  self.tools:run(name, function() end)
  return true
end

function Runtime:update()
  self.tools:refresh()
  return self:render()
end

function Runtime:render()
  local program, evaluator = self.program, self:evaluator()
  local errors = json.array()
  for i, err in ipairs(program.errors) do
    errors[i] = err
  end
  local entry, root = program.entry
  if entry then
    local stmt = program.statements[entry]
    if stmt.kind == "value" then
      local value = evaluator:reference(entry, Evaluator.context(entry))
      if model.is(value, "element") then
        root = value
      end
    end
    if program.final and (not root or entry ~= "root") then
      local reported = false
      for _, err in ipairs(errors) do
        reported = reported or err.code == "no-root"
      end
      if entry ~= "root" and root then
        local err =
          model.diagnostic("parser", "no-root", "Using " .. entry .. " as the entry", entry)
        err.severity = "warning"
        errors[#errors + 1] = err
      elseif stmt.value.tag ~= "discard" and not reported then
        local tag = stmt.value.tag
        local origin = (tag == "literal" or tag == "ref") and "parser" or "runtime"
        errors[#errors + 1] = model.diagnostic(origin, "no-root", "Entry is not a component", entry)
      end
    end
  end
  for _, err in ipairs(evaluator.errors) do
    errors[#errors + 1] = err
  end
  self.tools:diagnostics(errors)
  for _, err in ipairs(self.event_errors) do
    errors[#errors + 1] = err
  end
  for _, err in ipairs(self.render_errors) do
    errors[#errors + 1] = err
  end

  local frame = {
    program = program,
    root = root,
    state = evaluator.state,
    errors = errors,
    evaluator = evaluator,
  }
  self.frame = frame
  local listeners = {}
  for i, subscription in ipairs(self.listeners) do
    listeners[i] = subscription
  end
  for _, subscription in ipairs(listeners) do
    if subscription.listener then
      pcall(subscription.listener, self.frame)
    end
  end
  if self.frame.program.final then
    self:publish_errors(self.frame.errors)
  end
  return self.frame
end

---Keep the last good view on failure. A renderer can also return element diagnostics.
function Runtime:render_view(renderer)
  if not self.frame then
    return nil
  end
  local frame = self.frame
  local previous = self.render_errors
  local ok, result, diagnostics = pcall(renderer, frame)
  if self.frame ~= frame then
    return self.last_view
  end

  self.render_error = nil
  if ok then
    self.last_view = result
    diagnostics = diagnostics or {}
  else
    self.render_error = model.diagnostic("runtime", "render-error", tostring(result))
    diagnostics = { self.render_error }
  end
  if not json.equal(previous, diagnostics) then
    self.render_errors = diagnostics
    local errors = json.array()
    for i = 1, #frame.errors - #previous do
      errors[i] = frame.errors[i]
    end
    for _, err in ipairs(diagnostics) do
      errors[#errors + 1] = err
    end
    self.frame = {
      program = frame.program,
      root = frame.root,
      state = frame.state,
      errors = errors,
      evaluator = frame.evaluator,
    }
    if frame.program.final then
      self:publish_errors(errors)
    end
  end
  return self.last_view
end

function Runtime:set_state(name, value)
  assert(
    type(name) == "string" and name:match("^%$[A-Za-z_][A-Za-z0-9_]*$"),
    "State keys must be $identifiers"
  )
  self.written[name], self.provisional[name] = true, nil
  self.state[name] = json.copy(present(value))
  return self:update()
end

function Runtime:reset_state(...)
  for i = 1, select("#", ...) do
    local name = select(i, ...)
    self.written[name], self.state[name] = nil, json.copy(present(self.defaults[name]))
  end
  return self:update()
end

function Runtime:read(value)
  if model.is(value, "binding") then
    return json.copy(present(self.state[value.name]))
  end
  return value
end

function Runtime:read_field(field, form)
  if model.is(field.value, "binding") then
    return self:read(field.value)
  end
  local fields = self.forms[form or NULL]
  local entry = fields and fields[field.name]
  if entry then
    return json.copy(entry.value)
  end
  return self:read(field.value)
end

function Runtime:write_field(field, value, form)
  value = present(value)
  local binding = model.is(field.value, "binding") and field.value
  if binding and binding.write then
    local evaluator = self:evaluator()
    value = present(evaluator:deferred(binding.write, { ["$value"] = value }))
    self.event_errors = evaluator.errors
  end
  local scope = form or NULL
  local errors = self.field_errors[scope] or {}
  errors[field.name] = validate_field(value, field.rules)
  self.field_errors[scope] = errors
  if binding then
    return self:set_state(binding.name, value)
  end
  local fields = self.forms[scope] or {}
  fields[field.name] = { value = json.copy(value), componentType = field.component_type }
  self.forms[scope] = fields
  return self:render()
end

function Runtime:validate_form(fields, form)
  local errors = {}
  for _, field in ipairs(fields) do
    errors[field.name] = validate_field(self:read_field(field, form), field.rules)
  end
  self.field_errors[form or NULL] = errors
  return not next(errors)
end

function Runtime:form_values()
  local result = {}
  for scope, fields in pairs(self.forms) do
    result[scope] = {}
    for name, field in pairs(fields) do
      result[scope][name] = json.copy(field.value)
    end
  end
  return result
end

function Runtime:emit(kind, message, params, form, controls)
  local handler = self.options.on_event
  if not handler then
    return
  end
  local fields = json.copy(self.forms[form or NULL] or {})
  for _, control in ipairs(controls) do
    if model.is(control.value, "binding") then
      if form then
        fields[control.name] =
          { value = self:read(control.value), componentType = control.component_type }
      end
    elseif control.value ~= nil and fields[control.name] == nil then
      fields[control.name] =
        { value = json.copy(control.value), componentType = control.component_type }
    end
  end
  local event = { type = kind, humanFriendlyMessage = message, params = json.copy(params) }
  if form then
    event.formName, event.formState = form, { [form] = fields }
  else
    event.formState = json.copy(self.state)
    for key, field in pairs(fields) do
      event.formState[key] = field
    end
  end
  local ok, err = pcall(handler, event)
  if not ok then
    self.event_errors[#self.event_errors + 1] =
      model.diagnostic("runtime", "runtime-error", tostring(err))
    self:render()
  end
end

---Dispatch an action plan. An async mutation pauses subsequent steps. The optional
---callback receives the final outcome. The return value is false on immediate failure.
function Runtime:dispatch(action, form, controls, done, owner)
  controls = controls or {}
  local plan
  local function finish(success)
    if plan then
      self.action_plans[plan] = nil
    end
    if done then
      done(success)
    end
    return success
  end
  if
    not self.program.final
    or type(action) ~= "table"
    or action == NULL
    or json.is_array(action)
  then
    return finish(false)
  end
  if #self.event_errors > 0 then
    self.event_errors = {}
    self:render()
  end
  if not model.is(action, "action") then
    if type(action.type) ~= "string" or self.library.actions[action.type] then
      return finish(false)
    end
    local params = json.kind(action.params) == "object" and json.copy(action.params) or {}
    if action.type == "open_url" then
      params.url = action.url or params.url
    end
    if action.type == "continue_conversation" and action.context ~= nil then
      params.context = action.context
    end
    self:emit(action.type, action.humanFriendlyMessage or "", params, form, controls)
    return finish(true)
  end
  plan = { epoch = self.epoch, tools = {} }
  for _, step in ipairs(action.steps) do
    if step.name == "Run" then
      local name = step.args[1]
      plan.tools[name] = self.tools.queries[name] or self.tools.mutations[name]
    end
  end
  if next(plan.tools) then
    if owner then
      plan.guard = interactions.action_guard(self.frame.root, owner, form, action)
    end
    self.action_plans[plan] = true
  end
  local i = 1
  local function advance(success)
    if not success then
      return finish(false)
    end
    while i <= #action.steps and self.epoch == plan.epoch do
      local step = action.steps[i]
      local name, args = step.name, step.args
      i = i + 1
      if name == "Set" then
        local value = args[2]
        if model.is(value, "deferred") then
          local evaluator = self:evaluator()
          value = evaluator:deferred(value)
          self.event_errors = evaluator.errors
        end
        self:set_state(args[1], value)
      elseif name == "Reset" then
        self:reset_state(unpack_args(args))
      elseif name == "Run" then
        local pending, result = false, nil
        self.tools:run(args[1], function(ok)
          if pending then
            advance(ok)
          else
            result = ok
          end
        end)
        if result == nil then
          pending = true
          return true
        end
        if not result then
          return finish(false)
        end
      elseif name == "ToAssistant" then
        self:emit("continue_conversation", args[1], { context = args[2] }, form, controls)
      elseif name == "OpenUrl" then
        self:emit("open_url", "", { url = args[1] }, form, controls)
      else
        self:emit(name, "", step.params or {}, form, controls)
      end
    end
    return finish(self.epoch == plan.epoch)
  end
  return advance(true)
end

return Runtime
