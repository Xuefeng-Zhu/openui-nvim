---Build a system prompt from the ordered LibrarySpec shipped with the plugin.
local json = require("openui.lang.json")
local Library = require("openui.lang.library")

local M = {}

local function signature(meta, prefix)
  local line = (prefix or "") .. meta.signature
  if meta.description and meta.description ~= "" then
    line = line .. " — " .. meta.description:gsub("%s+", " ")
  end
  return line
end

---@param library? OpenUILibrarySpec
---@return string
function M.generate(library)
  local spec = (library or Library.default()).spec
  local lines = {
    "Respond using OpenUI Lang 1.0. Return only the OpenUI program.",
    "",
    "## Syntax",
    "Write one identifier = expression statement per line. Define root first as a component"
      .. (spec.root and (" (usually " .. spec.root .. ")") or "") .. ".",
    "Pass component arguments positionally. Omit trailing optional arguments and pass null to skip an intermediate one.",
    "Use double-quoted strings, numbers, booleans, null, arrays, objects and references. Dot access on an array plucks a field.",
    "Expressions support arithmetic, comparisons, &&, ||, ! and condition ? yes : no.",
    "Declare state with $name = defaultValue on its own line. Pass only $name to a $binding prop for two-way binding.",
    "",
    "## Component signatures",
    "A ? marks an optional argument. Use references for subcomponents.",
  }
  local seen = {}
  for _, group in ipairs(spec.componentGroups or {}) do
    vim.list_extend(lines, { "", "### " .. group.name })
    for _, name in ipairs(group.components) do
      lines[#lines + 1] = signature(spec.components[name])
      seen[name] = true
    end
  end
  local other = false
  for _, name in ipairs(json.keys(spec.components)) do
    if not seen[name] then
      if not other then vim.list_extend(lines, { "", "### Other" }) end
      other = true
      lines[#lines + 1] = signature(spec.components[name])
    end
  end
  vim.list_extend(lines, { "", "## Functions" })
  for _, group in ipairs({ spec.builtinFunctions or Library.default().spec.builtinFunctions, spec.functions or {} }) do
    for _, name in ipairs(json.keys(group)) do lines[#lines + 1] = signature(group[name], "@") end
  end
  vim.list_extend(lines, {
    'Inline the @Each template, for example @Each(rows, "item", TextContent(item.title)).',
    "",
    "## Actions",
    'Pass one step, such as @ToAssistant("Show details"), or Action([...]) for several steps.',
    "Steps execute in order. A Button without an action sends its label to the assistant.",
  })
  for _, group in ipairs({ spec.builtinActions or Library.default().spec.builtinActions, spec.actions or {} }) do
    for _, name in ipairs(json.keys(group)) do
      if name ~= "Run" then lines[#lines + 1] = signature(group[name], "- @") end
    end
  end
  vim.list_extend(lines, {
    "",
    "## Streaming",
    "Write the main layout first using forward references. Define the references in visual order.",
    "Give forms, controls, table columns and chart series separate statements.",
    "Form takes its Buttons reference second and its FormControl references third. The renderer shows validation errors.",
    "Every reference must resolve. Every UI statement must be reachable from root.",
    "Each response is a complete program. Keep identifiers stable when updating an existing UI.",
  })
  local examples = (spec.promptOptions or {}).examples or {}
  if #examples > 0 then
    vim.list_extend(lines, { "", "## Examples", "", table.concat(examples, "\n\n") })
  end
  return table.concat(lines, "\n")
end

return M
