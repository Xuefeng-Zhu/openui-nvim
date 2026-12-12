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
stylua --check lua plugin tests examples
luacheck lua plugin tests examples
```

CI runs the same test command on Neovim 0.10.0, stable, and nightly, with
StyLua and Luacheck in a separate job. The Lua streaming example replays a
form response, writes an input, and dispatches its button action.

| Suite | Passing |
| --- | ---: |
| OpenUI Lang 1.0 level 1 programs | 59 / 59 |
| OpenUI Lang 1.0 level 2 headless interactions | 12 / 12 |
| Streaming split replays | 7 / 7 |
| Language regressions | 22 / 22 |
| Neovim renderer and streaming | 38 / 38 |
| Upstream fixture file inventory and bytes | 144 / 144 |
| Standalone LuaJIT core | 1 / 1 |

The a63 checks ran on Neovim 0.13.0. The split runner replayed 671 chunkings
into persistent runtimes and compared the final program, root, store, query
arguments, and events with batch. It covers every byte split of the four
official fixtures and two late-fence programs, plus sampled splits and a
line-by-line replay of the published sign-up form. Fixture integrity runs
when the sibling OpenUI checkout is available.

## a63 findings shared with upstream

These findings were skipped under the renderer-specific scope.

- **#1.** Patch merge starts reachability at the root and state declarations,
  so an independent query can be pruned. [Lang Core merge](https://github.com/thesysdev/openui/blob/1d57534/packages/lang-core/src/parser/merge.ts#L45)
- **#3.** React Button also gates form validation on primary styling.
  [React Button](https://github.com/thesysdev/openui/blob/1d57534/packages/react-ui/src/genui-lib/Button/index.tsx#L42)
- **#5.** Polling and existing tool actions can run during a pending edit.
  [React runtime hook](https://github.com/thesysdev/openui/blob/1d57534/packages/react-lang/src/hooks/useOpenUIState.ts#L216),
  [Lang Core query manager](https://github.com/thesysdev/openui/blob/1d57534/packages/lang-core/src/runtime/queryManager.ts#L433)
- **#6.** React's `@Set` and `@Reset` write the store while existing field
  errors remain in the form's validation state.
  [React action handlers](https://github.com/thesysdev/openui/blob/1d57534/packages/react-lang/src/hooks/useOpenUIState.ts#L399),
  [React form validation](https://github.com/thesysdev/openui/blob/1d57534/packages/react-lang/src/hooks/useFormValidation.ts#L25)

## Neovim renderer

`openui.render` subscribes to runtime frames and composes terminal rows from
styled spans. Layout, controls, tables, charts, and Markdown rendering live in
separate modules. All 84 bundled components have terminal renderers. Extmarks
style cell text and mark the keyboard focus range. Native form controls write
through the shared runtime and native buttons use the same dispatch path as
the headless interaction fixtures.

Streaming uses the canonical runtime tree. Unresolved array references are
omitted until they resolve, and an empty stream shows a waiting message. A
40 ms libuv timer coalesces frame paints. The view updates the changed line
range and reuses node extmark IDs by component identity and occurrence.
Keyboard focus follows the same control when it moves, and stored field
values survive edits and patches.

The float displays query and mutation lifecycle text, keyboard query retry controls,
inline validation errors, and a diagnostic count. File previews publish parser
diagnostics on the source buffer through the `openui.source` namespace.
`:OpenUIDescribe` opens a plain-text view with labelled controls and the
rendered content. Highlights follow the editor's colour scheme and accept
setup overrides for light and dark backgrounds.

`openui.llm` streams OpenAI-compatible Server-Sent Events through curl and
`vim.system`. Chat sends complete programs on each turn and keeps previous
messages and runtime state in one float. The system prompt comes from the
session's LibrarySpec, with component schemas and custom actions registered
alongside their renderers and handlers. `:OpenUIPrompt` shows that prompt.
`:OpenUIPatch` merges a completed patch into the current float, preserving
field state and unchanged query results. File previews watch their buffers.
Replays read recorded deltas from JSON and label the float Replay.

`examples/dashboard.openui`, `examples/contact.openui`, and
`examples/streaming.openui` demonstrate the native renderer. The replay in
`examples/observatory.stream.json` contains the 83 text deltas and relative
arrival times from a live Qwen/Qwen3-30B-A3B-Instruct-2507 completion through
Nebius Token Factory. Its concatenated program parsed without diagnostics.
Use `:help openui.txt` for setup and command details.

[Renderer gap review](GAP_REVIEW.md) records the comparison with the official packages.
