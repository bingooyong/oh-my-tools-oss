# Research: V2 repository baseline and reuse boundaries

- Query: Which current implementations can support the imported V2.0–V2.4 roadmap, and what compatibility decisions must planning retain?
- Scope: internal; source inspection only, no application/test/build/service execution.
- Date: 2026-11-14
- Baseline: `main`, initial HEAD `4a7ee26` from leader context. Repository work is shared; this report owns no code or other task changes.

## Findings

### 1. Two separate products already exist

| Surface | Actual implementation | Scope implication |
| --- | --- | --- |
| ToolDock Web | Vue + Vite, tool registry, Pinia, Naive UI, command palette and generator workflows | Preserve as a browser toolbox. It is not the native V2 module runtime. |
| ToolDock desktop | Tauri 2 Rust shell around the Web build; tray, global shortcut, single-instance, hide-on-close, autostart integration | Preserve as an independent product unless an explicit migration is approved. |
| Mac DevPilot | Swift 6 + SwiftUI/AppKit accessory/menu-bar App, local `DevPilotCore` SPM library and bundled Runner | Matches the imported V2 baseline and native architecture recommendation. |
| Plugin SDK | TypeScript manifest v1 and worker protocol/runtime plus browser iframe protocol | Its safety patterns are useful references; this is not an authenticated native Agent or MCP API. |

Evidence:

- Native independence is explicit at `.trellis/spec/mac-devpilot/native/index.md:3`.
- Web routing and tool registration: `apps/web/src/router.ts:10`, `apps/web/src/router.ts:41`, `apps/web/src/tools/index.ts:43`.
- Tauri shell services and lifecycle: `apps/desktop/src-tauri/src/lib.rs:40`, `apps/desktop/src-tauri/src/lib.rs:61`, `apps/desktop/src-tauri/src/lib.rs:157`.
- Native production scene is currently only `MenuBarExtra`, not a V2 main workspace window: `apps/mac-devpilot/Apps/MacDevPilot/MacDevPilotApp.swift:9`.
- Native composition root wires existing catalog, Ports, settings and Smart Break: `apps/mac-devpilot/Apps/MacDevPilot/MacDevPilotApp.swift:77`.
- Imported architecture recommends SwiftUI/AppKit and Swift 6 at `docs/Oh-My-Tools-V2.0-Documentation/docs/01-架构/01-总体技术架构SDD.md:14`; native ADR is still Proposed at `docs/Oh-My-Tools-V2.0-Documentation/docs/01-架构/02-ADR技术决策.md:3`.
- Imported baseline explicitly lists Colima/dsh/Ports/Smart Break at `docs/Oh-My-Tools-V2.0-Documentation/docs/00-总纲/01-产品总体规划.md:65`.

**Host confirmed by the current user request:** evolve native MacDevPilot at `apps/mac-devpilot/` incrementally; retain `apps/web/`, `apps/desktop/` and the plugin SDK. Do not rewrite the Vue app in Swift, silently rename bundles, merge incompatible preference domains, or bridge native process permissions into the browser toolbox.

### 2. Compatibility facts and dependency versions

| Item | Declared/current version | Evidence |
| --- | --- | --- |
| Root ToolDock | 0.1.1, GPL-3.0-only; Node >=18.18, pnpm >=9.11 | `package.json:4`, `package.json:7` |
| Web package | 0.1.1, pnpm@9.11.0 | `apps/web/package.json:4` |
| Web installed lock resolution | Vue 3.5.40, Pinia 2.3.1, Naive UI 2.44.1, Vite 4.5.14, Vitest 0.34.6, Web TypeScript 5.2.2 | `pnpm-lock.yaml:5644`, `pnpm-lock.yaml:4586`, `pnpm-lock.yaml:4330`, `pnpm-lock.yaml:5531`, `pnpm-lock.yaml:5559`, `pnpm-lock.yaml:5316` |
| Plugin SDK | 0.1.0; TS ^5.2.2 / Vitest ^0.34.6 declarations | `packages/plugin-sdk/package.json:3`, `packages/plugin-sdk/package.json:20` |
| Tauri Rust toolchain | edition2021, rust-version1.77.2 | `apps/desktop/src-tauri/Cargo.toml:6` |
| Tauri lock resolution | tauri2.11.5, tauri-build2.6.3; shell2.3.5, autostart2.5.1, shortcut2.3.2, single-instance2.4.3 | `apps/desktop/src-tauri/Cargo.lock:3428`, `apps/desktop/src-tauri/Cargo.lock:3480`, `apps/desktop/src-tauri/Cargo.lock:3587`, `apps/desktop/src-tauri/Cargo.lock:3558`, `apps/desktop/src-tauri/Cargo.lock:3572`, `apps/desktop/src-tauri/Cargo.lock:3608` |
| Tauri deployment floor | macOS12.0 | `apps/desktop/src-tauri/tauri.conf.json:38` |
| Native deployment floor | macOS14.0, Swift language mode6.0, complete concurrency diagnostics, warnings as errors | `apps/mac-devpilot/MacDevPilot.xcodeproj/project.pbxproj:100`, `apps/mac-devpilot/Apps/MacDevPilot/Info.plist:21`, `apps/mac-devpilot/Packages/DevPilotCore/Package.swift:6` |
| Native Yams | 6.2.2 exact revision `a27b21e0c81c5bf42049b897a62aaf387e80f279` | `apps/mac-devpilot/Packages/DevPilotCore/Package.swift:11` |

Both native arm64 and x86_64 build paths exist, but build success does not prove physical Intel/macOS14 operation. Native and ToolDock deployment floors differ already; retaining native14 does not authorize raising ToolDock12. Preserve each package's support floor until the owner chooses otherwise. No dependency upgrades or installs were performed.

### 3. Existing native foundations: substantial reuse, incomplete V2 coverage

| Foundation | Existing evidence | Missing V2 work / boundary |
| --- | --- | --- |
| Structured process execution | `apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ServiceContracts.swift:32` defines `CommandSpec`; `apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ProcessExecutor.swift:25` validates executable/environment and holds exact children; `apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/CommandPolicy.swift:25` validates trusted grants | Reuse finite commands. V2 long Agent sessions require an explicit streaming/session supervisor; the existing command timeout cap is600s (`apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/CommandPolicy.swift:42`) and API returns collected `ProcessOutput`, not a live session handle. Do not simply remove bounds. |
| Tool discovery and argv safety | `.trellis/spec/mac-devpilot/native/processes.md:25`, `apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/CommandPolicy.swift:133` | Grants come from trusted code, never imported config. Unsupported shell/shebang wrappers fail closed; actual provider launch/version compatibility must be researched in its own module task. |
| State/evidence | `apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/DomainModels.swift:37`, `apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/DomainModels.swift:62`, `apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/StateReducer.swift:4` | Existing service-focused evidence and Unknown states are reusable. A cross-module versioned observation/event envelope and stale/confidence policy do not exist yet. Preserve existing `Observation<Value>` and Codable identities through adapters. |
| Single-flight operations | `apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/OperationCoordinator.swift:23` | Service-keyed coordination exists. Module registration, shared Scheduler lifecycle and EventBus are new work. |
| Service registry and managed lifecycle | `apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ServiceContracts.swift:13`, `ServiceCatalogModel.swift`, `apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/LocalServiceCatalogRuntime.swift:47`, `apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ManagedTmuxController.swift:71` | Reuse current controllers and proof rules. `ServiceKind` currently supports only colima/tmuxProcess (`apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/DomainModels.swift:3`); no generic Docker/Agent/Workspace driver is complete. |
| Config and local trust | `apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ConfigRepository.swift:42`, `apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ConfigRepository.swift:58`, `apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ConfigRepository.swift:173` | Authoritative storage is `config.yaml`, backup/last-good YAML and independent `service-trust.json`. Imported JSON-as-canonical proposal needs a migration ADR; keep old bytes, unsupported data and grants intact. Do not conflate config import with execution approval. |
| Audit/redaction | `apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/OperationJournal.swift:52`, `apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/OperationJournal.swift:90`, `apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/OperationJournal.swift:105` and `.trellis/spec/mac-devpilot/native/processes.md:42` | Existing bounded JSONL diagnostics/Port audit are reusable. They are not a SQLite history store, full Log Center, or CredentialStore. Redaction must happen before new events/search indexes/exports. |
| UI/lifecycle | `apps/mac-devpilot/Apps/MacDevPilot/MacDevPilotApp.swift:164`, `apps/mac-devpilot/Apps/MacDevPilot/MacDevPilotApp.swift:171`, `SettingsWindowController.swift`, `ServicesSettingsView.swift`, `PortsView.swift` | Retained Settings and popover are reusable. V2 main navigation/master-detail workspace, module enablement, query projections and unified shutdown coordination are absent. App shutdown cancels Smart Break/startup/config watcher only; new lifecycle work must define which owned sessions stop and must not silently stop existing detached service sessions. |
| Public native sensors | `SmartBreakController.swift`, `SmartBreakDetectors.swift`, `BreakOverlayCoordinator.swift` | Preserve Smart Break behavior, emergency Escape and synchronous window cleanup. Do not use the installed user App as an automated fixture. |

Unless prefixed above, native files are under `apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/`; App UI files are under `apps/mac-devpilot/Apps/MacDevPilot/`.

**Important process limitation:** `.trellis/spec/mac-devpilot/native/processes.md:35` prohibits `Process.terminate()`, groups/descendants and auto-KILL. Ignored TERM can yield bounded `cleanupPending` while retaining supervision, so imported “no residuals at exit” is not a license to kill arbitrary descendants or weaken identity rules. Define and test a supported cooperative Agent shutdown contract; unsupported behavior must remain explicit.

### 4. Roadmap module coverage

| V2 module | Current code/reusable baseline | Status relative to target |
| --- | --- | --- |
| Agent Center | dsh service status/start/confirmed Stop, tmux/Runner ownership and finite process machinery | Not implemented as provider registry + session/task index + Agent state/notification management. dsh service lifecycle is not multi-provider Agent Center. |
| Git Worktree | Web `git-memo` is reference content; no native Git adapter/repository registry | Not implemented. Need list/create/inspect/remove with dirty/untracked/unmerged/live-session protections and registered roots. |
| Project Workspace | YAML services registry and controller | Not implemented. No Project/Profile schema, project DAG preflight, ownership ledger, stop/partial-failure policy or project activation UI. Web workflows are four generators (`apps/web/src/modules/command-palette/workflows.registry.ts:6`) persisted in localStorage (`apps/web/src/modules/command-palette/workflows.storage.ts:4`), not service orchestration. |
| Container | Native `apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ColimaAdapter.swift:195` profile discovery and lifecycle | Partial reusable host foundation only. No Docker Engine container list/inspect/stats/logs/ports or Images/Volumes/Networks UI. Web Docker run→compose converter is a text transformer (`apps/web/src/tools/index.ts:43`). |
| Environment Doctor | ToolLocator and service/HTTP/Ports observations; build-oriented `scripts/doctor.sh` | Not implemented as user-facing checks registry/run/findings/reports. Build doctor script is not product Doctor. |
| GitLab | No native instance/client/API/Keychain implementation found | Not implemented. Need read-only APIs, pagination, retry/rate-limit/cancellation and secret-reference persistence. |
| Log Center | Native bounded diagnostics and registered service log path metadata | Not implemented as registered-source File/Docker/Process tail/search/filter/export with rotation/backpressure. Do not recursively scan Home. |
| TLS/PKI | Web `node-forge` dependency and assorted developer transforms are unrelated foundations | No native TLSProbe/Trust/hostname/expiry report module found. Need Security/Network public APIs, separate certificates vs private-key actions. |
| CLI/MCP | Existing bundled Runner is an internal managed-launch transport | Not implemented as public read-only Application Services/CLI/MCP stdio. Do not expose Runner, arbitrary argv, native shell grants or browser worker protocol as an MCP API. |

Negative searches scoped to native Core/App Swift plus Web/Tauri/SDK source found no `EventBus`, `AgentProvider`, `AgentSession`, `Worktree`, `GitLab`, `TLSProbe`, `DiagnosticRun`, `SecItem`, native SQLite/CredentialStore, or ProjectProfile definitions. An unrelated SQL formatter's “sqlite” label is not SQLite infrastructure. Search absence is source evidence, not a runtime certification.

### 5. Web/Tauri/SDK capability and storage boundaries

- Tauri `lib.rs` has no registered custom `invoke_handler`; shell plugin is initialized for URL opening (`apps/desktop/src-tauri/src/lib.rs:43`, `apps/desktop/src-tauri/src/lib.rs:122`). Frontend capability grants only core/tray/window defaults and `shell:allow-open`, not process execute (`apps/desktop/src-tauri/capabilities/default.json:8`).
- Package validation helpers reject traversal/size/manifest errors (`apps/desktop/src-tauri/src/plugin_install.rs:31`); no native Agent permission broker or V2 dynamic module loader is implied by those helpers.
- Plugin manifest enumerates clipboard/fs/network/shell/storage permissions (`packages/plugin-sdk/src/manifest.ts:5`), validates schema/path/timeouts (`packages/plugin-sdk/src/manifest.ts:42`), and worker runtime offers host-check callback/AbortController (`packages/plugin-sdk/src/worker-runtime.ts:66`). These remain TypeScript host patterns; no cross-language native implementation reuse is available.
- Browser iframe envelope has same-session helper (`apps/web/src/plugins/iframe/protocol.ts:39`) and default sandbox `allow-scripts` without same-origin (`apps/web/src/plugins/iframe/protocol.ts:44`). There is no full runtime host/UI integration proven by protocol helpers alone.
- Root Web “workflows” and Dashboard store persist browser preferences; retain 2FA browser-local origin storage and its corrupt-data-preservation/export-confirmation contract. Account converter must preserve unknown fields and never submit secrets to native/network APIs. Relevant facts are recorded in `docs/ai-knowledge/project-context.md:11` and `docs/ai-knowledge/ai-agent-rules.md:3`.

### 6. Existing validation commands and evidence limits

Commands below are available for implementation-stage validation; **none were run by this research**.

| Purpose | Current command / contract |
| --- | --- |
| Native focused Core | `swift test --package-path apps/mac-devpilot/Packages/DevPilotCore -Xswiftc -warnings-as-errors --no-parallel --filter <ChangedSuite>` |
| Native complete Core | `apps/mac-devpilot/scripts/verify.sh unit` (`apps/mac-devpilot/scripts/verify.sh:19`) |
| Native dual config/arch | `apps/mac-devpilot/scripts/verify.sh build` (`apps/mac-devpilot/scripts/verify.sh:23`); Xcode skips package updates and disables only the SDK stat cache |
| Native bundle/helper | `apps/mac-devpilot/scripts/verify.sh bundle` (`apps/mac-devpilot/scripts/verify.sh:52`), without GUI/service launch |
| Actual UI | Owned native harness/UI evidence; menu hit-test, keyboard, VoiceOver, Intel and macOS14 runtime are separate claims. `verify.sh native-ui` exists; `all/contract/integration/ui` still deliberately BLOCKED (`apps/mac-devpilot/scripts/verify.sh:56`). |
| Web mounted Vue tests | `pnpm --dir apps/web exec vitest run --environment jsdom` |
| SDK | `pnpm --filter @tooldock/plugin-sdk test`; separate SDK `typecheck` script |
| Cross-workspace | `pnpm test:all` includes Web, SDK and Cargo, **does not include native Swift tests** (`package.json:28`) |
| Web checks | `pnpm lint`, `pnpm typecheck`, `pnpm web:build`, `pnpm coverage` for shared logic; touched lint vs repository debt separately |
| Browser E2E | `pnpm test:e2e`; Playwright preview5050, Chromium/Firefox/WebKit and `.e2e.spec.ts` (`apps/web/playwright.config.ts:4`, `:37`) |
| Rust | `cargo test --manifest-path apps/desktop/src-tauri/Cargo.toml --lib` |
| Documentation/plan | Valid manifests, DAG, link/traceability and hash checks plus `git diff --check`; no need to run product suites for a documentation-only import. |

- Native GitHub workflow tests Core/build/bundle on macos15 (`.github/workflows/mac-devpilot.yml:19`), provisioning tmux/node for isolated tests.
- Web CI runs jsdom and SDK Node tests; typecheck is currently commented as residual debt (`.github/workflows/ci.yml:25`). Its Linux Cargo job is separate from the native workflow.
- Native release prefix/workflow is independent from ToolDock: `mac-devpilot-v*` vs existing `v*`; retain bundle/signing/updater semantics unless a release migration is approved.
- HANDOFF latest accepted dsh result reports516 Core tests/49 suites and real isolated lifecycle, with physical Intel/macOS14/menu/VoiceOver limitations (`HANDOFF.md:3`). Those are historical evidence, not fresh V2 passes. Prior hosted CI failed to start from billing limits; do not claim hosted CI success from local passes.

## Minimal incremental design recommendation

1. Use WP0 as read-only audit and WP1 to freeze module/application query boundaries for the confirmed native host, event/observation envelope, storage migration and lifecycle ADRs. Keep all current public identities and code behavior as the baseline.
2. WP2 augments `DevPilotCore` with only the missing ModuleRegistry/EventBus/Scheduler/CredentialStore/observation/audit adapters. Reuse current ToolLocator, finite executor, ConfigRepository, redactor, single-flight and service/Ports controllers. Prefer directories in the current package; do not mandate nine new packages/processes.
3. Add the native workspace window behind explicit opening, retain icon-only popover and Settings. Use application services/projections shared by main window and menu; do not have feature ViewModels call each other.
4. For Agent Worktree work, introduce explicit finite commands vs long owned-session supervision; preserve identity-bound cancellation and app shutdown limits. Worktree uses isolated temporary repositories in tests; no real user repos or Agent state files as fixtures.
5. Implement each later release's modules against stable Application Services. CLI/MCP is the final thin read-only transport, with stdio lifecycle, bounded messages and no arbitrary command surface. Do not add browser-to-native privilege bridges.
6. Keep imported WP0–WP14 IDs and V2.0–V2.4 scope; independently verifiable WPs can be child tasks, with actual sequencing documented in PRD/implement files. Do not mark all nine modules V2.0 release scope.

## Owner decisions and technical follow-ups

The current request explicitly targets native MacDevPilot while independent ToolDock Web/Tauri remain preserved. The host question is resolved; remaining Proposed ADRs require their owning stage review.

Other ADR details can be researched and reviewed in WP1 before any product implementation:

- JSON-vs-existing-YAML migration, maintaining disabled/corrupt/raw/trust semantics and explicit rollback.
- Long Agent/session shutdown semantics vs persistent detached services and safe TERM limits.
- SQLite access choice using existing system facilities or a separately approved dependency; avoid unapproved packages.
- Concrete provider support/version matrix and credential handling; CLI wrappers can be unsupported under current shebang restrictions.
- Main-window close/Dock/accessory behavior and release/bundle naming, retaining current preferences and icon-only label.

Do not manufacture decisions that current source already resolves: GitLab initial read-only, local Docker initial scope, stdio read-only MCP, no extra permanent Helper, unknown is not healthy, no auto-delete Worktree, explicit destructive confirmation, and no arbitrary shell are explicit source constraints.

## External references

No external retrieval performed. Imported docs include official Apple/Docker/MCP links; version-aware API/provider behavior must be researched in the relevant WP before implementation. Current installed macOS/Xcode/CLI versions were not probed by this read-only source audit.

## Related specs

- `.trellis/spec/mac-devpilot/native/index.md`
- `.trellis/spec/mac-devpilot/native/contracts.md`
- `.trellis/spec/mac-devpilot/native/processes.md`
- `.trellis/spec/mac-devpilot/native/service-catalog.md`
- `.trellis/spec/mac-devpilot/native/ports.md`
- `.trellis/spec/mac-devpilot/native/smart-break.md`
- `.trellis/spec/it-tools/frontend/index.md`, `.trellis/spec/desktop/frontend/index.md` and plugin SDK layer indexes remain largely templates; do not treat their ideal examples as actual repository facts.
- `.trellis/spec/guides/index.md`: reuse and cross-layer contracts.

## Caveats / Not Found

- This is planning evidence, not a fresh runtime/test/safety certification. No source edits, dependency changes, service mutations, installed-App interaction or physical hardware tests were performed.
- Paths and named-type absence were inspected with `rg`. Imported source decisions need final parent review; no Proposed ADR is accepted by this report.
- Existing original DP/Smart Break/secret-audit tasks retain their acceptance scopes. Later accepted catalog/Ports features do not close all earlier generic Runner/YAML tasks automatically.
- The source's universal “no residuals” requirement and proposed JSON storage conflict with current safe/persistent runtime and YAML ownership semantics; WP1 must resolve these before WP2 changes those boundaries.

## Current-turn resource and surface clarification

- Configuration watching remains active every two seconds independently of menu visibility (`apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ServiceCatalogModel.swift:109`). App startup/termination owns the watcher (`apps/mac-devpilot/Apps/MacDevPilot/MacDevPilotApp.swift:164`).
- Preference reload republishes values (`apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ServiceCatalogPreferences.swift:67`); observation/configuration updates have distinct guards (`ServiceCatalogModel.swift:351`, `:367`, `:375`). These are measurement candidates, not a proven cause of the reported 83% CPU.
- Services uses actual menu visibility and batches of four, default ten-second polling (`apps/mac-devpilot/Apps/MacDevPilot/ServiceMenuView.swift:78`, `:262`; `ServiceCatalogModel.swift:177`). Ports cancels polling/refresh/details when hidden and bounds intervals to 5–60 seconds (`apps/mac-devpilot/Apps/MacDevPilot/PortsView.swift:166`, `:204`).
- Smart Break has App-owned one-second ticks and ordinary five-second sensor samples plus forced refresh, with cancellation on disable/exit (`apps/mac-devpilot/Apps/MacDevPilot/SmartBreakController.swift:234`, `:265`, `:292`). Measure enabled/disabled and notification-heavy states separately.
- Production Scene remains MenuBarExtra (`apps/mac-devpilot/Apps/MacDevPilot/MacDevPilotApp.swift:10`). Runner already supports internal managedLaunch (`apps/mac-devpilot/Tools/DevPilotRunner/main.swift:10`), rather than only help/version as the older README claims; no public CLI/MCP or workbench exists.
- The user-authorized earlier installed-App CPU observation is separate from this read-only repository research and future isolated tests; scope and limits are in [resource acceptance](../../../../docs/oh-my-tools-v2/RESOURCE-ACCEPTANCE.md).
