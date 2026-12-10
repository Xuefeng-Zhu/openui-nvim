local L = require("openui.render.layout")
local model = require("openui.lang.model")
local values = require("openui.lang.values")
local M = {}
local levels = { "▁", "▂", "▃", "▄", "▅", "▆", "▇", "█" }

local function display(value)
  return model.is(value, "placeholder") and "…" or values.string(value)
end

local function number(value)
  local n = tonumber(value) or 0
  return math.abs(n) < math.huge and n or 0
end

function M.series(label, data, width)
  local low, high = math.huge, -math.huge
  for _, value in ipairs(data) do
    local n = number(value)
    low, high = math.min(low, n), math.max(high, n)
  end
  local pixels = {}
  for i, value in ipairs(data) do
    local part = low == high and 0.5 or (number(value) - low) / (high - low)
    pixels[i] = model.is(value, "placeholder") and "…"
      or levels[math.floor(part * 7) + 1]
      or levels[1]
  end
  return L.vertical({
    L.text(label, "OpenUISubheading", width),
    L.text(#pixels > 0 and table.concat(pixels) or "—", "OpenUIChart", width),
  })
end

local function bars(labels, data, width)
  local peak, label_width, number_width = 0, 0, 0
  for i, value in ipairs(data) do
    peak = math.max(peak, math.abs(number(value)))
    label_width = math.max(label_width, L.width(L.clean(display(labels[i] or i)):gsub("\n", " ")))
    number_width = math.max(number_width, L.width(display(value)))
  end
  label_width = math.min(label_width, math.floor(width / 3))
  local out, room = {}, math.min(24, width - label_width - number_width - 3)
  for i, value in ipairs(data) do
    local label = L.text(display(labels[i] or i), nil, math.max(label_width, 1))
    for y, line in ipairs(label) do
      label[y] = L.pad(line, label_width)
    end
    local magnitude = math.abs(number(value))
    local size = (peak == 0 or room < 1 or magnitude == 0) and 0
      or math.max(1, math.floor(magnitude / peak * room + 0.5))
    local bar = (number(value) < 0 and "░" or "█"):rep(size)
    local amount = L.wrap(
      { L.span(bar, "OpenUIChart"), L.span(" " .. display(value)) },
      math.max(1, width - label_width - 2)
    )
    out[#out + 1] = width > 6 and L.horizontal({ label, amount }, 2)
      or L.vertical({ label, amount })
  end
  return #out > 0 and L.vertical(out) or L.text("—", "OpenUIMuted", width)
end

function M.draw(ctx, node, paint)
  local p, kind, width = node.props, node.type, ctx.width
  local blocks, labels = {}, type(p.labels) == "table" and p.labels or {}
  if kind == "PieChart" or kind == "RadialChart" or kind == "SingleStackedBarChart" then
    if model.is(p.values, "placeholder") then
      return paint(ctx, p.values)
    end
    return bars(labels, p.values or {}, width)
  end
  local data = p.series or p.datasets
  local bar = kind == "BarChart" or kind == "HorizontalBarChart"
  if model.is(data, "placeholder") then
    return paint(ctx, data)
  end
  if #labels > 0 and not bar then
    blocks[#blocks + 1] =
      L.text(table.concat(vim.tbl_map(display, labels), " · "), "OpenUIMuted", width)
  end
  if p.xLabel or p.yLabel then
    blocks[#blocks + 1] =
      L.text(vim.trim(display(p.xLabel) .. "  " .. display(p.yLabel)), "OpenUIMuted", width)
  end
  for _, series in ipairs(data or {}) do
    if not model.is(series, "element") or model.is(series.props.values, "placeholder") then
      blocks[#blocks + 1] =
        paint(ctx, model.is(series, "element") and series.props.values or series)
    else
      local props = series.props
      if kind == "ScatterChart" then
        blocks[#blocks + 1] = L.text(props.name or "", "OpenUISubheading", width)
        blocks[#blocks + 1] = paint(ctx, props.points)
      elseif bar then
        blocks[#blocks + 1] = L.vertical({
          L.text(props.category or "", "OpenUISubheading", width),
          bars(labels, props.values or {}, width),
        })
      else
        blocks[#blocks + 1] = M.series(props.category or "", props.values or {}, width)
      end
    end
  end
  return L.vertical(blocks)
end

return M
