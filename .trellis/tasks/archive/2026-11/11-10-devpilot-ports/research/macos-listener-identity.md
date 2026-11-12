# Research: macOS listener records, process identity and signal boundaries

- Query: Which machine-readable lsof fields and supported macOS identity/signal APIs can support Ports discovery, details and safe termination without inventing a deployment-target guarantee?
- Scope: mixed — official installed man pages/SDK headers, Apple open-source XNU, existing native Core code. Planning only.
- Date: 2026-11-10
- Host observed: macOS **26.6.2**; installed SDK at `/Applications/Xcode.app/Contents/Developer/Platforms/MacOSX.platform/Developer/SDKs/MacOSX.sdk` (project baseline identifies Xcode 27.2/macOS 27.2 SDK). `/usr/sbin/lsof -v`: **4.91**, libproc-based, “Anyone can list all files”, device warnings disabled. This is build capability information, not proof of full process visibility.
- Actions performed: read repository/man/SDK/source text and lsof version metadata. No listener scan, real process argv/environment inspection, build, process creation, signal, service mutation or login change was performed.

## Findings

### 1. Source PRD's `-FpcLn` is insufficient for the proposed socket model

The installed official `/usr/share/man/man8/lsof.8` documents field output at lines 3175–3336, TCP selection at 1480–1509, and state fields at 1548–1605.

| Field | Meaning | Planning consequence |
| --- | --- | --- |
| `p` | Process PID; starts a process set | Required positive bounded integer; never an identity token by itself. |
| `c` | Kernel-provided process command **name** | Useful display/search metadata, not argv, executable identity, or ownership proof. |
| `u` | Numeric process UID | Use for classification; `L` is a login name and must not substitute for numeric UID. Re-read UID before actions. |
| `f` | File descriptor; starts a file set | Request explicitly and retain per-socket records. The man page itself warns that omitting descriptor selection makes file sets difficult to identify (3227–3229). |
| `t` | File type | Supplies IPv4/IPv6 family where available; do not infer family only from a wildcard `n` string. |
| `P` | Protocol name | Require TCP for this inventory. |
| `n` | File name/comment/Internet address | Parse within the current file set; reject malformed or unsupported endpoint shapes as incomplete records. |
| `T` | Repeated TCP/TPI information, including `ST=...` | Preserve the repeated-field structure; require `ST=LISTEN` for an admitted TCP listening record. |
| `0` | NUL field terminators | A process/file **set still ends with LF**. This is not an ordinary newline-separated table or a flat NUL-separated dictionary. |

Candidate command for the controlled fixture gate, as executable plus argv:

```text
executable: /usr/sbin/lsof
arguments: ["-nP", "+c", "0", "-iTCP", "-sTCP:LISTEN", "-Ts", "-F0pcuftPnT"]
```

This is a **documented candidate, not a live-fixture-verified command**. PORT-02 must validate the installed 4.91 output on a finite owned listener before freezing its exact parser contract. `-Ts` explicitly requests state; state is documented as enabled by default but relying on it implicitly is unnecessary. `+c 0` avoids normal-column truncation, although `-Fc` already requests all command-name bytes supplied by the kernel (lsof.8:333–355,2354–2364). It cannot recover argv or a full name absent from kernel metadata.

Parser design implications:

- Parse bounded bytes into process and file sets, honoring NUL fields plus LF record boundaries. Only finalize a socket after its containing record is complete; truncated last records cannot become actions.
- Preserve PID, UID, descriptor, family, protocol, address, port and observed state before presentation grouping. Same PID/port IPv4+IPv6 may share a row, but FD/address/family details remain; different PIDs never merge.
- An unknown optional field may be skipped; missing/duplicate/conflicting required fields, unexpected process/file ordering, invalid integers, invalid UTF-8 in structural fields, unsupported endpoint syntax or non-LISTEN state produce explicit record errors/partial status. Do not silently turn dropped malformed records into an authoritative empty inventory.
- Handle loopback, wildcard and concrete addresses separately; IPv6 bracketed addresses and scope identifiers need fixtures. Do not collapse `::` to `0.0.0.0` or assume either means a browser-safe localhost URL. Never resolve names for numeric scanning.
- Socket IDs containing PID alone are valid only as observations within a scan. Cache/confirmation keys require a birth fingerprint; a descriptor can also be reused within a process lifetime.
- The manual documents escaping nonprintable characters as C/control/hex forms (2272–2280). Treat command strings as untrusted display text. Do not evaluate, shell-unquote or use them as executable paths. Use synthetic fixtures for spaces, Unicode, escaped controls and long names.

### 2. Scan transport status, parser completeness and visibility scope are separate

`lsof.8:4127–4148` says errors go to stderr; exit **1** covers any detected error, including failure to find requested objects. Exit **0** means no detected errors and information for specified searches. Some warnings continue execution. The generic manual does not certify that every modern macOS process is visible.

Recommended scan result carries all three dimensions:

1. **Transport**: exited / timed out / cancelled / output cap exceeded / incomplete pipe or pending executor cleanup.
2. **Records**: complete within collected data / partial with typed reasons / unusable.
3. **Coverage**: current-permission-visible processes, with explicit limitations; never “all host processes proven visible” merely because exit=0 and stderr is empty.

Operational mapping:

| Evidence | Result |
| --- | --- |
| Exit0 + complete valid records + no diagnostics | Ready **for visible scope**. |
| Usable records with warning, malformed record or incomplete capture | Partial; keep usable observations with typed limitations and disable absence-based destructive conclusions. |
| Timeout, cancellation, tool failure or no trustworthy records after malformed output | Failed/cancelled; previous snapshot may remain visibly stale, never replaced with “no ports”. |
| Exit1 + empty stdout + empty stderr | Candidate no-match behavior only after an isolated fixture verifies this exact lsof invocation/version. Then report “no visible listeners”, not global free-port proof. |
| Exit1 with diagnostics/other nonzero status | Failure/partial according to usable evidence; do not apply broad `exit1 == empty` handling. |

Do not suppress diagnostics with `-w`. Do not persist raw stderr; use typed reason codes and bounded/redacted previews if needed. lsof itself may omit metadata or processes without supplying a count, so the UI must not fabricate “N hidden processes”. Global absence is not a transaction or a reservation: a service bind can still fail after preflight because another process wins the race.

Existing `ProcessOutput` transport flags and bounded executor should be reused. `ServiceContracts.swift:136` currently derives `PortInspection.isComplete` only from `error == nil`; the new snapshot/adapter must not accidentally treat permission-limited global visibility as an ownership or force-termination guarantee.

### 3. Public identity metadata is reusable; command names and argv are not identity

Installed public SDK references (paths relative to the SDK root):

- `usr/include/libproc.h:92–104`: `proc_listpids`, `proc_pidinfo`, `proc_pidfdinfo`, `proc_pidpath`, `proc_pidpath_audittoken`. Most relevant base APIs are available since macOS10.5; audit-token path API since macOS11.
- `usr/include/sys/proc_info.h:59–82`: `proc_bsdinfo` includes PID, PPID, effective UID, real UID, saved UID, process/foreground groups, terminal and **integer start seconds/microseconds**.
- `usr/include/sys/proc_info.h:724,741–742`: `PROC_PIDTBSDINFO` and `PROC_PIDVNODEPATHINFO`/size constants.

Existing code patterns:

- `NativeProcessInspector.swift:6–17`: `DshProcessRecord` already preserves integer birth time, UID, parent, cwd, executable and terminal/group data.
- `NativeProcessInspector.swift:26–58`: reads BSD identity before path/cwd queries and again after, requires exact struct sizes and rejects changing identity.
- `NativeProcessInspector.swift:84–100`: checks PID match, nonzero start seconds, valid microseconds, numeric parent/group conversion.
- `ServiceContracts.swift:97–112`: existing public `ProcessIdentity` already exists; do not introduce the PRD's second incompatible type with the same name. Existing DTO stores `Date`; do not lose raw integer birth-time precision in the internal signal proof while adapting display/domain data.
- `ProcessExecutor.swift:361–375,495–510`: its SIGTERM path applies only to a held child, rereads start-time identity and sends to one positive PID. It is not an external-process terminator.

Plan a shared lower-level process metadata reader where reuse is justified, preserving dsh's stronger terminal-specific proof. Ports details should expose fields independently as available/permission-denied/exited/changed, instead of requiring cwd to show any row. Conversely, a destructive operation requires its complete safety identity. Validate both real/effective UID where policy requires same-user/non-escalated processes; a display UID alone is insufficient. Re-read identity around metadata collection, before confirmation and immediately before signal. Any mismatch invalidates the plan.

### 4. Public positive-PID signaling is not atomic with a birth-time check

The installed SDK `usr/share/man/man2/kill.2:40–128` specifies `kill(pid, sig)` and permissions. Positive PID targets one process; zero/negative values target groups or broad sets. Its signature accepts no birth timestamp/version. `kill(pid, 0)` checks errors/permissions and sends no signal; it is **not** an identity lock or proof that a later signal reaches the same process.

`kqueue.2:539–569` documents PID-based `EVFILT_PROC` with NOTE_EXIT/NOTE_EXEC/NOTE_FORK. This can reduce polling and detect changes, but its documented interface does not atomically bind a later `kill(pid, sig)` to the monitored object. Treat it as observation, not a pidfd substitute.

A newer API exists, but is not an established macOS14 baseline:

- Installed SDK `libproc.h:132` declares `proc_signal_with_audittoken(audit_token_t *, int)` without a minimum-version annotation alongside it.
- Current official XNU `libsyscall/wrappers/libproc/libproc.c:487–494` implements it via `PROC_INFO_CALL_SIGNAL_AUDITTOKEN`, returning **0 or an errno value** (different from POSIX kill's `-1 + errno`). `bsd/kern/proc_info.c:3677–3694` forwards the token to `psignal_by_audit_token`.
- The inspected macOS14-era XNU release snapshot `xnu-10002.1.13` has neither declaration nor implementation of this signal API: its `libproc.h:130–131` exposes only `proc_terminate` and `proc_terminate_all_rsr` at that location. A current SDK declaration is not evidence of macOS14 runtime support.
- `PROC_PIDUNIQIDENTIFIERINFO`, `p_uniqueid`, `p_idversion` and `PIF_COMPARE_IDVERSION` do exist in that release's **private** `bsd/sys/proc_info_private.h:44–51,134–140,281–284`. They are absent from the installed public `proc_info.h`. Do not paste numeric private flavors/structs into the App to imply supported API.
- Public `TASK_AUDIT_TOKEN` (`mach/task_info.h:242`) and token parsing helpers exist, but this research has **not established an unprivileged, supported, race-safe acquisition path for arbitrary existing listener processes on macOS14**. Never manufacture an audit token from PID/guessed version or require debug/root entitlement to bypass this gap.
- `proc_terminate` is unsuitable as a “normal SIGTERM” shortcut: the documented Apple source family implements sudden-termination policy that may select SIGKILL for clean tracked processes. The new `proc_terminate_with_audittoken` comment explicitly states that behavior (`proc_info.c:3697–3700`). Use an explicit signal policy, not that API.

**Planning recommendation:** retain the approved single-PID SIGTERM design with a short-lived one-use proof, fresh socket/identity/UID/policy revalidation and an explicit residual TOCTOU limitation. Do not claim PID reuse races are eliminated. Preserve the source document's default-off force policy, and keep force execution unavailable unless a separate platform gate proves supported runtime availability, trustworthy identity-bound targeting and adversarial tests. The current research does not clear that gate. A second confirmation alone does not fix the race. No automatic TERM→KILL escalation, no process groups, and no force fallback for known service adapters.

### 5. Process details are an on-demand privacy boundary

The installed `/usr/share/man/man1/ps.1:408–421` explicitly says argv may be changed, unavailable or unreliable. `args`/`command` are display strings (438–442); `-E` adds environment (123–125). Therefore:

- On-demand `ps` output can support a redacted details view, never ownership, executable identity, argv replay, or signal authorization. Never request `-E`, shell startup files or unrestricted environment.
- If using `sysctl(KERN_PROCARGS2)` instead, parse argc and only bounded argv records. The public selector exists (`sys/sysctl.h:265`), but raw output may also contain environment. Apple's `xnu-10002.1.13/bsd/kern/kern_sysctl.c:1316–1442` shows the environment-omission policy and same-user restriction; ordinary unprotected targets can return environment bytes. Do not log the returned blob, hash it into an audit event, pass it to UI, or scan past argc. This research does not require adopting this backend.
- Existing `DiagnosticRedactor.swift:15` explicitly promises best-effort redaction; unknown unmarked secrets cannot be reliably detected. Redact in the provider before any published model, cache, diagnostics or persistence. When argv parsing, decoding, bounds or redaction are uncertain, omit the command text and show “参数不可用/已隐藏”; keep nonsecret metadata visible.
- Default-collapsed argv still must be redacted before reaching the view. Do not equate collapse with privacy. Audit events should contain action/ports/PID/identity digest/service ID/outcome/reason, not command/environment values.
- Query details only after explicit selection/expansion, cache by complete identity with a short expiry, clear on PID identity change. Never run a per-PID ps/cwd subprocess for every polling row.

### 6. Required implementation evidence before acceptance

No parser or signal tests were run in this planning research. The implementation tasks need:

1. Finite test-owned localhost listeners on dynamic ports; capture this exact lsof version's NUL bytes and expected exit/no-match behavior. Include IPv4/IPv6, multiple FD/address pairs and ESTABLISHED sockets excluded from LISTEN output. Do not use real port3080.
2. Byte fixtures for LF set boundaries, missing/duplicate fields, escaped names, malformed/overflow/zero PIDs or ports, partial trailing record, output cap, unexpected state and non-UTF8 structural data.
3. Coverage tests showing timeout/permission/malformed/no-match distinctions, stale snapshot indication and zero destructive calls from unknown/partial evidence.
4. Injected identity changes at every await/revalidation boundary, including PID reuse, exec/path/UID changes and a new listener during confirmation; all refuse before the signal sender.
5. One PID with several sockets produces one signal with all affected sockets in confirmation. Same port/different PIDs requires separate exact target selection. Termination result distinguishes original process exit from endpoint release/reoccupation; supervised respawn remains occupied.
6. Protected App/ancestors/system path/other UID/unknown targets cause zero signals. Use fake senders for dangerous cases; real integration signals only a held test helper with recorded birth stamp.
7. SIGTERM ignored/timed out does not auto-escalate. An unsupported force capability produces zero SIGKILL calls even if persisted config asks for it. If a future capability is implemented, clear its separate version/token/proof gate first.
8. Synthetic secret-bearing argv tests verify redaction/omission before UI and audit persistence, including invalid UTF8, partial final argument, duplicate flags, URLs with tokens and unmarked argument handling.

## External references

Retrieved 2026-11-10; official installed files are cited above by path/line.

- lsof manual: `/usr/share/man/man8/lsof.8` (4.91 command version observed).
- ps manual: `/usr/share/man/man1/ps.1`.
- SDK root: `/Applications/Xcode.app/Contents/Developer/Platforms/MacOSX.platform/Developer/SDKs/MacOSX.sdk`.
- Apple current libproc implementation: https://github.com/apple-oss-distributions/xnu/blob/main/libsyscall/wrappers/libproc/libproc.c
- Apple current proc syscall implementation: https://github.com/apple-oss-distributions/xnu/blob/main/bsd/kern/proc_info.c
- Versioned libproc header: https://github.com/apple-oss-distributions/xnu/blob/xnu-10002.1.13/libsyscall/wrappers/libproc/libproc.h
- Versioned libproc implementation: https://github.com/apple-oss-distributions/xnu/blob/xnu-10002.1.13/libsyscall/wrappers/libproc/libproc.c
- Versioned public proc header: https://github.com/apple-oss-distributions/xnu/blob/xnu-10002.1.13/bsd/sys/proc_info.h
- Versioned private proc header (evidence of private boundary, not an implementation dependency): https://github.com/apple-oss-distributions/xnu/blob/xnu-10002.1.13/bsd/sys/proc_info_private.h
- Versioned argv/environment behavior: https://github.com/apple-oss-distributions/xnu/blob/xnu-10002.1.13/bsd/kern/kern_sysctl.c

## Related specs

- `.trellis/spec/mac-devpilot/native/processes.md`: absolute command/controlled env, bounded output, held-child termination and residual TOCTOU, redaction before persistence.
- `.trellis/spec/mac-devpilot/native/domain.md`: existing DTO/protocol names, action-scoped ownership, confirmation revalidation.
- `.trellis/spec/mac-devpilot/native/lifecycle-settings.md`: exact dsh Stop proof, no force takeover, external status and isolated fixtures.
- `docs/mac-devpilot/planning/SECURITY.md`: same-user/protected targets, separate confirmation, no shell/no escalation.
- `.trellis/tasks/11-09-dp-06-ports-safety/design.md`: existing classifier and fresh identity gates; reconcile this research into that owning task rather than building a second terminator.

## Caveats / Not Found

- No actual lsof listener fixture or complete-host coverage result was collected. The candidate command/parser requirements remain a mandatory implementation prerequisite; documentation is not executable evidence.
- No supported macOS14-wide atomic birth-bound signal path was established. Current SDK audit-token signaling must not be assumed portable to the deployment floor; private proc flavors are not an acceptable substitute.
- The exact first OS version and public support contract for `proc_signal_with_audittoken`, as well as safe arbitrary-process token acquisition, remain unproven; force capability stays closed.
- A current man page's “Anyone can list all files” build flag does not prove SIP/privacy/UID and process-lifetime visibility. Prefer “当前权限可见的监听” wording.
- No scan/permission denial can prove global port freedom under all races; service startup must handle actual bind failure independently.
- Command-line redaction cannot promise detection of arbitrary unknown secret formats. Omission is the safe fallback; no real argv or environment was accessed for this research.
