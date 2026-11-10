# Research: scoped Colima and dsh lifecycle

- Query: Deliver working Start/Stop for the two known services without turning the app into an arbitrary shell launcher or falsely claiming ownership of the existing dshweb service.
- Scope: mixed; repository code/specs, installed tmux 3.6a manual, local macOS SDK headers, and read-only inspection of the user's dsh dev script.
- Date: 2026-11-10

## Findings

### Existing implementation and reusable boundaries

| File | Purpose / relevant location |
| --- | --- |
| `apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ColimaMaintenance.swift:15` | Exposes refresh/start only; its coordinator preflight already skips a running instance. Add stop through the same coordinator. |
| `apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ColimaAdapter.swift:266` | Already implements structured start/stop/restart and post-operation probes; stop expects observed Stopped. No new Colima CLI machinery is needed. |
| `apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ServiceContracts.swift:96` | `ProcessIdentity` has PID, UID, start date, executable and cwd. `IdentityProviding` is injectable at line148, but no production implementation exists. |
| `apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ProcessExecutor.swift:363` | Direct positive-PID TERM only after fresh held-child start identity. Its private start-time reader is at495; it does not supply ancestry/cwd to other modules. |
| `apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/TmuxProcessAdapter.swift:35` | Existing builder is read-only. It queries explicit socket, `/dev/null` config, `-N`, strict `|`-delimited session IDs/names. |
| `apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/DshStatusMonitor.swift:71` | Session/listener/HEAD observations are independent. Its lsof parser (line154) can supply observed listener PIDs; attach OS identity and bounded ancestry in the new lifecycle verifier. |
| `apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/CommandPolicy.swift:11` | Application-owned capability grants bind executable identity. It forbids directly granting env/shell execution; the fixed internal env vector below must belong to the new trusted tmux builder, not a general CommandSpec bypass. |
| `apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/LaunchAuthorizationBroker.swift:20` | Complete in-memory broker, but no authenticated transport or persistent launch records. It is necessary for the original generic Runner contract, not automatically necessary for a separately specified fixed, user-triggered dsh template. |
| `apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/RunnerRequest.swift` and `Tools/DevPilotRunner/main.swift` | Metadata-only Runner; leave this contract intact for the scoped direct-template option. |
| `.trellis/tasks/11-09-dp-05-tmux-dsh/research/tmux-argv-evidence.md` | Existing isolated experiment proves direct argv and literal spaces/quotes; standalone semicolon remains tmux syntax. |

### Recommended smallest complete slice: a fixed dsh template, not generic Runner launch

The parent proposed a concrete alternative to implementing all generic Runner IPC/config-storage machinery now. This is technically reasonable **only as an explicit new ADR scope**, with no arbitrary executable/argv/env fields, no imported YAML actions, and no claim that DP-05's authenticated Runner gate is complete.

Use a dedicated `DshLifecycleController` with fixed `start`, `prepareStop`, `confirmStop` APIs. Keep existing generic `TmuxProcessAdapter.perform` unsupported until its own contract is implemented. The new controller is authorized by the user's Start click or previously enabled per-service auto-start setting. No UI view runs commands.

The launch vector should be a real argv array:

```text
tmux -f /dev/null -L default new-session -d -s dshweb -c <canonical cwd> --
  /usr/bin/env -i HOME=<home> USER=<user> LOGNAME=<user> TMPDIR=<temp>
  LANG=<controlled locale> PATH=<controlled absolute search paths>
  npm_config_verify_deps_before_run=false
  <canonical trusted pnpm> run dev:web [--skip-build] -- --patch <cwd>/tmp/fix-connection.patch.yml
```

- `env -i` is preferable to only `env -u PNPM_HOME`: an existing tmux server retains its own environment even when the new client receives ControlledEnvironment. Clearing and reconstructing the service environment guarantees PNPM_HOME and stale loader/Node overrides are absent. This preserves the user's two required fixes.
- `/usr/bin/env` is a fixed, internal operand of the trusted tmux builder; never expose it as an arbitrary grant or user-editable command.
- Enforce at least two shell-command operands so tmux never uses its single-string `sh -c` path. Keep `--` separating tmux options from the command vector.
- Resolve/validate the tmux, pnpm and Node runtime paths using existing ToolLocator/CommandPolicy behavior; validate the fixed env binary too. Validate cwd is readable/executable directory, package.json has `dev:web`, and the fixed patch exists. Never read patch/profile/log contents.
- Reject control characters, `;` and tmux format-shaped `#{`/`#(` sequences in dynamic arguments/path operands. `new-session -c` is a tmux context in its own right, so shell quoting alone is insufficient. A conservative finite-template path policy is acceptable if the Settings validation explains unsupported path characters. Spaces, apostrophes and Unicode should remain literal and be tested.
- No `-A`, `-t` session-group creation, `run-shell`, shell string, config-derived command, automatic install, or helper-script reuse.
- Preflight requires definitive absence of the exact session and no 3080 listener. Nonzero/partial query failures remain Unknown. On duplicate-name creation failure, re-probe; never take over or kill the winner.
- Start success requires observing the exact newly created pane identity and a responding listener whose bounded parent chain reaches that pane. Keep HTTP401 as a distinct auth response; do not change it into a managed Healthy state.
- If the launch cannot be confirmed, return an actionable unknown/failed result; do not clean up unknown processes or erase an existing service.
- App exit preserves tmux service. Reopening the App can inspect it and require a fresh explicit Stop confirmation; persistent ownership claims are unnecessary for this narrowly scoped external-service control design.

### dsh's actual shutdown behavior: use terminal Ctrl-C, not immediate PTY hangup

Read only from the user's repository; no service command executed:

- `/Users/example/Code/01Code/github.com/bingooyong/deepseek-harness/package.json`: `dev:web` is `tsx scripts/dev-web.ts --poll`.
- `scripts/dev-web.ts:31`–35 documents that Ctrl+C reaches every stage through the terminal process group. SIGTERM addressed to the dev-web supervisor is forwarded once.
- `scripts/dev-web.ts:307`–316 launches its stages using execa with inherited stdio and no detached option.
- `scripts/dev-web.ts:363` handles SIGINT assuming the terminal already delivered it to the stages. Directly signalling only a supervisor PID with SIGINT does **not** have the same semantics.
- `scripts/dev-web.ts:364` handles direct SIGTERM by forwarding it.
- `scripts/dev-web.ts:262`–272 and290 wait 6 seconds between escalation stages; its own supervisor may later TERM/KILL its own tracked children. App stop needs about 15–20 seconds to observe this normal shutdown rather than declaring failure after one second.
- There is no SIGHUP handler. `kill-session` destroys the PTY and can bypass the intentional graceful shutdown path or leave orphan listeners. Do not use it as the first stop action.

Recommended Stop flow:

1. `prepareStop()` captures an expiring confirmation snapshot of exact server/session/window/pane identity and relevant process/listener proofs. Display cwd, session and that it affects the existing external service. Do not relabel it managed.
2. Refuse unsafe layouts: more than one window or pane, linked windows/session groups, attached users, a pane in copy/mode state, unknown foreground process, incomplete process visibility, mixed UIDs, wrong cwd, or listener ancestry that does not reach the selected pane.
3. Use tmux's stable IDs, not name-prefix matching. Bind server PID + start fingerprint, session ID/name/creation, window ID, pane ID/PID and process start identity. IDs can be reused after server restart.
4. Re-read the whole relevant snapshot immediately before performing the action. Expired/reused/changed snapshot returns a typed refusal.
5. Send the fixed key only: `tmux -f /dev/null -L default -N send-keys -t <verified %pane-id> C-c`. Do not use `-F`, `-K`, `-X`, arbitrary key text, repeated Ctrl-C, group kill, PID list kill or kill-server.
6. Boundedly re-probe. Success requires exact session absence and port absence. If a dead pane remains because of `remain-on-exit`, an exact session cleanup is permissible only after revalidation, no live pane, and no listener. A remaining live shell/pane or orphan listener is reported, not force-killed or counted as success.
7. Never claim signal/key delivery itself proves stopped. No automatic KILL escalation in DevPilot.

This is a **narrow, user-confirmed terminal interruption**, not full process ownership. It requires amending ADR-003's current policy that all external-session stops are forbidden. It should not silently alter generic DP-06 `ConfirmationProof` or managed Runner requirements.

### OS metadata required to make the narrow Stop credible

Production `SystemProcessIdentityProvider` can use the existing imported Darwin libproc APIs. Do not parse process command output or collect process environments.

- `proc_pidinfo(pid, PROC_PIDTBSDINFO, ...)` supplies `pbi_pid`, `pbi_ppid`, `pbi_uid`, `pbi_start_tvsec/usec`, process group and controlling terminal group.
- `proc_pidpath` supplies the executable path.
- `proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, ...)` supplies `pvi_cdir.vip_path` for cwd.
- Read start identity again after collecting the other fields, reject any inconsistency, and preserve microsecond precision in an internal stamp.
- Walk parent links from every relevant listener to the exact pane root with a strict bound/cycle guard, same-UID checks, and fresh identity for each node. Require configured cwd for the root and listener; canonical Node/pnpm runtime paths must be recognized. Check the pane's foreground terminal group is the intended service context before sending C-c.
- This has unavoidable OS check-to-action races; do not claim same-UID adversary immunity. Fail closed on missing/partial visibility.

### Concrete tmux metadata (installed manual)

The installed tmux 3.6a manual exposes:

```text
#{pid}                     server PID
#{session_id} #{session_name} #{session_created}
#{session_attached} #{session_windows} #{session_grouped}
#{window_id} #{window_linked} #{window_linked_sessions} #{window_panes}
#{pane_id} #{pane_pid} #{pane_dead} #{pane_in_mode} #{pane_current_command}
```

Use fixed fields and the established `|` parser convention; reject invalid canonical IDs, missing fields and malformed/truncated results. Do not include raw pane command strings, pane scrollback, or arbitrary user output. `pane_current_command` is a limited basename observation, not identity proof on its own.

### Normal running-session eligibility and foreground groups

A safe implementation must still accept the user's working foreground dev loop. The initial pane PID can be the shell that tmux used for the user's old command; do not insist that it is itself Node. Observing a shell in an existing lineage is not a grant to execute a shell.

For the requested external layout, require `session_attached=0`, `session_windows=1`, `session_grouped=0`, `window_linked=0`, `window_linked_sessions=1`, `window_panes=1`, `pane_dead=0`, `pane_in_mode=0`, canonical stable `$session/@window/%pane` IDs and a nonzero pane PID. Its same-UID cwd must match the configured canonical project directory. An existing root executable may be the canonical Node/pnpm runtime or a known system shell only when it anchors the independently proven listener ancestry. The actual foreground command observation must match the service launch family (node/pnpm/tsx), not an idle shell/editor/other job.

Read `e_tpgid` from the pane process's BSD info. Require it to be positive and consistent with the listener/runtime foreground group; do not blindly require the root shell's own `pbi_pgid` to equal `e_tpgid`, since a shell with job control can hand the terminal to its child job. Recheck server/pane identity, foreground-group ID and listener identities immediately before C-c. A listener backgrounded under a returned shell prompt must fail this check. If enumerating the terminal group with `proc_listpids(PROC_PGRP_ONLY, ...)`, bound the result and require every returned process to share UID and ancestry under the pane, but never use that enumeration as a signal-target list.

The new app-started fixed env/pnpm vector uses a direct multi-argument launch and normally makes the pane process the env-execed pnpm runtime. The existing shell wrapper route needs the same identity/foreground checks, then the exact terminal C-c graceful path. No special casing based solely on the name dshweb or HTTP401.

## Validation plan

1. Unit tests for finite argv builder: exact flags/env, no PNPM_HOME, skip-build optional, absolute patch path, literal spaces/apostrophes, rejection of semicolon/format/control input. Tool replacement and unknown runtime fail.
2. Fake executor/state tests: already-existing session or port never starts; unknown probe never implies free; double start joins; conflicting stop is busy; auto-start never stops anything; failure does not delete another session.
3. Process identity/ancestry tests with test-owned finite children: correct parent chain, wrong UID/cwd, PID reuse/changed start, incomplete metadata, bounded cycles, foreground mismatch.
4. Stop confirmation tests: expiry/replay, server restart, changed pane/session/listener, attached/grouped/linked/multi-pane rejection, exactly one fixed C-c, no kill-server, no successful stop while listener remains.
5. Isolated real tmux test on a unique socket and dynamic port. A finite supervised fixture should mirror pnpm → supervisor → listener and terminal Ctrl-C cleanup, with an external sibling session that must retain identity. Seed a stale PNPM_HOME/server env marker, then prove env -i excludes it while the explicit safe override/argv survive. Test remain-on-exit cleanup only for dead panes.
6. Run no actual production dsh/Colima lifecycle in automation. Real user actions are available after delivery; runtime status smoke remains sanitized and read-only.

## Related specs and required ADR update

- `.trellis/spec/mac-devpilot/native/processes.md`: explicit tools/env, no shell, no arbitrary descendant/PID signalling, output handling.
- `.trellis/spec/mac-devpilot/native/tmux-authorization.md`: current generic Runner flow remains unchanged; add an explicit reference to the finite-template controller if chosen.
- `.trellis/spec/mac-devpilot/native/maintenance.md`: current read-only maintenance boundary needs the new controller/confirmation/preference rules.
- `docs/mac-devpilot/planning/ADR/003-task-order-and-scope.md`: current ADR-003 forbids external session stops; parent must record the deliberate narrow amendment.
- `docs/mac-devpilot/planning/ADR/006-usable-maintenance-features.md`: existing two-card delivery; new task extends behavior, does not retroactively mark generic DP-05 complete.

## External references

- Installed `/opt/homebrew/share/man/man1/tmux.1`, version3.6a: direct multi-argument execution lines949–961; new-session around1242; send-keys around3799; format variables around6164–6271. Existing isolated repo evidence supplements the manual.
- Local macOS27.2 SDK `/usr/include/libproc.h:96,102`; `/usr/include/sys/proc_info.h:58` onward, `PROC_PIDTBSDINFO`723, `PROC_PIDVNODEPATHINFO`741.
- Local SDK `/usr/include/sys/un.h:88`–89 and `unistd.h:673` document LOCAL_PEERCRED/LOCAL_PEERPID/getpeereid should the full authenticated Runner architecture be selected later.
- tmux manual online mirror already cited by repository: https://libtmux.org/en/tmux/latest/manual/

## Caveats / Not Found

- No native identity provider, generic Runner transport, persistent ownership store or full DP-06 implementation currently exists. The fixed-template design avoids pretending these are present; it still needs concrete process/ancestry verification for external Stop.
- No real lifecycle experiment was performed on the user's default tmux server, dshweb, port3080 or Colima. Static source proves intended signal handling, not live pnpm/tmux cleanup; the isolated integration fixture is required.
- Source has internal automatic SIGKILL escalation after grace. DevPilot cannot promise that the service's own shutdown implementation never escalates; it can promise not to send broad/forced signals itself.
- A fixed pnpm run script can internally use the project's shell (pnpm's normal implementation). The no-shell boundary here means DevPilot never synthesizes or executes a shell command string; it does not claim pnpm's package script engine is shell-free.
- The new finite-template ADR must explicitly distinguish `-c <directory>` (tmux working directory) from forbidden `sh -c` and tmux global shell-command forms.
