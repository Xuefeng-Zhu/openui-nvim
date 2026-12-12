if vim.g.loaded_openui then
  return
end
vim.g.loaded_openui = true

local function run(action, ...)
  local ok, err = pcall(require("openui")[action], ...)
  if not ok and not vim.startswith(tostring(err), "OpenUI setup failed for ") then
    vim.notify(tostring(err), vim.log.levels.ERROR, { title = "OpenUI" })
  end
end

local function examples()
  local found = {}
  for _, path in ipairs(vim.api.nvim_get_runtime_file("examples/*", true)) do
    local file = vim.fn.fnamemodify(path, ":t")
    local name, action = file:match("^(.+)%.openui$"), "file"
    if not name then
      name, action = file:match("^(.+)%.stream%.json$"), "replay"
    end
    if name and not found[name] and vim.fn.filereadable(path) == 1 then
      found[name] = { path = path, action = action }
    end
  end
  return found
end

local function example_names(found)
  local names = vim.tbl_keys(found)
  table.sort(names)
  return names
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

vim.api.nvim_create_user_command("OpenUIExample", function(cmd)
  local found = examples()
  local function open(name)
    local entry = found[name]
    run(entry.action, entry.path)
  end

  local name = cmd.fargs[1]
  if name and found[name] then
    open(name)
  elseif name or not next(found) then
    local message = name and ("Unknown OpenUI example: " .. name) or "No OpenUI examples found"
    vim.notify(message, vim.log.levels.ERROR, { title = "OpenUI" })
  else
    vim.ui.select(example_names(found), { prompt = "OpenUI example" }, function(choice)
      if choice then
        open(choice)
      end
    end)
  end
end, {
  nargs = "?",
  complete = function(lead)
    return vim.tbl_filter(function(name)
      return vim.startswith(name, lead)
    end, example_names(examples()))
  end,
  desc = "Open a bundled OpenUI example",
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
