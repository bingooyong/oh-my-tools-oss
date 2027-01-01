# Child E: Hardened Default-OFF Read-Only Local MCP Bridge

Parent task: [01-01-pastememo-parity](../01-01-pastememo-parity/prd.md).
Spec: [mcp-bridge.md](../../../spec/mac-devpilot/native/mcp-bridge.md).

## Scope
- New `ClipboardMCPEngine.swift` & `ClipboardMCPServer.swift` in `DevPilotCore`:
  - `0o700` dir + `lstat` inode/uid/mode + `0o600` socket + `O_NONBLOCK`/`FD_CLOEXEC`/`SO_NOSIGPIPE` + `getpeereid` (`uid == getuid()`) + `LOCAL_PEERPID > 1` + 1 MiB NDJSON cap + max 8 concurrent clients + immediate unlink on stop.
  - 4 strictly read-only text/OCR tools: `clipboard_get_current`, `clipboard_search`, `clipboard_get_item`, `clipboard_list_recent_apps`.
  - Zero `allowSensitive` bypass; full-field `ClipboardSecretScanner` egress rescan; `mcpSourceAppBlocklist` pre-count filtering; `"Item not found"` oracle collapse.
  - Copy-only `ClipboardMCPConfigSnippets` (`Claude Code`, `Cursor`, `Codex`) with zero silent external file writes.
- `ClipboardPreferences.swift`: default-OFF `mcpEnabled = false` and `mcpSourceAppBlocklist: Set<String> = []`.
- `ClipboardController.swift`: `reconcileMCPServer()`, `updateMCPEnabled`, `updateMCPSourceAppBlocklist`.
- `ClipboardSettingsView.swift`: `"AI Agent 接口 (MCP)"` card reusing `DevPilotApplicationPickerSheet`.
- Loopback Unix-socket tests in `ClipboardMCPBridgeTests.swift`.
