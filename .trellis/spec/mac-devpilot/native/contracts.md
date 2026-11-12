# Native execution and build contracts

## 1. Scope / Trigger

Applies to Mac DevPilot App, Core, Runner and build/verification scripts. Repository commands never launch or stop the user's dsh/Colima implicitly.

## 2. Signatures

- `Process` receives executable URL and an argument array, never a concatenated shell command.
- `MacDevPilot` is the Xcode App scheme; minimum macOS 14, Swift language mode 6, complete concurrency diagnostics.
- Planned scripts are `verify.sh`, `doctor.sh`, `build-app.sh`. Unsupported or not-yet-implemented test suites must exit nonzero, not report PASS.
- Runner must reject launch requests until the authorization/ownership contract is implemented in DP-05; a version/help entry point is safe for scaffold verification.

## 3. Contracts

- No execution/IO/signals in SwiftUI Views. GUI starts without automatic service mutations.
- Runtime paths come from configuration, never a compiled user home path.
- Core/test sources must actually be referenced by SPM/Xcode targets; an unused test file is not coverage.
- App embeds Runner under `Contents/Helpers/`; build scripts preserve argv boundaries and compiler exit status.
- Test cleanup only affects the precise processes/sockets/files the test created.

## 4. Validation & Error Matrix

| Observation | Required handling |
| --- | --- |
| Colima list is one JSON object per line | Decode NDJSON as well as supported fixture formats; malformed output is Unknown |
| Colima status uses stderr | Preserve both streams; empty stdout is not Stopped |
| Existing dshweb / listener 3080 | External until proven by a DevPilot launch record + live identity |
| Host pnpm 12.15.0 vs dsh declaration 11.28.5 | Surface version/path discrepancy; do not modify dsh or install silently |
| Unknown helper arguments | Nonzero usage/error exit, no process spawn |
| Missing Xcode / test suite / signing material | Explicit diagnostic and nonzero/BLOCKED, not fake PASS |

## 5. Good / Base / Bad Cases

- Good: build locally, run a bundled helper `--version`, record real exit codes; services remain untouched.
- Base: command discovery and list/status are read-only; capture only required sanitized fields.
- Bad: reuse `deepseek-harness/tmp/start-dsh-web.sh`, which kills port occupants; assume a same-name session belongs to DevPilot.

## 6. Tests Required

- Scaffold: app/helper compilation and embedding, helper rejection of unsupported launch requests, App launch smoke with an exclusively owned process.
- Core behavior: state/evidence, argv injection, timeout/draining, ownership/identity, config persistence and UI tests are introduced in their DP tasks, not replaced by tests that merely assert constants.
- `verify.sh all` must identify omitted suites and fail until mandatory coverage exists.

## 7. Wrong vs Correct

Wrong: `tmux "cd ... && pnpm ... '$PWD/patch'"` or a helper that passes unknown argv to a shell.

Correct: compute an absolute patch path from validated workingDirectory and use structured requests; validate tmux's own command semantics using an isolated test socket. The DP-00 pure-string experiment showed PWD expands at the caller before the inner cd.

## 8. Menu bar identity

Use `Assets.xcassets/MenuBarIcon.imageset` as the18pt monochrome template (18px at1×,36px at2×). SwiftUI uses `Image("MenuBarIcon").renderingMode(.template)` and retains the DevPilot accessibility name/status-item identifier, without visible text. Approved design sources are in `docs/mac-devpilot/design/icon/`. Resource-only changes verify the compiled asset, native Bundle image size/template, universal package and settings-preserving install; do not rerun service lifecycle actions to verify an icon.
