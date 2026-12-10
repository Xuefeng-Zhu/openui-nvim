---JSON values shared by the language and the host.
local M = {}
local editor = rawget(_G, "vim")
local native = editor and editor.json
M.null = editor and editor.NIL
  or setmetatable({}, {
    __tostring = function()
      return "null"
    end,
  })

local array_mt = { __openui_array = true }
local orders = setmetatable({}, { __mode = "k" })

function M.array(items)
  return setmetatable(items or {}, array_mt)
end

function M.object(value, order)
  if order then
    orders[value] = order
  end
  return value
end

function M.is_array(value)
  if type(value) ~= "table" or value == M.null then
    return false
  end
  if getmetatable(value) == array_mt then
    return true
  end
  if orders[value] or #value == 0 then
    return false
  end
  local count = 0
  for key in pairs(value) do
    if type(key) ~= "number" or key < 1 or key > #value or key % 1 ~= 0 then
      return false
    end
    count = count + 1
  end
  return count == #value
end

function M.kind(value)
  if value == M.null then
    return "null"
  end
  if type(value) == "table" then
    return M.is_array(value) and "array" or "object"
  end
  return type(value)
end

---Return source order for decoded objects. Host-built objects can supply an order explicitly.
function M.keys(value)
  local keys, seen, added = {}, {}, {}
  for _, key in ipairs(orders[value] or {}) do
    if value[key] ~= nil then
      keys[#keys + 1], seen[key] = key, true
    end
  end
  for key in pairs(value) do
    if not seen[key] then
      added[#added + 1] = key
    end
  end
  table.sort(added)
  for _, key in ipairs(added) do
    keys[#keys + 1] = key
  end
  return keys
end

function M.read(path)
  local file, err = io.open(path, "rb")
  if not file then
    return nil, err
  end
  local content = file:read("*a")
  file:close()
  return content
end

function M.utf8(code)
  if code < 0x80 then
    return string.char(code)
  end
  if code < 0x800 then
    return string.char(0xC0 + math.floor(code / 64), 0x80 + code % 64)
  end
  if code < 0x10000 then
    return string.char(
      0xE0 + math.floor(code / 4096),
      0x80 + math.floor(code / 64) % 64,
      0x80 + code % 64
    )
  end
  return string.char(
    0xF0 + math.floor(code / 262144),
    0x80 + math.floor(code / 4096) % 64,
    0x80 + math.floor(code / 64) % 64,
    0x80 + code % 64
  )
end

---Read four hex digits and combine a following low surrogate where present.
function M.unicode_escape(source, index)
  local hex = source:match("^(%x%x%x%x)", index)
  if not hex then
    return nil
  end
  local code = tonumber(hex, 16)
  index = index + 4
  if code >= 0xD800 and code <= 0xDBFF and source:sub(index, index + 1) == "\\u" then
    local low = tonumber(source:match("^(%x%x%x%x)", index + 2) or "", 16)
    if low and low >= 0xDC00 and low <= 0xDFFF then
      code = 0x10000 + (code - 0xD800) * 1024 + low - 0xDC00
      index = index + 6
    end
  end
  return M.utf8(code), index
end

local escapes = {
  ['"'] = '"',
  ["\\"] = "\\",
  ["/"] = "/",
  b = "\b",
  f = "\f",
  n = "\n",
  r = "\r",
  t = "\t",
}

local function decode_ordered(source)
  local i = 1
  local function fail()
    error("Invalid JSON at byte " .. i, 0)
  end

  local function skip()
    i = source:match("^[ \t\r\n]*()", i)
  end

  local function string_value()
    local parts = {}
    i = i + 1
    while i <= #source do
      local offset = source:find('["\\%z\1-\31]', i) or (#source + 1)
      parts[#parts + 1] = source:sub(i, offset - 1)
      i = offset + 1
      local char = source:sub(offset, offset)
      if char == '"' then
        return table.concat(parts)
      end
      if char ~= "\\" then
        fail()
      end
      char = source:sub(i, i)
      if char == "u" then
        local decoded, next_index = M.unicode_escape(source, i + 1)
        if not decoded then
          fail()
        end
        parts[#parts + 1], i = decoded, next_index
      elseif escapes[char] then
        parts[#parts + 1], i = escapes[char], i + 1
      else
        fail()
      end
    end
    fail()
  end

  local parse
  local function collection(object)
    local value = object and {} or M.array()
    local keys, closing = {}, object and "}" or "]"
    if object then
      orders[value] = keys
    end
    i = i + 1
    skip()
    if source:sub(i, i) ~= closing then
      while true do
        if object then
          if source:sub(i, i) ~= '"' then
            fail()
          end
          local key = string_value()
          if value[key] == nil then
            keys[#keys + 1] = key
          end
          skip()
          if source:sub(i, i) ~= ":" then
            fail()
          end
          i = i + 1
          value[key] = parse()
        else
          value[#value + 1] = parse()
        end
        skip()
        if source:sub(i, i) ~= "," then
          break
        end
        i = i + 1
        skip()
      end
    end
    if source:sub(i, i) ~= closing then
      fail()
    end
    i = i + 1
    return value
  end

  function parse()
    skip()
    local char = source:sub(i, i)
    if char == '"' then
      return string_value()
    end
    if char == "{" or char == "[" then
      return collection(char == "{")
    end
    if source:sub(i, i + 3) == "null" then
      i = i + 4
      return M.null
    end
    if source:sub(i, i + 3) == "true" then
      i = i + 4
      return true
    end
    if source:sub(i, i + 4) == "false" then
      i = i + 5
      return false
    end
    local digits = source:match("^-?%d+", i)
    if not digits or digits:match("^-?0%d") then
      fail()
    end
    local rest = i + #digits
    local fraction = source:match("^%.%d+", rest) or ""
    local exponent = source:match("^[eE][+-]?%d+", rest + #fraction) or ""
    i = rest + #fraction + #exponent
    return tonumber(digits .. fraction .. exponent)
  end

  local value = parse()
  skip()
  if i <= #source then
    fail()
  end
  return value
end

---LibrarySpec needs source key order, which vim.json.decode does not preserve.
function M.decode(source, ordered)
  if native and not ordered then
    local value = native.decode(source)
    local function mark_arrays(item)
      if type(item) ~= "table" then
        return
      end
      if editor.islist(item) then
        setmetatable(item, array_mt)
      end
      for _, child in pairs(item) do
        mark_arrays(child)
      end
    end
    mark_arrays(value)
    return value
  end
  return decode_ordered(source)
end

function M.load(path, ordered)
  return M.decode(assert(M.read(path)), ordered)
end

function M.equal(left, right)
  if left == right then
    return true
  end
  if
    type(left) ~= "table"
    or type(right) ~= "table"
    or M.kind(left) ~= M.kind(right)
    or left == M.null
    or right == M.null
  then
    return false
  end
  for key, value in pairs(left) do
    if not M.equal(value, right[key]) then
      return false
    end
  end
  for key in pairs(right) do
    if left[key] == nil then
      return false
    end
  end
  return true
end

function M.copy(value)
  if type(value) ~= "table" or value == M.null then
    return value
  end
  local copy = M.is_array(value) and M.array() or {}
  for key, item in pairs(value) do
    copy[key] = M.copy(item)
  end
  if orders[value] then
    orders[copy] = orders[value]
  end
  local mt = getmetatable(value)
  if type(mt) == "table" then
    setmetatable(copy, mt)
  end
  return copy
end

local function quote(value)
  local substitutions = {
    ['"'] = '\\"',
    ["\\"] = "\\\\",
    ["\n"] = "\\n",
    ["\r"] = "\\r",
    ["\t"] = "\\t",
    ["\b"] = "\\b",
    ["\f"] = "\\f",
  }
  return '"'
    .. value:gsub('[%z\1-\31"\\]', function(c)
      return substitutions[c] or ("\\u%04x"):format(c:byte())
    end)
    .. '"'
end
M.quote = quote

function M.encode(value)
  local kind = M.kind(value)
  if kind == "null" or kind == "nil" then
    return "null"
  end
  if kind == "string" then
    return quote(value)
  end
  if kind == "boolean" then
    return tostring(value)
  end
  if kind == "number" then
    if value ~= value or math.abs(value) == math.huge then
      return "null"
    end
    return ("%.17g"):format(value)
  end
  local parts = {}
  if kind == "array" then
    for i, item in ipairs(value) do
      parts[i] = M.encode(item)
    end
    return "[" .. table.concat(parts, ",") .. "]"
  end
  assert(kind == "object", "Cannot encode " .. kind)
  for _, key in ipairs(M.keys(value)) do
    parts[#parts + 1] = quote(tostring(key)) .. ":" .. M.encode(value[key])
  end
  return "{" .. table.concat(parts, ",") .. "}"
end

return M
