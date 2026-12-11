---Validation of native input values, independent of any renderer.
local json = require("openui.lang.json")
local regex = require("openui.lang.regex")
local values = require("openui.lang.values")
local M = {}

local function numeric(value)
  if type(value) == "number" and value == value then
    return value
  end
  if type(value) == "string" then
    return values.parse_float(value)
  end
end

local function url(value)
  if type(value) ~= "string" then
    return false
  end
  local authority = value:match("^[A-Za-z][A-Za-z0-9+%.%-]*://([^/?#]+)")
  if not authority or authority:find("[%s%z\\]") then
    return false
  end
  authority = authority:match(".*@(.*)$") or authority
  local host, port
  if authority:sub(1, 1) == "[" then
    host, port = authority:match("^(%[[%w:%.%%%-]+%])(:?%d*)$")
    if not host or not host:find(":", 1, true) then
      return false
    end
  else
    host, port = authority:match("^([^:%[%]]+)(:?%d*)$")
  end
  return host ~= nil
    and (port == "" or (port:sub(1, 1) == ":" and (tonumber(port:sub(2)) or 0) <= 65535))
end

local validators = {
  required = function(value)
    if json.kind(value) == "object" then
      for _, checked in pairs(value) do
        if checked ~= false then
          return
        end
      end
      return "At least one option is required"
    end
  end,
  email = function(value)
    if type(value) ~= "string" or not regex.matches(value, [[^[^\s@]+@[^\s@]+\.[^\s@]+$]]) then
      return "Please enter a valid email"
    end
  end,
  url = function(value)
    if not url(value) then
      return "Please enter a valid URL"
    end
  end,
  numeric = function(value)
    if numeric(value) == nil then
      return "Must be a number"
    end
  end,
  pattern = function(value, pattern)
    if
      type(value) == "string"
      and type(pattern) == "string"
      and regex.matches(value, pattern) == false
    then
      return "Invalid format"
    end
  end,
}

---Return the first failing rule's message, or nil if validation passes.
---@param value any
---@param rules? table
---@return string?
function M.validate_field(value, rules)
  if type(rules) ~= "table" or rules == json.null then
    return nil
  end
  local empty = value == nil
    or value == json.null
    or value == ""
    or (type(value) == "table" and not next(value))
  for _, key in ipairs(json.keys(rules)) do
    local parameter = rules[key]
    if parameter ~= false and parameter ~= json.null then
      if empty then
        if key == "required" then
          return "This field is required"
        end
      elseif validators[key] then
        local message = validators[key](value, parameter)
        if message then
          return message
        end
      elseif key == "min" or key == "max" or key == "minLength" or key == "maxLength" then
        local measured
        if key == "min" or key == "max" then
          measured = numeric(value)
        elseif type(value) == "string" then
          measured = values.utf16_length(value)
        end
        if measured then
          local limit = values.number(parameter)
          if key:sub(1, 3) == "min" and measured < limit then
            return "Must be at least " .. values.string(parameter)
          end
          if key:sub(1, 3) == "max" and measured > limit then
            return "Must be no more than " .. values.string(parameter)
          end
        end
      end
    end
  end
end

return M
