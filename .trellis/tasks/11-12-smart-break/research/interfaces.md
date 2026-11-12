# Frozen shared interfaces — WP2/3/4/5

Naming below is the shared contract. New public Core declarations have public initializers. MainActor owns App/controller/UI; scheduler is a deterministic value type. No product process/service IO in any Smart Break code.

## Core (owner sb_core)

Files `Packages/DevPilotCore/Sources/DevPilotCore/SmartBreak*.swift`, `SmartPauseEngine.swift`, matching Core tests. No Package.swift/Xcode changes.

`SmartBreakSettings: Codable, Equatable, Sendable` with public init/defaults:
enabled=false; workIntervalMinutes=60; breakDurationMinutes=1; warningSeconds=10; showCountdown=true; playCompletionSound=false; forceBreakMode=true; allowEarlyFinish=true; suppressDuringCameraUse=true; suppressDuringFullScreen=true; suppressWhenExternalDisplayConnected=false; pauseWhenIdle=true; idleThresholdSeconds=180; resumeGraceSeconds=120; displayStrategy: SmartBreakDisplayStrategy = .primary; applicationRules: [SmartBreakApplicationRule] (default foreground Zoom/Teams/Webex/FaceTime/Discord). Mirror guard ALWAYS on, not a preference. `validate() throws`. Strings/list size bounded. decodeIfPresent safe defaults; unknown envelope versions inactive/preserved.

`SmartBreakDisplayStrategy: String,Codable,CaseIterable,Sendable { primary, all }`.
`SmartBreakApplicationRule: Codable,Equatable,Sendable,Identifiable { var bundleIdentifier:String; var name:String; var scope: SmartBreakApplicationScope; var id:String { bundleIdentifier }; init(bundleIdentifier:name:scope:) }`; scope `.frontmost, .running`.

`SmartBreakPhase: String,Sendable { disabled, monitoring, warning, paused, suppressed, breakActive, completed, terminated }`.
`SmartPauseReason: String,Codable,Sendable,CaseIterable { camera, meetingApplication, displayMirroring, externalDisplay, fullScreen, idle, systemSleep, inactiveSession, cameraUnavailable, displayUnavailable, activityUnavailable }; var title:String` (Chinese UI labels).

`SmartPauseSnapshot: Equatable,Sendable` public vars/default init:
observedAt: TimeInterval=0 (monotonic); cameraInUse:Bool?=nil; displayMirroring:Bool?=nil; externalDisplayConnected:Bool?=nil; fullScreen:Bool?=nil; frontmostBundleIdentifier:String?=nil; runningBundleIdentifiers:Set<String>=[]; idleSeconds:TimeInterval?=nil; systemSleeping=false; sessionActive=true; presentationBlocked=false.
`SmartPauseEngine.reasons(settings:SmartBreakSettings, signals:SmartPauseSnapshot, now:TimeInterval) -> [SmartPauseReason]`: enabled selected unknown/stale sensors fail closed, fullScreen unknown fallback visible; no stale (>15s) sample may trigger. No-process-name/title capture.

`SmartBreakPause: Codable,Equatable,Sendable { var until:Date?; var meetingMode:Bool; init(until:Date?, meetingMode:Bool=false) }` nil until = until explicitly resumed.
`SmartBreakSnapshot: Equatable,Sendable` immutable output/default init with public properties phase; remainingWorkSeconds:TimeInterval; elapsedWorkSeconds:TimeInterval; remainingBreakSeconds:TimeInterval; graceRemainingSeconds:TimeInterval; reasons:[SmartPauseReason]; pause:SmartBreakPause?; sessionID:UUID?; `statusText:String` (Chinese). One effective session only; paused preserves remaining. After terminated no method resurrects. Warning/break decisions require fresh signals. Shutdown/disable synchronously remove session.

`BreakScheduler` public init(settings:SmartBreakSettings = .init()); private(set) snapshot; methods all mutating:
- `configure(_ settings: SmartBreakSettings, now:TimeInterval)` enable/timing changes reset full cycle; invalid safe disabled.
- `tick(now:TimeInterval, wallDate:Date, signals:SmartPauseSnapshot)` monotonic delta, wake/discontinuity freeze+grace, completed observable before next normal cycle. Active elapsed uses monotonic; long gaps cannot accumulate work/queue.
- `pause(_ pause:SmartBreakPause, now:TimeInterval)`; `resume(now:TimeInterval)` grace; `snooze(now:TimeInterval, seconds:TimeInterval=300)` one postponed interval, retains no backlog.
- `requestBreak(now:TimeInterval, wallDate:Date, signals:SmartPauseSnapshot)` respects all suppression/manual pause/grace; allows explicit break in normal work.
- `finishEarly(now:TimeInterval, wallDate:Date, emergency:Bool=false)` normal respects allowEarlyFinish, emergency always works.
- `shutdown(now:TimeInterval)`; `drainHistory() -> [SmartBreakHistoryEntry]` consumes finite generated events once.

`SmartBreakHistoryEntry: Codable,Equatable,Sendable,Identifiable { id:UUID; endedAt:Date; durationSeconds:TimeInterval; outcome:SmartBreakOutcome }`; outcome raw String Codable `.completed,.earlyFinish,.emergencyExit,.snoozed,.interrupted`.

`@MainActor SmartBreakPreferencesStore: ObservableObject` init(preferences:UserDefaults=.standard); @Published private(set) values:SmartBreakSettings; @Published private(set) history:[SmartBreakHistoryEntry]; @Published private(set) manualPause:SmartBreakPause?; @Published private(set) errorMessage:String?; requiresRecovery:Bool; storageKey constant; `save(_:) throws`, `savePause(_:)`, `appendHistory(_ entries:[SmartBreakHistoryEntry], now:Date)`, `resetPreservingBackup() throws`. Version 1 envelope, preserve malformed/unknown data, explicit reset backup required. History max200/30days, no application/media metadata. Manual pause remains after restart, no persisted session.

## Native runtime (owner sb_runtime)

App files `SmartBreakController.swift`, `SmartBreakDetectors.swift` only, plus if needed new App supporting files by informing root. No Xcode/project/integration edits.

`@MainActor protocol SmartBreakPresenting: AnyObject { func render(snapshot:SmartBreakSnapshot, settings:SmartBreakSettings, actions:SmartBreakActions) -> Bool; func dismiss() }` false means unsafe/unavailable presentation; runtime translates into presentationBlocked suppression. No new windows if snapshot phase neither warning nor breakActive.
`@MainActor struct SmartBreakActions` closure vars `finish:()->Void`, `emergencyExit:()->Void`, `snooze:()->Void`, `pause:()->Void`, `disable:()->Void`, `quit:()->Void` with initializer.

`@MainActor SmartBreakController: ObservableObject` init(store:SmartBreakPreferencesStore = .init(), presenter:any SmartBreakPresenting, monitor: (any SmartBreakMonitoring)? = nil); public/internal `let store`; @Published private(set) snapshot; @Published private(set) capabilityNotes:[String]; @Published private(set) errorMessage:String?; computed settings returns store.values.
Methods start(), shutdown(), setEnabled(Bool), save(SmartBreakSettings), resetSettings(), pause(minutes:Int?,meeting:Bool=false), pauseUntilTomorrow(), resume(), snooze(), startBreakNow(), endBreak(emergency:Bool=false). UI calls methods only, no direct system IO. Controller publishes settings changes (forward store change), refreshes sensors before due/manual break, handles one tick task, holds no running monitor when disabled, weak action captures. Optional diagnostic counters isRunning/activeObserverCount for harness.

`@MainActor protocol SmartBreakMonitoring: AnyObject { func start(settings:SmartBreakSettings,onChange:@escaping @MainActor ()->Void); func sample(settings:SmartBreakSettings,now:TimeInterval)->SmartPauseSnapshot; func stop(); var capabilityNotes:[String] { get } }`. Concrete SystemSmartBreakMonitor composes named MeetingDetector/CameraActivityDetector/DisplayActivityDetector/IdleActivityDetector; event subscriptions removed on stop. Low freq camera poll 5s, frontmost/display/workspace events immediate; fresh revalidation near trigger. System fullScreen from documented NSApplication.currentSystemPresentationOptions (KVO/low freq), not undocumented AXFullScreen; no AX permissions in V1. Screen lock/screensaver not claimed exact. CGGetOnlineDisplayList must check mirrored targets. No hardware mutations in tests.

## Native UI (owner sb_ui)

New App files `SmartBreakViews.swift`, `BreakOverlayCoordinator.swift`. Existing ServiceMenuView.swift, SettingsWindowController.swift owned by sb_ui. Default optional controller params preserve all existing harness calls. No MacDevPilotApp.swift/Xcode edits (root owns).
`@MainActor final class BreakOverlayCoordinator: SmartBreakPresenting` has `render(...) -> Bool`/dismiss(); window count and frames accessible read-only for harness. Uses CGMainDisplayID for primary, validated online mirror guard; strategy primary/all; ordinary floating level no input tap, no presentationOptions/full-screen Space, NSWindow subclass key capable, Esc action + CmdQ. Idempotent by session/phase/display identity; closes on topology change. warning nonactivating panel; break visible controls always. Supports test window mode via explicit injected screen provider if necessary, not via production prefs.
`SmartBreakSettingsView(controller:)`, `SmartBreakMenuView(controller:)`. Settings pane enum `.smartBreak`, menu tab `.smartBreak`, Chinese labels, controls required by PRD and ui-design. Footer & explicit module status include limitations; recent history without user tracking. Backup/reset UI explicit confirmation. Forward observation so toggle/labels update immediately. Menu bar outer label remains icon-only (root wiring).

## Integration owner root

MacDevPilotApp.swift delegate lifecycle/coordinator, Xcode project registrations, existing harness source arrays, new native harness + script, packaging/docs/specs. Root serializes swift tests/builds to avoid competing SPM/Xcode caches. Workers may run narrow compile only after coordination.
