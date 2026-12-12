---Static references shared by program metadata, query dependencies and editing.
local M = {}

function M.is_state(name)
  return name:sub(1, 1) == "$"
end

function M.is_tool(statement)
  return statement and (statement.kind == "query" or statement.kind == "mutation")
end

function M.collect(expr, names, locals)
  names, locals = names or {}, locals or {}
  local tag = expr.tag
  if tag == "ref" then
    if not locals[expr.name] then
      names[#names + 1] = expr.name
    end
  elseif tag == "assign" then
    names[#names + 1] = expr.name
    M.collect(expr.value, names, locals)
  elseif tag == "component" then
    for _, prop in pairs(expr.props) do
      M.collect(prop, names, locals)
    end
  elseif tag == "call" then
    for i, arg in ipairs(expr.args) do
      local scope = locals
      if expr.prefixed and expr.name == "Each" and i == 3 then
        local variable = expr.args[2]
        if variable.tag == "literal" and type(variable.value) == "string" then
          scope = setmetatable({ [variable.value] = true }, { __index = locals })
        end
      end
      M.collect(arg, names, scope)
    end
  elseif tag == "array" or tag == "object" then
    for _, item in ipairs(expr.items) do
      M.collect(tag == "array" and item or item.value, names, locals)
    end
  elseif tag == "unary" then
    M.collect(expr.value, names, locals)
  elseif tag == "access" then
    M.collect(expr.value, names, locals)
    M.collect(expr.key, names, locals)
  elseif tag == "binary" then
    M.collect(expr.left, names, locals)
    M.collect(expr.right, names, locals)
  elseif tag == "conditional" then
    M.collect(expr.condition, names, locals)
    M.collect(expr.yes, names, locals)
    M.collect(expr.no, names, locals)
  end
  return names
end

function M.put(statements, order, statement)
  local name = statement.name
  if not statements[name] then
    order[#order + 1] = name
  end
  statements[name] = statement
end

function M.roots(statements, order, entry)
  local roots = {}
  if entry then
    roots[1] = entry
  end
  for _, name in ipairs(order) do
    if statements[name].kind ~= "value" then
      roots[#roots + 1] = name
    end
  end
  return roots
end

function M.reachable(statements, roots, reads, follow_declarations)
  local reached, unresolved, pending, active, missing = {}, {}, {}, {}, {}
  for i = #roots, 1, -1 do
    pending[#pending + 1] = { roots[i] }
  end
  while #pending > 0 do
    local item = table.remove(pending)
    local name, finish = item[1], item[2]
    local stmt = statements[name]
    if finish then
      active[name] = nil
    elseif active[name] or not stmt then
      if not M.is_state(name) and not missing[name] then
        unresolved[#unresolved + 1], missing[name] = name, true
      end
    elseif not reached[name] then
      reached[name], active[name] = true, true
      pending[#pending + 1] = { name, true }
      local children = reads and reads[name] or M.collect(stmt.value)
      for i = #children, 1, -1 do
        local child = children[i]
        if follow_declarations or (not M.is_state(child) and not M.is_tool(statements[child])) then
          pending[#pending + 1] = { child }
        end
      end
    end
  end
  return reached, unresolved
end

function M.query_reads(statement, statements, reads)
  local pending, seen, queries, state = {}, {}, {}, {}
  for i = 1, math.min(#statement.value.args, 2) do
    M.collect(statement.value.args[i], pending)
  end
  while #pending > 0 do
    local name = table.remove(pending)
    if not seen[name] then
      seen[name] = true
      local target = statements[name]
      if M.is_state(name) then
        state[name] = true
      elseif target and target.kind == "query" then
        queries[name] = true
      elseif target and target.kind == "value" then
        for _, child in ipairs(reads[name]) do
          pending[#pending + 1] = child
        end
      end
    end
  end
  return queries, state
end

local function visit(start, graph)
  local pending, reached = {}, {}
  for child in pairs(graph[start]) do
    pending[#pending + 1] = child
  end
  while #pending > 0 do
    local name = table.remove(pending)
    if not reached[name] then
      reached[name] = true
      for child in pairs(graph[name]) do
        pending[#pending + 1] = child
      end
    end
  end
  return reached
end

function M.cycles(graph, order)
  local reverse, groups, cyclic = {}, {}, {}
  for name in pairs(graph) do
    reverse[name] = {}
  end
  for name, dependencies in pairs(graph) do
    for target in pairs(dependencies) do
      reverse[target][name] = true
    end
  end
  for _, name in ipairs(order) do
    if graph[name] and not cyclic[name] then
      local forward = visit(name, graph)
      if forward[name] then
        local backward, group = visit(name, reverse), {}
        for _, child in ipairs(order) do
          if forward[child] and backward[child] then
            cyclic[child] = true
            group[#group + 1] = child
          end
        end
        groups[#groups + 1] = group
      end
    end
  end
  return groups, cyclic
end

return M
