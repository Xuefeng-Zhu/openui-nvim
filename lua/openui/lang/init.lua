---Pure Lua OpenUI Lang parser and runtime.
local Parser = require("openui.lang.parser")
local serialization = require("openui.lang.serialize")
local model = require("openui.lang.model")
local json = require("openui.lang.json")

return {
  LibrarySpec = require("openui.lang.library"),
  StreamingParser = Parser,
  Runtime = require("openui.lang.runtime"),
  parse = Parser.parse,
  merge = require("openui.lang.editing").merge,
  serialize = serialization.serialize,
  summarize = serialization.summarize,
  replay = require("openui.lang.headless").replay,
  interactions = require("openui.lang.interactions"),
  validate_field = require("openui.lang.validation").validate_field,
  null = json.null,
  array = json.array,
  is_element = function(value)
    return model.is(value, "element")
  end,
  is_binding = function(value)
    return model.is(value, "binding")
  end,
  is_action = function(value)
    return model.is(value, "action")
  end,
}
