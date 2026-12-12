local lang = require("openui.lang")
local json = require("openui.lang.json")

local cases = {}

function cases.invalid_custom_actions_do_not_send_the_button_label(library)
  local spec = json.copy(library.spec)
  spec.schema.actions.RecordNote = {
    params = {
      type = "object",
      properties = { text = { type = "string" }, format = { type = "string", default = "plain" } },
      required = { "text" },
    },
  }
  local custom = lang.LibrarySpec.from_table(spec, { RecordNote = { "text", "format" } })
  local events = {}
  local runtime = lang.Runtime.new(custom, {
    on_event = function(event)
      events[#events + 1] = event
    end,
  })
  local frame = runtime:load([[
root = Stack([badLiteral, unset, actionless])
badLiteral = Button("Save", @RecordNote("OK", 123))
unset = Button("Save", @RecordNote($missing))
actionless = Button("Send")
]])
  assert(#frame.errors == 1 and frame.errors[1].code == "type-mismatch")
  assert(lang.interactions.click(runtime, "badLiteral"))
  assert(lang.interactions.click(runtime, "unset"))
  assert(#events == 0)
  assert(lang.interactions.click(runtime, "actionless"))
  assert(#events == 1 and events[1].type == "continue_conversation")
  assert(events[1].humanFriendlyMessage == "Send")
end

function cases.empty_patch_preserves_source_and_frame(library)
  local source = '  # Keep this comment\r\nroot = Text("Original")\r\nspare = 42\r\n\r\n'
  local runtime = lang.Runtime.new(library)
  local frame = runtime:load(source)
  local epoch = runtime.epoch
  for _, patch in ipairs({ "", "There are no changes to make.", "# All done\n", "root = Text(" }) do
    assert(lang.merge(source, patch, library) == source)
    assert(runtime:apply_patch(patch) == frame)
    assert(runtime.source == source and runtime.epoch == epoch)
  end
end

function cases.patch_delete_then_reinsert_changes_fallback_entry(library)
  local runtime = lang.Runtime.new(library)
  local frame = runtime:load('a = Stack([Text("A")])\nb = Stack([Text("B")])')
  assert(frame.program.entry == "a")
  frame = runtime:apply_patch('a = null\na = Stack([Text("New A")])')
  assert(runtime.source == 'b = Stack([Text("B")])\na = Stack([Text("New A")])', runtime.source)
  assert(frame.program.entry == "b" and frame.root.props.children[1].props.text == "B")

  frame = runtime:apply_patch("root = Stack([a, b])\nroot = Stack([b])\nroot = Stack([a])")
  assert(runtime.source == 'a = Stack([Text("New A")])\nroot = Stack([a])', runtime.source)
  assert(frame.root.props.children[1].props.children[1].props.text == "New A")
end

function cases.patch_updates_only_pristine_defaults(library)
  local runtime = lang.Runtime.new(library, { state = { ["$restored"] = "persisted" } })
  runtime:load([[
$untouched = "old"
$typed = "old"
$restored = "old"
$reset = "old"
root = Text($untouched + "|" + $typed + "|" + $restored + "|" + $reset)
]])
  runtime:set_state("$typed", "user input")
  runtime:set_state("$reset", "discard me")
  assert(runtime:reset_state("$reset").state["$reset"] == "old")
  local frame = runtime:apply_patch([[
$untouched = "new"
$typed = "new"
$restored = "new"
$reset = "new"
]])
  assert(frame.root.props.text == "new|user input|persisted|new", frame.root.props.text)
  assert(runtime:reset_state("$typed", "$restored").root.props.text == "new|new|new|new")
  frame = runtime:apply_patch('$restored = "next"')
  assert(frame.root.props.text == "new|new|next|new")
end

function cases.throwing_observers_do_not_abort_delivery(library)
  local first, second, delivered_errors = 0, {}, {}
  local runtime = lang.Runtime.new(library, {
    on_errors = function(errors)
      delivered_errors[#delivered_errors + 1] = errors
      error("error observer failed")
    end,
  })
  local unsubscribe = runtime:subscribe(function()
    first = first + 1
    error("frame observer failed")
  end)
  runtime:subscribe(function(frame)
    second[#second + 1] = frame
  end)
  local frame = runtime:load('root = Stack([Text("first"), MadeUp()])')
  assert(first == 1 and second[1] == frame and #delivered_errors == 1)
  assert(frame.root.props.children[1].props.text == "first")
  assert(#delivered_errors[1] == 1 and delivered_errors[1][1].code == "unknown-component")
  unsubscribe()
  frame = runtime:apply_patch('root = Text("second")')
  assert(first == 1 and second[2] == frame and #delivered_errors == 2)
  assert(frame.root.props.text == "second" and #delivered_errors[2] == 0)
end

function cases.partial_frames_and_redefinitions(library)
  local stream = lang.StreamingParser.new(library)
  local runtime = lang.Runtime.new(library)
  local frame = runtime:load(stream:push('root = Stack([item])\nitem = Text("first")\n'))
  assert(frame.root.props.children[1].props.text == "first")
  frame = runtime:load(stream:push('item = Text("sec'))
  assert(frame.program.incomplete and frame.root.props.children[1].props.text == "first")
  frame = runtime:load(stream:push('ond")'))
  assert(not frame.program.incomplete and frame.root.props.children[1].props.text == "second")
  runtime:load(stream:finish())
  frame = runtime:load(stream:push('root = Stack([missing, Text("new")])'))
  assert(#frame.root.props.children == 1 and frame.root.props.children[1].props.text == "new")
end

function cases.late_fence_and_ternary_invalidate_the_prefix(library)
  local stream = lang.StreamingParser.new(library)
  stream:push('root = Stack([item])\nitem = Text("before")\nignored = 1')
  local fenced = '\n```openui\nroot = Text("fenced")\n```'
  local frame = lang.Runtime.new(library):load(stream:push(fenced))
  assert(frame.root.props.text == "fenced" and not frame.program.statements.item)

  stream = lang.StreamingParser.new(library)
  stream:push('root = Text("old")\n/')
  local frame2 =
    lang.Runtime.new(library):load(stream:push('/ continuation\n? Text("new") : Text("other")\n'))
  assert(frame2.root.props.text == "new")
end

function cases.marker_and_utf8_splits(library)
  local text = 'root = Text("old")]]>openui:content?library=test\r\n'
    .. 'root = Text("réservé 📝")\r\n]]>openui:context\r\nroot = Text("ignore")\r\n]]>openui:end'
  local batch = lang.parse(text, library)
  for i = 1, #text do
    local stream = lang.StreamingParser.new(library)
    stream:push(text:sub(1, i))
    stream:push(text:sub(i + 1))
    assert(json.equal(stream:finish(), batch), "marker or UTF-8 split at byte " .. i)
  end
  local frame = lang.Runtime.new(library):load(batch)
  assert(frame.root.props.text == "réservé 📝")
end

function cases.provisional_and_persisted_state(library)
  local stream = lang.StreamingParser.new(library)
  local runtime = lang.Runtime.new(library, { state = { ["$host"] = false } })
  runtime:load(stream:push('$name = "pr'))
  assert(runtime.state["$name"] == "pr")
  runtime:load(stream:push('istine"\n$edited = "part'))
  assert(runtime.state["$name"] == "pristine")
  runtime:set_state("$edited", "entered")
  runtime:load(stream:push('ial"\n$host = true\nroot = Text($name)'))
  runtime:load(stream:finish())
  assert(runtime.state["$edited"] == "entered" and runtime.state["$host"] == false)
  runtime:apply_patch('$name = null\n$edited = "new default"')
  assert(runtime.frame.root.props.text == "pristine" and runtime.state["$edited"] == "entered")
  runtime:reset_state("$name", "$edited")
  assert(runtime.state["$name"] == lang.null and runtime.state["$edited"] == "new default")
end

function cases.late_fence_preserves_user_writes(library)
  local stream = lang.StreamingParser.new(library)
  local runtime = lang.Runtime.new(library)
  runtime:load(stream:push('$x = "outside"\n$pristine = "outside"\nroot = Text($x)\n'))
  runtime:set_state("$x", "typed")
  runtime:load(stream:push("```openui-lang\n"))
  runtime:load(stream:push('root = Text("inside=[" + $x + $pristine + "]")\n```'))
  local frame = runtime:load(stream:finish())
  assert(frame.root.props.text == "inside=[typed]")
  assert(runtime.state["$x"] == "typed" and runtime.state["$pristine"] == lang.null)
end

function cases.late_fence_retains_an_edited_field_and_completed_patch_state(library)
  local stream = lang.StreamingParser.new(library)
  local runtime = lang.Runtime.new(library)
  runtime:load('$kept = "completed"\nroot = Text($kept)')
  local frame = runtime:apply_patch('$kept = null\nroot = Text("previous")')
  assert(not frame.program.statements["$kept"] and frame.state["$kept"] == "completed")

  runtime:load(stream:push([[
$draft = "outside"
$kept = "completed"
$pristine = "outside"
root = Input("draft", "Draft", $draft)
]]))
  lang.interactions.write(runtime, "root", "typed")
  assert(runtime.state["$draft"] == "typed" and runtime.state["$pristine"] == "outside")
  stream:push('```openui-lang\nroot = Button("Send")\n```')
  frame = runtime:load(stream:finish())
  assert(not frame.program.state_names["$draft"] and not frame.program.state_names["$kept"])
  assert(json.equal(frame.state, { ["$draft"] = "typed", ["$kept"] = "completed" }))
end

function cases.each_captures_deferred_state(library)
  local runtime = lang.Runtime.new(library)
  runtime:load([=[
root = Stack(@Each([{id: "a"}, {id: "b"}], "item", Button(item.id, @Set($selected, item.id))))
]=])
  local buttons = runtime.frame.root.props.children
  assert(#buttons == 2 and #runtime.program.unresolved == 0)
  assert(lang.interactions.activate(runtime, buttons[2]))
  assert(runtime.state["$selected"] == "b")
end

function cases.serialized_set_retains_ordinary_dependencies(library)
  local runtime = lang.Runtime.new(library)
  runtime:load([[
n = 2
root = Button("Set", @Set($x, n + 1))
]])
  runtime:load(lang.serialize(runtime.frame.root, library))
  assert(lang.interactions.click(runtime, "root"))
  assert(runtime.state["$x"] == 3)

  runtime:load([[
n = base + $delta
base = 2
root = Button("Set", Action([@Set($delta, 1), @Set($x, @Each([4, 5], "base", base + n))]))
]])
  runtime:load(lang.serialize(runtime.frame.root, library))
  assert(lang.interactions.click(runtime, "root"))
  assert(json.equal(runtime.state["$x"], json.array({ 9, 11 })))
end

function cases.inline_binding_evaluates_the_write_expression(library)
  local source = [=[
$name = "initial"
$value = "global"
prefix = "user:"
root = Stack([nameInput, mirror, Text($name)])
nameInput = Input("name", "Name", $name = prefix + $value)
mirror = Input("mirror", "Mirror", $name)
]=]
  local runtime = lang.Runtime.new(library)
  local frame = runtime:load(source)
  local children = frame.root.props.children
  assert(runtime:read(children[1].props.value) == "initial")
  frame = lang.interactions.write(runtime, "nameInput", "Ada")
  children = frame.root.props.children
  assert(frame.state["$name"] == "user:Ada" and frame.state["$value"] == "global")
  assert(runtime:read(children[2].props.value) == "user:Ada")
  assert(children[3].props.text == "user:Ada")

  local reparsed = lang.Runtime.new(library)
  reparsed:load(lang.serialize(frame.root, library))
  assert(lang.interactions.write(reparsed, "nameInput", "Lin").state["$name"] == "user:Lin")

  frame = runtime:load([=[
root = @First(@Each(["outside"], "$value", Input("name", "Name", $name = "user:" + $value)))
]=])
  reparsed:load(lang.serialize(frame.root, library))
  assert(lang.interactions.write(reparsed, "root", "Lin").state["$name"] == "user:Lin")
end

function cases.query_waits_and_discards_stale_work(library)
  local pending = {}
  local provider = {
    names = function()
      return { "parent", "child" }
    end,
    call = function(_, name, args, done)
      local request = { name = name, args = args, done = done }
      pending[#pending + 1] = request
      return function()
        request.cancelled = true
      end
    end,
  }
  local runtime = lang.Runtime.new(library, { tools = provider })
  local stream = lang.StreamingParser.new(library)
  runtime:start()
  runtime:load(stream:push([=[
$selection = "a"
root = Text(child.label)
child = Query("child", {id: parent.id}, {label: "waiting"})
parent = Query("parent", {requested: $selection}, {id: "default"})
]=]))
  assert(#pending == 0 and runtime.frame.root.props.text == "waiting")
  runtime:load(stream:finish())
  assert(#pending == 1 and pending[1].args.requested == "a")
  assert(runtime:query_status("parent").__openui_loading)
  runtime:set_state("$selection", "b")
  assert(#pending == 2 and pending[1].cancelled and pending[2].args.requested == "b")
  pending[1].done({ id = "obsolete" })
  assert(#pending == 2 and runtime.frame.root.props.text == "waiting")
  pending[2].done({ id = "b" })
  assert(#pending == 3 and pending[3].name == "child" and pending[3].args.id == "b")
  pending[3].done({ label = "B" })
  runtime:set_state("$selection", "c")
  assert(
    runtime.frame.root.props.text == "B" and runtime:query_status("parent").__openui_refetching
  )
  runtime:close()
  assert(pending[4].cancelled)
  pending[4].done({ id = "c" })
  assert(#pending == 4 and runtime.frame.root.props.text == "B")
end

function cases.identical_queries_share_in_flight_and_settled_results(library)
  local pending = {}
  local runtime = lang.Runtime.new(library, {
    tools = {
      names = function()
        return { "read" }
      end,
      call = function(_, _, args, done)
        local request = { args = args, done = done }
        pending[#pending + 1] = request
        return function()
          request.cancelled = true
        end
      end,
    },
  })
  runtime:start()
  runtime:load([[
root = Text(left.text + " / " + right.text)
$id = "shared"
left = Query("read", {id: $id, lang: "en"}, {text: "Left default"})
right = Query("read", {lang: "en", id: $id}, {text: "Right default"})
]])
  assert(#pending == 1 and pending[1].args.id == "shared")
  assert(runtime:query_status("left").__openui_loading)
  assert(runtime:query_status("right").__openui_loading)
  assert(runtime.frame.root.props.text == "Left default / Right default")

  pending[1].done(nil, "Unavailable")
  assert(#runtime.frame.errors == 2)
  assert(runtime.frame.errors[1].statementId == "left")
  assert(runtime.frame.errors[2].statementId == "right")
  assert(runtime:retry_tool("right") and #pending == 2)
  assert(runtime:tool_status("left") == "loading" and runtime:tool_status("right") == "loading")

  runtime:apply_patch('left = Query("read", {id: "changed", lang: "en"}, {text: "New default"})')
  assert(#pending == 3 and pending[3].args.id == "changed" and not pending[2].cancelled)
  pending[2].done({ text = "Shared result" })
  assert(runtime.frame.root.props.text == "New default / Shared result")
  pending[3].done({ text = "Changed result" })
  assert(runtime.frame.root.props.text == "Changed result / Shared result")

  runtime:apply_patch([[
root = Text(left.text + " / " + right.text + " / " + third.text)
third = Query("read", {id: $id, lang: "en"}, {text: "Third default"})
]])
  assert(#pending == 3 and #runtime.frame.errors == 0)
  assert(runtime.frame.root.props.text == "Changed result / Shared result / Shared result")

  runtime:set_state("$id", "another")
  assert(#pending == 4 and pending[4].args.id == "another")
  assert(runtime:query_status("right").__openui_refetching)
  assert(runtime:query_status("third").__openui_refetching)
  pending[4].done({ text = "New shared result" })
  assert(runtime.frame.root.props.text == "Changed result / New shared result / New shared result")
  runtime:close()
end

function cases.query_fetch_key_includes_state_dependencies(library)
  local calls = 0
  local runtime = lang.Runtime.new(library, {
    tools = {
      read = function()
        calls = calls + 1
        return calls
      end,
    },
  })
  runtime:start()
  runtime:load([[
root = Text("Calls: " + a + ", " + b + ", " + c)
$first = true
$second = true
a = Query("read", {constant: $first ? 1 : 1}, 0)
b = Query("read", {constant: $second ? 1 : 1}, 0)
c = Query("read", {constant: $first ? 1 : 1}, 0)
]])
  assert(calls == 2 and runtime.frame.root.props.text == "Calls: 1, 2, 1")
  runtime:close()
end

function cases.mutation_awaits_and_rejects_concurrency(library)
  local events, finish, results = {}, nil, {}
  local runtime = lang.Runtime.new(library, {
    on_event = function(event)
      events[#events + 1] = event
    end,
    tools = {
      names = function()
        return { "save" }
      end,
      call = function(_, _, _, done)
        finish = done
      end,
    },
  })
  runtime:load([=[
root = Stack([Button("Save", Action([@Run(save), @ToAssistant("Saved")])), Text(save.status)])
save = Mutation("save", {})
]=])
  runtime:start()
  local function result(ok)
    results[#results + 1] = ok
  end
  assert(lang.interactions.click(runtime, "root.0", result))
  assert(runtime.frame.root.props.children[2].props.text == "loading")
  assert(not lang.interactions.click(runtime, "root.0", result))
  assert(#results == 1 and results[1] == false and #events == 0)
  finish(nil, { code = "mcp-error", message = "offline" })
  assert(#results == 2 and results[2] == false and #events == 0)
  assert(runtime.frame.errors[1].code == "mcp-error")
  assert(lang.interactions.click(runtime, "root.0", result))
  finish(false)
  assert(#results == 3 and results[3] and events[1].humanFriendlyMessage == "Saved")
  assert(
    runtime.frame.root.props.children[2].props.text == "success" and #runtime.frame.errors == 0
  )
end

function cases.patch_preserves_only_compatible_mutation_plans(library)
  local source = [=[
root = Stack([title, saveButton, Text(save.status)])
title = Text("Before")
saveButton = @First(@Each(items, "item", Button("Save", Action([@Run(save), @Set($status, item), @ToAssistant("Saved")]))))
items = ["saved"]
save = Mutation("save", {})
$status = "unsaved"
]=]
  local patches = {
    { 'title = Text("After")', true },
    { "root = Stack([title, Text(save.status)])", false },
    {
      'saveButton = Button("Save", Action([@Run(save), @Set($status, "other"), @ToAssistant("Saved")]))',
      false,
    },
    { 'save = Mutation("save", {new: true})', false },
    { 'items = ["other"]', false },
  }
  for _, item in ipairs(patches) do
    local patch, continues = item[1], item[2]
    local events, results, calls, complete = {}, {}, 0, nil
    local runtime = lang.Runtime.new(library, {
      on_event = function(event)
        events[#events + 1] = event
      end,
      tools = {
        names = function()
          return { "save" }
        end,
        call = function(_, _, _, done)
          calls, complete = calls + 1, done
        end,
      },
    })
    runtime:load(source)
    runtime:start()
    assert(lang.interactions.click(runtime, "saveButton", function(ok)
      results[#results + 1] = ok
    end))
    runtime:apply_patch(patch)
    complete({ ok = true })
    complete({ ok = true })
    assert(calls == 1 and #results == 1 and results[1] == continues, patch)
    if continues then
      assert(runtime.frame.root.props.children[1].props.text == "After")
      assert(runtime.state["$status"] == "saved")
      assert(#events == 1 and events[1].humanFriendlyMessage == "Saved")
      assert(events[1].formState["$status"] == "saved")
    else
      assert(runtime.state["$status"] == "unsaved" and #events == 0, patch)
    end
    runtime:close()
  end
end

function cases.periodic_refresh(library)
  local count, timers = 0, {}
  local runtime = lang.Runtime.new(library, {
    tools = {
      read = function()
        count = count + 1
        return { text = tostring(count) }
      end,
    },
    schedule = function(seconds, callback)
      assert(seconds == 2)
      local timer = { tick = callback }
      timers[#timers + 1] = timer
      return function()
        timer.cancelled = true
      end
    end,
  })
  runtime:start()
  runtime:load('root = Text(data.text)\ndata = Query("read", {}, {text: "default"}, 2)')
  assert(runtime.frame.root.props.text == "1" and #timers == 1)
  timers[1].tick()
  assert(runtime.frame.root.props.text == "2" and #timers == 2)
  runtime:close()
  assert(timers[2].cancelled)
  timers[2].tick()
  assert(count == 2)
end

function cases.diagnostic_deduplication_and_render_recovery(library)
  local errors = {}
  local runtime = lang.Runtime.new(library, {
    on_errors = function(value)
      errors[#errors + 1] = value
    end,
  })
  runtime:load('root = Text("first")')
  assert(runtime:render_view(function()
    return "view"
  end) == "view")
  local function fail()
    error("render broke", 0)
  end
  assert(runtime:render_view(fail) == "view")
  assert(runtime:render_view(fail) == "view")
  assert(#errors == 1 and errors[1][1].code == "render-error")
  runtime:render_view(function()
    return "recovered"
  end)
  assert(#errors == 2 and #errors[2] == 0)
  runtime:load('root = $switch ? null : Text("light")')
  runtime:set_state("$switch", true)
  assert(#errors == 3 and errors[3][1].source == "runtime" and errors[3][1].code == "no-root")
  runtime:set_state("$switch", true)
  assert(#errors == 3)
  runtime:load(lang.StreamingParser.new(library):push('root = Text("next"'))
  assert(#errors == 4 and #errors[4] == 0)
end

function cases.validation_and_bundled_library()
  local library = lang.LibrarySpec.default()
  assert(#json.keys(library.components) == 84 and library.components.FollowUpItem)
  assert(library.components.Input.params[1].name == "name")
  assert(library.components.Input.bindable.value)
  assert(lang.validate_field("AB-12", { pattern = "^(AB|CD)-[0-9]{2,4}$" }) == nil)
  assert(lang.validate_field("BC-12", { pattern = "^(AB|CD)-[0-9]{2,4}$" }) == "Invalid format")
  assert(lang.validate_field("📝", { maxLength = 1 }) ~= nil)
  assert(lang.validate_field("https://[::1]:8080/a", { url = true }) == nil)
end

function cases.builtin_field_paths_and_validation_edges(library)
  local runtime = lang.Runtime.new(library)
  local frame = runtime:load([[
root = Text("matches " + @Count(@Filter(rows, "items.x", "contains", "a")) +
  ", index " + @Count(@Filter(rows, "items.0.x", "contains", "a")) +
  ", pluck " + rows[0].items.x[0] +
  ", sort " + @First(@Sort(rows, "items.x")).id +
  ", empty " + @Count(@Filter(rows, "items..x", "contains", "a")) +
  ", latin " + @First(@Sort(["z", "æ"], "")))
rows = [{id: "first", items: [{x: "z"}]}, {id: "second", items: [{x: "a"}]}]
]])
  assert(#frame.errors == 0, json.encode(frame.errors))
  assert(frame.root.props.text == "matches 0, index 1, pluck z, sort first, empty 0, latin æ")

  for _, char in ipairs({ "\u{a0}", "\u{2003}", "\u{2028}", "\u{202f}", "\u{feff}" }) do
    assert(lang.validate_field("user@" .. char .. "example.com", { email = true }))
    assert(lang.validate_field(char, { pattern = [[^\s$]] }) == nil)
    assert(lang.validate_field(char, { pattern = [[^\S$]] }))
  end
  assert(lang.validate_field("tést@example.com", { email = true }) == nil)
  assert(lang.validate_field("https://example.com:65535/", { url = true }) == nil)
  assert(lang.validate_field("https://[::1]:65535/", { url = true }) == nil)
  assert(lang.validate_field("https://example.com:65536/", { url = true }))
  assert(lang.validate_field("https://[::1]:99999/", { url = true }))
  assert(lang.validate_field("https://[::1]8080/", { url = true }))
end

local M = {}
function M.run(root)
  local suite = { name = "Language regressions", passed = 0, total = 0 }
  local library = lang.LibrarySpec.load(root .. "/library.json")
  for _, name in ipairs(json.keys(cases)) do
    suite.total = suite.total + 1
    local ok, err = xpcall(function()
      cases[name](library)
    end, debug.traceback)
    if ok then
      suite.passed = suite.passed + 1
    else
      io.stderr:write(name, "\n", err, "\n")
    end
  end
  return suite
end

return M
