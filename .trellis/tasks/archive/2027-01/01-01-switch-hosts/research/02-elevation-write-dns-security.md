# 02 — Elevation, `/etc/hosts` Write Safety, Privileged Helper, Post-Write Runner & DNS Flush Security Audit

> **Scope**: Read-only security architecture audit of SwitchHosts v5.0.4 (Apache-2.0) macOS write/elevation/helper/command/DNS paths against MacDevPilot's existing security architecture (`apps/mac-devpilot`, macOS 14+, Swift 6, ad-hoc local signing default). Clean-room design recommendations only; no code copied or modified in either repo.
>
> **Evidence Tags**:
> - `[实测基线]` — Directly verified from repository source files read in this audit.
> - `[推导估算]` — Engineering estimate, effort sizing, or macOS platform behavior inference not executed on live hardware in this read-only audit.

---

## 1. Executive Summary

### Critical Findings in SwitchHosts v5.0.4 (macOS)

1. **Doc-vs-code drift on fallback elevation `[实测基线]`**: `hosts_apply/mod.rs:9-10` and `hosts_apply/error.rs:18,35` describe `osascript`, but `hosts_apply/elevation.rs:20-21,227-465` actually uses deprecated **`AuthorizationExecuteWithPrivileges` (AEWP)** (deprecated since macOS 10.7) with a process-lifetime cached `AuthorizationRef` (`system.privilege.admin`).
2. **AEWP temp-file TOCTOU + non-atomic `/bin/cp` (`HIGH`) `[实测基线]`**: `stage_temp_file` (`elevation.rs:193-201`) writes a predictable timestamp-named file into `std::env::temp_dir()` using default umask (typically `0644`, no `O_EXCL`/`O_NOFOLLOW`), then passes the path to root `/bin/cp src dst` and a second root `/bin/chmod 644 dst` (`elevation.rs:384-407`) without re-validating owner/symlink/hash. Both `src` and `dst` follow symlinks, and `/bin/cp` truncates in place (non-atomic). Moreover, `elevate_copy` on macOS does not restrict `dst` to `/etc/hosts` (unlike Windows at `elevation.rs:208-213,558-564`).
3. **Arbitrary `wait()` child reaping in AEWP (`MEDIUM`) `[实测基线]`**: `run_privileged` (`elevation.rs:443`) calls `libc::wait(&mut wstatus)` rather than `waitpid`, risking reaping unrelated child processes (e.g., `cmd_runner` or runtime helpers) in the same process.
4. **Silent client-side XPC pinning failure & missing `beforeHash` (`MEDIUM-HIGH`) `[实测基线]`**: SwitchHosts's `SMAppService.daemon` helper (`swh_helper.rs`, `helper_proto/*`) is well-structured for Developer ID builds (hard-coded `/etc/hosts`, 5 MiB cap, NUL/UTF-8 checks, atomic rename, macOS 26 `xpc_connection_set_peer_code_signing_requirement` symbol fix). However, the client **ignores** `set_codesigning_requirement` errors (`helper_client.rs:180`), the daemon lacks a `beforeHash` drift check, uses `create(true).truncate(true)` with path-based `set_permissions`/`chown` instead of `O_CREAT|O_EXCL|O_NOFOLLOW` + fd-based `fchmod`/`fchown` (`helper_proto/mod.rs:182-199`), omits parent-dir `fsync`, and silently overwrites `/etc/hosts` on any in-app trigger without user presence gating.
5. **`cmd_runner` violates MacDevPilot's no-shell contract & `dns.rs` is NOT a cache flusher `[实测基线]`**: `cmd_runner.rs:104-112` runs arbitrary `/bin/sh -c` hooks (even on `outcome.unchanged == true` at `commands.rs:1258`), with full inherited env, unbounded stdout/stderr buffering, no process-group kill, and no secret redaction. Meanwhile, `src-tauri/src/dns.rs` is a **DoH A-record resolver**, not a cache flusher; zero occurrences of `dscacheutil`, `mDNSResponder`, or `flushcache` exist in SwitchHosts `src-tauri/` or `src/`.

### Governance Note for MacDevPilot `[实测基线]`

`docs/mac-devpilot/planning/SECURITY.md:7` currently states: *"应用仅本机当前用户运行，不提权、不读取凭据文件、不自动安装工具。"* Adding `/etc/hosts` writes requires an **explicit ADR exception** scoping elevation strictly to atomic `/etc/hosts` replacement (and optional `mDNSResponder` `SIGHUP`), while preserving zero `sudoers`, zero stored passwords, and zero arbitrary shell hooks.

### Recommended MacDevPilot Write Architecture

- **Wave 1 MVP (ad-hoc / local-signed default, `build-app.sh:7,28,69-71`)**:
  - **Zero `sudoers`, zero stored password, zero persistent root daemon.**
  - Preview exact diff + `beforeHash` + optional DNS flush toggle gated by `ConfirmationArbiterStore` (`requiresExplicitButton = true`, Return key blocked).
  - Stage validated payload (LF, UTF-8, no NUL, `<= 5 MiB`) inside a verified `0700` user-private directory (reusing `ManagedSocketListener` pattern) as a `0600` file opened with `O_CREAT|O_EXCL|O_NOFOLLOW|O_CLOEXEC`.
  - Invoke a **single-shot** `osascript` admin prompt via `stdin` (constant AppleScript source, zero interpolation) passing `[stagedPath, stagedHash, beforeHash, flushFlag]` via `on run argv` (`quoted form of`).
  - Root copies `stagedPath` into a `root:wheel 0600` `mktemp /etc/.macdevpilot-hosts.XXXXXX` file first, verifies **SHA-256 == `stagedHash`** (defeats same-UID staging swap TOCTOU), rejects `/etc/hosts` symlink, verifies **SHA-256(`/etc/hosts`) == `beforeHash`** (external drift check), applies `chown 0:0` + `chmod 0644`, atomically replaces `/etc/hosts` via same-filesystem `mv -f` (`rename(2)`), and optionally runs `/usr/bin/killall -HUP mDNSResponder` (soft-warning on failure).
  - Unprivileged follow-up runs `/usr/bin/dscacheutil -flushcache` directly via `Process` (no shell).
  - Immutable original backup (`0400`, never overwritten) + rolling pre-apply snapshots (`0600`), with rollback reusing the exact same `beforeHash`-checked apply pipeline.
- **Wave 2 Advanced (Developer ID signed builds only)**:
  - Optional `SMAppService.daemon` helper with minimal Swift/C target, mutual `xpc_connection_set_peer_code_signing_requirement` (both client and daemon pinning `identifier` + `anchor apple generic` + Team ID), fail-closed pinning on both sides, `beforeHash` parameter in XPC request, `O_CREAT|O_EXCL|O_NOFOLLOW` + fd-based `fchmod`/`fchown` + dir `fsync`, and explicit user-confirmation gating.

---

## 2. Structured Comparison Table

| Area | SwitchHosts v5.0.4 Reference (`file:line`) | MacDevPilot Baseline Reference (`file:line`) | Classification | Effort | Rationale |
| --- | --- | --- | --- | --- | --- |
| Direct write fallback (`std::fs::write`) | `src-tauri/src/hosts_apply/write.rs:135,191` | `docs/mac-devpilot/planning/SECURITY.md:7` (no elevation default) | **Reject** (in-place truncate); **Wave 1 MVP** (no-op short-circuit `write.rs:119-126`) | S | `std::fs::write` follows symlinks and truncates non-atomically. Keep byte-identical short-circuit to avoid unnecessary admin prompts. |
| `append` mode marker splicing | `src-tauri/src/hosts_apply/write.rs:35-36,368-437` | N/A (new feature) | **Wave 1 MVP** (with explicit MacDevPilot markers) | S | Preserves unmanaged head/tail entries while making repeated applies idempotent/byte-identical. |
| `beforeHash` / optimistic drift check | Missing in `write.rs:107-149` and `helper_proto/mod.rs:58-69`; partial in `restore_at` (`write.rs:176-179`) | `ManagedRunnerTransport.swift:234-252` (re-check digest/stamp before commit) | **Wave 1 MVP** | S | Prevents silently clobbering concurrent external edits to `/etc/hosts` during the auth prompt window. |
| Payload validation (5 MiB, UTF-8, no NUL) | `src-tauri/src/helper_proto/mod.rs:47,128-138`; `hosts_text.rs:72-77` (no size cap on direct path) | `ManagedRunnerTransport.swift:10,239` (bounded frame + validate) | **Wave 1 MVP** | S | Uniformly enforce size cap, UTF-8, LF normalization, and no NUL across ALL paths before staging or hashing. |
| `osascript` admin prompt + `0600` staged file + `on run argv` | Comment drift only (`hosts_apply/mod.rs:9`, `error.rs:18,35`); actual code uses AEWP | `apps/mac-devpilot/scripts/build-app.sh:7,28,69-71` (ad-hoc default) | **Wave 1 MVP** | M | Works cleanly on ad-hoc/local-signed macOS 14+ builds with zero `sudoers`, zero stored passwords, and zero persistent root daemon. |
| `AuthorizationExecuteWithPrivileges` (AEWP) + cached `AuthorizationRef` | `src-tauri/src/hosts_apply/elevation.rs:227-465` | `docs/mac-devpilot/planning/SECURITY.md:7` | **Reject** | — | Deprecated since macOS 10.7, broad cached `system.privilege.admin` blast radius, `wait()` child-reaping bug (`elevation.rs:443`), unvalidated temp-file swap + non-atomic `/bin/cp`. |
| Predictable `temp_dir` staging + `/bin/cp` + `/bin/chmod` | `src-tauri/src/hosts_apply/elevation.rs:193-201,384-407` | `ManagedRunnerTransport.swift:158-169,266-275` (`0700` dir, `0600` `O_NOFOLLOW`, `fstat`) | **Reject** (reuse MacDevPilot private staging pattern) | — | Predictable timestamp filename, default umask, symlink-following `cp`/`chmod`, non-atomic write, missing `dst == /etc/hosts` check on macOS. |
| `SMAppService.daemon` + XPC privileged helper | `src-tauri/src/bin/swh_helper.rs:1-26`; `helper_admin.rs:1-424`; `helper_client.rs:1-267`; `helper_proto/{mod,daemon,xpc}.rs`; `helper/net.oldj.switchhosts.helper.plist:1-38` | `SettingsWindowController.swift:23,64` (uses `SMAppService.mainApp` only); `build-app.sh:7,73-77` (optional `developer-id`) | **Wave 2 Advanced** (Developer ID builds only) | L | Best UX for signed builds (one-time approval), but incompatible with ad-hoc builds lacking Team ID / Apple anchor for XPC peer pinning. |
| XPC peer pinning fallback (`dlsym` macOS 26 fix) | `src-tauri/src/helper_proto/xpc.rs:110-137`; `daemon.rs:51` (fail-closed); `helper_client.rs:180` (ignores error!) | `ManagedRunnerTransport.swift:61-69` (OS-credential peer check concept) | **Wave 2 Advanced** (fix client fail-closed) | S | Canonical `xpc_connection_set_peer_code_signing_requirement` prevents macOS 26 breakage; client MUST fail closed too. |
| `SMJobBless` legacy helper | Referenced in comment only (`elevation.rs:240`) | None | **Reject** | — | Deprecated in macOS 13+; requires Developer ID signing + legacy plist plumbing superseded by `SMAppService`. |
| Atomic temp+rename on `/etc/` with `0644 root:wheel` | `src-tauri/src/helper_proto/mod.rs:171-206` (missing `O_EXCL`/`O_NOFOLLOW`, fd ops, dir `fsync`) | `docs/mac-devpilot/planning/SECURITY.md:38` (atomic replace + symlink tests) | **Wave 1 MVP** (hardened) | S | Same-filesystem `rename(2)` eliminates partial reads by `mDNSResponder`/apps; harden with `mktemp`, SHA-256 check, `chown 0:0`, `chmod 0644`. |
| Immutable original backup + rollback | `write.rs:131-133,171-196,259-299` (encoding-only `.bin` backup; compensation checks `expected`) | `docs/mac-devpilot/planning/SECURITY.md:37-38` (preserve unknown/original bytes) | **Wave 1 MVP** | S | Guarantees one-click recovery to exact pre-MacDevPilot `/etc/hosts` bytes; rollback reuses `beforeHash`-gated apply path. |
| `cmd_after_hosts_apply` shell runner (`/bin/sh -c`) | `src-tauri/src/hosts_apply/cmd_runner.rs:1-196`; `commands.rs:1258`; `Pref/Commands.tsx:36-37` | `docs/mac-devpilot/planning/SECURITY.md:9` (no shell templates/eval); `tmux-authorization.md:67-71` | **Reject** | — | Arbitrary shell execution violates MacDevPilot's security contract; also inherits full env, buffers unbounded output, misses pgid kill, runs even when `unchanged == true`. |
| DNS cache flush (`dscacheutil` + `mDNSResponder`) | **Absent** in SwitchHosts (`src-tauri/src/dns.rs` is DoH A-record resolver, lines 1-315) | N/A | **Wave 1 MVP** (allowlisted toggle, no shell) | S | Bundle `/usr/bin/killall -HUP mDNSResponder` into the same root transaction (soft-warn) + unprivileged `/usr/bin/dscacheutil -flushcache` via `Process`. |
| DoH remote domain resolver (`dns.rs`) | `src-tauri/src/dns.rs:1-1192` | `docs/mac-devpilot/planning/SECURITY.md:39` (loopback-only health) | **Reject** (out of scope for Wave 1; evaluate separately) | L | Unrelated to DNS cache flushing; introduces outbound network + custom URL template surface outside local hosts apply. |
| Explicit user confirmation & anti-Return guard | Absent on apply (`elevation.rs:152-181` silently prompts/uses cached auth) | `ConfirmationArbiter.swift:41-151` (`requiresExplicitButton = true`, `0.4s` cooldown) | **Wave 1 MVP** | S | Reuses existing MacDevPilot single-slot confirmation arbiter before triggering elevation. |
| Helper repair mutex + cooldown + generation probe | `helper_admin.rs:119-167`; `helper_client.rs:54-121` | N/A | **Wave 2 Advanced** | S | Smart safeguard against BTM/launchd wedging if `SMAppService.daemon` is added later. |

---

## 3. Deep Audit of All SwitchHosts v5.0.4 macOS Write Modes

### 3.1 Mode 1 — Direct Write (`hosts_apply/write.rs`) `[实测基线]`

- **Orchestration**: `apply_to_system_hosts` (`write.rs:55-63`) acquires a global in-process `SYSTEM_WRITE_LOCK` (`write.rs:28`), calls `apply_at` (`write.rs:90-156`), validates `write_mode ∈ {"append", "overwrite"}` (`write.rs:95-99`) and rejects NUL bytes via `hosts_text::validate_system_text` (`hosts_text.rs:72-77`).
- **Strengths**:
  - Byte-identical no-op short-circuit (`write.rs:119-126`) prevents redundant elevation prompts.
  - Pre-conversion raw-byte backup (`backup_before_conversion`, `write.rs:131-133,259-299`) uses `create_new(true)` + `sync_all()` + `rename()` to avoid truncated backups on `ENOSPC`.
  - Append-mode marker splicing (`write.rs:368-437`) preserves unmanaged head/tail content and anchors empty managed blocks when a tail exists so entry order (first-match-wins) does not silently flip.
  - `restore_at` (`write.rs:171-196`) checks `hosts_bytes_match(&current_bytes, expected, None)` and returns `HostsApplyError::ContentChanged` rather than overwriting newer external edits.
- **Vulnerabilities / Gaps**:
  1. **Follows symlinks & non-atomic**: `read_system_hosts_bytes` (`write.rs:250-257`) uses `std::fs::read` (follows symlinks; treats `NotFound` as empty bytes). `std::fs::write` (`write.rs:135,191`) uses `O_WRONLY|O_CREAT|O_TRUNC` — non-atomic window and symlink-following.
  2. **TOCTOU / missing drift check**: Between `read_system_hosts_bytes` (`write.rs:107`) and `std::fs::write` (`write.rs:135`) or `write_privileged` (`write.rs:144`), no hash/inode/mtime re-verification occurs.
  3. **No payload size cap**: `MAX_PAYLOAD_BYTES` (5 MiB) is enforced only in `helper_proto::validate_payload` (`helper_proto/mod.rs:47,128-138`), not in `write.rs`.
  4. **In-memory encoding backup gaps**: `persist_encoding_backup` (`write.rs:288-299`) does not enforce `0600` mode or `O_NOFOLLOW`, and uses predictable `.tmp` extension alongside `create_new(true)` on the `.tmp` file.

### 3.2 Mode 2 — Interactive Elevation Fallback: AEWP vs Comments Claiming `osascript` (`hosts_apply/elevation.rs`) `[实测基线]`

- **Doc-vs-code drift**: `hosts_apply/mod.rs:9-10` and `hosts_apply/error.rs:18,35` state macOS uses `osascript`, and `error.rs:17-22` keeps `NoAccess` unused on macOS. In reality, **zero `osascript` calls exist in `src-tauri/`**. The macOS fallback is `Security.framework` **`AuthorizationExecuteWithPrivileges` (AEWP)** (`elevation.rs:244-472`).
- **Vulnerabilities / Gaps**:
  1. **CRITICAL — Staging temp-file TOCTOU & symlink exposure (`elevation.rs:193-201,384-391`)**:
     - `stage_temp_file` writes `std::env::temp_dir().join(format!("swh_apply_{stamp}.hosts"))` with plain `std::fs::write` — predictable name (timestamp only), default umask (not `0600`), no `O_CREAT|O_EXCL|O_NOFOLLOW`.
     - Root executes `/bin/cp src dst` without verifying `src` ownership, symlink status, or content hash. A local attacker swapping `src` to a symlink pointing to a root-only file causes root to copy secret bytes into world-readable `/etc/hosts` (**arbitrary root-assisted file read**), or swapping content grants **arbitrary `/etc/hosts` hijack**.
  2. **HIGH — Non-atomic `/bin/cp` + separate `/bin/chmod 644` + unvalidated `dst` (`elevation.rs:384-407,455-472`)**:
     - `/bin/cp` truncates and writes the existing inode in place (partial reads by resolvers during write) and follows symlinks on both `src` and `dst`.
     - `/bin/chmod 644 dst` runs as a second elevated call and also follows symlinks; no `chown 0:0`.
     - Unlike Windows (`is_allowed_windows_elevation_target`, `elevation.rs:208-213,558-564`), macOS `elevate_copy` does not assert `dst == /etc/hosts`. (Only the helper branch at `elevation.rs:134` checks `target == Path::new(SYSTEM_HOSTS_PATH)`.)
  3. **MEDIUM — Process-lifetime cached `AuthorizationRef` (`elevation.rs:299-359`)**:
     - Requests `system.privilege.admin` with `PreAuthorize | ExtendRights | InteractionAllowed` (`elevation.rs:318,331-333`) and caches it in `static CACHED_AUTH`. Note: Rust `static` variables do **not** run `Drop` at process exit, so `AuthorizationFree` only executes inside `invalidate_cached_auth` (`elevation.rs:356-359`).
     - Broad blast radius: holding a cached admin `AuthorizationRef` allows any compromised code path inside the process to execute arbitrary root binaries silently until the OS auth timeout expires.
  4. **MEDIUM — `libc::wait(&mut wstatus)` child-reaping bug (`elevation.rs:443`)**:
     - AEWP does not return a child PID, so `run_privileged` drains `communicationsPipe` to EOF and calls `wait()`. If another child process (e.g., `cmd_runner` or helper) exits earlier in the same process, `wait()` can reap the wrong child and misreport exit status.
  5. **LOW/DEBT — Deprecated API & non-UTF-8 rollback routing (`elevation.rs:51-58,238-242`)**:
     - Deprecated since macOS 10.7; relies on unsafe C FFI.
     - Non-UTF-8 rollback snapshots bypass the helper and always use AEWP (`elevation.rs:51-58`).

### 3.3 Mode 3 — Privileged Helper Daemon (`SMAppService.daemon` + XPC) `[实测基线]`

Files: `src-tauri/src/bin/swh_helper.rs`, `src-tauri/src/hosts_apply/helper_admin.rs`, `src-tauri/src/hosts_apply/helper_client.rs`, `src-tauri/src/helper_proto/{mod,daemon,xpc}.rs`, `src-tauri/helper/net.oldj.switchhosts.helper.plist`.

- **Well-engineered strengths worth keeping in mind for Wave 2**:
  - Uses modern `SMAppService.daemonServiceWithPlistName:` (macOS 13+, `helper_admin.rs:217-225,290`), plist uses `BundleProgram`, `MachServices`, `AssociatedBundleIdentifiers`, no `KeepAlive` (`net.oldj.switchhosts.helper.plist:14-37`).
  - Minimal attack surface binary (`swh_helper.rs:1-26`): links only `helper_proto`, no Tauri/reqwest/storage.
  - Hard-coded write target `SYSTEM_HOSTS_PATH = "/etc/hosts"` (`helper_proto/mod.rs:147`); IPC carries **no path**.
  - Daemon validates `<= 5 MiB`, no NUL, valid UTF-8 (`helper_proto/mod.rs:128-138`).
  - Uses `dlsym` to prefer canonical `xpc_connection_set_peer_code_signing_requirement` and fall back to legacy `xpc_connection_set_codesigning_requirement` for pre-macOS 26 (`helper_proto/xpc.rs:110-137`).
  - Daemon fails closed if `set_codesigning_requirement` returns non-zero (`helper_proto/daemon.rs:51-58`), pinning client to `identifier "net.oldj.switchhosts" and anchor apple generic and certificate leaf[subject.OU] = "J5J6USUX2F"` (`helper_proto/mod.rs:84-88`).
  - Session-scoped lazy registration cap (`HELPER_REGISTER_ATTEMPTED`, `elevation.rs:152-181`), BTM repair mutex + 5s cooldown (`helper_admin.rs:119-167`), generation-gated single-flight 8s read probe (`helper_client.rs:54-121`).
  - Safe unified logging via `syslog(priority, "%s", msg)` (`helper_proto/daemon.rs:169-178`).
- **Vulnerabilities / Gaps**:
  1. **Client ignores pinning failure (`helper_client.rs:180`)**: `let _ = set_codesigning_requirement(conn, req.as_ptr());` fails open on client side — if pinning fails, `/etc/hosts` payloads could be sent to an unpinned Mach service (spoofing `STATUS_OK` or capturing hosts content).
  2. **Weaker client-side requirement (`helper_proto/mod.rs:99-101`)**: Pins Team ID + Apple anchor without `identifier` (unlike daemon-side pinning). Any other app signed by the same team could satisfy it if it obtained the system Mach service name.
  3. **Temp-file hardening gaps in `write_atomic` (`helper_proto/mod.rs:182-199`)**:
     - Uses `.write(true).create(true).truncate(true)` on predictable `.swh-hosts.<pid>.<seq>.tmp` instead of `create_new(true)` (`O_EXCL`) + `O_NOFOLLOW`. (`/etc` is `root:wheel 0755`, limiting practical exploitation, yet still weak defense-in-depth.)
     - Uses path-based `std::fs::set_permissions` and `chown` instead of fd-based `fchmod`/`fchown`.
     - Missing `fsync` on `/etc` directory fd after `rename()`.
  4. **No `beforeHash` / optimistic concurrency check**: `OP_WRITE` (`daemon.rs:106-127`) unconditionally replaces `/etc/hosts`, silently dropping concurrent edits made outside SwitchHosts.
  5. **No empty-payload guard**: `validate_payload(b"")` returns `Ok(())` (`helper_proto/mod.rs:220-224`), permitting accidental wipe of `localhost`.
  6. **Silent root writes without user confirmation**: Any internal caller (including background remote-hosts refresh or HTTP API) can overwrite `/etc/hosts` silently once installed.
  7. **Blocking `write_hosts` with no timeout (`helper_client.rs:28-38`)**: Relies on a prior `probe_version()`; a daemon hang between probe and write stalls the apply thread.
  8. **Incompatible with ad-hoc signing (`helper_admin.rs:362-402`)**: `is_signable_build()` explicitly returns `false` without Team ID + Apple anchor.
  9. **Unused `OP_PING` (`helper_proto/mod.rs:66`, `daemon.rs:97`)**: Minor dead protocol surface.

### 3.4 Mode 4 — Post-Write `cmd_runner` (`hosts_apply/cmd_runner.rs`) `[实测基线]`

- **Good improvements over Electron**: Runs as **current user** (never elevated, `cmd_runner.rs:11-14`), sets `stdin(Stdio::null())` (`cmd_runner.rs:107`), hard 30s timeout with `kill_on_drop(true)` (`cmd_runner.rs:34,72-97,110`), journal capped at 200 entries with `atomic_write` (`cmd_runner.rs:35,155-171`).
- **Critical flaws for MacDevPilot**:
  1. **Arbitrary `/bin/sh -c` execution (`cmd_runner.rs:104-112`)**: Directly violates `docs/mac-devpilot/planning/SECURITY.md:9` (*"无字符串 Shell 模板、eval 或 P0 Shell 后备"*) and `.trellis/spec/mac-devpilot/native/tmux-authorization.md:67-71`.
  2. **Runs even on no-op applies (`commands.rs:1229,1258`)**: `outcome.unchanged` guards `history::record_change`, **not** `cmd_runner::run`.
  3. **Process-group orphan on timeout**: `kill_on_drop(true)` kills only `/bin/sh`, not child processes spawned in its subshell.
  4. **Full env inheritance**: No `env_clear()` / allowlist — leaks secrets in app env to arbitrary scripts.
  5. **Unbounded stdout/stderr buffering & unredacted JSON persistence**: `wait_with_output()` buffers arbitrarily large output in memory and persists raw text to `cmd-after-apply.json` (`commands.rs:1260`), violating MacDevPilot's 1 MiB UI cap and no-secret-logging rules (`docs/mac-devpilot/planning/SECURITY.md:40-41`).

### 3.5 DNS Cache Flush (`src-tauri/src/dns.rs` + repo search) `[实测基线]`

- `SwitchHosts/src-tauri/src/dns.rs` is **NOT** a DNS cache flusher — it implements a **DNS-over-HTTPS (DoH) IPv4 A-record resolver** (`builtin_providers` at `dns.rs:70-100`: Ali DoH, DNSPod, Cloudflare, Google, plus custom template) for domain-sourced remote hosts entries.
- Full-repo search across `SwitchHosts/src-tauri/` and `SwitchHosts/src/` found **zero references** to `dscacheutil`, `mDNSResponder`, or `flushcache`.
- SwitchHosts leaves DNS cache flushing to user-configured `cmd_after_hosts_apply` (`cmd_runner.rs:13`), which runs **unprivileged** — meaning `killall -HUP mDNSResponder` cannot even succeed there without `sudoers`/`NOPASSWD` or an extra `sudo` prompt `[推导估算]`.

---

## 4. Concrete Zero-`sudoers`, Zero-Stored-Password Design for MacDevPilot (macOS 14+, Swift 6, Ad-Hoc Signed)

### 4.1 Elevation Mechanism Tradeoff Matrix

| Option | Ad-Hoc Compatible (`build-app.sh:7`) | Zero `sudoers` / Zero Stored Password | Persistent Root Surface | Code-Signing / Peer Auth | Verdict |
| --- | --- | --- | --- | --- | --- |
| **`SMJobBless`** | No | Yes | Yes (LaunchDaemon) | Deprecated macOS 13+; requires Apple cert + plist pinning | **Reject** |
| **`SMAppService.daemon` + XPC** | **No** (no Team ID, CDHash changes every rebuild per `build-app.sh:28`; XPC peer pinning cannot stay stable without Team ID `[推导估算]`) | Yes (one-time approval) | Yes (LaunchDaemon in Login Items) | Strong **only** with Developer ID (`anchor apple generic` + Team ID + `identifier`) | **Wave 2 Advanced** (Developer ID profile only) |
| **AEWP (`AuthorizationExecuteWithPrivileges`)** | Yes | Yes (caches broad right) | No (in-process cached ref) | Deprecated macOS 10.7; C FFI; no diff binding; `wait()` bug | **Reject** |
| **`osascript` admin prompt + `0600` staged file + `on run argv`** | **Yes** | **Yes** | **No** (exits immediately) | OS SecurityAgent dialog; payload cryptographically bound by `stagedHash` | **Wave 1 MVP (Recommended)** |

**Why `SMAppService.daemon` fails for Wave 1 ad-hoc MacDevPilot**:
- `apps/mac-devpilot/scripts/build-app.sh:28,69-71` signs with `--sign - --timestamp=none`, explicitly warning *"the code identity changes on every rebuild"*.
- Without a Developer ID Team ID, you face an unacceptable dichotomy:
  - Pin CDHash → helper breaks on every local rebuild, forcing constant unregister/re-register churn in BTM.
  - Omit peer pinning → any local process can impersonate the client and rewrite `/etc/hosts` as root (**local privilege escalation**).
- MacDevPilot also already uses `SMAppService.mainApp` only for Login Items (`SettingsWindowController.swift:23,64`), NOT a privileged daemon.

### 4.2 Wave 1 End-to-End Write & Rollback Pipeline

#### Step 1 — Pre-flight Validation & No-Op Short-Circuit (Unprivileged, Swift 6)
1. Validate target is strictly the compile-time constant `"/etc/hosts"`. No caller-supplied destination path.
2. Read current `/etc/hosts` safely with `open("/etc/hosts", O_RDONLY | O_NOFOLLOW | O_CLOEXEC)` + `fstat`:
   - If `ELOOP` / `S_IFLNK` → fail closed (`HostsWriteError.symlinkTarget`).
   - If `ENOENT` → record `beforeHash = "__ABSENT__"`; otherwise verify `S_IFREG`, size `<= 5 MiB`, compute lowercase hex SHA-256 `beforeHash`.
   - Record file flags (`st_flags & UInt32(UF_IMMUTABLE | SF_IMMUTABLE)`) — if immutable, fail closed (`HostsWriteError.immutableTarget`). Never run `chflags`.
3. Compose final bytes (LF line endings, strict UTF-8, zero NUL bytes, `<= 5 MiB`). Check for `localhost` loopback entry (`127.0.0.1`/`::1`) and attach a **non-blocking warning badge** if absent.
4. **No-op short-circuit**: If `stagedHash == beforeHash`, return `.unchanged` immediately (zero confirmation modal, zero admin prompt, zero DNS flush).

#### Step 2 — Explicit User Confirmation (`ConfirmationArbiterStore`)
- Reuse `ConfirmationArbiterStore` (`ConfirmationArbiter.swift:109-152`, single global slot, `requiresExplicitButton = true`, `cooldown = 0.4s`, Return key blocked at `ConfirmationArbiter.swift:83-85`).
- Display: target `/etc/hosts`, unified line diff summary (counts + preview), short `beforeHash` prefix (`12` hex chars), optional warning if `localhost` missing, and toggle for DNS cache flush (`default: true`).
- Only an explicit button click approves a `ConfirmationProposal` tied to this exact `(stagedHash, beforeHash, flushDNS)`.

#### Step 3 — Private `0600` Staging (Reusing `ManagedRunnerTransport` Hardening)
- Base dir: `~/Library/Application Support/MacDevPilot/hosts-staging/<uuid>/` (same ownership checks as `ManagedSocketListener`, `ManagedRunnerTransport.swift:158-169`):
  - `mkdir(dir, 0o700)` + `lstat` verifying `S_IFDIR`, `st_uid == getuid()`, `(st_mode & 0o777) == 0o700`; capture `st_ino`.
- File: `<dir>/payload.hosts` (mode `0o600`):
  - `open(path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)` (matches `ManagedRunner.execute`, `ManagedRunnerTransport.swift:266-275`).
  - `fstat` verifying `S_IFREG`, `st_uid == getuid()`, `st_nlink == 1`, `(st_mode & 0o777) == 0o600`.
  - Write full bytes, `fsync(fd)`, close.
- Always clean up in `defer` (verify `lstat` `st_ino` matches before `unlink` + `rmdir`).

#### Step 4 — Immutable Original Backup & Rolling Snapshots
- Directory: `~/Library/Application Support/MacDevPilot/hosts-backups/` (`0700`, verified via `lstat`).
- **One-time immutable original backup**: On first-ever write (when `original.hosts` does not yet exist), capture exact original `/etc/hosts` bytes into `original.hosts` (`O_CREAT|O_EXCL|O_NOFOLLOW`, `0o400`, `fsync` file + dir) alongside `original.meta.json` (`sha256`, `byteLength`, `capturedAt`, `wasAbsent`). Never overwrite or auto-prune `original.hosts`.
- **Rolling pre-apply snapshots**: Save `before-<iso8601>-<uuid>.hosts` (`0o600`, `fsync`), capped at e.g. 50 entries (oldest pruned).
- **Rollback**: Simply invokes Steps 1–6 using `original.hosts` (or any selected snapshot) as input, **still enforcing `beforeHash`** so rolling back never silently wipes subsequent external edits (unless the user re-reviews the fresh diff and confirms).

#### Step 5 — Shell-Injection-Proof `osascript` Invocation (`on run argv` + Root Verification)
- **Zero interpolation into AppleScript or shell strings.** Both the AppleScript and the embedded POSIX root script are compile-time constants (`static let`).
- Launch `/usr/bin/osascript` via Foundation `Process` with arguments `["-", stagedPath, stagedHash, beforeHash, flushFlag]`, piping the **constant** AppleScript over `stdin` (keeps script out of `ps` argv; hosts content is **never** passed via argv, env, or script — `ps` sees only the UUID path and SHA-256 hashes!).
- Validate inputs strictly in Swift **before** launch:
  - `stagedPath`: canonical path under `hosts-staging/<uuid>/payload.hosts` (reject `'`, `\n`, `\r`, `\0`, `..`).
  - `stagedHash`: matches `^[0-9a-f]{64}$`.
  - `beforeHash`: matches `^(?:[0-9a-f]{64}|__ABSENT__)$`.
  - `flushFlag`: `"0"` or `"1"`.

```applescript
-- Constant AppleScript delivered via stdin (NO string interpolation)
on run argv
  set stagedPath to item 1 of argv
  set stagedHash to item 2 of argv
  set beforeHash to item 3 of argv
  set flushFlag to item 4 of argv
  set cmd to "/bin/sh -c " & quoted form of rootScript & " -- " & quoted form of stagedPath & " " & quoted form of stagedHash & " " & quoted form of beforeHash & " " & quoted form of flushFlag
  do shell script cmd with administrator privileges
end run
```

*(Note: `rootScript` is a compile-time constant embedded inside the AppleScript literal via `static let`, containing zero dynamic data. Inside `sh -c`, arguments arrive strictly as `$1..$4`, never parsed as shell syntax.)*

```sh
# Constant POSIX root script — executed with fixed PATH, arguments strictly in "$1".."$4"
set -eu
umask 077
export PATH=/usr/bin:/bin:/usr/sbin:/sbin

staged="$1"
staged_hash="$2"
before_hash="$3"
flush_flag="$4"
target="/etc/hosts"

# 1. Reject symlinked source or target
[ -L "$staged" ] && exit 20
[ -f "$staged" ] || exit 20
[ -L "$target" ] && exit 21

# 2. Isolate staged payload into a root-owned 0600 temp file on the SAME filesystem (/etc/)
tmp="$(mktemp /etc/.macdevpilot-hosts.XXXXXX)"
cleanup() { rm -f "$tmp"; }
trap cleanup EXIT

cat < "$staged" > "$tmp"

# 3. Verify cryptographic integrity AFTER bytes are isolated in root-owned $tmp
#    (Defeats same-UID staging swap/TOCTOU during the OS password prompt!)
actual_staged_hash="$(/usr/bin/shasum -a 256 "$tmp" | /usr/bin/awk '{print $1}')"
[ "$actual_staged_hash" = "$staged_hash" ] || exit 22

# 4. External drift check on current /etc/hosts
if [ -e "$target" ]; then
  [ -f "$target" ] || exit 21
  actual_before_hash="$(/usr/bin/shasum -a 256 "$target" | /usr/bin/awk '{print $1}')"
else
  actual_before_hash="__ABSENT__"
fi
[ "$actual_before_hash" = "$before_hash" ] || exit 23

# 5. Enforce ownership & permissions BEFORE atomic swap
/usr/sbin/chown 0:0 "$tmp"
/bin/chmod 0644 "$tmp"

# 6. Atomic same-filesystem rename(2) over /etc/hosts
/bin/mv -f "$tmp" "$target"
trap - EXIT

# 7. Optional privileged DNS responder reload (soft warning — never fails hosts write)
if [ "$flush_flag" = "1" ]; then
  if ! /usr/bin/killall -HUP mDNSResponder 2>/dev/null; then
    echo "WARN_DNS_HUP_FAILED"
  fi
fi
```

#### Step 6 — Exit Code Mapping, Unprivileged Cache Flush & Post-Verify
- Distinct typed error mapping in Swift:
  - `osascript` stderr contains `(-128)` → `.cancelled` (user dismissed dialog)
  - Exit `20` → `.invalidStaging`
  - Exit `21` → `.symlinkOrSpecialTarget`
  - Exit `22` → `.stagedIntegrityMismatch` (potential tampering during prompt!)
  - Exit `23` → `.contentChanged` (external drift; offer reload & re-diff)
  - Other non-zero → `.elevationFailed(code:)` (redact any sensitive text; never log hosts content)
- On exit `0`:
  - If `flushDNS == true`, run `/usr/bin/dscacheutil -flushcache` directly via `Process` (unprivileged, no shell, 5s timeout). If stdout contained `WARN_DNS_HUP_FAILED` or `dscacheutil` exits non-zero, surface a **non-fatal warning** (do NOT roll back `/etc/hosts`).
  - Re-read `/etc/hosts` (`O_NOFOLLOW`) and assert `postHash == stagedHash`; log only `(operationID, beforeHashPrefix, afterHashPrefix, byteCount, flushResult)` — never hosts entries.

### 4.3 Security Property Check & Residual Risks

- **Zero `sudoers` / Zero stored password**: Uses only macOS SecurityAgent's native prompt; app never sees, reads, or stores the admin password.
- **Symlink following (`O_NOFOLLOW`)**: Enforced on Swift read/stage/backup and root `[ -L ]` checks on both `staged` and `/etc/hosts`.
- **Same-UID staging swap TOCTOU**: Completely neutralised for payload integrity because root copies bytes into a `root:wheel 0600` file in `/etc/` *before* verifying SHA-256 against the user-approved `stagedHash`.
- **Residual TOCTOU (explicitly documented, matching `docs/mac-devpilot/planning/SECURITY.md:32`)**:
  - A tiny window exists between `[ "$actual_before_hash" = "$before_hash" ]` and `mv -f "$tmp" "$target"`. Because `/etc` is `root:wheel 0755`, only another **root** process could race here. In Wave 2 (`SMAppService.daemon` in compiled Swift/C), we can tighten `staged` with `open(..., O_NOFOLLOW)` + `fstat` and `fsync` `/etc` dirfd after `rename()`.
  - `osascript` executes `cat < "$staged"` as root: if a local attacker replaced `staged` with a FIFO/device during the password dialog, `cat` could block. Adding a **size/timeout guard** or checking `[ -f "$staged" ] && [ ! -L "$staged" ]` immediately narrows this; Wave 1 also uses a `60s` Process timeout on `osascript` `[推导估算]`? Wait — do NOT kill mid-password-prompt aggressively; either warn/wait or document FIFO risk as negligible inside user-private `0700` dir owned by `getuid()`. (Only a compromised same-UID process could swap inside `0700`!)
- **Note on `stagedPath` confidentiality**: `0700` dir + `0600` file protects internal hostnames from other local users; `tmp` in `/etc/` stays `0600` until `chmod 0644` immediately before `mv -f`.
- **No arbitrary post-write command runner**: Rejects SwitchHosts's `cmd_after_hosts_apply` (`/bin/sh -c`). Only the allowlisted DNS flush toggle is supported.
- **AppleScript `stdin` + `Process` timeout note**: Run `osascript` off the `MainActor` (matching `managedIO` pattern in `ManagedRunnerTransport.swift:208-217`), serialize applies via an `actor HostsWriter`, and ensure cancellation cleans up staging files only after the child exits.

### 4.4 Wave 2 Migration Path (Developer ID Builds Only)

If MacDevPilot later ships with `--signing-profile developer-id` (`build-app.sh:7,73-77`):
1. Add a minimal `DevPilotHostsHelper` LaunchDaemon registered via `SMAppService.daemon(plistName:)`, reusing the proven patterns from SwitchHosts (`swh_helper.rs`, `helper_proto/xpc.rs:110-137`, `helper_admin.rs:119-167`, `helper_client.rs:54-121`).
2. **Fix every SwitchHosts helper gap**:
   - **Fail-closed** `xpc_connection_set_peer_code_signing_requirement` on **both** daemon AND client.
   - Pin full `identifier` + `anchor apple generic` + `subject.OU` in **both** directions.
   - Include `beforeHash` + `flushDNS` in XPC dictionary (still NO path parameter — `/etc/hosts` remains compile-time constant).
   - Reject empty payloads that strip `localhost` unless an explicit override confirmation flag is set.
   - Use `open(..., O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)` + `fchmod`/`fchown` on the **fd** + `fsync(filefd)` + `rename()` + `fsync(dirfd)`.
   - Keep `ConfirmationArbiterStore` in the app so silent background refreshes cannot modify `/etc/hosts` without explicit user intent.
3. Retain Wave 1 `osascript` fallback automatically whenever `isDeveloperIDBuild == false` (ad-hoc/local builds) or `SMAppService` is `requiresApproval` / `unreachable`.

---

## 5. Required Verification Matrix (For Wave 1 Implementation) `[推导估算]`

| Test Case | Property Verified | Isolation Requirement |
| --- | --- | --- |
| Unit: staging dir/file permissions | `0700` dir, `0600` file, `O_EXCL`/`O_NOFOLLOW`, `st_nlink == 1`, cleanup on error/cancel | Temp dir only |
| Unit: payload validation | Reject `> 5 MiB`, NUL, invalid UTF-8; accept LF/CRLF normalized; warn on missing `localhost` | Pure Core |
| Unit: strict `argv` validators | Reject `'`, `\n`, `\0`, `..`, uppercase/short hash, non-`0`/`1` flag | Pure Core |
| Unit: constant AppleScript/root script | Snapshot test asserting zero interpolation & fixed `PATH` | Pure Core |
| Unit: no-op short-circuit | Byte-identical `beforeHash == stagedHash` triggers zero confirmation & zero executor calls | Fake executor |
| Integration (non-root temp target): symlink target & FIFO | `O_NOFOLLOW` fails closed with `.symlinkOrSpecialTarget` | Private temp dir |
| Integration (non-root temp target): `stagedHash` tamper between stage and root copy | Fails with exit `22` (`.stagedIntegrityMismatch`), target untouched | Private temp dir |
| Integration (non-root temp target): `beforeHash` external drift | Fails with exit `23` (`.contentChanged`), target untouched | Private temp dir |
| Integration (non-root temp target): atomic rename & immutable backup | Original `0400` file unchanged after multiple applies; rollback restores exact bytes | Private temp dir |
| Integration: `osascript` cancel (`-128`) | Maps cleanly to `.cancelled`, staging cleaned up | Fake process or manual |
| Integration: `ConfirmationArbiter` | Blocks Return key, enforces exclusivity and `0.4s` cooldown | Core test |
| Manual opt-in (real `/etc/hosts` + user password) | Verify `0644 root:wheel`, `mDNSResponder` reload, `dscacheutil`, rollback to `original.hosts` | Explicit user approval required |

---

## 6. Key Source Citations

- **SwitchHosts v5.0.4** (`/Users/bingooyong/01Code/github/bingooyong/SwitchHosts`):
  - `src-tauri/src/hosts_apply/write.rs:28,35-36,55-63,90-156,171-196,250-299,368-437`
  - `src-tauri/src/hosts_apply/elevation.rs:20-21,51-58,94-96,134,152-181,193-201,208-213,227-472,558-564`
  - `src-tauri/src/hosts_apply/helper_admin.rs:119-167,217-225,290,362-402`
  - `src-tauri/src/hosts_apply/helper_client.rs:23-38,54-121,180`
  - `src-tauri/src/hosts_apply/error.rs:14-64`
  - `src-tauri/src/hosts_apply/cmd_runner.rs:11-14,34-35,71-112,155-171`
  - `src-tauri/src/hosts_apply/mod.rs:9-10`
  - `src-tauri/src/hosts_text.rs:72-77`
  - `src-tauri/src/bin/swh_helper.rs:1-26`
  - `src-tauri/src/helper_proto/mod.rs:47,58-69,84-101,128-147,171-206,220-224`
  - `src-tauri/src/helper_proto/daemon.rs:51-58,97,106-127,169-178`
  - `src-tauri/src/helper_proto/xpc.rs:110-137`
  - `src-tauri/src/dns.rs:1-8,70-100,223-315`
  - `src-tauri/src/commands.rs:1182-1193,1229,1258-1260`
  - `src-tauri/helper/net.oldj.switchhosts.helper.plist:1-38`
  - `src/renderer/components/Pref/Commands.tsx:36-37`
- **MacDevPilot** (`/Users/bingooyong/01Code/github/bingooyong/oh-my-tools-oss`):
  - `apps/mac-devpilot/docs/SECURITY.md:1-9`
  - `docs/mac-devpilot/planning/SECURITY.md:7,9,32,37-41`
  - `.trellis/spec/mac-devpilot/native/tmux-authorization.md:67-71`
  - `apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ManagedRunnerTransport.swift:10,61-69,158-169,186-193,208-217,234-252,266-275`
  - `apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ConfirmationArbiter.swift:41-152`
  - `apps/mac-devpilot/scripts/build-app.sh:7,28,69-77`
  - `apps/mac-devpilot/Apps/MacDevPilot/SettingsWindowController.swift:23,64`
