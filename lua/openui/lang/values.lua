---OpenUI coercion, operators and member access.
local json = require("openui.lang.json")
local model = require("openui.lang.model")
local M = {}
local NULL = json.null

local spaces = {}
for _, code in ipairs({
  9,
  10,
  11,
  12,
  13,
  32,
  0xA0,
  0x1680,
  0x2028,
  0x2029,
  0x202F,
  0x205F,
  0x3000,
  0xFEFF,
}) do
  spaces[json.utf8(code)] = true
end
for code = 0x2000, 0x200A do
  spaces[json.utf8(code)] = true
end

function M.trim(text, keep_right)
  local first, last
  for start, char, stop in text:gmatch("()([%z\1-\127\192-\255][\128-\191]*)()") do
    if not spaces[char] then
      first, last = first or start, stop - 1
    end
  end
  if not first then
    return ""
  end
  return text:sub(first, keep_right and #text or last)
end

function M.utf16_length(text)
  local _, chars = text:gsub("[^\128-\191]", "")
  local _, pairs = text:gsub("[\240-\244]", "")
  return chars + pairs
end

local function decimal(text)
  local sign = text:match("^[+-]") or ""
  local unsigned = text:sub(#sign + 1)
  if unsigned:sub(1, 8) == "Infinity" then
    return sign == "-" and -math.huge or math.huge, #sign + 8
  end
  local significand = unsigned:match("^%d+%.?%d*") or unsigned:match("^%.%d+")
  if not significand then
    return nil
  end
  local exponent = unsigned:match("^[eE][+-]?%d+", #significand + 1) or ""
  local number = tonumber(sign .. significand .. exponent)
  return number and number + 0.0, #sign + #significand + #exponent
end

function M.parse_float(text)
  return (decimal(M.trim(text, true)))
end

function M.parse_number(text)
  text = M.trim(text)
  if text == "" then
    return 0
  end
  local prefix, digits = text:match("^0([xXbBoO])([0-9a-fA-F]+)$")
  if prefix then
    local base = ({ x = 16, b = 2, o = 8 })[prefix:lower()]
    local total = 0.0
    for digit in digits:gmatch(".") do
      local n = tonumber(digit, 16)
      if n >= base then
        return nil
      end
      total = total * base + n
    end
    return total
  end
  local number, stop = decimal(text)
  if stop == #text then
    return number
  end
end

function M.number(value)
  if value == true then
    return 1
  end
  if type(value) == "string" then
    value = M.parse_number(value)
  end
  if type(value) == "number" and value == value then
    return value + 0.0
  end
  return 0
end

function M.truthy(value)
  return value ~= nil
    and value ~= NULL
    and value ~= false
    and value ~= 0
    and value ~= ""
    and (type(value) ~= "number" or value == value)
end

local function number_text(value)
  if value == 0 then
    return "0"
  end
  if value ~= value then
    return "NaN"
  end
  if value == math.huge then
    return "Infinity"
  end
  if value == -math.huge then
    return "-Infinity"
  end
  local text
  for digits = 1, 17 do
    text = ("%." .. digits .. "g"):format(value)
    if tonumber(text) == value then
      break
    end
  end
  local mantissa, exponent = text:match("^(.+)e([+-]%d+)$")
  if not exponent then
    return text
  end
  local power = tonumber(exponent)
  if power < -6 or power >= 21 then
    return ("%se%+d"):format(mantissa, power)
  end
  local sign = mantissa:match("^%-") or ""
  local digits = mantissa:gsub("[.%-]", "")
  local point = 1 + power
  if point <= 0 then
    return sign .. "0." .. ("0"):rep(-point) .. digits
  end
  if point >= #digits then
    return sign .. digits .. ("0"):rep(point - #digits)
  end
  return sign .. digits:sub(1, point) .. "." .. digits:sub(point + 1)
end

function M.string(value)
  local kind = json.kind(value)
  if kind == "nil" or kind == "null" then
    return ""
  end
  if kind == "string" then
    return value
  end
  if kind == "boolean" then
    return tostring(value)
  end
  if kind == "number" then
    return number_text(value)
  end
  if kind == "array" then
    local parts = {}
    for i, item in ipairs(value) do
      parts[i] = M.string(item)
    end
    return table.concat(parts, ",")
  end
  return "[object Object]"
end

local function objectlike(kind)
  return kind == "array" or kind == "object"
end

function M.equal(left, right)
  if left == nil then
    left = NULL
  end
  if right == nil then
    right = NULL
  end
  local a, b = json.kind(left), json.kind(right)
  if a == b then
    return left == right
  end
  if a == "null" or b == "null" then
    return false
  end
  if a == "boolean" then
    return M.equal(M.number(left), right)
  end
  if b == "boolean" then
    return M.equal(left, M.number(right))
  end
  if a == "number" and b == "string" then
    return left == M.parse_number(right)
  end
  if b == "number" and a == "string" then
    return M.parse_number(left) == right
  end
  if objectlike(a) and (b == "string" or b == "number") then
    return M.equal(M.string(left), right)
  end
  if objectlike(b) and (a == "string" or a == "number") then
    return M.equal(left, M.string(right))
  end
  return false
end

function M.binary(op, left, right)
  if op == "==" then
    return M.equal(left, right)
  end
  if op == "!=" then
    return not M.equal(left, right)
  end
  if op == "+" and (type(left) == "string" or type(right) == "string") then
    return M.string(left) .. M.string(right)
  end
  local a, b = M.number(left), M.number(right)
  if op == "+" then
    return a + b
  end
  if op == "-" then
    return a - b
  end
  if op == "*" then
    return a * b
  end
  if op == ">" then
    return a > b
  end
  if op == "<" then
    return a < b
  end
  if op == ">=" then
    return a >= b
  end
  if op == "<=" then
    return a <= b
  end
  if b == 0 then
    return 0
  end
  if op == "/" then
    return a / b
  end
  return math.fmod(a, b)
end

local query_keys = { __openui_loading = true, __openui_refetching = true, __openui_errors = true }

local function property(value, key)
  if query_keys[key] then
    return NULL
  end
  local kind = json.kind(value)
  if
    kind == "object"
    and not model.is(value, "element")
    and not model.is(value, "action")
    and not model.is(value, "binding")
  then
    local item = value[key]
    if item ~= nil then
      return item
    end
  elseif kind == "array" then
    if key == "length" then
      return #value
    end
    if key == "0" or key:match("^[1-9]%d*$") then
      local item = value[tonumber(key) + 1]
      if item ~= nil then
        return item
      end
    end
  elseif kind == "string" then
    if key == "length" then
      return M.utf16_length(value)
    end
    if key == "0" or key:match("^[1-9]%d*$") then
      local index = tonumber(key)
      for char in value:gmatch("[%z\1-\127\192-\255][\128-\191]*") do
        if #char == 4 then
          if index < 2 then
            local a, b, c, d = char:byte(1, 4)
            local code = (a - 240) * 262144 + (b - 128) * 4096 + (c - 128) * 64 + d - 128 - 0x10000
            return json.utf8(
              index == 0 and (0xD800 + math.floor(code / 1024)) or (0xDC00 + code % 1024)
            )
          end
          index = index - 2
        else
          if index == 0 then
            return char
          end
          index = index - 1
        end
      end
    end
  end
  return NULL
end

function M.access(value, key, member)
  if key == nil or key == NULL then
    return NULL
  end
  if json.is_array(value) then
    if member and key ~= "length" then
      local plucked = json.array()
      for i, item in ipairs(value) do
        plucked[i] = property(item, key)
      end
      return plucked
    end
    if not member and (type(key) ~= "number" or key % 1 ~= 0) then
      return NULL
    end
  end
  return property(value, M.string(key))
end

function M.field(value, field)
  for key in field:gmatch("[^.]+") do
    if json.is_array(value) and key:match("^%d+$") then
      value = M.access(value, tonumber(key), false)
    else
      value = M.access(value, key, true)
    end
  end
  return value
end

return M
