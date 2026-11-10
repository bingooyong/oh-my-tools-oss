# tmux 3.6a isolated-socket research

Date: 2026-11-09 (local host, macOS)

## Version and sources

- `tmux -V` reported `tmux 3.6a`.
- Primary source: the installed `tmux(1)` manual (`man tmux`, retrieved locally on the build host).
- The installed synopsis is `tmux [-2CDhlNuVv] [-c shell-command] [-f file] [-L socket-name] [-S socket-path] [-T features] [command [flags]]`.

## Isolated socket

`-L socket-name` selects an independent server socket below `$TMUX_TMPDIR` or `/tmp`, in a per-UID `tmux-UID` directory. The manual says the directory must not be world-readable, writable, or executable. `-S socket-path` selects an explicit full path and takes precedence over `-L`.

The bounded probe below used `-N` (do not start a server) and a synthetic socket name. It did not contact the default socket and returned the expected missing-socket error:

```text
tmux -L devpilot-docs-no-server-3f2d -f /dev/null -N has-session -t '=synthetic-dp05'
exit=1
error connecting to /private/tmp/tmux-501/devpilot-docs-no-server-3f2d (No such file or directory)
```

Tests should generate a unique socket name or private socket path, pass `-f /dev/null` to avoid user configuration, and clean only the socket/server created by the test. Never use the default server and never use `kill-server` for cleanup.

## Exact session matching

The manual documents `target-session` resolution in this order: session ID, exact name, name prefix, then glob. A leading `=` makes the target exact-only. Therefore adapter commands must use `-t =<validated-session-name>` (or a verified session ID) for `has-session`, `list-*`, and `kill-session`; passing a bare name can select a prefix or glob match and can adopt an external session.

`has-session -t target-session` exits 0 when the target exists and 1 when it does not. This is only existence evidence; ownership still requires the DP-05 launch record and live identity checks.

## Structured child argv

The manual states that `new-session`, `new-window`, `split-window`, `respawn-window`, and `respawn-pane` accept `shell-command [argument ...]`. When supplied as multiple arguments they execute directly without `sh -c` (example: `tmux new-window vi ~/.tmux.conf`). A single shell-command argument is passed to `/bin/sh -c`.

The adapter must therefore construct one argv element per executable/argument and use the multi-argument form. It must reject or avoid any concatenated shell string, `-c`, `run-shell`, or `sh -c` fallback. This still requires an isolated-socket integration fixture because outer `Process.arguments` safety does not prove tmux's inner execution path.

## Creation and cleanup commands

- `new-session -d -s <name> ...` creates a detached session; without `-d`, tmux attaches the client.
- `new-session -A` attaches to an existing session when the name exists, so it is unsafe for a start operation that must reject same-name external sessions.
- `kill-session -t <target>` destroys only the targeted session, closes its windows, and detaches attached clients. `kill-server` destroys every session and client and is forbidden by the DP-05 cleanup contract.

## Implementation implications

1. Set the socket/config explicitly on every tmux invocation.
2. Use an exact target (`=<name>`) and verify the full session listing/identity before any stop or cleanup.
3. Use `new-session -d -s <name>` with direct multi-argv child arguments; do not use `-A`.
4. Treat exit status as command evidence only; re-probe session, process identity, listener, and loopback health before reporting service state.


## Isolated experiment correction (2026-11-10)

See [actual argv evidence](tmux-argv-evidence.md). Multi-argument execution avoids the shell, but **standalone `;` still separates tmux commands**. Production tmux argv must contain only the bundled Runner path and validated fixed request identifiers; service argv belongs in the authenticated structured request read by Runner, not in tmux argv. The literal Tab inside `-F` is sanitized to `_` in tmux 3.6a; use the tested `#{session_id}|#{session_name}` and reject delimiter-bearing/malformed rows. Creation uses `-s <name>`; the `=` prefix is for `-t` lookup, not for creating a session name.
