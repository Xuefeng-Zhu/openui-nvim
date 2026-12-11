---Entry point for the OpenUI Neovim plugin.
local M = { lang = require("openui.lang") }
local registry = require("openui.registry")
local config = {}

---@param opts? OpenUIOptions
function M.setup(opts)
  config = opts or {}
  require("openui.render.highlights").setup(config.theme)
end

function M.register_component(name, definition)
  registry.register(
    "components",
    config.library,
    name,
    definition,
    definition and definition.render
  )
end

function M.register_action(name, definition)
  registry.register("actions", config.library, name, definition, definition and definition.handler)
end

function M.library()
  return registry.library(config.library)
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
  local library = current and current.runtime.library or M.library()
  local provider = current and current.runtime.tools.provider or (config.runtime or {}).tools
  local names = require("openui.lang.tools").available(provider)
  return require("openui.prompt").generate(library, names)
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

function M.config()
  return config
end

return M
