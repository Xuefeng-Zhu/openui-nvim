if vim.g.loaded_openui then
  return
end
vim.g.loaded_openui = true

local function run(action, ...)
  local ok, err = pcall(require("openui")[action], ...)
  if not ok then
    vim.notify(tostring(err), vim.log.levels.ERROR, { title = "OpenUI" })
  end
end

vim.api.nvim_create_user_command("OpenUI", function(cmd)
  run("open", cmd.args)
end, { nargs = "+", desc = "Stream an assistant-generated OpenUI view" })

vim.api.nvim_create_user_command("OpenUIFile", function(cmd)
  run("file", cmd.fargs[1])
end, { nargs = "?", complete = "file", desc = "Preview an OpenUI file or the current buffer" })

vim.api.nvim_create_user_command("OpenUIReplay", function(cmd)
  if #cmd.fargs > 2 or (cmd.fargs[2] and not tonumber(cmd.fargs[2])) then
    vim.notify("Usage: OpenUIReplay <file> [ms]", vim.log.levels.ERROR, { title = "OpenUI" })
    return
  end
  run("replay", cmd.fargs[1], tonumber(cmd.fargs[2]))
end, {
  nargs = "+",
  complete = function(lead, line)
    if #vim.split(vim.trim(line), "%s+") <= 2 then
      return vim.fn.getcompletion(lead, "file")
    end
    return {}
  end,
  desc = "Replay a recorded OpenUI stream",
})

vim.api.nvim_create_user_command("OpenUIPatch", function(cmd)
  run("patch", cmd.fargs[1])
end, { nargs = 1, complete = "file", desc = "Apply a completed patch to the current OpenUI float" })

vim.api.nvim_create_user_command("OpenUICancel", function()
  run("cancel_edit")
end, { desc = "Cancel a pending OpenUI chat edit" })

vim.api.nvim_create_user_command("OpenUIPrompt", function()
  run("prompt")
end, { desc = "View the active OpenUI system prompt" })
