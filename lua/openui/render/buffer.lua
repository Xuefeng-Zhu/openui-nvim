---Apply layout changes to a scratch buffer without replacing unchanged rows.
local api = vim.api
local M = { ns = api.nvim_create_namespace("openui.view"), focus_ns = api.nvim_create_namespace("openui.focus") }

function M.flatten(block)
  local rows, controls, seen, occurrences = {}, {}, {}, {}
  local pending = false
  for y, row in ipairs(block) do
    local chunks, marks, offset = {}, {}, 0
    for _, piece in ipairs(row) do
      local finish = offset + #piece.text
      chunks[#chunks + 1] = piece.text
      if piece.hl and finish > offset then
        marks[#marks + 1] = { first = offset, last = finish, hl = piece.hl }
        pending = pending or piece.hl == "OpenUIPending" or piece.hl == "OpenUIPendingPulse"
      end
      if piece.control and finish > offset then
        local control = seen[piece.control]
        if not control then
          local base = piece.control.key
          occurrences[base] = (occurrences[base] or 0) + 1
          control = { key = base .. "#" .. occurrences[base], activate = piece.control.activate, spans = {} }
          seen[piece.control] = control
          controls[#controls + 1] = control
        end
        control.spans[#control.spans + 1] = { row = y - 1, first = offset, last = finish }
      end
      offset = finish
    end
    rows[y] = { text = table.concat(chunks), marks = marks }
  end
  if #rows == 0 then rows[1] = { text = "", marks = {} } end
  return rows, controls, pending
end

local function remove(buf, row)
  for _, id in ipairs(row.ids or {}) do api.nvim_buf_del_extmark(buf, M.ns, id) end
end

local function install(buf, row, index)
  row.ids = {}
  for _, mark in ipairs(row.marks) do
    row.ids[#row.ids + 1] = api.nvim_buf_set_extmark(buf, M.ns, index - 1, mark.first, {
      end_col = mark.last, hl_group = mark.hl, priority = 100,
      right_gravity = true, end_right_gravity = false,
    })
  end
end

function M.update(buf, old, new)
  local before, after = #old, #new
  local prefix, suffix = 0, 0
  while prefix < math.min(before, after) and old[prefix + 1].text == new[prefix + 1].text do
    prefix = prefix + 1
  end
  while suffix < math.min(before, after) - prefix
    and old[before - suffix].text == new[after - suffix].text do
    suffix = suffix + 1
  end
  if before - suffix > prefix or after - suffix > prefix then
    for i = prefix + 1, before - suffix do remove(buf, old[i]) end
    local replacement = {}
    for i = prefix + 1, after - suffix do replacement[#replacement + 1] = new[i].text end
    vim.bo[buf].modifiable = true
    api.nvim_buf_set_lines(buf, prefix, before - suffix, false, replacement)
    vim.bo[buf].modifiable = false
  end
  for i, row in ipairs(new) do
    local previous
    if i <= prefix then previous = old[i] end
    if i > after - suffix then previous = old[before - after + i] end
    if previous and vim.deep_equal(previous.marks, row.marks) then
      row.ids = previous.ids
    else
      if previous then remove(buf, previous) end
      install(buf, row, i)
    end
  end
  return prefix, suffix
end

return M
