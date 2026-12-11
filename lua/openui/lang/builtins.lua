---Built-in functions over evaluated values. Each is handled by the evaluator.
local json = require("openui.lang.json")
local values = require("openui.lang.values")
local M = {}
local NULL = json.null

local comparators =
  { ["=="] = true, ["!="] = true, ["<"] = true, [">"] = true, ["<="] = true, [">="] = true }

-- A deterministic Latin collation for hosts without a locale service.
-- Primary weights ignore case and accents, then accents and case break ties.
local latin = {}
for base, forms in pairs({
  a = "àÀáÁâÂãÃäÄåÅāĀăĂąĄ",
  c = "çÇćĆčČ",
  d = "ďĎ",
  e = "èÈéÉêÊëËēĒėĖęĘěĚ",
  g = "ğĞ",
  i = "ìÌíÍîÎïÏīĪįĮ",
  l = "łŁ",
  n = "ñÑńŃňŇ",
  o = "òÒóÓôÔõÕöÖøØōŌőŐ",
  r = "řŘ",
  s = "śŚšŠşŞ",
  t = "ťŤ",
  u = "ùÙúÚûÛüÜūŪůŮűŰ",
  y = "ýÝÿŸ",
  z = "źŹżŻžŽ",
}) do
  local i = 0
  for char in forms:gmatch("[\192-\255][\128-\191]+") do
    latin[char] = { base, math.floor(i / 2) + 1, i % 2 }
    i = i + 1
  end
end

latin["æ"], latin["Æ"] = { "ae", 1, 0 }, { "ae", 1, 1 }
latin["œ"], latin["Œ"] = { "oe", 1, 0 }, { "oe", 1, 1 }
latin["ß"], latin["ẞ"] = { "ss", 1, 0 }, { "ss", 1, 1 }

local function weights(text)
  local primary, accents, cases = {}, {}, {}
  for char in text:gmatch("[%z\1-\127\192-\255][\128-\191]*") do
    local letter = latin[char]
    local lower = char:lower()
    primary[#primary + 1] = letter and letter[1] or lower
    accents[#accents + 1] = string.char(letter and letter[2] or 0)
    cases[#cases + 1] = string.char(letter and letter[3] or (lower ~= char and 1 or 0))
  end
  return { table.concat(primary), table.concat(accents), table.concat(cases), text }
end

local function sort_key(value, collate)
  local numeric
  if type(value) == "number" and value == value then
    numeric = value
  end
  if type(value) == "string" and value ~= "" then
    numeric = values.parse_number(value)
  end
  local text = values.string(value)
  return numeric, collate and text or weights(text)
end

local function compare(a, b)
  if a < b then
    return -1
  end
  if b < a then
    return 1
  end
  return 0
end

local function sort(items, field, descending, collate)
  local decorated = {}
  for i, item in ipairs(items) do
    local numeric, key = sort_key(values.field(item, field), collate)
    decorated[i] = { number = numeric, key = key, index = i, value = item }
  end
  -- Insertion sort on small runs plus stable merge would also tolerate mixed
  -- numeric/text comparisons. The bottom-up merge alone preserves stability.
  local scratch = {}
  local function before(a, b)
    local result = 0
    if a.number ~= nil and b.number ~= nil then
      result = compare(a.number, b.number)
    elseif collate then
      result = collate(a.key, b.key)
    else
      for i = 1, #a.key do
        result = compare(a.key[i], b.key[i])
        if result ~= 0 then
          break
        end
      end
    end
    if result == 0 then
      return a.index < b.index
    end
    if descending then
      return result > 0
    end
    return result < 0
  end
  local width, size = 1, #decorated
  while width < size do
    for start = 1, size, 2 * width do
      local middle, stop = math.min(start + width, size + 1), math.min(start + 2 * width, size + 1)
      local left, right = start, middle
      for i = start, stop - 1 do
        if right == stop or (left < middle and before(decorated[left], decorated[right])) then
          scratch[i], left = decorated[left], left + 1
        else
          scratch[i], right = decorated[right], right + 1
        end
      end
    end
    decorated, scratch, width = scratch, decorated, width * 2
  end
  local result = json.array()
  for i, item in ipairs(decorated) do
    result[i] = item.value
  end
  return result
end

function M.call(name, args, collate)
  local first, field, option, target = args[1], args[2], args[3], args[4]
  local array = json.is_array(first)
  local items = array and first or {}
  if name == "Count" then
    return #items
  end
  if name == "First" or name == "Last" then
    local value = items[name == "First" and 1 or #items]
    if value ~= nil then
      return value
    end
    return NULL
  end
  if name == "Sum" or name == "Avg" or name == "Min" or name == "Max" then
    if #items == 0 then
      return 0
    end
    local total = 0
    if name == "Min" then
      total = math.huge
    end
    if name == "Max" then
      total = -math.huge
    end
    for _, item in ipairs(items) do
      local number = values.number(item)
      if name == "Min" then
        total = math.min(total, number)
      elseif name == "Max" then
        total = math.max(total, number)
      else
        total = total + number
      end
    end
    return name == "Avg" and total / #items or total
  end
  if name == "Sort" then
    if not array then
      if first ~= nil then
        return first
      end
      return NULL
    end
    return sort(items, values.string(field), option == "desc", collate)
  end
  if name == "Filter" then
    local result = json.array()
    local path = values.string(field)
    local op = (option == nil or option == NULL) and "==" or values.string(option)
    for _, item in ipairs(items) do
      local value = values.field(item, path)
      local match
      if op == "contains" then
        match = values.string(value):find(values.string(target), 1, true) ~= nil
      elseif comparators[op] then
        match = values.binary(op, value, target)
      end
      if match then
        result[#result + 1] = item
      end
    end
    return result
  end

  local function elementwise(value)
    if json.is_array(value) then
      local result = json.array()
      for i, item in ipairs(value) do
        result[i] = elementwise(item)
      end
      return result
    end
    local n = values.number(value)
    if name == "Abs" then
      return math.abs(n)
    end
    if name == "Floor" then
      return math.floor(n)
    end
    if name == "Ceil" then
      return math.ceil(n)
    end
    local factor = 10 ^ values.number(field)
    local scaled = n * factor
    if scaled ~= scaled or math.abs(scaled) == math.huge or factor == 0 then
      return scaled
    end
    local lower = math.floor(scaled)
    return (lower + (scaled - lower >= 0.5 and 1 or 0)) / factor
  end
  return elementwise(first)
end

return M
