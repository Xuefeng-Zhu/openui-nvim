---Entry point for the OpenUI Neovim plugin.
local M = { lang = require("openui.lang") }
local registry = require("openui.registry")
local config = {}

---@param opts? OpenUIOptions
function M.setup(opts)
  config = opts or {}
  require("openui.render.highlights").setup(config.theme)
end

-- Setup can fail before a session exists to publish a final frame.
local function checked_library_call(label, fn, ...)
  local ok, result = pcall(fn, ...)
  if ok then
    return result
  end
  local message = "OpenUI setup failed for " .. label .. ": " .. tostring(result)
  local on_errors = (config.runtime or {}).on_errors
  if on_errors then
    pcall(on_errors, { { source = "runtime", code = "setup-error", message = message } })
  end
  vim.notify(message, vim.log.levels.ERROR, { title = "OpenUI" })
  error(message, 0)
end

function M.register_component(name, definition)
  checked_library_call(
    tostring(name),
    registry.register,
    "components",
    config.library,
    name,
    definition,
    type(definition) == "table" and definition.render
  )
end

function M.register_action(name, definition)
  checked_library_call(
    tostring(name),
    registry.register,
    "actions",
    config.library,
    name,
    definition,
    type(definition) == "table" and definition.handler
  )
end

function M.library()
  return checked_library_call("LibrarySpec", registry.library, config.library)
end

local function options()
  return vim.tbl_extend("force", config, { library = M.library() })
end

function M.open(prompt)
  return require("openui.chat").open(prompt, options())
end
function M.file(path)
  return require("openui.chat").file(path, options())
end
function M.replay(path, ms)
  return require("openui.chat").replay(path, ms, options())
end

function M.system_prompt()
  local current = require("openui.chat").current()
  if current then
    return current:system_prompt()
  end
  local names = require("openui.lang.tools").available((config.runtime or {}).tools)
  return require("openui.prompt").generate(M.library(), names)
end

function M.prompt()
  return require("openui.render.inspect").open(
    "OpenUI prompt",
    vim.split(M.system_prompt(), "\n", { plain = true }),
    "markdown"
  )
end

function M.patch(path)
  return require("openui.chat").patch(path)
end

function M.cancel_edit()
  return require("openui.chat").cancel_edit()
end

function M.config()
  return config
end

return M
