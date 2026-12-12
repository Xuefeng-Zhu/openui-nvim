local lang = require("openui.lang")
local json = require("openui.lang.json")

local M = {}

local function same(actual, expected, label)
  assert(
    json.equal(actual, expected),
    ("%s\nexpected %s\nactual   %s"):format(label, json.encode(expected), json.encode(actual))
  )
end

local function count(map)
  local length = 0
  for _ in pairs(map) do
    length = length + 1
  end
  return length
end

local function claims(expected, actual)
  local remaining, ordered = {}, {}
  for i, item in ipairs(actual) do
    remaining[i] = item
  end
  for i, item in ipairs(expected) do
    ordered[i] = item
  end
  table.sort(ordered, function(a, b)
    return count(a) > count(b)
  end)
  for _, fields in ipairs(ordered) do
    local found
    for i, item in ipairs(remaining) do
      local matches = true
      for key, value in pairs(fields) do
        matches = matches and json.equal(item[key] == nil and json.null or item[key], value)
      end
      if matches then
        found = i
        break
      end
    end
    assert(
      found,
      "No matching diagnostic for " .. json.encode(fields) .. " in " .. json.encode(actual)
    )
    table.remove(remaining, found)
  end
end

local function set(list)
  local result = {}
  for _, item in ipairs(list) do
    result[item] = true
  end
  return result
end

local functions = {
  Upper = function(args)
    return (args.text or ""):upper()
  end,
}

local function program_summary(program, library, expected, editing)
  local runtime = lang.Runtime.new(library, { functions = functions })
  local frame = runtime:load(program)
  local actual = lang.summarize(frame, runtime)
  same(actual.root, expected.root, "root")
  same(set(actual.unresolved), set(expected.unresolved), "unresolved names")
  same(set(actual.orphans), set(expected.orphans), "orphans")
  same(actual.incomplete, expected.incomplete, "incomplete")
  assert(#actual.errors == #expected.errors, "error count: " .. json.encode(actual.errors))
  claims(expected.errors, actual.errors)
  claims(expected.errorObjects or {}, actual.errors)
  if expected.state then
    same(actual.state, expected.state, "state")
  end
  if editing then
    same(program.order, expected.statements, "statement order")
  end
  return frame
end

local function program_case(path, library)
  if path:match("/validation%.json$") then
    for _, item in ipairs(json.load(path).cases) do
      same(lang.validate_field(item.value, item.rules) == nil, item.valid, json.encode(item))
    end
    return
  end
  local dir = path:match("^(.*)/")
  local expected = json.load(path)
  local chunks = json.read(dir .. "/chunks.json")
  if chunks then
    chunks = json.decode(chunks)
    local stream = lang.StreamingParser.new(library)
    for _, chunk in ipairs(chunks) do
      stream:push(chunk)
    end
    local streamed, batch = stream:finish(), lang.parse(table.concat(chunks), library)
    assert(json.equal(streamed, batch), "streamed program differs from batch")
    program_summary(streamed, library, expected)
    program_summary(batch, library, expected)
    return
  end
  local source = assert(json.read(dir .. "/input.oui"))
  local patch = json.read(dir .. "/patch.oui")
  if patch then
    source = lang.merge(source, patch, library)
  end
  local frame = program_summary(lang.parse(source, library), library, expected, patch ~= nil)
  if dir:find("-roundtrip-", 1, true) then
    local runtime = lang.Runtime.new(library, { functions = functions })
    local serialized = lang.serialize(frame.root, library)
    local again = runtime:load(serialized)
    same(lang.summarize(again, runtime).root, expected.root, "round-trip: " .. serialized)
  end
end

local function interactions_case(path, library)
  local dir = path:match("^(.*)/")
  local fixture = json.load(path)
  local actual = lang.replay(
    assert(json.read(dir .. "/input.oui")),
    library,
    fixture.interactions,
    { functions = functions }
  )
  local expected = fixture.expected
  assert(#actual.events == #expected.events, "event count: " .. json.encode(actual.events))
  for i, event in ipairs(expected.events) do
    for key, value in pairs(event) do
      local got = actual.events[i][key]
      if got == nil then
        got = json.null
      end
      same(got, value, ("event %d %s"):format(i, key))
    end
  end
  for key, value in pairs(expected.state or {}) do
    same(actual.state[key], value, "state " .. key)
  end
  if expected.toolCalls then
    local calls = json.array()
    for i, call in ipairs(actual.tool_calls) do
      if not json.equal(call, actual.tool_calls[i - 1]) then
        calls[#calls + 1] = call
      end
    end
    same(calls, expected.toolCalls, "tool calls")
  end
end

local function split_replays(source, library, extra_chunks, interact, stride, check_batch)
  local function replay(chunks)
    local calls, events = json.array(), json.array()
    local runtime = lang.Runtime.new(library, {
      functions = functions,
      tools = {
        echo = function(args)
          calls[#calls + 1] = json.copy(args)
          return args
        end,
      },
      on_event = function(event)
        events[#events + 1] = event
      end,
    })
    runtime:start()
    if chunks then
      local stream = lang.StreamingParser.new(library)
      for _, chunk in ipairs(chunks) do
        runtime:load(stream:push(chunk))
      end
      local program = stream:finish()
      runtime:load(program)
      assert(stream:finish() == program, "finish is idempotent")
    else
      runtime:load(source)
    end
    local result = {
      root = lang.summarize(runtime.frame).root,
      state = json.copy(runtime.state),
      calls = calls,
      events = events,
    }
    if interact then
      interact(runtime)
    end
    runtime:close()
    return runtime.program, result
  end

  local batch, expected = replay()
  if check_batch then
    check_batch(expected)
  end
  local function check(chunks, label)
    local program, actual = replay(chunks)
    assert(json.equal(program, batch), "program mismatch " .. label)
    for _, key in ipairs({ "root", "state", "calls", "events" }) do
      same(actual[key], expected[key], key .. " mismatch " .. label)
    end
  end
  local splits = 0
  for offset = 0, #source, stride or 1 do
    check({ source:sub(1, offset), source:sub(offset + 1) }, ("at byte %d"):format(offset))
    splits = splits + 1
  end
  check(extra_chunks, "with multiple chunks")
  return splits + 1
end

local function byte_boundaries(path, library)
  local source = table.concat(json.load(path))
  local bytes = {}
  for i = 1, #source do
    bytes[i] = source:sub(i, i)
  end
  return split_replays(source, library, bytes)
end

local function late_fence(library, query)
  local outside = '$x = "outside"\nroot = TextContent($x)\n'
  local inside = query and 'root = TextContent("inside=[" + q.x + "]")\nq = Query("echo",{x:$x},{})'
    or 'root = TextContent("inside=[" + $x + "]")'
  local fenced = "```openui-lang\n" .. inside .. "\n```"
  return split_replays(outside .. fenced, library, { outside, fenced }, nil, nil, function(batch)
    same(batch.root.props.text, "inside=[]", "fenced root")
    same(batch.state, { ["$x"] = json.null }, "fenced state")
    same(batch.calls, query and json.array({ { x = json.null } }) or json.array(), "fenced calls")
  end)
end

local function late_fence_discards_unreferenced_default(library)
  local outside = '$draft = "outside"\nroot = TextContent("outside")\n'
  local fenced = '```openui-lang\nroot = Button("Send")\n```'
  local source = outside .. fenced
  assert(#source == 89)
  local function send(runtime)
    assert(lang.interactions.click(runtime, "root"))
  end
  return split_replays(source, library, { outside, fenced }, send, nil, function(batch)
    same(
      batch.events,
      json.array({
        {
          type = "continue_conversation",
          humanFriendlyMessage = "Send",
          params = {},
          formState = {},
        },
      }),
      "fenced send"
    )
  end)
end

local function signup(library)
  -- Published Syntax guide example.
  local source = [=[
root = Stack([title, form])
title = TextContent("Sign up", "large-heavy")
form = Form("signup", actions, [nameField, emailField])
nameField = FormControl("Name", Input("name", "Your name", "text", {required: true}))
emailField = FormControl("Email", Input("email", "you@example.com", "email", {required: true, email: true}))
actions = Buttons([submitBtn, cancelBtn], "row")
submitBtn = Button("Submit", @ToAssistant("Sign me up"), "primary")
cancelBtn = Button("Cancel", @ToAssistant("Cancel sign up"), "secondary")
]=]
  local lines = {}
  for line in source:gmatch("[^\n]+\n") do
    lines[#lines + 1] = line
  end
  local function submit(runtime)
    assert(not lang.interactions.click(runtime, "submitBtn"))
    lang.interactions.write(runtime, "nameField", "Ada")
    lang.interactions.write(runtime, "emailField", "ada@example.com")
    assert(lang.interactions.click(runtime, "submitBtn"))
  end
  return split_replays(source, library, lines, submit, math.ceil(#source / 32), function(batch)
    same(
      batch.events,
      json.array({
        {
          type = "continue_conversation",
          humanFriendlyMessage = "Sign me up",
          params = {},
          formName = "signup",
          formState = {
            signup = {
              name = { value = "Ada", componentType = "input" },
              email = { value = "ada@example.com", componentType = "input" },
            },
          },
        },
      }),
      "signup event"
    )
  end)
end

-- Compare the full inventory and raw bytes, including library metadata and README.
function M.fixture_integrity(local_root, upstream)
  local upstream_root = upstream .. "/spec/fixtures/1.0"
  local info = vim.uv.fs_stat(upstream_root)
  assert(info and info.type == "directory", "Official fixture directory missing: " .. upstream_root)
  local function files(root)
    local paths = {}
    for relative, kind in vim.fs.dir(root, { depth = math.huge }) do
      if kind == "file" then
        paths[#paths + 1] = relative
      end
    end
    table.sort(paths)
    return paths
  end
  local local_paths, upstream_paths = files(local_root), files(upstream_root)
  assert(vim.deep_equal(local_paths, upstream_paths), "Official fixture file inventory differs")
  for _, path in ipairs(upstream_paths) do
    local expected = assert(json.read(upstream_root .. "/" .. path))
    local actual = assert(json.read(local_root .. "/" .. path))
    assert(actual == expected, "Official fixture bytes differ: " .. path)
  end
  return { name = "Official fixture integrity", passed = #upstream_paths, total = #upstream_paths }
end

function M.run(root)
  local library = lang.LibrarySpec.load(root .. "/library.json")
  local suites = {
    { name = "Level 1 programs", passed = 0, total = 0 },
    { name = "Level 2 interactions", passed = 0, total = 0 },
    { name = "Streaming split replays", passed = 0, total = 0 },
  }
  local splits = 0
  local function check(suite, label, run, input)
    suite.total = suite.total + 1
    local ok, result = xpcall(function()
      return run(input, library)
    end, debug.traceback)
    if ok then
      suite.passed = suite.passed + 1
      if suite == suites[3] then
        splits = splits + result
      end
    else
      io.stderr:write(label, "\n", result, "\n")
    end
  end
  local files
  if rawget(_G, "vim") then
    files = vim.fn.glob(root .. "/*/*/*.json", false, true)
  else
    -- Standalone Lua has no directory API. Only the test discovery uses find.
    local quoted = "'" .. root:gsub("'", "'\\''") .. "'"
    local pipe = assert(io.popen("find " .. quoted .. " -type f -name '*.json'"))
    files = {}
    for path in pipe:lines() do
      files[#files + 1] = path
    end
    assert(pipe:close())
  end
  table.sort(files)
  for _, file in ipairs(files) do
    local label = file:sub(#root + 2)
    if file:match("/expected%.json$") or file:match("/validation%.json$") then
      check(suites[1], label, program_case, file)
    elseif file:match("/interactions%.json$") then
      check(suites[2], label, interactions_case, file)
    elseif file:match("/chunks%.json$") then
      check(suites[3], label, byte_boundaries, file)
    end
  end
  assert(
    suites[1].total == 59 and suites[2].total == 12 and suites[3].total == 4,
    "unexpected fixture inventory"
  )
  local default = lang.LibrarySpec.default()
  check(suites[3], "late fence", function()
    return late_fence(default, false)
  end)
  check(suites[3], "late fence with query", function()
    return late_fence(default, true)
  end)
  check(suites[3], "late fence discards an unreferenced default", function()
    return late_fence_discards_unreferenced_default(default)
  end)
  check(suites[3], "published sign-up form", function()
    return signup(default)
  end)
  print(("Streaming chunkings checked: %d"):format(splits))
  return suites
end

return M
