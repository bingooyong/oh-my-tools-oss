# Local maintenance cards (ADR-006)

## 1. Scope / Trigger

Applies to ADR-006's default Colima start/status and external dsh status cards, their native UI, runtime wiring and tests.

## 2. Signatures

`ColimaMaintaining` exposes `refresh()` and explicit `start()`. `DshStatusChecking.refresh()` returns independent session, TCP listener and HTTP observations. `ServiceDashboardModel` owns visible polling and user-triggered operations. `LocalMaintenanceRuntime.makeServices()` wires only known tools through identity-bound CommandPolicy and ControlledEnvironment.

```swift
ColimaMaintaining.refresh() async -> ColimaMaintenanceStatus
ColimaMaintaining.start() async -> OperationOutcome
DshStatusChecking.refresh() async -> DshStatusSnapshot
LoopbackHTTPProbing.probe(port: UInt16) async -> LoopbackHTTPObservation
DshLaunchRecipe.foregroundCommand(workingDirectory: String) throws -> String
```

## 3. Contracts

- MenuBarExtra label remains an image only. Actual menu visibility controls polling; a retained hidden SwiftUI view must not continue polling. Dismissing the menu cancels queries, while an explicit Colima start has its own lifetime. Prevent duplicate refresh/start and stale status publication. A click that must run an action, including dsh Stop confirmation, stays inside this panel; the separate-window rule is in [known-service controls](lifecycle-settings.md).
- Use Combine `ObservableObject`/`@Published` in this Core module: its existing `Observation<Value>` shadows the Observation module name used by `@Observable` expansion. On immediate menu reopen, a waiter that joined a cancelled refresh must release the matching generation and retry; waiting for the cancelled result is not a successful refresh.
- Tool discovery creates capabilities without executing. A missing Colima/tmux/lsof affects its own observation only. Production lsof is explicitly `/usr/sbin/lsof`; the runtime grant must match the monitor's executable.
- Existing `dshweb` is external. Its three observations never establish process identity or ownership. No dsh lifecycle command or signal is available in this slice.
- tmux reads the explicit default socket with `-N`, `/dev/null` configuration and the existing strict session parser. Match `dshweb` exactly. Only known missing-server/no-session diagnostics can imply absence; malformed, partial and other failed queries stay unknown.
- lsof uses `-nP -a -iTCP:3080 -sTCP:LISTEN -Fpn`. macOS automatically includes `f` records; require complete PID/FD/address groups. Preserve only positive PIDs. Exit 1 with both streams empty means no visible listener; other errors do not imply absence.
- HTTP uses HEAD to numeric `127.0.0.1` and the selected port with path `/`, no query or credentials. The default is 3080. No system proxy, cookies, credential store, cache or redirects. Cancel at response headers and store only status code/error, never body/Location/token. Enforce a two-second deadline independently of transport completion, and finish each continuation exactly once under cancellation races. Do not fall back to GET on 405: isolated macOS evidence showed URLSession can wait for GET body progress before response delivery, whereas HEAD completes without body bytes.
- macOS 14+ App Transport Security requires a narrow `NSExceptionDomains` entry for numeric `127.0.0.1` with `NSExceptionAllowsInsecureHTTPLoads`. Do not enable global arbitrary loads. Verify the probe inside an isolated App bundle carrying the production ATS dictionary; command-line tests alone do not prove the bundle's policy.
- Settings stores a nonexecuting working-directory preference. Generate a safely quoted foreground command with an absolute patch path. A failed `cd` must stop the recipe. Preserve `unset PNPM_HOME`, dependency-check override, `--skip-build` and the patch; explain removing skip-build after source changes. Do not read logs/profile/patch values.
- Native panel is 350pt with adaptive material, consistent icon rows, independent dsh evidence columns and accessible refresh/details controls. Keep time visible; detailed PIDs/errors may collapse. Internal views may accept fake providers/isolated UserDefaults for offline rendering; never add a production debug CLI that changes service behavior.

## 4. Validation & Error Matrix

| Observation | Result |
| --- | --- |
| Verified absent/stopped default Colima | Enable explicit Start |
| Missing known tool | NotInstalled for that observation; other probes continue |
| tmux unknown failure / partial lsof output | Unknown, never infer absence |
| HEAD 401 / 403 / 405 | Show needs authentication / access denied / HTTP status; no GET fallback |
| HTTP deadline / cancellation | Typed timedOut / cancelled; release transport once |
| Reopen during cancelled refresh | Await old query, retry immediately without stale publication |
| Invalid/relative/control-character workdir | No copyable recipe |

## 5. Good / Base / Bad Cases

- Good: independent session/listener/HTTP status, preserved external-service label and explicit user Start.
- Base: a 401 proves an HTTP response was received; it neither identifies dsh nor indicates that DevPilot manages it.
- Bad: infer ownership from a port, keep polling a hidden retained menu, or copy a command that continues after failed `cd`.

## 6. Tests Required

Use injected executors for Colima/tmux/lsof, dynamic loopback ports for HTTP fixtures and fake providers for the dashboard. Cover missing tools, malformed/partial/nonzero results, duplicate start/refresh, cancellation/stale state, redirect and auth rejection, response-header completion, timeout, shell quoting and invalid paths.

Real runtime smoke may query status only and print sanitized observation summaries. Never call actual Colima start/stop or dsh lifecycle during automated verification. Four configuration/architecture builds and a bundle check do not prove native menu clicks, VoiceOver or Intel runtime behavior.

## 7. Wrong vs Correct

Wrong: `request.httpMethod = "GET"`, then assume the URLSession delegate always receives headers before waiting for body bytes.

Correct: use `HEAD`, reject redirects/authentication, finish on headers and enforce the independent deadline. An unsupported HEAD response stays visible as its status code.

Wrong: a reopened menu joins a cancelled query and treats the wait as a completed refresh.

Correct: once that query settles, clear its slot only if the generation still matches, then run/join a fresh query for the noncancelled caller.
