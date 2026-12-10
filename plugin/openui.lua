if vim.g.loaded_openui then return end
vim.g.loaded_openui = true

local function pending()
  vim.notify("OpenUI rendering and chat are planned for Phase 2", vim.log.levels.INFO)
end

vim.api.nvim_create_user_command("OpenUI", pending, { desc = "Open the OpenUI renderer" })
vim.api.nvim_create_user_command("OpenUIChat", pending, { desc = "Open the OpenUI chat" })
