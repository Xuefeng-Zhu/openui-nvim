---OpenAI-compatible Chat Completions over curl and Server-Sent Events.
local M = {}

M.defaults = {
  base_url = "https://api.tokenfactory.nebius.com/v1",
  model = "Qwen/Qwen3-30B-A3B-Instruct-2507",
  timeout = 90,
}

---@class OpenUILLMOptions
---@field base_url? string API base ending in /v1 for the default endpoint.
---@field model? string
---@field api_key? string
---@field api_key_env? string
---@field timeout? number Total curl timeout in seconds.
---@field max_tokens? integer

---@param opts? OpenUILLMOptions
function M.resolve(opts)
  opts = opts or {}
  local config = vim.tbl_extend("force", M.defaults, opts)
  if opts.api_key == nil then
    if opts.api_key_env then
      config.api_key = vim.env[opts.api_key_env]
    else
      local key = vim.env.OPENUI_API_KEY
      config.api_key = key and key ~= "" and key or vim.env.NEBIUS_API_KEY
    end
  end
  return config
end

---Feed arbitrary byte chunks and emit one payload per SSE event.
---@param emit fun(data: string)
function M.decoder(emit)
  local tail, data = "", {}
  local function line(text)
    if text == "" then
      if #data > 0 then
        emit(table.concat(data, "\n"))
      end
      data = {}
    elseif text:match("^data:") then
      data[#data + 1] = (text:sub(6):gsub("^ ", ""))
    end
  end
  return function(chunk)
    local source = tail .. (chunk or "")
    local from = 1
    while true do
      local stop = source:find("[\r\n]", from)
      if not stop or (chunk and stop == #source and source:sub(stop, stop) == "\r") then
        break
      end
      line(source:sub(from, stop - 1))
      from = stop + (source:sub(stop, stop + 1) == "\r\n" and 2 or 1)
    end
    tail = source:sub(from)
    if not chunk then
      if tail ~= "" then
        line(tail)
      end
      line("")
    end
  end
end

local function quoted(value)
  return '"' .. value:gsub("\\", "\\\\"):gsub('"', '\\"') .. '"'
end

---@param config? OpenUILLMOptions
---@param messages {role: string, content: string}[]
---@param on_chunk fun(chunk: string)
---@param on_done fun(error?: string)
---@return fun() cancel
function M.stream(config, messages, on_chunk, on_done)
  config = M.resolve(config)
  local payload = vim.json.encode({
    model = config.model,
    stream = true,
    messages = messages,
    max_tokens = config.max_tokens,
  })
  local curl_config = { "data-binary = " .. quoted(payload) }
  if config.api_key and config.api_key ~= "" then
    assert(not config.api_key:find("%c"), "Invalid control character in OpenUI API key")
    curl_config[#curl_config + 1] = "header = "
      .. quoted("Authorization: Bearer " .. config.api_key)
  end
  local cancelled, received, finished, failure = false, false, false, nil
  local feed = M.decoder(function(data)
    if cancelled or failure then
      return
    end
    if vim.trim(data) == "[DONE]" then
      finished = true
      return
    end
    local ok, event = pcall(vim.json.decode, data)
    if not ok or type(event) ~= "table" then
      failure = "Invalid JSON event in completion stream"
      return
    end
    if event.error and event.error ~= vim.NIL then
      local message = type(event.error) == "table" and event.error.message or event.error
      failure = type(message) == "string" and message or "Provider returned a stream error"
      return
    end
    for _, choice in ipairs(type(event.choices) == "table" and event.choices or {}) do
      if type(choice) == "table" and (choice.index == 0 or choice.index == nil) then
        local delta = type(choice.delta) == "table" and choice.delta.content
        if type(delta) == "string" and delta ~= "" then
          received = true
          on_chunk(delta)
        end
        local reason = choice.finish_reason
        if type(reason) == "string" then
          finished = true
          if reason ~= "stop" then
            failure = "Completion ended with " .. reason
          end
        end
      end
    end
  end)
  local pending, scheduled = {}, false
  local function drain()
    scheduled = false
    local chunks = pending
    pending = {}
    if cancelled then
      return
    end
    for _, chunk in ipairs(chunks) do
      feed(chunk)
    end
  end
  local ok, process = pcall(vim.system, {
    "curl",
    "--disable",
    "-N",
    "--silent",
    "--show-error",
    "--fail-with-body",
    "--proto",
    "=http,https",
    "--max-time",
    tostring(config.timeout),
    "--header",
    "Accept: text/event-stream",
    "--header",
    "Content-Type: application/json",
    "--config",
    "-",
    "--url",
    config.base_url:gsub("/+$", "") .. "/chat/completions",
  }, {
    stdin = table.concat(curl_config, "\n") .. "\n",
    stdout = function(err, chunk)
      if err then
        failure = tostring(err)
      end
      if chunk then
        pending[#pending + 1] = chunk
        if not scheduled then
          scheduled = true
          vim.schedule(drain)
        end
      end
    end,
  }, function(result)
    vim.schedule(function()
      if cancelled then
        return
      end
      drain()
      feed(nil)
      if result.code ~= 0 then
        failure = "curl exited with code " .. result.code .. " " .. vim.trim(result.stderr or "")
      elseif not failure and not received then
        failure = "Completion returned no text"
      elseif not failure and not finished then
        failure = "Completion stream ended before the provider finished"
      end
      on_done(failure)
    end)
  end)
  if not ok then
    vim.schedule(function()
      if not cancelled then
        on_done(tostring(process))
      end
    end)
  end
  return function()
    cancelled = true
    if ok and not process:is_closing() then
      process:kill(15)
    end
  end
end

M.system_prompt = require("openui.prompt").generate
return M
