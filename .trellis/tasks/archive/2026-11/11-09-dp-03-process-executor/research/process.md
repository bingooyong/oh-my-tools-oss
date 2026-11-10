# Process and stream lifecycle research

Retrieved 2026-11-09 against the local Xcode 27.2 / macOS 27.2 SDK and Apple's current documentation endpoint. This is API evidence for the selected Foundation/Dispatch implementation, not an authorization to launch a real service.

## Direct implementation guidance

1. Configure `Process.executableURL`, `arguments`, `environment`, `currentDirectoryURL`, `standardOutput`, and `standardError` before `run()` / `runAndReturnError()`. The explicit argument array reaches `argv` without shell expansion. Always set a minimal environment: leaving `environment` unset inherits the GUI application's full environment.
2. Set `standardOutput` and `standardError` to `Pipe` objects, not their handles. Foundation then closes the parent's corresponding write ends at launch. Drain both independently; a process exit event does **not** prove EOF, because an inherited write end in a descendant can keep a pipe alive.
3. Do not use `waitUntilExit()` in async executor code. It pumps the current run loop, and its return does not wait for `terminationHandler` to finish. Use exactly one actor/locked completion state that receives both process-exit and the two stream-completion events.
4. Do **not** call `Process.terminate()` for this product's timeout/cancel contract. Apple's header says it sends SIGTERM to the receiver **and all subtasks**. After the held `Process` has launched, use `Darwin.kill(process.processIdentifier, SIGTERM)` only after confirming the positive, held PID is still running. Never use `0`, a negative PID, a process-group ID, or recursive discovery. `kill(pid > 0, SIGTERM)` targets that one PID.
5. A cancellation/timeout result may be returned after the configured grace period even if that PID ignores TERM. Keep the Process object and stream drainers alive in internal supervision until the held process actually exits; report `cleanupPending=true`. Do not escalate to KILL or attempt to close descendants' inherited pipe handles.
6. If the direct child exits but a descendant retains a pipe, wait only the bounded drain grace. Then cancel/close the local read channel and return `outputIncomplete=true`; the independent Process completion has already reaped the direct child. This is an output-completeness limitation, not permission to terminate descendants.
7. Use `DispatchIO` rather than mixing `FileHandle.readabilityHandler` with manual descriptor operations. DispatchIO takes control of the descriptor and may toggle `O_NONBLOCK`; the app must not modify that fd while the channel owns it. Its read handler can be called repeatedly, and close-with-stop is best-effort and may still supply partial data plus `ECANCELED`.

## Official documentation evidence

- [Process](https://developer.apple.com/documentation/foundation/process) — Foundation subprocess type. Apple documentation JSON retrieved 2026-11-09 identifies it as the Swift `Foundation.Process` / Objective-C `NSTask` API.
- [Process.terminationHandler](https://developer.apple.com/documentation/foundation/process/terminationhandler) — completion is asynchronous. The local SDK's shipped declaration also says one handler only and that `waitUntilExit()` need not wait for its completion.
- [Process.terminate()](https://developer.apple.com/documentation/foundation/process/terminate()) — must not be used here because the shipped API contract includes receiver subtasks.
- [DispatchIO](https://developer.apple.com/documentation/dispatch/dispatchio) — asynchronous file-descriptor I/O; use stream semantics for pipes.
- [DispatchSource.Read](https://developer.apple.com/documentation/dispatch/dispatchsource/read) — alternative readable-byte notification API. It reports an estimate only, so do not equate a nonzero count with a complete record or EOF.

## Local SDK source-reference evidence

These local SDK headers are authoritative for the audited Xcode version and fill details not visible in the page summaries.

- `NSTask.h:46-55` — arguments do not undergo shell expansion; environment is inherited when unset; current directory is configurable.
- `NSTask.h:67-79` — passing `NSPipe` as stdout/stderr lets Foundation close its own write end at launch; passing a handle bypasses that behavior.
- `NSTask.h:91-96` — `terminate` sends SIGTERM to receiver and all subtasks, may be ignored, and raises if called before launch.
- `NSTask.h:112-137` — PID/running/status lifecycle and termination-handler ordering; status is invalid while still running.
- `NSTask.h:155-191` — `waitUntilExit` runs the current run loop and does not ensure termination-handler completion.
- `dispatch/io.h:199-231` — DispatchIO owns the fd until cleanup, may alter nonblocking flags, and prohibits direct fd mutation while owned.
- `dispatch/io.h:315-330` — reads deliver zero or more chunks; data completion is distinct from scheduling a read.
- `dispatch/io.h:435-464` — `stop` is best-effort; partial data and final `ECANCELED` are valid.
- `kill(2)` local manpage — a positive PID targets one process; zero/negative values target groups or broad sets and are forbidden for this executor.
- `wait(2)` local manpage — waiting for a specific direct child reaps only that child; remaining children can later be reparented if their parent exits.

## Swift 6 concurrency implications

`terminationHandler` is marked `NS_SWIFT_SENDABLE` in the audited SDK, but `Process`, `Pipe`, and file handles are mutable Objective-C objects. Store them inside one actor-owned operation record and do not pass mutable instances across actor boundaries. Capture only immutable IDs / file descriptors into Dispatch handlers; handlers send byte chunks and terminal events back to the actor. Guard terminal completion with a single state transition because launch failure, task cancellation, timeout, process termination, and two stream closes can race.

Use continuations only where cancellation registration and terminal resumption are centralized. Resume exactly once, and do not resume a caller merely because `terminationHandler` fired while either stream still drains within the bounded grace.

## Required test implications

- Test that a literal `;`, `$()`, quote, whitespace and Unicode argument reaches an owned helper unchanged, with no shell-created sentinel.
- Test stdout and stderr pressure together, nonzero exit, timeout, cancellation before launch / after launch, and TERM ignored by a test-owned helper.
- Test a direct child that exits while a **test-owned** descendant holds stdout/stderr; assert bounded completion and `outputIncomplete`, without signaling the descendant.
- Assert the executor never invokes Foundation `terminate()` and does not send a signal except to its own positive held PID. Use an injectable signal sender to avoid testing against any existing process.

## Caveats

- Foundation does not document a guarantee that descendant-held pipe ends close when the direct Process exits. Treat direct-process exit and stream EOF as independent completion conditions.
- DispatchIO is available on macOS far earlier than the app's macOS 14 baseline, but the Swift overlay signatures should be compiled under the pinned Xcode/Swift 6 toolchain before relying on them. No claim here establishes a portable Linux implementation.
- `kill(pid, 0)` only checks PID existence/permission, not start-time identity. DP-06 must provide full PID-reuse identity checks before any destructive process action outside a held Process object.
