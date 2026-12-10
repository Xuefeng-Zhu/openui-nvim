---Native scratch buffer and floating window for an OpenUI runtime.
local api = vim.api
local buffer = require("openui.render.buffer")
local components = require("openui.render.components")
local highlights = require("openui.render.highlights")
local lang = require("openui.lang")
local layout = require("openui.render.layout")

---@class OpenUIViewOptions
---@field title? string Float title.
---@field border? string|table Neovim float border.
---@field max_width? integer Maximum float content width.
---@field max_height? integer Maximum float content height.
---@field throttle_ms? integer Minimum delay before coalesced frame painting.
---@field window? boolean Set false to draw into a scratch buffer without a window.
---@field on_close? fun()

---@class OpenUIView
---@field runtime OpenUIRuntime
---@field buf integer
---@field win? integer
---@field closed boolean
---@field panels table
---@field pulse boolean
---@field error? string
local View = {}
View.__index = View

local function geometry(opts)
  local width = math.max(1, math.min(opts.max_width or 92, vim.o.columns - 4))
  local height = math.max(1, math.min(opts.max_height or math.floor(vim.o.lines * 0.75), vim.o.lines - 4))
  return math.floor(width), math.floor(height)
end

local function stop(timer)
  timer:stop()
  if not timer:is_closing() then timer:close() end
end

---@param runtime OpenUIRuntime
---@param opts? OpenUIViewOptions
---@return OpenUIView
function View.new(runtime, opts)
  opts = opts or {}
  highlights.define()
  local buf = api.nvim_create_buf(false, true)
  vim.bo[buf].bufhidden = "wipe"
  vim.bo[buf].filetype = "openui-view"
  vim.bo[buf].modifiable = false
  local self = setmetatable({
    runtime = runtime, opts = opts, buf = buf, closed = false, panels = {}, pulse = false,
    rows = { { text = "", marks = {} } }, controls = {}, title = opts.title or "OpenUI",
    timer = assert(vim.uv.new_timer()), animation = assert(vim.uv.new_timer()),
    augroup = api.nvim_create_augroup("OpenUIView" .. buf, { clear = true }),
  }, View)
  if not runtime.frame then runtime:load(lang.StreamingParser.new(runtime.library):push("")) end
  self.unsubscribe = runtime:subscribe(function() self:request() end)
  api.nvim_create_autocmd("BufWipeout", {
    group = self.augroup, buffer = buf, once = true,
    callback = function() self:_close() end,
  })
  api.nvim_create_autocmd("VimResized", {
    group = self.augroup,
    callback = function() self:request() end,
  })
  api.nvim_create_autocmd("ColorScheme", { group = self.augroup, callback = highlights.define })
  api.nvim_create_autocmd("CursorMoved", {
    group = self.augroup, buffer = buf,
    callback = function() self:_focus(self:_under_cursor()) end,
  })
  local function map(lhs, fn, description)
    vim.keymap.set("n", lhs, fn, { buffer = buf, nowait = true, silent = true, desc = description })
  end
  map("q", function() self:close() end, "Close OpenUI")
  map("<Esc>", function() self:close() end, "Close OpenUI")
  map("<Tab>", function() self:move(1) end, "Next OpenUI control")
  map("<S-Tab>", function() self:move(-1) end, "Previous OpenUI control")
  map("<CR>", function() self:activate() end, "Activate OpenUI control")
  self:refresh()
  return self
end

function View:_close()
  if self.closed then return end
  self.closed = true
  self.unsubscribe()
  stop(self.timer)
  stop(self.animation)
  api.nvim_del_augroup_by_id(self.augroup)
  if self.opts.on_close then self.opts.on_close() end
end

function View:close()
  self:_close()
  if self.win and api.nvim_win_is_valid(self.win) then api.nvim_win_close(self.win, true) end
  if api.nvim_buf_is_valid(self.buf) then api.nvim_buf_delete(self.buf, { force = true }) end
end

function View:request()
  if self.closed or self.queued then return end
  self.queued = true
  self.timer:start(self.opts.throttle_ms or 40, 0, vim.schedule_wrap(function()
    if self.queued then self:refresh() end
  end))
end

function View:_size(max_width, max_height)
  if self.opts.window == false then return end
  local width = math.min(max_width, math.max(12, layout.block_width(self.block)))
  local height = math.min(max_height, #self.rows)
  local border = self.opts.border or "rounded"
  local config = {
    relative = "editor", style = "minimal", border = border,
    width = width, height = height,
    row = math.max(0, math.floor((vim.o.lines - height - 2) / 2)),
    col = math.max(0, math.floor((vim.o.columns - width - 2) / 2)),
  }
  if border ~= "none" and border ~= "" then
    config.title = { { " " .. self.title .. " ", "OpenUITitle" } }
    config.title_pos = "center"
  end
  if not self.win then
    self.win = api.nvim_open_win(self.buf, true, config)
    vim.wo[self.win].winhighlight = "NormalFloat:OpenUINormal,FloatBorder:OpenUIBorder"
    vim.wo[self.win].wrap = false
    api.nvim_create_autocmd("WinClosed", {
      group = self.augroup, pattern = tostring(self.win), once = true,
      callback = function()
        self:_close()
        vim.schedule(function()
          if api.nvim_buf_is_valid(self.buf) then api.nvim_buf_delete(self.buf, { force = true }) end
        end)
      end,
    })
  elseif not vim.deep_equal(config, self.window_config) then
    api.nvim_win_set_config(self.win, config)
  end
  self.window_config = config
end

function View:set_status(title, error_message)
  self.title = title or self.opts.title or "OpenUI"
  self.error = error_message
  self:request()
end

function View:_cursor()
  if not self.win or not api.nvim_win_is_valid(self.win) then return end
  return api.nvim_win_get_cursor(self.win)
end

function View:_under_cursor(cursor)
  cursor = cursor or self:_cursor()
  if not cursor then return nil end
  for i, control in ipairs(self.controls) do
    for _, span in ipairs(control.spans) do
      if cursor[1] == span.row + 1 and cursor[2] >= span.first and cursor[2] < span.last then return i end
    end
  end
end

function View:_focus(index, force)
  if self.closed or (self.focus == index and not force) then return end
  self.focus = index
  api.nvim_buf_clear_namespace(self.buf, buffer.focus_ns, 0, -1)
  local control = self.controls[index]
  if not control then return end
  for _, span in ipairs(control.spans) do
    api.nvim_buf_set_extmark(self.buf, buffer.focus_ns, span.row, span.first, {
      end_col = span.last, hl_group = "OpenUIFocus", priority = 200,
    })
  end
end

---Select the indexed control and move the cursor to its first region.
function View:focus_control(index)
  local control = self.controls[index]
  if not control then return false end
  if self:_cursor() then
    api.nvim_win_set_cursor(self.win, { control.spans[1].row + 1, control.spans[1].first })
  end
  self:_focus(index)
  return true
end

function View:move(direction)
  local count = #self.controls
  if count == 0 then return end
  local cursor = self:_cursor()
  local current = self:_under_cursor(cursor) or (not cursor and self.focus)
  if current then return self:focus_control((current - 1 + direction) % count + 1) end
  if direction > 0 then
    if cursor then
      for i, control in ipairs(self.controls) do
        local first = control.spans[1]
        if first.row > cursor[1] - 1 or (first.row == cursor[1] - 1 and first.first > cursor[2]) then
          return self:focus_control(i)
        end
      end
    end
    return self:focus_control(1)
  end
  if cursor then
    for i = count, 1, -1 do
      local first = self.controls[i].spans[1]
      if first.row < cursor[1] - 1 or (first.row == cursor[1] - 1 and first.first < cursor[2]) then
        return self:focus_control(i)
      end
    end
  end
  return self:focus_control(count)
end

function View:activate()
  if self.closed then return end
  if self.queued then self:refresh() end
  local cursor = self:_cursor()
  local index = self:_under_cursor(cursor) or (not cursor and self.focus)
  if not index then return self:move(1) end
  self.controls[index].activate()
  if self.queued then self:refresh() end
end

local function save_view(win)
  if win and api.nvim_win_is_valid(win) then return api.nvim_win_call(win, vim.fn.winsaveview) end
end

function View:refresh()
  if self.closed then return end
  self.timer:stop()
  self.queued = false
  local width, height = geometry(self.opts)
  local frame = self.runtime.frame
  local block = self.runtime:render_view(function(current) return components.draw(self, current, width) end)
  if self.runtime.render_error then
    local message = self.runtime.render_error.message
    block = layout.vertical({ block or {}, layout.text(message, "OpenUIError", width) }, 1)
  end
  self.block = block or {}
  local rows, targets, pending = buffer.flatten(self.block)
  local saved = save_view(self.win)
  local old_focus = self.controls[self:_under_cursor() or (not saved and self.focus)]
  local previous_count = #self.rows
  local prefix, suffix = buffer.update(self.buf, self.rows, rows)
  self.rows, self.controls = rows, targets
  self:_size(width, height)
  if saved then
    local function translate(row)
      if row <= prefix then return row end
      if row > previous_count - suffix then return math.max(1, row + #rows - previous_count) end
      return math.min(row, #rows)
    end
    saved.lnum, saved.topline = translate(saved.lnum), translate(saved.topline)
    api.nvim_win_call(self.win, function() vim.fn.winrestview(saved) end)
  end
  local focused
  if old_focus then
    for i, target in ipairs(targets) do
      if target.key == old_focus.key then focused = i; break end
    end
  end
  local under = self:_under_cursor()
  if saved and focused and focused ~= under then self:focus_control(focused) end
  self:_focus(focused or self:_under_cursor(), true)
  local animate = pending and not frame.program.final and self.error == nil
  if animate and not self.animation:is_active() then
    self.animation:start(360, 360, vim.schedule_wrap(function()
      if not self.closed and self.animation:is_active() then
        self.pulse = not self.pulse
        self:request()
      end
    end))
  elseif not animate then
    self.animation:stop()
    self.pulse = false
  end
end

return View
