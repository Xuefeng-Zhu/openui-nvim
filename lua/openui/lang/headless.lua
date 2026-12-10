---Fixture-style input, click and tool replay through the native interaction API.
local interactions = require("openui.lang.interactions")
local json = require("openui.lang.json")
local Runtime = require("openui.lang.runtime")

local M = {}

function M.replay(program, library, steps, options)
  options = options or {}
  local events, calls, tools = json.array(), json.array(), {}
  local runtime = Runtime.new(library, {
    functions = options.functions,
    state = options.state,
    tools = tools,
    on_event = function(event)
      events[#events + 1] = event
    end,
  })
  local function register(step)
    tools[step.tool] = function(args)
      calls[#calls + 1] = { tool = step.tool, args = args }
      return json.copy(step.result)
    end
  end
  local i = 1
  while steps[i] and steps[i].tool do
    register(steps[i])
    i = i + 1
  end
  runtime:load(program)
  runtime:start()
  for j = i, #steps do
    local step = steps[j]
    if step.tool then
      register(step)
    elseif step.type then
      interactions.write(runtime, step.type[1], step.type[2])
    elseif step.click then
      interactions.click(runtime, step.click)
    else
      error("Unknown interaction: " .. json.encode(step))
    end
  end
  local result = { events = events, state = json.copy(runtime.state), tool_calls = calls }
  runtime:close()
  return result
end

return M
