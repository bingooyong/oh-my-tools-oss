# Research: Smart Break public macOS APIs

- Query: Which documented macOS APIs can support meeting, camera, mirroring, external-display, fullscreen, idle and lifecycle suppression without capture or permission prompts?
- Scope: mixed; current Apple documentation, installed public SDK headers, existing DevPilot integration anchors, one read-only real-host probe.
- Date: 2026-11-12
- Host: macOS 26.6.2 (25G83), Xcode 27.2 (27B52), Swift 6 compilation. Deployment floor remains macOS 14; compiling on this host is not macOS 14 runtime validation.

## Findings

### Existing integration boundaries

- `apps/mac-devpilot/Apps/MacDevPilot/MacDevPilotApp.swift:31`: `DevPilotAppDelegate` owns the long-lived application coordinator. Add Smart Break lifetime ownership here, independent of menu visibility.
- `apps/mac-devpilot/Apps/MacDevPilot/MacDevPilotApp.swift:135`: current startup starts service catalog tasks. Smart Break must have separate start/stop and termination handling; it must not create another process or couple break enablement to service startup.
- `apps/mac-devpilot/Apps/MacDevPilot/SettingsWindowController.swift:44`: retained AppKit window already hosts SwiftUI settings. Inject the Smart Break model into this existing presenter.
- Repository search found no existing camera, idle, mirroring or fullscreen detector in native production sources. Do not reuse historical diagnostic screen-lock keys as public APIs.

### Public signals and their limits

| Signal | Documented API | Permission / interpretation | Failure policy |
| --- | --- | --- | --- |
| Frontmost meeting/excluded app | `NSWorkspace.shared.frontmostApplication?.bundleIdentifier`; `NSWorkspace.didActivateApplicationNotification` | No camera, screen or AX permission. Means foreground app, not an actual meeting. Background presence alone must not pause. | Nil frontmost application/identifier is unknown; do not invent a bundle or infer an all-clear. Maintain explicit degraded status and manual fallback. |
| Camera used by another app | `AVCaptureDevice.DiscoverySession(deviceTypes: [.builtInWideAngleCamera, .external], mediaType: .video, position: .unspecified)` and `isInUseByAnotherApplication` | Metadata only; property is KVO-compliant. Do not construct `AVCaptureDeviceInput`, `AVCaptureSession`, capture outputs or call `requestAccess`. `.external` is available macOS 14. Continuity devices can report as built-in wide angle unless app opts into dedicated continuity type. | Enumeration/read inability is unknown, not false. Do not equate authorization `.notDetermined` with failure: real probe can read metadata with authorization unchanged. Rediscover on device connection/disconnection; no devices should be communicated as unavailable rather than camera-inactive proof. |
| Display mirroring | `CGGetOnlineDisplayList`; `CGDisplayIsInMirrorSet`; optionally `CGDisplayMirrorsDisplay` | No screen recording permission. Query **online** displays: hardware mirror followers might not be drawable or appear as separate `NSScreen`s. `CGDisplayMirrorsDisplay == 0` alone does not prove no mirror, because the primary of a mirrored set returns 0. | Any mirror-set member suppresses. Enumeration error, zero displays or truncation/reconfiguration race is unknown and prevents automatic fullscreen presentation. Re-read immediately before presenting. |
| External display | `CGDisplayIsBuiltin(displayID) == 0` on online displays | Distinct from mirroring. Can be the only/main display on a desktop Mac. Default preference must be false. Virtual/remote displays can be non-built-in too; do not label this as screen sharing. | Only suppress under opt-in external-display preference. |
| Display topology | `NSApplication.didChangeScreenParametersNotification`; optional `CGDisplayRegisterReconfigurationCallback` + removal | AppKit notification is sufficient in this existing GUI app; main-actor delivery documented. Avoid adding callback complexity unless needed. | Re-enumerate; close/reconcile existing overlays when screen removed or mirroring begins. Never retain stale `NSScreen` array. |
| Standard native fullscreen | `NSApplication.shared.currentSystemPresentationOptions.contains(.fullScreen)` | Public since macOS 10.6/10.7, no AX or screen capture permission. The property reflects **currently active app** options, not just DevPilot. KVO reports another app becoming active or changing presentation options. | Detects standard native fullscreen. Does not guarantee custom borderless/game/presentation windows; exclusion rules/manual meeting mode remain necessary. Ignore own break overlay as a cause of recursive suppression. |
| Idle input interval | `CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: CGEventType(rawValue: UInt32.max)!)` | Documented `kCGAnyInputEventType`; elapsed seconds only, no key/mouse contents, no event tap. | Require finite, nonnegative result. An invalid sample is unknown. Poll coarsely (e.g. 5 seconds), sample again before presentation. A background event or remote input may affect idle time; this is absence of input, not proof of absence from computer. |
| System/display sleep | `NSWorkspace.willSleepNotification`, `.didWakeNotification`, `.screensDidSleepNotification`, `.screensDidWakeNotification`; `CGDisplayIsAsleep` at sample | Notifications must be subscribed on `NSWorkspace.shared.notificationCenter`, not default center. No power manipulation needed. | Suppress immediately; close windows; preserve/restart according to natural-rest rules and apply grace after wake. Never consume a large wall-clock delta as active work. |
| Inactive user session | `NSWorkspace.sessionDidResignActiveNotification`, `.sessionDidBecomeActiveNotification` | Public session transitions, useful for fast user switching. They are **not documented as exact lock/unlock notifications**. | Use as an additional suppression signal; do not call it complete lock-screen detection. |

### Main display and overlay safety

Apple states `NSScreen.screens[0]` corresponds to the primary menu-bar screen. `NSScreen.main` instead follows the screen containing the active window. For the user's default **main display only** policy, match `CGMainDisplayID()` to `NSScreen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")]`, with `screens.first` only as a validated fallback. Do not select `NSScreen.main` as if it were always the physical primary screen.

Use normal retained AppKit windows with a screen-sized frame, rather than system lockdown. A normal `NSWindow.Level` (or modest floating level if needed) remains below system-critical UI. Avoid screen-saver-level windows and all `NSApplication.PresentationOptions` which disable process switching, Force Quit, Apple menu or session termination. Do not call display capture or install global keyboard event taps. Escape/emergency exit and an explicit button must remain available even when early-finish/background-click dismissal is disabled. Do not create a new macOS full-screen Space merely to draw the break overlay unless its focus/Space effects are deliberately accepted and tested.

Before showing any screen-sized window, take a fresh public-signal snapshot. Display mirroring is an unconditional blocker under the user's safety requirement even if a settings model later permits other detector preferences. Suppression takes precedence over manual "take a break now" as well when mirroring or system sleep is active.

### APIs deliberately not used / unsupported claims

- No general documented public API can reliably report that every third-party app is sharing/recording the screen. `ScreenCaptureKit` is for capture by the caller, not a global observer; permission must not be requested to approximate this feature.
- `CGPreflightScreenCaptureAccess` answers caller permission, not another app's sharing activity. `CGDisplayIsCaptured` is not a general screen-sharing detector.
- No researched public API guarantees exact global lock-screen or screen-saver state for this feature. Do not use `CGSSessionScreenIsLocked`, private CGS functions, private notification names, preferences/database scraping, process-name scans, or stringly typed undocumented session keys.
- Installed public accessibility headers expose `kAXFullScreenButtonAttribute`, not a documented `kAXFullScreenAttribute` state constant. Avoid assuming the raw `"AXFullScreen"` string is an officially supported interface. Native fullscreen can use public `currentSystemPresentationOptions` instead. Optional AX frame-size heuristics would require user authorization and still cannot identify all fullscreen cases; they add little value for v1.
- `AXIsProcessTrusted()` reads trust without prompting. Never use `AXIsProcessTrustedWithOptions` with `kAXTrustedCheckOptionPrompt: true` automatically. This feature can ship without requiring AX permission.
- No global DND/Focus reading is implemented by these APIs. Focus-status APIs involve different entitlements/platform availability/authorization and user status-sharing behavior; do not claim DND suppression in v1 unless separately researched and proven. Manual meeting mode handles the unobservable case.

### State, concurrency, cleanup recommendations

- Preserve distinct typed fields for camera, mirroring, external displays, fullscreen, frontmost rules, sleep/session, idle and unknown diagnostics. A boolean named `isPresenting` would conflate unrelated scenarios.
- Use event notifications/KVO for activity/display/camera plus low-frequency bounded polls. Sample the current snapshot just before transition to active break; no all-process scan is necessary.
- Observe on/forward to MainActor; gate callbacks with lifecycle generation or enabled/terminated state so an already queued callback cannot revive monitoring after shutdown.
- Maintain one scheduler/session. Cancel timers/tasks and invalidate KVO/notification subscriptions on disable and terminate. Closing windows must be synchronous in application termination handling; cleanup cannot depend on an async task getting another run-loop turn.
- Use monotonic elapsed time for live sessions. On sleep, long execution gaps, app relaunch, detector recovery or user resume, set a grace deadline instead of replaying missed timer events. Camera/meeting/mirroring suppression preserves remaining work, natural idle over threshold starts a new work interval; never queue multiple overdue breaks.
- Unknown signals must remain visible as degraded capability. Where an enabled detector fails in a way that affects presentation safety, withhold automatic overlays and offer manual pause; do not silently turn failure into a confirmed clear signal.

## Real-host probe evidence

Read-only Swift 6 probe executed successfully on 2026-11-12 (UTC approximately 10:31). Imports: AppKit, AVFoundation, CoreGraphics, ApplicationServices. It read metadata only; no session/input/output, `requestAccess`, lock, sleep, recording or display configuration request was made. No per-device names, bundle identifiers or user paths were persisted.

```text
cameraAuthorizationBefore=0 cameraAuthorizationAfter=0 cameraCount=2 cameraInUseCount=0
displayEnumerationFirst=0 second=0 onlineCount=1 screenCount=1 mirroredCount=0 externalCount=0 asleepCount=0
idleValueFinite=true idleNonnegative=true idleAtLeast180=false
frontmostAvailable=true frontmostBundleAvailable=true axTrusted=false
systemFullScreen=false systemHideMenuBar=false
```

`0` camera authorization is `.notDetermined`. Reading device-usage metadata did not change this value. CG error `0` is success. The current process had no AX authorization; the checked public signals still worked. A separate `currentSystemPresentationOptions` probe compiled and ran with Swift 6.

This evidence validates only the current non-active-camera, single built-in unmirrored display, awake/active input, non-fullscreen and AX-untrusted observations. It **does not** validate camera-use transitions, real meeting apps, actual display mirroring, hotplug, multi-display overlay placement, sleep/wake/lock transitions, or behavior on Intel/macOS 14.

Required honest integration matrix: read-only baseline PASS; native owned full-screen window + its public presentation transition can be tested in an isolated harness; real camera-use and hardware mirroring need available hardware/user-operated sessions; sleep/wake and lock tests must not be replaced by posting synthetic notifications. Record BLOCKED/not-run when a real prerequisite is unavailable. Do not change the user's display/session or start camera capture to manufacture these states.

## External references and SDK locations

Official documentation consulted (web JSON fetched where noted; remaining declarations verified in installed public headers):

- [NSWorkspace.frontmostApplication](https://developer.apple.com/documentation/appkit/nsworkspace/frontmostapplication) — web content retrieved.
- [NSWorkspace.didActivateApplicationNotification](https://developer.apple.com/documentation/appkit/nsworkspace/didactivateapplicationnotification) — `AppKit.framework/Headers/NSWorkspace.h:294`.
- [AVCaptureDevice.isInUseByAnotherApplication](https://developer.apple.com/documentation/avfoundation/avcapturedevice/isinusebyanotherapplication) — web retrieved; `AVFoundation.framework/Headers/AVCaptureDevice.h:316–323` documents KVO.
- [AVCaptureDevice.DiscoverySession](https://developer.apple.com/documentation/avfoundation/avcapturedevice/discoverysession) — public device types in `AVCaptureDevice.h:539–678`; authorization read/request distinction at `2171–2206`.
- [CGGetOnlineDisplayList](https://developer.apple.com/documentation/coregraphics/cggetonlinedisplaylist(_:_:_:)) — `CoreGraphics.framework/Headers/CGDirectDisplay.h:86–96` explains inclusion of non-drawable hardware mirrors.
- [CGDisplayIsInMirrorSet](https://developer.apple.com/documentation/coregraphics/cgdisplayisinmirrorset(_:)) and [CGDisplayMirrorsDisplay](https://developer.apple.com/documentation/coregraphics/cgdisplaymirrorsdisplay(_:)) — `CGDisplayConfiguration.h:300–332`; mirror web fetch failed with transport SSL error, header was authoritative fallback.
- [NSScreen.screens](https://developer.apple.com/documentation/appkit/nsscreen/screens) — web retrieved; primary vs active screen and no-cache guidance.
- [NSApplication.didChangeScreenParametersNotification](https://developer.apple.com/documentation/appkit/nsapplication/didchangescreenparametersnotification) — web retrieved; main-actor delivery.
- [NSApplication.currentSystemPresentationOptions](https://developer.apple.com/documentation/appkit/nsapplication/currentsystempresentationoptions) — web retrieved; current **active app** semantics and KVO. `NSApplication.h:332–338`; `.fullScreen` at `164–166`.
- [CGEventSource.secondsSinceLastEventType](https://developer.apple.com/documentation/coregraphics/cgeventsource/secondssincelasteventtype(_:eventtype:)) — web retrieved; `CGEventSource.h:136–143`, `CGEventTypes.h:480–491` for HID state / any event.
- [NSWorkspace.screensDidSleepNotification](https://developer.apple.com/documentation/appkit/nsworkspace/screensdidsleepnotification) — web retrieved; correct notification center requirement. Sleep/wake and session events are declared in `NSWorkspace.h:319–330`.
- [NSWindow.CollectionBehavior.fullScreenAuxiliary](https://developer.apple.com/documentation/appkit/nswindow/collectionbehavior-swift.struct/fullscreenauxiliary) — web retrieved; means same Space as a full-screen window, not a general detector and not mandatory for this overlay.
- `ApplicationServices.framework/Frameworks/HIServices.framework/Headers/AXUIElement.h:55–74` documents no-prompt trust inspection and prompt option; `AXAttributeConstants.h:896–907` declares fullscreen **button** only.

SDK paths above are relative to the active `xcrun --show-sdk-path`; no machine-specific absolute paths need to enter implementation or public build evidence.

## Related specs

- `.trellis/spec/mac-devpilot/native/index.md`: strict Swift 6, real evidence, one owner for Xcode project, tests own resources.
- `.trellis/spec/mac-devpilot/native/contracts.md`: no IO/actions in Views, no automatic service mutations, explicit runtime verification gaps.
- `.trellis/spec/mac-devpilot/native/lifecycle-settings.md`: retained settings presenter and isolated fixture requirements; installed application is not a test fixture.

## Caveats / Not Found

Some Apple web requests failed with SSL transport errors; declarations/comments were checked in the installed public SDK instead. No proof of universal third-party screen-sharing, precise screen-lock/screensaver, or DND detection was found or claimed. Source-compatible public APIs on macOS 14 still need real deployment-floor validation. Device enumeration without prompting was observed on this host, not asserted for every camera driver/OS combination.
