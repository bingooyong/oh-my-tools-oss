# Research: DevPilot current native architecture

- Query: 生成 DevPilot 现状介绍，技术架构，语言，功能模块；核对当前 App/Core/Runner、存储和运行边界。
- Scope: internal; source inspection only. No build, process mutation, publication or private user configuration access.
- Date: 2026-11-28

## Findings

### Product and repository boundary

DevPilot current product is the native `apps/mac-devpilot` Xcode App plus a local Swift package and bundled Runner. It is independent of the same monorepo's `apps/web` Vue/TypeScript, `apps/desktop` Tauri/Rust and plugin SDK. Those languages/frameworks should not be listed as DevPilot's native UI implementation.

- `.trellis/spec/mac-devpilot/native/index.md:3` explicitly establishes this boundary.
- `apps/mac-devpilot/MacDevPilot.xcodeproj/project.pbxproj:74` registers App, Runner and UI-test targets; package path is `Packages/DevPilotCore` near the XCLocalSwiftPackageReference section.
- V2 nine-module platform remains a planning backlog, not current integrated product: `.trellis/tasks/11-14-oh-my-tools-v2-plan/prd.md:4`, `:19`, `:38`–`:42`. Agent Center, worktrees, project workspace, container module, Doctor, GitLab, Log Center, TLS and MCP/CLI roadmap cannot be reported as already shipped modules.

### Languages and frameworks

| Component | Verified implementation |
| --- | --- |
| App/UI and coordinator | Swift 6, SwiftUI, AppKit; Combine observable model bindings |
| Core | Swift 6 local SwiftPM library, Foundation, Darwin/POSIX, CryptoKit, actor/async-await concurrency |
| Runner | Swift executable that imports Core/Foundation; managed launch implementation uses Darwin socket/execve APIs from Swift |
| Smart Break platform adapters | AVFoundation, AppKit, CoreGraphics public API observations |
| Local/build/packaging verification | Bash and Python 3 scripts; GitHub Actions YAML |
| Configuration/records | YAML for service definitions; JSON envelopes/trust/ownership/audit; UserDefaults for UI/Smart Break preferences |
| C usage | Repository's `main.c` is a process **test fixture**, not the production Runner. Yams includes libyaml/CYaml as an indirect C dependency. |

Evidence:

- `apps/mac-devpilot/Packages/DevPilotCore/Package.swift:1` Swift tools6.0, `:6` macOS14 minimum, `:11`–`:17` pinned Yams6.2.2 and target dependency, `:18` C ProcessFixture test target.
- `apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ConfigurationCodec.swift:1`–`:3` imports CYaml/Foundation/Yams; `:17`–`:32` bounded YAML preflight plus typed decode/validation.
- `apps/mac-devpilot/Apps/MacDevPilot/SmartBreakDetectors.swift:1`–`:4` platform imports.
- Xcode project Debug/Release settings near `project.pbxproj:100` enforce Swift6, complete concurrency and warnings-as-errors, macOS14 deployment.
- Production App has no embedded WebView UI stack or remote API server in this inspected composition root; its HTTP request adapter is a loopback health client, not a backend.

### Composition and control flow

`MacDevPilotApp` builds a SwiftUI `MenuBarExtra`, with the app-owned `MaintenanceApplicationCoordinator` retaining service catalog, Ports, settings, login and Smart Break lifetimes. UI is a projection; runtime/OS effects belong to model/controller/adapter layers.

1. `ConfigRepository` reads and strictly validates the local YAML into a `ConfigSnapshot`.
2. `ServiceCatalogModel` (`@MainActor ObservableObject`) projects definitions, observations, busy/trust and confirmation state. It starts immutable-snapshot operations by stable service ID.
3. `LocalServiceCatalogRuntime` actor selects compiled Colima / exact legacy dsh / generic managed-tmux behavior.
4. Colima adapter executes controlled CLI requests; generic tmux starts an authenticated bundled Runner in the `devpilot-managed` socket and validates process/listener/health evidence.
5. Updated observations flow back through catalog model and Combine to service card/setting views.

Evidence:

- `apps/mac-devpilot/Apps/MacDevPilot/MacDevPilotApp.swift:9`–`:20` menu composition; `:83`–`:168` coordinator dependency wiring; `:172`–`:185` startup watcher/Smart Break lifetime and teardown.
- `apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ServiceCatalogModel.swift:6`–`:35` MainActor state; `:111`–`:117`2-second configuration watcher with **no probes/actions**; `:179`–`:191` visible service refresh using configuration seconds, default10.
- `apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/LocalServiceCatalogRuntime.swift:3` compiled drivers; `:47` configuration invalidation; `:84`–`:101` exact legacy recipe condition; `:104`–`:166` observe/start dispatch.
- `ServiceDashboardModel` still exists as a compatibility bridge for legacy dsh and Ports reservations, rather than the main production service catalog (`MacDevPilotApp.swift:103`–`:120`).

### Runner transport and process safety

Runner supports a fixed authenticated managed-launch request in addition to help/version. CLI carries request ID and exact private socket path; it does not carry arbitrary service executable/arguments as a shell command.

- `apps/mac-devpilot/Tools/DevPilotRunner/main.swift:10`–`:17` dispatches `.managedLaunch` to `ManagedRunner.run`.
- `apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/RunnerRequest.swift:14`–`:30` fixed parser, UUID and exact private socket path validation.
- `ManagedRunnerTransport.swift:64`–`:73` checks same user plus OS peer PID; `:158`–`:179` private0700 directory/0600 socket; `:222`–`:261` validates host executable, request/operation/service IDs, config digest, expiry, process stamp and recomputed launch plan, then ready/execute handshake.
- `ManagedRunnerTransport.swift:265`–`:290` opens only the configured private log and executes argv/env through `execve`; business log output stays out of IPC/diagnostic/audit.
- `ManagedTmuxController.swift:27` default `devpilot-managed` socket; `:71` start, `:113`/`:126` issue/consume authorization; `:378` stop; `:403` exact proven pane Ctrl-C. No general kill-by-port claim.
- `ProcessExecutor.swift:5`–`:50` policy-approved explicit executable and argument list, controlled environment, validation and cancellation; `ServiceContracts.swift:32`–`:50` CommandSpec type.
- `SafeProcessTerminator.swift:61`/`:177` uses SIGTERM only with positive checked PID; Ports control is gated by policy (`PortsPreferences.swift:82`).

Runner is a bundled same-user helper, not a privileged daemon/service. No root elevation or permanent global backend is needed by this design.

### Storage and state

| Data | Current boundary |
| --- | --- |
| Service definitions | `~/Library/Application Support/MacDevPilot/config.yaml` |
| Configuration backup | `config.previous.yaml` |
| Last-good display fallback | `config.last-good.yaml`; unavailable for operations when config read-only |
| Local execution-plan trust | `service-trust.json`; binds service definition/tool paths, not exportable approval |
| Managed runtime ownership/audit | `ManagedServices/` beneath same support directory |
| UI service choices | UserDefaults key `devpilot.services.preferences`, per stable service ID |
| Smart Break settings/history/pause | Separate UserDefaults JSON envelopes, bounded history |

- `MacDevPilotApp.swift:107`–`:115` support/runtime paths.
- `ConfigRepository.swift:22`–`:46` display fallback versus active snapshot and exact filenames; `:131`–`:145` save/import; `:154`–`:178` disabled/redacted template export; `:181`–`:198` trust approval and recheck.
- `ServiceCatalogPreferences.swift:40`/`:48` key and UserDefaults storage; `:140`–`:146` JSON envelope persistence.
- `SmartBreakPreferences.swift:4`–`:10` separate keys; `:35`–`:44` bounded200-entry history payload.
- No SQLite/PostgreSQL/database server is used by this current storage composition. Roadmap data proposals must not be presented as current storage.

### User-facing modules supported by architecture

- Menu tabs: Services / Ports / Break (`ServiceMenuView.swift:33`–`:53`).
- Settings panes: General / Services / Ports / Smart Break (`SettingsWindowController.swift:110`–`:115`).
- General/login: `SystemLoginItemController` uses `SMAppService.mainApp` (`SettingsWindowController.swift:6`–`:41`).
- Service web entry: pure configured-port/origin projection (`ServiceAccessInfo.swift:8`–`:25`); explicit `NSWorkspace` Chrome dispatch via `com.google.Chrome` (`ServiceBrowserController.swift:12`–`:22`), current snapshot/revision/conflict gating (`:34`–`:61`).
- Ports inventory: fixed `/usr/sbin/lsof` command (`LsofListenerScanner.swift:7`, `:55`); bounded actor query/cache with new-flight evidence for actions (`PortInventoryService.swift:3`–`:10`, `:40`–`:79`).
- Smart Break: process-owned scheduler/monitor and local store (`SmartBreakController.swift:25`–`:74`); one-second task only while monitoring (`:236`–`:265`); system metadata from AVFoundation/NSWorkspace/CoreGraphics (`SmartBreakDetectors.swift:42`, `:62`–`:91`, `:131`–`:143`). Public signal support is bounded; do not claim a global screen-sharing/DND detector.
- Health: `LoopbackHTTPProbe.swift:18`–`:39` accepts validated loopback requests, `:50`–`:65` ephemeral no-cookie/no-credential/no-proxy session, `:89` HEAD method. HTTP response alone does not establish service identity (`:3`).

## Files Found

- `Apps/MacDevPilot/MacDevPilotApp.swift` — composition root and app-owned lifetimes.
- `Apps/MacDevPilot/ServiceMenuView.swift`, `ServicesSettingsView.swift`, `PortsView.swift`, `SmartBreakViews.swift` — native module UI.
- `Apps/MacDevPilot/SettingsWindowController.swift` — AppKit window, settings routing and login item adapter.
- `Packages/DevPilotCore/Sources/DevPilotCore/ServiceCatalogModel.swift` — main observable service model.
- `LocalServiceCatalogRuntime.swift`, `ManagedTmuxController.swift`, `ColimaAdapter.swift` — service control drivers.
- `ManagedRunnerTransport.swift`, `RunnerRequest.swift`, `ProcessExecutor.swift` — authenticated structured launch/process boundary.
- `ConfigRepository.swift`, `ConfigRepositoryStorage.swift`, `ConfigurationCodec.swift`, preference stores — local validated storage.
- `Tools/DevPilotRunner/main.swift` — bundled Swift Runner entry point.
- `Packages/DevPilotCore/Tests/ProcessFixture/main.c` — test-only C child.
- `scripts/build-app.sh`, `package-release.py`, `verify.sh` — Bash/Python build, packaging and evidence entry points.

## External References

No external retrieval needed for these repo facts. Framework names/API usage are verified directly in current source; language/dependency/deployment versions in Package.swift/Xcode configuration. This research does not independently certify OS API behavior beyond current code.

## Related Specs

- `.trellis/spec/mac-devpilot/native/index.md`
- `.trellis/spec/mac-devpilot/native/contracts.md`
- `.trellis/spec/mac-devpilot/native/service-catalog.md`
- `.trellis/spec/mac-devpilot/native/tmux-authorization.md`
- `.trellis/spec/mac-devpilot/native/ports.md`
- `.trellis/spec/mac-devpilot/native/smart-break.md`
- `.trellis/spec/mac-devpilot/native/release.md`

## Caveats / Not Found

- `apps/mac-devpilot/README.md:3` is stale: claims Runner onlyhelp/version and generic lifecycle/Ports termination/YAML persistence remain future. Current sources implement these; README must not drive overview assertions. Its early scaffold acceptance phrasing and “not ready for external distribution” also need current-state wording rather than being copied verbatim.
- `Tools/DevPilotRunner/main.swift:4` still has an internal `--version` string0.1.0 while App Info.plist is0.1.1/build2. This is a metadata discrepancy, not evidence that installed App is0.1.0. No code edited by this research.
- Current container implementation is Colima profile lifecycle; do not infer a Docker Fleet or full container inventory module from it.
- Current native architecture has no integrated Agent Center/worktree/GitLab/TLS/MCP backend; V2 descriptions remain plans.
- Research did not read private user configuration, launch a browser/service, run tests, rebuild or publish. Validation status should be sourced from existing exact release/feature evidence, not inferred from source inspection.
