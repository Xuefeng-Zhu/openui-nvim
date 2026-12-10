---Open read-only text in a scratch split.
local M = {}

function M.open(name, lines, filetype)
  vim.cmd("botright new")
  local buf = vim.api.nvim_get_current_buf()
  vim.bo[buf].buftype = "nofile"
  vim.bo[buf].bufhidden = "wipe"
  vim.bo[buf].swapfile = false
  vim.bo[buf].filetype = filetype or "text"
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modifiable = false
  vim.keymap.set(
    "n",
    "q",
    "<cmd>close<CR>",
    { buffer = buf, silent = true, desc = "Close " .. name }
  )
  return buf
end

return M
