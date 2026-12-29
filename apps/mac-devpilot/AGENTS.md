# Mac DevPilot Agent Guide

Follow the repository-wide rules in the [root agent guide](../../AGENTS.md). For an active Trellis task,
read its available PRD, design, implementation plan, and curated JSONL context. Find the contracts for
the feature you are changing in the [native Trellis index](../../.trellis/spec/mac-devpilot/native/index.md).

## Swift and Xcode

- `Apps/MacDevPilot/` contains the SwiftUI/AppKit app and resources. Use the `MacDevPilot` scheme in
  `MacDevPilot.xcodeproj`. Target macOS 14+ and keep Swift 6, complete concurrency checking, and
  warnings-as-errors enabled.
- `Packages/DevPilotCore/` owns domain, configuration, and process orchestration. `Packages/DevPilotPetKit/`
  owns the desktop pet libraries. Keep SwiftPM tests inside their packages and verify that new Swift
  sources belong to the intended Xcode or SwiftPM target. Keep process execution, I/O, and signals
  outside SwiftUI views. See the [native build and execution contracts](../../.trellis/spec/mac-devpilot/native/contracts.md)
  and [Core domain contracts](../../.trellis/spec/mac-devpilot/native/domain.md).
- `Tools/DevPilotRunner/` builds the helper embedded as `Contents/Helpers/DevPilotRunner`. Preserve
  executable and argument boundaries, authenticated launch requests, and process ownership checks.
  See the [process contracts](../../.trellis/spec/mac-devpilot/native/processes.md) and
  [Runner authorization contracts](../../.trellis/spec/mac-devpilot/native/tmux-authorization.md).

## UI Design System & Swarm Workflow Constraints

- **Required reading before any SwiftUI edit**: Read
  [ui-design-system.md](../../.trellis/spec/mac-devpilot/native/ui-design-system.md) and
  `Apps/MacDevPilot/DevPilotAppearance.swift` before creating or modifying any Settings pane, card,
  row, badge, picker, toggle, or modal.
- **Shared primitives only**: Reuse `DevPilotAppearance.swift` primitives — `DevPilotTypography`,
  `DevPilotMetrics`, `DevPilotSettingsCardBox`, `DevPilotSettingsRow`, `DevPilotSettingsDivider`,
  `DevPilotStatusBadge`, and `DevPilotButtonStyle`. Do not duplicate `SettingsWindowController`'s
  `maxWidth: 996` / `42pt`/`24pt` outer gutters in child panes, do not create 0px cards, do not use
  ad-hoc `.font(.caption)` or `.font(.headline)` inside Settings cards, use switches (not
  checkboxes) for Settings boolean rows, and never expose internal Swift type/store identifiers in
  user-facing copy.
- **Swarm coordinator & worker workflow gates**:
  - Every UI worker brief MUST explicitly cite `.trellis/spec/mac-devpilot/native/ui-design-system.md`.
  - Every UI swarm MUST run a dedicated UI audit/verifier pass before posting `[done]` that checks:
    margins/card insets, `DevPilotTypography` usage, unique sidebar-matched icons & `DevPilotStatusBadge`
    glyph+label pairs, switch-vs-checkbox rules, copy hygiene, contrast/accessibility across all 4
    themes (`midnight`, `daylight`, `pine`, `dusk`), preserved `accessibilityIdentifier`s, and visual
    verification evidence.

## Verification

Run the narrowest relevant check first. These commands start from the repository root.

```sh
apps/mac-devpilot/scripts/doctor.sh
apps/mac-devpilot/scripts/verify.sh unit
swift test --package-path apps/mac-devpilot/Packages/DevPilotPetKit -Xswiftc -warnings-as-errors
apps/mac-devpilot/scripts/verify.sh scaffold
```

`doctor.sh` checks tool versions. `verify.sh unit` runs the Core suite. `verify.sh scaffold` runs Core
tests, builds Debug and Release for `arm64` and `x86_64`, and checks the host-architecture Debug bundle.
After building, `verify.sh bundle` and `verify.sh smoke` check that bundle and its Runner without
launching the App, which can start services from saved preferences. `build-app.sh --configuration Debug --local`
creates a local universal bundle under `build/` with ad-hoc signing by default. See the
[development README](README.md) for build setup and the
[release contracts](../../.trellis/spec/mac-devpilot/native/release.md) for delivery gates.

- Run native UI interactions in a separate fake-backed harness. For Settings, run
  `python3 apps/mac-devpilot/scripts/verify-settings-window.py` in a logged-in GUI session after
  building Debug Core with the Swift Build backend. The legacy `verify.sh native-ui` test reports
  `BLOCKED` before launching the App. The `all`, `contract`, `integration`, and `ui` suites also report
  `BLOCKED`. See the [verification guide](Tests/README.md).
- Use synthetic data, isolated preferences, named or fake pasteboards, temporary directories, a unique
  tmux socket, and dynamic loopback ports as applicable. Clean up only test-owned resources. Keep
  existing dsh/Colima services, tmux sessions, port 3080, and the installed App out of automation. Real
  service mutations require specific authorization. Follow the [security contract](docs/SECURITY.md),
  [lifecycle testing contract](../../.trellis/spec/mac-devpilot/native/lifecycle-settings.md), and
  [clipboard testing contract](../../.trellis/spec/mac-devpilot/native/clipboard.md).
- Record the actual command, UTC time, platform and tool versions, exit code, and evidence path.
  `verify.sh` records command and log files under `build/evidence/` for the checks it runs. Report
  builds, fixture or harness runs, and installed-app or physical interaction checks according to what
  each run exercised. Follow the [provenance and runtime contract](../../.trellis/spec/mac-devpilot/native/contracts.md#10-local-install-provenance-and-runtime-verification)
  for installed-app verification and use the [acceptance records](docs/ACCEPTANCE.md) for prior results.
