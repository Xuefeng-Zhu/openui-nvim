local L = require("openui.render.layout")
local interactions = require("openui.lang.interactions")
local json = require("openui.lang.json")
local model = require("openui.lang.model")
local values = require("openui.lang.values")
local M = {}

function M.region(ctx, key, label, activate, during_stream)
  local streaming = not ctx.runtime.program.final
  return {
    key = ctx.scope .. "/" .. (ctx.form or "") .. "/" .. key,
    label = vim.trim(label) ~= "" and label or key,
    activate = activate,
    disabled = streaming and (not during_stream or ctx.view.error ~= nil),
  }
end

local button_padding = { ["extra-small"] = 0, small = 1, medium = 2, large = 3 }

function M.button(ctx, node, label, hl)
  label = vim.trim(label) ~= "" and label or "Button"
  local control = M.region(ctx, node.id, label, function()
    interactions.activate(ctx.runtime, node, ctx.form)
  end)
  local pad = (" "):rep(button_padding[node.props.size] or 1)
  return L.text(
    "[" .. pad .. label .. pad .. "]",
    control.disabled and "OpenUIMuted" or (hl or "OpenUIButton"),
    ctx.width,
    control
  )
end

function M.writer(ctx, field)
  local runtime, epoch = ctx.runtime, ctx.runtime.epoch
  return function(value)
    if
      value ~= nil
      and not ctx.view.closed
      and runtime.epoch == epoch
      and (runtime.program.final or not ctx.view.error)
    then
      runtime:write_field(field, value, ctx.form)
      ctx.view:refresh()
    end
  end
end

local function label_or(value, fallback)
  if model.is(value, "placeholder") then
    return "…"
  end
  local text = values.string(value)
  return text ~= "" and text or fallback
end

local function field_label(ctx, props)
  return label_or(ctx.field_label, label_or(props.label, props.name))
end

local function option_picker(items, prompt, update)
  if #items == 0 then
    return
  end
  vim.ui.select(items, {
    prompt = prompt,
    format_item = function(item)
      return item.label
    end,
  }, function(item)
    if item then
      update(item.value)
    end
  end)
end

local function has(items, value)
  for _, item in ipairs(items) do
    if json.equal(item, value) then
      return true
    end
  end
  return false
end

local function selections(ctx, node, value, write, paint)
  local p, items, selected, out = node.props, {}, nil, {}
  local multiple = p.type == "multiple"
  local toggles = node.type == "CheckBoxGroup" or node.type == "SwitchGroup"
  local options = type(value) == "table" and value or {}
  if toggles then
    options = json.copy(options)
  end
  for _, item in ipairs(p.items or {}) do
    if model.is(item, "element") then
      local option = item.props
      local key = option.value or option.name
      local label = label_or(option.label or option.title, label_or(key, "…"))
      if type(key) == "string" and toggles then
        if options[key] == nil then
          options[key] = option.defaultChecked == true
        end
        local marker
        if node.type == "SwitchGroup" then
          marker = options[key] and "[ on  ] " or "[ off ] "
        else
          marker = options[key] and "[×] " or "[ ] "
        end
        local state = options[key] and "on" or "off"
        local label_text = field_label(ctx, p) .. ", " .. label .. ", " .. state
        local region = M.region(ctx, node.id .. "/" .. key, label_text, function()
          options[key] = not options[key]
          write(options)
        end)
        local detail = label_or(option.description, "")
        local caption = label .. (detail ~= "" and ("  " .. detail) or "")
        out[#out + 1] = L.text(marker .. caption, "OpenUIInput", ctx.width, region)
      elseif type(key) == "string" then
        local active = multiple and has(options, key) or json.equal(value, key)
        if active then
          selected = (selected and selected .. ", " or "") .. label
        end
        if not option.disabled then
          local detail = label_or(option.subtitle or option.description, "")
          items[#items + 1] = {
            value = key,
            label = (active and "✓ " or "") .. label .. (detail ~= "" and ("  " .. detail) or ""),
          }
        end
      end
    else
      out[#out + 1] = paint(ctx, item)
    end
  end
  if not toggles then
    local title = field_label(ctx, p)
    local region = M.region(ctx, node.id, title .. ", " .. (selected or "no selection"), function()
      option_picker(items, title, function(chosen)
        if not multiple then
          return write(chosen)
        end
        local updated, existing = json.array(), false
        for _, key in ipairs(options) do
          if json.equal(chosen, key) then
            existing = true
          else
            updated[#updated + 1] = key
          end
        end
        if not existing then
          updated[#updated + 1] = chosen
        end
        write(updated)
      end)
    end)
    out[#out + 1] = L.text(
      "[ " .. (selected or label_or(p.placeholder, p.name)) .. " ▾ ]",
      "OpenUIInput",
      ctx.width,
      region
    )
  end
  if #out == 0 then
    return L.text("[ … ]", "OpenUIMuted", ctx.width)
  end
  return L.vertical(out)
end

local function slider(ctx, node, value, write)
  local p = node.props
  local minimum, maximum = tonumber(p.min) or 0, tonumber(p.max) or 100
  local low, high = math.min(minimum, maximum), math.max(minimum, maximum)
  local step = tonumber(p.step) or (p.variant == "continuous" and (high - low) / 100 or 1)
  if step <= 0 then
    step = 1
  end
  local points = json.is_array(value) and value or p.defaultValue or {}
  local function clamp(n)
    return math.max(low, math.min(high, n))
  end
  local indices = {}
  for index, point in ipairs(points) do
    if point ~= json.null then
      indices[#indices + 1] = index
      if #indices == 2 then
        break
      end
    end
  end
  if #points > 0 and #indices == 0 then
    return {}
  end
  local first = clamp(tonumber(points[indices[1]]) or low)
  local second = indices[2] and clamp(tonumber(points[indices[2]]) or high)
  if second and second < first then
    first, second = second, first
    indices[1], indices[2] = indices[2], indices[1]
  end
  local out = {}
  for i = 1, second and 2 or 1 do
    local current = i == 1 and first or second
    local min = i == 2 and first or low
    local max = i == 1 and (second or high) or high
    local label = field_label(ctx, p) .. (second and (i == 1 and " (from)" or " (to)") or "")
    local region = M.region(
      ctx,
      node.id .. "/" .. i,
      label .. ", " .. values.string(current),
      function()
        local items = {}
        local function add(n)
          items[#items + 1] = { value = n, label = values.string(n) }
        end
        local steps = (max - min) / step
        if steps <= 20 then
          for index = 0, math.floor(steps) do
            add(min + index * step)
          end
          if items[#items].value < max then
            add(max)
          end
        else
          add(min)
          if current - step > min then
            add(current - step)
          end
          add(current)
          if current + step < max then
            add(current + step)
          end
          add(max)
          items[#items + 1] = { value = "custom", label = "Enter a value…" }
        end
        local function update(n)
          if not n or n ~= n then
            return
          end
          n = math.max(min, math.min(max, n))
          local result = json.array(json.copy(points))
          result[indices[i] or 1] = n
          write(result)
        end
        option_picker(items, label, function(n)
          if n ~= "custom" then
            return update(n)
          end
          vim.ui.input({ prompt = label .. " ", default = values.string(current) }, function(text)
            update(tonumber(text))
          end)
        end)
      end
    )
    out[i] = L.text(
      ("%s  [ %s / %s ]"):format(label, values.string(current), values.string(high)),
      "OpenUIInput",
      ctx.width,
      region
    )
  end
  return L.vertical(out)
end

local function date_range(ctx, node, value, write)
  local dates = type(value) == "table" and value or {}
  local blocks = {}
  for _, part in ipairs({ "from", "to" }) do
    local date = label_or(dates[part], "")
    local label = field_label(ctx, node.props) .. " " .. part
    local region = M.region(
      ctx,
      node.id .. "/" .. part,
      label .. ", " .. label_or(date, "empty"),
      function()
        vim.ui.input({ prompt = label .. " (YYYY-MM-DD) ", default = date }, function(text)
          if text ~= nil then
            local updated = json.copy(dates)
            updated[part] = text ~= "" and text or nil
            write(updated)
          end
        end)
      end
    )
    blocks[#blocks + 1] = L.text(
      "[ " .. part .. " " .. label_or(date, "YYYY-MM-DD") .. " ]",
      "OpenUIInput",
      ctx.width,
      region
    )
  end
  return L.flow(blocks, ctx.width, 1)
end

local function text_input(ctx, node, value, write)
  local p, kind = node.props, node.type
  local password, multiline = p.type == "password", kind == "TextArea"
  local raw = values.string(value)
  local fallback = kind == "DatePicker" and "YYYY-MM-DD" or p.name
  local caption = label_or(value, label_or(p.placeholder, fallback))
  if password and raw ~= "" then
    caption = ("•"):rep(math.min(vim.fn.strchars(raw), 12))
  end
  local title = field_label(ctx, p)
  local summary = password and (raw ~= "" and "password set" or "empty") or label_or(value, "empty")
  local region = M.region(ctx, node.id, title .. ", " .. summary, function()
    if password then
      local ok, text = pcall(vim.fn.inputsecret, title .. " (Enter to replace) ")
      if ok and text ~= "" then
        write(text)
      end
      return
    end
    local initial = multiline and raw:gsub("\\", "\\\\"):gsub("\n", "\\n") or raw
    local prompt = title .. (multiline and " (use \\n for a line break)" or "")
    vim.ui.input({ prompt = prompt .. " ", default = initial }, function(text)
      if multiline and text then
        text = text:gsub("\\(.)", function(char)
          if char == "n" then
            return "\n"
          end
          if char == "\\" then
            return "\\"
          end
          return "\\" .. char
        end)
      end
      write(text)
    end)
  end)
  return L.text("[ " .. caption .. " ]", "OpenUIInput", ctx.width, region)
end

function M.input(ctx, node, field, paint)
  if not field then
    return {}
  end
  local runtime = ctx.runtime
  local value, write = runtime:read_field(field, ctx.form), M.writer(ctx, field)
  local kind, block = node.type
  if model.is(node.props.items, "placeholder") then
    return paint(ctx, node.props.items)
  end
  if model.is(value, "placeholder") then
    return paint(ctx, value)
  end
  if kind == "Slider" then
    block = slider(ctx, node, value, write)
  elseif kind == "DatePicker" and node.props.mode == "range" then
    block = date_range(ctx, node, value, write)
  elseif kind == "Input" or kind == "TextArea" or kind == "DatePicker" then
    block = text_input(ctx, node, value, write)
  else
    block = selections(ctx, node, value, write, paint)
  end
  local errors = runtime.field_errors[ctx.form or json.null]
  local message = errors and errors[field.name]
  if message then
    vim.list_extend(block, L.text("Error: " .. message, "OpenUIError", ctx.width))
  end
  return block
end

return M
