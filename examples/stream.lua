---Run from the project root with nvim --headless -u NONE -l examples/stream.lua.
local directory = debug.getinfo(1, "S").source:sub(2):match("^(.*[/])") or "./"
package.path = directory .. "../lua/?.lua;" .. directory .. "../lua/?/init.lua;" .. package.path

local lang = require("openui").lang
local json = require("openui.lang.json")
local parser = lang.StreamingParser.new()
local runtime = lang.Runtime.new(nil, {
  on_event = function(event)
    print(json.encode(event))
  end,
})

runtime:subscribe(function(frame)
  if frame.root then
    print(
      ("%s %s (%d unresolved)"):format(
        frame.program.final and "Final" or "Stream",
        frame.root.type,
        #frame.program.unresolved
      )
    )
  end
end)
runtime:start()

for _, chunk in ipairs({
  'root = Stack([title, form])\ntitle = TextContent("Pickup',
  ' notes")\nform = Form("pickup", buttons, [control])\n',
  'control = FormControl("Note", note)\nnote = Input("note", "Where should we leave it?", null, {required: true})\n',
  'buttons = Buttons([save])\nsave = Button("Save", @ToAssistant("Save the pickup note"))\n',
}) do
  runtime:load(parser:push(chunk))
end
runtime:load(parser:finish())
lang.interactions.write(runtime, "note", "Leave it at reception.")
assert(lang.interactions.click(runtime, "save"))
runtime:close()
