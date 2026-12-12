# Process execution and diagnostic storage

## 1. Scope / Trigger

Applies to `DevPilotCore` process, tool discovery and journal code. These modules do not grant service ownership or wire UI actions.

## 2. Signatures

```swift
CommandPolicy(allowedExecutableURLs: [URL]) throws
policy.validate(_ command: CommandSpec) throws -> CommandSpec
ToolLocator(searchDirectories: [URL]) throws
locator.locate(_ name: String, override: URL? = nil) throws -> LocatedTool
executor.execute(_ command: CommandSpec) async throws -> ProcessOutput
journal.append(_ event: OperationDiagnosticEvent) throws // actor-isolated
journal.preview() -> DiagnosticPreview // actor-isolated
```

`ProcessExecutor` requires explicit `policy` and `baseEnvironment`; termination/drain grace default to 1s and accept only (0,1]s. `ControlledEnvironment.make` supplies HOME/TMPDIR/USER/LOGNAME/LANG/PATH. `ProcessOutput` carries termination, stdout/stderr bytes, truncated, cleanupPending and outputIncomplete; flags are not service-state evidence.

## 3. Contracts

## Command boundary

- Trusted application code constructs `CommandPolicy`; imported configuration never grants its own execution permission. Grants bind resolved path and device/inode/size/mtime/ctime. Replaced or modified executables require a new grant.
- Use structured `CommandSpec` arguments, an explicit minimal base environment, validated deltas and a readable executable working directory. Never invoke a shell, read shell startup files or inherit the entire GUI environment.
- `ToolLocator` searches only explicit directories. An invalid override fails without fallback. Validate pnpm's supported Node shebang against the actual launch PATH; this checks runtime availability, not publisher authenticity.
- Local file URL validation also rejects percent-encoded NUL (`%00`) that Foundation can retain in URL.path; a literal percent filename encoded `%2500` remains legal.
- Resolve only whole-path `${HOME}` and `${workingDirectory}` prefixes. Shell-shaped literal arguments stay literal. Reject unknown tokens, NUL, invalid bounds and loader/interpreter environment overrides.
- Foundation launches by pathname: the final identity check and exec are not atomic. Do not claim resistance to arbitrary concurrent same-UID filesystem mutation.

## Lifecycle and output

- Drain stdout and stderr independently with fixed chunk sizes and one shared output cap. Continue draining after truncation; never use `readDataToEndOfFile` or a task-group race that waits indefinitely for a blocked child.
- Do not call `Process.terminate()`: Apple's NSTask header includes subtasks in its scope. Only send SIGTERM to the held positive PID after comparing fresh start-time identity. Never signal groups, descendants or a discovered PID list; never auto-escalate to KILL.
- Timeout/cancel returns after bounded TERM grace. If still alive, retain supervision and draining until natural exit and report `cleanupPending`. Process exit and pipe EOF are separate: bound inherited-pipe waiting and report `outputIncomplete`.
- For normal complete output, notify stream completion only from DispatchIO cleanup after closing its duplicated FD. EOF/read completion and `channel.close()` alone do not mean the descriptor has been reclaimed.
- A single locked state owns completion. Each continuation resumes once; cancellation before launch must not spawn. Configure grace before launch so early callbacks use the caller's limits.
- `ProcessOutput.requiresReprobe` signals failed/incomplete outcomes. All service operations still need independent probe evidence; exit zero is not proof of Running or Stopped.
- Positive-PID identity checking still has a POSIX check-to-signal race. Full external-process ownership and user-confirmed termination belong to DP-06.

## Diagnostics

- Raw output is parser-only memory. Every journal append redacts before persistence, recent-event storage or preview; omit incomplete final lines and fail closed when known-secret capacity is exceeded.
- Marked sensitive keys conservatively redact the remaining line, including delimiters inside quoted values. Unknown unmarked secrets cannot be detected reliably; diagnostic export remains a preview draft.
- Redaction must be linear-time on its 64 KiB input cap. `DiagnosticRedactor` compiles header patterns once and uses strictly single-pass `[UInt8]` scanners (never rewinding failed scheme scans, never converting UTF-8 bytes via `UnicodeScalar`, and never using Swift `String.split(separator: "\n")` which collapses CRLF `\r\n` clusters) for key/value, URL userinfo and URL query paths. Preserve full compound sensitive key suffix matching (`DB_PASSWORD`, `CLIENT_SECRET`, `GITHUB_TOKEN`, etc.), UTF-8 multibyte text, CRLF line endings, `<redacted>` userinfo markers, and `#` fragment boundaries. Never build `NSRegularExpression` per call, and never add patterns with nested optional alternation, leading wildcards or greedy tails that can backtrack. Any change must keep `DiagnosticRedactorPerformanceTests` (4/8/64 KiB adversarial inputs including `.`/`+`/reverse-DNS runs < 100 ms) and every exact-output case in `RedactionTests` green.
- Wrong: replace the redaction regexes with a new scanner and adjust expected outputs to match. Correct: preserve exact outputs, prove linearity with the adversarial performance tests, and add new exact-output cases for each pattern class touched.
- Journal files are 0600, directory 0700, owned by current UID. Hold a directory FD, use relative operations, reject symlinks/hardlinks, and recheck directory identity/permissions on append. Directory check and concurrent rename are not atomic, but writes remain relative to the held FD.
- Bound event count, per-file bytes and file count. Delete the oldest file before descending rotation so retained history is not lost.
- Ports adds a typed `PortAuditEvent` append overload, separate recent-event/preview APIs and validated7-day/3MiB default retention. Preserve legacy event schema/preview behavior. A partial current JSONL record rejects append; canonical-file retention preflights links/permissions and never scans unrelated filenames. Complete write is not fsync durability. See [Ports contracts](ports.md) for exact fields and safety-action ordering.

## 4. Validation & Error Matrix

| Condition | Result |
| --- | --- |
| Unknown executable grant or identity changed | `executableNotAllowed` |
| Missing/non-executable file or unsupported interpreter | `invalidExecutable` |
| Invalid timeout/output/argv/env/grace | `invalidCommand` |
| Unusable working directory | `invalidWorkingDirectory` |
| Invalid override | `ToolLocatorError.invalidOverride`, no fallback |
| TERM ignored | Timeout/cancel + `cleanupPending`, supervised until natural exit |
| Child exits while descendant holds pipe | Bounded wait + `outputIncomplete` |
| Unsafe journal permissions/link/identity | `OperationJournalError.unsafeStorage` |
| Event exceeds configured file capacity | `invalidStorage`, no append |

## 5. Good / Base / Bad Cases

- Good: a trusted finite helper receives literal `$(...)`, returns a bounded output, and the caller probes actual service state separately.
- Base: a missing override fails discovery without trying a shell or another executable.
- Bad: treat timeout as proof a VM stopped, or persist raw output before redaction.

## 6. Tests Required

Use `ToolLocator`, `ProcessExecutor` and `Redaction` package filters, then all Core tests with warnings-as-errors. Fixtures must be finite and test-owned; prove literal argv, shared output cap, timeout/cancel/no-spawn, descendant survival, inherited-pipe bounds and descriptor cleanup. Serialize global FD-count checks and await lingering fixtures' natural exit. Never use real Colima, dsh or port 3080.

The live user's menu bar App is not a test fixture. Use bundle-only validation while it is running. Keep its label icon-only; accessibility text may retain the app name.

## 7. Wrong vs Correct

Wrong: `process.terminate()` during timeout, since Foundation's documented scope includes subtasks.

Correct: validate the held positive PID and its start-time fingerprint, then `Darwin.kill(pid, SIGTERM)`; return bounded pending-cleanup evidence without escalating or signaling descendants.
