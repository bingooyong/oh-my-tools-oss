# Service catalog, configuration and managed tmux

## 1. Scope / Trigger

Applies to the configuration-driven Services settings/menu and the local Colima/tmux runtime in `apps/mac-devpilot/`. Read [domain](domain.md), [processes](processes.md), [legacy service controls](lifecycle-settings.md), [authorization](tmux-authorization.md) and [Ports](ports.md) first. This spec describes the current implementation; it does not close the broader original DP-05/07/08 tasks or certify delivery.

`ServiceCatalogModel` and `LocalServiceCatalogRuntime` replace fixed service rows in the production UI. The original dashboard remains a bounded compatibility bridge for exact dsh controls and its Ports reservation. `TmuxProcessAdapter` retains its read-only contract; managed start/stop is implemented separately. The Runner now has a fixed managed-launch entry point with authenticated transport; historical metadata-only evidence does not verify this path.

## 2. Signatures and ownership

```swift
ConfigRepository(directory:)
repository.load() -> ConfigRepositoryState
repository.initializeIfMissing(_:)
repository.save(_:expectedRevision:)
repository.importConfiguration(_:expectedRevision:)
repository.exportConfiguration() -> Data
repository.approve(serviceID:expectedRevision:)
repository.trustedServiceIDs(expectedRevision:) -> Set<String>
ServiceExecutionDigest.make(service:toolPaths:)
ServiceEditorDescriptor.forService(_:)
ServiceEditorDraft.definition(in:)
ServiceEditorDraft.duplicated(existingServices:identifier:)
ServiceCatalogControlling.updateConfiguration(_:)
ServiceCatalogControlling.observe(service:snapshot:)
ServiceCatalogControlling.start(service:snapshot:)
ServiceCatalogControlling.prepareStop(service:snapshot:)
ServiceCatalogControlling.stop(_:service:snapshot:)
ServiceCatalogControlling.cancelStop(_:)
ServiceCatalogModel.prepareStop(serviceID:owner:)
ServiceCatalogModel.confirmStop(owner:proposalID:)
ServiceCatalogModel.cancelStop(owner:)
LocalServiceCatalogRuntime.legacyConfiguration(in:)
ManagedTmuxController.protectedFootprints()
```

The code uses compiled `ServiceKind` dispatch and `ServiceEditorDescriptor`, not the planning draft's proposed `ServiceDriverRegistry` protocol. `ServiceCatalogModel` owns ID-indexed observations/busy state, immutable operation snapshots and the per-App startup batch. Keep view drafts separate from active definitions and from service authority.

`CatalogServiceObservation` and `ManagedServiceObservation` carry optional `http: LoopbackHTTPObservation? = nil`. It is display evidence (`statusCode: Int?`, `error: DomainError?`), never a credential or operation grant. The catalog exposes `statusTitle` and `detailMessage` so the native card uses one diagnostic mapping.

## 3. Configuration, trust and migration contracts

- The sole service-definition file is `~/Library/Application Support/MacDevPilot/config.yaml`. The same directory contains `config.previous.yaml`, `config.last-good.yaml` and `service-trust.json`. UI preferences use only `devpilot.services.preferences`; Ports preferences and SMAppService login state remain independent.
- `CatalogPrivateDirectory` holds a directory FD, validates path/held device+inode, owner and exact 0700 permissions; files must be current-user-owned 0600 regular files, single-link and at most 1 MiB. Reject unsafe storage without chmod, unlink or reading raw values into diagnostics.
- Strict `ConfigurationCodec`/`ConfigurationValidator` remain the schema v1 boundary. Unsupported version/kind/field or malformed YAML retains raw bytes and produces no active snapshot. `snapshot` may hold last-good **display-only** data; all action consumers require `activeSnapshot`. Unknown driver summaries do not activate known entries from an otherwise rejected document.
- Save compares the original byte revision, backs up the exact original bytes, writes/syncs a private temporary file, rechecks the destination, publishes with rename and syncs the directory, then reads back. Initial publication uses exclusive link/create behavior and must not overwrite a concurrent first writer. There is a residual POSIX check-to-replace race; this is not cross-process CAS or immunity to arbitrary same-UID mutation.
- A valid load preserves its exact bytes as last-good. `config.previous.yaml` is the pre-save/import source, not a general history of every external edit. Raw source access is explicit and must never enter logs/previews.
- Loading, watching, importing, exporting, saving, approving and display preference edits cause no configured probe, lifecycle action or login registration. The App-owned watcher reloads every two seconds. Runtime configuration updates may resolve fixed tools and invalidate internal proofs, but may not execute configured commands. Menu observation is a separate visibility-owned loop with bounded query batches.
- Local trust binds service ID + complete driver configuration + tool paths. Name/enabled/display preference edits do not change this execution digest; disabled services are excluded from trusted startup candidates. Complete `ConfigSnapshot.digest` still binds operation authority and invalidates pending confirmations on any document revision change. Never substitute trust-list display state for a fresh repository check before Start.
- Trust records are local private JSON; malformed trust fails closed and is preserved. Import clears approvals even when definitions are identical. Removed or changed plans lose their retained approval; changing them back must not recreate it automatically.
- Export produces a disabled template: all services `enabled=false`, every argument and environment value `<redacted>`. Retain only definition fields, with no local trust, PID, nonce, ownership or UI preferences. Names, paths, keys, health/port and tool-path metadata remain, so do not describe export as removing every possible sensitive identifier or as an executable backup. Imported input is not forcibly disabled, but grants no trust or action.
- Missing config may be initialized from `ServiceCatalogMigration.makePlan(legacy:)`. Only after exclusive write/readback and matching the planned document may `ServiceCatalogPreferencesStore.migrateIfMissing` publish migration completion. Preserve legacy keys and embed their exact binary-plist backup; never overwrite an existing envelope. Migration does not grant trust. File and UserDefaults writes are not a distributed transaction; do not silently mark partial migration complete.
- UI preference envelope schema1 stores visible/autoStart/favorite/sortIndex by stable ID, migrationCompleted and optional legacyBackupBase64. Enforce 256 KiB and 1,000 entries; preserve corrupt/future values and disable auto-start on read-only fallback. Explicit preference saves compare revision; do not claim UserDefaults CAS or crash durability.

## 4. UI and driver contracts

- Top-level settings are General / Services / Ports. Services are rendered from an ID-keyed catalog with one draft per ID, name/ID search, enabled/favorite/kind filtering, favorite-first/sort-index ordering and bounded scrolling. Rename preserves identity and preferences. Duplicate creates a distinct ID and runtime identity, starts disabled, and does not clone execution trust.
- Compiled descriptors define finite field types, required/read-only status, grouping and sensitivity. Both YAML and editor saves validate the complete document, including duplicate IDs and profile/session identities. No remote field schema, script evaluation, arbitrary SwiftUI or `[String: Any]` driver extension.
- Arguments/environment values are masked by default; explicit local editing can reveal them. A command preview shows only program name and counts. Keep this distinct from Ports process details, which never publish raw argv/environment.
- Services definition edits require Save. Display/autostart/favorite/order preferences save immediately. External updates leave dirty drafts intact and conflicting; reload/discard must be explicit. Delete/disable/hide never sends Stop or removes project/log files. Orphaned running service records remain protected.
- An enabled untrusted service retains a visible “启动…” action that opens Services settings at its exact stable ID; navigation never approves or starts. `SettingsWindowController.showService(_:)` reveals the requested ID, clears hiding search/filter values, and reuses its retained editor/navigation/window without discarding other drafts. Service settings exposes status, explicit refresh and Start/Stop using the same catalog APIs. New/dirty/conflicting drafts, disabled/read-only/busy entries cannot start; persisted trust and observed capability are both required. No configured polling is added merely by loading or editing configuration.
- Each menu/settings surface owns a stable UUID for stop preparation. `stopConfirmationOwner` plus the proposal ID bind presentation/confirm/cancel to that surface. Only the initiating surface displays the same-window overlay; closing/changing that surface cancels its own preparation or proposal. A hidden menu cannot cancel the settings window's Stop. Cancellation invalidates pending async preparation and cancels any late proposal, retaining busy until the bounded query returns; never release a newer operation or leave a stale owner blocking further work. Global configuration invalidation may still cancel all pending confirmation. These UI tokens do not replace the runtime ownership proof.
- App startup captures enabled + opted-in IDs once after initial load, then uses the normal trust/runtime Start path. A later preference change, save or import cannot join that startup batch. Explicit action tasks outlive menu dismissal; stale observations cannot overwrite a newer catalog generation.
- Preserve typed `DshLifecycleError.message` through legacy Start/Stop and stop preparation; messages contain fixed descriptions only, never command output or business logs. A failure after creation must say the service may already be running. UI labels retained operation feedback as “上次操作” and shows the current HTTP observation independently; refresh must not disguise an old operation failure as the current service state.
- Preserve HTTP diagnostics across both the legacy dsh bridge and managed probe/start-wait results. Only `.unhealthy` with an error-free HTTP401/403 changes its display title to “需要认证”/“访问受限”. Keep the underlying state, configured allowed-status ranges and `canStart`/`canStop` unchanged. A browser's authenticated GET may work while the anonymous HEAD receives401; do not read browser credentials or silently accept401 as healthy. Port conflict/external/unknown and transport errors take precedence; explicit runtime/operation messages take precedence over generated HTTP detail. Configuration trust is separate from server authentication.

## 5. Runtime and exact dsh compatibility

- `LocalServiceCatalogRuntime` dispatches Colima by configured profile; ordinary `tmuxProcess` uses `ManagedTmuxController`. Unavailable tools/runtime yield typed unavailable state, never a fake successful command.
- The legacy path requires enabled ID `dsh.web`, default `ToolPaths()`, and **entire** config equality with `ServiceCatalogRecipes.dsh` for that working directory and either skipBuild value. A copied ID or edited executable/argv/environment/session/log/ports/health/safety/tool path cannot use the external dsh stop proof. A recipe-shaped editor toggle alone grants no compatibility or ownership.
- Preserve PNPM_HOME removal, dependency-precheck override, Corepack network/download-prompt disabling and the derived patch path in the exact recipe. The legacy Stop continues to share the dashboard reservation with Ports; it does not make external sessions generically managed.
- Generic tmux uses the private `devpilot-managed` socket and `/dev/null` tmux config. Start checks definite session and expected-port absence with fresh inventory. An existing server must match a stored server identity; an unrecorded/external same-name session is not adopted. Read-only queries use `-N`.
- tmux sees only fixed Runner path, bounded request ID and private socket path. Configured executable/argv/env/cwd travel in a framed structured launch envelope, never through tmux grammar or a shell. Runner resolves/validates the complete plan from the immutable snapshot and controlled base environment, including requested/runtime executable stamps, before execve.
- App↔Runner transport uses a 0700 private per-request directory, 0600 UNIX socket, `getpeereid` + `LOCAL_PEERPID`, native birth/path/cwd/UID rechecks, bound frames and deadlines. Host checks exact Runner peer/pane; Runner checks the bundled host path. A ready/execute handshake and one-use `LaunchAuthorizationBroker` prevent a raw CLI launch request from executing a plan. Record ownership and start audit before the final commit; do not persist handshake nonce or business values.
- `ManagedOwnershipStore` persists per-service records under `ManagedServices/`, keyed by SHA-256(serviceID), separate from YAML. Bind execution digest, private socket, session/window/pane IDs, creation identity, server/Runner birth, runtime file stamp and directory. Exec retains the birth but changes executable; persist active identity only after observing it. A pending record can recover only its exact birth/runtime/pane, not a discovered replacement.
- Running requires verified ownership, expected listeners belonging to the verified process chain, configured loopback HTTP success and post-HTTP identity/socket checks. Startup timeout is not proof the process exited; keep observed status and typed failure.
- Stop binds a private single-use confirmation to the complete pane/root/server/member/socket proof, snapshot generation and both wall/monotonic 30-second deadlines. Revalidate the full proof, append intent, revalidate after that await, then send exactly one C-c to the verified pane. Reprobe for up to five seconds; no kill-server, discovered-PID TERM, group signals or automatic escalation. Submission is distinct from observed shutdown. Final native checks and tmux command submission are not atomic.
- Runner writes stdout/stderr only to the explicitly configured current-user-owned 0600, nonsymlink single-link log file. Parent directory must exist; do not read logs into IPC, audit, screenshots or diagnostics. Log rotation is not implemented here.

## 6. Ports integration

`CatalogServiceAssociations` wraps existing associations and adds every recorded managed footprint, including entries removed/disabled from config. It only restricts generic TERM; **no generic managed-service Stop route is wired in Ports**. Generic service Stop is available through catalog cards. Keep exact legacy dsh routing only while its complete configuration still qualifies.

Unreadable/contradictory managed records or incomplete associations cannot establish that a process is unassociated. Fail closed for affected ordinary-termination eligibility; preserve already independently established protection. Do not promote a port/name/config match to ownership. Restoring or deleting YAML must not remove the safety effect of surviving ownership records.

## 7. Validation and known limits

| Case | Required outcome |
| --- | --- |
| New Node/Python `tmuxProcess` instance | Same schema/editor/runtime, no App-specific view or rebuild; initially disabled/untrusted |
| Invalid or newer YAML, unknown kind | Original preserved, last-good display only, no active commands |
| External revision change with dirty draft | Refuse overwrite; retain draft and show conflict |
| Import identical definitions | Clear approvals, no probe/start/stop |
| Config change during confirmation/handshake | Revoke stale authority; zero stale submission |
| External session, replaced runtime, changed birth/chain/socket | Refuse ownership-dependent operation |
| Invalid audit storage before stop | Zero stop submission |
| Deleted/disabled managed service | No implicit stop; private footprint remains protected from ordinary Ports TERM |
| Export | Disabled, all argv/env values redacted, no authority/runtime state |
| Unhealthy HTTP401 /403 | Authentication/access explanation; no new Start/Stop/ownership authority |
| HTTP405 /500 /timeout | Preserve HTTP status or typed timeout; no GET fallback or response-body diagnostics |
| Port conflict with stale HTTP401 | Keep conflict title; HTTP evidence cannot override it |
| Untrusted dsh Start… while settings shows Colima/another pane | Reveal dsh Services entry, preserve drafts; no approval/start |
| Settings-owned Stop while menu disappears | Keep settings proposal; zero menu cancellation or duplicate submission |
| Navigation/close while Stop preparation is awaiting | Revoke that surface request; cancel late proposal, zero Stop |
| Stale owner/proposal confirmation or unsaved draft Start | Refuse without runtime submission |

Required regression surfaces: `ConfigRepositoryTests`, `ServiceCatalogStorageTests`, `ServiceCatalogModelTests`, `ServiceEditorTests`, `ManagedRuntimeTests`, `CatalogServiceAssociationsTests` and isolated `Tests/ManagedRuntimeHarness/`. Keep real lifecycle tests on private tmux/dynamic ports/finite owned fixtures. Validate the published YAML with the production codec, not just a permissive YAML parser. Full Swift6 tests, four architecture/configuration builds, bundle/helper refusal and actual isolated native UI evidence remain separate gates; existence of tests/docs is not a PASS record.

HTTP diagnostics regressions must exercise the actual `LocalServiceCatalogRuntime.observe` legacy bridge using injected session/listener/HTTP providers, plus401/403/405/500, no response, timeout, message precedence and unchanged action flags. Native settings harness renders synthetic401/403 service cards. The real owned managed-runtime harness must retain HTTP204 through start and probe, and HTTP503 through startup timeout. These tests use private fixtures, never production service lifecycle actions.

Good case: unhealthy401 preserves the HTTP observation and displays its authentication meaning. Base case: absent HTTP evidence retains the existing status title and runtime message. Bad case: stale401 accompanying a port conflict cannot hide that conflict or grant Stop. Wrong: map all401 responses to `.running`. Correct: retain `.unhealthy` unless the configured health policy accepts that response, and separately display its authentication meaning.

No new schema version is introduced merely for UI preferences. The broader original Runner/configuration tasks stay open until their own requirements are proven. No force, root elevation, remote driver/plugin download or cloud sync. Intel/macOS14 runtime and actual VoiceOver acceptance require their own evidence; the user deferred VoiceOver for the prior local release, not a fabricated pass.

Navigation/action regressions belong in the native settings harness; async owner/proposal cancellation races belong in `ServiceCatalogModelTests`. Automated suites use isolated fixtures. A separately and explicitly authorized live-service acceptance may drive the installed App's real controls and record session/port/PID/anonymous HTTP evidence; preserve raw config privately, avoid credentials/business output, and record each actual action/result separately from synthetic test claims. Routine build/smoke commands must never mutate production services.
