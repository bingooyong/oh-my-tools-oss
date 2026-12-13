# Alfred-Style Quick Command Workbench, File Search, Micro-Tools, Workflows & Gateway

## 1. Scope / Trigger

Applies to `QuickCommandPanel.swift`, `AlfredCommandCoordinator.swift`, `AlfredSettingsViews.swift`, `GlobalHotKeyRegistry.swift`, and `DevPilotCore` modules (`FileIdentity`, `FileSearch`, `FileSearchCatalog`, `FileAction`, `CommandCandidateItem`, `BuiltInToolsEngine`, `TranslationService`, `WorkflowManifest`, `WorkflowRuntime`, `GatewayContracts`, `GatewaySSE`, `GatewayTransport`, `KeychainGatewayCredentialStore`, `OpenAICompatibleGateway`, `CommandPreferencesStore`).

## 2. Signatures & Entry Points

- **Global Workbench Hotkey (`⌥Space` default)**: `QuickCommandHotKeyPreferencesStore` (`devpilot.quickCommand.hotkey.v1`, `schemaVersion: 1`, fail-closed) + `GlobalHotKeyRegistry.makeQuickCommandAdapter()` (Carbon `RegisterEventHotKey`, 0 TCC permissions, arbitrated against `.clipboard` and `.smartBreak`). Pressing `⌥Space` toggles `QuickCommandPanelController` open/closed and yields focus back to the previous app on dismiss.
- **Unified Routing (`QuickCommandRouter`)**: Preserves exact W0 prefixes (`/find `, `/wf `, `/tool `, `@bot `, `/svc `, `/port `), `hasMarkedText()` IME guard, `⌃Tab`/`⌘K` pure clipboard search lock, and `Backspace`-on-empty exit. In `.clipboardSearch` (`!clipboardSearchLocked`), empty state renders `BuiltInToolsEngine.emptyStateCatalog()`, and inline aliases (`b64 `, `b64d `, `url `, `urld `, `pwd`, `json `, `ts`, `uuid`, `hash `, `jwt `, `= `, `calc `, `tr `, `yd `) render live `CommandCandidateItem` rows.
- **Settings DI Contract**: `SettingsWindowController` and `SettingsView` accept optional `fileSearchSettingsBuilder`, `workflowSettingsBuilder`, `gatewaySettingsBuilder: (() -> AnyView)? = nil`. When `nil` (all isolated harnesses), window width stays exactly `800pt` with segmented tabs; when injected in production, `visiblePanes.count > 6` switches to a `126pt` left sidebar rail inside a `920×680` window.
- **Verification CLI**: `python3 apps/mac-devpilot/scripts/verify-alfred-assistant.py [--output-dir PATH]` (requires `libDevPilotCore.a` from `swift test`).

## 3. Security & Privacy Contracts

1. **File Search (`FileIdentity.swift`, `FileSearch.swift`, `FileAction.swift`, `FileSearchPreferencesStore`)**:
   - Lexical prefix-only alias rewrite ONLY for macOS root-level symlinks `/var` → `/private/var` and `/tmp` → `/private/tmp`. Never call `realpath()` on user-controlled paths.
   - Root walk opens every segment via `openat + O_NOFOLLOW` and `fstat`; rejects system root, whole home directory, remote volumes, cross-volume entries, symlinks, hard-linked regular files (`nlink != 1`), executables, packages, and hard-excluded sensitive paths (`~/.ssh`, `~/.aws`, `~/Library/Keychains`, `.env*`, `*.pem`, `*.key`, `*.p12`, `id_rsa*`, `.npmrc`, `.netrc`).
   - `FileSearchPreferencesStore` (`devpilot.fileSearch.roots.v1`) stores ONLY `{id, normalizedPath, identitySnapshot}` — NEVER file index entries. Re-verifies `device`, `inode`, and `owner` on launch and fails closed to `permissionDenied` on mismatch or corruption.
   - All file search outputs carry `ActionOrigin.fileSearch` (`localOnly = true`) and are unconditionally rejected by `EgressGate` and `OpenAICompatibleGateway`.
2. **Micro-Tools & Transient Secret Pasteboard (`BuiltInToolsEngine.swift`, `ClipboardPasteboard.swift`)**:
   - `pwd` uses `SecRandomCopyBytes` CSPRNG only; `jwt` decodes Base64URL Header/Payload locally in memory only. Both set `isSecretTransient = true`.
   - `SystemClipboardPasteboard.writeTransient(_:concealed:board:)` attaches `org.nspasteboard.TransientType`, `org.nspasteboard.ConcealedType` (when `concealed == true`), and `restoreMarkerType` with `.currentHostOnly` so secrets never enter Clipboard History or disk.
   - `calc` / `=` uses a pure bounded recursive-descent parser (max 512 B input, 128 tokens, depth 32, exponent 1024, finite checks rejecting NaN/Inf/div0; zero `NSExpression`, JS, or shell).
3. **3-Tier Translation & OpenAI-Compatible Gateway (`TranslationService.swift`, `OpenAICompatibleGateway.swift`, `EphemeralHTTPSGatewayTransport`)**:
   - **L0**: Native macOS `DCSCopyTextDefinition` (offline 0ms, 0 network, 0 TCC, bounded 600 chars).
   - **L1**: `OpenAICompatibleGateway` + `EgressGate` (16 KiB request cap, SHA-256 binding, ANSI/BiDi sanitizer preserving `\n` and `\t`, Keychain-only API key via `KeychainGatewayCredentialStore` keyed by `profileID + endpointDigest`).
   - **Fail-Closed Peer Verification (`ALF-001`)**: `EphemeralHTTPSGatewayTransport` disables proxies/cookies/caches/redirects and MUST verify `URLSessionTaskTransactionMetrics` (`hasMetrics == true`, `usedProxy == false`, non-empty `remoteAddress` inside `expectedEvidence.resolvedAddresses`, and `GatewayConnectionPolicy.validate(...)`). Missing metrics or nil `remoteAddress` throws `.endpointNotBound`.
   - **Private Gateway Authorization (`ALF-002`)**: `StoredGatewaySettings` persists both `authorizedHosts` and `authorizedAddresses`, passes both into `GatewayProfile`, invalidates stale addresses when leaving `.privateGateway`, and bumps `endpointRevision` on change.
   - **L2 Youdao Zhiyun v3**: Opt-in only; HTTPS `https://openapi.youdao.com/api`, SHA-256 v3 signature with official truncated input, Keychain-only `AppKey`/`AppSecret`, POST form body only (zero credentials in URL query), `ClipboardSecretScanner` blocks sensitive input, ephemeral no-redirect transport.
4. **Deterministic Workflows (`WorkflowManifest.swift`, `WorkflowRuntime.swift`)**:
   - Strict schema validation, acyclic DAG, max 32 nodes / 64 edges / 256 KiB manifest, explicit digest+permission approval via `WorkflowRuntime.approve(...)` before execution, metadata-only ring history (`<= 20` runs, cleared on quit), synchronous `shutdown()` on App termination.
5. **Quick Command HUD Layout Invariant**:
   - `QuickCommandPanel` uses `.fullSizeContentView` with an embedded `NSScrollView` for the top `NSTextView`; `scroll.automaticallyAdjustsContentInsets = false` and `scroll.contentInsets = NSEdgeInsetsZero` are mandatory so macOS does not push single-line typed text down 28pt under the transparent titlebar.

## 4. Tests Required

- `DevPilotCore`: `FileSearchTests`, `WorkflowGatewayTests`, `WorkflowContractsTests`, `BuiltInToolsAndTranslationTests`, `ClipboardSecretScannerTests` (`EXP-03` recall `1.0000`, FP `0.0000`, `< 100ms`, `CR-L2-006/007`).
- Native harnesses: `verify-alfred-assistant.py` (12 assertions + visual PNG checks), plus regression checks `verify-settings-window.py` (800pt width invariant), `verify-smart-break.py`, `verify-pet-companion.py`, `verify-ports-ui.py`.
