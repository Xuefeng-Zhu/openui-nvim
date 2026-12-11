---Pratt expressions and statement boundaries shared by streaming and edit merges.
local lexer = require("openui.lang.lexer")
local source_text = require("openui.lang.source")

local M = {}
local closing = { ["("] = ")", ["["] = "]", ["{"] = "}" }
local is_closing = { [")"] = true, ["]"] = true, ["}"] = true }
local precedence = {
  ["||"] = 1,
  ["&&"] = 2,
  ["=="] = 3,
  ["!="] = 3,
  [">"] = 4,
  ["<"] = 4,
  [">="] = 4,
  ["<="] = 4,
  ["+"] = 5,
  ["-"] = 5,
  ["*"] = 6,
  ["/"] = 6,
  ["%"] = 6,
}
local invalid = {}

---@class OpenUIExpr
---@field tag string
---@field [string] any Expression fields depend on the tag.

---@class OpenUIStatement
---@field name string
---@field kind "value"|"state"|"query"|"mutation"
---@field value OpenUIExpr
---@field source string

local function literal(value)
  return { tag = "literal", value = value }
end
M.literal = literal

local function key(token, source)
  if token.kind == "state" then
    return token.value:sub(2)
  end
  if token.kind == "name" or (token.kind == "literal" and type(token.value) == "string") then
    return token.value
  end
  if token.kind == "number" or token.kind == "literal" then
    return source:sub(token.start, token.stop - 1)
  end
  return "?"
end

local Expression = {}
Expression.__index = Expression

function Expression:peek()
  local token = self.tokens[self.index]
  return token and token.kind or ""
end

function Expression:take(kind)
  local token = self.tokens[self.index]
  if not token or (kind and token.kind ~= kind) then
    error(invalid, 0)
  end
  self.index = self.index + 1
  return token
end

function Expression:accept(kind)
  if self:peek() ~= kind then
    return false
  end
  self.index = self.index + 1
  return true
end

function Expression:sequence(stop)
  local items = {}
  while not self:accept(stop) do
    if not self:accept(",") then
      items[#items + 1] = self:expr(0)
    end
  end
  return items
end

function Expression:primary()
  local token = self:take()
  local kind, value = token.kind, token.value
  if kind == "literal" or kind == "number" then
    return literal(value)
  end
  if kind == "pending_state" then
    return { tag = "pending_state" }
  end
  if kind == "(" then
    local expr = self:expr(0)
    self:take(")")
    return expr
  end
  if kind == "[" then
    return { tag = "array", items = self:sequence("]") }
  end
  if kind == "{" then
    local items = {}
    while not self:accept("}") do
      if not self:accept(",") then
        local name = key(self:take(), self.source)
        self:take(":")
        items[#items + 1] = { name = name, value = self:expr(0) }
      end
    end
    return { tag = "object", items = items }
  end
  if kind == "name" or kind == "state" or kind == "function" then
    if kind == "state" and self:accept("=") then
      return { tag = "assign", name = value, value = self:expr(0) }
    end
    if kind ~= "state" and self:accept("(") then
      local args = self:sequence(")")
      if kind == "function" or (value:match("^[A-Z]") and not self.unprefixed[value]) then
        return { tag = "call", name = value, args = args, prefixed = kind == "function" }
      end
    end
    if kind ~= "function" then
      return { tag = "ref", name = value }
    end
  end
  error(invalid, 0)
end

function Expression:expr(minimum)
  local left
  if self:peek() == "!" or self:peek() == "-" then
    local op = self:take().kind
    left = { tag = "unary", op = op, value = self:expr(7) }
  else
    left = self:primary()
    while self:peek() == "." or self:peek() == "[" do
      if self:accept(".") then
        left = {
          tag = "access",
          value = left,
          key = literal(key(self:take(), self.source)),
          member = true,
        }
      else
        self:take("[")
        left = { tag = "access", value = left, key = self:expr(0), member = false }
        self:take("]")
      end
    end
  end
  while (precedence[self:peek()] or -1) >= minimum do
    local op = self:take().kind
    left = { tag = "binary", op = op, left = left, right = self:expr(precedence[op] + 1) }
  end
  if minimum == 0 and self:accept("?") then
    local yes = self:expr(0)
    self:take(":")
    left = { tag = "conditional", condition = left, yes = yes, no = self:expr(0) }
  end
  return left
end

local function statement(tokens, source, stop, unprefixed)
  if
    #tokens < 3
    or (tokens[1].kind ~= "name" and tokens[1].kind ~= "state")
    or tokens[2].kind ~= "="
  then
    return nil
  end
  local name = tokens[1].value
  local expression = setmetatable({
    tokens = tokens,
    source = source,
    index = 3,
    unprefixed = unprefixed,
  }, Expression)
  local ok, value = pcall(expression.expr, expression, 0)
  if not ok then
    if value == invalid then
      return nil
    end
    error(value, 0)
  end
  local kind = name:sub(1, 1) == "$" and "state" or "value"
  if
    value.tag == "call"
    and not value.prefixed
    and (value.name == "Query" or value.name == "Mutation")
  then
    kind = value.name:lower()
  end
  return {
    name = name,
    kind = kind,
    value = value,
    source = source_text.trim(source:sub(tokens[1].start, stop - 1)),
  }
end

---Complete only statements whose next non-whitespace byte rules out a ternary.
function M.scan(source, unprefixed, streaming_source)
  local tokens, open_string = lexer.lex(source)
  local completed, current, brackets, branches = {}, {}, {}, {}
  local consumed = 0
  for _, token in ipairs(tokens) do
    local kind = token.kind
    if kind == "\n" then
      if #brackets == 0 and #branches == 0 then
        local following = source:match("^%s*(%S)", token.stop)
        if not following then
          break
        end
        if following ~= "?" then
          completed[#completed + 1] = statement(current, source, token.start, unprefixed)
          current = {}
          consumed = token.stop - 1
        end
      end
    else
      local matched = not is_closing[kind] or brackets[#brackets] == kind
      if matched then
        if is_closing[kind] then
          brackets[#brackets] = nil
        elseif closing[kind] then
          brackets[#brackets + 1] = closing[kind]
        end
        if #brackets == 0 then
          if kind == "?" then
            branches[#branches + 1] = false
          elseif kind == ":" and #branches > 0 then
            branches[#branches] = true
          elseif lexer.value_tokens[kind] or kind == "}" then
            while branches[#branches] do
              branches[#branches] = nil
            end
          end
        end
        current[#current + 1] = token
      end
    end
  end
  local incomplete = #brackets > 0 or open_string
  local last = current[#current]
  -- Only the token at the raw chunk boundary can still grow. Earlier
  -- references with the same spelling must remain usable.
  if
    streaming_source
    and last
    and last.kind == "state"
    and last.stop == #source + 1
    and streaming_source:sub(-#last.value) == last.value
  then
    last.kind = "pending_state"
  end
  for i = #brackets, 1, -1 do
    current[#current + 1] =
      { kind = brackets[i], value = brackets[i], start = #source + 1, stop = #source + 1 }
  end
  return {
    completed = completed,
    tail = statement(current, source, #source + 1, unprefixed),
    consumed = consumed,
    incomplete = incomplete,
  }
end

return M
