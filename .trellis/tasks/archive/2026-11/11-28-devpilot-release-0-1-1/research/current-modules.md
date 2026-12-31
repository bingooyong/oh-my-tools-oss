# Research: Current DevPilot functional modules

- Query: Generate an accurate current DevPilot overview, functional modules, and implementation/verification limits.
- Scope: internal repository source, specifications and saved evidence; no product edits, builds, private configuration reads or remote publication.
- Date: 2026-11-28

## Findings

### Product surfaces and supported service drivers

- Menu tabs are 服务 / 端口 / 休息, with the last present when Smart Break is supplied: `apps/mac-devpilot/Apps/MacDevPilot/ServiceMenuView.swift:33`. Settings categories are 通用 / 服务 / 端口 / 智能休息: `apps/mac-devpilot/Apps/MacDevPilot/SettingsWindowController.swift:110`.
- Exactly two compiled service kinds exist, `colima` and `tmuxProcess`: `apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/DomainModels.swift:3`. DeepSeek Harness is a configured template/compatibility case, not a third extensible plugin driver. Node/Python are examples of tmuxProcess; user-configured Paseo/MinerU rows are instances, not built-in product modules. Examples and limits: `apps/mac-devpilot/docs/SERVICE-CATALOG.md:64`.
- Service list supports name/ID search, type/enabled/favorite filters, per-service drafts, creation/duplication disabled by default, validate/save, explicit trust, then start: `apps/mac-devpilot/docs/SERVICE-CATALOG.md:7`. Service cards show stable names, status, stop/start/configure-start, explicit refresh, operation feedback and checked time: `apps/mac-devpilot/Apps/MacDevPilot/ServiceMenuView.swift:163`.
- Status mapping preserves lifecycle state; unhealthy401/403 show 需要认证 / 访问受限 without granting action capability. Diagnostic mapping: `apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ServiceCatalogRuntime.swift:29`.

### Lifecycle and ownership

- Colima dispatches by configured profile. Generic tmuxProcess uses private devpilot-managed socket plus bundled Runner structured authorized requests. Exact original dsh.web recipe has independent legacy default-socket verification; copied/changed recipes use generic managed dispatch: `apps/mac-devpilot/docs/SERVICE-CATALOG.md:92`.
- Managed Stop requires stored launch ownership, native process birth identity, executable/cwd, exact tmux server/session/window/pane and affected listeners. Confirmation is single-use/30s; final action is one Ctrl-C to exact pane, then bounded recheck, not kill-by-port: `apps/mac-devpilot/docs/SERVICE-CATALOG.md:100`.
- Service visibility/favorite/order/startup preferences are separate from executable definitions. Auto-start is opt-in, next-App-launch only and requires enabled/trusted service; hiding/deleting/importing/trusting does not implicitly start/stop: `apps/mac-devpilot/docs/SERVICE-CATALOG.md:25`.

### Ports and browser access

- Ports scans current TCP LISTEN endpoints with fixed lsof path and bounded structured parsing, preserves IPv4/IPv6/PID/UID/address/FD/completeness; not a general UDP/network monitor: `.trellis/spec/mac-devpilot/native/ports.md:28`.
- UI searches port/process/PID, filters all/current-user/associated/favorites, favorites observations, on-demand process details and identity-rechecked opening of current working directory: `apps/mac-devpilot/Apps/MacDevPilot/PortsView.swift:636`, `apps/mac-devpilot/Apps/MacDevPilot/PortsView.swift:782`; filter enum `apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/PortsFiltering.swift:4`.
- Generic termination defaults off (`enableTermination=false`), force-kill capability always false: `apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/PortsPreferences.swift:14`, `apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/PortsPreferences.swift:78`. Explicitly enabled generic TERM still checks identity/current UID/system/current App/ancestors/protected ports and confirm/audit. Protection policy: `apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ProcessProtectionPolicy.swift:25`.
- Generic managed service processes remain protected in Ports, must be stopped from service card/settings; Ports has a separately verified legacy dsh Stop route, not arbitrary service ownership inferred from a process name or port: `apps/mac-devpilot/docs/SERVICE-CATALOG.md:102`.
- Service cards show configured ports separately from live-listener evidence and an HTTP(S) origin. Extra expected TCP ports are metadata, not guessed HTTP targets: `apps/mac-devpilot/Apps/MacDevPilot/ServiceMenuView.swift:211`; `apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ServiceAccessInfo.swift:8`. Root path replaces /health while preserving scheme/loopback host/effective port, default80/443. Colima has no fabricated address.
- Explicit Chrome action uses com.google.Chrome/NSWorkspace, rechecks current config/revision/address and conflict status; read-only/stale/conflicting entries refuse. Unknown/401/403 are allowed manual navigation; no trust/lifecycle mutations. Missing Chrome/open failure use fixed messages: `apps/mac-devpilot/Apps/MacDevPilot/ServiceBrowserController.swift:12` and `:34`.

### Configuration and privacy

- Sole definition source is ~/Library/Application Support/MacDevPilot/config.yaml; previous/last-good snapshots, local service-trust.json, ManagedServices private records and separate UserDefaults display/startup preferences: `apps/mac-devpilot/docs/SERVICE-CATALOG.md:39`.
- Two-second config watcher updates definitions without running configured probe/lifecycle commands; service status polling belongs to visible menu or explicit action: `apps/mac-devpilot/docs/SERVICE-CATALOG.md:47`.
- Invalid/unknown config preserves bytes, whole configuration read-only, last-good display-only. Revision-aware save keeps backup and uses private temporary atomic replacement, not cross-process CAS: `apps/mac-devpilot/docs/SERVICE-CATALOG.md:58`.
- Import explicitly replaces entire catalog, clears approvals, does not start. Export disables every service and replaces all argument/environment values with redacted; paths/names/ports remain, so not a fully anonymous export or complete executable backup: `apps/mac-devpilot/docs/SERVICE-CATALOG.md:84`.
- HTTP health uses credential-free HEAD, bounded local HTTP(S), no response body or redirect-following. Browser login state does not imply health acceptance: `apps/mac-devpilot/docs/SERVICE-CATALOG.md:82`.

### Smart Break

- Implemented native module, default off. Configurable work15–240min (default60), rest1–10min (default1), prewarning0–60s (default10); manual start, defer5min, pause, timed meeting mode; full-screen native rest on primary/all-screen opt-in, Escape emergency exit. No input lock: `apps/mac-devpilot/docs/SMART-BREAK.md:3`.
- System signals include public frontmost/running bundle IDs, AVFoundation camera-use metadata only, CoreGraphics online mirror/external displays, public standard fullscreen state, HID idle duration and sleep/session notifications: `apps/mac-devpilot/Apps/MacDevPilot/SmartBreakDetectors.swift:26`, `:37`, `:56`, `:87`, `:131`.
- No camera frames, screen recording, audio or foreground-window content capture; no new helper/LaunchAgent. Cannot universally detect third-party screen sharing, Focus/DND, locks/screensaver or custom fullscreen: `apps/mac-devpilot/docs/SMART-BREAK.md:13` and `:15`.
- Smart Break settings/history are separate versioned local preference keys; unknown versions preserved and scheduling disabled. History bounded200 entries/30days, only rest outcomes; not usage tracking/upload: `apps/mac-devpilot/docs/SMART-BREAK.md:31`.

### Current validation and release status

- Recent exact-tag release evidence reports Core532 tests/50 suites PASS: `apps/mac-devpilot/docs/evidence/GitHubRelease-0.1.1/verification.json:12`.
- Native feature regression evidence has50 synthetic services,17 previews, programmatic NSButton click-to-injected-opener checks including exact URL/errors/stale/read-only/conflict/disabled-parent. It explicitly records realBrowserActions=false and menuClickAutomated=false: `apps/mac-devpilot/docs/evidence/ServiceBrowserShortcuts/verification.json:9`.
- Local0.1.1/build2 universal App was installed and launch verified; preferences/support unchanged: `apps/mac-devpilot/docs/evidence/GitHubRelease-0.1.1/verification.json:17`.
- Saved latest release state is incomplete: GitHub run46122485969 failed before steps for account payments/spending limit, publish skipped, Release draft only with three confirmed local-fallback assets; user expects Actions-built assets and fallback publication paused. This is a saved observation, not a fresh remote query: `apps/mac-devpilot/docs/evidence/GitHubRelease-0.1.1/verification.json:55`.
- Apple ad-hoc/universal build is not notarization or Intel/macOS14 physical runtime acceptance. Smart Break physical camera/mirror/hotplug/sleep scenarios and VoiceOver require separate evidence: `apps/mac-devpilot/docs/SMART-BREAK.md:48`; feature evidence limits `apps/mac-devpilot/docs/evidence/ServiceBrowserShortcuts/verification.json:131`.

### Planned V2 is not current product functionality

- V2 parent remains status planning; description explicitly says current round planning only: `.trellis/tasks/11-14-oh-my-tools-v2-plan/task.json:4`.
- Agent Center, Worktree+agent parallel workflow, Project Workspace, Container expansion/Doctor, GitLab read-only aggregation, Log Center, TLS and CLI/stdioMCP are future phase scopes, not current modules: `.trellis/tasks/11-14-oh-my-tools-v2-plan/prd.md:34` and `:67`.

## Files found

- Apps/MacDevPilot/ServiceMenuView.swift — current three-tab native menu and service cards.
- Apps/MacDevPilot/SettingsWindowController.swift — current four-category retained Settings window.
- Packages/DevPilotCore/DomainModels.swift — finite supported driver kinds.
- Apps/MacDevPilot/ServiceBrowserController.swift and Core ServiceAccessInfo.swift — explicit Chrome controller and pure configured-origin projection.
- Apps/MacDevPilot/PortsView.swift, Core PortsPreferences.swift/PortsFiltering.swift/ProcessProtectionPolicy.swift — port UX, gates and protected termination.
- Apps/MacDevPilot/SmartBreakDetectors.swift, docs/SMART-BREAK.md — supported signals, behavior and limits.
- docs/SERVICE-CATALOG.md — current service/config/ownership behavior.
- docs/evidence/ServiceBrowserShortcuts/verification.json, docs/evidence/GitHubRelease-0.1.1/verification.json — current saved test/build/install/release scope.

## Related specs

- .trellis/spec/mac-devpilot/native/service-catalog.md
- .trellis/spec/mac-devpilot/native/ports.md
- .trellis/spec/mac-devpilot/native/smart-break.md
- .trellis/spec/mac-devpilot/native/release.md

## External references

No new external research needed for module mapping; findings are anchored in repository code and evidence. The browser API official-reference note already exists in archived service-browser-shortcuts task, but this research did not need to read it.

## Caveats / Not Found

- This was static documentation research; no tests/builds rerun or remote release status refreshed.
- README still says Runner only supports help/version and generic lifecycle/YAML/port termination are future. That is obsolete relative to current source and catalog docs; do not reuse it as current capability text.
- No claim of production business-service lifecycle actions in recent browser regression; tests are isolated. Installed App proof is independent from actual menu hit-testing/Chrome page load.
