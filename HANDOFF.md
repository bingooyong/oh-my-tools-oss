# ToolDock Handoff

## 2026-12-31 - Local LLM, Clipboard AI Smart Organize & Native UI Design System pushed (`a4cd416`); P0 hardening in progress

- Pushed 10 commits on `main` (`c3ebdbe..a4cd416`, `HEAD == origin/main` at `a4cd416c106aa31022ee101a1e0e73ea3929837d`, fast-forward over `mac-devpilot-v0.1.9` @ `a1c86e3`; 26 files, `+6214/-441`). Current `Info.plist` remains `0.1.9` (build `10`); **no `mac-devpilot-v0.1.10` tag or release has been cut yet**.
- **Delivered Scope (`c3ebdbe..a4cd416`)**:
  - **Clipboard AI Smart Organize (`c3ebdbe`, `e2f06c2`)**: `ClipboardOrganizerEngine` (L0 secret triage + L1 bounded batching + model `reason` secret scrubbing) and `ClipboardSmartOrganizeView` inside `ClipboardPanel.swift`.
  - **On-Device Local LLM Runtime (`4c527cd`, `e2f06c2`, `21a93e4`, `f1f0041`, `a4cd416`)**: `LocalLLMModels`, `LocalLLMModelStore` (GGUF magic + streaming SHA-256 + `0o700` dir checks), `LocalLLMRuntime` (`llama-server` array-arg spawn with `--host 127.0.0.1 --no-webui`, idle watchdog, Ollama fallback), `LoopbackLocalGatewayTransport` (IPv4/IPv6 loopback only, no proxy), `LocalInferenceGuard` (64 KiB scan / 16 KiB prompt / origin isolation), `LocalLLMSettingsView` (one-click Homebrew `llama.cpp` install, copyable commands, catalog downloads), empty Ollama model detection + `GatewayChatError` mapping, and `@bot` Enter/separator routing UX.
  - **Native UI Design System (`bad62d4`, `5965e8d`, `0171ddd`, `79204f7`)**: Added `.trellis/spec/mac-devpilot/native/ui-design-system.md`, shared tokens/Settings primitives in `DevPilotAppearance.swift`, and migrated `LocalLLMSettingsView`, `ClipboardSmartOrganizeView`, `WindowLayoutSettingsView`, `KeepAwakeViews`, and Gateway pane icon.
- **Pre-Push Verification (`origin/main..HEAD`)**:
  - Pre-push security audit: **GO** (0 leaked secrets, 0 machine-specific private paths, loopback/no-proxy/process-spawn/secret-triage boundaries verified).
  - `apps/mac-devpilot/scripts/verify.sh unit`: **PASS** (811 tests / 73 suites; first concurrent run hit a fixture timeout flake in `DshLifecycleIntegrationTests.swift:161`).
  - `swift test --package-path apps/mac-devpilot/Packages/DevPilotPetKit -Xswiftc -warnings-as-errors`: **PASS** (18 tests / 2 suites).
  - `apps/mac-devpilot/scripts/build-app.sh --configuration Debug --local`: **PASS** (Exit 0).
  - `git diff --check origin/main..HEAD`: **PASS**.
  - Installed `/Applications/MacDevPilot.app` and live services were untouched.
- **Ongoing P0 Hardening (`macdevpilot-v0110-hardening-and-release`)**:
  - Parallel pass in progress covering: removing `raw.prefix(8)` in `ClipboardPanel.swift` `redactedPreview`, strict POSIX `lstat` non-symlink checks in `LocalLLMModelStore.installedModel(id:)`, Ollama `/api/tags` model existence check in `LocalLLMRuntime.acquireLease(modelID:)`, new `.trellis/spec/mac-devpilot/native/local-llm-and-organizer.md` spec, CI `PetKit` tests + `pnpm 12.30.1` alignment, isolated `verify-local-llm.py` harness, docs/RepoWiki sync, and `.trellis/tasks/` archive cleanup.
  - GitHub push reported Dependabot alerts on default branch (`116 vulnerabilities: 2 critical, 52 high, 51 moderate, 11 low`); tracked separately in P2 web/tooling modernization.

---

## 2026-12-13 - MacDevPilot Idle CPU & Host Resource Optimization delivered and installed

- Profiled live `/Applications/MacDevPilot.app` (PID `37507`, running `59m34s`) using `ps`, `top`, and `sample 37507 3` plus full codebase review, identifying 5 steady-state idle CPU / wakeup hotspots (`~0.85%` average idle CPU, `115–135 CSW/s`, `105M` footprint, `11/1923` active main-thread samples).
- **Implemented 5 Targeted Performance Fixes (`008ddff`)**:
  1. **ClipboardController idle fast-path (`ClipboardController.swift`)**: Skip `NSWorkspace.shared.frontmostApplication` (`_LSCopyApplicationInformation` + `std::__introsort`) every 500ms when `automaticMonitoring == true && pasteboard.changeCount == baseline`, reusing workspace activation observer state (`previousApp`); still resolves live source on pasteboard changes and non-automatic test harnesses.
  2. **Hidden `PetPreviewNSView` animation leak (`PetStageCoordinator.swift`)**: Observe `NSWindow.willCloseNotification`, `didChangeOcclusionStateNotification`, `didMiniaturizeNotification`, `didDeminiaturizeNotification`, and `viewDidHide()`/`viewDidUnhide()`, gating preview animation tasks on `win.isVisible && !win.isMiniaturized && win.occlusionState.contains(.visible)` so closing retained Settings stops all 4–8 FPS Core Animation commits immediately.
  3. **SmartBreak detector caching & semantic signal gating (`SmartBreakDetectors.swift`, `SmartBreakController.swift`)**: Cache `AVCaptureDevice.DiscoverySession` (invalidated only on camera connect/disconnect or `stop()`), cache running/frontmost app bundle IDs via `NSWorkspace` launch/terminate/activate notifications, and equality-gate `latestSystemSignals` (ignoring volatile `observedAt`/`idleSeconds`) and `capabilityNotes`.
  4. **ServiceCatalog & ConfigRepository zero-IO idle cache (`ServiceCatalogPreferences.swift`, `ConfigRepositoryStorage.swift`, `ConfigRepository.swift`)**: Short-circuit `ServiceCatalogPreferencesStore.reload()` when raw `UserDefaults` bytes are unchanged, replace `String(format: "%02x")` digest loops with a lookup-table hex encoder, and cache `ConfigRepository.load()` / `trustedServiceIDs(expectedRevision:)` against `fstatat` metadata signatures (`dev`, `ino`, `size`, `mtime`, `ctime`, `mode`, `uid`, `nlink`), eliminating 10 redundant file reads + YAML/JSON decodes + SHA-256 passes every 2s.
  5. **Desktop Pet bounded idle & edge-peek burst timers (`PetStageCoordinator.swift`, `PetMarketTests.swift`)**: Quiet `.idle` breathes for 15s then settles to static frame 0 (`0 FPS`); collapsed Mini edge-peek waves for 4s then settles to static peeking frame (`0 FPS`) until hovered/interacted/phase-changed; active phases (`working`, `needsApproval`, `errorUnhealthy`, `secretBlocked`, `break*`, `celebrating`) keep full FPS.
- **Verification (100% PASS)**:
  - `DevPilotCore` **652 / 652** tests (`60` suites, `-warnings-as-errors --no-parallel`), `DevPilotPetKit` **18 / 18** tests (`2` suites, `-warnings-as-errors`, including new `idleAndEdgePeekSettleToZeroFPSAfterBurstWindowToSaveHostCPU`).
  - Native harnesses: `verify-pet-companion.py` **12/12**, `verify-pet-market.py` **7/7**, `verify-clipboard-sampler.py` **53/53**, `verify-smart-break.py` **69/69**, `verify-settings-window.py` (`28` previews), `verify-alfred-assistant.py` **41/41** all PASS.
- **Live Before vs After Host Benchmark (this Mac)**:
  - Steady-state `%CPU`: **`~0.85%` → `0.1%`** (**~88% reduction**); instantaneous `top` `%CPU`: `0.3%–0.9%` continuous → `0.0%–0.3%` (mostly `0.0%`).
  - Context switches (`CSW/s`): **`115–135/s` → `~37/s`** (**~70% reduction**).
  - Active main-thread samples (`sample 3s`): **`11 / 1923 (0.57%)` → `2 / 2405 (0.08%)`** (**-86%**; all 5 targeted hotspot stacks dropped to **0**).
  - Memory footprint (`top MEM`) / threads: **`105M` / `7` threads → `36M` / `5` threads** (**-66%**).
- **Universal Release & Production Install**:
  - Clean Release from `sourceCommit: 008ddff65a6bf4360c2e52b694647d1ffcc07e72` (`sourceDirty: false`):
    - `Contents/MacOS/MacDevPilot` SHA-256: `76b6c17ffc84dd578ccb4f0206541816e594f60e46c7fc862da6bbc16019dcf5` (`arm64 + x86_64`)
    - `Contents/Helpers/DevPilotRunner` SHA-256: `ae29f43076b1caa4b995a80f891808108fcb19e689a13b1177cb2e2933f3eba6` (`arm64 + x86_64`)
    - Local DMG: `apps/mac-devpilot/build/PerfIdleRelease-20261213/MacDevPilot-0.1.1-macos-universal.dmg` (SHA-256 `c74a0278d993661f49f5dd8df52e5a37d2b180b7335520ff21dd9b8a68851f06`, `SHA256SUMS.txt` 7/7 OK).
  - Gracefully quit PID `37507`, backed up to `~/Library/Application Support/MacDevPilot/Rollback/MacDevPilot-pre-perf-idle-20261213T124604Z.app`, atomically swapped `/Applications/MacDevPilot.app` via `renamex_np`, refreshed LaunchServices, verified `codesign`/digests/`smoke.py --bundle-only`/`PREFS_UNCHANGED: True`, and launched latest `/Applications/MacDevPilot.app` (**PID `64155`**).

---

## 2026-12-13 - Open-Source Desktop Pet Market (Awesome Codex Pet + Petdex + Custom Taps), Codex v1/v2 Adapter & `/pet` Switcher delivered and installed

- Delivered open-source Desktop Pet extensibility and built-in Pet Marketplace for MacDevPilot using **Pattern 11 (Cross-Family Red-Team Design Audit: Codex GPT, 3 Critical + 9 Medium design gates)** and **Pattern 05 (Cross-Family Read-Only Code Audit: Codex GPT, 2 rounds + final descriptor post-commit closure)** with autonomous First-Principles + JEV decision-making.
- **Implemented Features & Contracts** (`.trellis/spec/mac-devpilot/native/pet-market.md`):
  - **Built-in Dual Open-Source Markets + Pluggable HTTPS Taps (`PetMarketCatalog.swift`, `PetMarketController.swift`)**:
    - **Awesome Codex Pet** (`https://raw.githubusercontent.com/legeling/awesome-codex-pet/main/pets.json`, **388 curated bilingual zh/en pets**, 11 localized categories, lazy ~150 KiB previews via `codexpet.top`).
    - **Petdex** (`https://assets.petdex.dev/manifests/petdex-v1.json`, **5,477 community pets**, on-demand preview to prevent bulk bandwidth).
    - **Custom HTTPS Taps** (`PetMarketRegistryStore`, key `devpilot.pet.registries.v1`, fail-closed corrupt recovery): supports Awesome Codex Pet array, Petdex `{ pets: [...] }`, and custom `pets[]` schemas.
  - **Codex v1 (`8×9`) / v2 (`8×11`) WebP/PNG Transcoder (`CodexPetAdapter.swift`)**: Preflights image headers via `CGImageSourceCopyPropertiesAtIndex` BEFORE pixel allocation (`<= 4096×4096`, `<= 8 MP`, `<= 32 MiB` decoded budget), crops standard 9 rows and downscales `192×208 → 48×52` (`384×468` RGBA PNG + `48×52` `preview.png`), strips all non-rendering chunks via `PetPackValidator.inspectPNG`, maps Codex rows (`running → working`, `review → needsApproval`, `waving → edgePeek & breakWarning`, `jumping → celebrating`, `failed → errorUnhealthy & secretBlocked`), and keeps every output strictly within existing `PetPackValidator` ceilings (`<= 512×512`, cell `<= 64×64`).
  - **Security & Zero-Network Boundary (`PET-MKT-C1..C3`, `H1..H4`)**:
    - `DevPilotPetKit` remains 100% zero-network; `PetMarketController` lives isolated in the App layer and makes **0 requests** during startup, disabled state, default Settings tab, or shutdown.
    - `URLSessionPetMarketFetcher`: ephemeral session (no cookies/credentials/cache, preserves macOS system proxy), HTTPS + host-allowlist + 2-hop redirect validation, streaming byte caps, and fail-closed peer-metrics verification (`verifyPeerMetrics` fails closed on empty metrics, nil direct `remoteAddress`, or private direct IPs).
    - `PetPackImporter`: descriptor-anchored (`O_DIRECTORY | O_NOFOLLOW`) staging & `renameatx_np(RENAME_EXCL / RENAME_SWAP)`, rejects built-in ID collisions (`devpilot.*`), requires `allowReplace == true` + matching `expectedExistingDigest` (SHA-256 of existing `sprites.png`), verifies `st_dev/st_ino/st_uid` before & after swap (with rollback on race), and validates committed trees directly through the open `committedFD` without path reopen.
    - Read-only `~/.codex/pets` discovery (`scanLocalCodexPets` / `importLocalCodexPet`) via `openat(..., O_NOFOLLOW)`, rejecting symlinks/hardlinks/traversal and never mutating `~/.codex/` (strict `Q-11`).
  - **Normalized Display & 3-Tab Settings UI (`PetPanelController.swift`, `PetSpriteLayer.swift`, `PetSettingsView.swift`)**:
    - `48×52` transcoded packs normalize to `97×104 pt` at `3×` with `.linear` filtering while `<= 32px` pixel packs keep exact integer `104×104 pt` and `.nearest` filtering; unified `stageGeometry` guarantees expanded frame strictly contains collapsed edge-peek sliver across scales `2–4` on both edges.
    - 3-tab UI inside Settings → 桌宠 (**我的宠物** / **宠物市场** / **来源与导入**) with drag-and-drop `.petpack`/Codex folder import, 24/page pagination, bounded 4-concurrency LRU thumbnail pipeline, and `/pet` Quick Command Workbench integration (`⌥Space` → `/pet` switches installed pets or opens Market).
- **Cross-Family Audit (`docs/mac-devpilot/desktop-assistant-audit/pet-market-review-01-codex.md`)**: Codex GPT Round 1 found 2 High (`PET-MKT-C1-EMPTY-PEER-METRICS`, `PET-MKT-C3-REPLACE-IDENTITY-TOCTOU`), both fixed and verified in Round 2 (`06c8c56`); Round 2 left 1 Med (`PET-MKT-C3-POSTCOMMIT-PATH-TOCTOU`), resolved via `validateCommittedDescriptor` in `a58e6fd`.
- **Verification**: `DevPilotPetKit` **17 / 17** tests (`2` suites, `-warnings-as-errors`), `verify-pet-companion.py` **12 / 12** (including 0-TCC static gate), `verify-pet-market.py` **7 / 7** (plus visual PNG inspection of all 3 tabs + live end-to-end download & transcode of `firefly--lingxiaotian` `2.21 MB WebP → 261 KB PNG` and live parse of `388` Awesome Codex Pet + `5,477` Petdex entries), `verify-settings-window.py`, `verify-alfred-assistant.py` **41 / 41** all PASS on merged `main`.
- **Universal Release & Production Install (Unified `main`)**:
  - Clean Release from `sourceCommit: d2cfaeb54414fddfe27d93e593fb26ee29e5e031` (`sourceDirty: false`, includes both `c1ae554` Workbench hardening and Open-Source Pet Market):
    - `Contents/MacOS/MacDevPilot` SHA-256: `88f119471746ca80e28662fb752769b23b67f19875124577be5cbde524fa9c09` (`arm64 + x86_64`)
    - `Contents/Helpers/DevPilotRunner` SHA-256: `5df3ac915056840e4c0e3b90fe0f68f348248388308c36cc2dc660b2189706f8` (`arm64 + x86_64`)
    - Local DMG: `apps/mac-devpilot/build/PetMarketRelease-20261213-main/MacDevPilot-0.1.1-macos-universal.dmg` (SHA-256 `dd504a3733d00026430b62e052b8ea2ec725909b246a6bddb37f25d75c089d8c`, `SHA256SUMS.txt` 7/7 OK).
  - Gracefully quit prior app, backed up to `~/Library/Application Support/MacDevPilot/Rollback/MacDevPilot-pre-pet-market-main-20261213T105858Z.app`, atomically swapped `/Applications/MacDevPilot.app` via `renamex_np`, refreshed LaunchServices, verified digests/`codesign`/`smoke.py --bundle-only`, and launched latest `/Applications/MacDevPilot.app` (**PID `37507`**; user preferences untouched).

---

## 2026-12-13 - Quick Command session, file navigation and gateway release

- Built the Universal ad-hoc app from clean `main` commit `c1ae554aa01bc87f9916e255d62b2f1618a25e05`. The installed `/Applications/MacDevPilot.app` passed strict signature, executable digest and bundle smoke checks. LaunchServices reported one ready instance at verification time. Managed session count was zero before and after the swap.
- `⌥Space` opens the workbench. Settings → 文件 enables `/find ` and directory selection. Settings → 工作流 enables `/wf ` and grants each preset separately. Settings → 网关 accepts an HTTPS endpoint, trust class, model and session key for `@bot `. Sleep, session deactivation and quit clear credentials. The six built-in workflows run locally after a manual trigger.
- Core passed 652 tests across 60 suites in isolation. AppKit passed 41 workbench assertions plus settings, Smart Break, pet and ports checks. The file query p95 results were 88.50 ms for 20 items and 55.96 ms incremental. A single empty-index build took 18.06 s against the 15 s target. Hardware, real account, accessibility and scheduling gaps are tracked in the [file](.trellis/tasks/archive/2026-12/12-12-alfred-file-search/verification.md) and [workflow](.trellis/tasks/archive/2026-12/12-12-alfred-workflows-openai-gateway/verification.md) records. See the [planning audit](.trellis/tasks/12-12-alfred-audit/12-planning-decision.md) for the independent review history.
- The local package is `apps/mac-devpilot/build/AlfredPhase1Release-20261213-final/MacDevPilot-0.1.1-macos-universal.dmg`. All seven checksum entries passed. The previous app is in `~/Library/Application Support/MacDevPilot/Rollback/MacDevPilot-pre-alfred-phase1-20261213T100939Z.app`.

| Artifact | SHA-256 |
| --- | --- |
| App executable | `234344b414293ff14364bd2fbe048eafc7a6dda234f5f2ad11dde5ba7e7d2acb` |
| DevPilotRunner | `ce49dfdfeb0d69848a7abf402b0a34ea8b0b301915fe05b8c42e31eb94dcd94b` |
| DMG | `c0b20bd65d658127eed6b7f4b48dd0cac383d707000fd51eeb919923d0357286` |

---

## 2026-12-13 - Alfred-Style Quick Command Workbench (`⌥Space`), File Search, Micro-Tools, 3-Tier Translation, Workflows & OpenAI Gateway delivered and installed

- Delivered MacDevPilot's unified Spotlight/Alfred-style desktop workbench (tasks `.trellis/tasks/12-12-alfred-file-search/` and `.trellis/tasks/12-12-alfred-workflows-openai-gateway/` marked `completed`) using **Pattern 11 (Cross-Family Expert Adversarial Design: Codex GPT Red Team + Gemini Blue Team → Referee)** and **Pattern 05 (Cross-Family Read-Only Critique: Codex GPT, 2 rounds → APPROVE)**.
- **Implemented Features & Contracts** (`.trellis/spec/mac-devpilot/native/alfred-assistant.md`):
  - **Global Spotlight/Alfred Workbench Hotkey (`⌥Space` default)**: `QuickCommandHotKeyPreferencesStore` (`devpilot.quickCommand.hotkey.v1`, fail-closed) + `GlobalHotKeyRegistry` `.quickCommand` Carbon hotkey (0 TCC permissions, arbitrated against `.clipboard` and Smart Break `⌘⇧P`). Pressing `⌥Space` from any app toggles the 680pt adaptive-vibrancy floating Workbench (`QuickCommandPanel.swift`), returning focus to the previous app on dismiss; customizable with an inline shortcut recorder in Settings → 工作流.
  - **Authorized-Directory File Search (`/find `)**: `FileIdentity`, `FileSearch`, `FileSearchCatalog`, `FileAction`, and `FileSearchPreferencesStore` (`devpilot.fileSearch.roots.v1`, metadata-only, never persists file index). Fixed macOS `/var -> /private/var` and `/tmp -> /private/tmp` lexical prefix aliases while preserving `openat + O_NOFOLLOW`, `nlink == 1`, symlink/cross-volume rejection, and hard-excluded sensitive paths (`~/.ssh`, `.env*`, `*.key`, `*.pem`, etc.).
  - **Built-in Zero-Network Micro-Tools (`BuiltInToolsEngine`)**: Live inline candidates (`CommandCandidateItem`) for `b64`/`b64d`, `url`/`urld`, `pwd` (CSPRNG `SecRandomCopyBytes`, 4 presets, `transienttype` + `concealedtype` + self-write marker via `SystemClipboardPasteboard.writeTransient` so secrets never enter clipboard history), `=`/`calc` (bounded recursive-descent math + Hex/Bin/Dec), `json` (pretty/minify + depth limit), `ts` (bidirectional Unix s/ms ↔ ISO/Local), `uuid`, `hash` (SHA-256/SHA-512/MD5), and `jwt` (local ephemeral decode only).
  - **3-Tier Translation (`tr ` / `yd `)**: L0 native macOS Dictionary (`DCSCopyTextDefinition`, 0ms offline, 0 network/TCC), L1 OpenAI-compatible Gateway streaming translation (`OpenAICompatibleGateway` + `EgressGate`), L2 optional Youdao Zhiyun v3 HTTPS client (`YoudaoTranslateClient`, SHA-256 v3 signed POST, Keychain-only `AppKey`/`AppSecret`, secret-scanner protected).
  - **Deterministic Multi-Step Workflows (`/wf `) & OpenAI-Compatible `@bot `**: `WorkflowManifest`, `WorkflowRuntime`, `BuiltInWorkflowCatalog` (6 built-in DAG presets with explicit digest+permission approval and metadata-only run history), `GatewayPreferencesStore` (`devpilot.gateway.preferences.v1` non-secret metadata + `authorizedAddresses`), `KeychainGatewayCredentialStore` (API key isolated by `profileID + endpointDigest`), and fail-closed `EphemeralHTTPSGatewayTransport` peer-metrics verification. Zero-coupling `PetCompanionBridge.reportCommandActivity` drives `.working` on the desktop pet while streaming.
  - **Settings Sidebar & Zero-Regression Harness Isolation**: Added `.fileSearch`, `.workflow`, `.gateway` panes via optional closure DI (`SettingsWindowController` stays `800pt` for isolated harnesses, expanding to `920×680` with left sidebar rail in production). Also resolved `ClipboardSecretScanner` `CR-L2-006/007` while maintaining `EXP-03` `recall = 1.0000`, `FP = 0.0000`, `< 35 ms`.
- **Cross-Family Audit (`docs/mac-devpilot/desktop-assistant-audit/alfred-assistant-review-01-codex.md`)**: Codex GPT Round 1 found 1 High (`ALF-001`: fail-open when URLSession metrics lack `remoteAddress`) and 1 Med (`ALF-002`: `privateGateway` missing persisted `authorizedAddresses`); both fixed and regression-tested in `aaf5f0e`; Codex GPT Round 2 returned **APPROVE (`[]`)**.
- **Verification**: `DevPilotCore` **634 / 634** tests (`58` suites, `-warnings-as-errors --no-parallel`), `verify-alfred-assistant.py` **12 / 12** assertions (plus visual PNG inspection of HUD & all 3 Settings panes), `verify-settings-window.py`, `verify-smart-break.py`, `verify-pet-companion.py`, `verify-ports-ui.py` all PASS.
- **Universal Release & Production Install**:
  - Clean Release from `sourceCommit: 62dca21e6798af3a54bc9101f05417d7740d9c89` (`sourceDirty: false`):
    - `Contents/MacOS/MacDevPilot` SHA-256: `d5da0e7cd43d7d9b7166591c6734626ab3505d8d0562bbac9732ac842289295a` (`arm64 + x86_64`)
    - `Contents/Helpers/DevPilotRunner` SHA-256: `83e969061bf70d5b47a38454abc23b87bb4c94df487e1aec1b834bbfccb20ec0` (`arm64 + x86_64`)
    - Local DMG: `apps/mac-devpilot/build/AlfredAssistantRelease-20261213/MacDevPilot-0.1.1-macos-universal.dmg` (SHA-256 `3a7e2ca601d081857c6502b630a7e69b4a1f959bba791685627f570a67594eb1`, `SHA256SUMS.txt` 7/7 OK).
  - Gracefully quit prior `/Applications/MacDevPilot.app` (PID `41308`), backed up to `~/Library/Application Support/MacDevPilot/Rollback/MacDevPilot-pre-alfred-assistant-20261213T092159Z.app`, atomically swapped via `renamex_np`, refreshed LaunchServices, verified digests/`codesign`/`smoke.py --bundle-only`, and launched latest `/Applications/MacDevPilot.app` (**PID `70004`**; user preferences untouched).

---

## 2026-12-13 - Smart Break 4 Eye-Care Ambient Visual Themes delivered and installed

- Upgraded MacDevPilot Smart Break fullscreen rest overlay and `⌘⇧P` foreground screensaver (`.trellis/tasks/11-12-smart-break/`) with 4 procedural, low-luminance eye-care visual themes using **Pattern 03 (Parallel Design: Gemini + Codex GPT)** and **Pattern 05 (Cross-Family Read-Only Critique: Codex GPT, 2 rounds → APPROVE)**.
- **Implemented Features & Contracts**:
  - Added `SmartBreakOverlayTheme` (`.breathingHalo` 呼吸光环 [default], `.auroraDrift` 极光流光, `.quietStarfield` 静谧星空, `.zenRipples` 禅意水波) and `ambientAnimationEnabled: Bool = true` to `SmartBreakSettings` under existing `schemaVersion: 1`. Missing keys in legacy v1/v2 payloads migrate cleanly to defaults without writing `UserDefaults` on init; unknown enum strings, explicit JSON `null`, or wrong JSON types throw `DecodingError` and enter fail-closed recovery preserving exact original bytes.
  - Built pure deterministic SwiftUI `Canvas` renderer `SmartBreakAmbientCanvas` inside `BreakOverlayCoordinator.swift` (zero external assets, zero `.blur()` passes, static LCG star/firefly tables with zero per-frame heap allocations, `.allowsHitTesting(false)`, `.accessibilityHidden(true)`). Driven by a single `24 Hz` `TimelineView(.animation(minimumInterval: 1.0 / 24.0, paused: !shouldAnimate))` sharing one `BreakOverlayState.sessionAnchorDate` across multi-display overlays; `dismiss()` synchronously marks `isVisible = false` before clearing `contentView` and closing windows.
  - Scheduled break (`breathingHalo`) displays a calm 4-7-8 guided breathing cue (`吸气 / 屏息 / 呼气`) + progress-linked aura; manual screensaver shifts to endless slow-flow rhythms with OLED anti-burn-in drift. Disabling animations or enabling macOS Reduce Motion cleanly switches to a static eye-care frame.
  - Added a 2×2 static visual theme picker + `启用界面柔和动效` toggle in `SmartBreakSettingsView` (zero `TimelineView` / zero timers because Settings window is retained when hidden). Preserved all 6 overlay accessibility IDs, buttonless overlay/warning panels, double-`Esc` / Carbon `⌘⇧P` / `⌘Q` exit contracts, and 0 TCC permissions.
- **Cross-Family Audit (`docs/mac-devpilot/desktop-assistant-audit/smart-break-anim-review-01-codex.md`)**: Codex GPT Round 1 found 1 Medium (`SB-ANIM-001`: `decodeIfPresent` treated explicit JSON `null` as missing instead of fail-closed recovery); fixed in `baab4cf` via `c.contains(...)` + `try c.decode(...)` with explicit-null regression tests; Codex GPT Round 2 returned **APPROVE (0 findings)**.
- **Verification**: `DevPilotCore` `607/607` tests (`55` suites, `-warnings-as-errors --no-parallel`), `verify-smart-break.py` `69/69` assertions (plus visual PNG inspection of all 4 themes, manual screensaver, static fallback, and Settings theme cards), `verify-settings-window.py` (`22` previews), `verify-pet-companion.py` (`11/11`), `verify-ports-ui.py` all PASS.
- **Universal Release & Production Install**:
  - Built clean Release from `sourceCommit: cbe772035ddb45f7d34d9094b991ce015ee141e0` (`sourceDirty: false`):
    - `Contents/MacOS/MacDevPilot` SHA-256: `c4f94b8f4b7aae8dd4006a8d04f718eae8f216718d6ccf4eb4230b5d85fa9f3f` (`arm64 + x86_64`)
    - `Contents/Helpers/DevPilotRunner` SHA-256: `b2ce4e881aeea2cc93d22f36b8e7c82a8fed55e3b4914f3bb21b865dc29a4c4f` (`arm64 + x86_64`)
    - Local DMG: `apps/mac-devpilot/build/SmartBreakAnimRelease-20261213/MacDevPilot-0.1.1-macos-universal.dmg` (SHA-256 `e0b25e1abe655b5c5139bdf936fa47c020f1d057d0561818821f6ed432c382b8`, `SHA256SUMS.txt` 7/7 OK).
  - Gracefully quit prior `/Applications/MacDevPilot.app` (PID `26047`), backed up to `~/Library/Application Support/MacDevPilot/Rollback/MacDevPilot-pre-smartbreak-anim-20261213T065807Z.app`, atomically swapped via `renamex_np`, refreshed LaunchServices, verified digests/`codesign`/`smoke.py --bundle-only`, and launched latest `/Applications/MacDevPilot.app` (**PID `41308`**; user preferences untouched).
- **Updated Docs**: `.trellis/spec/mac-devpilot/native/smart-break.md`, `apps/mac-devpilot/docs/SMART-BREAK.md`, `docs/mac-devpilot/desktop-assistant-audit/smart-break-anim-review-01-codex.md`.

---

## 2026-12-13 - Standalone `DevPilotPetKit` & Desktop Pet Companion delivered and installed

- Implemented standalone, reusable, zero-dependency Swift Package `apps/mac-devpilot/Packages/DevPilotPetKit/` (`DevPilotPetCore` + `DevPilotPetUI`, Swift 6.0, macOS 14+, zero dependency on `DevPilotCore`) and integrated it into `MacDevPilot.app` (never linked into `DevPilotRunner`). Plan: `docs/mac-devpilot/DESKTOP-PET-COMPANION-PLAN.md`; user/integrator guide: `apps/mac-devpilot/docs/PETS.md`; Trellis spec: `.trellis/spec/mac-devpilot/native/desktop-pet.md`; task `.trellis/tasks/12-13-macdevpilot-desktop-pet/` marked `completed`.
- **Architecture & Extensibility**:
  - Pure `PetReducer` (10 phases, priority/hysteresis/dedup/sleep/clock-safety), compile-time `PetBubbleCatalog` (ANSI/OSC/DCS/zero-width stripped, zero clipboard bytes, zero imperative execution verbs), fail-closed `PetPreferencesStore` (`devpilot.pet.preferences.v1`, default `enabled: false` with 0 panels / 0 tasks / 0 watchers).
  - Open-format `.petpack` v1 ecosystem (`PetPackValidator` + `PetPackImporter`): descriptor-backed `O_NOFOLLOW`+`fstat` reads, PNG CRC-32 + required `IDAT` + unknown-critical-chunk rejection + ancillary chunk stripping, supports `32×32`, `16×16`, `8×9`, `8×11` grids and open-source state aliases. Includes 4 original built-in packs (`devpilot.pip.aloha`, `devpilot.pip.hoodie`, `devpilot.pip.astro`, `devpilot.nyan.bit`) generated by `apps/mac-devpilot/scripts/generate-pet-packs.py` plus `compat-8x9.petpack` fixture.
  - Multi-agent opt-in `radar.v1.json` bridge (`~/Library/Application Support/MacDevPilot/AgentStatus/radar.v1.json`, `0700/0600`, `<= 64 KiB`, `ttlSeconds` expiry, bounded `0...999` totals) + zero-dep CLI `apps/mac-devpilot/scripts/devpilot-pet-emit.py` (never edits `~/.claude`/`~/.codex`/`~/.hermes`/Orca configs per `Q-11`).
  - Zero-coupling MacDevPilot App integration (`PetCompanionBridge.swift`, `PetSettingsView.swift`, `MacDevPilotApp.swift`, Settings → 桌宠 pane, Menu Bar quick bar) with 0 TCC permissions, 0 new confirmation surfaces, and 0 new sensors/timers.
- **Cross-Family Audit (`docs/mac-devpilot/desktop-assistant-audit/pet-review-01-codex.md`)**: Codex GPT Round 1 found 0 High / 7 Med / 2 Low (`PET-001..PET-009`), all fixed and regression-tested in `46baf87`; Codex GPT Round 2 returned **APPROVE (0 findings)** across both `DevPilotPetKit` and Lane C (`8010eb2`).
- **Verification**: `DevPilotPetKit` `11/11`, `DevPilotCore` `595/595` (`-warnings-as-errors --no-parallel`), `test_devpilot_pet_emit.py` `27/27`, `test_package_release_signing.py` `39/39`, `verify-pet-companion.py` `11/11` (including static 0-TCC gate), plus `verify-clipboard-sampler.py`, `verify-settings-window.py`, `verify-smart-break.py`, `verify-ports-ui.py`, `verify-clipboard-preview.py` all PASS.
- **Universal Release & Production Install**:
  - Latest installed build (`sourceCommit: 1aa5643be94325d662c5d45c23f908df838afaf5`, `sourceDirty: false`; includes zero-clipping pixel margin overhaul + automated 144-frame outline gate, dedicated Row-8 waving `edgePeek` animations across all 4 packs with left/right mirroring & dynamic on-screen badge placement, 2 FPS idle animations, configurable drag-to-edge auto-hide in Settings & context menu, `.portConflict` de-dup, badge/bubble count consistency, anti-flicker flush-docking, hover-exit & collapsed-mini bubble hiding, and reliable first-mouse dragging):
    - `Contents/MacOS/MacDevPilot` SHA-256: `6d77eb1c04c687ece180b224e9201942d1e2b3fa2b79de7adda96bf077c04361` (`arm64 + x86_64`)
    - `Contents/Helpers/DevPilotRunner` SHA-256: `84b12497b3a1a2ee77922bb9c248259c487eec9fc72319143eca70155109a369` (`arm64 + x86_64`)
    - Local DMG: `apps/mac-devpilot/build/DesktopPetRelease-20261213-polish/MacDevPilot-0.1.1-macos-universal.dmg` (SHA-256 `2e47906992a0d9d0180515f30f0da0510e5cedb605ec6f255f283bce63c912a6`, `SHA256SUMS.txt` 7/7 OK).
  - Gracefully quit prior `/Applications/MacDevPilot.app` (PID `64816`), backed up to `~/Library/Application Support/MacDevPilot/Rollback/MacDevPilot-pre-pet-polish-20261213T051136Z.app`, atomically swapped via `renamex_np`, refreshed LaunchServices, verified digests/`codesign`, and launched latest `/Applications/MacDevPilot.app` (**PID `70754`**; preferences & tmux sessions untouched).
  - Regression coverage: `generate-pet-packs.py --check` (0 outline clipping across 144 frames) + 4× visual contact-sheet inspection, `DevPilotPetKit` `12/12`, `verify-pet-companion.py` `11/11`, `test_devpilot_pet_emit.py` `27/27`.
- **Open / Physical Acceptance**: Real interactive GUI visual check of the floating desktop pet (enable via Menu Bar quick bar or Settings → 桌宠) and optional external agent hook smoke (`python3 apps/mac-devpilot/scripts/devpilot-pet-emit.py --agent orca --state working`) are ready for user acceptance.

---

## 2026-12-12 - Desktop Assistant Phase 0 merged to main

- Completed Track A Phase 0 for MacDevPilot desktop assistant (`DESKTOP-ASSISTANT-LOCAL-BOT-PLAN.md` v2.0, `.trellis/tasks/12-10-desktop-assistant-phase0/`) and fast-forwarded `bingooyong/plan-desktop-assistant-local` into local `main` (not pushed to `origin`). Detailed handoff: `docs/mac-devpilot/PHASE0-HANDOFF.md`.
- Owner sign-off (`Q-01..Q-12`) recorded in plan §6; V2 `WP6`/`WP7`/`WP11` marked cut, `WP10` scoped to `@bot` read-only input, and `WP12` deferred to Track B.
- Delivered all four Phase 0 lanes with cross-family read-only reviews (`docs/mac-devpilot/desktop-assistant-audit/phase0-review/01-gpt-critic-l2-l4.md`, `02-gemini-critic-l1.md`, **0 open High findings**):
  - **L1 (`DiagnosticRedactor`, EXP-06)**: precompiled header regexes and single-pass `[UInt8]` scanners for key/value and URL redaction; Gemini Round 2 **APPROVE** (`27/28` differential exactness vs `ddd3e63`, stricter `@` userinfo redaction on the 28th, 10 adversarial 64 KiB inputs `< 35 ms` including `dot-run` `9.79 ms` and `reverse-dns` `6.48 ms`).
  - **L2 (`ClipboardSecretScanner`, EXP-03)**: 30 precompiled possessive/byte-prefiltered rules + 348-sample synthetic corpus (`recall = 1.0000`, `FP = 0.0000`, 64 KiB worst scan `19.33 ms`). Codex GPT Round 2 left **0 High / 2 Med** (`CR-L2-006` short word exemption on `token_mode`, `CR-L2-007` letters-only OpenAI/Anthropic keys).
  - **L3 (`ClipboardImageSanitizer`, BF-001)**: strict PNG chunk walker stripping `tEXt`/`iTXt`/`zTXt`/`eXIf`/unknown ancillary chunks on both fast-path and re-encode paths, plus off-main `CIDetector` `otpauth://` QR rejection; Codex GPT **APPROVE**.
  - **L4 (`build-app.sh` / `package-release.py`, BF-R2-005 / Q-10)**: `--signing-profile adhoc|self-signed|developer-id` matrix (default `adhoc` unchanged) with trimmed `TeamIdentifier` validation; Codex GPT Round 2 **APPROVE**.
- Verification on merged branch: Core `592 tests / 54 suites` (`-warnings-as-errors --no-parallel`), `test_package_release_signing.py` `39 tests`, `verify-clipboard-sampler.py` `53 assertions`, and `build-app.sh --configuration Debug --local` (`codesign --verify --deep --strict`) all PASS.
- Open / NOT_RUN: `EXP-01` real Keychain prompt count across two GUI rebuilds remains `NOT_RUN`; `/Applications/MacDevPilot.app` was not replaced; `swift-format` was unavailable locally. Security note: Codex GPT reported an `xctest` diagnostic printed a credential-bearing shell environment variable into tool transcripts — rotate affected host env credentials (not present in git).
- Updated anti-regression contracts in `.trellis/spec/mac-devpilot/native/{clipboard,processes,release}.md`.

---

## 2026-11-28 - 0.1.1 installed; GitHub build blocked, Release remains draft

- User authorized all pending changes committed, installed App replacement and GitHub build/release. Committed all prior CRM/.workbuddy/Qoder material as9b70d78 and release metadata0.1.1/build2 as5021e82; fast-forwardedmain, pushedmain and immutabletag `mac-devpilot-v0.1.1` at5021e82e3f426ce0ebbd8c39a38e7bd02cb612d6.
- GitHub run46122485969 failed before any build step: account payments/spending limit; publish skipped. This is **not hosted CI PASS**. Exact clean tag local fallback passedCore532/50, universalRelease, signatures/helper refusal and read-onlyDMG checks. DMG SHA2560306999ce93007f6c60105a2f6c27f609bc0726c768cf64376232387e79f0c7f.
- Installed verified0.1.1/build2 at `/Applications/MacDevPilot.app`; launchedPID61411. Old App was already absent at install (`priorPIDs=[]`). Entire preferences and support files unchanged; no service/login mutations. Private rollback: `apps/mac-devpilot/build/Release-0.1.1/rollback-20261128T075142Z`. CUA access unavailable; no actual menu/browser claim.
- Created unpublished draftRelease461394849; three local fallback assets confirmed uploaded (INSTALL, DMG, AI prompt). User then questioned local-vs-Actions build source. **Local fallback publication paused; upload process exited. Do not report Release published.** Task `11-28-devpilot-release-0-1-1` remains in_progress. Need runner account availability, reconcile draft before retry (workflow refuses existingRelease), rerun unchangedtag and verify Actions-built assets before publication. No billing changes, self-hostedrunner, forcedtag or asset overwrite.
- Evidence: `apps/mac-devpilot/docs/evidence/GitHubRelease-0.1.1/verification.json`. GitHubAPI intermittently EOF/TLS failed; per-command existing localproxy127.0.0.1:7890 and PythonTLS were usable. Do not expose tokens or private snapshots. ToolDockLatest/repo private visibility unchanged.

---

## 2026-11-28 - Service ports and Chrome shortcuts

- Added configured ports and a visible HTTP(S) root address/Chrome button to DevPilot service cards. The target comes from validated health origin, preserving actual host/scheme/effective port and stripping health paths; additional expected TCP ports are display metadata. No fabricated Colima page or schema migration.
- Explicit Chrome action uses NSWorkspace and a MainActor injectable controller. Current configuration/revision and conflict checks reject stale/read-only/conflicting entries; unknown/HTTP401/403 retain manual access. Native button inherits disabled ancestors, preserving confirmation behavior. No lifecycle/trust/persistence/idle polling changes.
- Verification: **532 Core tests /50 suites**, native50-service/17-preview harness, actual programmatic Chrome button target/error/gate assertions with an injected opener, strict Swift6/format/Ruff/diff, Debug/Release universal builds, signed bundle/helper refusal PASS. Initial native window-focus failure retained; final full run passed the unchanged focus assertion. Light/dark previews visually checked.
- Evidence: `apps/mac-devpilot/docs/evidence/ServiceBrowserShortcuts/verification.json`. Final local Release: `apps/mac-devpilot/build/MacDevPilot.app` (App and Runner arm64/x86_64, ad-hoc signed). **Installed `/Applications/MacDevPilot.app` was not replaced**; observed PID856 remained running. Actual Chrome page load, real menu hit-test, VoiceOver and Intel/macOS14 hardware remain unverified. No production service actions, push or release.
- Work branch `feat/devpilot-service-browser-shortcuts`; task `11-28-service-browser-shortcuts`. Unrelated CRM/.workbuddy/.qoder dirty files preserved. Broader V2, Smart Break and idle-CPU tasks remain open.

---

## 2026-11-13 - DeepSeek Harness Start/Stop fixed and accepted

- Installed universal Release `/Applications/MacDevPilot.app`; App PID54793, dsh pane55419/listener55612. Actual Settings clicks passed Start → Cancel Stop (same PIDs) → confirmed Stop (session/3080 absent) → normal App quit/reopen → Start. Final listener ran128s and responded anonymous HEAD401. HTTP401 means auth-required, not accepted health. User explicitly authorized this live dsh acceptance; ordinary test suites remain isolated.
- Fixed hidden untrusted Start and wrong generic settings destination: menu “启动…” reveals exact stable service ID, settings exposes refresh/Start/Stop, drafts/trust remain guarded. Confirmation binds surface owner+proposal and cancels late preparations safely.
- Live acceptance uncovered startup proof races. Final Start now reacquires the complete proof only for narrow final observations under original pane/server/root identity and deadline; no duplicate launch, automatic cleanup or weaker Stop. Typed fixed errors and current HTTP detail remain separate. Earlier failed rounds are retained in the acceptance report.
- Validation: full Core 516/49; additional native finite-owned-child 4/1; real isolated lifecycle; native 50-service/15-preview; Debug/Release × both architectures; strict Swift-format/Ruff/diff/context and independent review PASS. Native exit check observed ESRCH, not readable SZOMB. Real menu hit-test/Intel/macOS14/VoiceOver not re-proven; settings actual clicks are separate from programmatic synthetic SwiftUI actions.
- Evidence: `apps/mac-devpilot/docs/evidence/DshLifecycle/verification.json`. DMG `apps/mac-devpilot/build/DshLifecycleFinal-20261113/MacDevPilot-0.1.0-macos-universal.dmg`, SHA256 `ba96a4536fd7c425366c81a95a756a62f2b45cdbe6e4b50402c273162deb9b55`; signed ad-hoc, not notarized, no new GitHub release/tag. Installed bundle matches verified DMG payload. `build/MacDevPilot.app` is subsequent Debug; use final DMG or private fixed Release candidate for Release.
- All preferences/config bytes unchanged; one intentional local dsh trust record added. Auto-start remains off; Colima/login untouched. Private rollback pointer: `apps/mac-devpilot/build/dsh-lifecycle-stage.txt`; preserve original App/config/preferences and intermediate builds. Task `11-13-dsh-lifecycle-acceptance` ready to archive; broader Smart Break/audit/DP tasks remain open. Git work commits and main integration are recorded in session journal.

---

## 2026-11-12 - HTTP authentication diagnostic fixed and installed

- User requested all current code committed/merged to main and reported reachable DeepSeek Harness as unhealthy. Anonymous HEAD and GET to loopback3080 both returned401; the catalog bridge discarded this diagnostic. Catalog/managed observations now preserve HTTP evidence; unhealthy401/403 display authentication/access explanations. Health policy, config trust, ownership, Start/Stop capabilities and credential-free HEAD behavior are unchanged.
- Latest installed Release App: `/Applications/MacDevPilot.app`, PID8234. Old PID85076 quit normally. Complete bundle matches verified universal DMG; all preference values and Application Support file bytes unchanged. CUA observed Settings; actual menu status item was not exposed to automation. Synthetic native401/403 cards and real owned managed204/503 forwarding passed separately. No production dsh/Colima or login controls invoked.
- Verification: **497 Core tests /48 suites**, native50-service/15-preview regression, real owned lifecycle, Debug/Release × arm64/x86_64, strict Swift-format/Ruff/context/diff, independent review and package integrity PASS. Evidence: `apps/mac-devpilot/docs/evidence/CatalogHTTPAuth/verification.json`; precise UI/hardware limits retained in the task acceptance report.
- DMG: `apps/mac-devpilot/build/CatalogHTTPAuthCandidate-20261112/MacDevPilot-0.1.0-macos-universal.dmg`, SHA256 `3d82411cded9f417cc6697cde6c7378b5bee98ce02217599b5ddc26b3e29aa0d`. Private rollback: `apps/mac-devpilot/build/CatalogHTTPAuthInstall-20261112T115927Z/rollback`. Preserve it. Local ad-hoc candidate, no new release/tag or overwrite of published0.1.0.
- All feature work is ready for main integration; commit/merge outcome is recorded in the Trellis session journal. Existing local devpilot/ports branches are already ancestors of main. Historical sensitive-data audit artifacts were separately committed as `c6884a3`; this is not a new audit. Smart Break and audit tasks retain their own open acceptance scope; archive only the completed HTTP diagnostic fix.

---

## 2026-11-12 - Latest Smart Break candidate installed and running

- User explicitly requested installation and launch. Installed the verified Smart Break Release DMG at `/Applications/MacDevPilot.app`; App running PID85076. No old App process was running during replacement. Source snapshot matches current feature code; later commit4b05d67 changes specs only.
- Actual CUA observed the installed App's Settings → Smart Break page: disabled, work60min, break1min, warning10s. Full preferences and Application Support file bytes are unchanged. No service/login controls were invoked. This was an authorized user launch, not use of the installed App as a test fixture.
- Evidence: `apps/mac-devpilot/docs/evidence/SmartBreak/installation.json`. Private rollback of App, preferences and Application Support: `apps/mac-devpilot/build/SmartBreakInstall-20261112T112725Z/rollback`. Full installed bundle matches candidate DMG; signature and both architectures verified. Hardware acceptance gaps remain open; task stays in_progress.

---

## 2026-11-12 - Smart Break integrated; local candidate delivered

- Branch `feat/smart-break`; active task `.trellis/tasks/11-12-smart-break` remains **in_progress** for hardware acceptance. WP0–WP5 and local WP6 checks are implemented in the existing DevPilot App. PRD, SDD, UI, API research and SB-001–020 report live in that task; usage is `apps/mac-devpilot/docs/SMART-BREAK.md`.
- Default disabled. Configurable work/break/warning, full-screen rest with emergency Escape, manual pause/meeting/snooze, primary-only default/all-screen opt-in, local bounded history. Public camera metadata, NSWorkspace rules, online mirror checks, standard fullscreen, idle/sleep/session signals. Mirror always suppresses; external extension alone does not. No global screen-sharing/DND/precise lock claim; no new runtime/helper, capture or permission request. Icon-only menu retained with pause badge.
- Verified: **494 Core tests /47 suites**, **33 native assertions plus real App termination cleanup**, final Debug/Release × arm64/x86_64, existing50-service settings regression, Swift-format/Ruff/plist/diff/context checks. Full-duration run passed36 assertions: actual60.22s/180.81s production timers automatically closed native windows and wrote matching completion history; clear sensors were injected. Separate final termination probe had a real system monitor,13 observations and1 active window immediately before App exit; all were synchronously cleared.
- Actual CUA on isolated settings verified enable,60min/3min presets, meeting15, resume grace and disable. Fixture Command-Q did not work because it lacks a standard menu; close AX timed out, neither counted as exit proof. Native noninteractive App termination is the exit evidence. Owned screenshots and sanitized metadata: `apps/mac-devpilot/docs/evidence/SmartBreak/`; raw logs remain ignored under build.
- Candidate: `apps/mac-devpilot/build/SmartBreakCandidate-20261112/MacDevPilot-0.1.0-macos-universal.dmg`, SHA256 `2d0ac308df8a5191d05e5b535eae2e26b90ea5f9e9c94bcdebc9f37ae42a67f2`. Ad-hoc universal Release, not notarized; package/signature/helper/read-only mount/payload checks PASS. Development version0.1.0 is not a replacement for published0.1.0. Five docs/example assets include Smart Break guide. Current `build/MacDevPilot.app` is the later Debug build; use the candidate DMG for Release.
- **NOT RUN physical gates:** camera-use transitions, actual meeting/fullscreen changes, physical mirroring/extended/multiple displays/hotplug, sleep/wake, Intel/macOS14. Production menu hit-test/restart and long-term resource measurement also pending. Do not archive or claim full acceptance. See task `acceptance.md` for exact scopes/retest steps.
- No installation, remote push/publication, production Colima/DeepSeek Harness or login changes. Preserve the unrelated untracked `.trellis/tasks/11-12-github-secret-audit/`; it is excluded from this feature. All test Apps are temporary isolated fixtures; never use the installed user App for verification.

---

## 2026-11-12 - Merged main and published Mac DevPilot 0.1.0

- User authorized merge, push and GitHub release, and approved Trellis release task. Committed prior Ports/icon/catalog work as `3d06e6c` and independent release infrastructure as `443fd12`; fast-forwarded main and pushed. Annotated immutable tag `mac-devpilot-v0.1.0` points to `443fd12894fcea073e2ac4c8c0f536d2139f4448`. Subsequent main changes are release evidence/bookkeeping only.
- Published release: https://github.com/bingooyong/oh-my-tools/releases/tag/mac-devpilot-v0.1.0 . Seven assets include 8.9 MiB universal DMG, AI configuration prompt, INSTALL/SERVICE-CATALOG, disabled YAML, provenance and checksums. All seven GitHub server digests and downloaded files matched local artifacts. DMG SHA256 `aa5a269492d45ba8fac7ff14a206b7f11a1e7013d64a10ef03181dd33a11934d`.
- GitHub Actions Release/native/web-rust runs 43165362827/43165363040/43165363067 could not start any steps because account billing/spending limit rejected jobs. No hosted CI PASS claim, billing change or self-hosted runner registration. Built locally from clean exact tag, re-ran Core 462/44, universal Release, signature/helper/DMG/hash checks. First Core run had one old Dashboard scheduling-sensitive timeout; unchanged targeted and full reruns passed. Root cause unproven, retained all results.
- Release infrastructure: `.github/workflows/mac-devpilot-release.yml`, `apps/mac-devpilot/scripts/package-release.py`, `apps/mac-devpilot/docs/RELEASE.md`; native CI now explicitly provisions tmux/node. Explicit payload, read-only mount, clean/tag/version guards, draft-before-publication, no overwrite, independent tag prefix. Original ToolDock `v*` workflow unchanged; Latest remains ToolDock v0.1.1. Repository remains private. Ad-hoc signature; no Developer ID/notarization.
- Evidence: `apps/mac-devpilot/docs/evidence/GitHubRelease-0.1.0/verification.json`; prior local installed App remains untouched by publishing. No service mutations. Broader DP tasks keep their own outstanding contracts.

---

## 2026-11-12 - Generic service catalog and shareable DMG delivered

- User's service architecture, naming and distribution requests are implemented and delivered. Settings is General / Services / Ports; YAML drives every service entry, typed editor and menu card. Display name **DeepSeek Harness** with stable ID `dsh.web`; icon-only menu label retained. Compiled Colima/tmux dispatch, generic owned tmux Start/confirmed Stop and exact legacy dsh compatibility are active. The legacy Dashboard is only an internal Ports/dsh bridge, not the production UI model.
- Installed App: **`/Applications/MacDevPilot.app`**, display name DevPilot, running PID **49306** after normal exit of PID84541. Accessory/menu-bar-only, no Dock icon; reopening from Applications shows Settings. Complete bundle hashes/signature match the DMG. Full preference domain `com.bingooyong.mac-devpilot` and all support/config/runtime file bytes and modes remained unchanged; service auto-start stays false. No live Colima/dsh/3080 lifecycle action or login registration was invoked.
- Shareable DMG: `/Users/example/Downloads/DevPilot-0.1.0-20261112T020926Z/MacDevPilot-0.1.0-macos-universal.dmg`. SHA256 `a1bf6f23b00369d7ce4778312fe6d7b3572c6b1ea9b5ca88898b9f315c88a0c1`. Same Downloads directory contains standalone AI prompt, INSTALL, SERVICE-CATALOG, disabled example YAML and SHA256SUMS. DMG includes only these docs, App and Applications symlink; no user config/trust/logs/rollback. Local ad-hoc, not Apple-notarized or externally published.
- Private rollback: `/Users/example/Code/01Code/github.com/bingooyong/oh-my-tools/apps/mac-devpilot/build/ServiceCatalog-20261112T020926Z/rollback` (0700; preferences0600), with full prior App and config/runtime/preferences snapshots. Do not use the installed user App as a future test fixture.
- Evidence: `apps/mac-devpilot/docs/evidence/ServiceCatalog/verification.json`: **462 tests / 44 suites**, final Debug/Release × arm64/x86_64, Swift-format/Ruff/ShellCheck/diff, production codec examples, real isolated Node/Python lifecycle, 50-service settings harness, Ports catalog conflict projection/navigation, bundle/helper and read-only DMG mount/signature/hash verification PASS. Initial final Release failed due disk full; removed only old regenerable project build caches, then passed.
- Actual CUA saw native Services search/edit/draft switching, masking and menu-content Stop confirmation with Cancel focus. Fixture expired before CUA Escape; no new real MenuBarExtra hit-test or CUA keyboard completion claim. Programmatic native keyboard/confirm/cancel passed. VoiceOver speech remains deferred by user; Intel/macOS14 real runtime remains unverified. Documented POSIX/log-ancestor races and lack of business-log rotation remain.
- Trellis service-catalog task is completed and archived at `.trellis/tasks/archive/2026-11/11-11-service-catalog-configuration/` with `--no-commit`. Broader original DP-05/07/08/09/10 tasks retain their own requirements; do not close them from this delivery alone. Preserve all mixed dirty changes, no commit/push.

---

## 2026-11-11 - Menu icon installed; generic service architecture requested

- D-console menu icon is now installed at `/Applications/MacDevPilot.app`, PID45787 (replaces old PID20050, exited normally via CUA Command-Q).18pt template/1×2× native resource load, universal build/signature/helper, ZIP/install hashes and full preferences equality PASS. Independent icon review PASS; no service or login/autostart changes. Evidence: `apps/mac-devpilot/docs/evidence/MenuBarIcon/verification.json`. Rollback: `apps/mac-devpilot/build/Icon-20261111T031642Z/rollback/`.
- Actual CUA observed new settings window; no live menu-bar glyph screenshot captured. Original review board remains a labeled mockup. No further icon implementation work required.
- New user request: replace dedicated “dsh启动” settings with generic Services configuration; dsh is one service; configuration drives forms/list/menu and future apps can be added without app-specific UI. Current work is architecture design, not product refactor. Existing YAML models/codecs support services[] but live maintenance UI/runtime bypass them. Reuse original DP08/DP07 planning and current safety contracts; do not claim generic Runner or config repository already implemented.

---

## 2026-11-11 - Ports local release delivered and archived

- Goal `完成 docs/mac-devpilot/PORTS-PLAN.md` is complete for the agreed local release scope. Ports implementation, 393 tests / 38 suites, Debug/Release × arm64/x86_64, real owned TERM/private-tmux integration and native menu/keyboard acceptance are verified. All current mandatory gates PASS. G09b is N/A-unsupported; force unavailable.
- User explicitly said “什么场景需要旁白播报？暂时不需要”; G16b is **DEFERRED-user**, `voiceOverVerified=false`. Do not ask again or treat VoiceOver as a delivery blocker; accessibility implementation remains. Original keyboard-navigation/VoiceOver settings restored; synthetic fixtures closed.
- New App is installed and running at **`/Applications/MacDevPilot.app`**, PID **20050**, accessory policy1. No old instance was running at installation. Exact build/install/hash/signature/dual-arch/license/helper-refusal/ZIP checks PASS; complete UserDefaults domain unchanged, service auto-start remains false, login registration unchanged. Do not use the live user App as a test fixture.
- Package: `apps/mac-devpilot/build/Ports-20261111T020619Z/MacDevPilot-0.1.0-macos-universal.zip`, SHA256 `e9a10d512c0c6898d48924763065ee9079d1994ed396dbdb996125563830aa47`. Rollback old bundle and private settings: same directory under `rollback/` (0700; settings0600). Local ad-hoc only; no commit/push/publication.
- Evidence: `apps/mac-devpilot/docs/evidence/Ports/verification.json`, `delivery.json`, `native-interaction.md/.json`. Actual native interaction includes exact PID confirmation once, cancel/Return/Tab/Escape, conflict navigation, search/details/favorites/settings and input/AX isolation.
- Ports contribution to original DP-06 is done; broader generic Runner/YAML/product tasks are still independent and unfinished. Intel/macOS14 runtime and actual login registration remain unverified. Preserve the large dirty worktree.
- Latest user steering: replace the hammer concept with a designed menu icon first. Design-only D-shaped console + `>_` proposal delivered in `docs/mac-devpilot/design/icon/` (`devpilot-icon-review.png`, 18/16pt SVG and black/white 1x/2x PNG). Actual screenshot context is explicitly a mockup. No product resource/code/build/install changed for this request; live delivered App still has the hammer until a later implementation request.
- All 11 Ports task records archived under `.trellis/tasks/archive/2026-11/` with `--no-commit`; broader original product tasks remain active. Earlier lock-screen/VoiceOver blocker entries below are historical and superseded.

---

## 2026-11-11 - Ports implementation verified; native acceptance blocked by lock screen

- Active goal: complete `docs/mac-devpilot/PORTS-PLAN.md`; branch `feat/devpilot-ports`; current Trellis task `.trellis/tasks/archive/2026-11/11-10-ports-09-acceptance` remains `in_progress`. Implementation and continuation are authorized. Preserve the dirty worktree; no commit/push or package/install/archive performed for Ports.
- Latest Core evidence is **393 tests / 38 suites**, Swift6 warnings-as-errors. Debug/Release × arm64/x86_64, bundle/helper-only smoke, strict Swift format, Ruff lint/format, ShellCheck, plist and C fixture checks pass. Aggregate: `apps/mac-devpilot/docs/evidence/Ports/verification.json`. Native synthetic checks: **9 model checks / 9 previews**, plus native button/focus/programmatic confirm/cancel. These do not prove real menu/keyboard/VoiceOver acceptance.
- G08 now PASS: actual Router → Dashboard → Controller → private tmux with default read-only policy, full two-port proof, audit before exactly one C-c, replay refusal, preserved sibling/server identity and cooperative cleanup. Generic TERM owned tests pass with explicitly synthetic test-runner ancestry because its real login ancestor is unreadable; production stays fail-closed.
- Final fixes include full-socket service submission guard, monotonic deadlines, separate submission outcome, runtime audit parent0700 validation, dynamic scan/audit settings, dsh missing-session race recheck, bounded menu heights, literal PID/port text, and conflict navigation for one/multiple occupants. Independent service boundary review resolved both P1 findings and the submitted/executed wording issue. Existing service-card controls remain independent; ordinary TERM defaults off, force unavailable, menu bar icon only.
- **G03/G04 pending; G16 blocked.** Fresh CoreGraphics probe confirms `CGSSessionScreenIsLocked=true`; CUA returned `cgWindowNotFound`. User has already been asked to unlock and reply “已解锁”; no reply yet. Do not repeat the permission request or infer unlocking from elapsed time. Actual menu confirmation, Escape/Tab/Return and VoiceOver remain required; no packaging until all mandatory gates pass. G09b is N/A-unsupported, not PASS.
- `apps/mac-devpilot/docs/evidence/Ports/native-interaction.md` records partial actual CUA observations, evidence limits and exact remaining checks. Historical `confirmed=1/cancelled=1` counters are produced by the harness's startup programmatic checks and **do not prove real menu actions**. Final interaction needs before/after counts and `confirmedPIDs`.
- Both prior synthetic fixtures are now gone. Fresh running-App lookup matched exact bundle and executable URLs; `NSRunningApplication.terminate()` normally quit the remaining UUID8883713f… instance, with `terminated=true`. Evidence: `native-fixture-cleanup.json/.txt`. No cleanup signals or force were used. Do not drive/restart/replace `/Applications/MacDevPilot.app` for testing or use real service/log/token/argv/environment fixtures.
- Resume after unlock with the command in `native-interaction.md`, complete G03/G04/G16, then only affected checks/reviews if code changes. Existing product tests/builds need not be repeated absent new changes or concerns. PORT-10 remains planning; final delivery must preserve user settings and provide rollback.

---

## 2026-11-10 - Ports implementation authorized and started

- After the reviewed plan, the user's active goal `完成 docs/mac-devpilot/PORTS-PLAN.md` authorizes implementation through mandatory gates and local delivery. Do not ask again to start.
- Branch `feat/devpilot-ports`; original dirty in-panel confirmation fix preserved. PORT-02 completed (21 tests/2 suites and independent review), PORT-08 completed (21 tests/2 suites and independent review). PORT-03 Core verified (23 tests/4 suites including40 owned scans/5000-row performance); shared runtime wiring added in ServiceDashboardModel, joint regression pending. Evidence under `apps/mac-devpilot/docs/evidence/Ports/`.
- PORT-04/05 and DP-06 audit storage are implemented and in independent review. First joint run98 tests/9 suites had one failure: temporary-directory URL shape in ProcessDetailsTests; checker fixing fixture. Root found resolver classified secondary dsh foreground listeners as unassociated; checker adding affectedPIDs and verifiedDsh footprint and regressions before general termination can start. This is NOT full module acceptance.
- Audit storage responsibility split created `.trellis/tasks/archive/2026-11/11-10-ports-06-audit` under original DP-06, dependencies02/08 only, no signals. Full DP-06 remains waiting for04/05 completion. General terminator/router, Ports UI, full acceptance/package/install still pending.
- Root added bounded owned C listener mode + `OwnedPortFixture.swift`/`PortsIntegrationTests.swift`; cleanup uses a private release file, no cleanup signals. `verify-ports-lsof.py` separately confirms real4.91 NUL/LF/TST/TQR/TQS/clean exit1 behavior with a still-living owned helper. Core test commands remain root-serial.
- Native exploratory probe under ignored `build/PortsMenuProbe` reused real ServiceMenuView/SettingsWindowController with synthetic providers and isolated defaults. CUA cannot bind an accessory app with no window (timeouts), but succeeds once the fake settings window opens. Only AX/window visibility observed; menu hit-test/keyboard/VoiceOver NOT verified. Probe auto-exits120s, no production App interaction. Later full fake harness should allow enough lifetime and show a startup control window for CUA binding.
- Follow `.trellis/tasks/archive/2026-11/11-10-devpilot-ports/research/contracts.md`. General termination defaults off, force unavailable, existing service controls independent; no production service/App tests. Root serializes builds; scoped Trellis agents own implementations and reviews.

---

## 2026-11-10 - Ports planning ready; implementation not started

- Latest user request: plan `Downloads/Oh-My-Tools-Ports-PRD-SDD-V1.0.md` with Trellis. User approved task creation/planning and explicitly chose **general process termination default read-only**, enabled in Settings then confirmed per target. Existing service-card controls remain independent; force defaults off.
- Active planning parent: `.trellis/tasks/archive/2026-11/11-10-devpilot-ports/`. Review entry: `docs/mac-devpilot/PORTS-PLAN.md`. Parent owns PORT-00 audit/PORT-01 plan; eight new children plus reused original DP-06 own stages02–10. All remain planning; do not run start until the user approves the final summary for implementation.
- Planning complete: source snapshot, local/official-platform research, prd/design/implement, separate `ui-design.md`, ADR-008, DAG, acceptance matrix and real context manifests. Independent critic verdict **OKAY**,10 task contexts validated,11-stage DAG acyclic,12 source stories/16 gates mapped. Records: task `research/plan-review.md` and `plan-validation.json`.
- Frozen contracts: existing public Codable identity/port DTOs unchanged; rich observations and explicit legacy adapter; single shared inventory; dsh side-effect-free association never uses prepareStop; service Stop routes original controller with outer proof/audit, never generic listener TERM. Single UserDefaults Data envelope with invalid-data preservation/embedded raw backup; normal TERM intent write then second fresh check and no await before signal. Read `research/contracts.md`.
- Force capability is unavailable until supported runtime/token/identity binding is proven; current SDK symbol does not prove macOS14 support. Mandatory Ports G01–G08/G09a/G10–G16 must PASS before package/install/archive; unsupported disabled force-success G09b is N/A, not a fake pass. G16 native menu/keyboard/VoiceOver cannot be waived by screenshots.
- Repo is now main with the user's prior committed MacDevPilot work. Four pre-existing dirty files (lifecycle-settings/maintenance specs, ServiceMenuView, NativeSettingsHarness) are a newer in-panel confirmation fix; preserved byte-for-byte, hashes in task research/preserved-worktree.json. Preserve them during implementation.
- No product edits, product test/build, real listener/argv scan, service action, App replacement, commit or push performed by this planning task. Read-only research ran lsof version and inspected official man/SDK/Apple source. The prior installed App was not used as a fixture or reverified.

---

## 2026-11-10 - Colima/dsh controls, settings and stable App installation delivered

- User approved creating/planning/implementing the task and continuing installation. Added Colima Start/Stop and the fixed dsh template Start/confirmed Stop; reliable retained settings window; actual SMAppService login state; persisted component visibility, per-service startup, dsh directory and skip-build options. Menu-bar label stays icon-only.
- **Live installed App PID 88072**: `/Applications/MacDevPilot.app`. Signature and executable hashes match the verified universal package. Previous PID4754 quit normally; rollback bundle `/Users/example/Code/01Code/github.com/bingooyong/oh-my-tools/apps/mac-devpilot/build/Maintenance-20261110-142126/MacDevPilot.app` remains. Future automated checks must use fake harnesses and must not drive/replace this user App.
- Delivery: `/Users/example/Code/01Code/github.com/bingooyong/oh-my-tools/apps/mac-devpilot/build/Controls-20261110-162544/MacDevPilot-0.1.0-macos-universal.zip`. Local ad-hoc only; no commit/push/publication. Installation enabled neither login registration nor service auto-start.
- Fresh verification: **196 Core tests / 20 suites**, focused100/11, Swift6 warnings-as-errors, Debug/Release×arm64/x86_64, UITest compile, strict format/Ruff/ShellCheck/plist/diff, bundle/helper/universal signatures/licenses all PASS. Machine record: `apps/mac-devpilot/docs/evidence/Lifecycle/verification.json`; independent review and8 previews beside it.
- Actual isolated accessory-App harness verifies the production settings presenter visible/key/active, close/reopen/reuse, preferences retained and actual native Stop/Cancel buttons. Cooperative `NSApp.activate()` left the window inactive; show/front then documented `activate(ignoringOtherApps:true)` fixed it. SDK deprecation is future-only; warnings stay errors. No harness-only activation fallback remains.
- dsh integration uses its own socket/directory/port and preserves a sibling session. Real host read-only probe: Colima running; dsh session/3080 present, HTTP401; **prepareStop ready**, never submitted. No real lifecycle mutation, business-log/token/patch-content reads or profile/source changes.
- Read `.trellis/spec/mac-devpilot/native/lifecycle-settings.md` and ADR-007. Launch is a finite validated tmux/env/pnpm/Node template; clears PNPM_HOME and disables dependency precheck/Corepack network. Stop is an expiring one-use exact detached-pane/UID/cwd/foreground/listener proof followed by one C-c and re-probe; no force or ownership claim. Stop-only existing standalone pnpm compatibility uses strict store layout + metadata/file stamps.
- Tool discovery includes bounded stable NVM versions and known user bins. Shared refresh publishes before completing so startup joining menu queries cannot miss state. Unknown/corrupt execution settings remain inactive; hiding components never changes service state.
- `smoke.py` now always bundle/helper-only because App launch can honor saved startup. Production menu-bar UITest is explicitly BLOCKED before launch; actual menu click/Command-comma/VoiceOver, real login registration and Intel runtime remain unverified. Failed dsh start without a provable listener is preserved and not automatically stoppable.
- Task archived with `--no-commit`. Complete generic Runner/IPC/ownership/YAML and DP-05/06/08/product gates remain pending. Preserve all unrelated dirty work.

---

## 2026-11-10 - Colima/dsh maintenance and compact native UI delivered

- User requested two usable tasks, then a CC Switch-inspired compact interface. Both scoped tasks completed: Colima default status/explicit start; external dsh session/TCP/HTTP status with safe copyable startup recipe. No dsh lifecycle takeover.
- Icon-only hammer remains. Menu uses 350pt adaptive material, icon rows, separate dsh evidence columns, collapsed details and matching Settings. Four exact SwiftUI offline previews are in `apps/mac-devpilot/docs/evidence/Maintenance/UI/`.
- Fresh evidence: **144 tests / 14 suites**, targeted 56/6, warnings-as-errors, Debug/Release × arm64/x86_64, UITests compilation, strict format, bundle/helper, universal ad-hoc signatures/licenses and independent review pass. Machine record: `apps/mac-devpilot/docs/evidence/Maintenance/verification.json`.
- Real read-only runtime result: Colima Running; dshweb and TCP3080 present; HTTP401 (needs authentication). HEAD is required: isolated GET without body progress stalled in URLSession. No real Colima/dsh lifecycle, log/token/profile reads or source modifications.
- New live App PID **4754**: `/Users/example/Code/01Code/github.com/bingooyong/oh-my-tools/apps/mac-devpilot/build/Maintenance-20261110-142126/MacDevPilot.app`. After verification, local delivery normally quit prior owned scaffold PID18603 and launched the new bundle, following the standing request to see the App in the menu bar. Old `build/MacDevPilot.app` remains intact for rollback. **Future automated checks must not replace/drive this new user App.**
- Universal ZIP: `/Users/example/Code/01Code/github.com/bingooyong/oh-my-tools/apps/mac-devpilot/build/Maintenance-20261110-142126/MacDevPilot-0.1.0-macos-universal.zip`. Local ad-hoc only, no publication.
- Read `.trellis/spec/mac-devpilot/native/maintenance.md` and `colima.md`. Dashboard uses Combine because existing Observation<Value> conflicts with @Observable macro; immediate menu reopen retries cancelled queries. Runtime grants fixed lsof path independently; HTTP has no proxies/cookies/cache/redirects/body collection and uses narrow 127.0.0.1 ATS exception.
- Native menu click/VoiceOver and Intel runtime are still unverified; offline previews and launch are not those proofs. Full DP-05/06/08 and product gates remain open. No commit/push; preserve dirty worktree.

---

## 2026-11-10 - DP-05 safe Core slice verified; lifecycle prerequisites still pending

- DP-05 remains **in_progress**, not completed or archived. Prior draft incorrectly allowed optional authorization/ownership checks; current adapter is strictly read-only and all lifecycle calls reject without executing. The bundled Runner still accepts only metadata.
- Added mandatory-peer LaunchAuthorizationBroker with live injected IdentityProviding, broker-owned digest, permanent revocation, close/expiry/reentry checks and bounded replay history. This is an in-memory Core component, **not authenticated App/Runner IPC**.
- TmuxProcessAdapter now has strict ID/name parsing, explicit socket, `-N`, `/dev/null` config, ToolLocator and External/Unknown evidence. Actual tmux 3.6a experiment proved literal TAB in `-F` becomes `_`; parser uses `|`. Standalone `;` still separates tmux commands: never forward arbitrary service argv through tmux; carry only controlled Runner request IDs.
- New repeatable experiment: `python3 apps/mac-devpilot/scripts/verify-tmux-argv.py`, 9 checks pass with unique private socket and finite helpers that exit naturally. No real services/ports/credentials or default socket touched.
- Fixed two verification regressions in child `11-10-dp05-runtime-regressions`: StreamDrainer reports completion only after DispatchIO cleanup closes FD; encoded NUL file URLs reject while literal percent filenames remain valid. Evidence includes original failures and successful final regression run.
- Fresh verification: **100 tests / 9 suites** with warnings-as-errors (`--no-parallel` isolates descriptor-count checks), four Debug/Release × arm64/x86_64 builds, bundle/helper, strict Swift format, Ruff lint/format and independent review pass. See `apps/mac-devpilot/docs/evidence/DP-05/verification.json`.
- Live icon-only user App PID **18603** still runs at `apps/mac-devpilot/build/MacDevPilot.app/Contents/MacOS/MacDevPilot`; do not replace/relaunch it during checks. Current build smoke used `appLaunched=false`.
- **Next: DP-06 and DP-08 prerequisites under ADR-003, then finish DP-05 IPC/private launch records/identity/health/log/stop/restart.** ADR-005 only separates native UI acceptance; it does not waive service ownership prerequisites. Read `.trellis/spec/mac-devpilot/native/tmux-authorization.md` and `processes.md` first.
- No commit/push/publication; preserve dirty worktree and existing unrelated web changes. DP-01 native menu/Settings/VoiceOver and Intel runtime remain pending.

---

## 2026-11-09 - DP-04 Colima adapter verified; live icon-only App preserved

- DP-04 completed and archived at `.trellis/tasks/archive/2026-11/11-09-dp-04-colima-adapter/` without commit. Colima 0.10.1 research is in its `research/colima-cli.md`; no real Colima/dsh/3080 command or lifecycle mutation was run.
- Added `ColimaAdapter.swift` and `ColimaAdapterTests.swift`: NDJSON/array fixtures, canonical raw profile IDs, complete Running status corroboration, per-profile locks, structured start/stop/restart, 120s bound, post-operation re-probe and typed failures.
- Fresh evidence: Colima focused **12/12**, Core full **72 tests / 7 suites**, Swift 6 warnings-as-errors, Swift-format strict, git diff check and Debug/Release × arm64/x86_64 builds pass. See `apps/mac-devpilot/docs/evidence/DP-04/verification.json`.
- Live icon-only App PID **18603** remains untouched at `apps/mac-devpilot/build/MacDevPilot.app/Contents/MacOS/MacDevPilot`. Do not relaunch it during future checks.
- Next implementation task is DP-05 (Runner/tmux ownership). DP-01 native menu/Settings click acceptance, DP-05/06 ownership and full product gates remain incomplete. Preserve the dirty worktree.

---

## 2026-11-09 - DP-03 verified; live icon-only App

- Latest user requirement is menu bar **icon only** because space is limited. The hammer Image is the entire status label; keep the accessibility name without restoring visible text.
- Live user App PID **18603** remains at `apps/mac-devpilot/build/MacDevPilot.app/Contents/MacOS/MacDevPilot`. It was not terminated or replaced during DP-03 verification. The earlier running ZIP is `build/MacDevPilot-0.1.0-macos-universal-icon-only-20261109-151853.zip` under the app project.
- DP-03 completed and archived at `.trellis/tasks/archive/2026-11/11-09-dp-03-process-executor/`, without commit. Added controlled tools/paths/environment/identity-bound command grants, held-child Process execution, redaction and private rolling journal.
- Fresh evidence: **60 tests / 6 suites**, warnings-as-errors; targeted executor 10 and redaction 14 pass; Debug/Release × arm64/x86_64, universal Release package, signature/helper/licenses, Swift-format/ShellCheck/Ruff/C checks pass. Independent review has no remaining actionable finding. See `apps/mac-devpilot/docs/evidence/DP-03/verification.json`.
- Final source is packaged separately at `apps/mac-devpilot/build/DP-03-20261109-155957/MacDevPilot.app`, with `MacDevPilot-0.1.0-macos-universal.zip` beside it. This new bundle passed bundle-only smoke; it was not launched, preserving the live menu bar App.
- Read `.trellis/spec/mac-devpilot/native/processes.md` before changing execution: never Foundation Process.terminate (documented subtasks), only owned positive PID + fresh identity + SIGTERM. Ignored TERM stays supervised and reports cleanupPending; incomplete pipes have bounded drain. Residual path/identity TOCTOU is documented.
- No real Colima/dsh/3080 mutation, no config persistence/service UI wiring, no new dependency, commit, push or publication. DP-01 menu/Settings click acceptance remains unverified; next implementation task is DP-04 under ADR-005. Preserve the dirty worktree.

---

## 2026-11-09 - Live App and DP-03 in progress

- User asked to compile/build/package and see the menu bar App first, then corrected the menu label to **icon only** because menu bar space is limited. Keep only the hammer SF Symbol; retain DevPilot accessibility label. Do not restore visible text.
- Release universal app built, ad-hoc signature verified, packaged and launched. Live user App PID **18603** at `apps/mac-devpilot/build/MacDevPilot.app/Contents/MacOS/MacDevPilot`; do not kill/relaunch it as part of automated tests. The previous owned PID 3329 was intentionally replaced for the requested UI change.
- Latest icon-only ZIP: `apps/mac-devpilot/build/MacDevPilot-0.1.0-macos-universal-icon-only-20261109-151853.zip`; build/package/launch evidence: `apps/mac-devpilot/docs/evidence/DP-03/icon-only-app-launch.json`. App remains a UI scaffold; service controls not wired.
- DP-03 is active and in_progress, with ToolLocator/PathResolver/CommandPolicy, ProcessExecutor and diagnostic journal source added but full tests/review still underway. Do not mark this task complete or confuse early App build with executor acceptance.
- Apple NSTask.h documents Process.terminate as including subtasks: prohibited for DP-03. Owned positive PID + fresh fingerprint + direct SIGTERM only. No real Colima/dsh/3080 mutation.

---

## 2026-11-09 - Mac DevPilot DP-02 verified

- User requested continued Trellis implementation. DP-02 completed and archived at `.trellis/tasks/archive/2026-11/11-09-dp-02-domain-contracts/`; DP-00 remains completed. No new commits, pushes or publication.
- Core now has typed domain/contracts, evidence-based state reduction, single-flight lifecycle coordination, read-only reconciliation, launch/ownership DTOs, and validated YAML/config snapshots with trust digests.
- Yams 6.2.2 is pinned to `a27b21e0c81c5bf42049b897a62aaf387e80f279` in Core and Xcode Package.resolved. Internal CYaml event preflight limits bytes/events/depth before recursive decoding; no `.build` import paths. Both dependency license notices ship in App Resources.
- Fresh verification: **29 Swift Testing tests / 3 suites**, Swift 6 warnings-as-errors, Debug/Release × arm64/x86_64, App/helper smoke, universal local ad-hoc package, and static checks pass. Evidence: `apps/mac-devpilot/docs/evidence/DP-02/verification.json` and `apps/mac-devpilot/docs/ACCEPTANCE.md`.
- Artifact: `apps/mac-devpilot/build/MacDevPilot.app`; app/helper contain both architectures, signature and bundled notices verified. The GUI remains a scaffold; no service controls or persistence are wired.
- DP-01 remains in_progress: native XCUITest compiled/launched App, accessory activation assertion passed. An app-owned MenuBarItem titled DevPilot was found with 0×0 frame; click reports not hittable (exit 65), so Settings opening remains unverified. Do not attribute this conclusively to permissions or claim full G-11. No TCC or desktop settings were changed.
- ADR-005 explicitly permits pure Core progression while UI acceptance remains pending. Next safe work: start `.trellis/tasks/11-09-dp-03-process-executor`, read its context plus `.trellis/spec/mac-devpilot/native/domain.md`, then implement 03.1 policy/tool discovery tests followed by the held-child executor.
- Xcode builds share `apps/mac-devpilot/build/SourcePackages` and use `-skipPackageUpdates`. SDK filesystem cache was stalling on this host; verifier scripts pass `SDK_STAT_CACHE_ENABLE=NO`, confirmed in Xcode's CoreBuildSystem.xcspec. Swift concurrency/warnings checks remain enabled.
- Existing Colima/dshweb/3080 were never started, stopped or signaled. Continue with fake executors and isolated test-owned resources; real business lifecycle actions still require explicit authority. Full `verify.sh all` remains BLOCKED until later DP tasks.

---

## 2026-11-09 - Mac DevPilot review and implementation start

- User approved `review and start`; work is on local branch `feat/mac-devpilot`, with no new commits or remote publication.
- DP-00 completed and archived under `.trellis/tasks/archive/2026-11/11-09-dp-00-baseline/`. Evidence: `docs/mac-devpilot/planning/baseline.md`.
- DP-01 is the active Trellis task. Native App/Core/Runner, scripts and CI are implemented under `apps/mac-devpilot/`; Core tests, Debug/Release × arm64/x86_64, bundle/helper checks, owned-App launch smoke, and local universal ad-hoc packaging passed.
- Build artifact: `apps/mac-devpilot/build/MacDevPilot.app`. Evidence and exact limitations: `apps/mac-devpilot/docs/ACCEPTANCE.md` and `docs/evidence/DP-01/verification.json` within that app project.
- DP-01 remains `in_progress` because actual menu/Settings interaction is unchecked; the automation process reports `AXIsProcessTrusted=false`. No permission prompt was requested. Do not claim full UI/VoiceOver/Dock interaction or G-01–G-12 completion.
- Continue by resolving/documenting the remaining DP-01 UI verification, then start DP-02. Service controls and config persistence are not implemented; Runner accepts only exact `--help`/`--version` and rejects launch requests.
- Existing Colima default, tmux `dshweb`, and node listener 3080 are external. No real service was started/stopped or signaled. Do not reuse the dsh helper script that kills port occupants.
- Host audit: macOS 26.6.2 arm64, Xcode 27.2, Swift 6.4.2, Colima 0.10.1, tmux 3.6a. Host pnpm 12.15.0 differs from dsh's declared 11.28.5; patch values and business logs were not read.
- Safe verification: `apps/mac-devpilot/scripts/verify.sh scaffold`. Full `all`/contract/integration/UI suites deliberately return BLOCKED until implemented. Preserve all other worktree changes.

---

## 2026-08-13 - tooldock-web 服务注册与 bingoo 服务管理

### Current Result

- 本仓库 dev server 已注册为本机常驻服务 `tooldock-web`，用 `bingoo services` 管理：
  - 端口 **51174**（避开其他项目常用的 5174/8000），地址 `http://localhost:51174/`
  - 启动命令：`apps/web` 下直接跑 `./node_modules/.bin/vite --port 51174 --strictPort --host localhost`
  - **不要**用 `pnpm --filter it-tools exec vite ...` 方式做常驻服务：pnpm 在无 TTY 下会触发 deps 检查并失败（`ERR_PNPM_ABORTED_REMOVE_MODULES_DIR_NO_TTY` / `approve-builds`），必须直接调用 vite 二进制
  - 健康检查 URL 用 `http://localhost:51174/`（`--host localhost` 绑定 IPv6，`127.0.0.1` 探不通）
- bingoo 是本机通用服务管理器（类 brew services），命令：`bingoo services start|stop|restart|list|info <name>`，`add <name> --cmd ... --workdir ... [--url ...]` 注册。配置在 `~/.config/bingoo/services/*.conf`，skill 文档在 `~/.config/opencode/skills/bingoo-services/SKILL.md`
- 本机性能排查（2026-08-13）：卡顿根因是 AI_API_Atlas 的 `.claude/hooks/check-java-compile.sh` hook 每次编辑 Java 文件同步触发 `mvn compile`，并发堆积 81 个残留进程（约 3.2GB）挤爆 swap。已全部清理，内存空闲恢复 61%，负载 73→3.9

### Resume

```bash
# 启动/停止/查看 dev server
bingoo services start tooldock-web
bingoo services stop tooldock-web
bingoo services list

# 常规开发验证
pnpm --dir apps/web typecheck
pnpm --dir apps/web exec vitest run --environment jsdom
```

Open:

- `http://localhost:51174/`

### Important Paths

- 服务配置：`~/.config/bingoo/services/tooldock-web.conf`
- 服务日志：`apps/web/_runtime/tooldock-web.log`
- bingoo 脚本：`~/.local/bin/bingoo`（bash，无第三方依赖）
- bingoo 文档：`~/.config/bingoo/README.md`

### Constraints And Remaining Checks

- 本次无代码改动（无 `apps/web` 源码修改），仅注册了本机服务；worktree 保持原样（含 2FA/converter 未提交改动）。
- ai-service(8083) 与 bms(28080) 两个 Spring Boot 服务在性能排查后已不在运行，需要时用 bingoo 重新注册拉起（本次未注册，属待办）。
- `check-java-compile.sh` hook 的并发堆积风险仍在，建议后续加锁/超时或改为异步，否则长期使用会再次卡机。

---

## 2026-08-07 - 2FA multi-account and account converter

### Current Result

- `/2fa` is implemented as a separate multi-account TOTP tool. `/otp-generator` remains unchanged.
- `/cpa-sub2api-converter` now accepts CPA auth JSON, prose followed by consecutive JSON objects, individual sub2api account objects, and full `accounts` bundles emitted by GPTSession2CPAandSub2API-style tools.
- Vue/TypeScript errors across `apps/web` were reduced to zero.
- No OMX execution mode is active at handoff time.

### Resume

```bash
pnpm --filter it-tools exec vite --port 5174 --strictPort --host 127.0.0.1
pnpm --dir apps/web typecheck
pnpm --dir apps/web exec vitest run --environment jsdom
```

Open:

- `http://127.0.0.1:5174/2fa`
- `http://127.0.0.1:5174/cpa-sub2api-converter`

### Important Paths

- `apps/web/src/tools/2fa/`: 2FA UI, parsers, storage, QR decoder, tests, and Playwright coverage.
- `apps/web/src/tools/cpa-sub2api-converter/`: browser-local account conversion and regression tests.
- `docs/handoffs/2026-08-05-2fa-multi-account.md`: task-specific history and completed implementation status.
- `docs/ai-knowledge/`: stable project memory, rules, troubleshooting, and reusable patterns.

### Validation Evidence

- `pnpm --dir apps/web typecheck`: passed with zero errors.
- `pnpm --dir apps/web exec vitest run --environment jsdom`: 53 files and 237 tests passed.
- Targeted ESLint for changed converter and type-fix files: passed.
- `pnpm --dir apps/web exec vite build`: passed; only existing third-party and chunk-size warnings remained.
- `git diff --check`: passed.
- Local converter route returned HTTP 200 on port 5174.

### Constraints And Remaining Checks

- The worktree is intentionally dirty and not committed. Preserve all current edits and review them as one feature set before committing.
- Real OAuth credentials were pasted into the conversation. They were not written to repository files or tests; the operator must rotate or revoke them outside this repository.
- Full repository lint was previously not green because of existing errors in command palette, dashboard, workflows, plugin, and converter-core-adjacent files. Touched-file lint is green; do not claim full lint is green without rerunning it.
- The 2FA Playwright spec exists but was not freshly rerun during final handoff. Run it before release.
- `localStorage` persistence is origin-scoped and plaintext. Clearing site data, changing origin, or uninstalling can remove accounts; exports also contain plaintext TOTP seeds after explicit confirmation.
- Build warnings about browser-externalized Node modules, third-party `eval`, large chunks, and two PWA files excluded from precache are pre-existing and non-blocking for this task.

### Next Safe Check

```bash
pnpm --dir apps/web exec playwright test src/tools/2fa/two-factor-authenticator.e2e.spec.ts
```

Then review `git diff`, rerun `git diff --check`, and create scoped Conventional Commits without reverting unrelated worktree changes.
