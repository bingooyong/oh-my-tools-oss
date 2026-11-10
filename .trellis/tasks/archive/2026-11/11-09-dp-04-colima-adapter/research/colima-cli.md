# Colima CLI 0.10.1 research

Retrieved 2026-11-09 for the host's audited Colima 0.10.1. This research is
read-only public documentation and upstream source inspection; it did not run
`colima` locally or change a profile.

## Version basis

- Official release: [v0.10.1](https://github.com/abiosoft/colima/releases/tag/v0.10.1), published 2026-02-22.
- Pinned source: `abiosoft/colima@ed905203afdbc6fd4eae6cc301918099ff31e86e`.
- The local DP-00 baseline reports Colima 0.10.1 and observed a single JSON
  object from `colima list --json`; it also records that human-readable
  `status` wrote information to stderr. Those are local observations, not an
  authorization to start or stop Colima.

## Official documentation evidence

- [Profiles](https://colima.run/docs/profiles/) describes profiles as
  independent VMs and documents `default`, positional profile arguments,
  `--profile`, and `COLIMA_PROFILE`. It states the precedence:
  flag, command argument, environment variable, then default.
- [Commands](https://colima.run/docs/commands/) documents `start`, `stop`,
  `status`, and `list`. The profile page's list example shows `Running` and
  `Stopped`; no official page found defines a closed machine-readable status
  enum for the Lima-derived list field.

## Pinned source-reference evidence

- `abiosoft/colima@ed905203afdbc6fd4eae6cc301918099ff31e86e:cmd/list.go:L28-L52`
  accepts at most one profile and writes one JSON object per instance when
  `--json` is set. It is NDJSON, including an empty stream for no instances,
  rather than a JSON array.
- `abiosoft/colima@ed905203afdbc6fd4eae6cc301918099ff31e86e:environment/vm/lima/limautil/instance.go:L20-L34`
  gives the v0.10.1 list-object fields: `name`, `status`, `arch`, `cpus`,
  `memory`, `disk`, `dir`, `network`, `address`, `runtime`. The list command
  deliberately clears `dir`; callers must not depend on it.
- `abiosoft/colima@ed905203afdbc6fd4eae6cc301918099ff31e86e:environment/vm/lima/limautil/instance.go:L36-L47`
  recognizes only exact `Running` as the running predicate. It scans
  line-by-line and rejects an invalid JSON line at L93-L100.
- `abiosoft/colima@ed905203afdbc6fd4eae6cc301918099ff31e86e:cmd/status.go:L14-L28`
  exposes `status [profile]`, `--extended`, and `--json`. In
  `abiosoft/colima@ed905203afdbc6fd4eae6cc301918099ff31e86e:app/app.go:L371-L425`,
  `status --json` writes one object to stdout, but
  `getStatus` first rejects a non-running VM. Thus it is detail corroboration
  only for a list record already observed as `Running`; failure must not mean
  `Stopped`.
- Status JSON has these required-by-current-emitter fields:
  `display_name`, `driver`, `arch`, `runtime`, `mount_type`, `kubernetes`,
  `cpu`, `memory`, `disk`; optional endpoint fields are `ip_address`,
  `docker_socket`, `containerd_socket`, `buildkitd_socket`, and
  `incus_socket` (`abiosoft/colima@ed905203afdbc6fd4eae6cc301918099ff31e86e:app/app.go:L354-L368`). Do not persist socket URLs in
  DP-04's profile DTO; they are not required to establish VM state.
- `abiosoft/colima@ed905203afdbc6fd4eae6cc301918099ff31e86e:cmd/root/root.go:L20-L54`
  applies profile precedence as documented.
  `abiosoft/colima@ed905203afdbc6fd4eae6cc301918099ff31e86e:config/profile.go:L18-L38`
  makes `""`, `"colima"`, and `"default"` the default instance, strips one
  `colima-` prefix from custom names, then creates a `colima-<name>` instance
  ID. Therefore `foo` and `colima-foo` name the same ordinary instance; case
  is preserved and upstream does not otherwise validate or lowercase names.
  The prefix is not a safe display-name identity: `colima-default` resolves
  to the distinct ID `colima-default` but short name `default`, and similarly
  `colima-colima` resolves to ID `colima-colima` but short name `colima`.
- `abiosoft/colima@ed905203afdbc6fd4eae6cc301918099ff31e86e:cmd/stop.go:L13-L29`
  confirms normal `stop [profile]`; `--force` exists but is explicitly a
  non-graceful shutdown and is out of DP-04 scope.

## Proposed adapter contract

1. Invoke structured argv only: `colima list --json`; do not call a shell.
   Decode nonempty stdout as NDJSON, one object per line. Supporting a
   top-level array as an explicit compatibility input is reasonable, but it
   must not weaken rejection of malformed nonempty output. Ignore unknown
   added object keys; require nonempty `name` and `status`, valid numeric
   resource fields, and no duplicate canonical profile.
2. Canonicalize the lock/service identity before any read or action as an
   upstream instance ID, never as a friendly short name: default aliases
   (`default`, `colima`, empty) become `colima`; an already-prefixed input is
   preserved exactly (`colima-default` remains `colima-default`); an ordinary
   input gets one `colima-` prefix. Parse/list records must preserve raw
   `name` as this ID and may derive a display-only short name by trimming one
   prefix. Reject app-provided whitespace, NUL/control text, or an empty
   custom result before composing argv. This prevents `colima-default` from
   being accidentally retargeted to the default profile and prevents aliases
   from bypassing a per-profile operation lock.
3. The evidence-safe state mapping is `Running -> running` and documented
   `Stopped -> stopped`. Treat empty, unsupported, or unknown status text as
   `Unknown(malformedOutput)`. `Starting`, `Stopping`, and `Broken` may be
   mapped only as an adapter compatibility policy with fixtures, because they
   are product states but not a closed v0.10.1 Colima-owned enum.
4. Call `colima status --json --profile <canonical-name>` only after a list
   record reports `Running`, and only to enrich the existing running state.
   Decode the exact status object above. A failed, nonzero, timeout, malformed
   or contradictory status call makes that profile `Unknown`; it cannot turn a
   successful operation into `Running` or a failed query into `Stopped`.
5. Use `colima start --profile <name>` and `colima stop --profile <name>` as
   structured requests with the task's bounded 120-second command timeout.
   Do not use `--force`, `delete`, or a signal fallback. Exit code is only an
   operation result; always run a fresh list/probe before publishing service
   state.

## Caveats

- The CLI's list state originates in external Lima and its full enum is not
  declared by Colima 0.10.1. Do not convert every non-Running string to
  Stopped.
- `status --json` cannot be used to distinguish stopped from missing/broken:
  upstream rejects it when the guest is not running.
- The public documentation site is current rather than version-pinned. The
  pinned v0.10.1 upstream source governs DP-04 behavior when docs differ.
- Real `start`/`stop` stays outside automated validation and requires explicit
  user authorization; DP-04 uses fake executor outcomes and synthetic
  fixtures.
