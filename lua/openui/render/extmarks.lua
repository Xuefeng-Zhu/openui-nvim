---Apply layout changes to a scratch buffer without replacing unchanged rows.
local api = vim.api
local M = {
  ns = api.nvim_create_namespace("openui.view"),
  focus_ns = api.nvim_create_namespace("openui.focus"),
}

function M.flatten(block)
  local rows, controls, seen, occurrences = {}, {}, {}, {}
  for y, row in ipairs(block) do
    local chunks, marks, offset = {}, {}, 0
    for _, piece in ipairs(row) do
      local finish = offset + #piece.text
      chunks[#chunks + 1] = piece.text
      if (piece.hl or piece.key) and finish > offset then
        marks[#marks + 1] = { first = offset, last = finish, hl = piece.hl, key = piece.key }
      end
      if piece.control and not piece.control.disabled and finish > offset then
        local control = seen[piece.control]
        if not control then
          local base = piece.control.key
          occurrences[base] = (occurrences[base] or 0) + 1
          control = {
            key = base .. "#" .. occurrences[base],
            activate = piece.control.activate,
            label = piece.control.label,
            spans = {},
          }
          seen[piece.control] = control
          controls[#controls + 1] = control
        end
        control.spans[#control.spans + 1] = { row = y - 1, first = offset, last = finish }
      end
      offset = finish
    end
    rows[y] = { text = table.concat(chunks), marks = marks }
  end
  if #rows == 0 then
    rows[1] = { text = "", marks = {} }
  end
  return rows, controls
end

local function sync_marks(buf, old, new, prefix, suffix, ids)
  local retained = {}
  for i, row in ipairs(new) do
    local previous
    if i <= prefix then
      previous = old[i]
    end
    if i > #new - suffix then
      previous = old[#old - #new + i]
    end
    row.ids = {}
    for j, mark in ipairs(row.marks) do
      local id = mark.key and ids[mark.key]
      local previous_mark = previous and previous.marks[j]
      if previous_mark and vim.deep_equal(previous_mark, mark) then
        id = previous.ids[j]
      else
        id = api.nvim_buf_set_extmark(buf, M.ns, i - 1, mark.first, {
          id = id,
          end_col = mark.last,
          hl_group = mark.hl,
          priority = 100,
          right_gravity = true,
          end_right_gravity = false,
        })
      end
      retained[id], row.ids[j] = true, id
      if mark.key then
        ids[mark.key] = id
      end
    end
  end
  for _, row in ipairs(old) do
    for j, id in ipairs(row.ids or {}) do
      if not retained[id] then
        api.nvim_buf_del_extmark(buf, M.ns, id)
        local key = row.marks[j].key
        if key and ids[key] == id then
          ids[key] = nil
        end
      end
    end
  end
end

function M.update(buf, old, new, ids)
  local before, after = #old, #new
  local prefix, suffix = 0, 0
  while prefix < math.min(before, after) and old[prefix + 1].text == new[prefix + 1].text do
    prefix = prefix + 1
  end
  while
    suffix < math.min(before, after) - prefix
    and old[before - suffix].text == new[after - suffix].text
  do
    suffix = suffix + 1
  end
  if before - suffix > prefix or after - suffix > prefix then
    local replacement = {}
    for i = prefix + 1, after - suffix do
      replacement[#replacement + 1] = new[i].text
    end
    vim.bo[buf].modifiable = true
    api.nvim_buf_set_lines(buf, prefix, before - suffix, false, replacement)
    vim.bo[buf].modifiable = false
  end
  sync_marks(buf, old, new, prefix, suffix, ids)
  return prefix, suffix
end

return M
