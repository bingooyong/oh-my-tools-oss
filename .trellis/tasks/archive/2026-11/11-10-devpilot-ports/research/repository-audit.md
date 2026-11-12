# Research: DevPilot Ports repository audit and reuse decisions

- Query: Which real native modules, contracts, service-control paths, persistence and verification surfaces should the Ports plan reuse, and which assumptions in the supplied PRD/SDD do not match the repository?
- Scope: internal; source/spec/test inspection only
- Date: 2026-11-10
- Source requirement: `research/source-prd-sdd-v1.0.md` in this task
- Inspection boundary: no builds/tests, live process scans, command-line collection, service actions, preference writes, installation, or git operations were performed. Only this research file was written.

## Findings

### 1. Actual package and build boundaries

| File / anchor | Confirmed fact | Planning consequence |
| --- | --- | --- |
| `apps/mac-devpilot/Packages/DevPilotCore/Package.swift:1` | Swift tools 6.0, macOS 14 minimum; a local `DevPilotCore` library, `ProcessFixture` executable and `DevPilotCoreTests` target. Yams is the only declared external dependency, pinned to a revision at line 13. | Ports belongs to this native package, not the repository's Vue/Tauri app. No dependency addition is needed merely to run lsof or read libproc metadata. |
| `apps/mac-devpilot/MacDevPilot.xcodeproj/project.pbxproj:86` | App uses macOS 14, Swift 6, complete strict concurrency and warnings-as-errors. Debug/Release targets share these policies. | New code must compile for both arm64 and x86_64 without suppressing concurrency diagnostics. |
| `apps/mac-devpilot/MacDevPilot.xcodeproj/project.pbxproj:75` | App source membership explicitly lists `MacDevPilotApp.swift`, `ServiceMenuView.swift`, `SettingsWindowController.swift`. | A new Ports App view needs Xcode file/build membership; Core source discovery is SwiftPM-owned. Keep one owner of the project file. |
| `apps/mac-devpilot/Apps/MacDevPilot/MacDevPilotApp.swift:10` | The native scene is `MenuBarExtra(.window)`, with an image-only hammer label at line 16. | Preserve icon-only menu-bar presentation. Existing service body can become one tab of a shared menu root. |
| `apps/mac-devpilot/Apps/MacDevPilot/MacDevPilotApp.swift:51` | `MaintenanceApplicationCoordinator` owns shared preferences, dashboard, login model and retained settings controller. | This is the composition seam for one Ports inventory/service instance shared by menu and service consumers. Do not create independent scanners per view. |

The inspected source layout is `Packages/DevPilotCore/Sources/DevPilotCore/`, not the future `Sources/Infrastructure/` or `Sources/Security/` paths shown in the old DP-06 draft. Package tests live in `Packages/DevPilotCore/Tests/DevPilotCoreTests/`; native App harnesses live under `Tests/`.

### 2. Existing contracts: reuse rather than duplicate names

| Existing contract | Anchor | What it already means | Gap for Ports |
| --- | --- | --- | --- |
| `ProcessExecuting`, `CommandSpec`, `ProcessOutput` | `ServiceContracts.swift:32`, `:60`, `:92` in Core | Structured executable/argv/cwd/environment delta, timeout, output cap; separate exit/timeout/cancel, truncation, cleanup-pending and incomplete-output evidence. | Use directly for lsof and any selected detail query. A plain throwing `[ListeningSocket]` return cannot carry all required partial/failure information. |
| `ProcessIdentity` | `ServiceContracts.swift:97` | Complete fingerprint with nonoptional PID, UID, start `Date`, executable URL, optional cwd. Missing visibility is absence of a complete fingerprint. | The source document's same-name type with optional UID/start/executable would collide and weaken the existing invariant. Retain this type; represent partial metadata separately. Exact OS seconds/microseconds may be held in a stronger internal stamp rather than round-tripping through display dates. |
| `PortListener` | `ServiceContracts.swift:115` | PID, file descriptor, address, port and optional complete identity; Codable/Hashable. | Missing explicit address family/protocol/command name. Extend compatibly or add an inventory-specific socket wrapper with an adapter back to `PortListener`; do not silently drop FD detail. |
| `PortInspection`, `PortInspecting` | `ServiceContracts.swift:133`, `:144` | Listener array plus optional typed error; `isComplete` currently means `error == nil`. | Useful compatibility boundary, but cannot yet express scan generation, stale data, warnings, scan duration, visibility scope, or multiple structured partial reasons. Distinguish successful visible-scope enumeration from omniscient system coverage. |
| `IdentityProviding` | `ServiceContracts.swift:148` | Asynchronous complete identity provider consumed by launch authorization. | There is no production conformance in the inspected package; test `IdentityFixture` is not a real native provider. |
| `SignalAction`, `ConfirmationProof` | `ServiceContracts.swift:152`, `:155` | TERM/KILL action, exact target/listener set/expiry bound into a DTO. | No general terminator consumes this yet. A public DTO is not authorization; keep opaque internal one-use state and fresh target/policy revalidation. |
| `ServiceAdapter` | `ServiceContracts.swift:13` | `discover`, `probe`, `supportedActions`, `perform(action:on:context:)`. | There is no `ServiceAdapter.stop()` method. Route via the actual lifecycle interfaces below. |

Paths shortened above all refer to `apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/`.

A repository source search found no `ServiceRegistry`, `PortInventoryService`, `SafeProcessTerminating`, general `ProcessDetails` model or concrete general `PortInspecting` implementation. These names in the source document describe proposed architecture, not existing reusable classes.

### 3. Controlled execution is implemented; process termination is not a reusable executor feature

`ProcessExecutor.swift:7` is the existing production executor. It validates policy and controlled environment, validates executable identity again immediately before launch, and handles cancellation through the held subprocess session (`:25`). `CommandPolicy.swift:12` grants capabilities to trusted native code; its validation supports the proposed 2 MiB scan output cap within an existing 16 MiB ceiling (`:42`). The production factory currently grants only discovered Colima, tmux and the fixed `/usr/sbin/lsof` (`ServiceDashboardModel.swift:398`, `:409`). A new `/bin/ps` query would require an explicit matching grant, not an inherited PATH escape.

The only executor signal path is `ProcessExecutor.swift:363`: it checks an owned child PID, whether that exact `Process` is still running, and its start fingerprint, then sends SIGTERM. This is cancellation/timeout cleanup for a subprocess the executor created. It must not be repurposed to signal an arbitrary listener PID; that requires DP-06's separate policy and confirmation boundary. It has no KILL escalation. The private `ProcessIdentityStamp` (`ProcessExecutor.swift:495`) stores exact start seconds/microseconds and is not a general native identity provider.

Use `ToolLocator`, `PathResolver`, `ControlledEnvironment` and identity-bound `CommandPolicy` as existing infrastructure. Do not introduce a second unrestricted `Foundation.Process` utility for Ports. The existing command policy rejects shell interpreters, sudo/doas and osascript (`CommandPolicy.swift:6`); source PRD's no-shell/no-elevation boundary aligns with this.

### 4. Present listener scanning is narrow and must not be mistaken for a full inventory

`DshStatusMonitor.swift:71` independently queries session, selected TCP port and HTTP. Its production target is the default tmux socket, session `dshweb`, port 3080 (`:44`). `listenerState()` runs fixed lsof argv `-nP -a -iTCP:<port> -sTCP:LISTEN -Fpn`, with a three-second timeout and 64 KiB cap (`:104`). Only an exact empty stdout/stderr exit 1 can mean no visible listener; truncation, incomplete output, pending cleanup, malformed records or other failures remain unknown (`:114`, `:129`).

`DshListenerParser` (`DshStatusMonitor.swift:155`) is an internal strict parser for only `p`, `f`, `n`; macOS includes `f` records even though `-Fpn` is requested. It validates address/selected-port groups but returns only deduplicated PIDs (`:188`). It deliberately discards socket details, family, UID and command name and cannot be dropped into a full inventory unchanged. Numeric IPv4, wildcard and bracketed IPv6 with a bounded zone suffix are handled at `:192`. This is useful parser/test precedent, not the final Ports schema.

A new inventory should preserve each socket/FD observation, group rows by verified process epoch and port for display, and keep different PIDs separate. `PID + address + port` alone is insufficient for stable cross-scan process identity. Selection/filtering is a projection of immutable inventory snapshots, not another scanner.

`PortInspection.isComplete == true` and the current empty lsof result are scoped to what the non-root query can observe. The code has no mechanism proving all other-user/system processes were visible. Planning must not label a successful query as a complete machine-wide census or enable destructive actions from partial display data. Fresh bounded target revalidation is still required even when cached inventory is current.

### 5. Native process inspection exists, with dsh-specific constraints

`NativeProcessInspector.swift:25` reads `proc_bsdinfo`, `proc_pidpath`, and `PROC_PIDVNODEPATHINFO`; it samples BSD metadata before and after reading path/cwd and rejects changes (`:28`, `:48`). Its `DshProcessRecord` (`:6`) includes PID/PPID/UID, exact start seconds/microseconds, process group, foreground group, terminal, executable and cwd. It never reads argv, environment or terminal output (`:4`). Group enumeration is bounded to 256 members and requires a complete result (`:57`).

This provides reusable native read mechanics but not a drop-in general details service: the protocol is internal `DshProcessInspecting`, errors use `DshLifecycleError`, and path validation calls `DshLaunchConfiguration.safeOperand` (`:99`), a launch/tmux grammar constraint unnecessarily restrictive for arbitrary read-only process display. General Ports details should keep a complete identity separate from optional/unreadable cwd/argv, preserve precise error classes, and share a narrowly extracted native reader rather than weaken dsh's terminal proof.

Do not probe every PID's cwd and argv during every list refresh. Resolve details on demand and stamp their request with the selected process epoch so late responses cannot populate a reused PID's row. Any argv collection must be bounded and sanitized before publication or persistence. The existing reader has no argv implementation; public macOS API/format research is needed independently.

### 6. Service association is not management ownership

`DshStatusSnapshot` explicitly says session/listener/HTTP observations do not establish identity or DevPilot ownership (`DshStatusMonitor.swift:8`). The shipped dsh lifecycle controller is a finite known-service template, explicitly not generic Runner ownership (`DshLifecycleController.swift:17`). Even an App-started instance is not represented by a durable managed launch record.

Actual production routes:

| Service | Production path | Implication for Ports |
| --- | --- | --- |
| Colima default | `ColimaMaintaining.stop()` → `ColimaMaintenance.perform(.stop)` → `OperationCoordinator` → `ColimaAdapter.perform` (`ColimaMaintenance.swift:15`, `:64`, `:75`) | Reuse the service stop path when a separately proven association exists. Current Colima code has no host-port→container/process mapping. A host proxy PID is not enough to stop the entire VM or a container. |
| dsh known template | `DshLifecycleManaging.prepareStop` then `stop(confirmation,configuration)` through the shared dashboard (`ServiceDashboardModel.swift:222`, `:248`) | Use the same controller instance/operation state and existing in-panel confirmation. Do not send SIGTERM directly to dsh's listener. |
| Generic tmux service | `TmuxProcessAdapter` supports only refresh/details (`TmuxProcessAdapter.swift:93`); all lifecycle requests fail unsupported (`:141`) | Do not route Ports Stop through this adapter and claim working behavior. Generic DP-05/06/08 transport/ownership remains unfinished. |

The dsh controller's private `verifiedSnapshot` validates exact detached/unshared pane layout, server identity, root cwd/UID, foreground group and listener ancestry (`DshLifecycleController.swift:184`); before action it verifies the complete snapshot again. This is the correct association evidence source, but **`prepareStop` is not a harmless resolver API**: it sets `busy`, clears `pending`, creates a new 30-second proof and replaces prior pending confirmation (`:68`). Calling it on every scan would invalidate a user's open confirmation and couple display to action state. Plan a genuinely side-effect-free association query factoring the verification logic, with a non-authorizing result; only explicit Stop preparation mints a proof. “Can route Stop” must be a separate field from `OwnershipVerdict.managed`.

`DomainModels.swift:58` already defines action-scoped managed/stale/external/insufficient/conflicting ownership. The source mock-up's blanket “DevPilot 管理” label for dsh should become a truthful “已关联 dsh / 外部会话” (wording selected by the coordinator), while reserving managed for actual launch-record evidence. HTTP401 remains an independent response result and proves neither ownership nor service readiness.

`DshLifecycleController.performStart` already checks the exact target session and listener absence (`:119`, `:124`) and refuses `portInUse`. PORT-07 can enrich the conflict result with inventory/detail navigation; it must preserve this fresh preflight and never turn stale inventory into an execution permit.

### 7. Shared state and concurrency seams

The existing dashboard is `@MainActor ObservableObject` with typed snapshots and operation state (`ServiceDashboardModel.swift:5`). Visible polling defaults to ten seconds (`:34`, `:66`); refreshes are single-flight, generation-protected, cancellation-aware and publish before the shared task completes (`:96`, `:133`). Explicit actions retain their own lifetime and survive menu dismissal (`:165`). Auto-start is once per App instance and cannot be triggered by view appearance (`:289`).

The current `LocalMaintenanceRuntime.makeServices()` creates one Colima manager, one dsh monitor and one dsh lifecycle controller (`ServiceDashboardModel.swift:418`). `MaintenanceApplicationCoordinator` currently asks only for `makeModel()` (`MacDevPilotApp.swift:58`). The Ports integration should compose one shared runtime graph there. Reuse the polling/cancellation semantics, but avoid a second independent authoritative dsh model or a service registry framework solely to satisfy a diagram label.

A shared inventory needs explicit query ownership: closing Ports must stop its background demand without cancelling a fresh conflict or Stop revalidation requested by an operation. The existing cancellation-race tests are useful patterns, but do not automatically cover this new multi-consumer problem. Actor isolation and generation tokens must protect publication; action checks bypass cached results and publish only after their own verification.

### 8. Persistence and audit: reuse storage behavior, do not claim missing features exist

`MaintenancePreferencesStore` (`MaintenancePreferences.swift:29`) is the current live UserDefaults persistence layer. It validates a maintenance schema version, preserves unsupported execution values, uses explicit save for dsh configuration, and disables invalid auto-start (`:38`, `:80`, `:90`). Existing keys at `:123` must survive new Ports settings. It is suitable for versioned Ports preferences or a namespaced sibling using the same storage principles; no import/export/backup repository exists here.

The YAML model is separate: `GlobalSettings` already has refresh interval, visible-only port scan, mandatory termination confirmation, force-kill default false and five-second grace (`ConfigurationModels.swift:21`). `DevPilotConfiguration` has only `schemaVersion/settings/toolPaths/services` and strictly rejects unknown fields (`:284`). The suggested new top-level `ports:` YAML is not accepted today. The full original-byte-preserving YAML repository is an unfinished DP-08 responsibility; the live App does not consume it. A plan must specify which store is authoritative, rather than write both and silently change schema v1. Do not migrate unrelated user's YAML just to persist UI favorites.

`DiagnosticRedactor.swift:16` is available, bounded to 64 KiB and best effort. It recognizes sensitive key/value, header and URL patterns (`:56`), but does not promise all arbitrary command-line secrets are known. For example, space-separated `--token VALUE` needs explicit command-argument-aware treatment; do not blindly rely on the current assignment-pattern redactor. Keep raw argv out of logs and default UI; unknown argument shapes can be withheld.

`OperationJournal.swift:52` implements private, symlink-resistant bounded JSONL storage with 0700 directory/0600 files, identity checks and rotation, sanitizing before disk writes (`:84`). Its event schema is service-centric (`OperationDiagnosticEvent` at `:12`): mandatory service ID/action, stdout/stderr, no port/PID/identityDigest/duration fields. It is not yet the required port audit logger and is not wired by the maintenance runtime. Extend/reuse the safe storage boundary and typed event schema, rather than hide port audit metadata inside stdout strings or create a second insecure writer. Time-based retention is not present; only size/file-count and memory-count bounds exist.

### 9. UI seams and current dirty regression fix

The current source already contains a same-panel confirmation overlay at `ServiceMenuView.swift:38`, with dimmed background interaction blocked, accessible modal semantics, exact Cancel/Stop `NSButton`s and keyboard equivalents (`:563`, `:611`). The latest lifecycle spec explicitly prohibits separate alerts/confirmation windows from this menu because macOS can order the menu panel out before the action executes. Ports termination confirmation should reuse this pattern; the source document's generic “弹窗” is not a reason to reintroduce `.alert` or `NSAlert` from the panel.

`MenuWindowVisibility` (`ServiceMenuView.swift:505`) observes the actual hosting window; checking SwiftUI `onAppear` alone would not prove visibility. The view's `.task(id:pollingIdentity)` (`:56`) is the current cancellation seam. A new tab selection and Ports preference state need to participate in the polling identity so hidden tabs do not scan continuously. The current menu width is 350 pt (`:37`); the source suggests 360–420 pt. A Ports tab may adopt the planned compact width while preserving the already-requested icon-only status item and current service card appearance. Long lists should have a bounded scroll height and lazy row composition.

The task's initial context reported four pre-existing dirty files: lifecycle-settings spec, maintenance spec, `ServiceMenuView.swift`, and `NativeSettingsHarness.swift`. Their current in-panel-confirmation behavior was inspected as the newest source of truth, not reverted or treated as this task's edits. No claim was made that these uncommitted changes are included in the earlier installed package.

### 10. Existing verification surfaces and realistic task dependencies

| Surface | Source anchor | Reusable verification / limit |
| --- | --- | --- |
| Core tests | `scripts/verify.sh:19` | `swift test --package-path apps/mac-devpilot/Packages/DevPilotCore -Xswiftc -warnings-as-errors --no-parallel`. Serial mode protects global-FD fixture checks. |
| Four builds | `scripts/verify.sh:23` | Debug/Release × arm64/x86_64; shared package cache, SDK_STAT_CACHE_ENABLE=NO. |
| Bundle smoke | `scripts/verify.sh:41`, `scripts/smoke.py:1` | Checks bundle and helper without launching the service-capable production App. |
| Native settings harness | `scripts/verify-settings-window.py`; `Tests/NativeSettingsHarness/NativeSettingsHarness.swift` | Separate fake-backed App and defaults, retained-window and in-panel confirmation verification, synthetic previews. Extend for Ports; never drive the installed App to test process termination. |
| Production UITest | `Tests/UITests/MacDevPilotUITests.swift:5` | Explicitly BLOCKED before launching production App. Compile-only until a dedicated fake-backed target exists. G16 cannot be marked passed just because this target compiles. |
| CI | `.github/workflows/mac-devpilot.yml:15` | macos-15 job executes doctor, unit, four builds and bundle checks; does not validate logged-in native UI or remote publication. |
| Isolated lifecycle integration | `DshLifecycleIntegrationTests.swift:85` in Core tests | Real fixture-owned tmux socket, dynamic listener and sibling-preservation assertions; reuse resource ownership principles. |
| Query/refresh regression suites | `DshStatusMonitorTests.swift:159`, `ServiceDashboardModelTests.swift:201`, `:269`, `:492` | Exact-empty absence, incomplete output, cancelled reopen, startup/query races and action independence. Add Ports-specific equivalents. |

Old DP-06 (`.trellis/tasks/11-09-dp-06-ports-safety/prd.md`) is still planning and already owns listener identity, affected-port aggregation, policy refusal, confirmation, TERM/KILL gating and re-probe. Its `design.md` explicitly names future paths, not delivered code. Keep one owner of this safety work: the new Ports module plan should map/extend DP-06 acceptance and dependencies, not create a competing `SafeTerminator` implementation under a different task. Source PORT-02/03 inventory can deliver the concrete `PortInspecting` surface DP-06 consumes; PORT-05 can establish service-stop routing before generic termination.

The original DP-05 generic Runner/ownership and DP-08 YAML repository remain future work. Ports discovery/display and fixed dsh linkage can reuse the existing ADR-007 slice without pretending those broad gates are complete. If the plan adds full managed-service ownership or new generic YAML import execution, that becomes a dependency on those original tasks rather than a free consequence of a registry name.

## Recommended reuse map for the plan

1. **Models and scan**: preserve `ProcessIdentity` and `PortInspecting` compatibility; add explicit inventory/socket-family/scan-quality data only where absent. Replace/centralize narrow lsof reading behind a shared scanner while preserving target preflight semantics and strict failure handling.
2. **Details**: extract a narrow native process-read core from dsh-specific inspection, keep dsh terminal constraints intact, add separate optional/redacted details. Do not add unbounded per-PID work to list scanning.
3. **Association**: add non-mutating verified dsh association, and share the actual controller. Do not call `prepareStop` for badge refresh. No automatic Colima/container assignment from a host proxy listener.
4. **Termination**: implement DP-06 as the single general signal-policy boundary. Existing confirmation DTO and owned-command cleanup are foundations, not an already implemented terminator.
5. **Preferences/audit**: use the live preference store's versioning/preservation behavior; explicitly keep YAML repository scope separate. Reuse private journal storage with a real typed port event and argv-aware privacy handling.
6. **UI**: common native menu root with Services/Ports tabs; shared visibility tracking, bounded list, in-panel confirmation, preserved icon-only label and real settings presenter.
7. **Acceptance**: plan fresh 16-gate evidence and an isolated fake UI target/harness. Previous 196-test evidence is a baseline only, not Ports acceptance or a fresh result for current dirty sources.

## Related specs and records

- `.trellis/spec/mac-devpilot/native/index.md`: package/build/test boundaries.
- `.trellis/spec/mac-devpilot/native/contracts.md`: structured commands, no implicit real service lifecycle, image-only status item.
- `.trellis/spec/mac-devpilot/native/domain.md`: complete fingerprints, proof DTOs, evidence semantics, YAML and DP-08 scope.
- `.trellis/spec/mac-devpilot/native/processes.md`: policy-bound executor, owned-child cleanup only, private journal and truthful TOCTOU limits.
- `.trellis/spec/mac-devpilot/native/maintenance.md`: independent dsh observations, visibility-driven polling, unknown vs absent.
- `.trellis/spec/mac-devpilot/native/lifecycle-settings.md`: latest in-panel confirmation, external dsh controls, settings and preference boundaries.
- `.trellis/tasks/11-09-dp-06-ports-safety/prd.md` and `design.md`: existing safety ownership and planned acceptance.
- `docs/mac-devpilot/planning/ADR/007-fixed-service-controls.md`: fixed-template scope rather than generic ownership.
- `apps/mac-devpilot/docs/evidence/Lifecycle/verification.json`: prior delivery evidence only; not rerun by this audit.

## External references

No external source retrieval was performed in this repository audit. macOS lsof field semantics, public identity/argv APIs and signal race guarantees require the separate platform research lane. Version facts here come from package/project files, not from executing the installed toolchain.

## Caveats / Not Found

- No real `ServiceRegistry`, generic port scanner, generic process-details/termination service, port favorites/filters store, typed port audit logger, container-port mapping or production `IdentityProviding` implementation was found.
- The source requirement document is internally inconsistent about release scope: audit logging is P0 and part of “一期” but is also deferred to V1.1; filters/favorites/configurable refresh similarly appear across the first-phase and roadmap descriptions. The coordinator should reconcile the requirement mapping in the plan rather than silently drop P0 audit or call all roadmap work MVP.
- “默认只读” versus sample `enableTermination: true` needs an explicit interpretation: listing never signals; termination eligibility still requires an explicit target confirmation. If it instead means a global opt-in switch defaults off, that is a product decision, not established by current code.
- No test was run and no new behavior was implemented. Existing source coverage and old evidence establish reusable patterns, not fresh Ports PASS claims.
