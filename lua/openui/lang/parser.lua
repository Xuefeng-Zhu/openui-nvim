local Compiler = require("openui.lang.compiler")
local Library = require("openui.lang.library")
local json = require("openui.lang.json")
local model = require("openui.lang.model")
local refs = require("openui.lang.references")
local source_text = require("openui.lang.source")
local syntax = require("openui.lang.syntax")

---@class OpenUIProgram
---@field statements table<string, OpenUIStatement>
---@field order string[] Statement names in source order, with duplicates collapsed.
---@field entry? string
---@field errors OpenUIDiagnostic[]
---@field unresolved string[]
---@field orphans string[]
---@field incomplete boolean
---@field final boolean
---@field state_names table<string, boolean>
---@field query_deps table<string, table<string, boolean>>
---@field state_reads table<string, table<string, boolean>>
---@field cyclic_queries table<string, boolean>

---@class OpenUIStreamingParser
---@field library OpenUILibrarySpec
local Parser = {}
Parser.__index = Parser

---@param library? OpenUILibrarySpec
---@return OpenUIStreamingParser
function Parser.new(library)
  library = library or Library.default()
  return setmetatable({
    library = library,
    unprefixed = library:unprefixed(),
    source = "",
    prefix = "",
    statements = {},
    order = {},
    compiled = setmetatable({}, { __mode = "k" }),
  }, Parser)
end

local function program(final, incomplete, order)
  return {
    statements = {},
    entry = nil,
    errors = json.array(),
    unresolved = json.array(),
    orphans = json.array(),
    order = json.array(order),
    incomplete = incomplete,
    final = final,
    state_names = {},
    query_deps = {},
    state_reads = {},
    cyclic_queries = {},
  }
end

local function static_non_component(entry, statements)
  local seen = {}
  while statements[entry] do
    local stmt = statements[entry]
    if stmt.kind ~= "value" then
      return entry == "root"
    end
    local tag = stmt.value.tag
    if tag ~= "ref" then
      return tag == "literal" or tag == "array" or tag == "object"
    end
    seen[entry], entry = true, stmt.value.name
    if refs.is_state(entry) or seen[entry] then
      return false
    end
  end
  return true
end

function Parser:build(statements, order, final, incomplete, has_text, pending, partial_state)
  local output = program(final, incomplete, order)
  local entry = statements.root and "root" or nil
  local reads = {}
  for _, name in ipairs(order) do
    local stmt = statements[name]
    local value = stmt.value
    if
      not entry
      and stmt.kind == "value"
      and value.tag == "call"
      and not value.prefixed
      and value.name == self.library.root
    then
      entry = name
    end
    local cached = self.compiled[stmt]
    reads[name] = cached and cached.reads or refs.collect(value)
    if stmt.kind == "state" then
      output.state_names[name] = true
    end
    for _, ref in ipairs(reads[name]) do
      if refs.is_state(ref) and not (stmt == pending and ref == partial_state) then
        output.state_names[ref] = true
      end
    end
  end
  output.entry = entry
  local reached, unresolved =
    refs.reachable(statements, refs.roots(statements, order, entry), reads)
  output.unresolved = json.array(unresolved)
  for _, name in ipairs(order) do
    if statements[name].kind == "query" then
      output.query_deps[name], output.state_reads[name] =
        refs.query_reads(statements[name], statements, reads)
    end
  end
  local groups, cyclic = refs.cycles(output.query_deps, order)
  output.cyclic_queries = cyclic
  for _, group in ipairs(groups) do
    output.errors[#output.errors + 1] = model.diagnostic(
      "parser",
      "query-cycle",
      "Cyclic query dependencies: " .. table.concat(group, ", "),
      group[1],
      "Query"
    )
  end
  for _, name in ipairs(order) do
    local stmt = statements[name]
    local cached = self.compiled[stmt] or { reads = reads[name] }
    local stage = final and "final" or "stream"
    if not cached[stage] then
      local compiler = Compiler.new(self.library, final)
      cached[stage] = { statement = compiler:compile(stmt), errors = compiler.errors }
      self.compiled[stmt] = cached
    end
    output.statements[name] = cached[stage].statement
    if reached[name] then
      for _, err in ipairs(cached[stage].errors) do
        output.errors[#output.errors + 1] = err
      end
    elseif entry then
      output.orphans[#output.orphans + 1] = name
    end
  end
  if final then
    local diagnostic
    if #order == 0 and has_text then
      diagnostic = model.diagnostic("parser", "parse-failed", "No statements in the response")
    elseif not entry then
      diagnostic = model.diagnostic("parser", "no-root", "No entry statement")
    elseif static_non_component(entry, output.statements) then
      diagnostic = model.diagnostic("parser", "no-root", "Entry is not a component", entry)
    end
    if diagnostic then
      output.errors[#output.errors + 1] = diagnostic
    end
  end
  return output
end

function Parser:update(final)
  local source = source_text.prepare(self.source, final)
  local offset = #self.prefix
  local tail = source:sub(offset + 1)
  -- Comments, markers and fences can reveal a continuation or replace the prefix.
  if source:sub(1, offset) ~= self.prefix or (offset > 0 and tail:match("^%s*%?")) then
    offset, tail = 0, source
    self.statements, self.order = {}, {}
  end
  local frame = syntax.scan(tail, self.unprefixed)
  self.prefix = source:sub(1, offset + frame.consumed)
  for _, stmt in ipairs(frame.completed) do
    refs.put(self.statements, self.order, stmt)
  end
  local current, order = {}, {}
  for i, name in ipairs(self.order) do
    current[name], order[i] = self.statements[name], name
  end
  local pending = frame.tail
  local partial_state
  if pending and (final or not frame.incomplete or not current[pending.name]) then
    refs.put(current, order, pending)
    -- A state token at the raw chunk boundary can still grow on the next push.
    local name = frame.partial_state
    if not final and name and self.source:sub(-#name) == name then
      partial_state = name
    end
  end
  return self:build(
    current,
    order,
    final,
    frame.incomplete,
    source:find("%S") ~= nil,
    pending,
    partial_state
  )
end

function Parser:snapshot(final)
  local ok, result = pcall(self.update, self, final)
  if ok then
    return result
  end
  local failed = program(final, false, {})
  failed.errors[1] = model.diagnostic("parser", "parse-exception", tostring(result))
  return failed
end

---Append a chunk and return a renderable snapshot. A push after finish starts a new stream.
---@param chunk string
---@return OpenUIProgram
function Parser:push(chunk)
  if self.finished then
    self.finished, self.source, self.prefix, self.statements, self.order = nil, "", "", {}, {}
  end
  self.source = self.source .. chunk
  return self:snapshot(false)
end

---Finalize the current stream, implicitly closing a truncated tail.
---@return OpenUIProgram
function Parser:finish()
  if not self.finished then
    self.finished = self:snapshot(true)
  end
  return self.finished
end

function Parser.parse(source, library)
  local parser = Parser.new(library)
  parser.source = source
  return parser:finish()
end

return Parser
