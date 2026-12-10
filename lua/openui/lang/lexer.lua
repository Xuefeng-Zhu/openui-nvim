local json = require("openui.lang.json")

local M = {}
local name_pattern = "^[$@]?[A-Za-z_][A-Za-z0-9_]*"
local operators =
  { ["=="] = true, ["!="] = true, [">="] = true, ["<="] = true, ["&&"] = true, ["||"] = true }
local punctuation = "=><+-*/%!?:.,()[]{}&|"
local literals = { ["true"] = true, ["false"] = false, ["null"] = json.null }
local value_tokens =
  { name = true, state = true, literal = true, number = true, [")"] = true, ["]"] = true }
local escapes = { n = "\n", t = "\t", ["\\"] = "\\", ["'"] = "'" }
local json_escapes =
  { n = "\n", t = "\t", ["\\"] = "\\", ['"'] = '"', ["/"] = "/", r = "\r", b = "\b", f = "\f" }

---@class OpenUIToken
---@field kind string
---@field value string|number|boolean|table|userdata
---@field start integer Byte offset, inclusive.
---@field stop integer Byte offset, exclusive.

local function quoted(source, start, quote)
  local parts, i = {}, start + 1
  while i <= #source do
    local char = source:sub(i, i)
    i = i + 1
    if char == quote then
      return table.concat(parts), i, false
    end
    if char == "\\" and i <= #source then
      char = source:sub(i, i)
      i = i + 1
      if quote == '"' and char == "u" then
        local unicode, stop = json.unicode_escape(source, i)
        if unicode then
          char, i = unicode, stop
        end
      else
        char = (quote == '"' and json_escapes or escapes)[char] or char
      end
    end
    parts[#parts + 1] = char
  end
  return table.concat(parts), i, true
end

---@param source string Prepared OpenUI source.
---@return OpenUIToken[] tokens
---@return boolean open_string
function M.lex(source)
  local tokens, i, open_string = {}, 1, false
  while i <= #source do
    local char = source:sub(i, i)
    local previous = tokens[#tokens]
    local kind, value, stop
    if char == '"' or char == "'" then
      kind = "literal"
      value, stop, open_string = quoted(source, i, char)
    else
      local digits
      if char:match("%d") or (char == "-" and not (previous and value_tokens[previous.kind])) then
        digits = source:match("^-?%d+", i)
      end
      if digits then
        stop = i + #digits
        local fraction = source:match("^%.%d+", stop) or ""
        stop = stop + #fraction
        local exponent = source:match("^[eE][+-]?%d*", stop) or ""
        stop = stop + #exponent
        kind, value = "number", tonumber(digits .. fraction .. exponent) or json.null
      elseif char == "\n" or source:sub(i, i + 1) == "\r\n" then
        kind, value, stop = "\n", "\n", i + (char == "\n" and 1 or 2)
      elseif char:match("[$@A-Za-z_]") then
        local name = source:match(name_pattern, i)
        if name then
          stop = i + #name
          if literals[name] ~= nil then
            kind, value = "literal", literals[name]
          elseif char == "$" then
            kind, value = "state", name
          elseif char == "@" then
            kind, value = "function", name:sub(2)
          else
            kind, value = "name", name
          end
        end
      elseif punctuation:find(char, 1, true) then
        local pair = source:sub(i, i + 1)
        kind = operators[pair] and pair or char
        stop = i + #kind
        if kind == "&" or kind == "|" then
          kind = kind .. kind
        end
        value = kind
      end
    end
    if kind then
      tokens[#tokens + 1] = { kind = kind, value = value, start = i, stop = stop }
    end
    i = stop or (i + 1)
  end
  return tokens, open_string
end

M.value_tokens = value_tokens
return M
