# OpenUI Neovim Phase 1

## Architecture

`openui.lang` is the host-independent Lua 5.1 core. The lexer and parser
reuse completed statements across chunks. `push()` produces a provisional
program, and `finish()` uses the same compilation path as batch `parse()`.
The compiler maps positional arguments in LibrarySpec order. The parser
tracks the entry, unresolved references, orphans, and query dependencies.
Editing reuses parser statement boundaries to merge patches.

The evaluator produces a tree of elements, bindings, and deferred actions.
`Runtime` evaluates that tree into frames, retains user-entered state across
loads, validates fields, dispatches actions, and runs queries and mutations
through host-supplied providers. Hosts subscribe to frames and use
`lang.interactions` for field edits and button callbacks. The headless fixture
runner drives the same interaction API. The runtime keeps the last good view
on a render failure and publishes diagnostic changes, including recovery.

The JSON module uses `vim.json` for ordinary JSON when available and has a
Lua decoder for standalone use. It always uses ordered decoding for
LibrarySpecs. The bundled OpenUI Jupyter export contains the 82 default
components plus `FollowUpBlock` and `FollowUpItem`.
[LibrarySpec](lua/openui/spec/library.json), [MIT notice](lua/openui/spec/LICENSE),
[fixture MIT notice](tests/fixtures/LICENSE).

## Verification

```sh
nvim --headless -u NONE -l tests/run.lua
nvim --headless -u NONE -l examples/stream.lua
```

The Makefile delegates to the same test command. The example replays a form
response in chunks, writes an input, and dispatches its button action.

| Suite | Passing |
| --- | ---: |
| OpenUI Lang 1.0 level 1 programs | 59 / 59 |
| OpenUI Lang 1.0 level 2 headless interactions | 12 / 12 |
| Streaming fixtures | 4 / 4 |
| Language regressions | 9 / 9 |

The streaming suite checked 410 chunkings, covering every byte split and
one-byte-at-a-time input. The test runner also launches `luajit tests/standalone.lua`
when `luajit` is on `PATH`. That check skipped in this sandbox. The smoke check
and all four suites also passed in Neovim's LuaJIT with the `vim` global and
Neovim's module loader removed before loading the core.

## Phase 2

- Implement the native renderer with buffers, floating windows, extmarks,
  highlights, and incremental updates from runtime frames.
- Wire keyboard controls, buttons, and form inputs through `lang.interactions`
  and surface validation and runtime diagnostics in the view.
- Implement OpenAI-compatible SSE streaming with `vim.system` and `curl`.
  Feed deltas to `StreamingParser:push()` and finalize each response at stream end.
- Connect the chat interface to the renderer and action events. Wire the
  `:OpenUI` and `:OpenUIChat` command stubs and provide an interactive example
  with installation instructions for lazy.nvim, packer, and vim-plug.
