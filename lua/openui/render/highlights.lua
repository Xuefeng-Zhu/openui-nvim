local M = {}

local links = {
  OpenUINormal = "NormalFloat",
  OpenUIBorder = "FloatBorder",
  OpenUITitle = "FloatTitle",
  OpenUIHeading = "Title",
  OpenUISubheading = "Label",
  OpenUIBold = "Bold",
  OpenUIItalic = "Italic",
  OpenUIMuted = "Comment",
  OpenUICode = "String",
  OpenUILink = "Underlined",
  OpenUITag = "Special",
  OpenUIImage = "Comment",
  OpenUIChart = "Special",
  OpenUIButton = "Identifier",
  OpenUIInput = "String",
  OpenUIFocus = "Visual",
  OpenUIInfo = "DiagnosticInfo",
  OpenUISuccess = "DiagnosticOk",
  OpenUIWarning = "DiagnosticWarn",
  OpenUIError = "DiagnosticError",
}

local api = vim.api
local theme, applied, group = {}, {}, nil

local function set(name, style)
  api.nvim_set_hl(0, name, type(style) == "string" and { link = style } or style)
end

function M.define()
  if not group then
    group = api.nvim_create_augroup("OpenUIHighlights", { clear = true })
    api.nvim_create_autocmd("ColorScheme", { group = group, callback = M.define })
    api.nvim_create_autocmd(
      "OptionSet",
      { group = group, pattern = "background", callback = M.define }
    )
  end
  local mode = theme[vim.o.background] or {}
  for name, target in pairs(links) do
    local style = mode[name] or theme[name]
    local old = applied[name]
    if style or old then
      local query = { name = name, link = true, create = false }
      local previous = api.nvim_get_hl(0, query)
      if old and vim.deep_equal(old.style, previous) then
        previous = old.previous
      end
      if style then
        set(name, style)
        applied[name] = { style = api.nvim_get_hl(0, query), previous = previous }
      else
        set(name, next(previous) and previous or target)
        applied[name] = nil
      end
    else
      api.nvim_set_hl(0, name, { default = true, link = target })
    end
  end
end

function M.setup(overrides)
  theme = overrides or {}
  M.define()
end

return M
