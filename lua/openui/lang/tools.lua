---Host tool lifecycle, independent of a scheduler or editor event loop.
local Evaluator = require("openui.lang.evaluator")
local json = require("openui.lang.json")
local model = require("openui.lang.model")
local values = require("openui.lang.values")

local NULL = json.null
local Tools = {}
Tools.__index = Tools

---@class OpenUIToolProvider
---@field names fun(self: OpenUIToolProvider): string[]
---@field call fun(self: OpenUIToolProvider, name: string, args: table, done: fun(data: any, error: string|table|nil)): (fun())?

function Tools.new(runtime, provider, schedule)
  return setmetatable({
    runtime = runtime,
    provider = provider or {},
    schedule = schedule,
    queries = {},
    mutations = {},
    forced = {},
    enabled = false,
  }, Tools)
end

local function stop_timer(work)
  local timer = work.timer
  work.timer = nil
  if timer and timer.cancel then
    pcall(timer.cancel)
  end
end

local function cancel(work)
  local request = work.request
  work.request = nil
  if request and request.cancel then
    pcall(request.cancel)
  end
  if request and request.done then
    request.done(false)
  end
end

local function detach_query(name, query)
  stop_timer(query)
  local fetch = query.fetch
  query.fetch = nil
  if fetch then
    fetch.queries[name] = nil
    if not next(fetch.queries) then
      cancel(fetch)
    end
  end
end

function Tools:load(program)
  local queries, mutations = {}, {}
  for _, name in ipairs(program.order) do
    local stmt = program.statements[name]
    if stmt.kind == "query" then
      local previous = self.queries[name]
      if previous and json.equal(previous.expr, stmt.value) then
        queries[name] = previous
      else
        queries[name] = { expr = stmt.value }
      end
    elseif stmt.kind == "mutation" then
      local previous = self.mutations[name]
      if program.final and previous and json.equal(previous.expr, stmt.value) then
        mutations[name] = previous
      else
        mutations[name] = { expr = stmt.value, status = "idle", data = NULL }
      end
    end
  end
  local old_queries, old_mutations = self.queries, self.mutations
  self.program, self.queries, self.mutations, self.forced = program, queries, mutations, {}
  for name, work in pairs(old_queries) do
    if not program.final or queries[name] ~= work then
      detach_query(name, work)
      work.error, work.invocation_errors = nil, nil
    end
  end
  for name, work in pairs(old_mutations) do
    if mutations[name] ~= work then
      cancel(work)
    end
  end
end

function Tools:close()
  self.enabled = false
  for name, query in pairs(self.queries) do
    detach_query(name, query)
  end
  for _, work in pairs(self.mutations) do
    cancel(work)
    if work.status == "loading" then
      work.status = "idle"
    end
  end
end

function Tools:diagnostics(errors)
  for _, name in ipairs(self.program.order) do
    local work = self.queries[name] or self.mutations[name]
    if work then
      for _, err in ipairs(work.invocation_errors or {}) do
        errors[#errors + 1] = err
      end
      if work.error then
        errors[#errors + 1] = work.error
      end
    end
  end
end

function Tools:status(name)
  local work = self.queries[name]
  if not work then
    return nil
  end
  local pending = work.fetch and work.fetch.request ~= nil
  return {
    __openui_loading = pending == true and work.result == nil,
    __openui_refetching = pending == true and work.result ~= nil,
    __openui_errors = json.array(work.error and { work.error } or {}),
  }
end

---Status of a tool declaration for host UI. Queries may have retained data while loading.
function Tools:lifecycle(name)
  local work = self.queries[name]
  if work then
    if work.fetch and work.fetch.request then
      return "loading"
    end
    if work.error then
      return "error"
    end
    return work.result ~= nil and "success" or "idle"
  end
  work = self.mutations[name]
  return work and work.status
end

local function invocation(expr, name, evaluator)
  local ctx = Evaluator.context(name)
  local tool = values.string(evaluator:value(expr.args[1], ctx))
  local args = evaluator:value(expr.args[2], ctx)
  return tool, json.kind(args) == "object" and args or {}
end

local function diagnostic(kind, code, name, tool, message, hint)
  local err = model.diagnostic(kind, code, message, name, nil, nil, hint)
  err.toolName = tool
  return err
end

local function is_adapter(provider)
  return type(provider.names) == "function" and type(provider.call) == "function"
end

function Tools.available(provider)
  if provider and is_adapter(provider) then
    local ok, names = pcall(provider.names, provider)
    if not ok then
      return nil, tostring(names)
    end
    if type(names) ~= "table" then
      return nil, "Tool provider must return a list of names"
    end
    return names
  end
  local names = {}
  for key, fn in pairs(provider or {}) do
    if type(key) == "string" and type(fn) == "function" then
      names[#names + 1] = key
    end
  end
  table.sort(names)
  return names
end

function Tools:call(kind, name, tool, args, done)
  local provider = self.provider
  local names, names_error = Tools.available(provider)
  if not names then
    done(nil, diagnostic(kind, "tool-error", name, tool, names_error))
    return
  end
  local found = false
  for _, available in ipairs(names) do
    found = found or tool == available
  end
  if not found then
    local list = #names > 0 and table.concat(names, ", ") or "(none)"
    done(
      nil,
      diagnostic(
        kind,
        "tool-not-found",
        name,
        tool,
        "No tool named " .. tool,
        "Available tools: " .. list
      )
    )
    return
  end
  local function complete(data, err)
    if err ~= nil then
      local code, message = "tool-error", tostring(err)
      if type(err) == "table" then
        if err.code == "mcp-error" then
          code = err.code
        end
        message = tostring(err.message or code)
      end
      done(nil, diagnostic(kind, code, name, tool, message))
    else
      done(json.copy(Evaluator.present(data)), nil)
    end
  end
  if is_adapter(provider) then
    local called, stop = pcall(provider.call, provider, tool, json.copy(args), complete)
    if not called then
      complete(nil, stop)
    elseif type(stop) == "function" then
      return stop
    end
  else
    local called, data, err = pcall(provider[tool], json.copy(args))
    if called then
      complete(data, err)
    else
      complete(nil, data)
    end
  end
end

local function read_fetch(name, query, fetch)
  query.error = nil
  if fetch.error then
    query.error = json.copy(fetch.error)
    query.error.statementId = name
  end
  if fetch.result ~= nil then
    query.result = fetch.result
  end
end

function Tools:refresh_timer(name, query)
  local expr = query.expr.args[4]
  if not self.schedule or not expr then
    return
  end
  local evaluator = self.runtime:evaluator()
  local interval = values.number(evaluator:value(expr, Evaluator.context(name)))
  if interval > 0 and interval < math.huge then
    local timer = {}
    query.timer = timer
    timer.cancel = self.schedule(interval, function()
      if query.timer == timer and self.queries[name] == query then
        query.timer = nil
        self:refresh(name)
        self.runtime:render()
      end
    end)
  end
end

function Tools:fetch(name, fetch)
  local request = {}
  fetch.request = request
  for _, query in pairs(fetch.queries) do
    stop_timer(query)
  end
  local inputs = fetch.inputs
  local stop = self:call("query", name, inputs.tool, inputs.args, function(data, err)
    if fetch.request ~= request then
      return
    end
    fetch.request, fetch.error = nil, err
    if not err then
      fetch.result = data
    end
    for listener, query in pairs(fetch.queries) do
      read_fetch(listener, query, fetch)
    end
    for listener, query in pairs(fetch.queries) do
      self:refresh_timer(listener, query)
    end
    local refetch
    for listener in pairs(request.refetch or {}) do
      if fetch.queries[listener] then
        refetch = listener
        break
      end
    end
    if self.refreshing then
      if refetch then
        self.forced[refetch] = true
      end
      self.refresh_again = true
    else
      self:refresh(refetch)
      self.runtime:render()
    end
  end)
  if fetch.request == request then
    request.cancel = stop
  end
end

function Tools:attach_query(name, query, inputs)
  detach_query(name, query)
  local shared
  for _, other in pairs(self.queries) do
    local fetch = other.fetch
    if fetch and json.equal(inputs, fetch.inputs) then
      shared = fetch
      break
    end
  end
  local fetch = shared or { inputs = json.copy(inputs), queries = {} }
  fetch.queries[name], query.fetch = query, fetch
  read_fetch(name, query, fetch)
  if shared and not fetch.request then
    self:refresh_timer(name, query)
  end
  return fetch
end

function Tools:refresh(force)
  if not self.enabled or not self.program.final then
    return
  end
  if force then
    self.forced[force] = true
  end
  if self.refreshing then
    self.refresh_again = true
    return
  end
  self.refreshing = true
  repeat
    self.refresh_again = false
    local forced, program = self.forced, self.program
    self.forced = {}
    for _, name in ipairs(program.order) do
      if self.program ~= program or not self.enabled then
        break
      end
      local query = self.queries[name]
      if query then
        local blocked, deps = program.cyclic_queries[name], {}
        for dep in pairs(program.query_deps[name] or {}) do
          local upstream = self.queries[dep]
          local result = upstream.result
          if result == nil or upstream.error then
            blocked = true
          end
          deps[dep] = result
        end
        if blocked then
          detach_query(name, query)
          query.invocation_errors = nil
        else
          local evaluator = self.runtime:evaluator()
          local tool, args = invocation(query.expr, name, evaluator)
          query.invocation_errors = evaluator.errors
          local state = {}
          for key in pairs(program.state_reads[name] or {}) do
            state[key] = evaluator.state[key]
          end
          local inputs = { tool = tool, args = args, state = state, queries = deps }
          local fetch = query.fetch
          if not fetch or not json.equal(inputs, fetch.inputs) then
            fetch = self:attach_query(name, query, inputs)
          end
          if fetch.request then
            if forced[name] then
              fetch.request.refetch = fetch.request.refetch or {}
              fetch.request.refetch[name] = true
            end
          elseif forced[name] or (fetch.result == nil and not fetch.error) then
            self:fetch(name, fetch)
          end
        end
      end
    end
  until not self.refresh_again
  self.refreshing = false
end

function Tools:run(name, done)
  if not self.enabled or not self.program.final then
    return done(false)
  end
  if self.queries[name] then
    self:refresh(name)
    self.runtime:render()
    return done(true)
  end
  local work = self.mutations[name]
  if not work or work.request then
    return done(false)
  end
  local evaluator = self.runtime:evaluator()
  local tool, args = invocation(work.expr, name, evaluator)
  work.invocation_errors = evaluator.errors
  local request = { done = done }
  work.request, work.status, work.data, work.error = request, "loading", NULL, nil
  self.runtime:render()
  if work.request ~= request then
    return
  end
  local stop = self:call("mutation", name, tool, args, function(data, err)
    if work.request ~= request or self.mutations[name] ~= work then
      return
    end
    work.request, work.data, work.error = nil, Evaluator.present(data), err
    work.status = err and "error" or "success"
    self:refresh()
    self.runtime:render()
    done(err == nil)
  end)
  if work.request == request then
    request.cancel = stop
  end
end

return Tools
