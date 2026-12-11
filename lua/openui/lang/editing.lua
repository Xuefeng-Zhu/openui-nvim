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
  local function statements(text, skip_incomplete)
    local result = syntax.scan(source.prepare(text, true), unprefixed)
    if not (skip_incomplete and result.incomplete) then
      result.completed[#result.completed + 1] = result.tail
    end
    return result.completed
  end
  local changes = statements(patch, true)
  if #changes == 0 then
    return current
  end
  local replacements, patch_order = {}, {}
  for _, stmt in ipairs(changes) do
    refs.put(replacements, patch_order, stmt)
  end
  local merged, order = {}, {}
  for _, stmt in ipairs(statements(current)) do
    refs.put(merged, order, stmt)
  end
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
    if merged[name] then
      alive[#alive + 1] = name
    end
  end
  local kept = merged
  if merged.root then
    local roots = { "root" }
    for _, name in ipairs(alive) do
      if merged[name].kind == "state" then
        roots[#roots + 1] = name
      end
    end
    kept = refs.reachable(merged, roots, nil, true)
  end
  local lines = {}
  for _, name in ipairs(alive) do
    if kept[name] then
      lines[#lines + 1] = merged[name].source
    end
  end
  return table.concat(lines, "\n")
end

return M
