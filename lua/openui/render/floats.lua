---Size and configure the floating window around the rendered rows.
local api = vim.api
local layout = require("openui.render.layout")
local M = {}

function M.bounds(opts)
  local width = math.max(1, math.min(opts.max_width or 92, vim.o.columns - 4))
  local height =
    math.max(1, math.min(opts.max_height or math.floor(vim.o.lines * 0.75), vim.o.lines - 4))
  return math.floor(width), math.floor(height)
end

function M.resize(view, max_width, max_height)
  if view.opts.window == false then
    return
  end
  local padding = #view.controls > 0 and 2 or 0
  local width = math.min(max_width, math.max(12, layout.block_width(view.block) + padding))
  local height = math.min(max_height, #view.rows)
  local border = view.opts.border or "rounded"
  local config = {
    relative = "editor",
    style = "minimal",
    border = border,
    width = width,
    height = height,
    row = math.max(0, math.floor((vim.o.lines - height - 2) / 2)),
    col = math.max(0, math.floor((vim.o.columns - width - 2) / 2)),
  }
  if border ~= "none" and border ~= "" then
    config.title = { { " " .. view.title .. " ", "OpenUITitle" } }
    config.title_pos = "center"
  end
  if not view.win then
    view.win = api.nvim_open_win(view.buf, true, config)
    vim.wo[view.win].winhighlight = "NormalFloat:OpenUINormal,FloatBorder:OpenUIBorder"
    vim.wo[view.win].wrap = false
    api.nvim_create_autocmd("WinClosed", {
      group = view.augroup,
      pattern = tostring(view.win),
      once = true,
      callback = function()
        view:_close()
        vim.schedule(function()
          if api.nvim_buf_is_valid(view.buf) then
            api.nvim_buf_delete(view.buf, { force = true })
          end
        end)
      end,
    })
  elseif not vim.deep_equal(config, view.window_config) then
    api.nvim_win_set_config(view.win, config)
  end
  view.window_config = config
end

return M
