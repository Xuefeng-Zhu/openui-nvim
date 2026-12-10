assert(vim == nil, "The standalone core check must run without Neovim globals")

local root = debug.getinfo(1, "S").source:sub(2):match("^(.*[/])") or ""
package.path = root .. "../lua/?.lua;" .. root .. "../lua/?/init.lua;" .. package.path

local lang = require("openui.lang")
local stream = lang.StreamingParser.new()
local runtime = lang.Runtime.new()
stream:push('$note = null\nroot = TextContent("Hello')
stream:push(' world")')
local frame = runtime:load(stream:finish())
assert(#frame.errors == 0)
assert(frame.root.type == "TextContent" and frame.root.props.text == "Hello world")
assert(frame.state["$note"] == lang.null)
