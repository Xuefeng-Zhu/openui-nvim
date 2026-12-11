---The portable subset used by validation rules: classes, groups, anchors,
---alternation and quantifiers. The matcher tracks positions, avoiding backtracking
---over the same text for ambiguous repetitions such as (a|aa)*.
local json = require("openui.lang.json")
local is_space = require("openui.lang.values").is_space
local M = {}

local function characters(text)
  local result = {}
  for char in text:gmatch("[%z\1-\127\194-\244][\128-\191]*") do
    if #char == 4 then
      -- JavaScript regexes without flags consume UTF-16 code units.
      local a, b, c, d = char:byte(1, 4)
      local code = (a - 240) * 262144 + (b - 128) * 4096 + (c - 128) * 64 + d - 128
      local pair = code - 0x10000
      result[#result + 1] = json.utf8(0xD800 + math.floor(pair / 1024))
      result[#result + 1] = json.utf8(0xDC00 + pair % 1024)
    else
      result[#result + 1] = char
    end
  end
  return result
end

local classes = {
  d = function(char)
    return char:match("^%d$") ~= nil
  end,
  w = function(char)
    return char:match("^[A-Za-z0-9_]$") ~= nil
  end,
  s = is_space,
}
local escapes = { n = "\n", r = "\r", t = "\t", f = "\f", v = "\v" }

local function parse(pattern)
  local tokens, i = characters(pattern), 1
  local function take()
    local token = tokens[i]
    i = i + 1
    return token
  end

  local function unit(token)
    assert(token)
    if token ~= "\\" then
      return nil, token
    end
    local escape = assert(take())
    local lower = escape:lower()
    if classes[lower] then
      return function(c)
        return classes[lower](c) == (escape == lower)
      end
    end
    if escape == "x" or escape == "u" then
      local hex = {}
      for _ = 1, escape == "x" and 2 or 4 do
        local digit = assert(take())
        assert(digit:match("^%x$"))
        hex[#hex + 1] = digit
      end
      return nil, json.utf8(tonumber(table.concat(hex), 16))
    end
    return nil, escapes[escape] or escape
  end

  local function character_class()
    local inverted, tests = tokens[i] == "^", {}
    if inverted then
      take()
    end
    while tokens[i] ~= "]" do
      local matcher, first = unit(take())
      if first and tokens[i] == "-" and tokens[i + 1] ~= "]" then
        take()
        local _, last = unit(take())
        assert(last and first <= last)
        matcher = function(c)
          return c >= first and c <= last
        end
      end
      tests[#tests + 1] = matcher or function(c)
        return c == first
      end
    end
    take()
    return function(c)
      for _, test in ipairs(tests) do
        if test(c) then
          return not inverted
        end
      end
      return inverted
    end
  end

  local function integer()
    local start = i
    while tokens[i] and tokens[i]:match("^%d$") do
      i = i + 1
    end
    if i > start then
      return tonumber(table.concat(tokens, "", start, i - 1))
    end
  end

  local alternation
  local function term()
    local token = take()
    local node
    if token == "(" then
      if tokens[i] == "?" then
        take()
        assert(take() == ":")
      end
      node = alternation()
      assert(take() == ")")
    elseif token == "^" or token == "$" then
      node = { tag = token }
    else
      local matcher, char
      if token == "[" then
        matcher = character_class()
      elseif token == "." then
        matcher = function(c)
          return c ~= "\n" and c ~= "\r" and c ~= "\226\128\168" and c ~= "\226\128\169"
        end
      else
        assert(token ~= "*" and token ~= "+" and token ~= "?")
        matcher, char = unit(token)
      end
      node = { tag = "character", test = matcher or function(c)
        return c == char
      end }
    end
    local quantifier, minimum, maximum = tokens[i]
    if quantifier == "*" or quantifier == "+" or quantifier == "?" then
      take()
      minimum = quantifier == "+" and 1 or 0
      maximum = quantifier == "?" and 1 or math.huge
    elseif quantifier == "{" then
      local start = i
      take()
      minimum = integer()
      maximum = minimum
      if minimum and tokens[i] == "," then
        take()
        maximum = integer() or math.huge
      end
      if minimum and tokens[i] == "}" then
        take()
        assert(maximum >= minimum)
      else
        i, minimum = start, nil
      end
    end
    if minimum then
      if tokens[i] == "?" then
        take()
      end -- Greedy and lazy accept the same text.
      node = { tag = "repeat", child = node, min = minimum, max = maximum }
    end
    return node
  end

  function alternation()
    local choices = {}
    repeat
      local sequence = {}
      while tokens[i] and tokens[i] ~= "|" and tokens[i] ~= ")" do
        sequence[#sequence + 1] = term()
      end
      choices[#choices + 1] = { tag = "sequence", children = sequence }
      if tokens[i] ~= "|" then
        break
      end
      take()
    until false
    return { tag = "alternation", children = choices }
  end

  local root = alternation()
  assert(i > #tokens)
  return root
end

local function matches(root, text)
  local chars = characters(text)
  local last, cache = #chars + 1, {}
  local match

  local function advance(node, positions)
    local result = {}
    for pos in pairs(positions) do
      for after in pairs(match(node, pos)) do
        result[after] = true
      end
    end
    return result
  end

  function match(node, pos)
    local memo = cache[node]
    if not memo then
      memo = {}
      cache[node] = memo
    end
    if memo[pos] then
      return memo[pos]
    end
    local tag, result = node.tag, {}
    if tag == "character" then
      if chars[pos] and node.test(chars[pos]) then
        result[pos + 1] = true
      end
    elseif tag == "^" then
      if pos == 1 then
        result[pos] = true
      end
    elseif tag == "$" then
      if pos == last then
        result[pos] = true
      end
    elseif tag == "alternation" then
      for _, child in ipairs(node.children) do
        for after in pairs(match(child, pos)) do
          result[after] = true
        end
      end
    elseif tag == "sequence" then
      result[pos] = true
      for _, child in ipairs(node.children) do
        result = advance(child, result)
        if not next(result) then
          break
        end
      end
    else
      local positions, count = { [pos] = true }, 0
      repeat
        if count >= node.min then
          for after in pairs(positions) do
            result[after] = true
          end
        end
        if count >= node.max then
          break
        end
        local following = advance(node.child, positions)
        if not next(following) then
          break
        end
        count = count + 1
        if json.equal(positions, following) then
          for after in pairs(following) do
            result[after] = true
          end
          break
        end
        positions = following
      until false
    end
    memo[pos] = result
    return result
  end

  for pos = 1, last do
    if next(match(root, pos)) then
      return true
    end
  end
  return false
end

---Return nil for malformed or unsupported expressions.
function M.matches(text, pattern)
  local ok, result = pcall(function()
    return matches(parse(pattern), text)
  end)
  if ok then
    return result
  end
end

return M
