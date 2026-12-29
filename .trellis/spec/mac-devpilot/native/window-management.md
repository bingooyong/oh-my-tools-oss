# Native Window Management

## 1. Scope / Trigger

Applies to:
- `DevPilotCore`: `WindowLayoutModels.swift`, `WindowLayoutGeometry.swift`, `WindowLayoutHistory.swift`, `WindowLayoutCommandParser.swift`, `WindowLayoutShortcut.swift`, `WindowLayoutPreferences.swift`, and `Tests/DevPilotCoreTests/WindowLayoutTests.swift`.
- `Apps/MacDevPilot`: `WindowLayoutAXEngine.swift`, `WindowLayoutCoordinator.swift`, `WindowLayoutPickerPanel.swift`, `WindowLayoutSettingsView.swift` (never named `Pet*.swift` and never placed in `DevPilotPetKit` to preserve the 0-TCC pet scan).
- Minimal host wiring in `GlobalHotKeyRegistry.swift`, `ClipboardSettingsView.swift`, `SmartBreakViews.swift`, `SettingsWindowController.swift`, `ServiceMenuView.swift`, `QuickCommandPanel.swift`, `AlfredCommandCoordinator.swift`, and `MacDevPilotApp.swift`.
- Isolated harness & verification script: `Tests/NativeWindowLayoutHarness/NativeWindowLayoutHarness.swift` and `scripts/verify-window-layout.py`.

## 2. Signatures & Entry Points

- **Pure Core (`DevPilotCore`)**:
  - `WindowLayoutAction`, `WindowLayoutRect`, `WindowLayoutDisplay` (`reservingStageManagerStrip` applies at most once at display-build time), `WindowLayoutTargetSpec` (`.action` / `.custom`), `WindowLayoutCycleMode` (`.off` / `.thirds` / `.quarters`), `WindowLayoutSettings` (`enabled = false` default, `cycleMode` synchronized bidirectionally with `sideRepeatCyclesThirds`, `screenGap`/`windowGap` in `0...32`, max `128` ignored bundle IDs).
  - `WindowLayoutGeometry`: AppKit↔AX flip via `menuBarScreenTopY`, mirror deduplication and deterministic sorting, `floor/ceil(windowGap/2)` internal-edge rounding (including edge `.custom` axes `.left/.right/.top/.bottom`; `.center` and `fraction >= 1.0` exempt), usable-space `< 80pt` rejection, `center 10%` clamp to `80×80`, cross-display size preservation + clamping, `accepts(actual:target:spec:restoreReference:)`, `WindowLayoutCycleState` (separating `attemptedStepIndex` from `settledRect` so refused `1/4` steps still advance to `3/4`), and `effectiveTargetSpec(...)` (leaving existing `effectiveAction(...)` intact).
  - `WindowLayoutProcessIncarnation.init?(pid:launchTimeMicros:)` rejects `pid <= 0 || launchTimeMicros == 0`; `WindowLayoutWindowKey.make(process:windowID:)` returns `nil` for missing incarnation or `windowID == 0` (never a `0` sentinel).
  - `WindowLayoutHistory`: per-window bounded stack (`perWindowLimit = 20`), `>= 1pt` delta filter, `peek`/`commitPop`, `prune(keeping:)`.
  - `WindowLayoutCommandParser`: inline `/win` prefix matching, fractions/percentages, ZH/EN fuzzy search.
  - `WindowLayoutShortcut`: supports arrows (`123...126`), `Return` (`36`), `Space` (`49`), `Delete` (`51: "⌫"`), `F1–F12` without modifying `SmartBreakShortcut.supportedKeyNames`. Exposes both 17-key `defaultBindings` + `defaultPicker` and 7-key `minimalCyclePicker` (`⌃⌥Space`) + `minimalCycleBindings` (`⌃⌥←/→/↑/↓`, `⌃⌥Return`, `⌃⌥⌫`).
  - `WindowLayoutPreferencesStore` (`@MainActor`): `devpilot.windowManagement.preferences.v1` (schema v1, 64 KiB cap) and `devpilot.windowManagement.recoveryBackup` (binary plist, 1 MiB cap). Pure-Swift RFC 8259 UTF-8 pre-validator (zero `JSONSerialization` calls) keeps the 10 required settings keys plus optional `cycleMode` (**forward-upgrade compatible**; downgrading files containing `cycleMode` or keycode `51` to older binaries is intentionally unsupported), and rejects duplicate keys per scope including `\uXXXX` escape-equivalent keys, unknown/missing keys, explicit `null`, non-integer `schemaVersion`/`keyCode`, non-finite/out-of-range numbers, and UTF-8 BOM. `baseline`/`revision` guards detect external edits and fire `onStateDidChange` for atomic coordinator reconciliation.
- **Shared HotKey Registry (`GlobalHotKeyRegistry.swift`)**:
  - `Owner.windowPicker` and `Owner.windowLayout(WindowLayoutAction)` via `WindowLayoutHotKeyControlling` / `makeWindowLayoutAdapter()`.
  - Logical `reservedShortcuts` separated from active Carbon `registrations`; atomic **register-new-then-unregister-old** replacement with rollback error reporting.
  - `replaceWindowLayoutGroup(picker:bindings:suspended:persist:)` group-replacement transaction used by `applyMinimalCyclePreset()` and `applyFullMagnetPreset()`: indexes existing group registrations by chord (`oldByChord`) so intra-group swaps (e.g. `leftHalf ↔ rightHalf`) reuse tokens with zero register/unregister churn, registers only genuinely new chords, stages ownership transfers until `persist()` returns `true` (rolling back on conflict or save failure), and releases unused old tokens only after commit. Recording-lease suspension stays distinct from ignored-app pause so `reservedShortcuts` and suspended callbacks stay intact.
  - Shared `HotKeyRecordingLeaseCoordinator` (`beginRecordingLease` / `endRecordingLease`, idempotent tokens) across Clipboard (`ClipboardHotKeyButton` also removes lease on `NSWindow.didResignKeyNotification`), Smart Break, Quick Command, File Search, and Window Layout recorders.
  - Dynamic `isRegistered` lookup on `GlobalSmartBreakHotKeyAdapter` / `GlobalCommandHotKeyAdapter` with per-owner `restorationErrors` and post-lease UI refresh (`refreshHotKeyRegistrationState()` / `hasSmartBreakRestorationError`).
- **Four User Entries**:
  1. Global action hotkeys (`WindowLayoutShortcut.defaultBindings`, 17 defaults).
  2. Loop-style press-to-toggle picker (`⌃⌥Space` default): `.nonactivatingPanel` + `ignoresMouseEvents = true` live preview overlay honoring `accessibilityDisplayShouldReduceMotion`.
  3. Inline `/win` command in `AlfredCommandCoordinator` routed via `QuickCommandPanelController.onBeforePresentAsync` + `canCaptureBeforePresent` gate.
  4. Optional `windowLayoutQuickBar` in `ServiceMenuView` and `SettingsPane.windowLayout` builder in `SettingsWindowController` (both default to `nil`).
- **Verification CLI**: `python3 apps/mac-devpilot/scripts/verify-window-layout.py` (Fake AX + Fake HotKey + Fake SystemApps + isolated temp `UserDefaults`).

## 3. Core Invariants & Security Contracts

1. **Default-off zero side effects**: When `enabled == false` or `requiresRecovery == true`, perform 0 `AXIsProcessTrusted`, 0 `AXUIElement*`, 0 hotkey registrations, 0 `NSWorkspace` observers, and 0 timers. Entering `requiresRecovery` via `reload()` preserves raw bytes untouched and atomically revokes hotkeys, observers, history, and EUI leases.
2. **Executor isolation & deadlines (`WindowLayoutAXExecutor`)**: All `AXUIElement` values stay exclusively inside the serial queue behind `[UUID: HandleRecord]`; only `Sendable` `WindowLayoutTargetHandle` crosses `MainActor ↔ executor`. Capture, retain, and release are async (`queue.async` FIFO, never blocking MainActor). Whole-operation budget is `1.2s`; per-element timeout is `0.35s` clamped to remaining budget (never `0`, never mutating system-wide timeout), checked with cancel/topology predicates before every AX message (including both halves of `readAppKitFrame`, `readRoleSnapshot`, EUI `acquire`, `applyPositionSizePosition`, settle readback, and rollback). EUI release uses a bounded `releaseDeadline`.
3. **Target validation & public APIs only**: Zero private `_AXUIElementGetWindow`, zero `CGEvent.tapCreate`, zero `addGlobalMonitorForEvents`, zero `NSAppleScript`, zero `CGWindowListCreateImage`, zero `URLSession`. Fail-closed whitelist requires `kAXWindowRole`, `kAXStandardWindowSubrole`, exact `kCGNormalWindowLevel` (`0`) with `hasNonZeroLayerMatch == false`, non-modal, non-minimized, non-fullscreen, size `>= 80×80` (allowing `center 10%` clamped windows to restore), settable position and size, non-self, non-system-excluded, and non-ignored bundle ID. CG window matching uses `<= 2pt` tolerance and requires exactly 1 normal match (else `windowID = nil`). Incarnation uses `proc_pidinfo(PROC_PIDTBSDINFO)` → `launchDate` → `nil`.
4. **Instance-scoped EUI lease (`WindowLayoutEUILeaseStore`)**: Keyed by `WindowLayoutProcessIncarnation` with per-operation `UUID` owner tokens. Only flips when initial state is `.enabled`; records `originalFlippedFromTrue = true` on `.disabled` readback OR non-definitive write + `.error` readback so cancels/timeouts during readback still restore EUI. Definitive pre-delivery failures (`.invalidUIElement`, `.attributeUnsupported`, `.illegalArgument`, `.noValue`) do not flip/restore. Cancelling one owner never restores while another holds a token; double-release is a no-op; never writes `true` onto a reused PID.
5. **Handle ownership & target immutability**:
   - `executeCapturedTarget(..., ownsHandle:)` transfers initial `refCount = 1` for hotkey/menu-live/picker-commit (`ownsHandle: true`) and retains a borrowed ref for `/win` and menu snapshots (`ownsHandle: false`), strictly releasing on every exit.
   - `/win` captures before `orderFront`, never re-queries `kAXFocusedWindowAttribute`, guards async `presentPanel` against foreground PID switches, and unconditionally bumps `pendingPresentGeneration` in `closeForPanelSwitch()` even when `window == nil`.
   - Menu Bar resolves the live focused window for eligible external frontmost apps (handling W1→W2 switches), falls back to `lastExternalSnapshot` only when `frontmostApp()?.isSelf == true`, and drops stale deactivation snapshots when frontmost is no longer DevPilot.
   - Ignored apps suspend both action hotkeys and `windowPicker` and reject `/win` and Menu Bar.
6. **Undo integrity & off-Space liveness**:
   - Superseded operations unconditionally reconcile physical outcomes (`.applied`, unreverted `.partiallyApplied`, `.restore` `commitPop`) into history; only UI/status/focus updates gate on `activeOperationID == operationID`.
   - Once any mutating AX write occurred (`didWriteAnything`), post-write cancel, topology change, readback failure (`!didReadPostWriteFrame`), or deadline timeout returns `.partiallyApplied(..., reverted: false)` to preserve undo.
   - `.restore` peeks `expectedRestoreTop` and commits pop only if `history.peek(for: key) == expectedRestoreTop`, preventing overlapping same-window restores from double-popping.
   - `knownHistoryKeys` tracks all live history windows (including non-cycled `.custom` layouts) independently of `cycleByWindow`; `liveWindowKeys` uses `[.optionAll, .excludeDesktopElements]` so minimized and other-Space windows keep their undo stacks.
7. **Deferred Phase 2 & Known Carry-Over**: Edge-drag `CGEventTap` snapping and hold-and-release radial gestures are deferred to Phase 2. Pre-existing `ClipboardController.swift:282–288` ordering (saving prefs after `hotKey.replace`) is tracked separately as follow-up `C11`.

## 4. Verification Baseline (Xcode 27.3, `Build version 27C47`, Swift 6.4.4, macOS 27.3.1)

- `python3 apps/mac-devpilot/scripts/verify-window-layout.py`: **19/19 PASS** (`-swift-version 6 -strict-concurrency=complete -warnings-as-errors`, `settingsViewRender: PASS`). Visually verified `settings-light.png`, `settings-dark.png` (high-contrast tinted shortcut pills & crisp slider thumb/track), `menubar-light.png`, and `menubar-dark.png` under `apps/mac-devpilot/build/evidence/window-layout/`.
- `apps/mac-devpilot/scripts/verify.sh unit` (`DevPilotCore`): **780/782 PASS in 68/70 suites** (incl. **`WindowLayout` 17/17** in 0.051s, `WorkflowDocumentTests`, and `WorkflowScriptTests`). The only 2 failures are pre-existing environment-only `try IntegrationTools.find()` checks in `DshLifecycleIntegrationTests.swift:88` and `PortsServiceStopIntegrationTests.swift:189`.
- `swift test --package-path apps/mac-devpilot/Packages/DevPilotPetKit -Xswiftc -warnings-as-errors`: **18/18 PASS** in 2 suites (0.374s).
- `python3 apps/mac-devpilot/scripts/verify-pet-companion.py`: **PASS** (0-TCC static scan clean).
- `python3 apps/mac-devpilot/scripts/verify-settings-window.py`: **PASS**.
- `python3 apps/mac-devpilot/scripts/verify-smart-break.py`: **PASS** (all termination cleanup flags `true`).
- `python3 apps/mac-devpilot/scripts/verify-alfred-assistant.py`: **PASS**.
- Phase C Pattern 05 cross-family code audit: **APPROVED (0 open High/Med)** — `docs/mac-devpilot/desktop-assistant-audit/window-management-code-review-01.md` and `window-management-code-review-02.md`.
- `apps/mac-devpilot/scripts/verify.sh build` (Xcode 27.3, `Build version 27C47`, `checkFirstLaunchStatus` exit `0`): **4/4 PASS**:
  - `build-Debug-arm64`: **PASS** (exit `0`, 64.2s)
  - `build-Debug-x86_64`: **PASS** (exit `0`, 49.0s)
  - `build-Release-arm64`: **PASS** (exit `0`, 132.0s)
  - `build-Release-x86_64`: **PASS** (exit `0`, 132.6s)
- `apps/mac-devpilot/scripts/verify.sh bundle`: **PASS** (exit `0`, 2.0s, `build/evidence/bundle.json`).
- `apps/mac-devpilot/scripts/verify.sh smoke`: **PASS** (exit `0`, 0.08s, `build/evidence/smoke.json`).
- Remaining manual acceptance item: live physical AX / multi-monitor hotkey acceptance (and optional `IntegrationTools` for the 2 pre-existing `DevPilotCore` integration tests).
