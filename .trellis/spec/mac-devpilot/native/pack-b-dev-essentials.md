# Pack B — Zero-TCC Developer Essentials

## Scope and Posture

Applies to the five zero-TCC developer utilities shipped under `01-01-pack-b-dev-essentials`: screen color sampling & WCAG contrast (B1), unified network/proxy/hosts snapshot (B2), picker-based dynamic snippets (B3), read-only `~/.ssh/config` launcher (B4), and pure-Swift micro-tools + ToolDock deep-links (B6).

- **+0 TCC & Public APIs Only**: No `CoreWLAN` SSID/BSSID, no `CGEventTap`, no `sudoers`, no AppleScript/`osascript`, no shell string interpolation, no private frameworks, and no idle polling timers.
- **Backward Compatibility**: `AlfredCommandCoordinator.init(...)`, `ServiceMenuView.init(...)`, `MenuTab` (`services, ports, smartBreak`), and `BuiltInToolsEngine.emptyStateCatalog()` remain unchanged.

## Module Contracts

- **B1 — Screen Color Sampler & WCAG 2.1 Contrast (`ClipboardColorParser.swift`, `ClipboardPanel.swift`, `AlfredCommandCoordinator.swift`)**:
  - `ClipboardParsedColor` exposes linearized sRGB `relativeLuminance`, `contrastRatio(against:)`, `wcagRating(against:)`, `contrastOnWhite`, `contrastOnBlack`, and `recommendedTextHex`.
  - Out-of-process `NSColorSampler().show` converts Display P3 selections to `.sRGB` via `usingColorSpace(.sRGB)` and copies formatted HEX without mutating stored history entries.
- **B2 — Unified Network, Proxy & Hosts Snapshot (`NetworkProxySnapshot.swift`, `ServiceMenuView.swift`, `AlfredCommandCoordinator.swift`)**:
  - `NetworkProxyInspector.capture(...)` combines `getifaddrs` (detecting `utun`/`ipsec`/`ppp`/`tap`/`tun`), `SCDynamicStoreCopyProxies(nil)`, process proxy env vars, and read-only `/etc/hosts` (`O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC`, `fstat(S_IFREG)`, `<= 256 KiB` +1 truncation probe, 200-entry cap).
  - Proxy `user:pass@` userinfo is replaced with `***@` and scrubbed through `ClipboardSecretScanner.shared` (`[已脱敏]`).
  - `NetworkDiagnosticFinding` is reusable by `v2-wp8-doctor`.
  - `ServiceMenuView` keeps the strip collapsed by default, fetches off-main only on expand or explicit Refresh, cancels on hide/disappear, and adds zero polling or new tabs.
- **B3 — Picker-Based Dynamic Snippets (`TextSnippetEngine.swift`, `ClipboardPreferences.swift`, `ClipboardSettingsView.swift`, `AlfredCommandCoordinator.swift`)**:
  - `TextSnippetPreferences` uses `devpilot.snippets.v1` (`<= 64 KiB`, `maxSnippets = 100`), fail-closed while preserving corrupt bytes untouched.
  - `TextSnippetEngine.expand` performs single-pass non-recursive substitution for `{date}`, `{time}`, `{datetime}`, `{iso8601}`, `{ts}`, `{uuid}`, and `{clipboard}` (`{clipboard}` containing `{uuid}` stays literal), enforcing non-empty, `<= 64 KiB` UTF-8, NUL-free, and `ClipboardSecretScanner.shared` screening on both validation and expansion. Zero `CGEventTap`.
- **B4 — Read-Only SSH Config Launcher (`SSHConfigParser.swift`, `AlfredCommandCoordinator.swift`)**:
  - Reads `~/.ssh/config` via `O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC`, `fstat(S_IFREG && st_uid == getuid())`, `<= 256 KiB` total budget, `Include` recursion `depth <= 4`, and canonical `realpath` strictly confined inside `canonicalSSHDir + "/"`. Glob entries verify `lstat` non-symlink.
  - Never opens, stores, or exposes `IdentityFile`. Scrubs `HostName`/`User`/`ProxyJump` via `ClipboardSecretScanner.shared`. Strict alias allowlist `^[A-Za-z0-9._-]+$` (`1...128` chars, no leading `-`). OpenSSH first-match deduplication.
  - `/ssh` copies validated `ssh <alias>` or opens Terminal via validated `URLComponents` `ssh://` URL (zero shell or AppleScript interpolation).
- **B6 — Micro-Tools & ToolDock Deep-Links (`DevMicroToolsEngine.swift`, `BundledToolboxCatalog.swift`, `BuiltInToolsEngine.swift`, `BundledToolbox.swift`)**:
  - `DevMicroToolsEngine` provides pure-Swift, zero-regex, bounded `cron` (next 3 runs within 366 days), bidirectional `chmod`, offline `unit` (bytes, time, CSS 16px, temp, length; zero static FX currency rates), and `tz` converters.
  - `regex` and `diff` inputs emit `/tool` hint candidates instead of running native backtracking regex.
  - `BundledToolboxCatalog` indexes 31 verified `apps/web/src/tools/` slugs guarded by strict `isValidSlug` (`^[a-z0-9-]+$`, 1–64 chars, no leading/trailing `-`, no `..` or `/`). `BundledToolbox.open(toolSlug:)` validates slugs before starting or navigating.
