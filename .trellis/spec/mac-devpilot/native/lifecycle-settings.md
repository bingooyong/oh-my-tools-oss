# Known-service controls and native settings

## 1. Scope / Trigger

Applies to the user-requested Colima/dsh Start/Stop, reliable settings, login/service startup and visible-component preferences. ADR-007 deliberately scopes the dsh path to one known template; generic Runner/authenticated IPC and imported YAML lifecycle gates remain separate. The dsh Stop confirmation must remain clickable inside the menu-bar panel: on macOS 26 a separate alert window makes that panel order out before the button action runs.

## 2. Signatures

```swift
ColimaMaintaining.stop() async -> OperationOutcome
DshLifecycleManaging.start(configuration:) async -> DshOperationResult
DshLifecycleManaging.prepareStop(configuration:) async throws -> DshStopConfirmation
DshLifecycleManaging.stop(_:configuration:) async -> DshOperationResult
MaintenancePreferencesStore.saveDshConfiguration(workingDirectory:skipBuild:) throws
ServiceDashboardModel.runStartupActions(preferences:) async
LoginItemControlling.setEnabled(_ enabled: Bool) async throws
```

`DshLaunchConfiguration` contains only an absolute work directory and skip-build Boolean. A confirmation is display data backed by the controller's private expiring snapshot, not an untrusted permission object.

## 3. Contracts

- No general shell/executable/argv editor. The fixed tmux template uses multi-argument execution, a fixed `/usr/bin/env -i`, an allowlisted minimal environment, a validated known pnpm/Node installation, `run dev:web`, optional `--skip-build` and the derived absolute patch path. Clear `PNPM_HOME`; force `npm_config_verify_deps_before_run=false`, `COREPACK_ENABLE_NETWORK=0` and `COREPACK_ENABLE_DOWNLOAD_PROMPT=0`. Corepack must use an installed package manager, not download one during service startup. No patch/profile/log contents are read.
- Validate nested tools explicitly: granting the tmux client does not validate pnpm/Node operands automatically. Reject tmux separator/format syntax and control bytes in dynamic operands. Structured outer argv does not suppress tmux grammar.
- Tool discovery includes controlled Homebrew/system directories, user `.local/bin`, `Library/pnpm` and the newest 16 strict stable NVM versions from a bounded 256-entry scan. Do not use a login shell or inherit `PNPM_HOME`. Normalize directory URLs consistently with `ControlledEnvironment`.
- Before starting, require definitive session and port absence. Never attach to, replace or remove a competing session. Success requires independent new-pane/listener ancestry evidence.
- Start readiness must obtain a complete stable proof, not fail merely because the first observed listener precedes a stable final process snapshot. Pin the originally created pane, full server record and root PID/UID/parent/birth. Within the original deadline, only a private final-observation-change marker may request a fresh complete proof: after initial validation, group/socket changes or same-birth/UID/parent final-record changes excluding root/server; an auxiliary read failure requires independent proof of absence or same-birth zombie, excluding root/server/listeners. Initial policy failures for UID/ancestry/cwd/executable, unsafe layout, root/server/pane replacement and unexplained visibility/permission failures remain refusals. A failed listener read cannot use the auxiliary-exit exception. Check anchors on every attempt and before success; never repin, spawn again, extend the deadline, signal or clean up after retry. Stop and association verification remain fail-fast. A timeout or verification error does not prove the service stopped.
- Stop targets an exact detached, unlinked, single-window/single-pane session. Verify server/session/pane identifiers, UID, process start fingerprints, directory, foreground group and listener ancestry. A root shell may be valid only with the independently verified foreground service chain. Missing visibility is a refusal.
- Stop-only compatibility may recognize the existing standalone `@pnpm/exe` binary in either known HOME pnpm v11 store layout. Require a canonical nonsymlink native executable, strict version/hash path, matching bounded package metadata and binary/metadata stat fingerprints. Revalidate the proof before Stop; never add this compatibility path to launch candidates.
- Bind Stop confirmation to a short lifetime and exact snapshot; consume once, re-read immediately before action. Deliver one fixed C-c to the validated pane. No kill-server, process-group signals, discovered-PID batch termination or automatic force. Probe after the operation; surviving listener/pane is not successful Stop.
- Present that confirmation inside the `MenuBarExtra(.window)` panel. Do not use SwiftUI `.alert`, `.confirmationDialog`, `NSAlert`, or any second window for it. A click on the dimmed panel must leave the panel open and must not call `confirmDshStop`. Only the Cancel control calls `cancelDshStop()`; only the Stop control calls `confirmDshStop(configuration:)`. Show the verified session name, absolute directory, listener PIDs, and the 30-second expiry warning. The two controls are AppKit `NSButton`s titled `取消` and `停止服务`, with accessibility identifiers `devpilot.dsh.stopConfirm.cancel` and `devpilot.dsh.stopConfirm.confirm`. SwiftUI `Button` in this panel leaves `NSButton.title` empty, so a sheet-only or title-only search cannot see it.
- A failed launch without an associated listener remains unverified and is preserved; it must not be claimed stoppable by this controller.
- Tests use their own socket, directory and dynamic port. Read-only preparation against the user's existing service can validate eligibility, but automated tests never submit its confirmation.
- Settings use one retained native window controller; gear and Command-comma share the presenter. Order the window front, then use `NSApplication.activate(ignoringOtherApps: true)` only for the explicit Settings action; preserve accessory policy and reuse after close. On the verified host, cooperative `activate()` and `NSRunningApplication.activate` left the accessory window visible but inactive/non-key, while the explicit AppKit activation passed the real presenter harness. The installed SDK marks this method for future deprecation; keep warnings-as-errors and revisit when its supported replacement proves equivalent. Keep content testable with injected defaults/services.
- Login registration uses `SMAppService.mainApp` only on the user's explicit toggle. Show actual enabled/notRegistered/requiresApproval/notFound state and bounded errors; never treat a saved Boolean as system state. Do not test by registering real login items.
- Display preferences and service auto-start flags are independent. Both services display by default; auto-start defaults off. All-hidden keeps settings accessible. Editing preferences does not start or stop services. Auto-start is once per App instance, invokes the same validated lifecycle path and must survive unrelated menu query cancellation. A shared refresh task must publish its snapshot and clear its busy state before completing so startup awaiting a menu-owned query sees the result.
- Existing `devpilot.dsh.workingDirectory` migrates without silent loss. Invalid/unsupported execution preferences cannot substitute a fallback directory and auto-run. Explicit save repairs supported invalid settings; unknown versions stay preserved and inactive.
- Install at a stable `/Applications/MacDevPilot.app` or user Applications path, preserve a prior bundle for rollback, then launch after validation. Installation does not enable login or service auto-start.

## 4. Validation & Error Matrix

| Condition | Required result |
| --- | --- |
| Colima already in desired state | Idempotent success; no duplicate command |
| dsh session or port already present | No launch; typed conflict |
| First listener appears while final auxiliary/group/socket proof changes | Reacquire full stable proof within original deadline; one launch only |
| Verified auxiliary process definitely exits during final read | Start may reacquire; Stop still refuses changed proof |
| Root/server/pane replaced or native visibility failure without exit proof | Refuse; do not re-anchor or auto-clean |
| Final proof remains unstable until deadline | timedOut; preserve process, no false success |
| Invalid path, missing patch/tool, partial query | No launch; explicit actionable failure |
| Stop snapshot expired/changed/replayed | No C-c or cleanup |
| Stop confirmation hosted by SwiftUI `.alert` or another window | Menu panel orders out on click; Stop does not run |
| In-window Cancel (`取消`) | `pendingDshStop` clears; `stop` is not called |
| In-window Stop (`停止服务`) | `stop` runs once and the confirmation is consumed |
| Attached/shared/multiple panes, wrong UID/cwd/foreground/ancestry | Refuse Stop |
| C-c delivered but listener survives | stopIncomplete/timedOut; no force fallback |
| Login registration requires approval or throws | Show actual system status and guidance |
| Hidden components or settings saved | No implicit lifecycle operation |
| Unknown persisted execution version | Preserve raw values; disable startup |

## 5. Good / Base / Bad Cases

- Good: the user confirms a freshly verified dsh target; the App interrupts exactly its terminal and verifies shutdown.
- Base: launch preferences opt into the next App launch; already-running services are preserved.
- Bad: kill the process listening on 3080, assume same-name tmux means ownership, silently register a login item during installation, or present `.alert("停止 dsh？")` from the menu panel and treat a click that only dismisses the panel as a completed Stop.

## 6. Tests Required

Use injected providers for controls, preferences and login status; isolated defaults for persistence/corruption; unique-socket tmux fixtures for literal argv, clean environment, graceful interruption and unchanged sibling sessions. Verify duplicate/conflicting operations, stale confirmation, configuration changes and auto-start cancellation races. Compare physical directories with device/inode when validating Node cwd against Foundation URLs: macOS `/tmp` and `/private/tmp` string forms can differ after standardization. Bundle smoke must not launch the production App now that saved startup preferences can perform actions. Exercise the actual settings presenter in a separate fake-backed App: visible/key/nonzero frame, close/reopen/reuse. In that same fake app, after `prepareDshStop`, find `停止服务` and `取消` by `NSButton.title` in the menu window content, not only in `window.sheets`. `performClick` on Stop asserts exactly one `stop` call and a cleared confirmation; a later Cancel asserts the stop count stays at one. Automated harnesses must not drive `/Applications/MacDevPilot.app` or submit a real dsh confirmation. An explicitly user-authorized live-service acceptance is separate: record actual App actions and independent session/port/anonymous HTTP evidence without reading credentials or service output. The harness does not prove a live menu-bar hit test. Build both architectures/configurations, compile UITests, inspect light/dark settings/menu previews and validate the installed bundle.

## 7. Wrong vs Correct

Wrong: `.alert("停止 dsh？", isPresented:)` attached to the `MenuBarExtra` content. The alert window takes the click, the panel orders out, and `confirmDshStop` never runs.

Correct: draw the confirmation in that same panel. Cancel and Stop are `NSButton`s titled `取消` and `停止服务` in the panel's view tree.

Wrong: `tmux kill-session -t dshweb` immediately on Stop, based only on its name.

Correct: resolve stable identities, verify the foreground listener chain, request exact-target confirmation, revalidate, send one C-c, and independently observe shutdown.

Wrong: `UserDefaults.set(true, forKey: "launchAtLogin")` and show enabled even if the OS refused registration.

Correct: call the native login controller after the user toggles, then show its fresh `SMAppService.status`.


Start-readiness regressions must deterministically change final group/socket observations, remove an already-validated auxiliary process, deny native visibility without definite exit, replace root/server/pane identity, and keep observations unstable through the deadline. Assert a full proof before success, exactly one creation, zero cleanup, and unchanged Stop refusal. Exercise native disappearance checks with finite test-owned processes; do not infer OS behavior from mocks alone.
