---Publish parser diagnostics for the source buffer of a file preview.
local M = { ns = vim.api.nvim_create_namespace("openui.source") }

function M.publish(buf, lines, frame)
  local positions = {}
  for row, line in ipairs(lines) do
    local first, name = line:match("^%s*()%s*(%$?[%a_][%w_]*)%s*=")
    if not name then
      first, name = line:match("^%s*```[%w_+%-]*%s+()(%$?[%a_][%w_]*)%s*=")
    end
    local statement = frame.program.statements[name]
    if statement then
      local head = statement.source:match("[^\n]+")
      if head and line:sub(first, first + #head - 1) == head then
        positions[name] = { lnum = row - 1, col = first - 1, end_col = first - 1 + #name }
      end
    end
  end
  local diagnostics = {}
  for _, err in ipairs(frame.errors) do
    if err.source == "parser" then
      diagnostics[#diagnostics + 1] = vim.tbl_extend("force", {
        lnum = 0,
        col = 0,
        severity = err.severity == "warning" and vim.diagnostic.severity.WARN
          or vim.diagnostic.severity.ERROR,
        message = err.message,
        source = "OpenUI",
        code = err.code,
        user_data = err,
      }, positions[err.statementId] or {})
    end
  end
  vim.diagnostic.set(M.ns, buf, diagnostics)
end

return M
