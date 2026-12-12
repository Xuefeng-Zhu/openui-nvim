local directory = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h")
local saved = "None"

return require("openui.chat").replay(directory .. "/pickup.json", 500, {
  runtime = {
    tools = {
      readNote = function()
        return { text = saved }
      end,
      saveNote = function(args)
        saved = args.text
        return { ok = true }
      end,
    },
  },
  on_to_assistant = function(event)
    vim.notify("Submitted: " .. event.formState.pickup.note.value)
  end,
})
