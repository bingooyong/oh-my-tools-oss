## 1. Scope / Trigger

DP-04 owns the read/command boundary for Colima profiles. It discovers profiles, maps list/status evidence and performs test-injected start/stop/restart commands. It does not own UI, config persistence, tmux, ports or real service authorization.

## 2. Signatures

```swift
ColimaListParser.parse(_ data: Data) throws -> [ColimaProfileRecord]
ColimaStatusParser.validate(_ data: Data) throws
ColimaProfileName(rawValue: String) throws // user/config input
ColimaAdapter(executor: any ProcessExecuting, ...) throws
adapter.discover(context: ServiceContext) async throws -> [ServiceDefinition]
adapter.probe(service: ServiceDefinition, context: ServiceContext) async -> ProbeEvidence
adapter.perform(_ action: ServiceAction, on: ServiceDefinition, context: ServiceContext) async -> OperationOutcome
```

## 3. Contracts

- `colima list --json` is decoded as NDJSON; a top-level array is accepted as a compatibility fixture. Complete, successful output with zero bytes or `[]` means no profiles exist, allowing the default profile's first explicit start. Whitespace-only, malformed, truncated, incomplete or failed output must not imply absence. Each record requires nonempty `name` and `status`; unknown additive keys are ignored.
- Upstream list names must be `colima` or `colima-*`; raw IDs are preserved. User aliases `default` and `colima` canonicalize to `colima`; an unprefixed custom user name receives one `colima-` prefix. Display names are never used as action arguments or lock keys.
- Exact `Running` and `Stopped` map to those states. Compatibility mappings for `Starting`, `Stopping` and `Broken` are explicit; other values become `Observation.unavailable(.malformedOutput)`.
- A `Running` list record requires a successful `colima status --profile <raw-id> --json` with typed required fields: `display_name`, `driver`, `arch`, `runtime`, `mount_type` (strings), `kubernetes` (Boolean), `cpu`, `memory`, and `disk` (nonnegative integers). Status failure cannot imply Stopped.
- Commands use structured argv and a validated `ProcessExecuting` dependency. `start`, `stop` and `restart` use at most 120 seconds, never `--force` or `delete`, and always probe again before returning success. Missing tools map to `NotInstalled` evidence; malformed or uncertain observations remain Unknown.

## 4. Validation & Error Matrix

| Condition | Result |
| --- | --- |
| Complete successful zero-byte list or `[]` | No profiles; absent default is Stopped and can be explicitly started |
| Malformed/partial list, foreign/duplicate profile, incomplete or wrong-type status | Typed parser error; probe Unknown/malformedOutput |
| Unknown list status | Unknown/malformedOutput |
| ToolLocator cannot find Colima | Probe tool value/missing; reducer NotInstalled/missingTool |
| Discover command nonzero/timeout/cancel | `ColimaAdapterError.commandFailed` |
| Start/stop nonzero/timeout/cancel | Failed/timedOut, failed/queryFailed or cancelled; always best-effort re-probe |
| Zero exit but expected post-probe state absent | Failed/contradictoryEvidence |
| Invalid operation timeout | `ColimaAdapterError.invalidOperationTimeout` |

## 5. Good / Base / Bad Cases

- Good: two canonical profile IDs run injected operations concurrently while repeated actions for one ID serialize.
- Base: a stopped list record returns Stopped without invoking status JSON, because Colima status JSON only succeeds for running VMs.
- Bad: turn a failed/incomplete list command into an empty profile array, use `default` as a display-derived substitute for `colima-default`, or infer Stopped from status failure.

## 6. Tests Required

- Assert NDJSON and compatibility array parsing, additive keys, complete empty output, malformed/partial input, duplicate/foreign IDs and all known/unknown states.
- Assert complete status fields for Running and malformed status rejection.
- Assert missing tool, discover command failure, per-profile lock isolation, literal profile argv, timeout/cancel, zero-exit post-probe contradiction and no force/delete arguments.
- Run focused `--filter Colima`, full Core tests with `-Xswiftc -warnings-as-errors`, strict Swift format, and four architecture/configuration builds. Never run real Colima in unit tests.

## 7. Wrong vs Correct

Wrong: `return []` when `colima list --json` exits nonzero, which makes a broken CLI look like no profiles.

Correct: throw `ColimaAdapterError.commandFailed`, preserve the diagnostic boundary, and let the caller render Unknown/NotInstalled according to the typed observation.

## 8. Default-profile menu maintenance (ADR-006)

`ColimaMaintenance` composes the adapter, state reducer and operation coordinator. Refresh never mutates the VM. Explicit start includes a shared preflight, skips an already Running VM, starts only verified Stopped/absent-default state, and requires a successful post-operation probe. The UI keeps the user-start task alive independently of menu visibility; ordinary refresh must not overwrite its progress/result.
