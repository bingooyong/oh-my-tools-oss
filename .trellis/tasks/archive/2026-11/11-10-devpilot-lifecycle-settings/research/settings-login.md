# Research: Settings window, login startup and component preferences

- Query: Fix the inaccessible settings entry in this accessory menu-bar app, add user-controlled login/service startup and visible components, and install a stable local app without touching live services during verification.
- Scope: mixed (repository + Apple documentation + macOS 27.2 SDK headers; deployment target macOS 14)
- Date: 2026-11-10

## Findings

### Current files and confirmed behavior

| File | Finding |
| --- | --- |
| `apps/mac-devpilot/Apps/MacDevPilot/MacDevPilotApp.swift:7` | Root App owns only the dashboard. The only settings presentation is the `Settings` scene at line 20 and `SettingsLink` at line 60. No retained window controller or explicit activation exists. |
| `apps/mac-devpilot/Apps/MacDevPilot/MacDevPilotApp.swift:488` | `SettingsView` accepts an isolated `UserDefaults` suite and currently persists only `devpilot.dsh.workingDirectory` (line 495). Keep this key for compatibility. |
| `apps/mac-devpilot/Apps/MacDevPilot/MacDevPilotApp.swift:26` | `ServiceMenuView` is already internal and accepts an injected model; add a settings-opening closure here instead of execution/window creation in the view. |
| `apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ServiceDashboardModel.swift:35` | Polling belongs to visible menu tasks. Startup automation must not attach to this task: it would run on every menu open. |
| `apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ServiceDashboardModel.swift:47` | Refresh currently queries both components. If display preferences also filter polling, pass the selected component set to the model; hiding must not stop services or cancel an explicit operation. |
| `apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ConfigurationModels.swift:21` | Existing YAML `GlobalSettings.launchAtLogin` defaults false, but the current app has no repository wiring for these settings. Do not silently make imported YAML grant OS registration or service execution. |
| `apps/mac-devpilot/Apps/MacDevPilot/Info.plist:26` | `LSUIElement=true`; preserve accessory mode and image-only menu label. A settings window does not require switching to regular activation policy or adding a Dock icon. |
| `apps/mac-devpilot/Tests/UITests/MacDevPilotUITests.swift:10` | Current UI test refuses to drive an already-running App, then clicks the gear (line 68). It is compiled, but earlier native menu hit-testing failed; it does not prove Settings works. |
| `apps/mac-devpilot/MacDevPilot.xcodeproj/project.pbxproj:72` | The App Sources phase currently includes only `MacDevPilotApp.swift`. New App source files require explicit PBX references/build membership. Core SwiftPM sources are discovered automatically. |
| `apps/mac-devpilot/scripts/build-app.sh:33` | Existing packager creates an ad-hoc signature and replaces `build/MacDevPilot.app`; it does not install into Applications. Keep isolated package/build checks; install only after verification. |

### Settings presentation: minimal reliable change

Apple documents `SettingsLink` as opening/fronting the settings scene. The source has the expected scene, so the exact OS/framework cause of the user-reported failure is **not proven** by static inspection. It may involve accessory activation/focus or scene routing; do not label it conclusively as a permissions issue.

Replace the gear's scene-dependent link with a normal `Button` invoking an injected `@MainActor` presenter. A retained `SettingsWindowController` owns a lazily created `NSWindow` with `NSHostingView(rootView: SettingsView(...))`:

```swift
@MainActor
func showSettings() {
  // Create once: titled + closable + miniaturizable, retained by its controller.
  // On later openings reuse the same window; preserve user edits and position.
  NSApp.activate()                 // macOS 14 API; activation is requested, not guaranteed.
  controller.showWindow(nil)
  controller.window?.makeKeyAndOrderFront(nil)
}
```

- Retain the controller in the App/application coordinator, not a temporary button closure.
- `NSWindowController.window` setter makes the window non-releasing on close (SDK header line 99). Explicit `isReleasedWhenClosed=false` is also understandable if using a direct retained window rather than a controller.
- Use a titled standard window; `hidesOnDeactivate=false`, stable identifier/title, safe content size and a scroll container if the form grows.
- Do not use undocumented selectors (`showPreferencesWindow:`), AppleScript, activation-policy toggling, or timing sleeps as the presentation mechanism.
- Keep Command-comma wired to the same action. `NSApp.activate()` is available at the minimum macOS 14 target; the older `activate(ignoringOtherApps:)` is marked for future deprecation in the installed SDK.
- Consider removing the unused SwiftUI `Settings` scene to avoid two distinct settings windows. Keep one presentation owner.

### Login startup: native supported API

Use `import ServiceManagement` and `SMAppService.mainApp`, not a LoginItem helper and not handwritten LaunchAgents.

Official/SDK behavior:

- `SMAppService` and `.mainApp` are available since macOS 13, within this app's macOS 14 minimum.
- Apps using this API must be code signed. Invalid signatures produce `kSMErrorInvalidSignature` (SDK `SMAppService.h:49,168`). Current ad-hoc signing is code signing, but this research does **not** establish that every host/policy will accept the local signature; handle failures truthfully.
- `try SMAppService.mainApp.register()` makes the **main App** launch on subsequent logins. The immediate-launch behavior documented for helper login items/LaunchAgents is not the main-App behavior (`SMAppService.h:150`).
- Unregistering the **main App** leaves it running and prevents future login launches (`SMAppService.h:191,220`). It must not stop Colima/dsh.
- Registration may return `kSMErrorAlreadyRegistered`; unregistering an absent job may return `kSMErrorJobNotFound`. Re-read status to treat already-desired state idempotently instead of repeatedly toggling.
- `status`: `.notRegistered`, `.enabled`, `.requiresApproval`, `.notFound`. `.requiresApproval` means registered but not eligible until the user approves in System Settings; this includes revoked consent. Do not show it as successful enabled state.
- `SMAppService.openSystemSettingsLoginItems()` opens the correct panel. Present an explicit “打开登录项设置” action for approval/revocation; do not automatically redirect on every launch.
- SDK includes both throwing synchronous unregister and asynchronous completion-handler form. Prefer a single serialized UI operation and re-read actual state after completion; do not race register against pending unregister.
- `SMAppServiceErrorDomain` is only available since macOS 15 in the installed header; do not reference it unguarded at macOS 14 deployment. Map known error codes with the general `NSError` domain/code or present bounded generic diagnostics.

Recommended model boundary:

```swift
// Names illustrative; freeze with other owners before coding.
enum LoginItemStatus { case notRegistered, enabled, requiresApproval, notFound }
@MainActor protocol LoginItemControlling {
  var status: LoginItemStatus { get }
  func setEnabled(_ enabled: Bool) async throws
  func openSystemSettings()
}
```

Use a real ServiceManagement adapter in native/App code and injected fake in unit/UI verification. Model exposes `status`, `isUpdating`, and user-facing error. Refresh on settings opening and application activation because the user may change status in System Settings. Disable repeated toggle submissions while updating. The switch state comes from actual service status; never persist a Boolean and present it as the OS truth after registration failure. Initialization/status refresh must not register or unregister anything.

### Preferences and startup sequencing

Use one shared `@MainActor ObservableObject` preference store, with injected `UserDefaults` and explicit defaults. Reuse the existing workdir key. Recommended additional values:

- Show Colima: true; show dsh: true.
- Start Colima when DevPilot launches: false.
- Start dsh when DevPilot launches: false.
- dsh workdir and skip-build choice from validated input, preserving the existing recipe.
- Login startup is actual ServiceManagement status, separate from the service auto-start preferences.

Use labels that describe actual behavior: “登录后启动 DevPilot” and per-service “DevPilot 启动时自动启动”. Enabling a service preference need not immediately start the service; keep the immediate manual Start action explicit. Hiding a component changes presentation/polling only, never stops it or implicitly disables its separate auto-start preference. If both are hidden, retain the header/settings control and show a small empty state with “选择显示组件”.

At app startup, an application coordinator runs a once-only startup pass after preferences/config validation. For each enabled service, call the same lifecycle service used by the button; that service preflights and skips an already-running instance. Do not tie startup to menu `onAppear` or window visibility; menu opens/reopens must not cause service starts. A retained explicit operation continues if the user hides a component or closes the menu. No automatic stop on App exit.

For corrupted/unsupported execution configuration, show a usable settings window and do not auto-start. Nonexecuting display preferences can safely have defaults, but do not use a parser fallback as implicit approval to run a substituted dsh command.

### Installation and registration

SDK's explicit `/Applications` recommendation at `SMAppService.h:129` concerns **LaunchDaemons** needing pre-login accessibility, not `.mainApp` login items. Do not assert an undocumented hard requirement for `.mainApp` or add a privileged daemon solely for login startup.

Still install this local desktop App at a stable user-visible location before enabling registration: `/Applications/MacDevPilot.app` if writable, otherwise `~/Applications/MacDevPilot.app`. This avoids registering an ephemeral timestamped build path and addresses the user's installation request. Keep bundle ID `com.bingooyong.mac-devpilot`, verify both architectures/helper/notices/signature, preserve an existing installation for rollback, then launch the installed copy. Register only when the user flips the login toggle in that installed App; “supports auto-start” does not authorize silently enabling it during tests or installation.

No root, launchd plist, login helper, new entitlement, or dependency is needed for `.mainApp`. Do not remove quarantine or change Gatekeeper settings as routine installation.

### Verification without touching live App PID 4754

1. Core/model tests with isolated defaults and fake `LoginItemControlling`: defaults; persistence/relaunch; component selection independence; both hidden; toggling busy/idempotence/error; status externally changes to requiresApproval; constructor causes zero register calls; startup pass runs once and honors opt-ins.
2. Test a real retained `SettingsWindowController` in a separate **test-owned application harness** with distinct bundle ID, fake services and isolated defaults. Invoke exactly the presenter used by the gear; pump the run loop, verify `window.isVisible`, nonzero frame, content/accessibility identifier; close and reopen; assert one reused window and retained settings state. This verifies real window presentation, not just offline pixels, and does not require scripting/AX access to the live app.
3. A harness that orders out instead of fronting can cover lifecycle but does not prove foreground usability. Record that distinction. Actual key/active status is asynchronous, so wait for conditions with a short bound rather than asserting immediately after `activate()`.
4. Extend XCTest native menu/Settings test for login/display controls, but do not run its current launch path while the user's matching bundle is alive. The existing guard intentionally refuses this.
5. Do not register/unregister the real login item for automated verification. A fake adapter proves UI behavior; actual OS registration is exercised only by the user's explicit toggle, with resulting `SMAppService.status` and actionable failure shown.
6. Build Debug/Release arm64/x86_64 and compile the UI target. Only after verification perform requested installation/local upgrade, preserving rollback. Run startup smoke on the installed copy without altering service startup preferences.

## External references (retrieved 2026-11-10)

- Apple `SMAppService`: https://developer.apple.com/documentation/servicemanagement/smappservice
- Apple `mainApp`: https://developer.apple.com/documentation/servicemanagement/smappservice/mainapp
- Apple `register()`: https://developer.apple.com/documentation/servicemanagement/smappservice/register()
- Apple `unregister()`: https://developer.apple.com/documentation/servicemanagement/smappservice/unregister()
- Apple status enum: https://developer.apple.com/documentation/servicemanagement/smappservice/status-swift.enum
- Apple login settings action: https://developer.apple.com/documentation/servicemanagement/smappservice/opensystemsettingsloginitems()
- Apple `SettingsLink`: https://developer.apple.com/documentation/swiftui/settingslink
- Apple `OpenSettingsAction`: https://developer.apple.com/documentation/swiftui/opensettingsaction
- Apple `NSApplication.activate()`: https://developer.apple.com/documentation/appkit/nsapplication/activate()
- Official DocC JSON for those pages was fetched from `https://developer.apple.com/tutorials/data/documentation/...json` and read without running product code.
- Installed SDK: `/Applications/Xcode.app/Contents/Developer/Platforms/MacOSX.platform/Developer/SDKs/MacOSX.sdk/System/Library/Frameworks/ServiceManagement.framework/Headers/SMAppService.h` (macOS 27.2 SDK, Xcode 27.2); companion `SMErrors.h`.
- AppKit SDK: `NSApplication.h:220–236` (activation semantics), `NSWindow.h:393,422–439` (retention/fronting/visibility), `NSWindowController.h:97–99,122` (window ownership/show).

## Related specs

- `.trellis/spec/mac-devpilot/native/contracts.md`: native no-execution-in-Views boundary; product gaps must stay explicit.
- `.trellis/spec/mac-devpilot/native/maintenance.md`: pure-icon menu, visible polling, Combine observation, independent external dsh evidence.
- `.trellis/spec/mac-devpilot/native/processes.md`: known tools, controlled environment and no real services in automated tests.
- `docs/mac-devpilot/Mac-DevPilot-PRD-SDD-V1.0.md:391`: login registration only after user explicitly enables; default off, errors with guidance.
- `.trellis/tasks/11-09-dp-07-swiftui/design.md`: login integration was previously P1; the latest user request now explicitly brings this feature into scope.

## Caveats / Not Found

- No live menu/Settings interaction or OS login registration was performed. The exact SettingsLink failure cause remains unconfirmed; the recommended presenter makes ownership and visibility explicit and testable.
- No official source retrieved here establishes that ad-hoc signing is always accepted for `.mainApp` registration. Do not promise login success independent of OS status; surface invalid-signature/approval failures.
- No main-App-specific requirement to live exactly in `/Applications` was found; stable install there (or user Applications) is an operational recommendation.
- `SMAppService.status.json` DocC path returned 404; the status enum page and official installed header supplied the status semantics.
- This research writes only this task's research document. It did not create product files, alter preferences, register login items, launch apps or inspect business logs/tokens.


## Implementation validation update (2026-11-10)

The initial cooperative activation recommendation was insufficient on this host. The separate accessory App opened a real visible settings window, but `activate()` left `isActive=false` and `isKeyWindow=false`, both for direct execution and LaunchServices. The session was unlocked/on-console. `NSRunningApplication.activate(options: [.activateAllWindows])` returned false. The installed SDK's documented `NSApplication.activate(ignoringOtherApps: true)` after ordering the window front passed the strict test, including close/reopen/reuse and native Stop/Cancel buttons. The production presenter now uses that explicit action; the final harness contains no activation assistance of its own. This changes neither activation policy nor the Dock. SDK deprecation is future-only; Swift 6 warnings-as-errors remains enabled. LaunchServices completion is checked through a fresh run report, because `open -W` does not forward the child exit code.
