# Research: V2.0 documentation source requirements

- Query: What does the supplied complete documentation explicitly require, and what must be reconciled before implementing it?
- Scope: internal — all 38 imported Markdown files, current native process contracts and implementation; no external API validation.
- Date: 2026-11-14
- Owner: v2_document_requirements; writes restricted to this file.

## Source status and reading coverage

Read all 38 files under `docs/Oh-My-Tools-V2.0-Documentation/`: README, SHA-256 manifest, four overview/RTM documents, six architecture documents, nine PRD/SDD documents, nine detailed SDDs, two UI/Stitch documents, three quality documents, two execution documents, and reference research. The manifest states **37 documents excluding itself** (`MANIFEST-SHA256.md:3`). The source was created 2026-11-13 and identifies itself as a planning baseline awaiting local audit (`README.md:3`, `README.md:6`, `README.md:15`). Imported Codex/Stitch prompts remain reference material; the current user request authorizes documentation import/planning, not product implementation or a Stitch generation run.

The source explicitly says to retain verified existing architecture when suggestions conflict and document deltas via ADR; do not rewrite merely to fit the document (`README.md:76`, `README.md:78`). Native scope is a macOS local developer control plane; it does not replace IDE, Terminal, Git GUI, engine, CI server or model inference (`docs/00-总纲/01-产品总体规划.md:9`, `:16`, `:69`).

## Explicit release scope

All paths below are relative to `docs/Oh-My-Tools-V2.0-Documentation/` unless stated otherwise.

| Release | Required deliverables | Exit evidence | Source |
| --- | --- | --- | --- |
| V2.0 | Common substrate: module registration, config migration, ProcessExecutor, EventBus, common logs and permission policy | Existing Colima/dsh/Ports/Smart Break regression | `docs/00-总纲/03-版本路线图.md:12` |
| V2.1 | Agent Center, Worktree Manager, their integration | Independent multi-Agent Worktree workflow | Same document `:14` |
| V2.2 | Project Workspace, Container, Doctor | Project start, container management and diagnostics | Same document `:16` |
| V2.3 | Read-only GitLab and Log Center | MR/Pipeline aggregation and diagnosis | Same document `:18` |
| V2.4 | TLS/PKI, CLI, read-only MCP | TLS diagnostics and MCP security | Same document `:20` |

The package title “V2.0” is an umbrella for this staged V2.0–V2.4 roadmap, not evidence that all nine new modules belong in the first release. Agent Pipeline, remote Docker fleet, GitLab writes and MCP writes are excluded from their first deliveries (`docs/00-总纲/03-版本路线图.md:44`).

## Requirement IDs and observable outcomes

### Global requirements

Source: `docs/00-总纲/02-总体PRD.md:10`.

| ID | Priority | Required observable outcome | Owning work package |
| --- | --- | --- | --- |
| G-001 | P0 | Unified main-window navigation reaches every shipped module | WP1/WP2, feature WPs |
| G-002 | P0 | Frequent status reachable in at most two interactions in menu-bar panel | WP1/WP2 |
| G-003 | P0 | State contains source/time/confidence/error, expires to Stale/Unknown | WP2, every adapter |
| G-004 | P0 | One structured process boundary; no shell string execution | WP2 |
| G-005 | P0 | Common logs/notifications trace operations and redact sensitive fields | WP2, WP3/WP10 |
| G-006 | P0 | Versioned settings migrate with backup and failure rollback | WP2 |
| G-007 | P0 | Tokens are Keychain-backed, never ordinary config values | WP2/WP9 |
| G-008 | P1 | Individual disabled/unavailable module does not break others | WP2, every feature WP |
| G-009 | P1 | CLI queries status and exports diagnostics | WP12 |
| G-010 | P2 | Agents call default read-only MCP tools | WP12 |

Permission tiers: Read permitted; SafeWrite enabled explicitly by user; Destructive confirmed per action; RemoteWrite disabled in this version (`docs/00-总纲/02-总体PRD.md:25`, `:30`). Lists support search/filter/sort and empty states; errors provide next steps; long operations show progress and cancel (`:35`). Process existence, TCP listener and tmux existence do not imply health/activity (`:39`).

### RTM ownership

Source: `docs/00-总纲/04-需求追溯矩阵.md:6`; every requirement needs a test, and failing/skipped/unrun tests cannot be accepted (`:40`).

| ID | Outcome | WPs | Minimal evidence class |
| --- | --- | --- | --- |
| RTM-001 | Discover/manage Agent sessions | WP3/WP5 | Provider contract + E2E |
| RTM-002 | Independent Worktree for concurrent tasks | WP4/WP5 | Real temporary Git integration |
| RTM-003 | Project dependency start/stop | WP6 | DAG tests + E2E |
| RTM-004 | Local engine resource management | WP7 | Isolated Docker integration |
| RTM-005 | Evidence-based environment diagnostics | WP8 | Check contract + report |
| RTM-006 | Self-managed GitLab read aggregation | WP9 | HTTP fixtures + explicitly authorized test instance |
| RTM-007 | Multi-source bounded/redacted logs | WP10 | Rotation/truncation/redaction |
| RTM-008 | Certificate/TLS diagnostics | WP11 | Certificate fixtures + controlled endpoint |
| RTM-009 | Shared CLI/MCP local queries | WP12 | CLI protocol + MCP protocol |
| RTM-010 | Safe common command execution | WP2 | Literal argv/injection/cancel/identity |
| RTM-011 | Credentials protected | WP2/WP9 | Keychain isolation + redaction |
| RTM-012 | Preserve existing capabilities | WP0/WP13 | Baseline + targeted regression |

### Module scope and safety contracts

| Module | First delivery | Deferred/excluded | Mandatory outcome and source anchors |
| --- | --- | --- | --- |
| Agent / WP3 | Provider registry; installed executable/version discovery; trusted structured launch template; metadata session index; optional tmux association; terminal open; state evidence; notifications | Provider-specific waiting/needsAttention, usage/cost/history P1; no chat UI, private state modification or auto-answer | Missing/changed CLI degrades independently; deduplicate sessions; PID + start time + executable identity; process/tmux presence does not establish precise task phase. `docs/02-模块PRD-SDD/01-Agent管理中心.md:21`, `:31`, `:72`; `docs/02-模块SDD/01-Agent-Center-SDD.md:50` |
| Worktree / WP4 | Registered repository discovery; list/create/open/inspect; dirty/untracked/merge state; safe deletion | No automatic merge/push/conflict repair; branch deletion separate; default no `--force` | Canonical paths, no existing-path overwrite, no main checkout deletion, no symlink escape; inspect again before delete; block dirty/untracked/unmerged/active Agent; lock per repository and operation ID; no auto-delete on Agent completion. `docs/02-模块PRD-SDD/02-Git-Worktree管理.md:10`, `:33`, `:55`; `docs/02-模块SDD/02-Worktree-SDD.md:41`, `:50`, `:62` |
| Workspace / WP6 | Project registration, profiles, versioned YAML, dependency batches, preflight plan/confirmation, health checks, reverse-order stop, progress/cancel | Arbitrary shell strings and silent destructive/remote actions excluded | Reject invalid schema/cycles/unknown dependency before command; maxParallel; failed upstream blocks downstream; compensation/Stop affect only resources created or managed by this operation, preserve preexisting external service; manifest secrets only references. `docs/02-模块PRD-SDD/03-Project-Workspace.md:29`, `:50`; `docs/02-模块SDD/03-Project-Workspace-SDD.md:45`, `:55`, `:70`, `:74` |
| Container / WP7 | Local CLI/context/socket discovery; list/inspect/start/stop/restart; ports, bounded logs, low-frequency stats/health | Images/Volumes/Networks/Compose/exec P1; remote host, auto-prune and auto-volume deletion excluded | Colima controls VM, Docker adapter controls resources; structured version-aware CLI first, Engine API later; no hardcoded single socket or manifest-overridden host; running != healthy; final state reprobe; dangerous operations separate enabled capability and confirmation. `docs/02-模块PRD-SDD/04-Container管理.md:5`, `:10`, `:15`, `:31`; `docs/02-模块SDD/04-Container-SDD.md:14`, `:34`, `:57` |
| Doctor / WP8 | Independent read-only checks for platform/tools/PATH/ports/project and explicitly supplied network target; findings and Markdown export | Repair execution, system upgrade/cache deletion/PATH or profile edits excluded | Every finding has command, exit code, bounded redacted output/time; not-installed => skipped; finite concurrency/timeout/cancel; no duplicate check; remediation is preview only. `docs/02-模块PRD-SDD/05-Environment-Doctor.md:9`, `:22`, `:28`, `:38`; `docs/02-模块SDD/05-Doctor-SDD.md:23`, `:25`, `:54` |
| GitLab / WP9 | Configured HTTPS instance, connection test, Keychain token, bounded project/MR/pipeline/jobs pagination, favorites and low-frequency refresh | Multi-instance/review inbox/webhook P1; create/comment/merge/pipeline writes excluded | User-approved host/CA only; no credential-bearing URL; no cross-host auth redirect; 401/403 no auto-retry, 429 Retry-After, bounded 5xx backoff and cancellation; TTL visibly Stale; cache only needed fields. `docs/02-模块PRD-SDD/06-GitLab集成.md:10`, `:38`, `:49`, `:54`; `docs/02-模块SDD/06-GitLab-SDD.md:18`, `:30`, `:41` |
| Logs / WP10 | Explicit source registry; bounded tail/filter/keyword/selected-copy, associations and diagnostic context export | Regex/time-range/multi-pane/cluster/AI-prompt P1; no implicit full transcript or raw long-term DB | File offsets and rotate/truncate recovery; process output only own managed child; independently bounded buffers; redaction before persistent/cache/export boundary; ANSI/control safety; no Home scanning; user chooses output location. `docs/02-模块PRD-SDD/07-Log-Center.md:15`, `:29`; `docs/02-模块SDD/07-Log-Center-SDD.md:18`, `:20`, `:34`, `:47` |
| TLS / WP11 | Explicit host:port probe; PEM/DER public cert import; parsed metadata/chain; separate hostname/validity/system trust and handshake report | CSR/revocation/mTLS/P12 private-key handling P1/future review; no scan or private-key export | Preserve DNS/TCP/TLS/trust stage failures; system trust is policy/time-based evidence; system Security/Network preferred, no own crypto; timeout/cancel; P0 explicitly imports no private keys. `docs/02-模块PRD-SDD/08-TLS-PKI-Inspector.md:11`, `:20`, `:24`; `docs/02-模块SDD/08-TLS-PKI-SDD.md:13`, `:38`, `:45`, `:52` |
| CLI/MCP / WP12 | Common application services, structured CLI `--json`, 11 read-only MCP tools, stdio JSON-RPC | Write tools, arbitrary command/path, raw Keychain/full-log export, daemon/listening port excluded | CLI JSON includes schemaVersion/observedAt/data/warnings and exit codes 0/2/3/4/5/6; MCP schema/timeout/byte/resource/error limits; protocol-only stdout, stderr diagnostics; EOF/TERM cancel and exit; clients isolated. `docs/02-模块PRD-SDD/09-CLI-MCP-Bridge.md:10`, `:29`, `:51`; `docs/02-模块SDD/09-CLI-MCP-SDD.md:12`, `:23`, `:33`, `:38` |

MCP tool set: `get_system_status`, `list_services`, `inspect_service`, `list_ports`, `list_projects`, `inspect_project`, `list_agent_sessions`, `list_worktrees`, `run_environment_doctor`, `get_log_excerpt`, `inspect_tls_endpoint` (`docs/02-模块SDD/09-CLI-MCP-SDD.md:26`). Network-effect read tools still require validated explicit target/resource scope; “read-only” does not authorize arbitrary network probes.

## Explicit architecture and UX baseline

- Recommended native SwiftUI/AppKit, Swift 6 with existing language/platform support preserved; public Foundation/AppKit/Security/Network; URLSession; XCTest/Swift Testing (`docs/01-架构/01-总体技术架构SDD.md:14`). The imported ADR native framework/SQLite/registry/host/logging/stdio/helper decisions are mostly **Proposed**, while argv safety and no unilateral minimum-OS increase are Accepted (`docs/01-架构/02-ADR技术决策.md:3`, `:9`, `:24`, `:59`). Do not promote proposed storage/path changes to accepted migration.
- Presentation/Application/Domain/Adapter/Infrastructure layers, directory/SPM boundaries first; no giant ViewModel, cross-module internal VM/DB/adapter calls or small-module subprocesses (`docs/01-架构/01-总体技术架构SDD.md:36`, `:48`; `docs/01-架构/06-模块间接口契约.md:5`). Shared service/query protocols plus events connect Project/Repository/Worktree/Session/Service/Host/Container/Log/Finding (`docs/01-架构/06-模块间接口契约.md:11`, `:40`).
- Observation carries state/source/confidence/observedAt/expiresAt/lastError; source confirmed/inferred/unknown; expiry cannot stay Healthy (`docs/01-架构/03-领域模型与事件契约.md:69`). Event envelope has eventID/type/schemaVersion/time/sourceModule/correlationID, no secret payload; transient bus, idempotent subscribers, finite/cancellable work (`:85`, `:103`).
- Process requests are independent executable/argv/cwd/minimal environment, bounded two-stream capture/timeout/cancel, no token argv/shell/startup script/full GUI-env inheritance (`docs/01-架构/01-总体技术架构SDD.md:52`). Preserve stronger current positive-PID termination boundary (see conflicts below).
- User settings and historical indexes are separate from project manifests and Keychain. Proposed `OhMyTools` application-support/log paths are explicitly subject to local audit (`docs/01-架构/04-配置与扩展机制.md:5`, `:11`). Migration is backup, version-by-version, checked temporary write/atomic replace, failed rollback; preserve unknown/future configuration rather than silent downgrade (`:32`; `docs/04-质量/02-发布与运行保障.md:16`, `:25`). Project cwd restricted to canonical root unless user authorizes exception; config cannot self-grant command/destructive power (`docs/01-架构/04-配置与扩展机制.md:61`). No arbitrary dynamic third-party native plugins in V2.x (`:74`).
- App startup migrates/registers enabled modules then probes; shutdown rejects commands, cancels polls/network/subscriptions/windows, handles only owned children and flushes necessary data (`docs/01-架构/01-总体技术架构SDD.md:82`). No new resident daemon by default (`docs/01-架构/02-ADR技术决策.md:54`).
- Main navigation: Overview, Agents, Workspaces, Projects, Containers, Monitor, Doctor, GitLab, Developer Tools, Integrations, Settings. Complex management in main window, compact menu-bar status and “Open main window” (`docs/00-总纲/01-产品总体规划.md:101`; `docs/03-设计/01-UI-UX设计规范.md:19`, `:74`). Preserve current icon-only native menu identity per `.trellis/spec/mac-devpilot/native/contracts.md:68`.
- System light/dark, SF Pro/SF Mono, restrained indigo/status palette, text+icons, search/list/detail/inspector, keyboard/VoiceOver/reduced-motion; first-use per-module enablement (`docs/03-设计/01-UI-UX设计规范.md:9`, `:23`, `:79`, `:89`). Stitch prompt describes future design output covering every page/state/design tokens; it is neither an existing UI artifact nor a user instruction to generate now (`docs/03-设计/02-Google-Stitch设计提示词.md:25`, `:57`).

## Original DAG and work-package deliverables

Source: `docs/05-执行/01-Trellis任务DAG.md:10`; preserve IDs to keep imported references valid.

| WP | Deliverable | Original prerequisites |
| --- | --- | --- |
| WP0 | Read-only repo/build/OS/architecture/features/config/executor/logs/tests/packaging audit | — |
| WP1 | PRD/SDD reconciliation, architecture/ADR/model/boundary/risk review | WP0 |
| WP2 | Executor/locator/config migration/EventBus/scheduler/credentials/redaction/audit | WP1 |
| WP3 | Agent provider discovery/session/launch/evidence/notifications | WP2 |
| WP4 | Git list/create/inspect/safe-remove/UI | WP2 |
| WP5 | Agent Task ↔ Worktree binding and parallel E2E, retain on completion | WP3, WP4 |
| WP6 | YAML/profile/service-DAG/start-stop-health and old-service adaptation | WP2 |
| WP7 | Docker host/inventory/lifecycle/logs/stats/ports | WP6 |
| WP8 | Read-only checks/finding/report/remediation advice | WP2 |
| WP9 | Keychain-backed GitLab read API/pagination/rate limits | WP2 |
| WP10 | Explicit bounded file/Docker/process log adapters and export | WP2 |
| WP11 | Public certificate/parser/probe/host/expiry/trust/report | WP2 |
| WP12 | CLI/MCP stdio/Schema/safety | WP3, WP4, WP6, WP7, WP8, WP9, WP10, WP11 |
| WP13 | Cross-module E2E, P0/P1, performance and security | WP5, WP7, WP8, WP9, WP10, WP11, WP12 |
| WP14 | Release/sign/notarize-if-required/migration/user docs | WP13 |

Original explicit edge set (28 edges):
`WP0→WP1`, `WP1→WP2`, `WP2→WP3`, `WP2→WP4`, `WP3→WP5`, `WP4→WP5`, `WP2→WP6`, `WP6→WP7`, `WP2→WP8`, `WP2→WP9`, `WP2→WP10`, `WP2→WP11`, `WP3→WP12`, `WP4→WP12`, `WP6→WP12`, `WP7→WP12`, `WP8→WP12`, `WP9→WP12`, `WP10→WP12`, `WP11→WP12`, `WP5→WP13`, `WP7→WP13`, `WP8→WP13`, `WP9→WP13`, `WP10→WP13`, `WP11→WP13`, `WP12→WP13`, `WP13→WP14`.

Count verified by parsing the imported Mermaid edge lines; validate the integrated planning DAG separately.

DoD: updated requirements/design, implemented code, unit/adapter/real applicable integration/UI/security proof, complete redacted error/log states, no unexplained TODO, secret-free commit (`docs/05-执行/01-Trellis任务DAG.md:111`). Independent code execution lanes require separate Worktrees and no shared-file concurrent ownership (`:5`, `docs/05-执行/02-Codex总执行提示词.md:50`). This source does not require separate Worktrees for read-only researchers writing disjoint task research files.

## Acceptance gates

Source: `docs/04-质量/01-测试策略与验收门禁.md:14`.

| ID | P0 gate | Required proof | WPs |
| --- | --- | --- | --- |
| Q-001 | Existing feature regression | Colima/dsh/Ports/Smart Break core scenarios | WP0/WP2/WP13 |
| Q-002 | Command safety | Shell/argv injection cases | WP2/WP3/WP4/WP6/WP7 |
| Q-003 | Lifecycle | No owned pending task/window on App exit | WP2/WP13 |
| Q-004 | Worktree | Dirty/untracked/main checkout deletion blocked | WP4/WP5 |
| Q-005 | PID | Reuse cannot signal wrong identity | WP2/WP3/WP5 |
| Q-006 | Secret | No token/password/private key in logs/reports | WP2/all |
| Q-007 | Docker destructive | Volume/prune requires confirmation | WP7; unsupported scope must be explicitly disabled/tested |
| Q-008 | GitLab | Read-only; 401/403/429/pagination | WP9 |
| Q-009 | Log | Bounded streaming of large file | WP10 |
| Q-010 | TLS | Separate host/expiry/trust failures | WP11 |
| Q-011 | MCP | Read-only; no listener; clean stdout | WP12 |
| Q-012 | Migration | Old config migration/failure rollback | WP2 |
| Q-013 | Permission | Missing permissions degrade independently | WP2/all |
| Q-014 | Unknown | No Healthy without evidence | WP2/all |
| Q-015 | Architectures | Validate supported arm64/x86_64 matrix | WP0/WP13/WP14 |
| Q-016 | Performance | Establish idle/poll/large-list budgets from target Mac | WP0/WP13 |

P1 scenarios: 3–5 Agents; Git Worktree create/delete stress; DAG concurrency/cancellation; many containers; multi-instance GitLab/rate recovery; log rotation/truncation; TLS boundaries; concurrent MCP clients (`:35`). Evidence includes ID, OS/architecture, steps, expected/actual, exit code and artifact paths (`:46`). Any P0 failure blocks merge/release; skipped tests stay skipped; mocks cannot replace actual macOS integration (`:51`). Native release signing/notarization/install-upgrade-uninstall/rollback SHA proof is conditional on approved delivery scope (`docs/04-质量/02-发布与运行保障.md:10`).

| E2E ID | Scenario | Observable result / WP |
| --- | --- | --- |
| E2E-01 | Two providers in separate Worktrees, stop one, safe cleanup | No shared cwd, wrong signal or code loss / WP5 |
| E2E-02 | Project DB/backend/frontend, failed upstream and compensation | Correct dependency order, external resources preserved / WP6 |
| E2E-03 | Owned port-conflict diagnostic context | Linked port/PID/log/finding and no secret/no auto-kill / WP8/WP10 |
| E2E-04 | Owned local Docker lifecycle/stats/logs/ports | Final state and volume capability confirmation / WP7 |
| E2E-05 | Authorized GitLab fixture/instance | Read data, auth/limit/timeout/page/Stale, no remote write / WP9 |
| E2E-06 | Controlled TLS fixture endpoints | Correct valid/expired/mismatch/CA/chain/DNS/TCP / WP11 |
| E2E-07 | stdio tools, nonexistent write, traversal/huge output | Clean stdout, PolicyDenied, truncate/exit / WP12 |
| E2E-08 | Exit during Agent/tail/health/break/refresh | Cancel owned work/windows, no orphan; no expired state restore / WP13 |

Source: `docs/04-质量/03-端到端验收场景.md:3`, `:17`, `:30`, `:41`, `:50`, `:58`, `:63`, `:72`.

## Reconciliation items and source gaps

These are evidence-backed design refinements or deferred phase decisions; do not manufacture process questions.

1. **Agent state contradiction.** Global domain text says only process existence yields `unknown` (`docs/01-架构/03-领域模型与事件契约.md:63`), and Agent PRD likewise says weak evidence => Unknown (`docs/02-模块PRD-SDD/01-Agent管理中心.md:33`, `:37`). Detailed Agent SDD permits `running / inferred` on only process existence (`docs/02-模块SDD/01-Agent-Center-SDD.md:59`). Recommendation: strict global/PRD rule for task phase, separate ProcessAlive evidence/status so no false Agent activity. Document WP1 reconciliation; no need to ask owner unless they explicitly want a weaker product meaning.
2. **Agent Stop wording versus stronger existing contract.** Source PRD says associated process tree (`docs/02-模块PRD-SDD/01-Agent管理中心.md:79`) and SDD proposes managed `terminate` or proven groups (`docs/02-模块SDD/01-Agent-Center-SDD.md:81`). Current `.trellis/spec/mac-devpilot/native/processes.md:35` forbids Foundation `Process.terminate()` or process groups/descendants and permits only held positive-PID SIGTERM after fresh identity; actual `apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ProcessExecutor.swift:243` documents this. Recommendation: preserve exact current ownership boundary; independently validated official Provider stop may be a later capability. Do not widen termination merely to fit source prose.
3. **Private-key import ambiguity.** TLS PRD security discusses P12/PFX (`docs/02-模块PRD-SDD/08-TLS-PKI-Inspector.md:36`), but detailed SDD expressly says P0 no private-key import and future mTLS/P12 needs separate review (`docs/02-模块SDD/08-TLS-PKI-SDD.md:52`). P0 public PEM/DER only resolves conservatively without additional owner choice.
4. **P0/P1 scope labels.** Container PRD lists lifecycle P0 (`docs/02-模块PRD-SDD/04-Container管理.md:10`); detailed SDD labels SafeWrite lifecycle P1 (`docs/02-模块SDD/04-Container-SDD.md:37`). Global permission default controls behavior regardless of feature priority. Clarify feature scope priority separately from capability risk; local lifecycle remains specified scope after enablement, destructive features deferred.
5. **P0 Docker gate tests deferred features.** Q-007 and E2E-04 mention Volume/prune/volume-confirmation, while Images/Volumes/Networks are module P1. First-release gate should prove capabilities absent/disabled and cannot be triggered; full delete acceptance applies only when feature shipped. Never label unsupported delete as successful delete.
6. **Ordering descriptions conflict.** Mermaid permits WP6/WP8–11 after WP2; prose execution order serializes Agent/Worktree/WP5 first (`docs/05-执行/01-Trellis任务DAG.md:18`, `docs/05-执行/02-Codex总执行提示词.md:50`). Original DAG is minimum dependency set; roadmap gives recommended release sequencing. For integration-complete Doctor/DockerLog, explicit additional integration dependencies on WP7 are sensible but must be marked local planning additions, not original edges. Partial adapters can be deferred/disabled until providers ready.
7. **Release QA placement.** One WP13/WP14 at roadmap end does not mean V2.0–V2.3 ship without quality gates. Require milestone-specific Q applicability/exit proof for each release and full integrated WP13/WP14 at V2.4; stage unsupported features as N/A with explanation rather than fabricated PASS.
8. **Storage and identity remain proposals.** SQLite, new `OhMyTools` paths/CLI/Core names are Proposed/source recommendation; source tells local audit to decide compatibility. Current DevPilot app identity, existing JSON/UserDefaults/versioned envelopes and shipped helper must be preserved unless owner later chooses explicit migration/rebranding. Do not install an SQLite dependency now.
9. **Agent stop/exit tension.** Source requires App exit stop own children but terminal/tmux Agents may be intentionally persistent; first draft must state which launch modes remain supervised and how exit handles TERM-ignoring children. Current executor honestly reports `cleanupPending`; hard guarantee “no child remains” cannot be satisfied by broad kill. Research owned finite fixtures at WP0/WP3; define lifecycle policy before this capability ships, defer unsupported launches rather than relax safety.
10. **Unquantified limits.** CPU/memory refresh budgets and Doctor Basic limit are intentionally not numerical yet; schema and log/network/parser byte caps, TTL and maxParallel need measurable values from WP0/WP1 test baseline. Do not invent absolute performance claims. GitLab suggested 5s connection/15s request is a configurable baseline (`docs/02-模块SDD/06-GitLab-SDD.md:32`).
11. **Spec/version detail gaps.** Provider official flags/versions, GitLab pagination/retry semantics, Docker output/capabilities, Security/Network minimum-OS APIs and current MCP framing/version must be checked in official docs and controlled tool probes at owning WP. Imported external reference URLs/date are reference only; no fresh verification in this source research (`docs/06-参考/01-开源项目与技术参考.md:3`).
12. **Source metadata uneven.** README mandates version/status/owner/module/changelog/evidence per doc (`README.md:86`), while most source docs only have a title. Preserve imported bytes, record the review status in local planning metadata rather than rewrite the original audited package.

## Owner decisions versus already specified choices

Already specified: native local control plane; roadmap sequencing; preserve working old features/architecture/minimum OS; safe structured commands; explicit risk tiers; only public certs at P0; first GitLab/Doctor/MCP read-only; local Docker; independent tasks; no automatic transcripts/telemetry/repair/prune/merge/publish. These do not require re-confirmation merely because ADR entries are Proposed.

Owner decision only if change is proposed: app rebrand/identity/storage migration, higher minimum OS or dropping Intel, new always-on daemon, additional launch/stop authority, changing staged roadmap to all-at-once, production/credentialed test host access, remote writes or destructive feature expansion. Current planning can retain compatibility and defer those changes without asking users to confirm repository facts. Final Trellis artifact review remains the subsequent implementation transition gate.

## Caveats / Not Found

- This research did not run builds, tests, app lifecycle, CLI Provider scans, real service/engine queries, Keychain or external network; source/contract evidence is not acceptance evidence.
- Public-source 404 note does not establish repository nonexistence. Current local native package compatibility is owned by the separate repository research lane.
- Full DAG/scope/gate data must be validated mechanically by the parent; no unsupported original-edge additions should be hidden.
