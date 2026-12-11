---Connect completions, file buffers and recordings to one runtime and float.
local api = vim.api
local json = require("openui.lang.json")
local lang = require("openui.lang")
local llm = require("openui.llm")
local Tools = require("openui.lang.tools")
local source_text = require("openui.lang.source")
local View = require("openui.render")
local diagnostics = require("openui.render.diagnostics")
local M = {}
local sessions = {}
local previews = {}

local Session = {}
Session.__index = Session

---@class OpenUIOptions: OpenUILLMOptions
---@field library? OpenUILibrarySpec
---@field theme? table OpenUI highlight overrides with optional light and dark tables.
---@field window? OpenUIViewOptions
---@field runtime? OpenUIRuntimeOptions
---@field edit_mode? boolean Request patches for follow-up turns once a UI is visible.
---@field on_to_assistant? fun(event: table, session: OpenUISession) Override the next chat turn.
---@field on_action? fun(event: table, session: OpenUISession) Observe dispatched events.

---@class OpenUISession
---@field opts OpenUIOptions
---@field runtime OpenUIRuntime
---@field view OpenUIView
---@field messages {role: string, content: string}[]
---@field active? table
---@field source? string
---@field group? integer

local function after(ms, callback)
  local timer = vim.defer_fn(callback, ms)
  return function()
    if not timer:is_closing() then
      timer:stop()
      timer:close()
    end
  end
end

local function open_url(event)
  local url = event.params.url
  local scheme = type(url) == "string" and url:match("^([%a][%w+.-]*):")
  if not scheme or url:find("%c") then
    error("OpenUI action requires an absolute URL", 0)
  end
  scheme = scheme:lower()
  if scheme ~= "http" and scheme ~= "https" and scheme ~= "mailto" then
    error("Unsupported OpenUI URL scheme " .. scheme, 0)
  end
  local _, err = vim.ui.open(url)
  if err then
    error(err, 0)
  end
end

function Session:_event(event)
  local handlers = self.runtime.library.action_handlers
  if handlers and handlers[event.type] then
    handlers[event.type](event, self)
  end
  if self.opts.on_action then
    self.opts.on_action(event, self)
  end
  if event.type == "open_url" then
    open_url(event)
  elseif event.type == "continue_conversation" then
    if self.opts.on_to_assistant then
      self.opts.on_to_assistant(event, self)
    else
      local message = event.humanFriendlyMessage
      local context =
        json.array({ "User clicked: " .. message, event.formState, event.params.context })
      local content = message .. "\ncontext and form values = " .. json.encode(context)
      -- Finish the action plan before a new program changes the runtime epoch.
      vim.schedule(function()
        if not self.view.closed and not self.active then
          self:ask(content)
        end
      end)
    end
  end
end

function Session:_cancel()
  local active = self.active
  self.active = nil
  if active then
    if active.cancel_flush then
      active.cancel_flush()
    end
    if active.cancel then
      active.cancel()
    end
  end
end

function Session:close()
  self.view:close()
end

local function session(opts, suffix)
  opts = opts or {}
  local window = opts.window or {}
  local base = window.title or "OpenUI"
  local self = setmetatable(
    { opts = opts, messages = {}, base = base, title = base .. (suffix or "") },
    Session
  )
  local runtime_opts = vim.tbl_extend("force", {
    schedule = function(seconds, callback)
      return after(math.floor(seconds * 1000), callback)
    end,
  }, opts.runtime or {})
  local on_event = runtime_opts.on_event
  runtime_opts.on_event = function(event)
    if on_event then
      on_event(event)
    end
    self:_event(event)
  end
  self.runtime = lang.Runtime.new(opts.library, runtime_opts)
  self.runtime:start()
  local view_opts = vim.tbl_extend("force", window, { title = self.title })
  local on_close = view_opts.on_close
  view_opts.on_close = function()
    sessions[self.view.buf] = nil
    self:_cancel()
    self.runtime:close()
    if self.group then
      api.nvim_del_augroup_by_id(self.group)
    end
    if self.close_source then
      self.close_source()
    end
    if on_close then
      on_close()
    end
  end
  self.view = View.new(self.runtime, view_opts)
  sessions[self.view.buf] = self
  return self
end

function M.current()
  return sessions[api.nvim_get_current_buf()]
end

---Merge a completed patch and repaint this session's existing view.
function Session:apply_patch(patch)
  assert(
    not self.view.closed and self.runtime.program.final and not self.active,
    "An OpenUI view must finish streaming before applying a patch"
  )
  local frame = self.runtime:apply_patch(patch)
  self.source = self.runtime.source or self.source
  local latest = self.messages[#self.messages]
  if latest and latest.role == "assistant" then
    latest.content = self.source
  end
  self.view:refresh()
  return frame
end

function M.patch(path)
  local current = assert(M.current(), "Run :OpenUIPatch in an OpenUI float")
  local patch, err = json.read(vim.fn.expand(path))
  assert(patch, err)
  return current:apply_patch(patch)
end

function Session:_can_edit()
  return self.opts.edit_mode
    and self.source ~= nil
    and self.runtime.program.final
    and self.runtime.frame.root ~= nil
end

function Session:system_prompt()
  local names = Tools.available(self.runtime.tools.provider)
  return llm.system_prompt(self.runtime.library, names, self:_can_edit())
end

function Session:cancel_edit()
  if not self.active or not self.active.edit then
    return false
  end
  self:_cancel()
  self.view:set_status(self.base)
  self.view:refresh()
  return true
end

function M.cancel_edit()
  local current = M.current()
  return current and current:cancel_edit()
end

function Session:_begin(title, edit)
  local active = { pending = {}, edit = edit }
  self.active = active
  self.view:set_status(title)
  if not edit then
    self.source = nil
    active.parser = lang.StreamingParser.new(self.runtime.library)
    self.runtime:load(active.parser:push(""))
  end
  return active
end

function Session:_flush(active)
  if active.cancel_flush then
    active.cancel_flush()
    active.cancel_flush = nil
  end
  if self.active == active and #active.pending > 0 then
    local text = table.concat(active.pending)
    active.pending = {}
    self.runtime:load(active.parser:push(text))
  end
end

function Session:_chunk(active, text)
  if self.active ~= active then
    return
  end
  active.pending[#active.pending + 1] = text
  if not active.edit and not active.cancel_flush then
    -- Coalesce a burst of SSE events before evaluating and scheduling a paint.
    active.cancel_flush = after(16, function()
      self:_flush(active)
    end)
  end
end

function Session:_finish(active, title, err)
  if self.active ~= active then
    return false
  end
  if not active.edit then
    self:_flush(active)
    if self.active ~= active then
      return false
    end
  end
  self.active = nil
  if active.edit then
    if not err then
      self.runtime:apply_patch(table.concat(active.pending))
      self.source = self.runtime.source or self.source
    end
  elseif not err then
    local parser = active.parser
    self.source = source_text.content(parser.source, true)
    self.runtime:load(parser:finish(), self.source)
  end
  self.view:set_status(title, err)
  self.view:refresh()
  return true
end

---@param content string
function Session:ask(content)
  if self.view.closed or self.active or vim.trim(content) == "" then
    return false
  end
  if #self.messages == 0 and self.source and self.source ~= "" then
    self.messages[1] = { role = "assistant", content = self.source }
  end
  local messages = { { role = "system", content = self:system_prompt() } }
  vim.list_extend(messages, self.messages)
  local errors = self.runtime.program.final and self.runtime.frame.errors or {}
  if #errors > 0 then
    content = content .. "\nOpenUI errors from the previous answer = " .. json.encode(errors)
  end
  local user = { role = "user", content = content }
  messages[#messages + 1] = user
  local edit = self:_can_edit()
  local active = self:_begin(self.base .. (edit and " · Editing" or " · Streaming"), edit)
  local ok, cancel = pcall(llm.stream, self.opts, messages, function(chunk)
    self:_chunk(active, chunk)
  end, function(err)
    if self:_finish(active, err and (self.base .. " · Error") or self.base, err) and not err then
      self.messages[#self.messages + 1] = user
      self.messages[#self.messages + 1] = { role = "assistant", content = self.source }
    end
  end)
  if ok then
    active.cancel = cancel
  else
    self:_finish(active, self.base .. " · Error", tostring(cancel))
  end
  return true
end

---@param prompt string
---@param opts? OpenUIOptions
---@return OpenUISession
function M.open(prompt, opts)
  assert(vim.trim(prompt) ~= "", "Provide a prompt to :OpenUI")
  local chat = session(opts)
  chat:ask(prompt)
  return chat
end

local function resolve_path(path, check_buffer)
  local expanded = vim.fn.expand(path)
  local absolute = vim.fn.fnamemodify(expanded, ":p")
  local loaded = check_buffer and vim.fn.bufnr(absolute)
  if (loaded and loaded > 0 and api.nvim_buf_is_loaded(loaded)) or vim.uv.fs_stat(absolute) then
    return absolute
  end
  if expanded ~= "" and not expanded:match("^[/\\]") and not expanded:match("^%a:") then
    return api.nvim_get_runtime_file(expanded, false)[1] or absolute
  end
  return absolute
end

---@param path? string
---@param opts? OpenUIOptions
---@return OpenUISession
function M.file(path, opts)
  local origin = api.nvim_get_current_buf()
  if path and path ~= "" then
    local absolute = resolve_path(path, true)
    local existing = vim.fn.bufnr(absolute)
    assert(
      (existing > 0 and api.nvim_buf_is_loaded(existing)) or vim.fn.filereadable(absolute) == 1,
      "Cannot read " .. absolute
    )
    origin = existing > 0 and existing or vim.fn.bufadd(absolute)
    vim.fn.bufload(origin)
  end
  local name = api.nvim_buf_get_name(origin)
  local label = name ~= "" and vim.fn.fnamemodify(name, ":t") or "Buffer"
  local preview = session(opts, " · " .. label)
  local changedtick
  local function update()
    if preview.view.closed then
      return
    end
    local tick = api.nvim_buf_get_changedtick(origin)
    if changedtick == tick then
      return
    end
    changedtick = tick
    preview:_cancel()
    preview.messages = {}
    local lines = api.nvim_buf_get_lines(origin, 0, -1, false)
    preview.source = table.concat(lines, "\n")
    local frame = preview.runtime:load(preview.source)
    preview.source_diagnostics = function()
      diagnostics.publish(origin, lines, frame)
    end
    if previews[origin][#previews[origin]] == preview then
      preview.source_diagnostics()
    end
    preview.view:set_status(preview.title)
  end
  local watching = previews[origin] or {}
  watching[#watching + 1] = preview
  previews[origin] = watching
  preview.close_source = function()
    local owner = watching[#watching] == preview
    for i, candidate in ipairs(watching) do
      if candidate == preview then
        table.remove(watching, i)
        break
      end
    end
    if #watching == 0 then
      previews[origin] = nil
    end
    if owner and api.nvim_buf_is_valid(origin) then
      if #watching > 0 then
        watching[#watching].source_diagnostics()
      else
        vim.diagnostic.reset(diagnostics.ns, origin)
      end
    end
  end
  preview.group = api.nvim_create_augroup("OpenUISource" .. preview.view.buf, { clear = true })
  api.nvim_create_autocmd({ "TextChanged", "TextChangedI", "TextChangedP" }, {
    group = preview.group,
    buffer = origin,
    callback = update,
  })
  api.nvim_create_autocmd("BufWipeout", {
    group = preview.group,
    buffer = origin,
    once = true,
    callback = function()
      vim.schedule(function()
        preview:close()
      end)
    end,
  })
  update()
  preview.view:refresh()
  return preview
end

local function recording(path)
  local contents, err = json.read(resolve_path(path))
  assert(contents, err)
  local data = json.decode(contents)
  local chunks = type(data) == "table" and (data.chunks or data)
  assert(
    json.is_array(chunks) and #chunks > 0,
    "Replay file must contain a nonempty JSON chunks array"
  )
  local result = {}
  for i, chunk in ipairs(chunks) do
    local text, delay
    if type(chunk) == "table" then
      text, delay = chunk.text, chunk.delay_ms
    else
      text = chunk
    end
    assert(type(text) == "string", "Missing replay chunk text at index " .. i)
    assert(
      delay == nil or (type(delay) == "number" and delay >= 0 and delay < math.huge),
      "Invalid delay_ms at index " .. i
    )
    result[i] = { text = text, delay = delay }
  end
  return result
end

---@param path string
---@param ms? integer Fixed delay overriding the recorded timing.
---@param opts? OpenUIOptions
---@return OpenUISession
function M.replay(path, ms, opts)
  assert(
    ms == nil or (type(ms) == "number" and ms >= 0 and ms < math.huge and ms % 1 == 0),
    "Replay delay must be a nonnegative integer"
  )
  local chunks = recording(path)
  local replay = session(opts, " · Replay")
  local active = replay:_begin(replay.title)
  local function delay(i)
    return ms or math.floor(chunks[i].delay or 45)
  end
  local i = 1
  local function tick()
    if replay.active ~= active then
      return
    end
    repeat
      replay:_chunk(active, chunks[i].text)
      i = i + 1
    until i > #chunks or delay(i) > 0
    if i > #chunks then
      replay:_finish(active, replay.title .. " complete")
    else
      active.cancel = after(delay(i), tick)
    end
  end
  active.cancel = after(0, tick)
  return replay
end

return M
