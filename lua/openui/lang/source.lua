---Prepare raw model responses before lexing, including stored-message sections.
local M = {}
local prefix = "]]>openui:"

local function lines(source)
  return source:gmatch("[^\n]*\n?")
end

function M.trim(source)
  return (source:gsub("^%s+", ""):gsub("%s+$", ""))
end

function M.header(line)
  local finish = line:match("^%s*%$?[A-Za-z_][A-Za-z0-9_]*%s*=()")
  return finish ~= nil and line:sub(finish, finish) ~= "="
end

function M.content(source, final)
  local parts, include = {}, true
  local content_marker = prefix .. "content"
  for line in lines(source) do
    if line ~= "" then
      local text = line:gsub("\r?\n$", "")
      local marker = text:match("^%]%]>openui:([a-z]+)$") or text:match("^%]%]>openui:([a-z]+)%?")
      local at = text:find(content_marker .. "?", 1, true)
      if not at and text:sub(-#content_marker) == content_marker then
        at = #text - #content_marker + 1
      end
      if at then
        marker = "content"
      end
      local trailing = not final and line:sub(-1) ~= "\n"
      if marker and not trailing then
        if marker == "content" then
          parts, include = {}, true
        elseif marker ~= "end" then
          include = false
        end
      elseif include then
        if trailing then
          local partial = text:match("()%]%]>[^%s]*$")
          if text:sub(1, #prefix) == prefix or prefix:sub(1, #text) == text then
            line = ""
          elseif at then
            line = line:sub(1, at - 1)
          elseif partial and content_marker:sub(1, #text - partial + 1) == text:sub(partial) then
            line = line:sub(1, partial - 1)
          end
        end
        parts[#parts + 1] = line
      end
    end
  end
  return table.concat(parts)
end

local function fence_quote(line, quote, allow)
  if not quote and not allow then
    return nil
  end
  local i = 1
  while i <= #line do
    local char = line:sub(i, i)
    if quote then
      if char == "\\" then
        i = i + 1
      elseif char == quote then
        quote = nil
      end
    elseif char == '"' or char == "'" then
      quote = char
    elseif char == "#" or line:sub(i, i + 1) == "//" then
      break
    end
    i = i + 1
  end
  return quote == '"' and quote or nil
end

local function strip_comments(source)
  local parts, start, i, quote = {}, 1, 1, nil
  while i <= #source do
    local offset = source:find("['\"/#]", i)
    if quote then
      offset = source:find("[\\\\" .. quote .. "]", i)
    end
    if not offset then
      break
    end
    local char = source:sub(offset, offset)
    i = offset + 1
    if quote then
      if char == "\\" then
        i = i + 1
      else
        quote = nil
      end
    elseif char == '"' or char == "'" then
      quote = char
    elseif char == "#" or source:sub(offset, offset + 1) == "//" then
      parts[#parts + 1] = source:sub(start, offset - 1)
      i = source:find("\n", i, true) or (#source + 1)
      start = i
    end
  end
  parts[#parts + 1] = source:sub(start)
  return table.concat(parts)
end

function M.prepare(source, final)
  local blocks, outside = {}, {}
  local block, skip, quote
  for line in lines(M.content(source, final)) do
    local stripped = line:gsub("^[ \t]*", "")
    if not quote and stripped:sub(1, 3) == "```" and not stripped:find("```", 4, true) then
      if block then
        block, skip = nil, nil
      else
        local rest = stripped:sub(4):gsub("^[ \t]*", "")
        local tag, pos = rest:match("^([%w_+-]+)()")
        if
          tag
          and not M.header(rest)
          and (rest:sub(pos, pos) == "" or rest:sub(pos, pos):match("%s"))
        then
          rest = rest:sub(pos):gsub("^[ \t]*", "")
        else
          tag = nil
        end
        block, skip = {}, tag == "openui-js"
        if not skip then
          blocks[#blocks + 1] = block
          if rest:find("%S") then
            block[#block + 1] = rest
            quote = fence_quote(rest, nil, true)
          end
        end
      end
    elseif not block then
      outside[#outside + 1] = line
      quote = fence_quote(line, quote, M.header(line))
    elseif not skip then
      block[#block + 1] = line
      quote = fence_quote(line, quote, true)
    end
  end
  local fenced, fenced_program = {}, false
  for _, group in ipairs(blocks) do
    fenced[#fenced + 1] = table.concat(group)
    for _, line in ipairs(group) do
      local stripped = M.trim(line)
      if stripped ~= "" and stripped:sub(1, 1) ~= "#" and stripped:sub(1, 2) ~= "//" then
        fenced_program = fenced_program or M.header(line)
        break
      end
    end
  end
  local raw_program = false
  for _, line in ipairs(outside) do
    if M.header(line) then
      raw_program = true
      break
    end
  end
  local chosen = table.concat(outside)
  if fenced_program or (#fenced > 0 and not raw_program) then
    local fenced_text = table.concat(fenced, "\n")
    if fenced_text ~= "" then
      chosen = fenced_text
    end
  end
  -- Keep trailing newlines so the statement scanner can detect stable boundaries.
  return (strip_comments(chosen):gsub("^%s+", ""))
end

return M
