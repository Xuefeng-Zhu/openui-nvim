local L = require("openui.render.layout")
local M = {}

local inline = {
  { "%*%*(.-)%*%*", "OpenUIBold" },
  { "`([^`]+)`", "OpenUICode" },
  { "%*([^*]+)%*", "OpenUIItalic" },
  { "%[([^%]]+)%]%([^%)]+%)", "OpenUILink" },
}

function M.markdown(text, width)
  local block, code = {}, false
  for _, line in ipairs(vim.split(L.clean(text), "\n", { plain = true })) do
    local fence = line:match("^%s*```(.*)$")
    if fence then
      if not code and fence ~= "" then
        vim.list_extend(block, L.text(fence, "OpenUIMuted", width))
      end
      code = not code
    elseif code then
      vim.list_extend(block, L.text(line, "OpenUICode", width))
    else
      local heading = line:match("^#+%s+(.+)$")
      local bullet = line:match("^%s*[-*+]%s+(.+)$")
      local quote = line:match("^>%s?(.*)$")
      local hl = heading and "OpenUIHeading" or quote and "OpenUIMuted" or nil
      local spans = {}
      line = heading or (bullet and ("• " .. bullet)) or (quote and ("│ " .. quote)) or line
      local offset = 1
      while offset <= #line do
        local first, last, label, style
        for _, option in ipairs(inline) do
          local start_at, stop_at, content = line:find(option[1], offset)
          if start_at and (not first or start_at < first) then
            first, last, label, style = start_at, stop_at, content, option[2]
          end
        end
        if not first then
          spans[#spans + 1] = L.span(line:sub(offset), hl)
          break
        end
        spans[#spans + 1] = L.span(line:sub(offset, first - 1), hl)
        spans[#spans + 1] = L.span(label, style)
        offset = last + 1
      end
      vim.list_extend(block, L.wrap(spans, width))
    end
  end
  return block
end

return M
