---Compose text rows with byte-addressed styles and controls.
local M = {}

---@class OpenUIRegion
---@field key string
---@field label string
---@field activate fun()
---@field disabled boolean
---@class OpenUISpan
---@field text string
---@field hl? string
---@field control? OpenUIRegion
---@field key? string
---@field decorative? boolean
---@alias OpenUIRow OpenUISpan[]
---@alias OpenUIBlock OpenUIRow[]

M.width = vim.fn.strdisplaywidth

function M.span(text, hl, control)
  return { text = text, hl = hl, control = control }
end

function M.clean(text)
  return (text:gsub("\t", "    "):gsub("[%z\1-\8\11-\31\127]", " "))
end

function M.row_width(row)
  local width = 0
  for _, piece in ipairs(row) do
    width = width + M.width(piece.text)
  end
  return width
end

function M.block_width(block)
  local width = 0
  for _, row in ipairs(block) do
    width = math.max(width, M.row_width(row))
  end
  return width
end

function M.pad(row, width, right)
  local count = width - M.row_width(row)
  if count <= 0 then
    return row
  end
  local space = M.span((" "):rep(count))
  local padded = {}
  if right then
    padded[1] = space
  end
  vim.list_extend(padded, row)
  if not right then
    padded[#padded + 1] = space
  end
  return padded
end

---Wrap one span at display-cell boundaries, retaining its style and control.
local function wrap_span(span, block, max_width)
  local remaining = span.text
  while remaining ~= "" do
    local row = block[#block]
    local available = max_width - M.row_width(row)
    local length = #remaining
    if M.width(remaining) > available then
      local low, high = 0, vim.fn.strchars(remaining)
      while low < high do
        local middle = math.floor((low + high + 1) / 2)
        if M.width(vim.fn.strcharpart(remaining, 0, middle)) <= available then
          low = middle
        else
          high = middle - 1
        end
      end
      length = #vim.fn.strcharpart(remaining, 0, low)
    end
    if length > 0 then
      row[#row + 1] = M.span(remaining:sub(1, length), span.hl, span.control)
      remaining = remaining:sub(length + 1)
    elseif #row == 0 then
      local first = vim.fn.strcharpart(remaining, 0, 1)
      row[1] = M.span("…", span.hl, span.control)
      remaining = remaining:sub(#first + 1)
    end
    if remaining ~= "" then
      block[#block + 1] = {}
    end
  end
end

---@param spans OpenUIRow
---@return OpenUIBlock
function M.wrap(spans, width)
  local block = { {} }
  for _, span in ipairs(spans) do
    wrap_span(span, block, math.max(1, width))
  end
  return block
end

function M.text(text, hl, width, control)
  local block = {}
  for _, line in ipairs(vim.split(M.clean(text), "\n", { plain = true })) do
    vim.list_extend(block, M.wrap({ M.span(line, hl, control) }, width))
  end
  return block
end

function M.vertical(blocks, gap)
  local out = {}
  for _, block in ipairs(blocks) do
    if #block > 0 then
      if #out > 0 then
        for _ = 1, gap or 0 do
          out[#out + 1] = {}
        end
      end
      vim.list_extend(out, block)
    end
  end
  return out
end

function M.horizontal(blocks, gap)
  local out, height, widths = {}, 0, {}
  for i, block in ipairs(blocks) do
    widths[i] = M.block_width(block)
    height = math.max(height, #block)
  end
  for y = 1, height do
    local row = {}
    for i, block in ipairs(blocks) do
      if i > 1 then
        row[#row + 1] = M.span((" "):rep(gap))
      end
      local part = block[y] or {}
      vim.list_extend(row, i < #blocks and M.pad(part, widths[i]) or part)
    end
    out[y] = row
  end
  return out
end

---Pack blocks into as many rows as the available width requires.
function M.flow(blocks, width, gap)
  local groups, group, used = {}, {}, 0
  for _, block in ipairs(blocks) do
    local size = M.block_width(block)
    if #block > 0 then
      if #group > 0 and used + gap + size > width then
        groups[#groups + 1] = M.horizontal(group, gap)
        group, used = {}, 0
      end
      used = used + (#group > 0 and gap or 0) + size
      group[#group + 1] = block
    end
  end
  groups[#groups + 1] = M.horizontal(group, gap)
  return M.vertical(groups)
end

function M.box(block, width, highlight)
  if #block == 0 or width < 5 then
    return block
  end
  local inner = math.max(1, M.block_width(block))
  local hl = highlight or "OpenUIBorder"
  local function border(text)
    local span = M.span(text, hl)
    span.decorative = true
    return span
  end
  local out = { { border("╭" .. ("─"):rep(inner + 2) .. "╮") } }
  for _, row in ipairs(block) do
    local line = { border("│ ") }
    vim.list_extend(line, M.pad(row, inner))
    line[#line + 1] = border(" │")
    out[#out + 1] = line
  end
  out[#out + 1] = { border("╰" .. ("─"):rep(inner + 2) .. "╯") }
  return out
end

function M.inset(width)
  return width >= 5 and width - 4 or width
end

return M
