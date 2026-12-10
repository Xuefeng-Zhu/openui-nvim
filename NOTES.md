# OpenUI Neovim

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
| Neovim renderer and streaming | 10 / 10 |

The streaming suite checked 410 chunkings, covering every byte split and
one-byte-at-a-time input. The test runner also launches `luajit tests/standalone.lua`
when `luajit` is on `PATH`. That check skipped in this sandbox. The smoke check
and all four suites also passed in Neovim's LuaJIT with the `vim` global and
Neovim's module loader removed before loading the core.

## Neovim renderer

`openui.render` subscribes to runtime frames and composes terminal rows from
styled spans. Layout, controls, tables, charts, and Markdown rendering live in
separate modules. All 84 bundled components have terminal renderers. Extmarks
style cell text and mark the keyboard focus range. Native form controls write
through the shared runtime and native buttons use the same dispatch path as
the headless interaction fixtures.

The presentation evaluator keeps unresolved references in their positions as
dim, pulsing ellipses, including when a referenced definition is still
streaming. The canonical runtime retains its original values and diagnostics.
A 40 ms libuv timer coalesces frame paints. The view updates the changed line
range, retains extmarks on unchanged rows, and restores cursor and scroll
position when the content changes.

`openui.llm` streams OpenAI-compatible Server-Sent Events through curl and
`vim.system`. The generated prompt uses the bundled LibrarySpec's signatures,
component groups, built-ins, and examples. Chat sends complete programs on
each turn and keeps previous messages and runtime state in one float. A host
can override the ToAssistant callback. File previews watch their source
buffers. Replays read each recorded delta from JSON and label the float Replay.

`examples/dashboard.openui`, `examples/contact.openui`, and
`examples/streaming.openui` demonstrate the native renderer. The replay in
`examples/observatory.stream.json` contains the 83 text deltas and relative
arrival times from a live Qwen/Qwen3-30B-A3B-Instruct-2507 completion through
Nebius Token Factory. Its concatenated program parsed without diagnostics.
Use `:help openui.txt` for setup and command details.
