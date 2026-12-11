local M = {}

local function check_curl(health)
  if vim.fn.executable("curl") ~= 1 then
    health.warn(
      "Install curl 7.76.0 or newer to use :OpenUI. File preview and replay work offline."
    )
    return
  end
  local ok, process = pcall(vim.system, { "curl", "--version" }, { text = true })
  local result = ok and process:wait(1000)
  local version = result and result.code == 0 and result.stdout:match("^curl (%S+)")
  local parsed = version and vim.version.parse(version)
  if not parsed then
    health.warn("Could not determine the curl version. :OpenUI needs curl 7.76.0 or newer.")
  elseif vim.version.lt(parsed, "7.76.0") then
    health.warn(("curl %s is too old for :OpenUI. Install curl 7.76.0 or newer."):format(version))
  else
    health.ok("curl " .. version .. " is available for :OpenUI")
  end
end

function M.check()
  local health = vim.health
  health.start("OpenUI")
  if vim.system and vim.uv and vim.ui.open then
    health.ok("Neovim provides vim.system, vim.uv and vim.ui.open")
  else
    health.error("Neovim 0.10 or later is required")
  end
  check_curl(health)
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
