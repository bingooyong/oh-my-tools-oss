# Alfred-Style Quick Command Workbench, File Search, Micro-Tools, Workflows & Gateway

## 1. Scope / Trigger

Applies to `QuickCommandPanel.swift`, `FileSearchMonitor.swift`, `AlfredCommandCoordinator.swift`, `AlfredSettingsViews.swift`, `GlobalHotKeyRegistry.swift`, and `DevPilotCore` modules (`FileIdentity`, `FileSearch`, `FileSearchCatalog`, `FileAction`, `CommandCandidateItem`, `BuiltInToolsEngine`, `TranslationService`, `WorkflowManifest`, `WorkflowRuntime`, `GatewayContracts`, `GatewaySSE`, `GatewayTransport`, `KeychainGatewayCredentialStore`, `OpenAICompatibleGateway`, `CommandPreferencesStore`).

## 2. Signatures & Entry Points

- **Global workbench shortcut**. `⇧⌘Space` toggles `QuickCommandPanelController`. The shared `GlobalHotKeyRegistry` arbitrates workbench, clipboard, file search and Smart Break. Startup gives existing custom shortcuts priority over new defaults. Resume the active owner's registration first after recording, even when the owner differs from startup priority.
- `QuickCommandHotKeyPreferencesStore` migrates the legacy workbench `⌥Space` value once in `devpilot.quickCommand.hotkey.v1` (schema 1), preserving `enabled`. Workbench saves set `legacyDefaultMigrationCompleted` to `true`, allowing a later deliberate `⌥Space`. A malformed marker requires recovery. File search uses an independent key and omits the marker.
- Only the active panel can pass its original focus target to the next panel. Escape or another workbench toggle returns focus to the original window or app. Passive loss of focus respects the user's new target. Suppress the HUD digit hint owned by the active clipboard shortcut.
- **File shortcut**. `QuickCommandHotKeyPreferencesStore.fileSearch(preferences:)` uses `devpilot.fileSearch.hotkey.v1` and the schema 1 workbench envelope. Its default is Option + grave (ANSI 50, no Shift). `makeFileSearchAdapter()` registers a separate Carbon owner only when search and the shortcut are enabled. `toggleFileSearch()` focuses the same panel in file mode, exits a clipboard lock, and dismisses an existing file panel. Preserve marked text, picker and confirmation guards.
- **Unified Routing (`QuickCommandRouter`)**: Preserves exact W0 prefixes (`/find `, `/wf `, `/tool `, `@bot `, `/svc `, `/port `), `hasMarkedText()` IME guard, `⌃Tab`/`⌘K` pure clipboard search lock, and `Backspace`-on-empty exit. In `.clipboardSearch` (`!clipboardSearchLocked`), empty state renders `BuiltInToolsEngine.emptyStateCatalog()`, and inline aliases (`b64 `, `b64d `, `url `, `urld `, `pwd`, `json `, `ts`, `uuid`, `hash `, `jwt `, `= `, `calc `, `tr `, `yd `) render live `CommandCandidateItem` rows.
- **Settings DI contract**. `SettingsWindowController` and `SettingsView` accept optional `fileSearchSettingsBuilder`, `workflowSettingsBuilder` and `gatewaySettingsBuilder: (() -> AnyView)? = nil`. The available panes depend on their injected builders. Settings normally opens at 1280 × 800 pt. Entering or reopening Workflows requests 1472 × 860 pt on the same window and bounds growth to its display's visible frame. Preserve larger manual dimensions and let the user resize freely while the pane remains open. Defer a pending expansion until AppKit completes a fullscreen exit. The retained window uses a 200 pt navigation rail with its divider. Workflows and view widths below 1160 pt use a 70 pt rail.
- **Workspace sizing**. Settings and the independent editor are resizable AppKit windows with native zoom and explicit fullscreen. The independent window requests up to 1600 × 940 pt of content within the current display and uses the same draft store as the embedded workspace. Let the graph viewport fill the remaining area. At compact widths provide access to the library and inspector without forcing three columns. Bound the scrollable diagnostics area to leave room for the graph when diagnostics expand.
- **Settings sidebar interaction**. Every row uses a SwiftUI button with a full-width label. Apply the rectangular content shape inside the label after padding and frame so the icon, text, insets and trailing blank space all select the pane. Verify with a coordinate click outside the text on an unselected row and assert the corresponding content appears.
- **Verification CLI**: `python3 apps/mac-devpilot/scripts/verify-alfred-assistant.py [--output-dir PATH]` (requires `libDevPilotCore.a` from `swift test`).

## 3. Security & Privacy Contracts

1. **File Search (`FileIdentity.swift`, `FileSearch.swift`, `FileAction.swift`, `FileSearchPreferencesStore`)**:
   - `/find ` and `/wf ` have separate opt-in flags. With search off, skip root restoration, authorization and indexing. Closing the workbench cancels pending queries, file actions, streams and panel-owned workflows. Preserve a directory picker owned by the panel while it is modal.
   - A selected directory binds navigation to its root ID. Show direct files and folders from that root only. Preserve the root UUID across restart, invalidate stale generations, and revalidate the target via `FileSearchIndex.execute` immediately before invoking the App handler.
   - Lexical prefix-only alias rewrite ONLY for macOS root-level symlinks `/var` → `/private/var` and `/tmp` → `/private/tmp`. Never call `realpath()` on user-controlled paths.
   - Root walk opens every segment via `openat + O_NOFOLLOW` and `fstat`; rejects system root, whole home directory, remote volumes, cross-volume entries, symlinks, hard-linked regular files (`nlink != 1`), executables, packages, and hard-excluded sensitive paths (`~/.ssh`, `~/.aws`, `~/Library/Keychains`, `.env*`, `*.pem`, `*.key`, `*.p12`, `id_rsa*`, `.npmrc`, `.netrc`).
   - `FileSearchPreferencesStore` (`devpilot.fileSearch.roots.v1`) stores ONLY `{id, normalizedPath, identitySnapshot}` — NEVER file index entries. Re-verifies `device`, `inode`, and `owner` on launch and fails closed to `permissionDenied` on mismatch or corruption.
   - All file search outputs carry `ActionOrigin.fileSearch` (`localOnly = true`) and are unconditionally rejected by `EgressGate` and `OpenAICompatibleGateway`.
   - Start `FileSearchMonitor` before the first scan of each selected root. Drain its bounded batches serially on a per-root task. `FileSearchIndex.refresh(changedPaths:)` accepts relative paths, retains the previous queryable catalog during updates and invalidates old results and action tickets on replacement. Reissue the active query only when the generation advances. Restore selection by root ID and relative path. Revoke, disable and shutdown cancel the relevant tasks and close their indexes.
   - Full Disk Access is a user-operated System Settings handoff only. `AlfredCommandCoordinator.openFullDiskAccessSettings()` may open the `Privacy_AllFiles` pane, but it must not claim authorization, add a whole-disk or home root, persist an index, or relax the hard exclusions. The user must still add each search root through the application allowlist.
2. **Micro-Tools & Transient Secret Pasteboard (`BuiltInToolsEngine.swift`, `ClipboardPasteboard.swift`)**:
   - `pwd` uses `SecRandomCopyBytes` CSPRNG only; `jwt` decodes Base64URL Header/Payload locally in memory only. Both set `isSecretTransient = true`.
   - `SystemClipboardPasteboard.writeTransient(_:concealed:board:)` attaches `org.nspasteboard.TransientType`, `org.nspasteboard.ConcealedType` (when `concealed == true`), and `restoreMarkerType` with `.currentHostOnly` so secrets never enter Clipboard History or disk.
   - `calc` / `=` uses a pure bounded recursive-descent parser (max 512 B input, 128 tokens, depth 32, exponent 1024, finite checks rejecting NaN/Inf/div0; zero `NSExpression`, JS, or shell).
3. **3-Tier Translation & OpenAI-Compatible Gateway (`TranslationService.swift`, `OpenAICompatibleGateway.swift`, `GatewayTLSSender`)**:
   - **L0**: Native macOS `DCSCopyTextDefinition` (offline, bounded 600 chars).
   - **L1**: `OpenAICompatibleGateway` + `EgressGate` (16 KiB request cap, SHA-256 binding, ANSI/BiDi sanitizer preserving `\n` and `\t`, session key bound to profile and endpoint).
   - **Peer verification (ALF-001)**. Use the approved numeric endpoint, original TLS server name and system trust. Require a direct Network.framework establishment report and matching peer address and port before sending HTTP bytes. Reject missing evidence, proxies and redirects. Limit each SSE frame to 64 KiB and each response to 16 MiB. Consume the HTTP message boundary after `[DONE]`.
   - **Credential lifetime**. The ad-hoc app uses `SessionGatewayCredentials`. Clear saved and draft keys on session reset, including an empty store. Clear model results and detach the old API key on endpoint changes. Persistent Keychain access requires EXP-01 verification.
   - **Request lifetime**. Only the active request ID can publish a delta, result or terminal state. Append the prompt to a copy of the conversation, trimming to 20 turns before encoding. Commit that copy with the reply on success. Drawer copy uses the visible output.
   - **Private Gateway Authorization (`ALF-002`)**: `StoredGatewaySettings` persists both `authorizedHosts` and `authorizedAddresses`, passes both into `GatewayProfile`, invalidates stale addresses when leaving `.privateGateway`, and bumps `endpointRevision` on change.
   - **L2 Youdao Zhiyun v3**: Opt-in only; HTTPS `https://openapi.youdao.com/api`, SHA-256 v3 signature with official truncated input, in-memory `AppKey`/`AppSecret`, POST form body only (zero credentials in URL query), `ClipboardSecretScanner` blocks sensitive input, ephemeral no-redirect transport.
4. **Deterministic Workflows (`WorkflowManifest.swift`, `WorkflowRuntime.swift`)**:
   - Strict schema validation, acyclic DAG, max 32 nodes / 64 edges / 256 KiB manifest, explicit digest+permission approval via `WorkflowRuntime.approve(...)` before execution, metadata-only ring history (`<= 20` runs, cleared on quit), cancel pending work on shutdown. Require explicit node approval for each enabled preset. Empty input prompts for text and never samples the clipboard.
   - Settings → Workflows imports Alfred ZIP archives as editable drafts through `AlfredWorkflowArchive` and stores saved graphs in the versioned `WorkflowDocumentStore`. Read only the bounded root `info.plist`; retain archive and graph metadata without extracting or invoking bundled payloads. Script Filters have a keyword node and a replaceable implementation node. Keep unsupported branches visible and prevent them from running. Clipboard actions become explicit copy controls. Notifications remain visible and inert.
   - Run the longest complete keyword across built-ins and enabled custom flows. A blocked longer match cannot fall through. Consume one separator without trimming the argument. A required space separator must be a literal space. Edits to executable behavior and upstream revisions revoke a session grant. Layout and display edits preserve it. Native password and UUID generators use ephemeral candidates. Password output uses concealed transient pasteboard data and bypasses run history, notifications and gateway.
5. **Quick Command HUD Layout Invariant**:
   - `QuickCommandPanel` uses `.fullSizeContentView` with an embedded `NSScrollView` for the top `NSTextView`; `scroll.automaticallyAdjustsContentInsets = false` and `scroll.contentInsets = NSEdgeInsetsZero` are mandatory so macOS does not push single-line typed text down 28pt under the transparent titlebar.

## 4. Tests Required

- `DevPilotCore`: `FileSearchTests`, `WorkflowGatewayTests`, `WorkflowContractsTests`, `BuiltInToolsAndTranslationTests`, `ClipboardSecretScannerTests` (`EXP-03` recall `1.0000`, FP `0.0000`, `< 100ms`, `CR-L2-006/007`).
- `verify-alfred-assistant.py` covers synthetic roots, session lifecycle, tool output, workflow authorization and the screen-constrained Settings window. Exercise entering Workflows in a smaller retained window, manual resize, reopening, the native fullscreen round trip and measured canvas growth. With imported fixtures, exercise the independent editor and verify the same unsaved draft remains after switching back. Related regression checks are `verify-settings-window.py`, `verify-smart-break.py`, `verify-pet-companion.py` and `verify-ports-ui.py`.
- Alfred imports: run `AlfredWorkflowArchiveTests` and `WorkflowDocumentTests` with `DEVPILOT_ALFRED_FIXTURE_DIR` set to the directory containing the pinned packages. Pass the original Base64, UUID, and Password Generator archives in that order to `verify-alfred-assistant.py --alfred-packages` for Settings import and workbench regression checks.

## 5. Live file search validation and recovery

| Condition | Required behavior |
| --- | --- |
| Recording, Escape, settings focus loss | Suspend both registrations during recording. Capture the target before stopping the recorder. Restore eligible registrations on exit. |
| Conflict with a registered combination | Roll back the affected preference and displayed value, restore the previous registration, and show the error. Support rebinding a disabled shortcut before enabling it. |
| File created, renamed or removed | Reconcile descriptor-verified leaves in the background. Ignore a batch of excluded names without advancing the generation. |
| Lost events, ambiguous names, directory change, backlog over 128 paths | Request a bounded rescan with an empty set. Revalidate the root and ancestors. Skip a vanished child cursor. Expire the root if its identity changes. |
| Monitor startup fails | Keep manual rebuild available and display the monitoring failure. |
| System Settings opens Privacy & Security | Explain the additional Full Disk Access click. Verify the destination separately from any grant. |

## 6. Regression cases

- Good. Leave a unique query open, then add, rename and delete a nested file. Verify each visible transition without typing again in `NativeAlfredHarness` and the installed app.
- Base. After restarting, rebuild from verified saved roots. With file search disabled, release the file shortcut and retain ordinary workbench search.
- Bad. A disabled shortcut conflicts on re-enable, or only an excluded file changes. Verify recovery and action ticket lifetime in the native harness and `FileSearchTests`.

## 7. Recorder and focus tests

Reading the recorder target after `stop()` routes a file shortcut to the workbench because teardown resets the target. Capture it first and exercise both directions of conflict. Isolate synthetic asynchronous HUD checks from unrelated desktop focus changes. Restore the window delegate for the explicit focus-loss and picker checks. Verify actual shortcut recording and default restoration in the installed app with its normal delegate.

### Clipboard handoff

- Pass exactly the selected text or OCR to an in-memory draft. Keep multi-line input, whitespace and command prefixes as data. Carry the original focus target through the panel switch. Close, cancel and session loss must discard transient work.
- Require an explicit, current, version-bound and authorized workflow choice. Preserve `.clipboardFiltered` provenance and expose the result through the drawer Copy button.
- Start each Bot request with a fresh context. Editing text or changing the destination invalidates review. Guard composition from mouse-down through review. Check secrets, request bounds and destination again on the separate send action.
- Default to an available Apple on-device model on macOS 26+ with a fresh session. Require independent verified local model identity and forwarding disabled for gateway clipboard traffic. Endpoint labels and loopback addresses alone cannot authorize it. Preserve the draft on preflight refusal and keep the existing egress gate.
- Run `verify-alfred-assistant.py --clipboard-handoff-only` with synthetic text and injected models. Check exact bytes, cancellation, stale configuration and both attested and unverified gateway paths. Record hardware inference separately.

### Shortcut window presentation

- Clipboard and workbench are keyboard-capable floating `NSPanel`s created with `.nonactivatingPanel`. Their presentation makes only the target panel key and focuses its editor. App-wide activation belongs to explicit Settings navigation.
- A key panel transfers or restores its original focus target. If the external app retained activation, ordering the panel out releases keyboard focus. If a modal operation activated DevPilot, restore the captured external app. Clicking another window dismisses the shortcut panel without reclaiming focus.
- An explicit directory picker temporarily owns focus. Keep the workbench alive while the picker is open. If the picker takes key status, restore the workbench editor after it returns. A genuine external focus loss dismisses the workbench and cancels its pending work on the same turn.
- `verify-alfred-assistant.py` opens retained Settings, then brings a dedicated fixture app in front. Verify that each shortcut panel is key, accepts input, and sits above the fixture while Settings stays beneath it after WindowServer settles. Exercise direct opens, switching panels, a real picker cancellation, and Escape. Verify that the fixture regains focus and Settings still stays behind it. AppKit can report the panel owner active while the nonactivating panel holds keyboard focus. Replacing either presentation with app-wide activation must fail the ordering check. Keep same-app focus return assertions alongside this check.
- Exercise the File Search registrar callback separately from opening Workbench and typing `/find`. Check the initially empty file editor, a typed query that stays in file mode, and Escape restoring the external fixture. Keep callback window-order evidence distinct from physical system shortcut delivery.
- Let AppKit process the panel's key transition before making another owned window key. Run ten clipboard-to-workbench switches with the fixture app in front and a named pasteboard. On each switch require exactly one visible shortcut panel. On Escape require that panel to close and verify that the fixture remains in front of Settings.
