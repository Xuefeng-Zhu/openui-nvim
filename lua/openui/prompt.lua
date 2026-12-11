---Build a system prompt from the ordered LibrarySpec shipped with the plugin.
local json = require("openui.lang.json")
local Library = require("openui.lang.library")

local M = {}

local function schema_type(schema)
  if type(schema) ~= "table" then
    return "any"
  end
  local ref = Library.ref_name(schema)
  if ref then
    return ref
  end
  local options = Library.options(schema)
  if options then
    local types = {}
    for i, option in ipairs(options) do
      types[i] = schema_type(option)
    end
    return table.concat(types, " | ")
  end
  if schema.enum then
    local literals = {}
    for i, value in ipairs(schema.enum) do
      literals[i] = json.encode(value)
    end
    return table.concat(literals, " | ")
  end
  if schema.type == "array" then
    local item = schema_type(schema.items)
    if item:find(" | ", 1, true) then
      item = "(" .. item .. ")"
    end
    return item .. "[]"
  end
  if type(schema.type) == "table" then
    return table.concat(schema.type, " | ")
  end
  return schema.type or "any"
end

local function signature(meta, prefix, name, definition)
  meta = meta or {}
  local value = meta.signature
  if not value then
    local args = {}
    for i, param in ipairs(definition.params) do
      local required = param.required and param.default == nil
      args[i] = param.name .. (required and "" or "?") .. ": " .. schema_type(param.schema)
    end
    value = name .. "(" .. table.concat(args, ", ") .. ")"
    if definition.returns then
      value = value .. " → " .. schema_type(definition.returns)
    end
  end
  local line = (prefix or "") .. value
  if meta.description and meta.description ~= "" then
    line = line .. " — " .. meta.description:gsub("%s+", " ")
  end
  return line
end

---@param library? OpenUILibrarySpec
---@param tool_names? string[]
---@param edit? boolean
---@return string
function M.generate(library, tool_names, edit)
  library = library or Library.default()
  local spec = library.spec
  local lines = {
    edit and "Respond using OpenUI Lang 1.0. Return only a patch for the previous program."
      or "Respond using OpenUI Lang 1.0. Return only the OpenUI program.",
    "",
    "## Syntax",
    edit
        and "Write one identifier = expression statement per line. Include only statements to add, replace or delete."
      or "Write one identifier = expression statement per line. Define root first as a component"
        .. (library.root and (" (usually " .. library.root .. ")") or "")
        .. ".",
    "Pass component arguments positionally. Omit trailing optional arguments and pass null to skip an intermediate one.",
    "Use double-quoted strings, numbers, booleans, null, arrays, objects and references. Dot access on an array plucks a field.",
    "Expressions support arithmetic, comparisons, &&, ||, ! and condition ? yes : no.",
    "Declare state with $name = defaultValue on its own line. Pass only $name to a $binding prop for two-way binding.",
    "",
    "## Component signatures",
    "A ? marks an optional argument. Use references for subcomponents.",
  }
  local seen, metadata = {}, spec.components or {}
  for _, group in ipairs(spec.componentGroups or {}) do
    vim.list_extend(lines, { "", "### " .. group.name })
    for _, name in ipairs(group.components) do
      lines[#lines + 1] = signature(metadata[name], nil, name, library.components[name])
      seen[name] = true
    end
  end
  local other = false
  for _, name in ipairs(json.keys(library.components)) do
    if not seen[name] then
      if not other then
        vim.list_extend(lines, { "", "### Other" })
      end
      other = true
      lines[#lines + 1] = signature(metadata[name], nil, name, library.components[name])
    end
  end
  vim.list_extend(lines, { "", "## Functions" })
  local builtins = spec.builtinFunctions or Library.default().spec.builtinFunctions
  for _, name in ipairs(json.keys(builtins)) do
    lines[#lines + 1] = signature(builtins[name], "@")
  end
  for _, name in ipairs(json.keys(library.functions)) do
    lines[#lines + 1] = signature((spec.functions or {})[name], "@", name, library.functions[name])
  end
  vim.list_extend(lines, {
    'Inline the @Each template, for example @Each(rows, "item", TextContent(item.title)).',
    "",
    "## Actions",
    'Pass one step, such as @ToAssistant("Show details"), or Action([...]) for several steps.',
    "Steps execute in order. A Button without an action sends its label to the assistant.",
  })
  builtins = spec.builtinActions or Library.default().spec.builtinActions
  for _, name in ipairs(json.keys(builtins)) do
    if name ~= "Run" then
      lines[#lines + 1] = signature(builtins[name], "- @")
    end
  end
  for _, name in ipairs(json.keys(library.actions)) do
    lines[#lines + 1] = signature((spec.actions or {})[name], "- @", name, library.actions[name])
  end
  if tool_names and #tool_names > 0 then
    local names = {}
    for i, name in ipairs(tool_names) do
      names[i] = json.encode(name)
    end
    table.sort(names)
    vim.list_extend(lines, {
      "",
      "## Tools",
      "Available tools are " .. table.concat(names, ", ") .. ". Use only these names.",
      "name = Query(tool, args, defaults, refreshSeconds?)",
      "Queries run after the program is complete and rerun when their inputs change. Use an object for args.",
      "name = Mutation(tool, args)",
      "Mutations run only when an action invokes @Run(ref). Pass the declaration reference to @Run.",
      "- " .. signature(builtins.Run or Library.default().spec.builtinActions.Run, "@"),
    })
    if
      library.components.Stack
      and library.components.TextContent
      and library.components.Button
    then
      vim.list_extend(lines, {
        "For example, with tools read_note and save_note configured:",
        "```openui",
        'root = Stack([TextContent(note.text), Button("Save", Action([@Run(save), @Run(note)]))])',
        '$draft = "Hello"',
        'note = Query("read_note", {}, {text: "Loading"})',
        'save = Mutation("save_note", {text: $draft})',
        "```",
      })
    end
  end
  vim.list_extend(lines, {
    "",
    "## Streaming",
    "Write the main layout first using forward references. Define the references in visual order.",
    "Give forms, controls, table columns and chart series separate statements.",
    "Every reference must resolve. Every UI statement must be reachable from root.",
    edit
        and "Reuse existing identifiers. Omit unchanged statements. Use name = null to delete a statement."
      or "Each response is a complete program. Keep identifiers stable when updating an existing UI.",
  })
  if library.components.Form then
    lines[#lines + 1] = "The renderer shows validation errors below form fields."
  end
  local examples = (spec.promptOptions or {}).examples or {}
  if #examples > 0 then
    vim.list_extend(lines, { "", "## Examples", "", table.concat(examples, "\n\n") })
  end
  return table.concat(lines, "\n")
end

return M
