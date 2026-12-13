# Native desktop pet companion (`DevPilotPetKit`) contracts

## 1. Scope / Trigger

Applies to the standalone reusable Swift Package `apps/mac-devpilot/Packages/DevPilotPetKit/` (`DevPilotPetCore` + `DevPilotPetUI`), the built-in pixel packs (`Resources/Pets/*.petpack`), the external opt-in radar emitter CLI (`apps/mac-devpilot/scripts/devpilot-pet-emit.py`), the zero-coupling MacDevPilot App bridge (`Apps/MacDevPilot/PetCompanionBridge.swift`, `PetSettingsView.swift`), and the native verification harness (`Tests/NativePetHarness/`, `scripts/verify-pet-companion.py`).

## 2. Signatures

- **Standalone Swift Package**: `apps/mac-devpilot/Packages/DevPilotPetKit/Package.swift` (Swift 6.0, macOS 14+, zero external dependencies, zero dependency on `DevPilotCore`).
  - `DevPilotPetCore`: `PetSignal`, `PetState` / `PetPhase` (10 phases), `PetReducer`, `PetBubbleCatalog`, `PetPreferences` / `PetPreferencesStore` (`devpilot.pet.preferences.v1`), `PetPack`, `PetPackValidator`, `PetPackImporter`, `BuiltInPetPacks`, `PetRadarSnapshot`, `PetRadarFileWatcher`.
  - `DevPilotPetUI`: `PetNavigationDelegate`, `PetSpriteLayer`, `PetPanelController`, `PetStageCoordinator`, `PetPackPreviewView` / `PetPreviewNSView`.
- **Target linkage**: `MacDevPilot.xcodeproj/project.pbxproj` links `DevPilotPetCore` and `DevPilotPetUI` into target `MacDevPilot` **only** — never into `DevPilotRunner`.
- **Zero-coupling host integration**: Existing App files compiled standalone by `xcrun swiftc` harnesses (`ClipboardController.swift`, `ClipboardPasteboard.swift`, `SmartBreakController.swift`, `SettingsWindowController.swift`, `ServiceMenuView.swift`) MUST NOT `import DevPilotPetKit`; they expose optional callbacks/view-builder slots defaulted to `nil`, wired centrally in `MacDevPilotApp.swift` + `PetCompanionBridge.swift`.
- **External Radar Emitter CLI**: `apps/mac-devpilot/scripts/devpilot-pet-emit.py` (Python 3 stdlib only, exit `0` success, `64` usage error, `65` refused/symlink/security failure).

## 3. Contracts

### 3.1 Zero-cost disabled & lifecycle discipline
- Default preference is `enabled == false` (`DP-1`). When disabled, `PetStageCoordinator` creates **0 panels**, **0 animation tasks**, and **0 file watchers**.
- `shutdown()` synchronously closes the panel, cancels animation tasks (guarded by `animationGeneration` token), stops `PetRadarFileWatcher`, and tears down Combine subscriptions. `PetPreviewNSView.viewDidMoveToWindow()` cancels its preview animation task when removed from a window.
- Single bounded frame-stepping `Task` runs ONLY when visible and `targetFPS > 0` (`idle` 2 FPS gentle breathing/blinking/tail-wagging, active `working`/`errorUnhealthy`/`needsApproval`/`breakWarning` 6 FPS, `secretBlocked`/`celebrating` 8 FPS; `disabled`/`sleeping`/`resting` and `reducedMotion` strictly 0 FPS). `setPreferences` always re-runs `PetReducer.reduce` so `reducedMotion` and `hideInFullscreen` take effect immediately.
- Nearest-neighbor pixel rendering is mandatory (`magnificationFilter = .nearest`, `minificationFilter = .nearest`, `contentsScale = 2.0`, `isGeometryFlipped = false` with top-row `y = 1.0 - rowHeight * Double(row + 1)`).
- **Pixel-art integrity gate**: `generate-pet-packs.py` enforces `assert_zero_outline_clipping` across all 36 frames (4 columns × 9 rows = `128×288`) of all 4 built-in packs so no head, hood, helmet, antenna, ear, or floating prop (`!`/`?`/sun/`Zzz`) ever loses its top/side dark contour during animation. Row 8 (`edgePeek`, frames `32..35`, `3 FPS`) provides dedicated sideways peeking + waving art tucked cleanly against the screen bezel (`x = 1..16`, `sliverWidth = 17 * scale + 4`), horizontally mirrored via `PetSpriteLayer.setHorizontalFlip(true)` when docked on the left edge, with dynamic left/right badge placement so the count badge stays on-screen on both edges.
- **Mini edge-peek anti-flicker geometry, drag-to-edge auto-hide & bubble hiding**: In `miniEdgePeek`, `PetPanelController.originForState(...)` MUST dock the expanded frame flush against the screen edge (0pt gap, NOT `screenMargin`) so the expanded frame is a strict geometric superset of the collapsed visible sliver on all 4 corners. `PetPreferences.autoHideAtEdge` (default `true`, backward-compatible optional v1 decode, exposed in Settings → 桌宠 and right-click menu) lets dragging within `12pt` of the left/right screen edge automatically enable edge-docked auto-hide, and dragging inward past `28pt` automatically un-hide. `PetStageView` guards `mouseExited` in mini mode with a 180ms grace timer + live `window.frame.contains(NSEvent.mouseLocation)` check and suppresses collapse while the context menu is open. Hover-created bubbles (`expiresAt == nil`) clear immediately on hover exit across all phases, and collapsed mini edge-peek (`!isHovered && !forceExpanded`) hides the speech bubble panel completely until hovered or force-expanded.
- **Badge/bubble consistency & placement**: `PetCompanionBridge.serviceHealthSignal` counts only `.unhealthy`/`.failed`/`.broken` (never `.portConflict`, which belongs exclusively to `portConflictCount`), `PetReducer` + `PetBubbleCatalog.combinedErrors` / `needsApproval(count:errorCount:)` guarantee the bubble text always accounts for the exact `badgeCount`, and `PetStageView` anchors the numeric badge at top-left so it never overlaps top-right pixel props (`!`, `?`, `Zzz`, sun).
- **First-mouse dragging & free desktop placement**: `PetStageView` overrides `acceptsFirstMouse(for:) -> true` and `mouseDownCanMoveWindow -> false`, applies a 1% alpha rounded hit backing so WindowServer delivers presses across the entire sprite bounds, and runs a synchronous `window.trackEvents(matching: [.leftMouseDragged, .leftMouseUp], ...)` loop in `mouseDown(with:)` with `PetPanelController.dropOrigin(...)` (preserving free placement in normal mode with 20pt magnetic edge snap, or edge-docking at dragged Y in Mini mode). `clickThroughWhenIdle` defaults to `false` (opt-in) so the pet is draggable out of the box.

### 3.2 Privacy, 0-TCC & 0-Confirmation-Surface invariants
- **0 TCC permissions**: `DevPilotPetKit` and App pet integration MUST NOT reference `CGEvent.tapCreate`, `AXUIElement`, `CGWindowListCreateImage`, `addGlobalMonitorForEvents`, `NSAppleScript`, `AXIsProcessTrusted`, or `URLSession`. Enforced statically by `verify-pet-companion.py`.
- **0 new sensors / polling timers**: `PetCompanionBridge` subscribes purely to existing publishers (`ServiceCatalogModel`, `PortsViewModel`, `ClipboardController`, `SmartBreakController`). It MUST NOT create a second `AVCaptureDevice` discovery session, a second `NSWorkspace` observer, or a pet polling timer.
- **Navigation-only interaction**: Clicking the pet or its menu routes through `PetNavigationDelegate` to open Settings / Services / Ports / Clipboard / Smart Break / Radar folder only. Pet UI NEVER executes Start, Stop, Kill, Approve, or network mutations.
- **100% compile-time speech templates (`PetBubbleCatalog`)**: All bubble text is rendered from compile-time templates. `ClipboardController` forwards **only** `ruleID` (never clipboard plaintext/bytes, never `DiagnosticPreview.text`). Display labels strip ANSI CSI/OSC/DCS sequences, BiDi isolates, zero-width characters, and control characters, truncated to 24 scalars. No bubble text may contain imperative authorization verbs ("点击批准"/"点击执行").
- **Q-11 compliance**: MacDevPilot and `devpilot-pet-emit.py` NEVER silently edit `~/.claude`, `~/.codex`, `~/.hermes`, or Orca config files.

### 3.3 `.petpack` v1 open-format & supply-chain security
- Directory bundle (`manifest.json`, `sprites.png`, optional `preview.png`, `LICENSE.txt`; allowlisted filenames only, `<= 32` files, `<= 8 MiB` total).
- Open-format compatibility: supports `32×32`, `16×16`, `8×9`, `8×11` grids and open-source state aliases (`idle`, `working`, `thinking`, `waiting`, `approval`, `error`, `celebrating`, `sleep`, `sleeping`, etc.).
- Descriptor-backed reads (`open(..., O_RDONLY | O_NOFOLLOW)` + `fstat` checking `S_ISREG` and `st_nlink == 1`) eliminate TOCTOU/symlink/hardlink escapes on both validation and import.
- Strict PNG validator verifies 8-byte signature, chunk CRC-32, required `IHDR`/`IDAT`/`IEND` sequence, rejects unknown critical chunks, bounds dimensions (`<= 2048×2048`, `<= 4,194,304` pixels), and strips all ancillary chunks (`tEXt`/`iTXt`/`zTXt`/`eXIf`/etc.) before writing to `~/Library/Application Support/MacDevPilot/Pets/<pack-id>/`.
- Built-in packs (`devpilot.pip.aloha`, `devpilot.pip.hoodie`, `devpilot.pip.astro`, `devpilot.nyan.bit`) are 100% original pixel art generated deterministically by `apps/mac-devpilot/scripts/generate-pet-packs.py`.

### 3.4 Multi-agent `radar.v1.json` contract
- Path: `~/Library/Application Support/MacDevPilot/AgentStatus/radar.v1.json` (`0700` dir, `0600` file, `<= 64 KiB`, regular non-symlink, single hardlink).
- Schema `devpilot.agent-radar.v1`: `updatedAt` (RFC3339), `ttlSeconds` (`1...300`), `agents` (`<= 32`, strict grammar IDs), `totals` (bounded `0...999`, validated against agent counts).
- Expiry is enforced against BOTH `updatedAt + ttlSeconds` AND `maxStaleAge` (default 120s), plus future clock-skew rejection, preventing stale-agent resurrection.
- `devpilot-pet-emit.py` holds an open directory descriptor (`dir_fd`) with `O_NOFOLLOW`, validates `0700` directory ownership/permissions, writes a `0600` temp file inside `dir_fd`, and atomically commits via `os.replace`.

### 3.5 Preferences persistence & fail-closed recovery
- Stored under `UserDefaults` key `devpilot.pet.preferences.v1` (`schemaVersion: 1`).
- Corrupt or future-version payloads are preserved intact without silent overwrite (`storageStatus = .corrupted` / `.unsupportedVersion`); the pet falls back to safe disabled state until explicit user reset (`resetPreferences()`).
- `preferences.muted` is the single source of truth for mute state across reducer ticks and preference updates.

## 4. Validation & Error Matrix

| Condition | Required handling |
| --- | --- |
| `preferences.enabled == false` | 0 panels, 0 animation tasks, 0 radar watchers; reducer stays `.disabled`. |
| Corrupt/unsupported `devpilot.pet.preferences.v1` bytes | Preserve raw bytes untouched; expose explicit reset banner in Settings → 桌宠; keep pet disabled. |
| Malformed PNG (bad CRC, missing `IDAT`, unknown critical chunk, oversized) | Reject in `PetPackValidator` before import; never write partial pack directory. |
| Symlink/hardlink in `.petpack` or `radar.v1.json` | Reject fail-closed via `O_NOFOLLOW` + `fstat` (`S_ISREG`, `st_nlink == 1`). |
| Expired `radar.v1.json` (`now > updatedAt + ttlSeconds` or `> 120s`) | Ignore stale agents; never resurrect expired `needsApproval`/`error` states. |
| `ClipboardController` blocks a secret | Forward only `ruleID` via `onSecretBlockedRuleID`; never forward clipboard bytes or preview text. |
| `SmartBreak` overlay active or screen locked/asleep | Suppress pet visibility / pause animation loop to 0 FPS; resume cleanly on unlock/wake. |
| App termination (`applicationWillTerminate`) | Synchronous `PetCompanionBridge.shutdown()` → `PetStageCoordinator.shutdown()` leaving 0 panels/tasks/watchers. |

## 5. Good / Base / Bad Cases

- **Good**: Standalone `DevPilotPetKit` compiles & passes Swift 6 strict concurrency with 0 `DevPilotCore` imports; existing `xcrun swiftc` harnesses (`Settings`, `Clipboard`, `SmartBreak`, `Ports`) stay green with zero changes to their compile lists; Release `.app` embeds `DevPilotPetKit_DevPilotPetCore.bundle` with all 4 built-in packs; clicking pet opens Settings/Ports/Clipboard without executing mutations.
- **Base**: Pet starts disabled by default; enabling via Menu Bar quick bar or Settings → 桌宠 spawns one borderless non-activating `.floating` nearest-neighbor panel and reacts live to `devpilot-pet-emit.py`.
- **Bad**: Importing `DevPilotPetKit` inside `ClipboardController.swift` (breaks standalone `swiftc` harnesses), linking `DevPilotPetKit` into `DevPilotRunner`, reading clipboard text into pet bubbles, using `CGEvent` or `AXUIElement`, or auto-editing `~/.claude`/`~/.codex` hooks.

## 6. Tests Required

- `swift test --package-path apps/mac-devpilot/Packages/DevPilotPetKit -Xswiftc -warnings-as-errors` (11+ tests covering reducer priority/hysteresis/dedup/sleep/clock-safety, bubble templates & OSC/DCS/zero-width sanitization, preferences fail-closed recovery, PNG CRC/IDAT/chunk stripping & symlink refusal, 8×9 compat fixture, radar TTL/oversize/symlink/totals validation, zero-cost disabled & lifecycle).
- `python3 apps/mac-devpilot/scripts/generate-pet-packs.py --check`
- `python3 -m unittest apps/mac-devpilot/scripts/test_devpilot_pet_emit.py -v` (27 tests)
- `python3 apps/mac-devpilot/scripts/verify-pet-companion.py` (11 native AppKit assertions + static 0-TCC scan)
- Existing MacDevPilot regression suite: `DevPilotCore` (`--no-parallel`), `verify-settings-window.py`, `verify-clipboard-sampler.py`, `verify-smart-break.py`, `verify-ports-ui.py`, `verify-clipboard-preview.py`, `test_package_release_signing.py`.
- Universal Release verification: `build-app.sh --configuration Release --local`, `smoke.py --bundle-only`, `package-release.py`, `shasum -a 256 -c SHA256SUMS.txt`, and verification that `Contents/Resources/DevPilotPetKit_DevPilotPetCore.bundle/Contents/Resources/Pets/` contains all 4 `.petpack` bundles.

## 7. Wrong vs Correct

- **Wrong**: Copying third-party sprite bytes or adding `AXUIElement` active-window tracking to animate the pet when the user switches apps.
- **Correct**: Ship 100% original built-in `.petpack` art + a strict open-format `.petpack` importer, drive state strictly from in-process DevPilot publishers and opt-in `radar.v1.json` with 0 TCC permissions, and verify via `verify-pet-companion.py`.
