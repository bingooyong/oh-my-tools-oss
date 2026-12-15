# Smart Break native module

## 1. Scope / Trigger

Applies to Core SmartBreak settings/shortcut/store/scheduler/pause policy, App detectors/Carbon hotkey controller/break controller/windows and settings/menu integration. Lives in the existing DevPilot process. Never create another runtime, Helper, launchd job or service startup dependency for breaks or the foreground screensaver.

## 2. Signatures

- `SmartBreakShortcut.validate() throws` and `SmartBreakSettings.validate() throws` enforce modifier, keyCode, range, and application-rule invariants before persistence or runtime use.
- `BreakScheduler.tick(now: TimeInterval, wallDate: Date, signals: SmartPauseSnapshot)` uses monotonic time; wall date only expires pauses/records history.
- `BreakScheduler.startManualScreensaver(now: TimeInterval, wallDate: Date)` and `BreakScheduler.exitManualScreensaver(now: TimeInterval, wallDate: Date)` manage `SmartBreakSessionKind.manualScreensaver` (`SmartBreakSnapshot.sessionKind` and `elapsedBreakSeconds`) independently of `settings.enabled`.
- `SmartPauseEngine.reasons(settings:signals:now:)` returns distinct typed reasons; mirrored displays are unconditional suppression for scheduled breaks.
- `SmartBreakController.start()/shutdown()/setEnabled(_:)/refresh()`, `toggleManualScreensaver()/startManualScreensaver()/exitManualScreensaver()`, and `setShortcutRecording(_:)` own one tick Task, all monitor subscriptions, and the Carbon hotkey lifecycle on MainActor.
- `CarbonSmartBreakHotKeyController` wraps `Carbon.HIToolbox` (`InstallEventHandler`, `RegisterEventHotKey`, `UnregisterEventHotKey`) and exposes synchronous registration/suspension/teardown without `CGEventTap` or TCC permissions.
- `SmartBreakPresenting.render(snapshot:settings:actions:) -> Bool` returns false when fresh display conditions prevent presentation; controller suppresses scheduled breaks (or dismisses cleanly) rather than claiming a shown break.
- `SmartBreakPreferencesStore.save(_ updated: SmartBreakSettings) throws` validates then checks the stored baseline before writing. `savePause(_ pause: SmartBreakPause?)` and `appendHistory(_ entries: [SmartBreakHistoryEntry], now: Date)` publish recovery state on failure rather than throwing to the caller.
- `SmartBreakPreferencesStore.resetPreservingBackup() throws` requires explicit reset confirmation in the UI and a verified backup before overwriting originals.
- Verification CLI: `python3 apps/mac-devpilot/scripts/verify-smart-break.py [--output-dir PATH] [--interactive | --full-durations]`. The two modes are mutually exclusive; Core's Debug static library must already exist from `swift test`.

## 3. Contracts

- Missing config disables scheduled reminders (`enabled = false`); invalid/future config is preserved untouched, inactive (including unregistering the global shortcut) until explicit recovery with original backup. Existing service/Ports preferences remain unchanged. Work `15–240` min (default `60`, presets `30/45/60/90`), break `1–10` min (v2 default `3`, presets `3/5/10`), warning `0–60` s (default `10`), grace `120–600` s (default `120`). Local history `<= 200` entries / `30` days (`durationSeconds: 0...600`), no app/device/title/media/keystroke data.
- v2 settings defaults: `breakDurationMinutes = 3`, `forceBreakMode = true`, `allowEarlyFinish = false`, `shortcutEnabled = true`, `shortcut = .defaultToggle` (`keyCode: 35, command: true, shift: true`, `displayTitle == "⇧⌘P"`), `screensaverCoversAllDisplays = true`, `v2DefaultsApplied = true`, `overlayTheme = .breathingHalo`, `ambientAnimationEnabled = true`.
- Ambient visual themes (`SmartBreakOverlayTheme`: `.breathingHalo` 呼吸光环 / `.auroraDrift` 极光流光 / `.quietStarfield` 静谧星空 / `.zenRipples` 禅意水波):
  - Pure SwiftUI `Canvas` procedural rendering (`SmartBreakAmbientCanvas` in `BreakOverlayCoordinator.swift`) with zero external media assets, zero `.blur()` passes, static LCG star/firefly tables (zero per-frame heap allocations), `.allowsHitTesting(false)`, and `.accessibilityHidden(true)`.
  - Driven by a single `TimelineView(.animation(minimumInterval: 1.0 / 24.0, paused: !shouldAnimate))` on `BreakOverlayView`, where `shouldAnimate = state.isVisible && state.settings.ambientAnimationEnabled && !reduceMotion`. All screens in a multi-display overlay share one `BreakOverlayState.sessionAnchorDate` and `isVisible` flag; `BreakOverlayCoordinator.dismiss()` sets `state?.isVisible = false` synchronously before clearing `window.contentView = nil` and calling `window.close()`.
  - When `ambientAnimationEnabled == false` or macOS Reduce Motion is enabled, `BreakOverlayView` renders the static eye-care `theme.previewTime` frame and suppresses the animated breathing cue pill (`devpilot.smartBreak.overlay.breathCue`).
  - Settings 2×2 theme thumbnails (`SmartBreakSettingsView.presentation`) render strictly static `SmartBreakAmbientCanvas(..., reducedMotion: true)` previews with **zero `TimelineView` and zero timers** because the Settings window is retained when hidden.
  - All 6 overlay accessibility identifiers (`devpilot.smartBreak.overlay`, `.wallClock`, `.elapsed`, `.countdown`, `.escapePrompt`, `.footer`) and buttonless overlay/warning contracts remain intact.
  - `SmartBreakRestScreen` uses the formatted wall-clock or countdown value to draw the V2.1
    outlines with one uniform scale. Preserve the spoken value and identifiers on the two digit
    views. Compare R01–R03 at 1440 × 810 pt and cover H:mm:ss plus a narrow portrait frame before
    changing digit advance, baseline or the overlay scale. The surface only formats existing
    snapshot values and owns no additional timer.
- `SmartBreakShortcut` validation: requires a primary modifier (`command || control || option`), `keyCode` within the 60-entry `SmartBreakShortcut.supportedKeyNames` table (`A`–`Z`, `0`–`9`, standard punctuation, `Space` `49`, `F1`–`F12`; excludes `Esc` `53`, `Return` `36`, `Tab` `48`), and rejects single-Command reserved keyCodes (`command && !shift && !option && !control` with `[12, 13, 4, 46, 43, 48, 49]` corresponding to `⌘Q`, `⌘W`, `⌘H`, `⌘M`, `⌘,`, `⌘Tab`, `⌘Space`). Combining any reserved keyCode with `Shift`, `Option`, or `Control` is valid.
- Disabled/Terminated take priority for scheduled breaks; `shutdown()` is absorbing for all transitions including `startManualScreensaver` and `exitManualScreensaver`. Manual pause persists, live work/break/screensaver sessions do not. New process starts a full work cycle. Suppression freezes remaining scheduled work and returns with `resumeGraceSeconds` (`>= 120` s); long idle resets work. Active scheduled rest ignores idle alone so a 3-minute rest can complete normally. Large tick gaps (`< 0` or `> 15` s) never catch up.
- `SmartBreakSessionKind` distinguishes `.scheduled` vs `.manualScreensaver`:
  - `startManualScreensaver(now:wallDate:)` works even when `settings.enabled == false` (ignored only when `.terminated` or timestamps are non-finite; idempotent when already `.manualScreensaver`; interrupts any active `.scheduled` session as `.interrupted`). It freezes `remainingWorkSeconds` and `elapsedWorkSeconds`, sets `phase = .breakActive`, `sessionKind = .manualScreensaver`, `statusText == "前台屏保中"`, and starts the 1-second tick loop without requiring `SystemSmartBreakMonitor` observers when `settings.enabled == false`.
  - Active `.manualScreensaver` increments `elapsedBreakSeconds` monotonically (ignoring `< 0` or `> 15` s gaps), never auto-completes on `breakDurationMinutes`, ignores all `SmartPauseEngine` suppression reasons (`camera`, `displayMirroring`, `externalDisplay`, `fullScreen`, `meetingApplication`, `idle`, `systemSleeping`, etc.), ignores `finishEarly(emergency: false/true)`, `snooze`, and `requestBreak`, and stays active across `configure`, `pause`, and `resume`.
  - `exitManualScreensaver(now:wallDate:)` folds any bounded sub-tick delta (`0...15` s) into `activeElapsed`: if `activeElapsed >= Double(settings.breakDurationMinutes * 60)`, records `.completed` (duration clamped to `0...600` s), resets full work cycle, and sets `graceRemainingSeconds = 0`; otherwise records no history and restores frozen `remainingWorkSeconds` and `elapsedWorkSeconds` (adding `min(60, resumeGraceSeconds)` grace if `settings.enabled && remainingWorkSeconds <= Double(settings.warningSeconds)`). Restores `.disabled`, unexpired `.paused`, or `.monitoring`.
- `CarbonSmartBreakHotKeyController` uses `Carbon.HIToolbox` `RegisterEventHotKey` only: zero `CGEventTap`, zero global `NSEvent` monitors, and zero Accessibility or Input Monitoring TCC requests. Hotkey registration stays active even when `settings.enabled == false` as long as `settings.shortcutEnabled && !store.requiresRecovery && !terminated`, is temporarily suspended while Settings shortcut recording is active, and is unregistered synchronously when `shortcutEnabled` becomes false, storage enters recovery, or `shutdown()` runs.
- Read selected sensors immediately before a scheduled tick can cross Warning/BreakActive, considering cached-sample age. `warningSeconds = 0` does not remove this guard. Timer lateness must not permit a stale camera sample to authorize presentation.
- Camera discovery/status only; no capture/session/requestAccess. NSWorkspace foreground rules by default, running-app matching only explicit rule. Standard fullscreen uses documented `currentSystemPresentationOptions`; no AX request or undocumented `AXFullScreen` key.
- Mirror detector reads `CGGetOnlineDisplayList`, not only active/drawable displays. A saturated/racing buffer is unknown; use bounded headroom and reject invalid/offline IDs. Query mirror-set membership, including non-drawable followers. External connection is a separate optional reason.
- Display targeting: warning toast uses awake `CGMainDisplayID`; `.scheduled` break uses `settings.displayStrategy` (`.primary` vs `.all`); `.manualScreensaver` uses `settings.screensaverCoversAllDisplays` (default `true`, showing on all awake unmirrored drawable screens, or primary when `false`). Only awake drawable targets are shown; sleeping external alone must not block awake primary. Mirror guard always examines all online screens and is checked again before rendering.
- Real signal failures are visible unknown/degraded states and prevent automatic scheduled fullscreen. Global sharing, DND and exact lock/screensaver are unsupported; manual meeting mode/rules are the fallback. Do not scrape system logs, private keys/notifications or window titles.
- Windows are ordinary floating borderless panels, not native fullscreen Spaces or screen-saver/security-level lockdown. No event taps, input locks, display capture or presentation options disabling switching.
  - `BreakOverlayView` is buttonless and ignores background clicks (`allowEarlyFinish`/`forceBreakMode` toggles and `snooze`/skip buttons are removed from UI).
  - `BreakWarningView` is a buttonless, non-activating panel (`.nonactivatingPanel`) with `ignoresMouseEvents = true` (click-through, never stealing activation or clicks).
  - Keyboard exit policy in `SmartBreakWindow`: `⌘Q` always terminates DevPilot cleanly. During `.scheduled` breaks, emergency exit requires **double-`Esc` within `1.5` seconds** (`keyCode == 53`); a single `Esc` or spaced `Esc` presses do not dismiss. During `.manualScreensaver`, `Esc` is ignored whenever `settings.shortcutEnabled == true` — exit is manual-only via the global shortcut, Menu Bar, or `⌘Q` (falling back to 1.5s double-`Esc` only if `settings.shortcutEnabled == false`).
- MainActor serializes transitions/rendering; suppress reentrant rendering; callbacks carry generation guards. Disable, storage fail-closed, or terminate synchronously close windows, cancel tick, unregister monitor observations, and unregister Carbon hotkeys. No cleanup requiring another Task turn.
- Menu bar remains icon-only, with a small pause badge; settings reuses retained presenter. View bodies do no system IO. Controller lifetime is independent of popover visibility.

### Persistence format and recovery

All keys are in the existing App preference domain. No new environment keys or service YAML/trust migration are introduced. `UserDefaults` holds `Data`, not plain JSON strings; configuration/history/pause use JSON envelopes with required `schemaVersion: 1`.

| Key | Payload / limits |
| --- | --- |
| `devpilot.smartBreak.preferences` | `{schemaVersion, settings: SmartBreakSettings}`; read limit 65,536 bytes. Missing settings fields decode to v2 defaults and are then validated. |
| `devpilot.smartBreak.history` | `{schemaVersion, entries: [SmartBreakHistoryEntry]}`; read limit 131,072 bytes; at most 200 unique IDs. Each entry has `id: UUID`, `endedAt: Date`, finite `durationSeconds: 0...600`, and typed `outcome`. Retain only the last 30 days, excluding future dates. |
| `devpilot.smartBreak.pause` | `{schemaVersion, pause?: {until?: Date, meetingMode: Bool}}`; read limit 1,024 bytes. Absent/null pause means no pause; a pause with absent/null `until` lasts until manual resume. |
| `devpilot.smartBreak.recoveryBackup` | **Binary property list**, not a JSON envelope. Captures complete original property-list values; an existing backup is retained under `previousBackup`. Limit 1,048,576 bytes. |

JSON dates use Foundation's default numeric seconds since 2001-01-01 UTC. Do not silently switch their representation. Minimal valid settings payload (stored as `Data`):

```json
{"schemaVersion":1,"settings":{"enabled":false}}
```

Backward-compatible `schemaVersion: 1` upgrade on decode (`SmartBreakSettings.init(from:)`):
- When `v2DefaultsApplied` is absent or `false`:
  - `breakDurationMinutes == 1` (or omitted) upgrades to `3`; custom non-`1` durations (e.g. `5`) remain preserved.
  - `forceBreakMode = true` and `allowEarlyFinish = false` are applied over legacy flags.
  - Missing v2 fields take defaults (`shortcutEnabled = true`, `shortcut = .defaultToggle`, `screensaverCoversAllDisplays = true`).
  - `v2DefaultsApplied` is set to `true` in memory without mutating `UserDefaults` during store initialization.
- When `v2DefaultsApplied == true`: all stored fields (including explicit `breakDurationMinutes == 1` or `allowEarlyFinish == true`) are preserved verbatim, then validated.
- For `overlayTheme` and `ambientAnimationEnabled` (added within `schemaVersion: 1`): decoder uses `if c.contains(.overlayTheme) { ... = try c.decode(...) }` (and identically for `ambientAnimationEnabled`) so missing keys in older payloads safely default to `.breathingHalo` / `true` without touching `UserDefaults` on init, while unknown enum strings, explicit JSON `null`, or wrong JSON types throw `DecodingError` and enter fail-closed recovery preserving exact original bytes.

Additional validation: idle threshold `60–3,600` seconds; at most 128 application rules with distinct, case-sensitive bundle identifiers. IDs contain `3–255` UTF-8 bytes from ASCII letters, digits, hyphen and dot, have a dot, and forbid leading/trailing/repeated dots. Names contain `1–128` UTF-8 bytes and no control characters. Rule scopes are `frontmost` / `running`; display strategies are `primary` / `all`. `shortcut` must pass `SmartBreakShortcut.validate()`.

On conflict, preserve external values and enter recovery; do not overwrite them using a stale form. On recovery, keep known-valid history, clear manual pause, disable scheduling, and unregister the global Carbon hotkey. The store retains original property-list types as well as bytes so even an unexpected String value is recoverable.

### Design decision: sample before a possible presentation transition

The tick Task runs every second; ordinary system samples are spaced five seconds apart, with notifications and imminent presentation forcing refresh. Timer delivery may be late. The current guard includes sample age so a delayed tick cannot cross a zero-warning deadline using an old camera observation:

```swift
let sampleAge = max(0, now - (lastSampleAt ?? now))
let nearPresentation =
  snapshot.phase == .warning
  || (snapshot.phase == .monitoring
    && snapshot.remainingWorkSeconds <= TimeInterval(settings.warningSeconds)
      + max(2, sampleAge))
```

In `processTick(forceSample:)`, this guard participates alongside forced/event/initial/five-second/clock-regression refresh conditions. Call `updateSignals(now:)` **before** `scheduler.tick(...)`. Sampling only after entering BreakActive would also misclassify pre-existing long idle as idle occurring during a rest.

## 4. Validation / Error Matrix

| Condition | Required result |
| --- | --- |
| Config missing | Scheduled reminders disabled, zero monitor observers/timers/writes; default `⌘⇧P` Carbon hotkey registers without polling or TCC prompts |
| Legacy `schemaVersion: 1` without `v2DefaultsApplied` | Upgrade `breakDurationMinutes == 1` -> `3` (preserve other durations), enforce `forceBreakMode = true` / `allowEarlyFinish = false`, fill v2 hotkey/screensaver defaults in memory without mutating stored bytes on init |
| Corrupt/future/config conflict, unknown `overlayTheme`, explicit JSON `null`, or invalid stored shortcut | Preserve bytes, stop scheduler and unregister Carbon hotkey, show recovery message |
| Invalid settings or invalid shortcut submitted from editor | Throw `invalidSettings` before writing; keep the last valid settings and hotkey registration. Invalid stored settings instead enter recovery. |
| Store in recovery | `save` throws `recoveryRequired`; pause/history writes do not proceed. Controller synchronously stops runtime and unregisters Carbon hotkey when recovery is detected. |
| Backup too large or readback differs | Throw `backupFailed` before reset; do not discard original configuration. |
| Shortcut recording active in Settings | Suspend Carbon hotkey handler while capturing keystroke; resume registration when recording ends or is cancelled |
| Scheduled break `Esc` key press | Single `Esc` or two `Esc` presses `> 1.5s` apart keep overlay visible; second `Esc` within `<= 1.5s` triggers `.emergencyExit` |
| Active `.manualScreensaver` with signals, timer, or `Esc` | Never auto-completes or closes on idle, camera, fullscreen, meeting apps, or `Esc` when `shortcutEnabled == true`; exits only via shortcut, Menu Bar, or `⌘Q` (1.5s double-`Esc` fallback only if `shortcutEnabled == false`) |
| Exiting `.manualScreensaver` (`< breakDurationMinutes` vs `>= breakDurationMinutes`) | `< breakDurationMinutes` records no history and restores frozen work (+ `<= 60s` grace if within warning window); `>= breakDurationMinutes` records `.completed` (`<= 600s`) and resets full work cycle |
| Camera unknown or sample stale | Scheduled break suppressed with visible reason (does not close active `.manualScreensaver`) |
| Mirror target added during enumeration | Unknown/refuse; never treat truncated list as clear |
| Standard fullscreen | Optional suppression for scheduled breaks, no permission prompt |
| External awake display only | No pause by default |
| Sleeping external, awake primary | Primary can still present |
| Pause expiry / wake / detector recovery | Preserve work plus `>=120s` grace, no backlog |
| Natural idle while active break | Continue break; other safety reasons still suppress scheduled break |
| Save fails and store disables | Dismiss/stop synchronously, not a dormant loop leaving window visible |
| Quit / stale queued callback | Terminated with zero windows/observers/hotkeys; cannot restart |

## 5. Good / Base / Bad

Good: sample real public metadata without media, retain distinct unknown states, ask user to choose manual meeting mode for unobservable sharing, register global toggle via Carbon `RegisterEventHotKey` without TCC prompts, keep overlays buttonless, and protect manual screensavers from automatic dismissal. Base: primary-only break with 1.5s double-`Esc` emergency exit and `⌘⇧P` multi-display screensaver. Bad: infer sharing from external display connection; claim real hardware behavior from injected flags; use user App/preferences as fixtures; install `CGEventTap` / Accessibility hooks; add snooze/skip buttons back onto the overlay or auto-close manual screensavers on timers or idle.

## 6. Tests Required

| Layer / entry point | Assertion points |
| --- | --- |
| `SmartBreakPreferencesTests.swift` | v2 defaults (`breakDurationMinutes == 3`, `forceBreakMode == true`, `allowEarlyFinish == false`, `shortcutEnabled == true`, `shortcut == .defaultToggle`, `screensaverCoversAllDisplays == true`, `v2DefaultsApplied == true`, `overlayTheme == .breathingHalo`, `ambientAnimationEnabled == true`); missing config disabled without writes; v1->v2 migration without mutating `UserDefaults` (1m->3m upgrade, custom v1 duration preserved, explicit `v2DefaultsApplied: true` preserved, omitted `overlayTheme`/`ambientAnimationEnabled` default cleanly); round-trip all 4 `SmartBreakOverlayTheme` cases and `ambientAnimationEnabled`; fail-closed recovery preserving original bytes for unknown `overlayTheme`, explicit JSON `null`, wrong types, future versions, and corruption; `SmartBreakShortcut` formatting and validation (60 supported keys, primary modifier required, unsupported keyCodes rejected, single-`⌘` reserved keyCodes rejected, stored invalid shortcut enters recovery); conflict refuses overwrite; recovery retains backup/history; history deduplicates and respects age/count bounds. |
| `SmartBreakSchedulerTests.swift` | 1/3/5/10-minute scheduled completion exactly once; pause freezes work; resume grace; idle during active 3-minute rest does not interrupt it; `allowEarlyFinish == false` preserves `emergency: true`; `.manualScreensaver` works while disabled, freezes work timers, ignores auto-completion, all suppression reasons, `finishEarly`, `snooze`, `requestBreak`, `configure`, `pause`/`resume`, interrupts active `.scheduled` break cleanly, short exit restores frozen work + `<= 60s` warning grace + pause/disabled phase without history, `>= breakDurationMinutes` exit writes `.completed` clamped to `600s` excluding `> 15s` sleep gaps; `shutdown` absorbs every later action including manual screensaver calls. |
| Native default CLI | Actual primary & multi-screen overlay frames (`displayStrategy` vs `screensaverCoversAllDisplays`, including 3-display shared-state teardown), buttonless `BreakOverlayView` across all 4 `SmartBreakOverlayTheme` themes plus static fallback, click-through non-activating buttonless `BreakWarningView` (`ignoresMouseEvents`), scheduled 1.5s double-`Esc` emergency exit (single/`>1.5s` `Esc` does not dismiss), manual screensaver while `enabled == false` ignoring `Esc` when `shortcutEnabled == true`, Carbon hotkey registration / recording suspension / synchronous teardown on `shutdown()`, disable, production timer, sensor metadata and observer teardown. Camera/mirror/topology injection checks wiring only. |
| Delayed zero-warning regression | With three seconds of work left and a cached clear camera sample, change camera to busy without an event, advance the injected clock 3.1 seconds, then let the actual production Task tick. Assert camera suppression and zero windows. Do not call `refresh()` to deliver this transition. |
| Native `--full-durations` | For each explicitly configured 60/180-second scheduled session, use real monotonic time and the production Task; assert `expected <= elapsed < expected + 15`, zero windows, and `.completed` history for the **same session ID** with duration at least expected. Clear sensors are injected. |

### App termination must begin with active resources

`prepareTerminationProbe()` uses the actual `SystemSmartBreakMonitor`, not `HarnessMonitor`. Record `terminationBefore` with `realSystemMonitor`, `phase`, `windowCount`, `observerCount`, and any isolated test configuration override. To claim active-rest exit coverage, observe `.breakActive`, one primary window and nonzero real subscriptions before `NSApplication.terminate` (the current subscription graph has 13). After the delegate runs, require `terminationClosedWindows`, `terminationStoppedScheduler`, `terminationRemovedObservers`, and hotkey unregistration all true, plus actual process exit.

If a real safety signal prevents presentation, retain the observed suppressed state and mark active-window termination unverified; do not disable camera/mirror/fullscreen protection to force a PASS. Tests may disable idle detection only in their isolated preference suite and must record it. A disabled controller with a fake monitor reporting zero observers cannot establish this exit contract. Controller reconstruction tests likewise do not establish actual product process-restart or menu-click coverage.

### Harness lifetime and evidence boundaries

Default mode has a 120-second App watchdog and 150-second launcher timeout; full-duration mode uses 360/390 seconds. Interactive mode requires `interactive-ready` within 90 seconds, stays available for up to 600 seconds after checks, and has a 650-second process watchdog. An earlier automation PASS is not proof of interactive readiness. Watchdog expiry is a failed run, not graceful-exit evidence.

Never start the production service coordinator/installed App for verification. Hardware camera-use/mirroring/multi-display/sleep transitions and physical Carbon hotkey feel need independent real evidence; unknown conditions remain NOT RUN. Full-duration timing with injected signals does not close those hardware gates. Keep scenario results in the task's `acceptance.md` and sanitized `docs/evidence/SmartBreak/verification.json`, rather than turning one host's measurements into permanent invariants.

## 7. Wrong vs Correct

Wrong:
- `NSScreen.screens.count > 1` => screen sharing.
- Use a cached 3s camera sample after a delayed tick crosses remaining 3s.
- Cleanup from `View.onDisappear`, or `Task { coordinator.shutdown() }` in `applicationWillTerminate`.
- Register global shortcuts with `CGEvent.tapCreate` / `NSEvent.addGlobalMonitorForEvents` requiring Accessibility/Input Monitoring TCC prompts.
- Dismiss `BreakOverlayView` on single `Esc` or auto-close `.manualScreensaver` from `tick()` or idle/meeting detectors.

Correct:
- Online mirror membership separate from external preference and `screensaverCoversAllDisplays`; pre-transition fresh sample; process coordinator calls synchronous `shutdown()` from `applicationWillTerminate` to dismiss windows, cancel tasks, unregister monitor observations, and unregister Carbon hotkeys.
- Register global toggle with Carbon `RegisterEventHotKey` (`CarbonSmartBreakHotKeyController`), gate scheduled emergency exit on double-`Esc` within `1.5s`, and keep `.manualScreensaver` open until explicit `exitManualScreensaver`.

```swift
// Wrong: termination can finish before the cleanup Task runs.
func applicationWillTerminate(_ notification: Notification) {
  Task { coordinator.shutdown() }
}

// Correct: called synchronously on MainActor, matching the production App delegate.
func applicationWillTerminate(_ notification: Notification) {
  coordinator.shutdown()
}
```

`shutdown()` must synchronously dismiss windows, cancel the tick Task, unregister monitor observations, and unregister the Carbon hotkey. Generation checks reject already-queued callbacks; cancellation alone does not establish this guarantee.
