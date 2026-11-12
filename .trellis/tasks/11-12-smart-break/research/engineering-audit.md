# Research: Smart Break engineering integration audit (WP0)

- Query: Where should Smart Break integrate into the existing DevPilot, and which existing test/build/lifecycle boundaries must remain intact?
- Scope: internal; read-only source/spec audit, no product execution or service action
- Date: 2026-11-12

## Findings

### Existing product and lifecycle

The requested product is the existing `apps/mac-devpilot` Swift 6 / SwiftUI / AppKit application, deployment target macOS 14. It is independent of the repository's Vue/Tauri ToolDock app. `Info.plist` sets `LSUIElement=true`, display name DevPilot and bundle identifier supplied by the existing Xcode target. No new product target, helper, LaunchAgent or LaunchDaemon is needed for Smart Break.

- `Apps/MacDevPilot/MacDevPilotApp.swift:5`: existing SwiftUI App and `MenuBarExtra(.window)` entry. Label is an 18pt template asset with no visible name. Preserve that identity.
- `MacDevPilotApp.swift:32`: `DevPilotAppDelegate` owns one `MaintenanceApplicationCoordinator`. Launch calls startup; activation refreshes login status; reopen presents Settings. There is currently no `applicationWillTerminate` callback.
- `MacDevPilotApp.swift:52`: coordinator retains preferences, dashboard/catalog, Ports model, login and Settings controller. `runStartupActions()` at line 135 retains a catalog startup Task and a configuration-watch Task, independent of menu visibility.
- `ServiceMenuView.swift:213`: Quit invokes `NSApplication.shared.terminate(nil)`. A delegate termination callback will cover this and ordinary app termination. Smart Break shutdown must be idempotent and synchronous on MainActor before any later queued event can open a window.

Recommended seam: add one app-owned Smart Break lifecycle/controller object to this coordinator; call its start once at app launch and shutdown from `applicationWillTerminate`. Keep its timers/observers/overlay ownership inside the module. Do not couple Smart Break start/stop to opening or closing the popover.

### Menu and Settings

- `ServiceMenuView.swift:7`: native menu uses an observed `ServiceCatalogModel`, optional Ports model and settings callback. It currently has Services/Ports tabs (line 27; enum line 232), widths 370/400pt, in-panel action confirmation and an explicit footer Quit.
- `ServiceMenuView.swift:63`: service polling is tied to actual menu visibility; a background Smart Break scheduler cannot use this `.task` because dismissal cancels it.
- `ServiceMenuView.swift:234`: `MenuWindowVisibility` observes AppKit window visibility and tears observers down. It is an existing useful pattern for retained SwiftUI content; not a whole-app lifecycle owner.
- `SettingsWindowController.swift:46`: one retained native settings window shared by menu gear and Command-comma. `showSettings()` at line 66 reuses an 800×680pt nonreleased window, hosts `SettingsView`, orders it front and explicitly activates only for this user action.
- `SettingsWindowController.swift:92`: `SettingsPane` contains General/Services/Ports. Add the Smart Break pane in this enum, pane switch at line 155, footer switch, segmented selector width and header description. Preserve existing service editor and Ports recovery overlay behavior.
- `SettingsWindowController.swift:108`: injected model constructor supports the isolated harness; new dependencies should also be injectable, preferably optional for existing harness callers or explicitly supplied by updated harnesses.

Recommended presentation: a compact Smart Break status/control section or tab in the existing menu and a fourth Settings pane. Pause status should not introduce visible text into the system menu-bar item. A module subview may observe its own model so scheduler ticks do not redraw the entire catalog unnecessarily.

### Persistence and compatibility

- `Packages/DevPilotCore/Sources/DevPilotCore/MaintenancePreferences.swift:29`: MainActor ObservableObject store with injected UserDefaults; legacy known-service settings are separate from generic service configuration.
- `PortsPreferences.swift:96`: versioned bounded Data preference store, `@Published` validated values, raw corrupt/future value preservation, explicit recovery, write/readback verification and revision checking. This provides a suitable behavioral pattern without sharing the Ports storage key or schema.
- `ServiceCatalogPreferences.swift:39`: MainActor observable store uses `devpilot.services.preferences`; missing preferences never opt into startup and future/corrupt envelopes stay preserved and read-only.
- `ConfigurationModels.swift:21`: service YAML `GlobalSettings` has service/process policy keys. Its decoder rejects unknown fields (line 57). `ConfigRepository` owns service configuration/trust safety. Smart Break does not belong in `services[]` and should not modify service trust or auto-start migration.

Recommended seam: independent versioned `SmartBreakSettings` plus local history store in DevPilotCore, using injected UserDefaults in the same existing application preference domain. Missing data yields disabled defaults; invalid/future data must not enable scheduling or destroy raw values. Explicit recovery can preserve a bounded backup. Keep active break sessions and elapsed work transient; only settings and bounded completed/interrupted history persist, so relaunch starts fresh. A dedicated JSON import/export can be considered later; service YAML changes are not necessary to satisfy native configuration integration.

### Window and display management

Source search found no existing `NSScreen`, display-mirror detector, fullscreen overlay or camera/idle detector in production App/Core. Existing native window code is only Settings and menu visibility. Therefore there is no reusable multi-display manager to extend.

Recommended new `BreakOverlayCoordinator` should own a bounded set of `NSWindow` instances, reuse one active session ID, default to the actual main display and reconcile screens on display-change notifications. Use a borderless window sized to the target screen with ordinary AppKit level/collection behavior. Avoid native fullscreen-space transitions if they would move the user between Spaces. Never raise to screen-saver/security levels or use presentation options that disable switching/Force Quit. Emergency exit and ordinary Quit remain available regardless of force/early-finish preferences. Mirror detection must be checked before presenting and on layout changes. Public API capability decisions and limitations need the separate platform research; current code provides no evidence that lock/fullscreen/sharing detection already exists.

### Code registration and interfaces

SPM Core/test sources are auto-discovered under their target directories (`Package.swift:17–19`); no manifest update is needed for ordinary new Core/test `.swift` files. No new runtime dependency is needed.

App sources are manually enumerated in `MacDevPilot.xcodeproj/project.pbxproj`: PBXBuildFile lines 8–21, PBXFileReference 28–42, group line 56 and Sources phase line 81. Every new App `.swift` file must be registered in all required locations. Project-level settings enforce Swift 6, complete concurrency and warnings as errors (lines 92–99). One owner should handle this shared project file and any Package.swift edits.

Suggested responsibilities for parallel implementation (interfaces must be frozen first):

| Owner | Files / responsibility |
| --- | --- |
| Core scheduler/settings | New Core Smart Break models, settings store/codec, history, deterministic scheduler/pause reducer and focused tests |
| Native runtime/detectors | New App detector/lifecycle/overlay files, public API observations and owned native verification harness |
| UI/integration | New settings/menu/overlay views; existing App, menu and Settings wiring; sole owner of Xcode project and harness source lists |

Keep public data types and injected contracts in Core; keep NSWorkspace/AVFoundation/NSWindow observation and IO behind app-side adapters. MainActor serializes UI transitions; pure reducer tests should drive explicit elapsed times/signals without sleeping 60 minutes. Unknown detector state must remain typed/visible and must not silently be converted to “safe to show”.

### Existing testing and safe native verification

- Core uses Swift Testing (`MaintenancePreferencesTests.swift:1–13`) with a fresh UUID UserDefaults suite and cleanup. Baseline handoff reports 462 tests/44 suites; that is historical evidence, not a new test result for Smart Break.
- `scripts/verify.sh:19`: full Core command is `swift test --package-path apps/mac-devpilot/Packages/DevPilotCore -Xswiftc -warnings-as-errors --no-parallel` (run from repo root with adjusted path). Scope new tests first, then existing Core regression suite. Root should serialize Swift/Xcode build commands to avoid competing build caches.
- `Tests/UITests/MacDevPilotUITests.swift:5` deliberately fails if run: production startup may act on real services. It is currently compile-only. `verify-native-ui.sh` cannot be cited as a passing native UI suite without replacing that unsafe target with a genuinely isolated test app.
- `scripts/verify-settings-window.py:19` compiles production views and `NativeSettingsHarness.swift` into a separate signed accessory app, linking an already-built Core Debug static library. Sources are explicitly listed at lines 51–57; new view references require adding corresponding source files to this list.
- `Tests/NativeSettingsHarness/NativeSettingsHarness.swift:55`: own NSApplication runtime, finite timeout, fake catalog/login, unique settings domain and private temporary repository. It exercises real retained Settings windows, buttons, focus/close/reopen plus screenshots; no live installed App or services. The production coordinator must not be instantiated by a harness because it constructs real service runtime and startup behavior.
- `scripts/record-command.py:15`: existing command evidence records UTC, elapsed time, tool argv, OS/arch, exit code, hashes and tail. Raw output may include absolute local paths; store raw logs under ignored build directories and sanitize publishable summaries, particularly after the preceding sensitive-data audit.

Recommended Smart Break native harness: compile the production module plus an owned harness entrypoint, isolated defaults, fake service models (or no service model if module-only). Run real AppKit overlay/Settings window lifecycle and platform detectors in that process; query real frontmost app, screen layout/mirroring and camera availability without capturing media. Exercise ordinary exit/relaunch and verify no windows/tasks survive. Record actual capability values and classify camera-in-use, physical mirror/extended-screen, sleep/lock and denied-permission scenarios separately as PASS/FAIL/BLOCKED/N/A. A mock signal proves reducer behavior only, not OS detection. Keep automatic tests unable to modify the installed user's services or login registration.

### Builds and delivery

- `scripts/build-app.sh:27`: universal Debug/Release Xcode build, embedded existing Runner, local ad-hoc signing and strict signature check; output `apps/mac-devpilot/build/MacDevPilot.app`. It preserves a prior local build, not the installed App.
- `scripts/verify.sh:23`: full matrix covers Debug/Release × arm64/x86_64. Compiling x86_64 is not real Intel runtime verification.
- `scripts/package-release.py:127`: packages an existing bundle into a unique empty output directory. Omit `--tag` for a local candidate; tag publication requires a clean exact tag. It checks source/bundle version, signature, universal App/Runner, helper refusal and read-only DMG payload hashes.
- `package-release.py:21`: four-document allowlist currently includes INSTALL, SERVICE-CATALOG, AI service prompt and YAML. A Smart Break usage document needs deliberate allowlist/spec changes if it is to ship inside the DMG; otherwise include its instructions in INSTALL and ship separate source docs. Do not implicitly include research, raw logs, user configuration/history or runtime state.
- `package-release.py:208`: local provenance explicitly records sourceDirty, commit, signature and no-App-launch checks. Existing Release version/tag is immutable; a new local candidate can be delivered without uploading/replacing existing GitHub assets.

## Related specs

- `.trellis/spec/mac-devpilot/native/index.md`: package scope, tests, one owner for shared project files.
- `.trellis/spec/mac-devpilot/native/contracts.md`: no IO/services in views, source registration, real evidence, icon-only menu identity.
- `.trellis/spec/mac-devpilot/native/lifecycle-settings.md`: retained settings, injected harness, no production App/service tests.
- `.trellis/spec/mac-devpilot/native/service-catalog.md`: preserve catalog configuration/trust and generic service controls.
- `.trellis/spec/mac-devpilot/native/release.md`: local build/package versus external publication, payload allowlist, ad-hoc disclosure.

## External references / versions

No external API behavior was assumed or researched in this internal slice. Source establishes Swift language mode 6 and macOS deployment target 14. Public API availability, lock/fullscreen/camera limitations and comparisons to Stretchly/Entracte/ZenBreak belong to the separate platform research deliverable.

## Caveats / Not Found

- No existing Smart Break scheduler, overlay, camera observer, display mirror monitor, idle detector or related tests were found.
- Existing coordinator has no explicit exit cleanup; module shutdown needs a new termination hook and idempotent stop, not reliance on view `onDisappear` or process exit alone.
- Existing user App must not be automated for tests. Starting the production coordinator may run saved service autostart settings.
- Historical evidence includes private `CGSSessionScreenIsLocked` diagnostics; do not copy that into this feature, whose requirement forbids private API/undocumented keys.
- Native XCTest UI runner currently intentionally fails; harness tests must be independently named and cannot be claimed as that target passing.
- Physical display mirror, an actual camera-using call, system sleep and optional permission denial cannot be proven solely by pure reducer mocks or compilation. Record actual unexercised conditions explicitly.
- This research made no source/configuration changes and ran no app/service/build/test commands.
