# Authorization core and read-only tmux discovery

## 1. Scope / Trigger

DP-05 currently provides an in-memory authorization core, strict read-only tmux probes and an isolated command-boundary experiment. This is **not** production Runner lifecycle acceptance. ADR-003 still requires DP-06 identity/ports and DP-08 private configuration storage before full wiring. Keep the bundled Runner metadata-only until an authenticated transport and persistent ownership record are implemented.

ADR-007 adds a separate, finite `DshLifecycleController` for the user's known dsh template and confirmed terminal interruption. Its command/configuration and identity contracts are scoped in that ADR and the lifecycle-settings task. It never forwards imported arbitrary service argv, changes this adapter's unsupported lifecycle contract, or claims completion of generic Runner IPC/ownership gates.

## 2. Signatures

```swift
LaunchAuthorizationBroker(appInstanceID:configDigest:identityProvider:clock:maxPending:maxConsumed:)
broker.issue(operationID:serviceID:peer:lifetime:) throws -> LaunchAuthorization
broker.register(_:peer:) throws
broker.consume(_:peer:configDigest:) async throws
broker.updateConfigDigest(_:) throws
broker.close()
TmuxSessionListParser.parse(_ data: Data) throws -> [TmuxSessionIdentity]
try TmuxProcessAdapter(executor:socketName:locator:portInspector:)
adapter.probe(service:context:) async -> ProbeEvidence
```

The `consume` signature implements the existing protocol. Its caller-supplied digest must also match the broker's current digest; it is not the source of current configuration truth.

## 3. Contracts

- Peer paths must be local absolute file URLs with no remote host, query, fragment or encoded NUL. Reuse PathResolver; Foundation may leave `%00` encoded in URL.path, so checking only decoded NUL bytes is insufficient. Properly escaped `%2500` is a legal literal-percent name.
- Bind every approved operation to its full authorization and complete peer identity. IdentityProviding is required and re-reads the fingerprint before final consumption. The future transport must obtain the peer from OS credentials; a serialized PID supplied by a client is not authentication.
- Serialize final token removal after every await. Recheck expiry, pending record, current configuration and closed state after the identity lookup. A single actor entry before an await is not enough for once-only consumption.
- Configuration updates permanently revoke pending operation IDs, including when a previous digest is restored. Closing invalidates pending authorizations without touching services. A new App instance cannot consume an old token.
- Generate a 32-byte nonce using SystemRandomNumberGenerator. Do not log/preview/persist handshake secrets. Bound pending and lifetime history; exhaustion rejects new registration rather than evicting replay protection. Defaults: 128 pending and 1024 total remembered IDs per broker instance.
- The tmux adapter exposes only refresh/details. Every `perform` action returns unsupported without executor calls. It has no start/stop command builder or inferred managed records.
- Select the socket explicitly. Query with `-f /dev/null -L <socket> -N list-sessions -F #{session_id}|#{session_name}`. `-N` prevents starting a missing server. ToolLocator searches explicit directories; invalid overrides do not silently fall back.
- Parse bounded, complete UTF-8 rows with unique canonical `$<decimal>` IDs and unique names. Reject malformed rows, embedded delimiter, partial/truncated output and failed commands. A missing-server exit is Unknown until an explicit absence contract exists; an error is not an empty listing.
- Existing sessions/listeners remain External or unverified. This adapter makes no health request. ADR-006's separate [maintenance monitor](maintenance.md) may check a fixed loopback HTTP endpoint without claiming identity or ownership. Missing port visibility stays unavailable, never implicitly free.

## 4. Validation & Error Matrix

| Observation | Required result |
| --- | --- |
| Wrong instance / unknown operation / modified fields | Reject without consuming |
| Peer missing cwd, PID invalid, unsafe file URL, fingerprint changed, provider fails | peerIdentityInvalid |
| Expiry reached during identity lookup | expired; no successful consume |
| Configuration changed then restored | Revoked token stays rejected |
| App closed while lookup awaits | closed; pending cleared |
| Concurrent duplicate consume | Exactly one success |
| Registry exhausted | capacityExceeded; retain old replay history |
| Name-only/duplicate/partial tmux output or malformed UTF-8 | Unknown/malformedOutput |
| tmux timeout/cancel/nonzero | Preserve typed failure, never infer Stopped |
| Existing exact session or listener | No managed ownership or lifecycle call |
| Start/Stop/Restart before transport is implemented | unsupportedAction, zero executor calls |

## 5. Good / Base / Bad Cases

Good: the App authorizes an exact Runner peer, the transport verifies the OS peer, the broker rechecks and consumes, and Runner then spawns the validated definition. Only the broker portion is implemented now.

Base: a complete read-only session listing contributes presence evidence, while independent listener and ownership evidence remain separate.

Bad: consume a token in the App and pass raw configured service argv through tmux; a valid DTO alone does not authorize a child launch.

## 6. Tests Required

Run LaunchAuthorizationBrokerTests and TmuxProcessAdapterTests, then all Core tests with warnings-as-errors. Required regressions cover replay, concurrent consumers, fresh identity fields, changed-back digest, close/update/expiry during lookup, capacity, strict parsing, partial query results and zero lifecycle executions.

Run `python3 apps/mac-devpilot/scripts/verify-tmux-argv.py` separately. It uses a private directory, unique socket, minimal environment, finite Python helper and release markers. No user server, service port or signals. It proves actual argv, helper PID matching pane PID, duplicate refusal, exact matching, format behavior and natural cleanup. It does not prove IPC, health, persistence or service lifecycle.

## 7. Wrong vs Correct

Wrong: infer no-shell safety for arbitrary tmux argv from `Process.arguments`, or use a TAB in the format based only on a fake output.

Correct: tmux 3.6a isolated evidence shows a standalone `;` still separates **tmux** commands even when no shell runs; future production tmux argv must contain only the fixed Runner path and validated request identifiers. Runner reads service executable/arguments from the authenticated structured request. The same experiment shows literal TAB sanitization to `_`; the tested `|` format is the parser contract. Creation uses `-s <name>`, and exact target lookup uses `-t =<name>`.
