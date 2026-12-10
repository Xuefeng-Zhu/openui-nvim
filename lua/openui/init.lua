---Entry point for the OpenUI Neovim plugin.
local M = { lang = require("openui.lang") }
local config = {}

---@param opts? OpenUIOptions
function M.setup(opts)
  config = opts or {}
  require("openui.render.highlights").define()
end

function M.open(prompt) return require("openui.chat").open(prompt, config) end
function M.file(path) return require("openui.chat").file(path, config) end
function M.replay(path, ms) return require("openui.chat").replay(path, ms, config) end

function M.patch(path) return require("openui.chat").patch(path) end

function M.config() return config end

return M
