# OpenUI Lang conformance

The results below include additional checks run in a mounted Neovim view and comparisons with OpenUI revision `1d57534`. The links point to related tests in this repository. Run `make test` for the automated suite.

| Check | Behavior observed | Status | Related tests |
| --- | --- | --- | --- |
| C1 | The OpenUI 1.0 fixtures matched, including events, state and tool calls from mounted controls. | Pass | [Fixture suite](tests/conformance.lua#L330) and [mounted interactions](tests/render.lua#L208) |
| C2 | Signup blocked empty and invalid submissions, then sent a single event scoped to the signup form. | Pass | [Signup](tests/conformance.lua#L261) and [field validation](tests/render.lua#L252) |
| C6 | Rejected actions sent no events. The button with an omitted action sent its label once. | Pass | [Custom actions](tests/regressions.lua#L6) |
| C15 | Whole inputs, individual characters and every two-part split produced the same final programs and matched the reference trees and defaults. | Pass | [Streaming replays](tests/conformance.lua#L156) |
| C17 | Text and form fields appeared during streaming. Submit and Cancel became active at completion. | Pass | [Streaming view](tests/render.lua#L590) and [signup](tests/conformance.lua#L261) |
| C24 | Decoded chunks appeared in order. Completion recorded the joined source once. Interruption left the view unfinished and recorded no messages. | Pass | [Chat completion and interruption](tests/render.lua#L1676) |
| C26 | Scalar children appeared in order. Tags, images and sliders retained null entries and visible siblings before and after completion. Slider edits preserved the null position. | Pass | [Scalar children](tests/render.lua#L545) and [nullable lists](tests/render.lua#L556) |
| H1 | Button padding and modal widths reflect size. Bound callouts dismiss on activation or after three seconds. Unbound callouts remain visible across redraws. | Unverified | [Mounted controls and dismissal](tests/render.lua#L2116) |
| H2 | Extensions validate names and schemas, apply defaults and support bindings. Setup failures report the cause. Failed renders retain prior content and clear diagnostics on recovery. | Unverified | [Custom actions and updates](tests/render.lua#L1385) and [registration and root recovery](tests/render.lua#L1969) |
| H3 | The CI wrapper rejected errors on either output stream and a silent nonzero exit. A warning alone passed. | Pass | [CI probes](tests/ci.sh) and [workflow](.github/workflows/ci.yml) |
| H4 | A clean Neovim session renders Hello. The offline pickup demo streams a form, saves a note in memory, refreshes the saved value and reports the submitted field. | Unverified | [Example commands and pickup demo](tests/render.lua) |
