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

local function ipv4_number(part)
  if part:match("^0[xX]%x*$") then
    return values.parse_number(part:sub(1, 2) .. "0" .. part:sub(3))
  end
  if not part:match("^%d+$") then
    return nil
  end
  if part:sub(1, 1) == "0" then
    return values.parse_number("0o" .. part)
  end
  return tonumber(part)
end

local function valid_domain(host)
  if host:find("[%z\1-\32\127#%%/:<>?@%[%]\\^|]") then
    return false
  end
  local domain = host:gsub("%.$", "")
  local last = domain:match("([^.]+)$")
  if not last or (not last:match("^%d+$") and ipv4_number(last) == nil) then
    return true
  end

  -- WHATWG IPv4 accepts radix prefixes and abbreviations such as 127.1.
  local parts = {}
  for part in (domain .. "."):gmatch("([^.]*)%.") do
    local number = ipv4_number(part)
    if not number or #parts == 4 then
      return false
    end
    parts[#parts + 1] = number
  end
  for i = 1, #parts - 1 do
    if parts[i] > 255 then
      return false
    end
  end
  return parts[#parts] < 256 ^ (5 - #parts)
end

local function ipv6_width(side)
  if side == "" then
    return 0
  end
  local count = 0
  for group in (side .. ":"):gmatch("([^:]*):") do
    if #group > 4 or not group:match("^%x+$") then
      return nil
    end
    count = count + 1
  end
  return count
end

local function valid_ipv6(host)
  if host:find(".", 1, true) then
    local prefix, address = host:match("^(.*:)([^:]+)$")
    if not prefix then
      return false
    end
    local count = 0
    for part in (address .. "."):gmatch("([^.]*)%.") do
      if
        not part:match("^%d+$")
        or (#part > 1 and part:sub(1, 1) == "0")
        or tonumber(part) > 255
      then
        return false
      end
      count = count + 1
    end
    if count ~= 4 then
      return false
    end
    host = prefix .. "0:0"
  end
  local left, right = host:match("^(.-)::(.*)$")
  if left then
    local a, b = ipv6_width(left), ipv6_width(right)
    return a ~= nil and b ~= nil and a + b < 8
  end
  return ipv6_width(host) == 8
end

local network_schemes = { ftp = true, http = true, https = true, ws = true, wss = true }

local function url(value)
  if type(value) ~= "string" then
    return false
  end
  value = value:gsub("[\t\r\n]", ""):gsub("^[%z\1-\32]+", ""):gsub("[%z\1-\32]+$", "")
  local scheme, rest = value:match("^([A-Za-z][A-Za-z0-9+%.%-]*):(.*)$")
  if not scheme then
    return false
  end
  scheme = scheme:lower()
  local network = network_schemes[scheme]
  local authority
  if network then
    authority = rest:gsub("\\", "/"):match("^/*([^/?#]+)")
  elseif rest:sub(1, 2) == "//" then
    authority = rest:match("^//([^/?#]*)")
    if authority == "" then
      return true
    end
  else
    return true
  end
  if not authority then
    return false
  end
  local host_port = authority:match(".*@(.*)$") or authority
  local host, port
  if host_port:sub(1, 1) == "[" then
    host, port = host_port:match("^%[([^%]]+)%](:?%d*)$")
    if not host or not valid_ipv6(host) then
      return false
    end
  else
    host, port = host_port:match("^([^:%[%]]+)(:?%d*)$")
    if not host then
      return false
    end
    if network or scheme == "file" then
      host = host:gsub("%%(%x%x)", function(digits)
        return string.char(tonumber(digits, 16))
      end)
      if not valid_domain(host) then
        return false
      end
    elseif host:find("[%z\1-\32\127<>\\^|]") then
      return false
    end
  end
  if scheme == "file" then
    return host_port == authority and port == ""
  end
  return port == "" or (port:sub(1, 1) == ":" and (tonumber(port:sub(2)) or 0) <= 65535)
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
