# Local Read-Only Clipboard MCP Bridge

## Scope and Posture

Applies to `ClipboardMCPEngine`, `ClipboardMCPServer`, `ClipboardMCPConfigSnippets`, `ClipboardSettings.mcpEnabled`, `ClipboardSettings.mcpSourceAppBlocklist`, and the `AI Agent 接口 (MCP)` Settings section.

- **Default-OFF, Fail-Closed**: `mcpEnabled` defaults to `false` inside `devpilot.clipboard.preferences.v1` and stays `false` in `ClipboardSettings.recovery`. Never auto-enable by probing Application Support directories or legacy files.
- **Read-Only v1 Boundary**: Exposes 4 read-only text/OCR tools only (`clipboard_get_current`, `clipboard_search`, `clipboard_get_item`, `clipboard_list_recent_apps`). `clipboard_set`, image base64 payloads, and SQLite schema v6 origin columns are intentionally out of scope.
- **No Silent External Mutation**: Settings provide copy-only JSON/TOML configuration snippets (`Claude Code`, `Cursor`, `Codex`) using a self-contained `python3` stdio-to-UDS relay that verifies socket ownership (`st_uid == os.getuid()`) and `S_ISSOCK`. Never edit `~/.claude.json`, `~/.cursor/mcp.json`, or `SKILL.md` files on launch or without explicit user action.

## Transport & Peer Authentication

- Reuse the `ManagedSocket` / `ManagedSocketListener` security discipline:
  - Private per-user directory created with mode `0o700`, verified via `lstat` (`S_IFDIR`, `st_uid == getuid()`, mode `0o700`), with recorded `inode`.
  - Socket path strictly shorter than `sockaddr_un.sun_path` (`< 104` UTF-8 bytes) and NUL-free.
  - Stale socket unlinked **only** after `lstat` confirms `S_IFSOCK` and `st_uid == getuid()`.
  - Listening `AF_UNIX` socket uses `chmod(path, 0o600)`, `O_NONBLOCK`, `FD_CLOEXEC`, `SO_NOSIGPIPE`.
  - Every accepted connection is authenticated immediately via `getpeereid` (`uid == getuid()`) and `getsockopt(..., SOL_LOCAL, LOCAL_PEERPID, ...)` (`pid > 1`).
  - Maximum **8 concurrent clients**; excess connections are closed immediately.
  - Bounded NDJSON line reader capped at **1 MiB** (`1_048_576` bytes); oversized lines terminate the connection cleanly.
  - Non-blocking write loop handles `EINTR`, `EAGAIN`/`EWOULDBLOCK`, and partial writes under a bounded deadline.
  - `stop()` cancels the accept loop and active client tasks, closes sockets, verifies directory `lstat` inode/uid/mode, and unlinks the socket immediately.

## Privacy, Egress Rescan & Oracle Prevention

- **Zero `allowSensitive` Bypass**: Never expose an opt-in to serve sensitive content over MCP.
- **Full-Field Live Egress Rescan**: Every read tool re-runs `ClipboardSecretScanner.shared.firstMatch(in:)` across `entry.text`, `entry.annotation.ocrText`, `entry.annotation.note`, `entry.annotation.group`, and every element of `entry.annotation.tags` before returning data or counting rows. Never include matched content or internal `rule.rawValue` identifiers in MCP errors.
- **Pre-Count Blocklist Filtering**: `ClipboardMCPAccessPolicy.excludedBundleIDs` is the union of `defaultExcludedBundleIDs`, `userExcludedBundleIDs`, and `mcpSourceAppBlocklist` (normalized lowercase, capped at 100 entries). Blocked apps and secret-bearing rows are excluded **before** computing `total`, pagination, or `clipboard_list_recent_apps` aggregates.
- **No Existence Oracle**: `clipboard_get_item` collapses missing, blocked, and secret-bearing UUIDs identically to `"Item not found"`.
- **No Live Pasteboard Polling**: `clipboard_get_current` reads persisted/session history via `ClipboardHistoryRepository` only; it never triggers `NSPasteboard` reads outside `ClipboardController`'s permission and baseline rules.

## Required Checks

- Real Unix-socket loopback tests assert `0o700` dir / `0o600` socket permissions, `initialize` + `tools/list`, all 4 read-only tools, secret-bearing legacy row and annotation/OCR/note filtering, `mcpSourceAppBlocklist` pre-count exclusion, `"Item not found"` oracle collapse, `> 1 MiB` line rejection, concurrent client cap, and immediate socket unlink on `stop()`.
