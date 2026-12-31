# Local LLM & Clipboard Smart Organize

## 1. Scope / Trigger

Applies to:
- `DevPilotCore`: `LocalLLMModels.swift`, `LocalLLMModelStore.swift`, `LocalLLMRuntime.swift`, `LoopbackLocalGatewayTransport.swift`, `LocalInferenceGuard.swift`, `ClipboardOrganizerEngine.swift`, `Tests/DevPilotCoreTests/LocalLLMTests.swift`, and `Tests/DevPilotCoreTests/ClipboardOrganizerTests.swift`.
- `Apps/MacDevPilot`:
  - `LocalLLMPreferences.swift` (`LocalLLMPreferences`, `LocalLLMPreferencesStore`, `LocalLoopbackCredentials`)
  - `LocalLLMDownloadService.swift` (`LocalLLMDownloadError`, `LocalLLMDownloadPolicy`, `LocalLLMDownloadDelegate`, `LocalLLMDownloadService`)
  - `LocalLLMController.swift` (`RuntimeLogCollector`, `LocalLLMController`, `LocalLLMClipboardOrganizingInference`)
  - `LocalLLMSettingsView.swift` (`LocalLLMSettingsView` — pure SwiftUI view)
  - `ClipboardSmartOrganizeView` inside `ClipboardPanel.swift`.

Read [UI design system](ui-design-system.md) and `Apps/MacDevPilot/DevPilotAppearance.swift` before changing either SwiftUI view, and [native clipboard history contract](clipboard.md) / [Alfred Assistant contracts](alfred-assistant.md) for host interactions.

## 2. Signatures & Entry Points

- **`LocalLLMModelStore` (`actor`)**:
  - Storage root: `~/Library/Application Support/MacDevPilot/userData/` (`models/`, `runtime/llama-server/`), created with `0o700` permissions.
  - Key methods: `ensureDirectories()`, `importLocalGGUF(...)`, `verifyModel(id:)`, `installedModel(id:)`, `listInstalledModels()`, `deleteModel(id:)`, `resolveLlamaServerBinary(override:architecture:)`, `sha256(of:)`, `validateGGUFHeader(at:)`.
  - Curated catalog: `LocalLLMCatalogEntry.recommendedCatalog` (1.5B–3B `Q4_K_M` GGUF models with pinned lowercase 64-hex SHA-256 and HTTPS `huggingface.co` / `hf-mirror.com` URLs).
- **`LocalLLMRuntime` (`actor`)**:
  - Single-flight lease lifecycle: `acquireLease(modelID:)`, `releaseLease(_:)`, `unload()`, `startSystemHooks()`, `stopSystemHooks()`, `handleMemoryPressure()`, `handleWillTerminate()`, `evaluateWatchdogTick()`.
  - Backends: `.managedLlamaServer` (preferred when binary + installed model exist) and optional `.externalOllama` loopback fallback on `configuration.ollamaPort` (default `11434`).
  - Helpers: `llamaServerArguments(modelPath:port:contextSize:architecture:)` and `ollamaModelList(_:contains:)`.
- **`LocalLLMHealthProbing`**:
  - `isLlamaServerHealthy(port:)`, `isOllamaHealthy(port:)`, and `listOllamaModels(port:)` (implemented by `LoopbackLocalLLMHealthProber` via `http://127.0.0.1:<port>/health` and `/api/tags`, returning deduplicated trimmed model names).
- **`LoopbackLocalGatewayTransport`**:
  - Implements `GatewayTransport` for `.onDevice` plain HTTP loopback endpoints only.
- **`LocalInferenceGuard`**:
  - `validateInput(_:targetTrustClass:) -> LocalGuardedPrompt` and `sanitizeOutput(_:) -> String`.
- **`ClipboardOrganizerEngine`**:
  - Depends only on the lightweight `ClipboardOrganizingInference` protocol (`completeJSON(systemPrompt:userPrompt:) async throws -> String`) so Core stays decoupled from `LocalLLMRuntime`.
  - `organize(_:secretTransientIDs:)` / `organize(_ candidates:)` returns `ClipboardOrganizePlan` with `.sensitiveTransient`, `.keepForever`, and `.temporaryCleanup` items.
  - Deterministic L0 helper: `detectFormatTag(for:)` (`.json`, `.url`, `.stackTrace`, `.shellCommand`, `.code`, `.plainText`, `.image`).
- **UI surfaces**:
  - `LocalLLMSettingsView` (SF Symbol `cpu`, strictly uses shared `DevPilotTypography` / `DevPilotMetrics` / `DevPilotSettingsCardBox` / `DevPilotSettingsRow` / `DevPilotSettingsDivider` / `DevPilotStatusBadge` / `DevPilotButtonStyle` tokens; keeps `"导入二进制"` and `"空闲自动卸载"` non-truncated at 760px width; shows a collapsible `DisclosureGroup("查看安装日志")` with a copy-log button inside the runtime error area when `controller.runtimeInstallFullLog` is non-empty after a failed Homebrew install).
  - `ClipboardSmartOrganizeView` (in `ClipboardPanel.swift`, multi-select checkboxes allowed strictly for batch keep/delete checklists per `ui-design-system.md`).

## 3. Core Invariants & Security Contracts

### 3.1 Loopback-only HTTP & zero-proxy transport

- `GatewayURLPolicy` permits plain `http://` **only** for `.onDevice` numeric loopback (`127.0.0.1` or `[::1]`). `localhost`, `.privateGateway`, and `.publicCloud` require `https://` with TLS SNI.
- `LoopbackLocalGatewayTransport` uses `NWConnection` with `parameters.preferNoProxies = true`, verifies `requestEstablishmentReport` (`proxyEndpoint == nil`, `!usedProxy`, `remoteEndpoint == endpoint`), and rejects any `tlsServerName != nil`, non-loopback `resolvedAddresses`/`connectedAddress`, or unverified binding.
- Method/path allowlist is strictly `GET .../models` (empty body) and `POST .../chat/completions` (non-empty body, `<= GatewayLimits.maxRequestBytes`). Only `Authorization`, `Accept`, and (on `POST`) `Content-Type: application/json` headers are permitted; `Accept-Encoding: identity` and `Connection: close` are forced.
- `Info.plist` scopes `NSExceptionAllowsInsecureHTTPLoads` strictly to `127.0.0.1`.

### 3.2 Process spawning & lifecycle safety

- `SystemLocalLLMProcessSpawner` launches `llama-server` with an argument array (no shell) and `FileHandle.nullDevice` stdio.
- `llamaServerArguments` always binds `--host 127.0.0.1 --port <ephemeral> --no-webui -c <contextSize>`, appending `--ngl 99` only when `architecture.supportsMetalOffload` (`arm64`).
- `SystemLocalLLMProcessHandle.sendSignal(_:)` guards `pid > 1`.
- Homebrew runtime install in `LocalLLMController` executes literal `["install", "llama.cpp"]` against fixed `/opt/homebrew/bin/brew` or `/usr/local/bin/brew` with `HOMEBREW_NO_AUTO_UPDATE=1` and `NONINTERACTIVE=1` (shell install commands are copy-only). Output is captured via `RuntimeLogCollector` with a bounded ring/cap (max `200` lines / `32 KiB`, UTF-8-boundary-safe tail clamping), exposing `latestLine` for live status and `fullLog` (`controller.runtimeInstallFullLog`) on failure; both are cleared on success or cancel.
- Hardened model downloader (`LocalLLMDownloadService`):
  - Uses `URLSessionConfiguration.ephemeral` (no cookies, no `URLCache`, no `URLCredentialStorage`; preserves system proxy for Hugging Face / mirror).
  - Enforces HTTPS-only initial URLs and rejects non-HTTPS redirect downgrades or empty hosts via `LocalLLMDownloadPolicy.validateDownloadURL(_:)` and `validateRedirect(from:to:hopCount:)` (max `5` redirect hops).
  - Requires HTTP status `200...299` and enforces a streaming byte ceiling (`expectedSizeBytes > 0 ? expectedSizeBytes + max(64 MiB, expectedSizeBytes / 10) : 16 GiB`) in both `didWriteData` and `didFinishDownloadingTo`, aborting immediately with `.sizeLimitExceeded`.
  - Supports in-memory HTTP resume via `cancel(byProducingResumeData:)` keyed by `(entryID, resolvedURL.absoluteString)`; invalidated on success, URL/mirror switch, or security/size/HTTP-status error.
  - Always removes staged temporary files on error, cancel, or completion.
- Lazy-load & auto-unload: single-flight lease rejects concurrent `acquireLease` with `.busy`; watchdog ticks every `30s` (default) and unloads managed `llama-server` after `300s` idle using `SIGTERM` → `terminationGracePeriod` (`3s` default) → `SIGKILL`.
- Memory pressure (`DispatchSource.makeMemoryPressureSource` for `.warning`/`.critical`) and `NSApplicationWillTerminateNotification` invoke `unload()`.

### 3.3 Storage integrity (`LocalLLMModelStore`)

- Model IDs must match `[A-Za-z0-9._-]+`, length `1...128`, no `.`, `..`, or `..` substrings. Filenames must end in `.gguf`, length `<= 255`, with no `/`, `\`, or NUL bytes.
- Every managed directory (`appDir`, `userDataDirectory`, `modelsDirectory`, `runtimeDirectory`, `llamaServerDirectory`, `modelDir`) is checked via POSIX `lstat` (no symlink following): `S_IFDIR`, `st_uid == getuid()`, created with `0o700`.
- `importLocalGGUF` validates `.gguf` extension, regular file with size `> 4`, exact 4-byte `GGUF` magic header (`0x47 0x47 0x55 0x46`), and streaming 1 MiB SHA-256 checksum (rejecting mismatches with `.checksumMismatch`).
- `installedModel(id:)` uses strict POSIX `lstat` checks (NO symlink following):
  - `modelDir`: missing → `.modelNotFound(id)`; not `S_IFDIR` or `st_uid != getuid()` → `.unsafeStorage`.
  - `manifest.json`: missing → `.modelNotFound(id)`; not `S_IFREG` or `st_uid != getuid()` → `.manifestCorrupted`.
  - `<filename>.gguf`: missing, not `S_IFREG`, or `st_uid != getuid()` → `.invalidModelFile`.
  - `listInstalledModels()` stays safe against symlinked directories because it accepts entries only when `installedModel(id:)` succeeds.

### 3.4 Ollama `/api/tags` model existence check

- On the external Ollama fallback branch of `acquireLease(modelID:)`, after `isOllamaHealthy(port:)` succeeds, `LocalLLMRuntime` calls `healthProber.listOllamaModels(port: configuration.ollamaPort)` and verifies `Self.ollamaModelList(models, contains: modelID)`.
- Matching allows exact trimmed string equality OR implicit `:latest` tag equivalence on the final path component (e.g. `qwen2.5` matches `qwen2.5:latest` and vice versa; `qwen2.5:3b` does not match `qwen2.5:latest`).
- If the model is absent from `/api/tags`, `acquireLease` throws `LocalLLMRuntimeError.modelNotInstalled(modelID)` without mutating `state` or misreporting `.runtimeBinaryNotFound`.

### 3.5 `LocalInferenceGuard` & `ActionOrigin` isolation

- Rejects empty input, empty origins, and NUL bytes (`.nulByteRejected`).
- Enforces `<= 64 KiB` scan limit across segments and `<= 16 KiB` combined prompt limit.
- Runs `ClipboardSecretScanner.shared.firstMatch(in:)` on every segment before building prompt messages, throwing rule-free `.secretDetected`.
- Isolates `.clipboardFiltered` and `.fileSearch` (and any `.strict` origin) strictly to `.onDevice`; `.privateGateway`, `.publicCloud`, and `.unclassified` are blocked.
- Sanitizes all model text outputs via `GatewayTextSanitizer.sanitize(_:)` and strips `\0`.

### 3.6 `ClipboardOrganizerEngine` L0 secret triage & zero-prefix `redactedPreview`

- L0 runs before any batching or inference: scans `entry.text`, `annotation.ocrText`, `annotation.note`, `annotation.group`, and `annotation.tags`, and honors `isSecretTransient`.
- Flagged entries are returned as `.sensitiveTransient` with `usedInference = false` and are never included (neither content nor UUID) in any inference prompt. When all candidates are sensitive, inference is skipped completely (`batchCount == 0`).
- Batching enforces `maxEntriesPerBatch` (default `15`), `maxPromptBytesPerBatch` (default `12_000`), and UTF-8-safe `maxSnippetBytesPerEntry` (default `1_500`).
- Model output annotations are single-line sanitized, deduplicated, validated via `ClipboardAnnotation.validated(for:)`, and fall back to a safe annotation on failure. Model `reason` output is re-scanned by `ClipboardSecretScanner.shared.firstMatch(in:)` and replaced with `defaultReason(...)` if any secret pattern matches.
- `ClipboardSmartOrganizeView.redactedPreview(_:)` displays **zero raw characters** from `entry.text` or `entry.annotation.ocrText`:
  - Image entry: `"[图片敏感内容] ••••••（已脱敏，本地不送审）"`
  - Non-image entry: `"[敏感内容] ••••••（已脱敏，本地不送审）"`

### 3.7 Zero-TCC boundary

- Neither Local LLM nor Clipboard Smart Organize requests new macOS TCC permissions (no Accessibility, Screen Recording, Automation, or Full Disk Access). All storage lives under the app's own `Application Support` directory and all local inference stays on `127.0.0.1` / `[::1]`.

## 4. Verification & Known Follow-Ups

- Focused Core verification command:
  ```bash
  swift test --package-path apps/mac-devpilot/Packages/DevPilotCore -Xswiftc -warnings-as-errors --filter "LocalLLMTests|ClipboardOrganizerTests"
  ```
- Isolated UI/controller harness verification command:
  ```bash
  python3 apps/mac-devpilot/scripts/verify-local-llm.py
  ```
  Compiles `DevPilotAppearance.swift`, all 4 `LocalLLM*.swift` files, and the harness with Swift 6 `-strict-concurrency=complete -warnings-as-errors` (zero network). Verifies `LocalLLMPreferencesStore`, `LocalLLMDownloadPolicy` (HTTPS-only, HTTP redirect downgrade rejection, redirect hop cap > 5, streaming byte-cap calculation & rejection, resume invalidation), `RuntimeLogCollector` (bounded 200-line / 32 KiB cap, partial line flush, `latestLine` + `fullLog`), and 4-theme rendering + light/dark luminance separation at 760×640.
- Covered regressions: loopback HTTP & proxy rejection, `NWListener` loopback exchange, Ollama `/api/tags` parsing, catalog HTTPS/SHA-256 invariants, GGUF import/verify/tamper detection, `lstat` symlink rejection (`.gguf`, `manifest.json`, and model directory), managed `llama-server` resolution, `arm64` Metal args, single-flight lease, idle watchdog `SIGTERM`→`SIGKILL`, memory pressure unload, healthy Ollama missing-model `.modelNotInstalled` rejection, `:latest` implicit tag equivalence, `LocalInferenceGuard` limits/origins/sanitization, and `ClipboardOrganizerEngine` L0 secret isolation (including annotation surfaces) + reason/note secret scrubbing.
- Tracked follow-ups (separate tasks):
  - Add isolated UI harness coverage for `ClipboardSmartOrganizeView` across all 4 `DevPilotTheme` palettes.
