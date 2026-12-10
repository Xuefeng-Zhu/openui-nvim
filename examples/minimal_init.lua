local root = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h")
vim.opt.runtimepath:prepend(root)

local openui = require("openui")
openui.setup({
  on_to_assistant = function(event)
    vim.notify(event.humanFriendlyMessage)
  end,
})

vim.api.nvim_create_autocmd("VimEnter", {
  once = true,
  callback = function()
    openui.file(root .. "/examples/dashboard.openui")
  end,
})
