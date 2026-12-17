local api = vim.api
local buffer = require("openui.render.extmarks")
local chat = require("openui.chat")
local json = require("openui.lang.json")
local lang = require("openui.lang")
local llm = require("openui.llm")
local View = require("openui.render")
local M = {}

local function equal(actual, expected)
  assert(
    json.equal(actual, expected),
    ("expected %s\nactual   %s"):format(json.encode(expected), json.encode(actual))
  )
end

local function lines(view)
  assert(not view.runtime.render_error, vim.inspect(view.runtime.render_error))
  return api.nvim_buf_get_lines(view.buf, 0, -1, false)
end

local function content(view)
  return table.concat(lines(view), "\n")
end

local function key(keys)
  api.nvim_feedkeys(vim.keycode(keys), "xt", false)
end

local function focus(view, name)
  for i, control in ipairs(view.controls) do
    if control.key:match("/" .. name .. "#%d+$") then
      assert(view:focus_control(i))
      return
    end
  end
  error("No rendered control " .. name)
end

local function marks(view)
  return api.nvim_buf_get_extmarks(view.buf, buffer.ns, 0, -1, { details = true })
end

local function snapshot(root)
  local rt = lang.Runtime.new()
  rt:load(assert(json.read(root .. "/../render.openui")))
  local view = View.new(rt, { window = false })
  equal(lines(view), {
    "╭──────────────────╮",
    "│ Status           │",
    "│ Example          │",
    "│ Ready and stable │",
    "│ [ Continue ]     │",
    "╰──────────────────╯",
    "",
    "0 diagnostics",
  })
  local positions = {}
  for _, mark in ipairs(marks(view)) do
    if mark[2] < 6 and mark[4].hl_group and mark[4].hl_group ~= "OpenUIBorder" then
      positions[#positions + 1] = { mark[2], mark[3], mark[4].end_col, mark[4].hl_group }
    end
  end
  equal(positions, {
    { 1, 4, 10, "OpenUIHeading" },
    { 2, 4, 11, "OpenUIMuted" },
    { 3, 4, 9, "OpenUIBold" },
    { 3, 14, 20, "OpenUICode" },
    { 4, 4, 16, "OpenUIButton" },
  })
  for name in pairs(rt.library.components) do
    assert(require("openui.render.components").handlers[name], "Missing renderer for " .. name)
  end
  view:close()
end

local function container_rows(source, max_width)
  local runtime = lang.Runtime.new()
  runtime:load("root = " .. source)
  local view = View.new(runtime, { window = false, max_width = max_width })
  local rows = lines(view)
  view:close()
  equal(#runtime.frame.errors, 0)
  table.remove(rows)
  table.remove(rows)
  return rows
end

local function layout_columns(rows, text)
  for y, row in ipairs(rows) do
    local first = row:find(text, 1, true)
    if first then
      return { y, vim.fn.strdisplaywidth(row:sub(1, first - 1)) }
    end
  end
  error("Missing " .. text .. " in " .. vim.inspect(rows))
end

local function generic_children_omit_plain_data()
  equal(container_rows('Stack([{note: "data"}, false, 0, "ok", null], "column", "none")', 40), {
    "╭───────╮",
    "│ false │",
    "│ 0     │",
    "│ ok    │",
    "╰───────╯",
  })
end

local function stack_and_card_layout()
  local children = '[TextContent("A"), TextContent("B")]'
  for _, container in ipairs({
    { name = "Stack", variant = "", width = 34, top = 1, left = 2 },
    { name = "Card", variant = ', "clear"', width = 30, top = 0, left = 0 },
  }) do
    local function render(items, args)
      return container_rows(
        container.name .. "(" .. items .. container.variant .. ", " .. args .. ")",
        container.width
      )
    end
    for justify, columns in pairs({
      start = { 0, 3 },
      center = { 12, 15 },
      ["end"] = { 24, 27 },
      between = { 0, 27 },
      around = { 6, 21 },
      evenly = { 8, 19 },
    }) do
      local rows = render(children, ('"row", "l", "start", "%s"'):format(justify))
      equal(layout_columns(rows, "A"), { 1 + container.top, columns[1] + container.left })
      equal(layout_columns(rows, "B"), { 1 + container.top, columns[2] + container.left })
      local column = render(children, ('"column", "l", "start", "%s"'):format(justify))
      equal(layout_columns(column, "B"), { 3 + container.top, container.left })
    end
    for align, position in pairs({
      start = { 0, 0 },
      center = { 1, 13 },
      ["end"] = { 2, 27 },
      stretch = { 0, 0 },
      baseline = { 0, 0 },
    }) do
      local row = render(
        '[TextContent("A\\nB\\nC"), TextContent("R")]',
        ('"row", "none", "%s"'):format(align)
      )
      equal(layout_columns(row, "R"), { 1 + container.top + position[1], 1 + container.left })
      local column = render(children, ('"column", "2xl", "%s"'):format(align))
      equal(layout_columns(column, "B"), { 4 + container.top, container.left + position[2] })
      if align == "stretch" then
        equal(vim.fn.strdisplaywidth(column[1 + container.top]), container.width - 2)
      end
    end
  end
end

local function container_wrapping_and_boxes()
  local children = '[TextContent("AAAAAAA"), TextContent("BBBBBBB"), TextContent("CCCCCCC")]'
  local props = ', "row", "l", "start", "between", true)'
  local stack = container_rows("Stack(" .. children .. props, 24)
  local card = container_rows("Card(" .. children .. ', "card"' .. props, 24)
  equal(layout_columns(stack, "BBBBBBB"), { 2, 11 })
  equal(layout_columns(card, "BBBBBBB"), { 2, 13 })
  equal(layout_columns(card, "CCCCCCC"), { 4, 2 })
  local nowrap = container_rows("Stack(" .. children .. ', "row", "l")', 24)
  equal(layout_columns(nowrap, "C")[1], 2)

  local baseline = container_rows(
    'Stack([Card([TextContent("A")]), TextContent("B")], "row", "none", "baseline")',
    24
  )
  equal(layout_columns(baseline, "A")[1], 3)
  equal(layout_columns(baseline, "B")[1], 3)

  local stretched_row = container_rows(
    'Stack([Card([TextContent("A")]), TextContent("B\\nC\\nD\\nE")], "row", "none", "stretch")',
    24
  )
  equal(layout_columns(stretched_row, "╰"), { 5, 2 })
  local stretched_column =
    container_rows('Stack([Card([TextContent("A")])], "column", "none", "stretch")', 24)
  equal(layout_columns(stretched_column, "╮ │"), { 2, 19 })
end

local function aligned_control()
  local events = {}
  local runtime = lang.Runtime.new(nil, {
    on_event = function(event)
      events[#events + 1] = event
    end,
  })
  runtime:load([[
root = Stack([TextContent("X\n界"), go], "row", "none", "end", "end")
go = Button("OK", @ToAssistant("Aligned"))
]])
  local view = View.new(runtime, { max_width = 32 })
  focus(view, "go")
  local cursor = api.nvim_win_get_cursor(view.win)
  equal(cursor[1], 3)
  local row = lines(view)[cursor[1]]
  equal(row:sub(cursor[2] + 1, cursor[2] + 6), "[ OK ]")
  equal(vim.fn.strdisplaywidth(row:sub(1, cursor[2])), 22)
  key("<CR>")
  equal(#events, 1)
  equal(events[1].humanFriendlyMessage, "Aligned")
  view:close()
end

local function interaction(root, path)
  local directory = root .. "/" .. path
  local fixture = json.load(directory .. "/interactions.json")
  local events = {}
  local runtime = lang.Runtime.new(lang.LibrarySpec.load(root .. "/library.json"), {
    on_event = function(event)
      events[#events + 1] = event
    end,
  })
  runtime:load(assert(json.read(directory .. "/input.oui")))
  local view = View.new(runtime)
  for _, step in ipairs(fixture.interactions) do
    if step.type then
      local name, value = unpack(step.type)
      focus(view, name)
      local input = vim.ui.input
      vim.ui.input = function(_, callback)
        callback(value)
      end
      local ok, err = pcall(key, "<CR>")
      vim.ui.input = input
      assert(ok, err)
    else
      focus(view, step.click)
      key("<CR>")
    end
    view:refresh()
  end
  equal(#events, #fixture.expected.events)
  for i, expected in ipairs(fixture.expected.events) do
    for name, value in pairs(expected) do
      equal(events[i][name], value)
    end
  end
  for name, value in pairs(fixture.expected.state or {}) do
    equal(runtime.state[name], value)
  end
  if path:match("binding") then
    assert(content(view):find("You typed: late", 1, true))
  end
  key("q")
  assert(view.closed)
end

local function validation()
  local events = {}
  local rt = lang.Runtime.new(nil, {
    on_event = function(event)
      events[#events + 1] = event
    end,
  })
  rt:load([[
root = Form("contact", Buttons([send]), [FormControl("Email", email)])
email = Input("email", "Email", "email", {required: true, email: true})
send = Button("Send", @ToAssistant("Send"))
]])
  local view = View.new(rt)
  key("<CR>")
  equal(view.focus, 1)
  key("<Tab>")
  equal(view.focus, 2)
  key("<CR>")
  view:refresh()
  assert(content(view):find("This field is required", 1, true))
  equal(#events, 0)
  key("<S-Tab>")
  equal(view.focus, 1)
  local previous = vim.ui.input
  vim.ui.input = function(_, callback)
    callback("a@b.co")
  end
  local ok, err = pcall(key, "<CR>")
  vim.ui.input = previous
  assert(ok, err)
  assert(not content(view):find("This field is required", 1, true))
  key("<Tab><CR>")
  equal(events[1].formState.contact.email.value, "a@b.co")
  key("<Esc>")
  assert(view.closed)
end

local function validation_gates_primary_submissions()
  local events, mutations = {}, 0
  local runtime = lang.Runtime.new(nil, {
    on_event = function(event)
      events[#events + 1] = event
    end,
    tools = {
      save = function()
        mutations = mutations + 1
        return {}
      end,
    },
  })
  runtime:load([[
$changed = false
root = Stack([form, Input("page", "", "text", {required: true}, ""), help])
form = Form("contact", Buttons([send, cancel, set, reset, save]), [FormControl("Name", name)])
name = Input("name", "", "text", {required: true}, "")
send = Button("Send", @ToAssistant("Send"))
cancel = Button("Cancel", Action([@Set($changed, true), @ToAssistant("Cancel")]), "secondary")
set = Button("Set", @Set($changed, true))
reset = Button("Reset", @Reset($changed))
save = Button("Save", @Run(write))
write = Mutation("save", {})
help = Button("Help", @ToAssistant("Help"))
]])
  runtime:start()
  local view = View.new(runtime)
  local ok, err = xpcall(function()
    local function click(id)
      focus(view, id)
      key("<CR>")
    end
    click("send")
    click("save")
    equal(#events, 0)
    equal(mutations, 0)
    assert(content(view):find("This field is required", 1, true))
    click("cancel")
    equal(events[1].humanFriendlyMessage, "Cancel")
    equal(events[1].formState.contact.name.value, "")
    equal(runtime.state["$changed"], true)
    click("reset")
    equal(runtime.state["$changed"], false)
    click("set")
    equal(runtime.state["$changed"], true)
    click("help")
    equal(events[2].humanFriendlyMessage, "Help")
    equal(events[2].formState.page.value, "")
    lang.interactions.write(runtime, "name", "Alex")
    click("send")
    click("save")
    equal(events[3].formState.contact.name.value, "Alex")
    equal(mutations, 1)
  end, debug.traceback)
  view:close()
  runtime:close()
  assert(ok, err)
end

local function required_checkbox_group()
  local events = {}
  local runtime = lang.Runtime.new(nil, {
    on_event = function(event)
      events[#events + 1] = event
    end,
  })
  runtime:load([[
root = Form("choices", Buttons([submit]), [FormControl("Choices", group)])
group = CheckBoxGroup("choices", [CheckBoxItem("A", "", "a")], {required: true})
submit = Button("Submit", @ToAssistant("Submit"))
]])
  local view = View.new(runtime)
  local ok, err = xpcall(function()
    local function submit()
      focus(view, "submit")
      key("<CR>")
    end
    local function toggle()
      for i, control in ipairs(view.controls) do
        if control.key:match("/a#%d+$") then
          assert(view:focus_control(i))
          key("<CR>")
          return
        end
      end
      error("Checkbox A did not render")
    end
    submit()
    equal(#events, 0)
    assert(content(view):find("At least one option is required", 1, true))
    toggle()
    submit()
    equal(#events, 1)
    equal(events[1].formState.choices.choices.value, { a = true })
    toggle()
    submit()
    equal(#events, 1)
    assert(content(view):find("At least one option is required", 1, true))
  end, debug.traceback)
  view:close()
  assert(ok, err)
end

local function all_validation_rules()
  local events = {}
  local runtime = lang.Runtime.new(nil, {
    on_event = function(event)
      events[#events + 1] = event
    end,
  })
  local cases = {
    { "required", true, "", "ok" },
    { "email", true, "invalid", "a@b.co" },
    { "url", true, "openui.com", "https://openui.com" },
    { "numeric", true, "not a number", "1" },
    { "min", 5, "4", "5" },
    { "max", 5, "6", "5" },
    { "minLength", 3, "ab", "abc" },
    { "maxLength", 3, "abcd", "abc" },
    { "pattern", "^AB$", "ab", "AB" },
  }
  local declarations, fields = {}, {}
  for i, case in ipairs(cases) do
    local rule, argument, invalid = unpack(case)
    local id = "field" .. i
    fields[i] = ('FormControl("%s", %s)'):format(rule, id)
    declarations[i] = ('%s = Input("%s", "", "text", {%s: %s}, %s)'):format(
      id,
      rule,
      rule,
      json.encode(argument),
      json.encode(invalid)
    )
  end
  local source = ('root = Form("fields", Buttons([send]), [%s])\n'):format(
    table.concat(fields, ", ")
  ) .. 'send = Button("Send", @ToAssistant("Submit"))\n' .. table.concat(declarations, "\n")
  runtime:load(source)
  local view = View.new(runtime)
  focus(view, "send")
  key("<CR>")
  equal(#events, 0)
  local _, errors = content(view):gsub("Error: ", "")
  equal(errors, #cases)
  local input = vim.ui.input
  local ok, err = xpcall(function()
    for i, case in ipairs(cases) do
      vim.ui.input = function(_, callback)
        callback(case[4])
      end
      focus(view, "field" .. i)
      key("<CR>")
    end
  end, debug.traceback)
  vim.ui.input = input
  assert(ok, err)
  assert(not content(view):find("Error: ", 1, true))
  focus(view, "send")
  key("<CR>")
  equal(#events, 1)
  view:close()
end

local function url_and_pattern_validation()
  -- Expected results from the pinned Lang Core validate/parseStructuredRules.
  local cases = {
    { "https://999.999.999.999", { url = true }, false },
    { "https://1.2.3.256/", { url = true }, false },
    { "https://1.2.3.example/", { url = true }, true },
    { "https://example.123/", { url = true }, false },
    { "https://0x7f.1./", { url = true }, true },
    { "https://09.0.0.1/", { url = true }, false },
    { "https://[abc:def]/", { url = true }, false },
    { "https://[:::1]/", { url = true }, false },
    { "https://[2001:db8:0:0:0:0:2:1]/", { url = true }, true },
    { "https://[::ffff:192.0.2.1]/", { url = true }, true },
    { "https://[::ffff:192.000.2.1]/", { url = true }, false },
    { "https://[fe80::1%25eth0]/", { url = true }, false },
    { "mailto:user@example.org", { url = true }, true },
    { "😀", { pattern = "^.$" }, false },
    { "😀", { pattern = "^..$" }, true },
    { "😀", { pattern = "^😀$" }, true },
    { "😀", { pattern = [[^\uD83D\uDE00$]] }, true },
    { "😀😀", { pattern = "^😀+$" }, false },
    { "é", { pattern = "^.$" }, true },
  }
  local submissions = 0
  local runtime = lang.Runtime.new(nil, {
    on_event = function()
      submissions = submissions + 1
    end,
  })
  runtime:load([[
root = Form("check", Buttons([send]), [FormControl("Value", field)])
field = Input("value", "")
send = Button("Submit")
]])
  local view = View.new(runtime)
  local input = vim.ui.input
  local ok, err = xpcall(function()
    for _, case in ipairs(cases) do
      local value, rules, valid = unpack(case)
      runtime:apply_patch('field = Input("value", "", "text", ' .. json.encode(rules) .. ")")
      vim.ui.input = function(_, callback)
        callback(value)
      end
      focus(view, "field")
      key("<CR>")
      local before = submissions
      focus(view, "send")
      key("<CR>")
      assert((submissions > before) == valid, json.encode(case))
      assert((content(view):find("Error: ", 1, true) == nil) == valid, json.encode(case))
    end
  end, debug.traceback)
  vim.ui.input = input
  view:close()
  assert(ok, err)
end

local function accessibility()
  local truecolor = vim.o.termguicolors
  vim.o.termguicolors = false
  local runtime = lang.Runtime.new()
  runtime:load([[
root = Card([warning, photo, field, button])
warning = Callout("warning", "Review", "Confirm the values")
photo = ImageBlock("https://example.com/station.png", "Weather station")
field = FormControl("Contact address", Input("email", "Enter address"))
button = Button("Save")
]])
  local view = View.new(runtime)
  key("<Tab>")
  equal(view.controls[view.focus].label, "Contact address, empty")
  local focused = api.nvim_buf_get_extmarks(view.buf, buffer.focus_ns, 0, -1, { details = true })
  assert(#focused > 0)
  for _, mark in ipairs(focused) do
    equal(mark[4].hl_group, "OpenUIFocus")
    assert(mark[4].end_col > mark[3])
    assert(not mark[4].virt_text, "Focus must not shift the card border")
  end
  key("<S-Tab>")
  equal(view.controls[view.focus].label, "Save")
  vim.cmd.OpenUIDescribe()
  local description = table.concat(api.nvim_buf_get_lines(0, 0, -1, false), "\n")
  for _, label in ipairs({
    "Focused: Save",
    "Contact address, empty",
    "Warning: Review",
    "Weather station",
  }) do
    assert(description:find(label, 1, true), description)
  end
  assert(not description:find("╭", 1, true))
  assert(not vim.o.termguicolors)
  key("q")
  view:close()
  vim.o.termguicolors = truecolor
end

local function scalar_children()
  local runtime, parser = lang.Runtime.new(), lang.StreamingParser.new()
  runtime:load(
    parser:push('root = Stack(["badge", null, [42, missing, false], TextContent("tail")])')
  )
  local view = View.new(runtime, { window = false })
  local output = content(view)
  view:close()
  assert(output:match("badge.-42.-false.-tail"), output)
end

local function nullable_list(source, prop, expected, visible)
  local runtime, parser = lang.Runtime.new(), lang.StreamingParser.new()
  runtime:load(parser:push('root = Stack([block,TextContent("OK")])\nblock = ' .. source))
  local view = View.new(runtime)
  local function check()
    local output = content(view)
    assert(output:match(visible .. ".-OK"), output)
    equal(#runtime.frame.errors, 0)
    local block = lang.interactions.find(runtime.frame.root, "block")
    equal(block.props[prop], expected)
  end
  local select = vim.ui.select
  local ok, err = xpcall(function()
    check()
    runtime:load(parser:finish())
    view:refresh()
    check()
    if prop == "defaultValue" then
      equal(#view.controls, 2)
      vim.ui.select = function(items, _, done)
        done(items[4])
      end
      focus(view, "block/2")
      key("<CR>")
      local field = lang.interactions.fields(runtime.frame.root)[1]
      equal(runtime:read_field(field), { 1, json.null, 4 })
      assert(content(view):match("1 / 10.-4 / 10"))
    end
  end, debug.traceback)
  vim.ui.select = select
  view:close()
  assert(ok, err)
end

local function streaming()
  local runtime, parser = lang.Runtime.new(), lang.StreamingParser.new()
  runtime:load(parser:push([[
root = Stack([headline, missing, tail])
headline = TextContent("Headline", "large-heavy")
tail = TextContent("Tail", "small")
]]))
  local view = View.new(runtime, { max_height = 3 })
  local function mark_id(highlight)
    for _, mark in ipairs(marks(view)) do
      if mark[4].hl_group == highlight then
        return mark[1], mark[2]
      end
    end
  end
  local before, row = mark_id("OpenUIMuted")
  assert(before and not content(view):find("…", 1, true))
  api.nvim_win_set_cursor(view.win, { row + 1, 4 })
  local cursor_line = api.nvim_win_get_cursor(view.win)[1]
  runtime:load(parser:push('missing = TextContent("New\\nLine")\n'))
  assert(not content(view):find("New", 1, true), "painted before throttle")
  assert(vim.wait(400, function()
    return content(view):find("New", 1, true) ~= nil
  end, 10))
  local after, moved = mark_id("OpenUIMuted")
  equal(after, before)
  equal(moved, row + 2)
  equal(api.nvim_win_get_cursor(view.win), { cursor_line + 2, 4 })
  assert(not content(view):find("…", 1, true))
  runtime:load(parser:finish())
  view:refresh()
  assert(runtime.program.final)
  view:close()
end

local function streaming_state_submission()
  local preamble = [[
root = Stack([send, tail])
send = Button("Send", @ToAssistant("Send"))
$kept = "default"
]]
  local name = "$dishes"
  local cases = {
    { before = "tail = TextContent(", after = ")" },
    {
      before = 'tail = Button("Set", @Set(',
      after = ', "Changed"))',
      click = true,
      dishes = "Changed",
    },
    {
      before = 'tail = Button("Copy", @Set($kept, ',
      after = "))",
      click = true,
      kept = "Soup",
    },
    {
      before = 'tail = Button("Reset", @Reset(',
      after = "))",
      click = true,
      preset = "Entered",
    },
    {
      -- A state-shaped object key is not an earlier read of the partial token.
      before = 'tail = TextContent({$d: "key"}.d == "other" ? "unused" : ',
      after = ")",
    },
    {
      before = 'tail = Input("dishes", "Dishes", "text", null, ',
      after = ")",
      field = true,
    },
    {
      declared = '$d = "Short name"\n',
      before = 'tail = Input("dishes", "Dishes", "text", null, ',
      after = ")",
      field = true,
    },
  }
  for _, case in ipairs(cases) do
    local before = preamble .. (case.declared or "") .. case.before
    local after = case.after .. '\n$dishes = "Soup"\n'
    local expected = { ["$kept"] = "default" }
    if case.declared then
      expected["$d"] = "Short name"
    end

    local function submit(split)
      local events = {}
      local runtime = lang.Runtime.new(nil, {
        on_event = function(event)
          events[#events + 1] = event
        end,
      })
      local view = View.new(runtime)
      local function check_stream(state)
        view:refresh()
        assert(content(view):find("[ Send ]", 1, true))
        assert(not lang.interactions.click(runtime, "send"))
        equal(events, {})
        equal(runtime.state, state)
        -- Buttons are disabled during streaming. Check the host submission
        -- payload at the same frame through the runtime event path.
        runtime:emit(
          "continue_conversation",
          "Inspect page",
          {},
          nil,
          lang.interactions.fields(runtime.frame.root)
        )
        local event = table.remove(events)
        for state_name in pairs(event.formState) do
          assert(
            state_name:sub(1, 1) ~= "$" or state[state_name] ~= nil,
            "Unexpected state in formState: " .. state_name
          )
        end
        for state_name, value in pairs(state) do
          equal(event.formState[state_name], value)
        end
      end
      if split then
        local parser = lang.StreamingParser.new()
        runtime:load(parser:push(before .. name:sub(1, split)))
        check_stream(expected)
        if case.field and split > 1 then
          assert(not lang.interactions.find(runtime.frame.root, "tail"), "Premature field binding")
        end
        runtime:set_state("$kept", "user edit")
        check_stream(vim.tbl_extend("force", expected, { ["$kept"] = "user edit" }))
        runtime:load(parser:push(name:sub(split + 1) .. after))
        local complete = vim.tbl_extend("force", expected, {
          ["$kept"] = "user edit",
          ["$dishes"] = "Soup",
        })
        check_stream(complete)
        runtime:load(parser:finish())
      else
        runtime:load(before .. name .. after)
        runtime:set_state("$kept", "user edit")
      end
      if case.preset then
        runtime:set_state("$dishes", case.preset)
      end
      view:refresh()
      if case.click then
        focus(view, "tail")
        key("<CR>")
      end
      view:refresh()
      focus(view, "send")
      key("<CR>")
      view:refresh()
      local result = {
        frame = lang.summarize(runtime.frame),
        lines = lines(view),
        events = events,
        state = runtime.state,
      }
      view:close()
      return result
    end

    local batch = submit()
    local final = vim.tbl_extend("force", expected, {
      ["$kept"] = case.kept or "user edit",
      ["$dishes"] = case.dishes or "Soup",
    })
    equal(batch.state, final)
    assert(#batch.events == 1)
    equal(batch.events[1].formState, final)
    for split = 0, #name do
      equal(submit(split), batch)
    end
  end

  local parser = lang.StreamingParser.new()
  local partial = parser:push('root = TextContent("$dish" + $dish')
  equal(partial.state_names, {})
  equal(parser:finish().state_names, { ["$dish"] = true })
  parser = lang.StreamingParser.new()
  equal(parser:push("root = TextContent($dish + $dish").state_names, { ["$dish"] = true })
end

local function pending_required_props()
  local runtime, parser = lang.Runtime.new(), lang.StreamingParser.new()
  local frame = runtime:load(parser:push([[
root = Card([notice, late, ready])
notice = Callout("warning", title, "Read the instructions")
ready = TextContent("Ready")
]]))
  local view = View.new(runtime, { window = false })
  equal(#frame.errors, 0)
  assert(content(view):find("Ready", 1, true))
  assert(not content(view):find("Read the instructions", 1, true))
  assert(not content(view):find("…", 1, true))
  runtime:load(parser:push([[
title = "Review"
late = TextContent("Resolved")
]]))
  view:refresh()
  assert(content(view):find("Warning: Review", 1, true))
  assert(content(view):find("Resolved", 1, true))
  runtime:load(parser:finish())
  view:refresh()
  equal(#runtime.frame.errors, 0)
  view:close()
end

local function stable_regions()
  local runtime, parser = lang.Runtime.new(), lang.StreamingParser.new()
  local first = [[
root = Stack([leading, field, tail])
$value = "Default"
field = Input("name", "", "text", null, $value)
]]
  runtime:load(parser:push(first))
  local view = View.new(runtime)
  local function id_at(fragment, hl)
    for _, mark in ipairs(marks(view)) do
      local line = lines(view)[mark[2] + 1]
      if mark[4].hl_group == hl and line:find(fragment, 1, true) then
        return mark[1]
      end
    end
    error("No region for " .. fragment)
  end
  local field_mark = id_at("Default", "OpenUIInput")
  runtime:load(parser:push([[
leading = TextContent("Before")
tail = TextContent("After")
]]))
  view:refresh()
  equal(id_at("Default", "OpenUIInput"), field_mark)
  runtime:load(parser:finish())
  view:refresh()
  focus(view, "field")
  local input = vim.ui.input
  vim.ui.input = function(_, done)
    done("Edited")
  end
  key("<CR>")
  vim.ui.input = input
  equal(id_at("Edited", "OpenUIInput"), field_mark)
  runtime:load(
    first .. 'leading = TextContent("Changed before")\ntail = TextContent("Changed after")'
  )
  view:refresh()
  equal(id_at("Edited", "OpenUIInput"), field_mark)
  equal(view.controls[view.focus].key:match("/field#%d+$"), "/field#1")
  equal(runtime.state["$value"], "Edited")
  view:close()
end

local function streaming_tab_selection()
  local runtime, parser = lang.Runtime.new(), lang.StreamingParser.new()
  runtime:load(parser:push([[
root = Tabs([late, ready])
ready = TabItem("ready", "Ready", [body])
body = TextContent("Already visible", "large-heavy")
]]))
  local view = View.new(runtime)
  focus(view, "ready")
  local function selected()
    for _, mark in ipairs(marks(view)) do
      if
        mark[4].hl_group == "OpenUIHeading" and lines(view)[mark[2] + 1]:find("Ready", 1, true)
      then
        return mark[1]
      end
    end
  end
  local ready_id = assert(selected())
  runtime:load(parser:push('late = TabItem("late", "Late", [TextContent("Other page")])\n'))
  view:refresh()
  equal(selected(), ready_id)
  assert(content(view):find("Already visible", 1, true))
  assert(not content(view):find("Other page", 1, true))
  equal(view.controls[view.focus].label, "Ready, selected")
  runtime:load(parser:finish())
  view:refresh()
  equal(selected(), ready_id)
  view:close()
end

local function themed_float()
  local openui = require("openui")
  local background, truecolor = vim.o.background, vim.o.termguicolors
  local function highlight(name)
    return api.nvim_get_hl(0, { name = name, link = true })
  end
  vim.o.termguicolors = false
  vim.cmd.colorscheme("default")
  openui.setup({
    theme = {
      OpenUIInput = "Underline",
      light = { OpenUIHeading = { fg = "#222222", ctermfg = 4 } },
      dark = { OpenUIHeading = { fg = "#eeeeee", ctermfg = 7 } },
    },
    window = { border = "single", max_width = 30 },
  })
  local source = api.nvim_create_buf(false, true)
  api.nvim_set_current_buf(source)
  api.nvim_buf_set_lines(source, 0, -1, false, {
    'root = Card([CardHeader("Heading"), TextContent("A long line that wraps at the configured width")])',
  })
  local session = openui.file()
  local config = api.nvim_win_get_config(session.view.win)
  assert(config.width <= 30)
  equal(config.border[1], "┌")
  for _, style in ipairs({ { "light", 0x222222, 4 }, { "dark", 0xeeeeee, 7 } }) do
    vim.o.background = style[1]
    api.nvim_exec_autocmds("ColorScheme", {})
    equal(highlight("OpenUIHeading").fg, style[2])
    equal(highlight("OpenUIHeading").ctermfg, style[3])
    equal(highlight("OpenUIInput").link, "Underline")
    assert(not vim.o.termguicolors)
    assert(content(session.view):find("Heading", 1, true))
  end
  session:close()
  api.nvim_buf_delete(source, { force = true })
  openui.setup()
  vim.o.background, vim.o.termguicolors = background, truecolor
  equal(highlight("OpenUIHeading").link, "Title")
end

local function tools_in_float()
  local requests = {}
  local provider = {
    names = function()
      return { "read", "save" }
    end,
    call = function(_, name, _, done)
      requests[name] = done
    end,
  }
  local runtime = lang.Runtime.new(nil, { tools = provider })
  runtime:load([[
root = Stack([result, button])
result = TextContent(data.text)
button = Button("Save", @Run(save))
data = Query("read", {}, {text: "Default data"})
save = Mutation("save", {})
]])
  local view = View.new(runtime)
  local function expect(fragment)
    view:refresh()
    assert(content(view):find(fragment, 1, true), content(view))
  end
  runtime:start()
  expect("Query data: Loading")
  expect("Default data")
  requests.read(nil, "Read unavailable")
  expect("Query data: Failed")
  expect("Read unavailable")
  focus(view, "retry/data")
  key("<CR>")
  expect("Query data: Loading")
  assert(not content(view):find("Retry data", 1, true))
  requests.read({ text = "Live data" })
  expect("Query data: Succeeded")
  expect("Live data")

  focus(view, "button")
  key("<CR>")
  expect("Mutation save: Loading")
  requests.save(nil, "Write unavailable")
  expect("Mutation save: Failed")
  expect("Write unavailable")
  assert(not content(view):find("Retry save", 1, true))
  focus(view, "button")
  key("<CR>")
  expect("Mutation save: Loading")
  requests.save({ saved = true })
  expect("Mutation save: Succeeded")
  assert(not content(view):find("Write unavailable", 1, true))
  view:close()
  runtime:close()
end

local function mutation_resubmission_validates_and_runs_plan()
  local calls, runtime = {}, nil
  runtime = lang.Runtime.new(nil, {
    tools = {
      listTickets = function()
        calls[#calls + 1] = { "list", runtime.state["$title"] }
        return {}
      end,
      createTicket = function(args)
        calls[#calls + 1] = { "create", args }
        if args.title == "First" then
          return nil, "Create unavailable"
        end
        return {}
      end,
    },
  })
  runtime:load([[
$title = ""
$priority = "medium"
root = Form("create", Buttons([submit]), [FormControl("Title", title)])
title = Input("title", "Title", "text", {required: true}, $title)
submit = Button("Create", Action([@Run(createResult), @Run(tickets), @Reset($title, $priority)]))
tickets = Query("listTickets", {}, {})
createResult = Mutation("createTicket", {title: $title, priority: $priority})
]])
  runtime:start()
  local view = View.new(runtime)
  local ok, err = xpcall(function()
    local function submit()
      focus(view, "submit")
      key("<CR>")
    end

    lang.interactions.write(runtime, "title", "First")
    submit()
    equal(calls, { { "list", "" }, { "create", { title = "First", priority = "medium" } } })
    equal(runtime.state["$title"], "First")
    assert(content(view):find("Create unavailable", 1, true))
    assert(not content(view):find("Retry createResult", 1, true))

    calls = {}
    lang.interactions.write(runtime, "title", "")
    assert(not runtime:retry_tool("createResult"))
    submit()
    equal(calls, {})
    assert(content(view):find("This field is required", 1, true))

    lang.interactions.write(runtime, "title", "Second")
    runtime:set_state("$priority", "high")
    submit()
    equal(calls, { { "create", { title = "Second", priority = "high" } }, { "list", "Second" } })
    equal(runtime.state, { ["$title"] = "", ["$priority"] = "medium" })
  end, debug.traceback)
  view:close()
  runtime:close()
  assert(ok, err)
end

local function panels_and_unknown()
  local runtime = lang.Runtime.new()
  runtime:load([[
root = Stack([Tabs([TabItem("a", "A", [TextContent("First page")]), TabItem("b", "B", [TextContent("Second page")])]), unknown, Accordion([AccordionItem("notes", "Notes", [TextContent("Folded content")])])])
unknown = UnknownWidget("ignored")
]])
  local view = View.new(runtime)
  assert(content(view):find("First page", 1, true))
  assert(content(view):find("Notes", 1, true))
  assert(not content(view):find("[UnknownWidget]", 1, true))
  equal(#runtime.frame.errors, 1)
  equal(runtime.frame.errors[1].code, "unknown-component")
  equal(runtime.frame.errors[1].statementId, "unknown")
  assert(content(view):find(runtime.frame.errors[1].message, 1, true))
  assert(not content(view):find("Second page", 1, true))
  key("<Tab><Tab><CR>")
  assert(content(view):find("Second page", 1, true))
  key("<Tab><CR>")
  assert(content(view):find("Folded content", 1, true))
  view:close()
end

local function choices_and_table()
  local runtime = lang.Runtime.new()
  runtime:load([[
root = Stack([mode, flags, level, table])
mode = Select("mode", [SelectItem("a", "Alpha"), SelectItem("b", "Beta")], null, null, $mode)
flags = SwitchGroup("flags", [SwitchItem("Alerts", "Email", "email")], null, $flags)
level = Slider("level", "discrete", 0, 3, 1, [1], null, null, $level)
table = EditableTable("counts", [{type: "number", header: "Count"}], [{id: "row", values: [12]}])
$mode = "a"
$flags = {email: false}
$level = [1]
]])
  local view = View.new(runtime)
  assert(content(view):find("[ Alpha ▾ ]", 1, true))
  local select, input = vim.ui.select, vim.ui.input
  vim.ui.select = function(items, _, done)
    done(items[2])
  end
  vim.ui.input = function(_, done)
    done("24")
  end
  local ok, err = xpcall(function()
    focus(view, "mode")
    key("<CR>")
    equal(runtime.state["$mode"], "b")
    focus(view, "email")
    key("<CR>")
    equal(runtime.state["$flags"], { email = true })
    focus(view, "level/1")
    key("<CR>")
    equal(runtime.state["$level"], { 1 })
    vim.ui.select = function(items, _, done)
      done(items[4])
    end
    key("<CR>")
    equal(runtime.state["$level"], { 3 })
    focus(view, "table/row/1")
    key("<CR>")
    assert(content(view):find("24", 1, true))
  end, debug.traceback)
  vim.ui.select, vim.ui.input = select, input
  view:close()
  assert(ok, err)
end

local function file_and_replay(root)
  local origin = api.nvim_create_buf(false, true)
  api.nvim_set_current_buf(origin)
  api.nvim_buf_set_lines(origin, 0, -1, false, { 'root = TextContent("Before")' })
  local preview = chat.file()
  assert(content(preview.view):find("Before", 1, true))
  api.nvim_buf_set_lines(origin, 0, -1, false, { 'root = TextContent("After")' })
  api.nvim_exec_autocmds("TextChanged", { buffer = origin })
  assert(vim.wait(350, function()
    return content(preview.view):find("After", 1, true) ~= nil
  end, 10))
  preview:close()
  local replay = chat.replay(root .. "/../../../examples/observatory.stream.json", 0)
  assert(replay.view.title:find("Replay", 1, true))
  assert(vim.wait(2000, function()
    return replay.runtime.program.final
  end, 10))
  assert(content(replay.view):find("Observatory Status", 1, true))
  assert(replay.view.title:find("Replay complete", 1, true))
  replay:close()
  api.nvim_buf_delete(origin, { force = true })
end

local function bundled_examples(root)
  local directory = root .. "/../../../examples"
  local paths = vim.fn.globpath(directory, "*.openui", false, true)
  assert(#paths > 0, "No bundled OpenUI examples found")
  for _, path in ipairs(paths) do
    local session = require("openui").file(path)
    local ok, err = pcall(function()
      assert(session.runtime.frame.root, "No rendered root")
      equal(session.runtime.frame.errors, json.array({}))
      assert(content(session.view):find("0 diagnostics", 1, true))
    end)
    session:close()
    api.nvim_buf_delete(vim.fn.bufnr(path), { force = true })
    assert(ok, path .. ": " .. tostring(err))
  end
end

local function installed_help(root)
  local project = vim.fn.fnamemodify(root .. "/../../..", ":p")
  local temp = vim.fn.tempname()
  local package = temp .. "/pack/openui/start/openui-nvim"
  local cwd, packpath, runtimepath = vim.fn.getcwd(), vim.o.packpath, vim.o.runtimepath
  vim.fn.mkdir(package .. "/doc", "p")
  assert(vim.uv.fs_copyfile(project .. "/doc/openui.txt", package .. "/doc/openui.txt"))
  local ok, err = xpcall(function()
    vim.cmd.cd(temp)
    vim.o.packpath = temp
    vim.cmd("packadd! openui-nvim")
    vim.cmd("helptags ALL")
    vim.cmd.help("openui.txt")
    equal(api.nvim_buf_get_name(0), package .. "/doc/openui.txt")
    vim.cmd.close()
  end, debug.traceback)
  vim.o.packpath, vim.o.runtimepath = packpath, runtimepath
  vim.cmd.cd(cwd)
  vim.fn.delete(temp, "rf")
  assert(ok, err)
end

local function example_commands(root)
  local project = vim.fn.fnamemodify(root .. "/../../..", ":p")
  local temp = vim.fn.tempname()
  local cwd, runtimepath, select = vim.fn.getcwd(), vim.o.runtimepath, vim.ui.select
  vim.fn.mkdir(temp)
  local ok, err = xpcall(function()
    vim.cmd.cd(temp)
    vim.opt.runtimepath:prepend(project)
    vim.cmd.runtime("plugin/openui.lua")
    local names = { "contact", "dashboard", "hello", "observatory", "streaming" }
    equal(vim.fn.getcompletion("OpenUIExample ", "cmdline"), names)
    equal(vim.fn.getcompletion("OpenUIExample obs", "cmdline"), { "observatory" })

    local contact = project .. "examples/contact.openui"
    local function check_preview()
      local preview = assert(chat.current())
      assert(content(preview.view):find("0 diagnostics", 1, true))
      assert(content(preview.view):find("Contact", 1, true))
      preview:close()
    end
    local function check_replay()
      local replay = assert(chat.current())
      assert(vim.wait(3500, function()
        return replay.runtime.program.final
      end, 10))
      assert(content(replay.view):find("Observatory Status", 1, true))
      replay:close()
    end
    vim.cmd("OpenUIExample hello")
    local hello = assert(chat.current())
    assert(content(hello.view):find("Hello", 1, true))
    equal(#hello.runtime.frame.errors, 0)
    hello:close()
    api.nvim_buf_delete(vim.fn.bufnr(project .. "examples/hello.openui"), { force = true })

    vim.cmd("OpenUIExample contact")
    check_preview()
    vim.cmd("OpenUIExample observatory")
    check_replay()

    vim.ui.select = function(items, _, choice)
      equal(items, names)
      choice("contact", 1)
    end
    vim.cmd("OpenUIExample")
    check_preview()

    vim.cmd("OpenUIFile examples/contact.openui")
    check_preview()
    vim.cmd("OpenUIReplay examples/observatory.stream.json 0")
    check_replay()
    api.nvim_buf_delete(vim.fn.bufnr(contact), { force = true })

    vim.fn.mkdir("examples")
    vim.fn.writefile({ 'root = TextContent("Local preview")' }, "examples/contact.openui")
    vim.cmd("OpenUIFile examples/contact.openui")
    local local_preview = assert(chat.current())
    assert(content(local_preview.view):find("Local preview", 1, true))
    local_preview:close()
    api.nvim_buf_delete(vim.fn.bufnr("examples/contact.openui"), { force = true })
  end, debug.traceback)
  local active = chat.current()
  if active then
    active:close()
  end
  vim.o.runtimepath, vim.ui.select = runtimepath, select
  vim.cmd.cd(cwd)
  vim.fn.delete(temp, "rf")
  assert(ok, err)
end

local function health_checks_curl_version()
  local health, system, executable = vim.health, vim.system, vim.fn.executable
  local reports, version, installed = {}, "", true
  vim.health = {
    start = function() end,
    info = function() end,
    error = function(message)
      error(message)
    end,
    warn = function(message)
      reports[#reports + 1] = message
    end,
    ok = function(message)
      if message:match("^curl ") then
        reports[#reports + 1] = message
      end
    end,
  }
  vim.fn.executable = function(command)
    equal(command, "curl")
    return installed and 1 or 0
  end
  vim.system = function(args)
    equal(args, { "curl", "--version" })
    return {
      wait = function()
        return { code = 0, stdout = "curl " .. version .. " (test)\n" }
      end,
    }
  end
  local ok, err = xpcall(function()
    local check = require("openui.health").check
    version = "7.75.0"
    check()
    assert(reports[1]:find("too old", 1, true))
    version = "7.76.0"
    check()
    assert(reports[2]:find("is available", 1, true))
    installed = false
    check()
    assert(reports[3]:find("work offline", 1, true))
  end, debug.traceback)
  vim.health, vim.system, vim.fn.executable = health, system, executable
  assert(ok, err)
end

local function source_diagnostics(root)
  local source = api.nvim_create_buf(false, true)
  api.nvim_set_current_buf(source)
  api.nvim_buf_set_lines(source, 0, -1, false, {
    "An OpenUI program.",
    "```openui",
    "root = Card([bad, good])",
    '  bad = UnknownWidget("Broken") # comment',
    'good = TextContent("Visible")',
    "```",
  })
  dofile(root .. "/../../../plugin/openui.lua")
  vim.cmd.OpenUIFile()
  local session = assert(chat.current())
  local ns = assert(api.nvim_get_namespaces()["openui.source"])
  local diagnostics = vim.diagnostic.get(source, { namespace = ns })
  equal(#diagnostics, 1)
  equal(diagnostics[1].code, "unknown-component")
  equal(diagnostics[1].lnum, 3)
  equal(diagnostics[1].col, 2)
  assert(content(session.view):find("1 diagnostic", 1, true))
  api.nvim_buf_set_lines(source, 3, 4, false, { 'bad = TextContent("Fixed")' })
  api.nvim_exec_autocmds("TextChanged", { buffer = source })
  equal(#vim.diagnostic.get(source, { namespace = ns }), 0)
  session.view:refresh()
  assert(content(session.view):find("0 diagnostics", 1, true))
  session:close()
  api.nvim_buf_delete(source, { force = true })
end

local function live_patch(root)
  local source_buf = api.nvim_create_buf(false, true)
  api.nvim_set_current_buf(source_buf)
  api.nvim_buf_set_lines(source_buf, 0, -1, false, {
    "root = Stack([headline, field, data, button])",
    '$value = "Default"',
    '$keep = "Unused state"',
    'headline = TextContent("Before")',
    'field = Input("name", "", "text", null, $value)',
    "data = TextContent(query.text)",
    'query = Query("read", args, {})',
    "args = {id: 1}",
    'button = Button("Save", @Run(save))',
    'save = Mutation("write", args)',
    'unused = Query("unused", {}, {})',
  })
  local runs = 0
  local session = chat.file(nil, {
    runtime = {
      tools = {
        read = function()
          runs = runs + 1
          return { text = "Query result" }
        end,
        unused = function()
          return {}
        end,
      },
    },
  })
  local view = session.view
  local win, buf = view.win, view.buf
  session.runtime:set_state("$value", "Typed")
  view:refresh()
  focus(view, "field")
  local id
  for _, mark in ipairs(marks(view)) do
    if mark[4].hl_group == "OpenUIInput" then
      id = mark[1]
    end
  end
  assert(id)
  local file = vim.fn.tempname()
  vim.fn.writefile({
    "Some prose.",
    "```openui",
    'headline = TextContent("After")',
    'headline = TextContent("Final")',
    "$value = null",
    'data = TextContent("Cut off',
    "```",
  }, file)
  dofile(root .. "/../../../plugin/openui.lua")
  vim.cmd.OpenUIPatch(file)
  vim.fn.delete(file)
  local program = session.runtime.program
  equal(program.order, {
    "root",
    "$keep",
    "headline",
    "field",
    "data",
    "query",
    "args",
    "button",
    "save",
  })
  assert(content(view):find("Final", 1, true))
  assert(content(view):find("Query result", 1, true))
  assert(content(view):find("Typed", 1, true))
  equal(runs, 1)
  equal(view.win, win)
  equal(view.buf, buf)
  equal(view.controls[view.focus].key:match("/field#%d+$"), "/field#1")
  assert(#api.nvim_buf_get_extmark_by_id(buf, buffer.ns, id, {}) > 0)
  assert(api.nvim_buf_get_lines(source_buf, 3, 4, false)[1]:find("Before", 1, true))
  session:close()
  api.nvim_buf_delete(source_buf, { force = true })
end

local function custom_library(root)
  local openui = require("openui")
  local called, observed
  openui.setup({
    on_action = function(event)
      observed = event
    end,
  })
  openui.register_action("RecordNote", {
    schema = {
      type = "object",
      properties = { text = { type = "string" }, flag = { type = "boolean", default = true } },
      required = { "text" },
    },
    order = { "text", "flag" },
    handler = function(event, session)
      called = { event = event, session = session }
    end,
  })
  openui.register_component("NoteCard", {
    props = {
      title = { type = "string" },
      children = { type = "array", items = { ["$ref"] = "#/$defs/TextContent" } },
      action = { ["$ref"] = "#/$defs/ActionExpression" },
    },
    required = { "title", "children" },
    order = { "title", "children", "action" },
    description = "A card with a record button.",
    render = function(ctx, props, children)
      if props.title == "Throw" then
        error("Example component failed", 0)
      end
      return ctx.stack({
        ctx.text(props.title, "OpenUIHeading"),
        ctx.render(children),
        ctx.button("Record", props.action, "record"),
      })
    end,
  })
  assert(openui.library().components.NoteCard)
  assert(openui.library().actions.RecordNote)
  assert(not lang.LibrarySpec.default().components.NoteCard)

  local source = api.nvim_create_buf(false, true)
  api.nvim_set_current_buf(source)
  api.nvim_buf_set_lines(source, 0, -1, false, {
    "root = Stack([card, sibling])",
    'card = NoteCard("Custom card", [TextContent("Child content")], @RecordNote("Hello"))',
    'sibling = Button("Sibling")',
  })
  local session = openui.file()
  assert(content(session.view):find("Custom card", 1, true))
  assert(content(session.view):find("Child content", 1, true))
  focus(session.view, "record")
  key("<CR>")
  equal(called.event.params, { text = "Hello", flag = true })
  assert(called.session == session and observed == called.event)

  local broken = [[
root = Stack([TextContent("Healthy sibling"), broken])
broken = NoteCard("Throw", [TextContent("Child content")])
]]
  local runtime = lang.Runtime.new(openui.library())
  runtime:load(broken)
  local first_paint = View.new(runtime, { window = false })
  assert(content(first_paint):find("Healthy sibling", 1, true))
  assert(content(first_paint):find("broken · Example component failed", 1, true))
  assert(content(first_paint):find("1 diagnostic", 1, true))
  equal(#runtime.frame.errors, 1)
  equal(runtime.frame.errors[1].statementId, "broken")
  equal(runtime.frame.errors[1].component, "NoteCard")
  first_paint:close()
  session:apply_patch([[
card = NoteCard("Throw", [], @RecordNote("Stale"))
sibling = Button("Updated sibling")
]])
  assert(content(session.view):find("Updated sibling", 1, true))
  assert(content(session.view):find("Custom card", 1, true))
  assert(content(session.view):find("Child content", 1, true))
  assert(content(session.view):find("[ Record ]", 1, true))
  equal(#session.view.controls, 1)
  equal(session.view.controls[1].label, "Updated sibling")
  session.view:refresh()
  equal(#session.runtime.frame.errors, 1)
  equal(session.runtime.frame.errors[1].code, "render-error")
  equal(session.runtime.frame.errors[1].statementId, "card")
  session:apply_patch('card = NoteCard("Recovered", [], @RecordNote("Recovered action"))')
  assert(content(session.view):find("Recovered", 1, true))
  assert(content(session.view):find("0 diagnostics", 1, true))
  assert(not content(session.view):find("Example component failed", 1, true))
  focus(session.view, "record")
  key("<CR>")
  equal(called.event.params.text, "Recovered action")

  local prompt = openui.system_prompt()
  assert(
    prompt:find(
      "NoteCard(title: string, children: TextContent[], action?: ActionExpression)",
      1,
      true
    )
  )
  assert(prompt:find("@RecordNote(text: string, flag?: boolean)", 1, true))
  equal(prompt, llm.system_prompt(session.runtime.library))
  dofile(root .. "/../../../plugin/openui.lua")
  vim.cmd.OpenUIPrompt()
  local buf = api.nvim_get_current_buf()
  equal(table.concat(api.nvim_buf_get_lines(buf, 0, -1, false), "\n"), prompt)
  assert(not vim.bo[buf].modifiable)
  key("q")
  session:close()
  api.nvim_buf_delete(source, { force = true })
  openui.setup()
end

local function tool_prompt()
  local openui, stream = require("openui"), llm.stream
  local session, note = nil, "Saved note"
  openui.setup({
    runtime = {
      tools = {
        read_note = function()
          return { text = note }
        end,
        save_note = function(args)
          note = args.text
        end,
      },
    },
  })
  local ok, err = xpcall(function()
    local prompt = openui.system_prompt()
    for _, expected in ipairs({
      '"read_note", "save_note"',
      "Query(tool, args, defaults, refreshSeconds?)",
      "Mutation(tool, args)",
      "@Run(ref: Query | Mutation)",
    }) do
      assert(prompt:find(expected, 1, true), expected)
    end
    assert(not llm.system_prompt():find("## Tools", 1, true))
    local example = assert(prompt:match("```openui\n(.-)\n```"))
    local sent
    llm.stream = function(_, messages, chunk, done)
      sent = messages[1].content
      chunk(example)
      done()
      return function() end
    end
    session = openui.open("Show the note")
    equal(sent, prompt)
    equal(openui.system_prompt(), sent)
    assert(content(session.view):find("Saved note", 1, true))
    assert(session.view:focus_control(1))
    key("<CR>")
    equal(note, "Hello")
    assert(content(session.view):find("Hello", 1, true))
    equal(#session.runtime.frame.errors, 0)

    openui.setup({
      runtime = {
        tools = {
          names = function()
            return { "z-tool", "a-tool" }
          end,
          call = function() end,
        },
      },
    })
    session:close()
    assert(openui.system_prompt():find('"a-tool", "z-tool"', 1, true))
  end, debug.traceback)
  if session then
    session:close()
  end
  llm.stream = stream
  openui.setup()
  assert(ok, err)
end

local function conversation()
  local before, open = llm.stream, vim.ui.open
  local messages, cancelled, url, session = {}, false, nil, nil
  llm.stream = function(_, input, chunk, done)
    messages[#messages + 1] = input
    vim.schedule(function()
      if #messages == 1 then
        chunk(
          'root = Stack([more, docs])\nmore = Button("More", @ToAssistant("Details", {"page": 2}))\n'
        )
        chunk('docs = Button("Docs", @OpenUrl("https://openui.com"))')
      else
        chunk('root = TextContent("Follow-up")')
      end
      done()
    end)
    return function()
      cancelled = true
    end
  end
  vim.ui.open = function(target)
    url = target
  end
  local ok, err = xpcall(function()
    session = chat.open("Show UI")
    local window = session.view.win
    assert(vim.wait(250, function()
      return #session.messages == 2
    end, 10))
    focus(session.view, "docs")
    key("<CR>")
    equal(url, "https://openui.com")
    focus(session.view, "more")
    key("<CR>")
    assert(vim.wait(250, function()
      return #session.messages == 4
    end, 10))
    equal(session.view.win, window)
    assert(content(session.view):find("Follow-up", 1, true))
    equal(messages[2][2].content, "Show UI")
    equal(
      messages[2][4].content,
      'Details\ncontext and form values = ["User clicked: Details",{},{"page":2}]'
    )
    session:ask("Cancel this")
    session:close()
    assert(cancelled)
  end, debug.traceback)
  if session then
    session:close()
  end
  llm.stream, vim.ui.open = before, open
  assert(ok, err)
end

local function sse()
  local output = {}
  local feed = llm.decoder(function(event)
    output[#output + 1] = event
  end)
  local source = ": comment\r\ndata: first\r\ndata: second\r\n\r\ndata: [DONE]\n\n"
  for i = 1, #source do
    feed(source:sub(i, i))
  end
  feed(nil)
  equal(output, { "first\nsecond", "[DONE]" })
end

local function chat_late_fence_discards_provisional_state()
  local stream = llm.stream
  local chunk, done, session
  local events = {}
  llm.stream = function(_, _, on_chunk, on_done)
    chunk, done = on_chunk, on_done
    return function() end
  end
  local ok, err = xpcall(function()
    session = chat.open("Show UI", {
      on_to_assistant = function(event)
        events[#events + 1] = event
      end,
    })
    chunk('$draft = "outside"\nroot = TextContent("outside")\n')
    local elapsed = false
    vim.defer_fn(function()
      elapsed = true
    end, 80)
    local view = session.view
    assert(vim.wait(1000, function()
      return elapsed and content(view):find("outside", 1, true) ~= nil
    end))
    equal(session.runtime.state, { ["$draft"] = "outside" })

    chunk('```openui-lang\nroot = Button("Send")\n```')
    assert(vim.wait(1000, function()
      return content(view):find("[ Send ]", 1, true) ~= nil
    end))
    assert(not session.runtime.program.final)
    equal(session.runtime.state, {})
    done()
    focus(view, "root")
    key("<CR>")
    equal(events, {
      {
        type = "continue_conversation",
        humanFriendlyMessage = "Send",
        params = {},
        formState = {},
      },
    })
  end, debug.traceback)
  llm.stream = stream
  if session then
    session:close()
  end
  assert(ok, err)
end

local function chat_edits()
  local stream, input = llm.stream, vim.ui.input
  local requests, reads, session = {}, 0, nil
  llm.stream = function(_, messages, chunk, done)
    local request = { prompt = messages[1].content, chunk = chunk, done = done }
    requests[#requests + 1] = request
    return function()
      request.cancelled = true
    end
  end
  vim.ui.input = function(_, done)
    done("Entered name")
  end
  local ok, err = xpcall(function()
    session = chat.open("Show the form", {
      edit_mode = true,
      runtime = {
        tools = {
          read = function()
            reads = reads + 1
            return { text = "Retained result" }
          end,
        },
      },
    })
    assert(requests[1].prompt:find("Each response is a complete program", 1, true))
    requests[1].chunk([[
root = Stack([heading, form, TextContent(data.text)])
heading = TextContent("Original heading")
form = Form("contact", Buttons([]), [FormControl("Name", name)])
name = Input("name")
data = Query("read", {}, {text: "Waiting"})
]])
    requests[1].done()
    local view = session.view
    focus(view, "name")
    key("<CR>")
    local function check_previous()
      assert(content(view):find("Retained result", 1, true))
      assert(content(view):find("Entered name", 1, true))
      equal(reads, 1)
    end
    local original = session.source
    local window = view.win
    assert(session:ask("Change the heading"))
    local failed = requests[2]
    assert(failed.prompt:find("Return only a patch", 1, true))
    failed.chunk('heading = TextContent("Failed edit")')
    local elapsed = false
    vim.defer_fn(function()
      elapsed = true
    end, 60)
    assert(vim.wait(1000, function()
      return elapsed
    end))
    assert(view.title:find("Editing", 1, true))
    check_previous()
    assert(content(view):find("Original heading", 1, true))
    failed.done("Provider failed")
    check_previous()
    equal(session.source, original)
    assert(content(view):find("Provider failed", 1, true))
    assert(not content(view):find("Failed edit", 1, true))

    assert(session:ask("Try again"))
    local cancelled = requests[3]
    cancelled.chunk('heading = TextContent("Cancelled edit")')
    vim.cmd.OpenUICancel()
    assert(cancelled.cancelled and not session.active)
    cancelled.done()
    check_previous()
    equal(session.source, original)
    equal(#session.messages, 2)

    assert(session:ask("Change only the heading"))
    local success = requests[4]
    success.chunk('```openui\nheading = TextContent("Updated')
    success.chunk(' heading")\n```')
    assert(content(view):find("Original heading", 1, true))
    success.done()
    check_previous()
    assert(content(view):find("Updated heading", 1, true))
    equal(view.win, window)
    equal(#session.messages, 4)
    equal(session.messages[4].content, session.source)
    assert(session.source:find("root = Stack", 1, true))
  end, debug.traceback)
  llm.stream, vim.ui.input = stream, input
  if session then
    session:close()
  end
  assert(ok, err)
end

local function completion_over_loopback()
  for _, complete in ipairs({ false, true }) do
    local server, client, session = assert(vim.uv.new_tcp()), nil, nil
    local calls = 0
    local ok, err = xpcall(function()
      assert(server:bind("127.0.0.1", 0))
      local source = [[
root = Stack([TextContent("Partial UI"), Input("name", "Name"), button, TextContent(q.message)])
button = Button("Change", @Set($changed, true))
q = Query("observe", {}, {message: "Query default"})
]]
      local delta = vim.json.encode({ choices = { { index = 0, delta = { content = source } } } })
      assert(server:listen(1, function(accept_error)
        assert(not accept_error, accept_error)
        client = assert(vim.uv.new_tcp())
        assert(server:accept(client))
        assert(client:read_start(function(read_error, request)
          assert(not read_error, read_error)
          if request then
            client:read_stop()
            client:write(
              "HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\nConnection: close\r\n\r\n"
                .. "data: "
                .. delta
                .. "\n\n"
            )
          end
        end))
      end))
      session = chat.open("Show UI", {
        base_url = "http://127.0.0.1:" .. server:getsockname().port,
        api_key = "",
        timeout = 5,
        runtime = {
          tools = {
            observe = function()
              calls = calls + 1
              return { message = "Query complete" }
            end,
          },
        },
      })
      assert(vim.wait(2000, function()
        return content(session.view):find("Partial UI", 1, true) ~= nil
      end, 5))
      assert(session.active and not session.runtime.program.final)
      equal(calls, 0)
      if complete then
        client:write("data: [DONE]\n\n")
      end
      client:shutdown(function()
        client:close()
      end)
      assert(vim.wait(2000, function()
        return not session.active
      end, 5))
      equal(session.runtime.program.final, complete)
      equal(calls, complete and 1 or 0)
      assert(content(session.view):find("Partial UI", 1, true))
      if complete then
        assert(content(session.view):find("Query complete", 1, true))
        focus(session.view, "button")
        key("<CR>")
        equal(session.runtime.state["$changed"], true)
      else
        assert(content(session.view):find("Query default", 1, true))
        assert(
          content(session.view):find(
            "Completion stream ended before the provider finished",
            1,
            true
          )
        )
        equal(#session.view.controls, 0)
        equal(#session.messages, 0)
      end
    end, debug.traceback)
    if session then
      session:close()
    end
    if client and not client:is_closing() then
      client:close()
    end
    server:close()
    assert(ok, err)
  end
end

local function coalesced_burst()
  local system = vim.system
  local stdout, finish, session
  vim.system = function(_, opts, done)
    stdout, finish = opts.stdout, done
    return {
      is_closing = function()
        return true
      end,
    }
  end
  local function send(text)
    local events = {}
    for i = 1, #text, 16 do
      local delta = { choices = { { index = 0, delta = { content = text:sub(i, i + 15) } } } }
      events[#events + 1] = "data: " .. vim.json.encode(delta) .. "\n\n"
    end
    stdout(nil, table.concat(events))
  end
  local ok, err = xpcall(function()
    local names, declarations = {}, {}
    for i = 1, 512 do
      names[i] = "item" .. i
      declarations[i] = names[i] .. ' = TextContent("Row ' .. i .. '")\n'
    end
    local first = "root = Stack(["
      .. table.concat(names, ",")
      .. "])\n"
      .. table.concat(declarations, "", 1, 256)
    local last = table.concat(declarations, "", 257, 512)
    session = chat.open("Show rows", { window = { window = false }, api_key = "" })
    local frames = 0
    session.runtime:subscribe(function()
      frames = frames + 1
    end)
    send(first)
    assert(vim.wait(2000, function()
      return content(session.view):find("Row 256", 1, true) ~= nil
    end, 5))
    assert(session.active and not session.runtime.program.final)
    assert(not content(session.view):find("Row 512", 1, true))
    equal(frames, 1)
    send(last)
    stdout(nil, "data: [DONE]\n\n")
    finish({ code = 0 })
    assert(vim.wait(2000, function()
      return session.runtime.program.final
    end, 5))
    equal(session.source, first .. last)
    equal(frames, 3)
    assert(content(session.view):find("Row 512", 1, true))
    equal(#session.runtime.frame.errors, 0)
  end, debug.traceback)
  vim.system = system
  if session then
    session:close()
  end
  assert(ok, err)
end

local function offline_pickup(root)
  local input, notify = vim.ui.input, vim.notify
  local session = dofile(root .. "/../../../examples/pickup.lua")
  local view, runtime = session.view, session.runtime
  local ok, err = xpcall(function()
    local calls = {}
    local tools = runtime.tools.provider
    local read, save = tools.readNote, tools.saveNote
    tools.readNote = function()
      calls[#calls + 1] = "read"
      return read()
    end
    tools.saveNote = function(args)
      calls[#calls + 1] = "write " .. args.text
      return save(args)
    end
    assert(vim.wait(2000, function()
      return not runtime.program.final and content(view):find("Pickup notes", 1, true)
    end, 10))
    assert(vim.wait(3000, function()
      return runtime.program.final
    end, 10))
    equal(calls, { "read" })
    local messages = {}
    vim.notify = function(message)
      messages[#messages + 1] = message
    end
    vim.ui.input = function(_, callback)
      callback("Reception")
    end
    key("gg<Tab><CR>")
    equal(runtime.state["$note"], "Reception")
    assert(content(view):find("Saved note: None", 1, true))
    key("<Tab><CR>")
    equal(calls, { "read", "write Reception", "read" })
    equal(messages, { "Submitted: Reception" })
    equal(#runtime.frame.errors, 0)
    assert(content(view):find("Saved note: Reception", 1, true))
  end, debug.traceback)
  vim.ui.input, vim.notify = input, notify
  session:close()
  assert(ok, err)
end

local function extension_setup()
  local openui = require("openui")
  local notices, reports = {}, {}
  local function on_errors(errors)
    reports[#reports + 1] = errors
  end
  openui.setup({ runtime = { on_errors = on_errors } })
  local function rejected(name, cause, fn, ...)
    local notify = vim.notify
    vim.notify = function(message, level)
      notices[#notices + 1] = { message, level }
    end
    local before = #reports
    local ok, err = pcall(fn, ...)
    vim.notify = notify
    assert(not ok, "Accepted " .. name)
    assert(err:find(name, 1, true) and err:find(cause, 1, true), err)
    equal(#reports, before + 1)
    equal(reports[#reports][1].code, "setup-error")
    equal(reports[#reports][1].message, err)
    equal(#notices, #reports)
    equal(notices[#notices], { err, vim.log.levels.ERROR })
  end

  local default = lang.LibrarySpec.default
  local path = vim.fn.tempname()
  vim.fn.writefile({ "{" }, path)
  lang.LibrarySpec.default = function()
    return lang.LibrarySpec.load(path)
  end
  local ok, failure = pcall(rejected, path, "Invalid JSON", openui.file)
  lang.LibrarySpec.default = default
  vim.fn.delete(path)
  assert(ok, failure)

  local definition = { render = tostring }
  for _, name in ipairs({ "inventorySlot", "_Inventory", "Query", "Set", "Count" }) do
    rejected(name, "Invalid library name", openui.register_component, name, definition)
  end
  rejected("Stack", "already defines", openui.register_component, "Stack", definition)
  local name = "InventorySlot"
  for _, rule in ipairs({
    { type = "not-a-type" },
    { type = "array", items = { type = "not-a-type" } },
    { anyOf = { { type = { "integer", "not-a-type" } } } },
  }) do
    rejected(name, "not-a-type", openui.register_component, name, {
      props = { item = rule },
      render = definition.render,
    })
    assert(not openui.library().components[name])
  end
  rejected("InvalidAction", "not-a-type", openui.register_action, "InvalidAction", {
    schema = { properties = { text = { type = "not-a-type" } } },
    handler = definition.render,
  })
  openui.register_component(name, {
    props = { item = { type = "string" }, quantity = { type = "integer", default = 1 } },
    required = { "item" },
    order = { "item", "quantity" },
    signature = "InventorySlot(item: $binding<string>, quantity?: integer)",
    render = function(ctx, props)
      return ctx.read(props.item) .. " x" .. props.quantity
    end,
  })
  rejected(name, "Duplicate", openui.register_component, name, definition)
  rejected(name, "Duplicate", openui.register_action, name, { handler = definition.render })

  local spec = json.copy(lang.LibrarySpec.default().spec)
  spec.schema.functions = {
    Scale = {
      params = {
        type = "object",
        properties = { value = { type = "number" }, factor = { type = "number", default = 2 } },
        required = { "value" },
      },
      returns = { type = "number" },
    },
  }
  openui.setup({
    library = lang.LibrarySpec.from_table(spec, { Scale = { "value", "factor" } }),
    runtime = {
      functions = {
        Scale = function(args)
          return args.value * args.factor
        end,
      },
    },
  })
  local library = openui.library()
  assert(library.components.InventorySlot.bindable.item)
  equal(library.components.InventorySlot.params[2].default, 1)
  local runtime = lang.Runtime.new(library, openui.config().runtime)
  runtime:load([[
root = Stack([InventorySlot($item), TextContent("Scaled: " + @Scale(21))])
$item = "Kit"
]])
  local view = View.new(runtime, { window = false })
  equal(#runtime.frame.errors, 0)
  assert(content(view):find("Kit x1", 1, true))
  assert(content(view):find("Scaled: 42", 1, true))
  runtime:set_state("$item", "Rope")
  view:refresh()
  assert(content(view):find("Rope x1", 1, true))
  view:close()
  openui.setup()
end

local function root_replacement()
  local openui = require("openui")
  openui.setup()
  openui.register_component("BrokenCard", {
    render = function()
      error("Replacement failed", 0)
    end,
  })
  local reports = {}
  local runtime = lang.Runtime.new(openui.library(), {
    on_errors = function(errors)
      reports[#reports + 1] = errors
    end,
  })
  runtime:load('root = Stack([TextContent("Good"), Button("Sibling")])')
  local view = View.new(runtime, { window = false })
  equal(#view.controls, 1)
  runtime:apply_patch("root = BrokenCard()")
  for _ = 1, 2 do
    view:refresh()
    local body = content(view)
    assert(body:find("Good", 1, true) and body:find("Sibling", 1, true))
    equal(#view.controls, 0)
    equal(#runtime.frame.errors, 1)
    equal(runtime.frame.errors[1].code, "render-error")
    equal(runtime.frame.errors[1].statementId, "root")
    equal(select(2, body:gsub("Replacement failed", "")), 1)
    equal(#reports, 1)
  end
  runtime:apply_patch('root = TextContent("Hello")')
  view:refresh()
  assert(content(view):find("Hello", 1, true))
  assert(not content(view):find("Sibling", 1, true))
  equal(#runtime.frame.errors, 0)
  equal(#reports, 2)
  equal(#reports[2], 0)
  view:close()
end

local function button_sizes()
  local runtime = lang.Runtime.new()
  runtime:load([[
root = Stack([xs, sm, md, lg, remove, icon])
xs = Button("X", @Set($hit, true), "primary", "normal", "extra-small")
sm = Button("X", @Set($hit, true), "primary", "normal", "small")
md = Button("X", @Set($hit, true), "primary", "normal", "medium")
lg = Button("X", @Set($hit, true), "primary", "normal", "large")
remove = Button("Delete", @Set($hit, true), "primary", "destructive", "large")
icon = IconButton("X", Icon("star"), @Set($hit, true), "primary", "extra-small")
$hit = false
]])
  local view = View.new(runtime)
  equal(#runtime.frame.errors, 0)
  equal(#view.controls, 6)
  local widths, destructive = {}, false
  for _, mark in ipairs(marks(view)) do
    if mark[4].hl_group == "OpenUIButton" then
      widths[#widths + 1] = mark[4].end_col - mark[3]
    elseif mark[4].hl_group == "OpenUIError" then
      destructive = true
    end
  end
  equal(widths, { 3, 5, 7, 9, 3 })
  assert(destructive)
  assert(content(view):find("[   Destructive: Delete   ]", 1, true))
  focus(view, "lg")
  key("<CR>")
  equal(runtime.state["$hit"], true)
  equal(view.controls[view.focus].label, "X")
  view:close()
end

local function modal_sizes()
  for size, width in pairs({ sm = 32, md = 48, lg = 64 }) do
    local runtime = lang.Runtime.new()
    runtime:load(([[
root = Modal("Review", $open, [Buttons([save])], "%s")
save = Button("Save", @Set($saved, true))
$open = true
$saved = false
]]):format(size))
    local view = View.new(runtime)
    equal(#runtime.frame.errors, 0)
    equal(vim.fn.strdisplaywidth(lines(view)[1]), math.min(width, vim.o.columns - 6))
    focus(view, "save")
    key("<CR>")
    equal(runtime.state["$saved"], true)
    focus(view, "root/close")
    key("<CR>")
    equal(runtime.state["$open"], false)
    view:refresh()
    assert(not content(view):find("Review", 1, true))
    equal(#view.controls, 0)
    view:close()
  end
end

local function callout_dismissal()
  local runtime = lang.Runtime.new()
  runtime:load([[
root = Stack([notice, permanent, TextContent("Sibling")])
notice = Callout("success", "Saved", "Done", $visible)
permanent = Callout("info", "Persistent", "Details")
$visible = true
]])
  local view = View.new(runtime)
  equal(#runtime.frame.errors, 0)
  equal(#view.controls, 1)
  equal(view.controls[1].label, "Dismiss Saved")
  focus(view, "notice/dismiss")
  key("<CR>")
  equal(runtime.state["$visible"], false)
  runtime:set_state("$other", true)
  view:refresh()
  equal(#view.controls, 0)
  assert(not content(view):find("Saved", 1, true))
  assert(content(view):match("Persistent.-Sibling"))
  runtime:set_state("$visible", true)
  view:refresh()
  assert(content(view):match("Saved.-Persistent.-Sibling"))
  assert(vim.wait(4500, function()
    return runtime.state["$visible"] == false
  end))
  view:refresh()
  equal(#view.controls, 0)
  assert(not content(view):find("Saved", 1, true))
  assert(content(view):match("Persistent.-Sibling"))
  equal(#runtime.frame.errors, 0)
  view:close()
end

function M.run(root)
  local cases = {
    {
      "snapshot and mapping",
      function()
        snapshot(root)
      end,
    },
    { "generic children omit plain data", generic_children_omit_plain_data },
    { "Stack and Card align and justify on both axes", stack_and_card_layout },
    { "container wrapping, baselines and stretched boxes", container_wrapping_and_boxes },
    { "aligned keyboard control after wide characters", aligned_control },
    { "button sizes and activation", button_sizes },
    { "modal widths, embedded action and close", modal_sizes },
    { "bound and persistent callouts", callout_dismissal },
    {
      "button actions",
      function()
        interaction(root, "actions/002-one-action")
      end,
    },
    {
      "form event",
      function()
        interaction(root, "state/003-form-scope")
      end,
    },
    {
      "two-way binding",
      function()
        interaction(root, "state/002-binding-two-way")
      end,
    },
    { "validation and keyboard focus", validation },
    { "validation gates primary submissions", validation_gates_primary_submissions },
    { "streaming scalar children", scalar_children },
    {
      "nullable tags",
      function()
        nullable_list(
          'TagBlock(["A",null,"B"])',
          "tags",
          { "A", json.null, "B" },
          "‹A› ‹B›"
        )
      end,
    },
    {
      "nullable images",
      function()
        local images = {
          { src = "https://example.org/a.jpg", alt = "A" },
          json.null,
          { src = "https://example.org/b.jpg", alt = "B" },
        }
        nullable_list(
          "ImageGallery(" .. json.encode(images) .. ")",
          "images",
          images,
          "%[Image · A%]  %[Image · B%]"
        )
      end,
    },
    {
      "nullable slider",
      function()
        nullable_list(
          'Slider("score","discrete",0,10,1,[1,null,3],"Scores")',
          "defaultValue",
          { 1, json.null, 3 },
          "1 / 10.-3 / 10"
        )
      end,
    },
    { "streaming diff and cursor", streaming },
    { "pending required props omit the component", pending_required_props },
    { "stable regions across streaming and edits", stable_regions },
    { "selected tab survives an earlier late reference", streaming_tab_selection },
    { "required checkbox group needs a selection", required_checkbox_group },
    { "all nine validation rules block native submission", all_validation_rules },
    { "native URL and pattern validation matches Lang Core cases", url_and_pattern_validation },
    { "keyboard focus and plain-text description without true color", accessibility },
    { "theme in light and dark with terminal colors", themed_float },
    { "tool lifecycle and keyboard query retry", tools_in_float },
    {
      "mutation resubmission validates and runs the entire plan",
      mutation_resubmission_validates_and_runs_plan,
    },
    { "panels and unknown components", panels_and_unknown },
    { "streaming state submission", streaming_state_submission },
    { "choices, switches, slider and table edits", choices_and_table },
    {
      "source diagnostics and float count",
      function()
        source_diagnostics(root)
      end,
    },
    {
      "completed patch updates an open float",
      function()
        live_patch(root)
      end,
    },
    {
      "custom component, registered action and active prompt",
      function()
        custom_library(root)
      end,
    },
    {
      "file updates and replay",
      function()
        file_and_replay(root)
      end,
    },
    {
      "bundled OpenUI examples",
      function()
        bundled_examples(root)
      end,
    },
    {
      "installed help",
      function()
        installed_help(root)
      end,
    },
    {
      "example commands and completion from another directory",
      function()
        example_commands(root)
      end,
    },
    {
      "offline pickup write, refresh and submission",
      function()
        offline_pickup(root)
      end,
    },
    { "follow-up and URLs", conversation },
    { "tool-enabled chat prompt", tool_prompt },
    { "late fence discards provisional state in chat", chat_late_fence_discards_provisional_state },
    { "completed chat edits, transport failure and cancellation", chat_edits },
    { "SSE decoding", sse },
    { "health check detects the minimum curl version", health_checks_curl_version },
    { "loopback SSE completion and premature EOF", completion_over_loopback },
    { "512-child SSE burst and intermediate paint", coalesced_burst },
    { "extension registration, defaults and bindings", extension_setup },
    { "failed root replacement and repair", root_replacement },
  }
  local result = { name = "Neovim renderer and streaming", passed = 0, total = #cases }
  for _, case in ipairs(cases) do
    local ok, err = xpcall(case[2], debug.traceback)
    if ok then
      result.passed = result.passed + 1
    else
      io.stderr:write(case[1], "\n", err, "\n")
    end
  end
  return result
end

return M
