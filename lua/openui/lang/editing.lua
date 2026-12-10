local Library = require("openui.lang.library")
local json = require("openui.lang.json")
local refs = require("openui.lang.references")
local source = require("openui.lang.source")
local syntax = require("openui.lang.syntax")

local M = {}

---Merge a completed patch and prune statements unreachable from root or tool arguments.
---@param current string
---@param patch string
---@param library? OpenUILibrarySpec
---@return string
function M.merge(current, patch, library)
  local unprefixed = (library or Library.default()):unprefixed()
  local function statements(text)
    local result = syntax.scan(source.prepare(text, true), unprefixed)
    result.completed[#result.completed + 1] = result.tail
    return result.completed
  end
  local merged, order, replacements, patch_order = {}, {}, {}, {}
  for _, stmt in ipairs(statements(current)) do refs.put(merged, order, stmt) end
  for _, stmt in ipairs(statements(patch)) do refs.put(replacements, patch_order, stmt) end
  for _, name in ipairs(patch_order) do
    local stmt = replacements[name]
    if stmt.value.tag == "literal" and stmt.value.value == json.null then
      merged[name] = nil
    else
      refs.put(merged, order, stmt)
    end
  end
  local alive = {}
  for _, name in ipairs(order) do
    if merged[name] then alive[#alive + 1] = name end
  end
  local kept = merged
  if merged.root then kept = refs.reachable(merged, refs.roots(merged, alive, "root")) end
  local lines = {}
  for _, name in ipairs(alive) do
    if kept[name] then lines[#lines + 1] = merged[name].source end
  end
  return table.concat(lines, "\n")
end

return M
