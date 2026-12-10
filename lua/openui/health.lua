local M = {}

function M.check()
  local health = vim.health
  health.start("OpenUI")
  if vim.system and vim.uv and vim.ui.open then
    health.ok("Neovim provides vim.system, vim.uv and vim.ui.open")
  else
    health.error("Neovim 0.10 or later is required")
  end
  if vim.fn.executable("curl") == 1 then
    health.ok("curl is available for :OpenUI")
  else
    health.warn("Install curl to use :OpenUI. File preview and replay are available offline.")
  end
  local ok, library = pcall(require("openui.lang").LibrarySpec.default)
  if ok then
    health.ok(
      ("Bundled LibrarySpec loaded with %d components"):format(vim.tbl_count(library.components))
    )
  else
    health.error(tostring(library))
  end
  local config = require("openui.llm").resolve(require("openui").config())
  if config.api_key and config.api_key ~= "" then
    health.ok("API key configured")
  else
    health.info(
      "No API key configured. Set OPENUI_API_KEY, NEBIUS_API_KEY, or setup({ api_key_env = ... }) if your endpoint requires one."
    )
  end
  health.info("Chat model " .. config.model)
end

return M
