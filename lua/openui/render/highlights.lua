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
  OpenUIPending = "Comment",
  OpenUIPendingPulse = "NonText",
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

function M.define()
  for name, target in pairs(links) do
    vim.api.nvim_set_hl(0, name, { default = true, link = target })
  end
end

return M
