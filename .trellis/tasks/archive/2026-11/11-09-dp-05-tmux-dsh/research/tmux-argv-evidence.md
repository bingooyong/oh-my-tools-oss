# Isolated tmux argv experiment

Executed 2026-11-10T03:53:54Z on macOS 26.6.2 arm64 with tmux 3.6a.

Command:

```text
python3 apps/mac-devpilot/scripts/verify-tmux-argv.py
```

Exit 0; 9 checks passed. The script emits JSON containing UTC, version, architecture,
unique socket name, check names and elapsed duration for an evidence recorder.

## Observations

- `new-session -d -s <plain-name> -c <private-directory> -- <python> -I <fixture> ...`
  directly launched the fixture. Its self-reported PID exactly matched tmux's
  `pane_pid`. Spaces, quotes, empty arguments, `$HOME`, `$(touch <synthetic-path>)`,
  glob-shaped values and an embedded `literal;value` reached the fixture literally;
  the synthetic sentinel did not exist.
- A standalone `;` is **still a tmux command separator**. The harmless probe
  `before ; display-message -p DP05_SYNTHETIC_COMMAND_SEPARATOR` gave the fixture
  only `before` and printed the display marker from tmux. Structured outer argv
  does not disable tmux's own command grammar. Production must carry controlled
  request IDs to Runner, with service executable/arguments inside the validated
  request; it must not forward arbitrary service argv through tmux.
- A literal TAB inside `-F '#{session_id}<TAB>#{session_name}'` became `_` on this
  client: `$0_dp05-primary`. Identity probes use a printable `|` delimiter with
  the fixture's restricted names. Do not validate a TAB parser using synthetic
  output that the actual client never emits.
- `has-session -t =dp05-prefix` returned 1 when only `dp05-prefix-extra` existed;
  the bare `dp05-prefix` returned 0. The external synthetic fixture's session ID,
  name, pane ID and PID remained identical after both queries.
- A second `new-session` using the same plain session name returned nonzero,
  created no second fixture receipt, and left the original identity unchanged.
- Creation uses `-s <plain-name>`. The `=` exact-match prefix belongs to target
  arguments (`-t =<name>`), not the new session's name. This corrects item 3 of
  the earlier `tmux-3.6a.md` implementation implications.

## Isolation and limits

Every server command passes `-f /dev/null -L devpilot-it-<UUID>` with a private
temporary HOME/TMPDIR/TMUX_TMPDIR and a minimal environment. No default server,
business service, network port, App instance, signal or kill command is used.
Fixtures receive only synthetic arguments and write private receipts. Cleanup
writes their distinct release markers and verifies that the isolated server
exits after its sessions end naturally. Each fixture also has a 15-second maximum
lifetime; the driver's work deadline is 35 seconds plus at most 17 seconds for
cleanup.

This experiment verifies tmux argument and target semantics only. It does not
prove production Runner IPC authorization, persisted ownership, descendant or
listener identity, health transport, service stop/restart, or DP-05 completion.

Static checks: Ruff lint, Ruff format check and `git diff --check` passed.
