# Domain and configuration contracts

Applies to `apps/mac-devpilot/Packages/DevPilotCore/` and its consumers. Sources and package tests use the `DevPilotCore` target directory.

## State and operations

- `StateReducer` consumes `ProbeEvidence`, never an operation exit code. `ProbeResult` preserves the original evidence and a typed, non-sensitive diagnostic.
- A missing tool is NotInstalled. Failed/timeout/parse/ownership queries are Unknown, including when session/listener absence was otherwise observed.
- dsh Running requires managed session/Runner identity, managed listener and healthy HTTP. External listeners/sessions cannot be adopted by an HTTP 200. Colima uses independently parsed profile state.
- `ServiceSnapshot.reconciling` has no probe. `ReadOnlyReconciler` receives only a probe closure; it cannot replay saved actions.
- `OperationCoordinator` only accepts start/stop/restart. Same service + action + immutable config digest joins the active task; conflicts return busy with its record. Different services remain independent. Cancelling a waiter does not cancel the owned command.
- `ManagedWebPolicy` requires a Running snapshot for the same full service definition, then validates the loopback URL. Open Web is never a CLI operation.

## Boundary types

`ServiceAdapter`, `ProcessExecuting`, `PortInspecting`, `IdentityProviding`, `DomainClock` and `WebOpening` are injectable. CommandSpec contains URL/argv/cwd/environment delta/timeout/output limit, never a shell template. These DTOs do not grant execution authority.

`LaunchAuthorization` binds app instance, operation, service, action=start, config digest, timestamps and a 32-byte nonce. Lifetime is at most 30s, decode preserves these constraints and debug text is redacted. DP-05 must implement the live peer-checked atomic consume broker; the DTO alone cannot launch anything.

`OwnershipVerdict` is action scoped. A verified Starting Runner can be stopped without a listening port; displaying Running has stricter requirements. `ConfirmationProof` binds identity, listeners, action and expiry; DP-06 must perform live revalidation and independent TERM/KILL confirmation.

## Configuration

- External YAML enters through `ConfigurationCodec`, then `ConfigurationValidator` and immutable `ConfigSnapshot`. Never decode user input directly through a partial Codable type.
- Yams 6.2.2 is pinned by revision. Internal CYaml event preflight precedes recursive Node construction: 1 MiB input, 50,000 events, 32 container levels, one document; reject anchors/aliases/explicit tags. Keep Parser alive through Node validation/decoding. Do not mutate libyaml's process-global nesting limit.
- Unknown v1 fields, duplicate keys/IDs/service identities, unknown kind/schema, invalid bounds/tokens and disabled mandatory safety settings are rejected. Errors do not include raw YAML, sensitive env values or URL queries.
- Loopback URLs permit canonical IPv4 127/8, localhost and IPv6 ::1 HTTP(S), without credentials/query/fragment/encoded host. Transport must still validate resolved addresses and every redirect in DP-05.
- Config digest is sorted canonical JSON SHA-256 over the complete typed configuration, including tool paths. A changed digest invalidates prior trust. Loading a snapshot is not trust or launch authorization.
- DP-08 owns original-byte preservation, last-known-good state, private storage, atomic save, conflicts, import/export and migration. No configuration IO or automatic startup exists in this layer.

## Verification

Use package tests with `--filter Domain` or `--filter ConfigSchema`; verify the Swift Testing test count. Unit tests require no user services, ports or secrets. Xcode builds must also exercise CYaml module visibility when dependency/toolchain versions change. Full G-02/G-08/G-10 gates remain the responsibility of later integrated acceptance.
