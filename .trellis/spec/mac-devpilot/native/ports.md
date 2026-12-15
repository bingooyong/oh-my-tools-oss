# Ports inventory contracts

## 1. Scope / Trigger

Applies to the Ports Core inventory, preferences, native UI and guarded actions. Frozen planning contracts remain in `.trellis/tasks/archive/2026-11/11-10-devpilot-ports/research/contracts.md`; this spec records verified implementation details as slices land.

## 2. Signatures

```swift
LsofListenerParser.parse(_ data: Data) -> LsofListenerParseResult
ListenerScanning.scan(scope: PortScanScope) async -> ListenerScanResult
LegacyPortInspector(scanner:scope:).inspect() async -> PortInspection
PortInventoryService.snapshot(refresh:scope:) async -> PortScanSnapshot
PortInventoryProviding.freshSnapshot(scope:) async -> PortScanSnapshot
PortInventoryService.cachedDisplay(scope:) -> PortScanSnapshot?
PortsPreferencesStore.save(_ updated: PortsPreferences) throws
PortsPreferencesStore.currentPolicy() -> PortsPolicySnapshot
PortsPreferencesStore.resetToDefaults(confirming:) throws
PortAuditRecording.append(_ event: PortAuditEvent) async throws
PortServiceStopRouter.prepare(pid:) async throws -> PortActionConfirmation
PortServiceStopRouter.confirm(_:) async -> PortActionResult
PortServiceStopRouter.cancel(_:) async
OperationJournal.applyRetentionPolicy(_:now:) throws
OperationJournal.recentPortEvents() -> [PortAuditEvent]
OperationJournal.portPreview() -> DiagnosticPreview
```

Existing `ProcessIdentity`, `PortListener` and `PortInspection` remain unchanged. New rich observations carry numeric UID, command name, FD, IPv4/IPv6 family and typed completeness. `address` is the host (IPv6 includes brackets/zone); `endpoint` appends the port.

## 3. Contracts

- Exact fixed executable `/usr/sbin/lsof`; candidate argv `-nP +c 0 -iTCP -sTCP:LISTEN -Ts -F0pcuftPnT` is now verified on isolated lsof4.91 fixtures. Scope a process with `-a -p <positive PID>`; retain argument boundaries.
- NUL ends fields, LF ends process/file sets. macOS emits repeated `TST`, `TQR`, `TQS` even with `-Ts`. Require exactly one `ST=LISTEN`; never parse the human table.
- Cap data at2MiB, individual fields at4096bytes and sets at64fields. Structural failure creates typed issues, never a globally empty/successful scan. Broken/mixed sets invalidate inherited process context until a new valid process header.
- Exit1 with both streams empty was verified while an owned helper was still alive after closing sockets. This is only absence in the visible query scope. Diagnostics, truncation or timeout cannot authorize absence-based actions.
- Group same instance+port but retain socket details. Native action identity preserves integer seconds/microseconds and real/effective UID. Never reconstruct native precision from Date. Without native evidence, keys are snapshot-local; contradictory known identities make the result partial and exclude that PID from display groups while retaining raw evidence.
- Legacy adapter intentionally loses rich display metadata. New actions must never derive eligibility from it.
- Details are fetched on demand. Recheck native identity before publishing; argument collection requires explicit expansion and only already-redacted summaries may enter the bounded cache. Directory actions re-read identity and the existing canonical local directory instead of opening a cached path.
- The native Ports details view calls the on-demand provider by PID and publishes only the typed identity/cwd/UID result plus hidden argument status; raw argv/environment never enters the view. A cancelled or stale details request cannot replace a newly selected row.
- Argument summaries read only the native Int32 `argc` header from bounded `KERN_PROCARGS2` storage (64 KiB; count 1–128). Empty `argv[0]` and NUL padding are ambiguous, so never decode or traverse the executable/argv/environment string region. Hide every argument, including familiar flags. The raw buffer can contain environment bytes; clear it on exit and publish/cache only the count and constant hidden markers. This is a reported count, not validated command text.
- `DshLifecycleController.verifyAssociation` is read-only and must not prepare, replace or consume the private Stop confirmation. Its signature binds the full native terminal proof, including raw birth fields and configured-port sockets.
- `DshVerifiedAssociation.affectedPIDs` and `affectedIdentities` cover every verified terminal/ancestry member and exclude the shared tmux server. `ServiceAssociationResult.verifiedDsh` carries this footprint to the router, which must freshly inspect and show all sockets for every affected PID, including other ports hidden by the current view.
- Resolve service membership once before classifying non-proxy targets. A verified dsh member on another port must route to service Stop; UID or optional identity mismatch stays protected. Port/name hints can restrict but never authorize. Failed verification protects recognized candidates without treating every unrelated Node process as dsh.
- Inventory owns generations and caches by scope. `refresh:true` joins/starts a live query; it does not substitute cached rows. `freshSnapshot(scope:)` is the action boundary: it queues behind an already-created flight and returns only a new flight whose generation/snapshot differs and whose start is after the call entered the inventory. Only display fallback can carry old rows, with failure status and `isStale=true`. Cancel one waiter without cancelling other consumers; the last waiter cancels the flight, and an immediate reopen waits for teardown then starts a new flight. Bound caches, concurrent scopes and waiters. Providers using the compatibility default (two sequential refreshes) must provide genuine per-scope single-flight refreshes and monotonic generations; arbitrary cached or synthetic providers cannot use that fallback as action proof.
- Ports preferences use only `devpilot.ports.preferences`, JSON Data schema1. Load missing data without writing; invalid/unknown data stays intact and disables termination. Reset requires a one-use confirmation and embeds the complete original property-list value as binary-plist-base64 in the replacement envelope, one set/readback. Preserve existing backups on normal saves; reject oversized reset rather than dropping history. Revision fingerprints use binary plist: XML loses fractional Date values. UserDefaults is not cross-process CAS or crash-durable storage.
- Typed Ports audit records use `recordType=portAudit`, `schemaVersion=1`, operationID/timestamp/action/ports/pid/identityDigest/associationID/stage/outcome/reason/durationMs. Nullable identity/association keys are explicit null. Intent requires complete identity digest, PID>1, nonempty ports, pending outcome and confirmed reason. No raw argv/env/path/output fields; closed enums carry reasons. Force events can only record unsupported refusals.
- `PortServiceStopRouter` is a service-only `PortTerminating` implementation. It reserves the dashboard dsh lane, binds the complete verified dsh footprint and exact native stamps for every affected PID, keeps the confirmation separate from `pendingDshStop`, and routes the final action through the existing lifecycle controller. The ordinary termination preference does not grant service ownership; invalid policy, protected footprint ports, audit failure, changed config/association/sockets or identity mismatch refuse with zero controller action. Reservation release is awaited on every exit path.
- Ports uses `DshLifecycleManaging.stopForPorts(_:configuration:beforeSubmit:)`, whose default implementation refuses unsupported conformers without calling ordinary `stop`. The real controller awaits this guard after its inner fresh terminal proof, then synchronously rechecks native terminal records, group membership, expiry and cancellation before submitting C-c. The router guard performs one new bounded fresh scan of the complete affected socket footprint, then rechecks live Ports policy/configuration, cancellation and exact affected identities. The outer proof enforces both wall-clock and monotonic deadlines, including after consumption. `DshStopSubmissionResult.didSubmit` distinguishes zero-command refusals from submitted commands; it does not prove tmux delivered C-c. Existing service-card `stop` behavior remains independent. Final native checks, actor hops and command spawn still are not atomic against external changes.
- Runtime scanner timeouts and audit retention read the latest valid preference snapshot at each operation. Before creating the journal, the runtime creates only its own `Application Support/MacDevPilot` parent with mode0700; an existing symlink, foreign owner or non-private parent is refused without changing its permissions. The journal retains its separate child-directory/FD checks. A result-audit failure says the request was submitted; it does not claim successful delivery or termination.
- The menu owns visibility: hidden menus and the service tab stop Ports polling and cancel unconfirmed work. A confirmed action keeps its own lifetime. Details retain list position and pause periodic refresh; late selections and navigation results cannot replace a newer view. A conflict drill-down explicitly refreshes the exact port, temporarily shows all its visible occupants independently of display filters, opens details only for a single occupant, and otherwise requires selection among distinct PIDs. It never changes saved filters or grants termination authority.
- A Settings conflict lookup belongs to its management host. When navigating away or closing Settings, cancel its queued or active lookup while preserving the menu host's lookup. Restore the query and filter captured by the exact-port route. If there is no captured pair, preserve the current values. Keep Return available while scanning is disabled. Cover abandonment while the menu owns visibility and return after scan disablement.
- The Settings conflict badge describes a catalog service observation at the port level. The Services listener summary uses `PortsViewModel.conflictListeners(for:)` only when scanning is enabled and the retained all-visible snapshot is ready, non-stale, and at least as recent as the service observation. Match both port and PID within configured visibility. Show an explanation and keep the exact-port route when there are no eligible rows. Display the observation time and keep ownership unverified wherever no identity proof exists. Opening the service inspector does not start a scan or confer action authority.
- Native menu scroll areas require a usable bounded height; maxHeight alone can collapse a MenuBarExtra list to half a row. Port and PID labels convert integers to strings before SwiftUI localized interpolation so identifiers never gain thousands separators. Confirmation is an in-panel modal with background input/AX isolation, initial Cancel focus and Escape; Return does not implicitly confirm.
- Generic termination also refuses the current App and every readable PID in its parent chain; if that chain cannot be read completely, the action fails closed. The one-use confirmation expiry is checked again after every fresh/audit await immediately before TERM or service Stop, so a slow confirmation cannot act after 30 seconds.
- Ports audit overloads reuse the private OperationJournal directory/FD/permissions. Legacy events and previews remain unchanged; `portPreview()` is separate. Default retention is7days/3MiB, configurable only within1–30days/1–16MiB. Inspect/prune only the16 canonical journal names, preflight unsafe links before destructive retention, reserve the whole next record, and reject an unterminated current record before appending. Successful append means a complete write returned, not fsync or power-loss durability. Intent failure means no action; later result-write failure must never resend an action.

## 4. Validation & Error Matrix

| Input | Result |
| --- | --- |
| Complete IPv4/IPv6 LISTEN sets | Preserve PID/UID/name/FD/host/port/family |
| ESTABLISHED, unsupported family or malformed endpoint | Typed issue, no admitted socket |
| Missing fields, duplicate PID/FD, mixed record levels | Partial/failure; no inherited ownership |
| Missing LF/final half-record | Incomplete, final socket excluded |
| Same PID with conflicting birth/UID | `contradictoryIdentity`, no merged display row |
| Parser/transport failure through legacy adapter | Non-nil DomainError |
| Failed refresh with cached good rows | Stale display; fresh action result still failed |
| Invalid/unknown/oversized preferences | Preserve original, readonly defaults, explicit recovery |
| External preference change / fractional Date change | Revision conflict; zero overwrite |
| Journal permissions/link/partial current line | Append throws; action layer must refuse |

## 5. Good / Base / Bad Cases

Good: one test-owned process holds IPv4/IPv6 sockets, parser preserves both FDs and presentation groups only compatible evidence. Base: no visible sockets with verified no-match transport. Bad: reusing the previous PID after a malformed new process header or treating port presence as service ownership.

## 6. Tests Required

Run focused `PortInventoryModels|LsofListenerParser|LegacyPortInspector` with Swift6 warnings-as-errors and verify nonzero count. Run `scripts/verify-ports-lsof.py` only against its own finite helper. Future scanner/actions also require exact target identity, consumer cancellation and isolated real-signal tests. Full Ports gate acceptance remains separate.

Scanner/caching/filtering coverage is `LsofListenerScanner|PortInventoryService|PortsFiltering|PortsIntegration`; real scans use only finite owned dynamic-port helpers. Preferences/favorites use isolated defaults suites and `PortsPreferences|PortFavorites`. Journal compatibility/negative storage checks use `PortAudit|Redaction`. The native App is never an automated service fixture.

`PortsTerminationIntegrationTests` checks real owned target stamps, dynamic endpoint scans and one positive-PID TERM with private release-file cleanup. Only service classification and the test runner's ancestry root are synthetic: a real CLI ancestor may be a root-owned `login` whose metadata is unreadable. The test root retains its real native stamp; production ancestry refusal remains unchanged and is covered by pure protection/terminator tests. Never weaken production protection to make a host-dependent fixture pass.

For Settings conflict presentation, exercise matching rows, a newer service observation than the snapshot, failed/stale refresh, PID or port mismatch, and hidden socket scopes. The independent navigation check covers exact-port lookup, restoration of the previous filter and draft, and zero lifecycle calls.

## 7. Wrong vs Correct

Wrong: split lsof output by whitespace and map exit1 or permission errors to an empty list.

Correct: parse bounded NUL/LF records, preserve typed errors, and admit absence only for a verified clean no-match query within current visibility.


## Native interaction fixture contract

`python3 apps/mac-devpilot/scripts/verify-ports-ui.py --interactive --enable-synthetic-termination` builds an isolated fixture; the opt-in only enables its synthetic preference. Keep exactly one interactive `ServiceMenuView`/visibility owner. The control window contains scenario controls, not another shared Ports view. Opening the actual status item hides the control window; the harness-only Command-Option-0 restores it without changing product state.

Record startup `baselineConfirmed`/`baselineCancelled` separately from interactive increments and exact `confirmedPIDs`. Read stable observations with scenario/preparation/action flags false. Wrong: treating the startup one-confirm/one-cancel counts as real menu evidence. Correct: actual CUA actions plus observed before/after increments and matching view source hashes.

Test Tab/Shift-Tab with the host's Keyboard Navigation setting recorded; restore temporary settings. Screenshots and AX metadata do not prove VoiceOver speech. The user deferred VoiceOver acceptance for the 2026-11-11 local Ports release: retain G16b=DEFERRED-user and voiceOverVerified=false; G16a requires real menu/keyboard and visual evidence. This release-specific decision does not waive future requirements or change accessibility implementation.
