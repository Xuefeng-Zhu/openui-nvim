---Map LibrarySpec elements to terminal layouts.
local L = require("openui.render.layout")
local charts = require("openui.render.charts")
local controls = require("openui.render.controls")
local panels = require("openui.render.panels")
local prose = require("openui.render.prose")
local tabular = require("openui.render.table")
local interactions = require("openui.lang.interactions")
local json = require("openui.lang.json")
local model = require("openui.lang.model")
local stringify = require("openui.lang.values").string

local M = {}
local draw, paint = {}, nil
local tones = {
  info = "OpenUIInfo",
  success = "OpenUISuccess",
  warning = "OpenUIWarning",
  error = "OpenUIError",
  danger = "OpenUIError",
}

local tone_labels =
  { info = "Info", success = "Success", warning = "Warning", error = "Error", danger = "Danger" }

local function narrow(ctx, width)
  return vim.tbl_extend("force", ctx, { width = width })
end

local function pending(ctx, value)
  if value and value.component then
    return L.text("[" .. value.component .. "]", "OpenUIMuted", ctx.width)
  end
  return {}
end

local function text(ctx, value, hl)
  if model.is(value, "placeholder") then
    return pending(ctx, value)
  end
  if value == nil or value == json.null then
    return {}
  end
  return L.text(stringify(value), hl, ctx.width)
end

local function heading(ctx, title, detail)
  return L.vertical({ text(ctx, title, "OpenUIHeading"), text(ctx, detail, "OpenUIMuted") })
end

local function image(ctx, alt, source)
  if model.is(alt, "placeholder") then
    return pending(ctx, alt)
  end
  if model.is(source, "placeholder") then
    return pending(ctx, source)
  end
  local label = stringify(alt)
  return L.text(
    "[Image" .. (label ~= "" and (" · " .. label) or "") .. "]",
    "OpenUIImage",
    ctx.width
  )
end

local function each(ctx, items, render)
  local out = {}
  if json.is_array(items) then
    for i, child in ipairs(items) do
      if child ~= json.null then
        out[#out + 1] = render(ctx, child, i)
      end
    end
  elseif items ~= nil then
    out[1] = render(ctx, items, 1)
  end
  return out
end

local function row(ctx, items, render, gap, min_width)
  if not json.is_array(items) then
    return render(ctx, items)
  end
  local columns = math.min(#items, math.max(1, math.floor((ctx.width + gap) / (min_width + gap))))
  if columns < 2 then
    return L.vertical(each(ctx, items, render), gap > 0 and 1 or 0)
  end
  local width = math.floor((ctx.width - gap * (columns - 1)) / columns)
  local groups, blocks = {}, {}
  for i, child in ipairs(items) do
    blocks[#blocks + 1] = render(narrow(ctx, width), child, i)
    if #blocks == columns or i == #items then
      groups[#groups + 1] = L.horizontal(blocks, gap)
      blocks = {}
    end
  end
  return L.vertical(groups, gap > 0 and 1 or 0)
end

local column_gaps = { none = 0, xs = 0, s = 0, m = 0, l = 1, xl = 1, ["2xl"] = 2 }
local row_gaps = { none = 0, xs = 1, s = 1, m = 1, l = 2, xl = 3, ["2xl"] = 4 }

local function container_row(ctx, node, gap, row_gap)
  local p = node.props
  local options = { width = ctx.width, align = p.align, justify = p.justify, row_gap = row_gap }
  if p.wrap then
    if node.type == "Stack" and p.justify == "between" then
      options.justify = "start"
    end
    return L.flow(each(ctx, p.children, paint), ctx.width, gap, options)
  end
  if not json.is_array(p.children) then
    return paint(ctx, p.children)
  end

  -- Reserve at least one cell per child even when a narrow terminal needs
  -- additional rows. Within a row, give every child a share of the width.
  local capacity = math.floor((ctx.width + gap) / (1 + gap))
  local groups = {}
  for first = 1, #p.children, capacity do
    local count = math.min(capacity, #p.children - first + 1)
    local available = ctx.width - (count - 1) * gap
    local group = {}
    for i = 1, count do
      local width = math.floor(i * available / count) - math.floor((i - 1) * available / count)
      local child = paint(narrow(ctx, width), p.children[first + i - 1])
      if #child > 0 then
        group[#group + 1] = child
      end
    end
    groups[#groups + 1] = L.horizontal(group, gap, options)
  end
  return L.vertical(groups, row_gap)
end

local function container(ctx, node)
  local p = node.props
  local boxed = p.variant ~= "clear"
  local inside = boxed and narrow(ctx, L.inset(ctx.width)) or ctx
  local gap = column_gaps[p.gap] or column_gaps.m
  local block
  if p.direction == "row" then
    block = container_row(inside, node, row_gaps[p.gap] or row_gaps.m, gap)
  else
    block = L.column(each(inside, p.children, paint), inside.width, gap, p.align)
  end
  if p.title then
    block = L.vertical({ heading(inside, p.title), block })
  end
  if boxed then
    return L.box(block, ctx.width)
  end
  return block
end

draw.Stack, draw.Card = container, container

function draw.CardHeader(ctx, _, p)
  return heading(ctx, p.title, p.subtitle)
end
function draw.InlineHeader(ctx, _, p)
  return heading(ctx, p.heading, p.description)
end
function draw.Label(ctx, _, p)
  return text(ctx, p.text, "OpenUISubheading")
end

function draw.TextContent(ctx, _, p)
  local styles = {
    ["small-heavy"] = "OpenUIBold",
    ["large-heavy"] = "OpenUIHeading",
    large = "OpenUISubheading",
    small = "OpenUIMuted",
  }
  return text(ctx, p.text, styles[p.size])
end

function draw.MarkDownRenderer(ctx, _, p)
  if type(p.textMarkdown) ~= "string" then
    return pending(ctx, p.textMarkdown)
  end
  local boxed = p.variant == "card" or p.variant == "sunk"
  local block = prose.markdown(p.textMarkdown, boxed and L.inset(ctx.width) or ctx.width)
  return boxed and L.box(block, ctx.width) or block
end

function draw.CodeBlock(ctx, _, p)
  local inside = narrow(ctx, L.inset(ctx.width))
  local block = L.vertical({
    text(inside, p.language, "OpenUISubheading"),
    text(inside, p.codeString, "OpenUICode"),
  })
  return L.box(block, ctx.width)
end

function draw.Separator(ctx, _, p)
  return L.text(
    p.orientation == "vertical" and "│" or ("─"):rep(math.min(32, ctx.width)),
    "OpenUIBorder",
    ctx.width
  )
end

function draw.Callout(ctx, node, p)
  if model.is(p.visible, "placeholder") then
    return pending(ctx, p.visible)
  end
  if p.visible ~= nil and ctx.runtime:read(p.visible) ~= true then
    return {}
  end
  local inside = narrow(ctx, L.inset(ctx.width))
  local tone = tones[p.variant] or "OpenUIInfo"
  local description = type(p.description) == "string"
      and prose.markdown(p.description, inside.width)
    or text(inside, p.description)
  local tone_label = tone_labels[p.variant]
  local title = type(p.title) == "string" and p.title or ""
  if tone_label then
    title = title ~= "" and (tone_label .. ": " .. title) or tone_label
  end
  local dismiss = {}
  if model.is(p.visible, "binding") then
    local name = p.visible.name
    local label = type(p.title) == "string" and p.title or "callout"
    local region = controls.region(ctx, node.id .. "/dismiss", "Dismiss " .. label, function()
      ctx.runtime:set_state(name, false)
    end)
    if not region.disabled then
      ctx.callouts[name] = true
    end
    dismiss = L.text("[ Dismiss ]", "OpenUIButton", inside.width, region)
  end
  local block = L.vertical({ text(inside, title, tone), description, dismiss })
  return L.box(block, ctx.width, tone)
end
draw.TextCallout = draw.Callout

function draw.Image(ctx, _, p)
  return image(ctx, p.alt, p.src)
end
draw.ImageBlock = draw.Image

function draw.ImageGallery(ctx, _, p)
  return L.flow(
    each(ctx, p.images, function(part, item)
      if model.is(item, "placeholder") then
        return pending(part, item)
      end
      return L.vertical({ image(part, item.alt, item.src), text(part, item.details, "OpenUIMuted") })
    end),
    ctx.width,
    2
  )
end

function draw.Tag(ctx, _, p)
  if type(p.text) ~= "string" then
    return pending(ctx, p.text)
  end
  local label = tone_labels[p.variant]
  return text(
    ctx,
    "‹" .. (label and (label .. ": ") or "") .. p.text .. "›",
    tones[p.variant] or "OpenUITag"
  )
end

function draw.TagBlock(ctx, _, p)
  return L.flow(
    each(ctx, p.tags, function(part, item)
      if type(item) ~= "string" then
        return paint(part, item)
      end
      return text(part, "‹" .. item .. "›", "OpenUITag")
    end),
    ctx.width,
    1
  )
end

function draw.Icon(ctx, _, p)
  if type(p.name) ~= "string" then
    return pending(ctx, p.name)
  end
  return text(ctx, "[" .. p.name .. "]", "OpenUITag")
end

function draw.Button(ctx, node, p)
  if type(p.label) ~= "string" then
    return pending(ctx, p.label)
  end
  if p.type == "destructive" then
    return controls.button(ctx, node, "Destructive: " .. p.label, "OpenUIError")
  end
  return controls.button(ctx, node, p.label)
end

function draw.IconButton(ctx, node, p)
  if type(p.name) ~= "string" then
    return pending(ctx, p.name)
  end
  return controls.button(ctx, node, p.name)
end

function draw.FollowUpItem(ctx, node, p)
  if type(p.text) ~= "string" then
    return pending(ctx, p.text)
  end
  return controls.button(ctx, node, p.text .. " ↵")
end

function draw.Buttons(ctx, _, p)
  local blocks = each(ctx, p.buttons, paint)
  return p.direction == "column" and L.vertical(blocks) or L.flow(blocks, ctx.width, 2)
end

function draw.FollowUpBlock(ctx, _, p)
  return L.flow(each(ctx, p.items, paint), ctx.width, 2)
end

function draw.Form(ctx, _, p)
  local inside = vim.tbl_extend(
    "force",
    narrow(ctx, L.inset(ctx.width)),
    { form = type(p.name) == "string" and p.name or "" }
  )
  return L.box(
    L.vertical({ paint(inside, p.fields or p.children), paint(inside, p.buttons) }, 1),
    ctx.width
  )
end

function draw.FormControl(ctx, _, p)
  local input_ctx = vim.tbl_extend("force", ctx, { field_label = p.label })
  return L.vertical({
    text(ctx, p.label, "OpenUISubheading"),
    p.input and paint(input_ctx, p.input) or pending(ctx),
    text(ctx, p.hint, "OpenUIMuted"),
  })
end

for _, kind in ipairs({
  "Input",
  "TextArea",
  "Select",
  "DatePicker",
  "Slider",
  "CheckBoxGroup",
  "RadioGroup",
  "SwitchGroup",
  "Chips",
  "OptionCards",
}) do
  draw[kind] = function(ctx, node)
    return controls.input(ctx, node, interactions.field(node), paint)
  end
end

local function option(ctx, _, p)
  return L.vertical({
    paint(ctx, p.icon or p.topContent),
    text(ctx, p.label or p.title or p.name, "OpenUISubheading"),
    text(ctx, p.description or p.subtitle, "OpenUIMuted"),
  })
end
for _, kind in ipairs({
  "SelectItem",
  "CheckBoxItem",
  "RadioItem",
  "SwitchItem",
  "ChipItem",
  "OptionCard",
}) do
  draw[kind] = option
end

local modal_widths = { sm = 32, md = 48, lg = 64 }

function draw.Modal(ctx, node, p)
  if model.is(p.open, "placeholder") then
    return pending(ctx, p.open)
  end
  if ctx.runtime:read(p.open) ~= true then
    return {}
  end
  local width = math.min(ctx.width, modal_widths[p.size] or modal_widths.md)
  local inside = narrow(ctx, L.inset(width))
  local close = {}
  if model.is(p.open, "binding") then
    local label = type(p.title) == "string" and p.title or "dialog"
    local region = controls.region(ctx, node.id .. "/close", "Close " .. label, function()
      ctx.runtime:set_state(p.open.name, false)
    end)
    close = L.text("[ Close ]", "OpenUIButton", inside.width, region)
  end
  return L.box(
    L.vertical({ heading(inside, p.title), paint(inside, p.children), close }, 1),
    width,
    nil,
    { width = width }
  )
end

function draw.Tabs(ctx, node, p)
  return panels.draw(ctx, node, p.items, false, paint)
end
function draw.Accordion(ctx, node, p)
  return panels.draw(ctx, node, p.items, true, paint)
end
draw.Steps = draw.Accordion
function draw.Carousel(ctx, node, p)
  return panels.draw(ctx, node, p.children, false, paint)
end
function draw.TabItem(ctx, _, p)
  return L.vertical({ heading(ctx, p.trigger), paint(ctx, p.content) })
end
draw.AccordionItem = draw.TabItem
function draw.StepsItem(ctx, _, p)
  return heading(ctx, p.title, p.details)
end

local function list_item(ctx, node, p, prefix, show_image)
  local title = type(p.title) == "string" and (prefix or "") .. p.title or p.title
  local media = show_image and type(p.image) == "table" and image(ctx, p.image.alt, p.image.src)
    or {}
  local button = p.action and controls.button(ctx, node, p.actionLabel or stringify(p.title)) or {}
  return L.vertical({ heading(ctx, title, p.subtitle), media, button })
end

function draw.ListBlock(ctx, _, p)
  return L.vertical(
    each(ctx, p.items, function(inside, item, i)
      if not model.is(item, "element") then
        return paint(inside, item)
      end
      local prefix = p.variant ~= "image" and (i .. ". ") or "• "
      return list_item(inside, item, item.props, prefix, p.variant == "image")
    end),
    1
  )
end

function draw.ListItem(ctx, node, p)
  return list_item(ctx, node, p, "• ", true)
end

function draw.EntityList(ctx, _, p)
  return tabular.entities(ctx, p)
end
function draw.Table(ctx, _, p)
  return tabular.columns(ctx, p.columns, paint)
end
function draw.Col(ctx, _, p)
  return L.vertical({ heading(ctx, p.label), paint(ctx, p.data) })
end
function draw.EditableTable(ctx, node)
  return tabular.editable(ctx, node)
end

for _, kind in ipairs({
  "BarChart",
  "HorizontalBarChart",
  "LineChart",
  "AreaChart",
  "RadarChart",
  "PieChart",
  "RadialChart",
  "SingleStackedBarChart",
  "ScatterChart",
}) do
  draw[kind] = function(ctx, node)
    return charts.draw(ctx, node, paint)
  end
end

function draw.Series(ctx, _, p)
  if model.is(p.values, "placeholder") then
    return pending(ctx, p.values)
  end
  return charts.series(stringify(p.category), p.values or {}, ctx.width)
end

function draw.Slice(ctx, _, p)
  return text(ctx, stringify(p.category) .. "  " .. stringify(p.value), "OpenUIChart")
end

function draw.ScatterSeries(ctx, _, p)
  return L.vertical({ heading(ctx, p.name), paint(ctx, p.points) })
end

function draw.Point(ctx, _, p)
  local coordinates = { stringify(p.x), stringify(p.y) }
  if p.z ~= nil then
    coordinates[3] = stringify(p.z)
  end
  return text(ctx, "(" .. table.concat(coordinates, ", ") .. ")", "OpenUIChart")
end

function draw.Text(ctx, _, p)
  local style = p.variant == "heading" and "OpenUIHeading" or nil
  return L.vertical({ text(ctx, p.value or p.text, style), text(ctx, p.subtext, "OpenUIMuted") })
end
function draw.BoldText(ctx, _, p)
  return heading(ctx, p.value, p.subtext)
end

function draw.IconText(ctx, _, p)
  local title = heading(ctx, p.title, p.subtitle)
  local icon = paint(ctx, p.icon)
  return L.flow({ icon, title }, ctx.width, 1)
end

function draw.ImageText(ctx, _, p)
  return L.vertical({ image(ctx, p.alt, p.src), heading(ctx, p.title, p.subtitle) })
end
draw.ImageTextLarge = draw.ImageText

function draw.MetricIndicatorInline(ctx, _, p)
  local trend = type(p.trend) == "table" and p.trend
  local change = trend
    and trend.value ~= nil
    and ((trend.direction == "down" and "↓ " or "↑ ") .. stringify(trend.value))
  return L.flow({
    text(ctx, p.value, "OpenUIBold"),
    text(ctx, change or nil, "OpenUIInfo"),
    text(ctx, p.subtext, "OpenUIMuted"),
  }, ctx.width, 1)
end

function draw.MetricIndicatorWithStrikethrough(ctx, node, p)
  local previous = p.previousValue and "was " .. stringify(p.previousValue) or nil
  return L.vertical({ draw.MetricIndicatorInline(ctx, node, p), text(ctx, previous, "OpenUIMuted") })
end

local function card_item(ctx, _, p)
  local inside, out = narrow(ctx, L.inset(ctx.width)), {}
  if p.bgImageSrc or p.bgImageAlt then
    out[#out + 1] = image(inside, p.bgImageAlt, p.bgImageSrc)
  end
  for _, key in ipairs({ "lhs", "rhs", "top", "bottom", "header", "title", "body", "tag" }) do
    out[#out + 1] = paint(inside, p[key])
  end
  if type(p.footer) == "table" then
    out[#out + 1] = paint(inside, p.footer.price)
    out[#out + 1] = paint(inside, p.footer.button)
  end
  return L.box(L.vertical(out), ctx.width)
end

local function card_block(ctx, node, p)
  return row(ctx, p.items, function(inside, item)
    local block = paint(inside, item)
    if not p.action or not model.is(item, "element") then
      return block
    end
    local region = controls.region(
      inside,
      node.id .. "/details/" .. item.id,
      "View details",
      function()
        interactions.activate(ctx.runtime, node, ctx.form)
      end
    )
    return L.vertical({ block, L.text("[ View details ]", "OpenUIButton", inside.width, region) })
  end, 2, 21)
end

for _, kind in ipairs({ "Snippet", "Overview", "Context", "Composite", "Visual" }) do
  draw[kind .. "CardItem"], draw[kind .. "CardBlock"] = card_item, card_block
end

local function custom_block(renderer, ctx, node)
  local custom_ctx = {
    width = ctx.width,
    text = function(value, hl)
      return text(ctx, value, hl)
    end,
    render = function(children)
      return paint(ctx, children)
    end,
    stack = L.vertical,
    read = function(value)
      return ctx.runtime:read(value)
    end,
    button = function(label, action, key)
      label = vim.trim(label) ~= "" and label or "Button"
      local region = controls.region(ctx, key or label, label, function()
        ctx.runtime:dispatch(
          action,
          ctx.form,
          interactions.fields(ctx.runtime.frame.root, ctx.form),
          nil,
          node
        )
      end)
      local hl = region.disabled and "OpenUIMuted" or "OpenUIButton"
      return L.text("[ " .. label .. " ]", hl, ctx.width, region)
    end,
  }
  local block = renderer(custom_ctx, node.props, node.props.children)
  if type(block) == "string" then
    return text(ctx, block)
  end
  assert(block == nil or type(block) == "table", "Custom render must return text or a layout block")
  return block or {}
end

local function key_block(block, scope)
  local spans = {}
  for _, line in ipairs(block) do
    for _, piece in ipairs(line) do
      if not piece.key then
        local region = piece.control and piece.control.key or scope
        spans[region] = (spans[region] or 0) + 1
        piece.key = region .. "@" .. spans[region]
      end
    end
  end
  return block
end

local function display_only(block)
  local copy = vim.deepcopy(block)
  local function strip(rows)
    for _, line in ipairs(rows) do
      for _, piece in ipairs(line) do
        piece.control = nil
      end
    end
    if rows.box then
      strip(rows.box.content)
    end
  end
  strip(copy)
  return copy
end

local function paint_custom(ctx, value, renderer, is_root)
  local scope = ctx.scope
  local previous = ctx.previous_custom[scope]
  -- Commit the nested cache together with the block that actually rendered.
  local children, errors = {}, {}
  local inside = vim.tbl_extend("force", ctx, {
    errors = errors,
    previous_custom = previous and previous.children or {},
    custom_blocks = children,
  })
  local ok, block, fallback = pcall(function()
    local rendered = key_block(custom_block(renderer, inside, value), scope)
    return rendered, display_only(rendered)
  end)
  if ok then
    ctx.custom_blocks[scope] = { block = fallback, children = children }
    vim.list_extend(ctx.errors, errors)
    return block
  end
  ctx.errors[#ctx.errors + 1] =
    model.diagnostic("runtime", "render-error", tostring(block), value.statement_id, value.type)
  ctx.custom_blocks[scope] = previous
  if is_root and not previous and ctx.view.last_good_body then
    return display_only(ctx.view.last_good_body)
  end
  return previous and previous.block or {}
end

paint = function(ctx, value)
  if model.is(value, "placeholder") then
    return pending(ctx, value)
  end
  if model.is(value, "element") then
    local base = ctx.scope .. "/" .. value.id .. ":" .. value.type
    local occurrence = (ctx.occurrences[base] or 0) + 1
    ctx.occurrences[base] = occurrence
    local scope = base .. "#" .. occurrence
    local node_ctx = vim.tbl_extend("force", ctx, { scope = scope })
    local custom = ctx.runtime.library.renderers
    if custom and custom[value.type] then
      return paint_custom(node_ctx, value, custom[value.type], ctx.scope == "")
    end
    local renderer = draw[value.type]
    local block = renderer and renderer(node_ctx, value, value.props)
      or pending(ctx, { component = value.type })
    return key_block(block, scope)
  end
  if json.is_array(value) then
    return L.vertical(each(ctx, value, paint))
  end
  local kind = type(value)
  if kind == "string" or kind == "number" or kind == "boolean" then
    return text(ctx, value)
  end
  return {}
end

local tool_indicators = {
  loading = { "Loading…", "OpenUIInfo" },
  success = { "Succeeded", "OpenUISuccess" },
  error = { "Failed", "OpenUIError" },
}

local function tool_status(ctx, program)
  local reports = {}
  for _, name in ipairs(program.order) do
    local status = ctx.runtime:tool_status(name)
    local indicator = tool_indicators[status]
    if indicator then
      local is_query = program.statements[name].kind == "query"
      local kind = is_query and "Query " or "Mutation "
      reports[#reports + 1] = text(ctx, kind .. name .. ": " .. indicator[1], indicator[2])
      if status == "error" and is_query then
        local region = controls.region(ctx, "retry/" .. name, "Retry " .. name, function()
          ctx.runtime:retry_tool(name)
        end)
        reports[#reports + 1] =
          L.text("[ Retry " .. name .. " ]", "OpenUIButton", ctx.width, region)
      end
    end
  end
  return L.vertical(reports)
end

function M.draw(view, frame, width)
  local errors = {}
  local ctx = {
    view = view,
    runtime = view.runtime,
    width = width,
    scope = "",
    occurrences = {},
    callouts = {},
    errors = errors,
    previous_custom = view.custom_blocks or {},
    custom_blocks = {},
  }
  local root = frame.root
  local body = root and paint(ctx, root) or {}
  if not root and not frame.program.final and not view.error then
    body = text(ctx, "Waiting for OpenUI…", "OpenUIMuted")
  end
  local reports = {}
  if view.error then
    reports[#reports + 1] = text(ctx, view.error, "OpenUIError")
  end
  local function report(err)
    reports[#reports + 1] = text(
      ctx,
      (err.statementId and (err.statementId .. " · ") or "") .. err.message,
      err.code == "unknown-component" and "OpenUIMuted"
        or err.severity == "warning" and "OpenUIWarning"
        or "OpenUIError"
    )
  end
  if frame.program.final then
    for _, err in ipairs(frame.errors) do
      if err.code ~= "render-error" then
        report(err)
      end
    end
    if #frame.program.unresolved > 0 then
      reports[#reports + 1] =
        text(ctx, "Unresolved: " .. table.concat(frame.program.unresolved, ", "), "OpenUIMuted")
    end
  end
  for _, err in ipairs(errors) do
    report(err)
  end
  local block = L.vertical(
    { body, L.vertical(reports), frame.program.final and tool_status(ctx, frame.program) or {} },
    1
  )
  if view.runtime.frame == frame then
    view.custom_blocks = ctx.custom_blocks
    view:sync_callouts(ctx.callouts)
    -- Keep diagnostics and tool status separate from the last successful content.
    if #errors == 0 and ctx.runtime.library.renderers then
      view.last_good_body = root and body or nil
    end
  end
  return block, errors
end

M.handlers = draw
return M
