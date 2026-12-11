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

local function align_offset(align, free)
  if align == "center" then
    return math.floor(free / 2)
  elseif align == "end" then
    return free
  end
  return 0
end

local function stretch_box(block, width, height)
  local box = block.box
  if box then
    return M.box(box.content, width or box.width, box.highlight, { width = width, height = height })
  end
  return block
end

function M.column(blocks, width, gap, align)
  if align ~= "center" and align ~= "end" and align ~= "stretch" then
    return M.vertical(blocks, gap)
  end
  local aligned = {}
  for i, block in ipairs(blocks) do
    local free = math.max(0, width - M.block_width(block))
    if align == "stretch" and free > 0 then
      block = stretch_box(block, width)
    end
    local left = align_offset(align, free)
    local rows = {}
    for y, row in ipairs(block) do
      rows[y] = M.pad(M.pad(row, M.row_width(row) + left, true), width)
    end
    aligned[i] = rows
  end
  return M.vertical(aligned, gap)
end

local function justify_offset(justify, free, index, count)
  if justify == "between" and count > 1 then
    return math.floor(free * (index - 1) / (count - 1))
  elseif justify == "around" then
    return math.floor(free * (2 * index - 1) / (2 * count))
  elseif justify == "evenly" then
    return math.floor(free * index / (count + 1))
  end
  return align_offset(justify, free)
end

local function baseline(block)
  for i, row in ipairs(block) do
    for _, span in ipairs(row) do
      if not span.decorative and span.text:find("%S") then
        return i - 1
      end
    end
  end
  return 0
end

function M.horizontal(blocks, gap, options)
  options = options or {}
  local items, height = {}, 0
  local used, max_baseline = math.max(0, #blocks - 1) * gap, 0
  for i, block in ipairs(blocks) do
    local width = M.block_width(block)
    local first_line = options.align == "baseline" and baseline(block) or 0
    items[i] = { block = block, width = width, baseline = first_line }
    used = used + width
    max_baseline = math.max(max_baseline, first_line)
  end
  for _, item in ipairs(items) do
    item.top = max_baseline - item.baseline
    height = math.max(height, item.top + #item.block)
  end
  local justify = options.justify
  local fill = justify and justify ~= "start" and (justify ~= "between" or #blocks > 1)
  local free = fill and math.max(0, options.width - used) or 0
  local previous = 0
  for i, item in ipairs(items) do
    local offset = justify_offset(justify, free, i, #blocks)
    item.space = (" "):rep((i > 1 and gap or 0) + offset - previous)
    previous = offset
    if options.align == "stretch" and #item.block < height then
      item.block = stretch_box(item.block, nil, height)
    elseif options.align ~= "baseline" then
      item.top = align_offset(options.align, height - #item.block)
    end
  end
  local out = {}
  for y = 1, height do
    local row = {}
    for i, item in ipairs(items) do
      if item.space ~= "" then
        row[#row + 1] = M.span(item.space)
      end
      local part = item.block[y - item.top] or {}
      vim.list_extend(row, i < #items and M.pad(part, item.width) or part)
    end
    out[y] = fill and M.pad(row, options.width) or row
  end
  return out
end

---Pack blocks into as many rows as the available width requires.
function M.flow(blocks, width, gap, options)
  local groups, group, used = {}, {}, 0
  for _, block in ipairs(blocks) do
    local size = M.block_width(block)
    if #block > 0 then
      if #group > 0 and used + gap + size > width then
        groups[#groups + 1] = M.horizontal(group, gap, options)
        group, used = {}, 0
      end
      used = used + (#group > 0 and gap or 0) + size
      group[#group + 1] = block
    end
  end
  groups[#groups + 1] = M.horizontal(group, gap, options)
  return M.vertical(groups, options and options.row_gap)
end

function M.box(block, width, highlight, size)
  if #block == 0 or width < 5 then
    return block
  end
  size = size or {}
  local inner = math.max(1, M.block_width(block), (size.width or 0) - 4)
  local hl = highlight or "OpenUIBorder"
  local function border(text)
    local span = M.span(text, hl)
    span.decorative = true
    return span
  end
  local out = { { border("╭" .. ("─"):rep(inner + 2) .. "╮") } }
  out.box = { content = block, width = width, highlight = hl }
  for y = 1, math.max(#block, (size.height or 0) - 2) do
    local line = { border("│ ") }
    vim.list_extend(line, M.pad(block[y] or {}, inner))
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
