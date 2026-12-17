# OpenUI for Neovim

[![CI](https://github.com/Xuefeng-Zhu/openui-nvim/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/Xuefeng-Zhu/openui-nvim/actions/workflows/ci.yml)
[OpenUI Lang conformance](CONFORMANCE.md)

**Stream an LLM response into keyboard-driven dashboards, forms, and charts in a native Neovim float.**

## Try it in 60 seconds · no API key

```sh
git clone https://github.com/Xuefeng-Zhu/openui-nvim.git
cd openui-nvim
nvim -u examples/minimal_init.lua -c 'helptags doc'
```

The operations dashboard opens on startup. Use `Tab` and `Enter` to switch between Traffic and Regions, then `q` to close it. The startup command also makes `:help openui.txt` available. Run these commands one at a time, closing each float with `q`.

```vim
:OpenUIExample observatory
:OpenUIExample contact
:OpenUIExample streaming
```

The observatory replay is a **recording of a real Nebius Token Factory stream**, with all 83 text deltas and their relative arrival times from Qwen3-30B-A3B-Instruct-2507. Run `:OpenUIReplay examples/observatory.stream.json 60` for a fixed 60 ms interval, or use `0` to render immediately. In the contact form, edit the Name field to see the summary update, then try submitting with required fields empty. The minimal init reports follow-up messages locally, so you can use the demo controls offline. [Minimal init](examples/minimal_init.lua), [recording](examples/observatory.stream.json), [examples](examples/)

### Hello and an offline tool demo

From the checkout root, start Neovim with just the plugin and Neovim runtime.

```sh
nvim -u NONE -i NONE -n --cmd 'set runtimepath=.,$VIMRUNTIME' -c 'runtime plugin/openui.lua' -c 'OpenUIExample hello'
```

Close the **Hello** float with `q`, then run `:luafile examples/pickup.lua`. Watch the heading and form appear before Save. When replay completes, use `Tab` to focus Note, press `Enter`, type `Reception`, and press `Enter`. The saved note still reads `None`. Press `Tab` then `Enter` to save.

The demo writes to memory with `saveNote` and runs `readNote` again to display `Saved note: Reception`. The local submission handler prints `Submitted: Reception` from the form event. Check `:messages` to see it again. Closing the float discards the note. [Demo code](examples/pickup.lua) and [replay chunks](examples/pickup.json)

## Requirements and installation

- **Neovim 0.10.0 or newer** for `vim.system`, `vim.uv`, and `vim.ui.open`. [Neovim 0.10.0 release](https://github.com/neovim/neovim/releases/tag/v0.10.0)
- **curl 7.76.0 or newer** for live chat. File preview and replay run offline without curl. [curl option history](https://curl.se/docs/optionswhen.html)

Run `:checkhealth openui` to check Neovim, the bundled library, curl, and chat configuration. See `:help openui.txt` for the in-editor reference. [Vim help source](doc/openui.txt)

After installation, run `:OpenUIExample` from any working directory to choose a bundled example, or use Tab to complete its name.

```vim
:OpenUIExample contact
```

### lazy.nvim

```lua
{ "Xuefeng-Zhu/openui-nvim", opts = {} }
```

### packer.nvim

```lua
use({
  "Xuefeng-Zhu/openui-nvim",
  config = function()
    require("openui").setup()
  end,
})
```

### vim-plug

```vim
call plug#begin()
Plug 'Xuefeng-Zhu/openui-nvim'
call plug#end()
```

Run `:PlugInstall`, then restart Neovim. For custom options, call `require("openui").setup(...)` after `plug#end()`.

### mini.deps

```lua
MiniDeps.add("Xuefeng-Zhu/openui-nvim")
require("openui").setup()
```

### Native packages

For a POSIX shell, install into Neovim's data directory and restart Neovim.

```sh
git clone https://github.com/Xuefeng-Zhu/openui-nvim.git \
  "${XDG_DATA_HOME:-$HOME/.local/share}/${NVIM_APPNAME:-nvim}/site/pack/openui/start/openui-nvim"
```

The package goes under `site/pack/openui/start` in `stdpath('data')`. Run `:helptags ALL` if the help tags need generating.

## Configuration

All settings are optional. This block shows the defaults, including the options left unset.

```lua
require("openui").setup({
  base_url = "https://api.tokenfactory.nebius.com/v1",
  model = "Qwen/Qwen3-30B-A3B-Instruct-2507",
  api_key = nil,          -- Resolve from the environment
  api_key_env = nil,      -- OPENUI_API_KEY, then NEBIUS_API_KEY
  timeout = 90,           -- curl timeout in seconds
  max_tokens = nil,       -- Provider default output limit
  edit_mode = false,      -- Request patches on follow-up turns
  window = {
    title = "OpenUI",
    border = "rounded",
    max_width = 92,       -- Cells, clamped to the editor width
    max_height = nil,     -- 75% of editor height by default
    throttle_ms = 40,     -- Delay before a coalesced paint
    window = true,       -- Set false to render to a scratch buffer only
    on_close = nil,       -- Called when the view closes
  },
  theme = {},            -- Highlight links and overrides, with optional light/dark tables
  library = nil,         -- Bundled LibrarySpec plus registered extensions
  runtime = {},          -- Optional overrides for the language runtime
  on_to_assistant = nil, -- By default, @ToAssistant starts another chat turn
  on_action = nil,       -- Optional observer for events dispatched to the host
})
```

`runtime` accepts `functions` for custom language functions, `tools` for query and mutation providers, `state` and `form_state` for initial values, `on_event` and `on_errors` for runtime callbacks, `schedule` to override Neovim's timer scheduler, and `collate` to override string ordering. Unset entries use the runtime defaults. The top-level action callbacks receive `(event, session)`. [Runtime options](lua/openui/lang/runtime.lua), [Lua API](doc/openui.txt)

### Live chat

Set `base_url` to the API prefix. OpenUI appends `/chat/completions` and reads server-sent text deltas. Set `model` to a model ID served by that endpoint. An explicit `api_key` takes precedence over `api_key_env`, which selects one environment variable. With both unset, OpenUI uses `OPENUI_API_KEY` and falls back to `NEBIUS_API_KEY`. Set `api_key = ""` to omit the bearer header for a local server.

Set `edit_mode = true` to request a patch once a session is showing a completed program. The existing float and form remain usable while the patch streams. The session applies it after a successful response. Run `:OpenUICancel` from the float to cancel a pending edit.

| Endpoint | `base_url` | Example `model` | Key settings |
| --- | --- | --- | --- |
| Nebius Token Factory (default) | `https://api.tokenfactory.nebius.com/v1` | `Qwen/Qwen3-30B-A3B-Instruct-2507` | Export `NEBIUS_API_KEY`. |
| OpenAI | `https://api.openai.com/v1` | `gpt-6.1-terra` | Export `OPENAI_API_KEY` and set `api_key_env = "OPENAI_API_KEY"`. |
| Ollama | `http://localhost:11434/v1` | `qwen2.5:7b` | Set `api_key = ""` for the local server. |
| LM Studio | `http://localhost:1234/v1` | The model identifier shown in LM Studio | Set `api_key = ""` if local authentication is disabled. |

For example, with Ollama running and `ollama pull qwen2.5:7b` completed, configure your usual init as follows. For LM Studio, start its local server and use the matching URL and model ID. [Nebius](https://github.com/nebius/token-factory-cookbook), [OpenAI](https://developers.openai.com/api/docs/models/gpt-6.1-terra), [Ollama](https://docs.ollama.com/api/openai-compatibility), [LM Studio](https://lmstudio.ai/docs/developer/openai-compat)

```lua
require("openui").setup({
  base_url = "http://localhost:11434/v1",
  model = "qwen2.5:7b",
  api_key = "",
})
```

```vim
:OpenUI Make an operations dashboard with a traffic chart and a follow-up button.
```

Buttons with `@ToAssistant` continue the chat in the same float, with its conversation history, action context, and submitted form values.

## Commands and keys

| Command | What it does |
| --- | --- |
| `:OpenUI {prompt}` | Stream a generated interface from the configured endpoint. |
| `:OpenUIExample [name]` | Preview a bundled example or replay a bundled stream. Omit the name to choose from a list. |
| `:OpenUIFile [path]` | Preview a file or the current buffer and redraw on edits. Parser diagnostics appear on the source buffer. Searches the runtime path if a relative path is missing. |
| `:OpenUIReplay {file} [ms]` | Replay a JSON stream using recorded timings or a fixed interval. Searches the runtime path if a relative path is missing. |
| `:OpenUIPatch {file}` | Merge a completed patch into the current float, preserving entered values and unchanged query results. |
| `:OpenUICancel` | Cancel a pending chat edit and keep the current view. |
| `:OpenUIPrompt` | Inspect the generated system prompt for the current session or configured library. |
| `:OpenUIDescribe` | From a float, open a plain-text split with the controls in keyboard order, focus, and rendered content. |
| `:checkhealth openui` | Inspect editor, library, and chat readiness. |

| Key | Where | Action |
| --- | --- | --- |
| `Tab` / `Shift-Tab` | OpenUI view | Move focus to the next or previous control. |
| `Enter` | OpenUI view | Activate the control under the cursor or move to the next control. Fields use `vim.ui.input` or `vim.ui.select` where applicable. |
| `q` / `Esc` | OpenUI view | Close the float and cancel pending streaming work. |
| `Ctrl-W p` | File preview opened from the source window | Return to the source window to edit. |
| `q` | Prompt or description split | Close the split. |

For a live edit, open `examples/dashboard.openui` with `:edit` and run `:OpenUIFile`. To try a patch, save this line to `patch.oui`, open the dashboard preview, then run `:OpenUIPatch patch.oui` in the float. The patch updates `title` in place. `name = null` removes a statement, and editing the original buffer reloads its source.

```text
title = CardHeader("Operations dashboard", "Updated briefing for this week")
```

## Highlights

Run `:OpenUIExample dashboard` in a terminal with 72 columns and 40 rows to see all five weekdays. Press `Tab` twice, then `Enter` to compare all three regions. The highlight moves between controls without shifting the borders. To reproduce the demo's mint highlight for this session, run `:highlight OpenUIFocus guifg=#000000 guibg=#70e5ca ctermfg=0 ctermbg=14`.

Set `theme` keys to highlight links or `nvim_set_hl()` option tables. The `theme.light` and `theme.dark` tables override individual groups for the current `background`. OpenUI reapplies overrides when the colorscheme changes and supports terminal palette settings such as `ctermfg`.

| Group | Default link | Group | Default link |
| --- | --- | --- | --- |
| `OpenUINormal` | `NormalFloat` | `OpenUIBorder` | `FloatBorder` |
| `OpenUITitle` | `FloatTitle` | `OpenUIHeading` | `Title` |
| `OpenUISubheading` | `Label` | `OpenUIBold` | `Bold` |
| `OpenUIItalic` | `Italic` | `OpenUIMuted` | `Comment` |
| `OpenUICode` | `String` | `OpenUILink` | `Underlined` |
| `OpenUITag` | `Special` | `OpenUIImage` | `Comment` |
| `OpenUIChart` | `Special` | `OpenUIButton` | `Identifier` |
| `OpenUIInput` | `String` | `OpenUIFocus` | `Visual` |
| `OpenUIInfo` | `DiagnosticInfo` | `OpenUISuccess` | `DiagnosticOk` |
| `OpenUIWarning` | `DiagnosticWarn` | `OpenUIError` | `DiagnosticError` |

## Register a component and an action

Register extensions before opening a session. The property order defines the positional arguments, and `:OpenUIPrompt` includes both signatures. The renderer receives evaluated props and can create controls that dispatch through the same runtime as the bundled components.

```lua
local openui = require("openui")

openui.register_action("RecordNote", {
  props = { text = { type = "string" } },
  required = { "text" },
  handler = function(event)
    vim.notify(event.params.text)
  end,
})

openui.register_component("NoteCard", {
  props = {
    title = { type = "string" },
    action = { ["$ref"] = "#/$defs/ActionExpression" },
  },
  required = { "title", "action" },
  order = { "title", "action" },
  render = function(ctx, props)
    return ctx.stack({
      ctx.text(props.title, "OpenUIHeading"),
      ctx.button("Record note", props.action),
    })
  end,
})
```

Save this as `note.openui`, run `:OpenUIFile note.openui`, and activate **Record note** to see the notification.

```text
root = NoteCard("Observatory log", @RecordNote("The telescope is ready."))
```

## Add a custom function

Define the parameters and return type in `schema.functions`, then supply a Lua implementation under `runtime.functions` with the same name. The implementation receives a table of named arguments. Pass the positional order to `LibrarySpec.from_table`.

```lua
local openui = require("openui")
local LibrarySpec = openui.lang.LibrarySpec
local spec = require("openui.lang.json").copy(LibrarySpec.default().spec)

spec.schema.functions = spec.schema.functions or {}
spec.schema.functions.Scale = {
  params = {
    type = "object",
    properties = { value = { type = "number" }, factor = { type = "number", default = 2 } },
    required = { "value" },
  },
  returns = { type = "number" },
}

openui.setup({
  library = LibrarySpec.from_table(spec, { Scale = { "value", "factor" } }),
  runtime = {
    functions = {
      Scale = function(args)
        return args.value * args.factor
      end,
    },
  },
})
```

Open a file containing `root = TextContent("Scaled: " + @Scale(21))` to see
`Scaled: 42`. The runtime checks the argument and return types against the
schema.

## OpenUI Lang 1.0 spec coverage

The language core implements all 14 built-in functions, all five built-in actions, and all nine form validation rules. The same runtime handles state bindings, form scopes, queries, mutations, and custom actions in the float and in the headless fixtures. [OpenUI Lang 1.0 specification](https://github.com/thesysdev/openui/blob/1d57534/spec/language.md), [renderer gap review](GAP_REVIEW.md)

| Suite | Passing |
| --- | ---: |
| Level 1 program fixtures | 59 / 59 |
| Level 2 headless interaction fixtures | 12 / 12 |
| Streaming split replays across 762 chunkings | 8 / 8 |
| Language regressions | 23 / 23 |
| Neovim renderer and streaming, including all three bundled `.openui` files | 39 / 39 |
| Upstream fixture inventory and byte comparison | 144 / 144 |
| Standalone LuaJIT core | 1 / 1 |

### Streaming behavior

Completed statements are reused between chunks. During rendering, unresolved array entries are omitted until their references resolve, and a component waits if a required prop is still pending. During an initial stream, queries and mutations wait for completion. The split runner compares the finalized program, root, store, tool arguments, and event payloads with batch. It exercises every byte boundary for the four official fixtures and three late-fence cases, with sampled splits for the published sign-up form. [OpenUI Lang §4.5](https://github.com/thesysdev/openui/blob/1d57534/spec/language.md#4-streaming)

The renderer coalesces paints on a 40 ms timer by default, updates the changed line range, and reuses extmarks by component identity and occurrence. Focus follows a control when its position changes, and a selected tab survives an earlier sibling arriving. The final frame paints immediately. Query defaults or last good data stay visible during refresh, and failed queries expose a keyboard retry control. Failed mutations show an error and can be resubmitted through the original control.

### Component coverage · 84 signatures

The bundled library includes 82 default components and two follow-up components. Charts use Unicode bars, sparklines, or coordinate rows, images use accessible text labels, and form fields use Neovim prompts or inline controls. [Bundled LibrarySpec](lua/openui/spec/library.json)

| Family | Components |
| --- | --- |
| Layout and panels (11) | `Stack`, `Card`, `Separator`, `Tabs`, `TabItem`, `Accordion`, `AccordionItem`, `Carousel`, `Steps`, `StepsItem`, `Modal` |
| Text and status (16) | `CardHeader`, `InlineHeader`, `TextContent`, `MarkDownRenderer`, `CodeBlock`, `Callout`, `TextCallout`, `Label`, `Text`, `BoldText`, `Tag`, `TagBlock`, `Icon`, `IconText`, `MetricIndicatorInline`, `MetricIndicatorWithStrikethrough` |
| Buttons and follow-ups (5) | `Button`, `IconButton`, `Buttons`, `FollowUpBlock`, `FollowUpItem` |
| Forms (18) | `Form`, `FormControl`, `Input`, `TextArea`, `Select`, `SelectItem`, `DatePicker`, `Slider`, `CheckBoxGroup`, `CheckBoxItem`, `SwitchGroup`, `SwitchItem`, `RadioGroup`, `RadioItem`, `Chips`, `ChipItem`, `OptionCards`, `OptionCard` |
| Tables and lists (6) | `Table`, `Col`, `EditableTable`, `ListBlock`, `ListItem`, `EntityList` |
| Charts and series (13) | `BarChart`, `HorizontalBarChart`, `SingleStackedBarChart`, `LineChart`, `AreaChart`, `PieChart`, `ScatterChart`, `RadarChart`, `RadialChart`, `Series`, `ScatterSeries`, `Point`, `Slice` |
| Images and cards (15) | `Image`, `ImageBlock`, `ImageGallery`, `ImageText`, `ImageTextLarge`, `SnippetCardBlock`, `SnippetCardItem`, `OverviewCardBlock`, `OverviewCardItem`, `ContextCardBlock`, `ContextCardItem`, `CompositeCardBlock`, `CompositeCardItem`, `VisualCardBlock`, `VisualCardItem` |

### Architecture

```text
File buffer / recorded deltas / curl SSE
                  │ OpenUI source or chunks
                  ▼
openui.lang     Parse → compile against LibrarySpec → evaluate
  Pure Lua      Runtime owns state, validation, actions, and tools
                  │ frames                 ▲ field edits and actions
                  ▼                        │
openui.render   Layout → scratch buffer rows, extmarks, and keymaps
```

`openui.chat` connects the sources to a session, and `openui.prompt` builds its system prompt from the same LibrarySpec used to compile the response. The language core also runs in standalone LuaJIT. [Language core](lua/openui/lang/), [renderer](lua/openui/render/)

## Development

```sh
nvim --headless -u NONE -l tests/run.lua
nvim --headless -u NONE -l examples/stream.lua
stylua --check lua plugin tests examples
luacheck lua plugin tests examples
```

CI runs the headless suite on Neovim 0.10.0, 0.11.5, and 0.12.0, with StyLua and Luacheck in a separate job. The runner also exercises the standalone core when `luajit` is available and checks fixture bytes when the sibling `openui` checkout is present. [CI workflow](.github/workflows/ci.yml)

## License and credits

OpenUI for Neovim is MIT-licensed. The bundled LibrarySpec and conformance fixtures come from Thesys's OpenUI project and carry its MIT notices. [Plugin license](LICENSE), [upstream OpenUI](https://github.com/thesysdev/openui), [LibrarySpec notice](lua/openui/spec/LICENSE), [fixtures notice](tests/fixtures/LICENSE)
