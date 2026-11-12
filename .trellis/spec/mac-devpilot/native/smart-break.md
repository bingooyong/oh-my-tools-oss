# Smart Break native module

## 1. Scope / Trigger

Applies to Core SmartBreak settings/store/scheduler/pause policy, App detectors/controller/windows and settings/menu integration. Lives in the existing DevPilot process. Never create another runtime, Helper, launchd job or service startup dependency for breaks.

## 2. Signatures

- `BreakScheduler.tick(now: TimeInterval, wallDate: Date, signals: SmartPauseSnapshot)` uses monotonic time; wall date only expires pauses/records history.
- `SmartPauseEngine.reasons(settings:signals:now:)` returns distinct typed reasons; mirrored displays are unconditional suppression.
- `SmartBreakController.start()/shutdown()/setEnabled(_:)/refresh()` own one tick Task and all detector subscriptions on MainActor.
- `SmartBreakPresenting.render(snapshot:settings:actions:) -> Bool` returns false when fresh display conditions prevent presentation; controller suppresses rather than claiming a shown break.
- `SmartBreakPreferencesStore.save(_ updated: SmartBreakSettings) throws` validates then checks the stored baseline before writing. `savePause(_ pause: SmartBreakPause?)` and `appendHistory(_ entries: [SmartBreakHistoryEntry], now: Date)` publish recovery state on failure rather than throwing to the caller.
- `SmartBreakPreferencesStore.resetPreservingBackup() throws` requires explicit reset confirmation in the UI and a verified backup before overwriting originals.
- Verification CLI: `python3 apps/mac-devpilot/scripts/verify-smart-break.py [--output-dir PATH] [--interactive | --full-durations]`. The two modes are mutually exclusive; Core's Debug static library must already exist from `swift test`.

## 3. Contracts

- Missing config disabled; invalid/future config preserved, inactive until explicit recovery with original backup. Existing service/Ports preferences unchanged. Work15–240min, break1–10min, warning0–60s; grace120–600s. Local history <=200 entries/30days, no app/device/title/media data.
- Disabled/Terminated take priority; shutdown is absorbing. Manual pause persists, live work/session does not. New process starts a full cycle. Suppression freezes remaining work and returns with grace; long idle resets work. Active rest ignores idle alone so a three-minute rest can complete normally. Large tick gaps never catch up.
- Read selected sensors immediately before a tick can cross Warning/BreakActive, considering cached-sample age. Warning=0 does not remove this guard. Timer lateness must not permit a stale camera sample to authorize presentation.
- Camera discovery/status only; no capture/session/requestAccess. NSWorkspace foreground rules by default, running-app matching only explicit rule. Standard fullscreen uses documented `currentSystemPresentationOptions`; no AX request or undocumented `AXFullScreen` key.
- Mirror detector reads `CGGetOnlineDisplayList`, not only active/drawable displays. A saturated/racing buffer is unknown; use bounded headroom and reject invalid/offline IDs. Query mirror-set membership, including non-drawable followers. External connection is a separate optional reason.
- Default overlay target is `CGMainDisplayID`, not active-window `NSScreen.main`. Only awake drawable targets are shown; sleeping external alone must not block awake primary. All-screen mode is explicit. Mirror guard always examines all online screens and is checked again before rendering.
- Real signal failures are visible unknown/degraded states and prevent automatic fullscreen. Global sharing, DND and exact lock/screensaver are unsupported; manual meeting mode/rules are the fallback. Do not scrape system logs, private keys/notifications or window titles.
- Windows are ordinary floating borderless panels, not native fullscreen Spaces or screen-saver/security-level lockdown. No event taps, input locks, display capture or presentation options disabling switching. Esc emergency and Quit remain available regardless of early-finish setting. Warning must not steal activation.
- MainActor serializes transitions/rendering; suppress reentrant rendering; callbacks carry generation guards. Disable, storage fail-closed, or terminate synchronously close windows, cancel tick and unregister observations. No cleanup requiring another Task turn.
- Menu bar remains icon-only, with a small pause badge; settings reuses retained presenter. View bodies do no system IO. Controller lifetime is independent of popover visibility.

### Persistence format and recovery

All keys are in the existing App preference domain. No new environment keys or service YAML/trust migration are introduced. `UserDefaults` holds `Data`, not plain JSON strings; configuration/history/pause use JSON envelopes with required `schemaVersion: 1`.

| Key | Payload / limits |
| --- | --- |
| `devpilot.smartBreak.preferences` | `{schemaVersion, settings: SmartBreakSettings}`; read limit 65,536 bytes. Missing settings fields decode to defaults and are then validated. |
| `devpilot.smartBreak.history` | `{schemaVersion, entries: [SmartBreakHistoryEntry]}`; read limit 131,072 bytes; at most 200 unique IDs. Each entry has `id: UUID`, `endedAt: Date`, finite `durationSeconds: 0...600`, and typed `outcome`. Retain only the last 30 days, excluding future dates. |
| `devpilot.smartBreak.pause` | `{schemaVersion, pause?: {until?: Date, meetingMode: Bool}}`; read limit 1,024 bytes. Absent/null pause means no pause; a pause with absent/null `until` lasts until manual resume. |
| `devpilot.smartBreak.recoveryBackup` | **Binary property list**, not a JSON envelope. Captures complete original property-list values; an existing backup is retained under `previousBackup`. Limit 1,048,576 bytes. |

JSON dates use Foundation's default numeric seconds since 2001-01-01 UTC. Do not silently switch their representation. Minimal valid settings payload (stored as `Data`):

```json
{"schemaVersion":1,"settings":{"enabled":false}}
```

Additional validation: idle threshold 60–3,600 seconds; at most 128 application rules with distinct, case-sensitive bundle identifiers. IDs contain 3–255 UTF-8 bytes from ASCII letters, digits, hyphen and dot, have a dot, and forbid leading/trailing/repeated dots. Names contain 1–128 UTF-8 bytes and no control characters. Rule scopes are `frontmost` / `running`; display strategies are `primary` / `all`.

On conflict, preserve external values and enter recovery; do not overwrite them using a stale form. On recovery, keep known-valid history, clear manual pause and disable scheduling. The store retains original property-list types as well as bytes so even an unexpected String value is recoverable.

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
| Config missing | Disabled, no polling/observers/window |
| Corrupt/future/config conflict | Preserve bytes, stop, show recovery message |
| Invalid settings submitted from editor | Throw `invalidSettings` before writing; keep the last valid settings. Invalid stored settings instead enter recovery. |
| Store in recovery | `save` throws `recoveryRequired`; pause/history writes do not proceed. Controller synchronously stops runtime when recovery is detected. |
| Backup too large or readback differs | Throw `backupFailed` before reset; do not discard original configuration. |
| Camera unknown or sample stale | Suppressed, visible reason |
| Mirror target added during enumeration | Unknown/refuse; never treat truncated list as clear |
| Standard fullscreen | Optional suppression, no permission prompt |
| External awake display only | No pause by default |
| Sleeping external, awake primary | Primary can still present |
| Pause expiry / wake / detector recovery | Preserve work plus >=120s grace, no backlog |
| Natural idle while active break | Continue break; other safety reasons still suppress |
| Save fails and store disables | Dismiss/stop synchronously, not a dormant loop leaving window visible |
| Quit / stale queued callback | Terminated with zero windows/observers; cannot restart |

## 5. Good / Base / Bad

Good: sample real public metadata without media, retain distinct unknown states, ask user to choose manual meeting mode for unobservable sharing. Base: primary-only break with emergency control. Bad: infer sharing from external display connection; claim real hardware behavior from injected flags; use user App/preferences as fixtures.

## 6. Tests Required

| Layer / entry point | Assertion points |
| --- | --- |
| `SmartBreakPreferencesTests.swift` | Missing config disabled without writes; partial settings fill defaults; wrong property-list types/future versions/corruption preserve originals; conflict refuses overwrite; recovery retains backup/history; history deduplicates and respects age/count bounds. |
| `SmartBreakSchedulerTests.swift` | 1/3/5/10-minute completion exactly once; pause freezes work; resume grace; idle during active three-minute rest does not interrupt it; shutdown absorbs every later action; rapid changes cannot produce multiple sessions. |
| Native default CLI | Actual primary window frame, emergency Escape, disable, production timer, sensor metadata and observer teardown. Camera/mirror/topology injection checks wiring only. |
| Delayed zero-warning regression | With three seconds of work left and a cached clear camera sample, change camera to busy without an event, advance the injected clock 3.1 seconds, then let the actual production Task tick. Assert camera suppression and zero windows. Do not call `refresh()` to deliver this transition. |
| Native `--full-durations` | For each 60/180-second session, use real monotonic time and the production Task; assert `expected <= elapsed < expected + 15`, zero windows, and `.completed` history for the **same session ID** with duration at least expected. Clear sensors are injected. |

### App termination must begin with active resources

`prepareTerminationProbe()` uses the actual `SystemSmartBreakMonitor`, not `HarnessMonitor`. Record `terminationBefore` with `realSystemMonitor`, `phase`, `windowCount`, `observerCount`, and any isolated test configuration override. To claim active-rest exit coverage, observe `.breakActive`, one primary window and nonzero real subscriptions before `NSApplication.terminate` (the current subscription graph has 13). After the delegate runs, require `terminationClosedWindows`, `terminationStoppedScheduler`, and `terminationRemovedObservers` all true, plus actual process exit.

If a real safety signal prevents presentation, retain the observed suppressed state and mark active-window termination unverified; do not disable camera/mirror/fullscreen protection to force a PASS. Tests may disable idle detection only in their isolated preference suite and must record it. A disabled controller with a fake monitor reporting zero observers cannot establish this exit contract. Controller reconstruction tests likewise do not establish actual product process-restart or menu-click coverage.

### Harness lifetime and evidence boundaries

Default mode has a 120-second App watchdog and 150-second launcher timeout; full-duration mode uses 360/390 seconds. Interactive mode requires `interactive-ready` within 90 seconds, stays available for up to 600 seconds after checks, and has a 650-second process watchdog. An earlier automation PASS is not proof of interactive readiness. Watchdog expiry is a failed run, not graceful-exit evidence.

Never start the production service coordinator/installed App for verification. Hardware camera-use/mirroring/multi-display/sleep transitions need independent real evidence; unknown conditions remain NOT RUN. Full-duration timing with injected signals does not close those hardware gates. Keep scenario results in the task's `acceptance.md` and sanitized `docs/evidence/SmartBreak/verification.json`, rather than turning one host's measurements into permanent invariants.

## 7. Wrong vs Correct

Wrong: `NSScreen.screens.count > 1` => screen sharing; use a cached3s camera sample after a delayed tick crosses remaining3s; cleanup from View.onDisappear.

Correct: online mirror membership separate from external preference; pre-transition fresh sample; process coordinator calls synchronous SmartBreak shutdown from applicationWillTerminate. Native test reports separate observed API results and injected behavior.

```swift
// Wrong: termination can finish before the cleanup Task runs.
func applicationWillTerminate(_ notification: Notification) {
  Task { coordinator.shutdown() }
}

// Correct: called on MainActor, matching the production App delegate.
func applicationWillTerminate(_ notification: Notification) {
  coordinator.shutdown()
}
```

`shutdown()` must synchronously dismiss windows, cancel the tick Task and unregister monitor observations. Generation checks reject already-queued callbacks; cancellation alone does not establish this guarantee.
