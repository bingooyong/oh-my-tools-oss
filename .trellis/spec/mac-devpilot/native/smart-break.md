# Smart Break native module

## 1. Scope / Trigger

Applies to Core SmartBreak settings/store/scheduler/pause policy, App detectors/controller/windows and settings/menu integration. Lives in the existing DevPilot process. Never create another runtime, Helper, launchd job or service startup dependency for breaks.

## 2. Signatures

- `BreakScheduler.tick(now: TimeInterval, wallDate: Date, signals: SmartPauseSnapshot)` uses monotonic time; wall date only expires pauses/records history.
- `SmartPauseEngine.reasons(settings:signals:now:)` returns distinct typed reasons; mirrored displays are unconditional suppression.
- `SmartBreakController.start()/shutdown()/setEnabled(_:)/refresh()` own one tick Task and all detector subscriptions on MainActor.
- `SmartBreakPresenting.render(snapshot:settings:actions:) -> Bool` returns false when fresh display conditions prevent presentation; controller suppresses rather than claiming a shown break.
- `SmartBreakPreferencesStore` owns `devpilot.smartBreak.preferences`, `.history`, `.pause`, `.recoveryBackup`. JSON envelopes schemaVersion 1. No service YAML/trust migration.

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

## 4. Validation / Error Matrix

| Condition | Required result |
| --- | --- |
| Config missing | Disabled, no polling/observers/window |
| Corrupt/future/config conflict | Preserve bytes, stop, show recovery message |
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

Core deterministic clock tests for defaults/ranges/migration/corruption,1/3/5/10min, pauses/grace/idle/clock discontinuities/one session/shutdown. Native `scripts/verify-smart-break.py` compiles actual module + isolated app: real primary geometry/windows, Escape/disable/exit, production tick, observer cleanup and read-only system probe. Delayed no-warning deadline regression must change camera without an event and let real tick run, so `refresh()` does not accidentally hide stale-sample bug. Injected topology/camera assertions are labeled simulated. Hardware camera-use/mirroring/multi-display/sleep transitions need independent real evidence; missing conditions remain NOT RUN. Never start production service coordinator/installed App for verification.

`--full-durations` additionally waits for real 60/180-second production timer sessions and asserts native window dismissal plus matching completed history. This uses injected clear sensor signals and does not establish real camera or mirroring behavior. Interactive readiness must be confirmed explicitly; an earlier automation PASS cannot substitute for the ready marker. Test process watchdogs must expire before launcher timeout (120s default / 360s full durations); interactive mode has a separate bounded lifetime.

## 7. Wrong vs Correct

Wrong: `NSScreen.screens.count > 1` => screen sharing; use a cached3s camera sample after a delayed tick crosses remaining3s; cleanup from View.onDisappear.

Correct: online mirror membership separate from external preference; pre-transition fresh sample; process coordinator calls synchronous SmartBreak shutdown from applicationWillTerminate. Native test reports separate observed API results and injected behavior.
