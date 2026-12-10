---Focusable tabs, carousel pages and collapsible sections.
local L = require("openui.render.layout")
local controls = require("openui.render.controls")
local json = require("openui.lang.json")
local model = require("openui.lang.model")
local M = {}

function M.draw(ctx, node, items, accordion, paint)
  local inside = vim.tbl_extend("force", ctx, { width = L.inset(ctx.width) })
  if not json.is_array(items) then
    return paint(inside, items)
  end
  local keys, out, content, headers = {}, {}, {}, {}
  for i, item in ipairs(items) do
    if model.is(item, "element") then
      keys[i] = type(item.props.value) == "string" and item.props.value or item.id
    elseif json.is_array(item) then
      keys[i] = tostring(i)
    end
  end
  local prefix = ctx.scope
  local current = ctx.view.panels[prefix]
  if not accordion and not vim.tbl_contains(keys, current) then
    for i = 1, #items do
      if keys[i] then
        current = keys[i]
        ctx.view.panels[prefix] = current
        break
      end
    end
  end
  for i, item in ipairs(items) do
    local key = keys[i]
    if not key then
      headers[#headers + 1] = paint(inside, item)
      if accordion then
        out[#out + 1] = headers[#headers]
      end
    else
      local props = model.is(item, "element") and item.props
      local title = props and (props.trigger or props.title) or tostring(i)
      if type(title) ~= "string" then
        title = "…"
      end
      local panel_key = prefix .. "/" .. key
      local open = accordion and ctx.view.panels[panel_key] or (not accordion and current == key)
      local indicator = accordion and (open and "▾ " or "▸ ") or (open and "● " or "○ ")
      local label = title
        .. ", "
        .. (
          accordion and (open and "expanded" or "collapsed")
          or (open and "selected" or "unselected")
        )
      local region = controls.region(ctx, node.id .. "/" .. key, label, function()
        if accordion then
          ctx.view.panels[panel_key] = not open
        else
          ctx.view.panels[prefix] = key
        end
        ctx.view:refresh()
      end, true)
      local tab =
        L.text(indicator .. title, open and "OpenUIHeading" or "OpenUIButton", inside.width, region)
      if accordion then
        out[#out + 1] = tab
      else
        headers[#headers + 1] = tab
      end
      if open then
        local body = props and (props.content or props.details) or item
        local page = paint(inside, body)
        if accordion then
          out[#out + 1] = page
        else
          content = page
        end
      end
    end
  end
  if not accordion then
    out = { L.flow(headers, inside.width, 2), content }
  end
  return L.box(L.vertical(out, accordion and 0 or 1), ctx.width)
end

return M
