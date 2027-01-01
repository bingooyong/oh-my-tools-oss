# Native Hosts Manager

## Scope and Governance (`ADR-HOSTS-01`)

Clean-Room native Swift 6 `/etc/hosts` manager for `MacDevPilot` (task `01-01-switch-hosts`, Wave 1 MVP). Implements draft-then-apply profile management with pre-apply Unified Diff confirmation and one-click rollback to the original baseline.

- Governed by the narrow `ADR-HOSTS-01` exception in `docs/mac-devpilot/planning/SECURITY.md` under `## 执行与权限`: interactive OS admin prompt only, triggered solely after explicit-button Unified Diff confirmation in `ConfirmationArbiterStore` inside the Settings `.hosts` pane.
- Strictly forbids `sudoers`, stored/cached passwords, arbitrary `/bin/sh -c` `cmd_runner`, persistent LaunchDaemons in Wave 1, and direct elevation from `MenuBarExtra`.

## Data Schema and Unified Caps

- **Day-1 tree schema**: supports `local`, `folder`, `group`, and `remote` node types to avoid future schema migration. Wave 1 UI activates `local`, single-level `folder`, and the virtual read-only `system` node; `group` and `remote` remain dormant in storage.
- **Unified byte caps**:
  - Per entry (and per remote fetch in Wave 2): **`1 MiB`** (`1_048_576` bytes).
  - Aggregated output and system `/etc/hosts` read/write/backup snapshots: **`5 MiB`** (`5_242_880` bytes).
  - Real-time syntax highlighting: **`128 KiB`** (`131_072` bytes); degrade to viewport/plain rendering above the cap.
  - Import/export JSON backup (Wave 2): **`16 MiB`** (`16_777_216` bytes).
- **Aggregation**: wraps managed entries inside `# --- MACDEVPILOT_HOSTS_START ---` and `# --- MACDEVPILOT_HOSTS_END ---`, supporting `.append` (preserving trailing newline anchor) and `.overwrite` modes, UTF-8 BOM stripping, idempotent re-application, IPv4/IPv6-bucketed duplicate-hostname diagnostics, and `⌘/` comment toggling.

## Strict Decoding and Pre-Conversion Backup

- `HostsBaselineReader` is separate from Pack B's read-only fast-path `NetworkProxySnapshot` (`256 KiB` / 200-entry cap), which stays unchanged.
- **Accepted encodings**: strict UTF-8, UTF-8 with BOM, UTF-16LE, and UTF-16BE (tracking detected encoding/BOM metadata for drift detection).
- **Rejected inputs (fail-closed)**:
  - NUL bytes in UTF-8 payloads.
  - UTF-32 (LE/BE).
  - Invalid UTF-8 byte sequences.
  - Symlinks (`O_NOFOLLOW`), non-regular files, and immutable flags (`UF_IMMUTABLE` / `SF_IMMUTABLE`). Never run `chflags`.
  - Files exceeding `5 MiB`.
- **Pre-conversion `.bin` backup**: before normalizing/converting any non-UTF-8 (e.g., UTF-16) or BOM-prefixed baseline, persist the exact original raw bytes as a `.bin` file under `backups/`.

## Private Storage and Immutable Baseline

- **Zero SQLite**: all state lives in flat files inside a user-private **`0700`** directory with **`0600`** files, enforced with `O_NOFOLLOW`, `st_nlink == 1`, and atomic compare-and-swap (CAS) replacement.
- **Fail-closed recovery**: corrupt or unsupported stored data is preserved untouched until explicit user reset.
- **Dedicated `backups/` (`0700`)**:
  - `original.hosts`: immutable **`0400`** baseline captured once before the first write (`O_CREAT | O_EXCL | O_NOFOLLOW`, `fsync` file and directory, paired with metadata such as `sha256`, `byteLength`, `capturedAt`, `wasAbsent`). Never overwritten or auto-pruned.
  - Pre-conversion `.bin` raw backups and rolling pre-apply snapshots.
- **Rollback**: re-runs the full validation, Unified Diff confirmation, `beforeHash` drift check, and `HostsPrivilegedWriter` pipeline using `original.hosts` as input.

## `HostsPrivilegedWriter` Contract

Serialized off-`MainActor` actor implementing the `ADR-HOSTS-01` elevation path:

1. **Pre-flight and confirmation**: re-read `/etc/hosts` and compute `beforeHash`. If `beforeHash == stagedHash`, short-circuit with zero prompt and zero executor calls. Otherwise present `HostsUnifiedDiff` via `ConfirmationArbiterStore` (explicit button required, Return key blocked, `0.4s` cooldown).
2. **Staging**: write payload to a **`0600`** file inside a user-private `0700` staging directory using `O_CREAT | O_EXCL | O_NOFOLLOW` + `fsync`, compute `stagedHash`. Register an unconditional **`defer` cleanup** for the staging file (waiting for child exit on cancellation before removal).
3. **Strict `argv` validation**: before spawning, reject `'`, `\n`, `\r`, `\0`, `..`, malformed SHA-256 hex strings, or DNS flush flags outside `0`/`1`.
4. **Constant `osascript` invocation**: pass a compile-time constant AppleScript via **stdin** to `/usr/bin/osascript - <5 args>` using `on run argv` and `quoted form of (item i of argv as text)` with zero dynamic interpolation into the AppleScript or root shell template. Root script runs with `set -eu`, `umask 077`, and fixed `PATH=/usr/bin:/bin:/usr/sbin:/sbin`.
5. **Root transaction sequence** (fixed `PATH`, checked in order):
   - Reject symlink `/etc/hosts` target (`[ ! -L "$target" ]`, exit `41`), non-regular target (`[ -f "$target" ]`, exit `42`), and immutable flags (`uchg`/`schg` via `/bin/ls -ldO`, exit `43`).
   - Verify current `/etc/hosts` `SHA-256 == beforeHash` using **`/usr/bin/openssl dgst -sha256 -r`** (exit `44` on external drift).
   - Verify `staged` source is non-symlink and regular (`[ ! -L "$staged" ] && [ -f "$staged" ]`, exit `46`).
   - Create same-filesystem temp file via `mktemp "$target_dir/.macdevpilot-hosts.XXXXXX"` (`root:wheel 0600`, exit `47`), copy payload via bounded **`/bin/dd bs=65536 count=81`** (exit `47`), and verify byte length is `<= 5_242_880` (`5 MiB`, exit `45`).
   - Verify staged temp `SHA-256 == stagedHash` using **`/usr/bin/openssl dgst -sha256 -r`** (exit `46`; neutralizes staging-swap tampering during the OS password prompt without depending on Perl/`shasum`).
   - Apply `chown 0:0` and `chmod 0644` before atomic same-filesystem `mv -f` (`rename(2)`), clearing the `EXIT` cleanup trap only after swap succeeds.
   - If DNS flush requested: run allowlisted `/usr/bin/killall -HUP mDNSResponder` as a **soft warning** (`WARN_DNS_HUP_FAILED` never rolls back `/etc/hosts`).
6. **Output parsing, unprivileged flush, and post-verify**:
   - Trim `\r`, `\n`, and surrounding whitespace when parsing `osascript` stdout lines (`WARN_DNS_HUP_FAILED` → soft warning).
   - Map `(-128)` / `"User canceled"` to `userCancelled`; map exit codes `41` (`targetIsSymlink`), `42` (`targetNotRegularFile`), `43` (`targetIsImmutable`), `44` (`externalDriftDetected`), `45` (`payloadTooLarge`), `46` (`stagedHashMismatch`), `47` / other non-zero to redacted `elevationFailed` without logging hosts contents.
   - On exit `0` with DNS flush enabled, execute unprivileged `/usr/bin/dscacheutil -flushcache` directly (no shell, soft warning on non-zero).
   - Re-read `/etc/hosts` (`O_NOFOLLOW`) and verify `postHash == stagedHash`.

### Residual Risks (Documented)

- **Same-UID staging DoS**: payload integrity is protected by root's post-copy `stagedHash` check, but a compromised same-UID process modifying the `0700` staging directory before root opens it (e.g., swapping a FIFO) can still cause a DoS/block during the root `dd` read.
- **`beforeHash` → `mv -f` window**: a narrow race remains between hash verification and `rename(2)`; because `/etc` is `root:wheel 0755`, only another root process can race there.
- **Wave 1 `/etc` directory `fsync`**: POSIX shell `mv -f` does not call `fsync(2)` on the `/etc` directory fd after rename. Durable directory `fsync` and fd-level `fchmod`/`fchown` are deferred to the Wave 2 Developer ID `SMAppService.daemon` helper.

## UI Placement

- **`SettingsWindowController`**: add optional `hostsSettingsBuilder: (() -> AnyView)? = nil` and `.hosts` pane using `paneOwnsChrome`. Dual-pane workspace (tree + editor, collapsible inspector, draft/applied status bar, `<= 128 KiB` syntax highlighting, invalid/duplicate diagnostics, `ConfirmationArbiterStore` Unified Diff confirmation, one-click Rollback to `original.hosts`).
- **`ServiceMenuView`**: render optional `hostsQuickSummary` / `onOpenHosts` (default `nil`) inside the existing `networkSnapshotStrip` disclosure. **Zero 4th `MenuTab`**, **zero 2nd menu bar icon**, **zero `show_title_on_tray`**, and **zero `osascript` calls from `MenuBarExtra`**.
- **`AlfredCommandCoordinator`**: extend the existing read-only `/hosts` route in place (optional `hostsSummaryProvider` / `onOpenHostsManager`, preserving existing `init` signature; no duplicate `PanelMode`).

## Explicit Reject List and Wave 2 Scope

- **Rejected**: `AEWP` (`AuthorizationExecuteWithPrivileges`), predictable temp dir + `/bin/cp` + separate `/bin/chmod`, `SMJobBless`, `sudoers`, stored passwords, `cmd_after_hosts_apply` (`/bin/sh -c` `cmd_runner`), plaintext TCP HTTP API (`:50761` / `0.0.0.0`), `file://` remote sources, `show_title_on_tray`, 60s idle polling, DoH bulk resolver, SQLite, telemetry, WebView editor, external `data_dir.json`.
- **Deferred to Wave 2**: `group` UI & trash, drag reordering, multi-version History timeline UI, cross-profile search/replace, JSON import/export preview, HTTPS-only `remote` sync (with opt-in private network/CA controls), Developer ID-only `SMAppService.daemon` XPC helper (fail-closed mutual peer pinning, `beforeHash`, `O_EXCL | O_NOFOLLOW`, fd `fchmod`/`fchown`, `/etc` dir `fsync`), and optional default-off read-only UDS MCP.

## Non-Root Negative Security Test Matrix

All automated tests run strictly unprivileged in isolated private temp directories (never touching real `/etc/hosts`):

| Test Case | Security Property Verified |
| --- | --- |
| Staging permissions & `defer` cleanup | `0700` dir, `0600` file, `O_EXCL \| O_NOFOLLOW`, `st_nlink == 1`; removed on success, error, and cancel |
| Strict decoding rejects | Reject NUL in UTF-8, UTF-32 (LE/BE), invalid UTF-8, `> 5 MiB`; accept UTF-8/BOM/UTF-16LE/BE with `.bin` backup |
| Target symlink / special / immutable | Reject symlinks (`41`), non-regular/FIFO (`42`), and `uchg`/`schg` (`UF_IMMUTABLE`/`SF_IMMUTABLE`, `43`) |
| `argv` validator rejects | Reject `'`, `\n`, `\r`, `\0`, `..`, malformed SHA-256, non-`0`/`1` flush flag |
| Constant script snapshot | Assert zero dynamic interpolation and fixed `PATH` in stdin AppleScript / root script |
| No-op short-circuit | `beforeHash == stagedHash` triggers zero confirmation and zero executor calls |
| Bounded copy oversize guard | `/bin/dd bs=65536 count=81` + `wc -c` rejects payloads `> 5 MiB` (exit `45`) without overwriting target |
| `stagedHash` tamper during prompt | Fails with exit `46` (`stagedHashMismatch`); temp cleaned and target untouched |
| `beforeHash` external drift | Fails with exit `44` (`externalDriftDetected`); target untouched |
| `\r`-trimmed output & cancel mapping | `\r\n`-delimited `WARN_DNS_HUP_FAILED` parses as soft warning; `(-128)` / `"User canceled"` maps to `userCancelled` |
| Immutable `original.hosts` & rollback | `0400` baseline unchanged across repeated applies; rollback restores exact bytes with `beforeHash` check |
| `ConfirmationArbiterStore` gating | Blocks Return key, enforces single-slot exclusivity and `0.4s` cooldown |
| Manual opt-in (real `/etc/hosts`) | Explicit user approval only: verify `0644 root:wheel`, DNS flush soft-warn, and rollback to `original.hosts` |
