local L = require("openui.render.layout")
local controls = require("openui.render.controls")
local interactions = require("openui.lang.interactions")
local json = require("openui.lang.json")
local model = require("openui.lang.model")
local values = require("openui.lang.values")
local M = {}

local function caption(value)
  return type(value) == "string" and value or "…"
end

local function grid(ctx, headers, count, cell, numbers)
  if #headers == 0 then
    return {}
  end
  local columns_per_grid = math.max(1, math.floor((ctx.width + 3) / 7))
  local tables = {}
  for first = 1, #headers, columns_per_grid do
    local last = math.min(#headers, first + columns_per_grid - 1)
    local widths, matrix = {}, {}
    for col = first, last do
      widths[col] = math.max(1, L.width(L.clean(caption(headers[col])):gsub("\n", " ")))
    end
    for row = 1, count do
      matrix[row] = {}
      for col = first, last do
        local block = cell(row, col, ctx.width)
        matrix[row][col] = block
        widths[col] = math.max(widths[col], L.block_width(block))
      end
    end
    local available = ctx.width - (last - first) * 3
    local share = math.max(1, math.floor(available / (last - first + 1)))
    local used = 0
    for col = first, last do
      used = used + math.min(widths[col], share)
    end
    local extra = available - used
    for col = first, last do
      local desired = widths[col]
      widths[col] = math.min(desired, share + extra)
      extra = extra - math.max(0, widths[col] - share)
    end

    local function row_block(blocks, header)
      local height, out = 1, {}
      for col = first, last do
        height = math.max(height, #blocks[col])
      end
      for y = 1, height do
        local row = {}
        for col = first, last do
          if col > first then
            row[#row + 1] = L.span(" │ ", "OpenUIBorder")
          end
          vim.list_extend(
            row,
            L.pad(blocks[col][y] or {}, widths[col], not header and numbers[col])
          )
        end
        out[y] = row
      end
      return out
    end

    local heading, rule = {}, {}
    for col = first, last do
      local hl = "OpenUIHeading"
      if model.is(headers[col], "placeholder") then
        hl = "OpenUIMuted"
      end
      heading[col] = L.text(caption(headers[col]), hl, widths[col])
      rule[#rule + 1] = ("─"):rep(widths[col])
    end
    local out = row_block(heading, true)
    vim.list_extend(out, L.text(table.concat(rule, "─┼─"), "OpenUIBorder", ctx.width))
    for row = 1, count do
      for col = first, last do
        if L.block_width(matrix[row][col]) > widths[col] then
          matrix[row][col] = cell(row, col, widths[col])
        end
      end
      vim.list_extend(out, row_block(matrix[row], false))
    end
    tables[#tables + 1] = out
  end
  return L.vertical(tables, 1)
end

function M.columns(ctx, columns, paint)
  if not json.is_array(columns) then
    return paint(ctx, columns)
  end
  local headers, numbers, count = {}, {}, 0
  for i, col in ipairs(columns) do
    local props = model.is(col, "element") and col.props
    headers[i] = props and (props.label or "…") or "…"
    numbers[i] = props and props.type == "number"
    if props then
      count =
        math.max(count, json.is_array(props.data) and #props.data or (props.data ~= nil and 1 or 0))
    end
  end
  return grid(ctx, headers, count, function(row, col, width)
    local node = columns[col]
    local data = model.is(node, "element") and node.props.data
    local value
    if json.is_array(data) then
      value = data[row]
    elseif row == 1 then
      value = data
    end
    return paint(vim.tbl_extend("force", ctx, { width = width }), value)
  end, numbers)
end

function M.entities(ctx, props)
  local rows, out, widest = {}, {}, 0
  if props.header then
    rows[#rows + 1] = props.header
  end
  vim.list_extend(rows, props.rows or {})
  if props.footer then
    rows[#rows + 1] = props.footer
  end
  for _, item in ipairs(rows) do
    widest = math.max(widest, L.width(L.clean(values.string(item.left)):gsub("\n", " ")))
  end
  widest = math.min(widest, math.floor(ctx.width / 2))
  for _, item in ipairs(rows) do
    local style = (item == props.header or item == props.footer) and "OpenUIHeading" or nil
    local left = L.text(values.string(item.left), style, math.max(widest, 1))
    local right = L.text(values.string(item.right), style, math.max(1, ctx.width - widest - 3))
    for i = 1, #left do
      left[i] = L.pad(left[i], widest)
    end
    out[#out + 1] = ctx.width > 6 and L.horizontal({ left, right }, 3)
      or L.vertical({ left, right })
  end
  return L.vertical(out)
end

function M.editable(ctx, node)
  local p, field = node.props, interactions.field(node)
  local columns = p.columns or {}
  local rows = field and ctx.runtime:read_field(field, ctx.form) or p.data
  if not json.is_array(rows) then
    rows = {}
  end
  local write = field and controls.writer(ctx, field)
  local headers, numbers = {}, {}
  for i, col in ipairs(columns) do
    headers[i], numbers[i] = col.header or col.key or tostring(i), col.type == "number"
  end
  return grid(ctx, headers, #rows, function(row, col, width)
    local column, item = columns[col], rows[row]
    local value = item.values[col]
    local label = values.string(value)
    for _, option in ipairs(column.options or {}) do
      if option.value == value then
        label = option.label
      end
    end
    local field_label = ("%s, row %d, %s, %s"):format(
      ctx.field_label or field and field.name or "Table",
      row,
      headers[col],
      label ~= "" and label or "empty"
    )
    local control = write
      and controls.region(ctx, ("%s/%s/%d"):format(node.id, item.id, col), field_label, function()
        local function update(edited)
          if edited == nil then
            return
          end
          if column.type == "number" then
            edited = tonumber(edited)
            if not edited then
              return
            end
          end
          local copy = json.copy(rows)
          for index = #item.values + 1, col - 1 do
            copy[row].values[index] = ""
          end
          copy[row].values[col] = edited
          write(copy)
        end
        if column.type == "select" then
          vim.ui.select(column.options or {}, {
            prompt = headers[col],
            format_item = function(option)
              return option.label
            end,
          }, function(option)
            if option then
              update(option.value)
            end
          end)
        else
          vim.ui.input({ prompt = headers[col] .. " ", default = label }, update)
        end
      end)
    return L.text(
      label ~= "" and label or (control and "…" or ""),
      control and "OpenUIInput",
      width,
      control
    )
  end, numbers)
end

return M
