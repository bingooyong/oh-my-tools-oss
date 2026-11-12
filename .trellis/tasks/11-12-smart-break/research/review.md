# Smart Break independent implementation review

Reviewed: 2026-11-12. Scope: four new Core sources and tests; App controller, detectors, views and overlay; menu/settings integration; production App wiring read-only. The parent owns final shared builds, native harness, packaging and delivery status.

## Findings fixed

1. **P1: mirror enumeration could accept a truncated list during topology changes.**
   - File: `apps/mac-devpilot/Apps/MacDevPilot/BreakOverlayCoordinator.swift`, `BreakOverlayDisplayState.current()`.
   - The first count query was used as exact capacity for the second query; a new online mirror follower can be omitted, and it need not appear in drawable `NSScreen.screens`.
   - Added bounded buffer headroom, refusal when the second list fills the buffer, and nonzero/online ID validation. Mirror checks still include all online displays.

2. **P1: a delayed timer callback could cross the break deadline using stale camera data.**
   - File: `apps/mac-devpilot/Apps/MacDevPilot/SmartBreakController.swift`, `processTick(forceSample:)`.
   - With warning disabled and three seconds remaining, a callback delayed 3.1 seconds was outside the old two-second near-presentation threshold and inside the five-second sampling cadence. It could enter a break without sampling a camera newly in use.
   - Near-presentation now includes the cached signal's age, so any tick capable of crossing a warning/break deadline refreshes signals before advancing the state machine. Sampling before transition preserves the distinction between natural idle during work and idle during an active rest.
   - Independent regression uses the actual production timer task, an injected monotonic clock and a camera signal change with no notification; no active overlay render occurs. Parent also added this scenario to the persistent native harness.

3. **P2: an asleep external display blocked an awake primary display.**
   - File: `BreakOverlayCoordinator.swift`, current layout and target selection.
   - Overlay previously rejected any asleep online display although detector only classified all-asleep as system sleep. This unintentionally treated an asleep external screen as a global pause even under primary-only policy.
   - After parent confirmation, target geometry includes only awake drawable screens. Primary-only/warning require an awake primary; all-display opt-in targets available awake screens. Mirroring still inspects every online display. No display is awakened or reconfigured.
   - Parent owns persisted injected-geometry assertions; physical multi-display transitions remain unverified.

## Review checks

- Scheduler: terminal state absorbing, one active session, no backlog/catch-up work after large tick gaps, independent warning/break timing, pause expiry/resume grace, stale/unknown sensor suppression, natural idle handling, 1/3/5/10-minute duration coverage.
- Persistence: missing settings disabled, version/range validation, unknown/corrupt values preserved, explicit backup before recovery, bounded deduplicated history, independent service preference keys. Storage failures synchronously stop runtime via `enforceStorageSafety`.
- Runtime: one Task; event subscriptions removed on disable/terminate; lifecycle generation drops stale callbacks; MainActor serialization and reentrant presentation guards; no media sessions, capture requests, event taps or private lock/fullscreen interfaces.
- UI: retained Settings extension and menu tab; no new product/process; own windows only; explicit emergency/disable/quit controls; no input lockdown; primary default and mirror guard; system menu-bar pause mark handled by parent wiring.
- Unsupported capabilities are described honestly: global third-party screen sharing, exact lock/screensaver and DND are not claimed reliable. Background meeting apps only suppress with explicit running-scope rules.

## Verification performed by this reviewer

| Check | Result |
| --- | --- |
| Swift 6 isolated static library build of actual four Core sources, warnings as errors | PASS |
| Actual controller + detector compile with isolated regression executable, warnings as errors | PASS |
| Delayed tick/new camera suppression using production Task clock | PASS; zero active renders |
| Type-check actual controller, detectors, views and overlay against fresh isolated Core module | PASS |
| Strict Swift-format for all new Core/App source files plus menu/settings integration | PASS |
| `git diff --check` | PASS |

Temporary probe/logs are under the ignored local scratch directory named `devpilot-sb-review.*`; no raw user paths or credentials are added to tracked evidence. No shared SPM/Xcode build was started concurrently with the parent. The preceding 32 Core test result is implementation evidence; final whole-suite/build/native results must come from the parent's fresh runs after these fixes.

## Findings not fixed / remaining limits

No additional confirmed source P0/P1 defect remains from this review. Real camera-use transition, physical mirroring and hotplug/multiple displays, system sleep/wake/lock, real meeting/fullscreen application transitions and Intel/macOS14 runtime need actual scenario evidence. Static compilation and injected-signal/geometry assertions cannot close those acceptance items. The candidate must not be labeled fully hardware-validated until those records exist.

The native code-spec should capture pre-transition fresh sampling, online mirror-list completeness, awake target screen selection, and no private API/permission escalation; parent owns final spec synchronization.

## Final bounded integration review and parent follow-up

The reviewer additionally checked production App lifecycle/pause badge wiring, native harness, package document list and GitHub workflow expected assets. No new product P0/P1 was found; five documents/eight release assets are consistent. Two P2 harness issues were fixed by the parent: interactive mode now requires the ready marker, and the noninteractive process watchdog expires before the launcher timeout.

The real60/180-second duration run passed using the production timer and native windows, explicitly injected clear sensor signals. A separate final probe was added after the reviewer identified a scope gap in the original exit claim: actual SystemSmartBreakMonitor was still active with13 observations and1 rest window at App termination; the delegate left zero windows/observations and a terminated scheduler. Idle detection was disabled only in that isolated test configuration; camera/mirror/fullscreen checks remained active. `acceptance.md` and the sanitized verification JSON distinguish these runs from physical hardware transition tests.
