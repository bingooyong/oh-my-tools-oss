# MacDevPilot Open-Source Desktop Pet Market & Codex v1/v2 Extensibility Contracts

Scope: `apps/mac-devpilot/Packages/DevPilotPetKit/` (`DevPilotPetCore`, `DevPilotPetUI`) and App-layer `PetMarketController.swift` / `PetSettingsView.swift` / `/pet` Quick Command hook.

## 1. Architecture & Zero-Network Module Boundary

- **`DevPilotPetKit` stays 100% zero-network**: No `URLSession` or socket code may live inside `Packages/DevPilotPetKit/Sources/`. All pure models, catalog parsers, URL/IP policies, ImageIO transcoding, descriptor-safe installation, and read-only `~/.codex/pets` discovery live in `DevPilotPetCore`.
- **Isolated App-layer network client (`PetMarketController.swift`)**:
  - Zero network requests on initialization, disabled startup, background operation, Settings view construction on default tab, or shutdown (`PET-MKT-H2` / `PET-MKT-H3`).
  - Network activity occurs ONLY on explicit user intent (opening the「宠物市场」tab, clicking Refresh, clicking Preview, or clicking Download & Install).
  - Synchronous `shutdown()` cancels catalog, thumbnail, and install tasks immediately.
  - Still subject to the static 0-TCC scan (`CGEvent.tapCreate`, `AXUIElement`, `CGWindowListCreateImage`, `addGlobalMonitorForEvents`, `NSAppleScript` forbidden across all Pet files).

## 2. Pluggable Market Registries (`PetRegistrySource` / Tap Model)

Built-in read-only public sources:
1. **Awesome Codex Pet** (`awesome-codex-pet`): `https://raw.githubusercontent.com/legeling/awesome-codex-pet/main/pets.json` (bilingual `zh`/`en`, curated ~388 pets, lightweight ~150 KiB previews on `codexpet.top`, allowlisted hosts `["raw.githubusercontent.com", "codexpet.top"]`).
2. **Petdex** (`petdex`): `https://assets.petdex.dev/manifests/petdex-v1.json` (5,400+ community pets, on-demand preview to avoid bulk bandwidth, allowlisted hosts `["assets.petdex.dev", "petdex.dev"]`).
3. **Custom HTTPS Taps** (`PetMarketRegistryStore`, `UserDefaults` key `devpilot.pet.registries.v1`): supports Awesome Codex Pet array, Petdex `{ pets: [...] }`, and custom `{ schemaVersion: 1, pets: [...] }` schemas; fail-closed corrupt-storage recovery preserves raw bytes until explicit reset.

## 3. Security & Decompression-Bomb Contracts

- **SSRF & Peer Verification (`PET-MKT-C1`)**:
  - HTTPS only; rejects userinfo, `localhost`, `*.local`, `*.internal`, `.home.arpa`, single-label hosts, IPv4/IPv6 literals (including hex/decimal forms), and hosts outside source allowlist.
  - Per-hop redirect validation capped at 2 hops.
  - Ephemeral `URLSessionConfiguration` (no cookies, no credentials, no URLCache) while preserving macOS system proxy (`HTTPEnable`/`HTTPSProxy`) for developer environments.
  - `URLSessionPetMarketFetcher.verifyPeerMetrics` fails closed on empty transaction metrics, missing `remoteAddress` on direct connections, or non-public direct peer IPs (rejects RFC1918, loopback, link-local, CGNAT, ULA, IPv4-mapped private IPv6).
  - Hard streaming byte ceilings: catalog `<= 6 MiB`, spritesheet `<= 12 MiB`, preview `<= 1 MiB`, `pet.json` `<= 64 KiB`.
- **Image Preflight & Pure Pixel Re-encoding (`PET-MKT-C2`)**:
  - `CodexPetAdapter.preflightImage` reads `CGImageSourceCopyPropertiesAtIndex` with caching disabled BEFORE allocating pixels (`<= 4096×4096`, `<= 8 MP`, `<= 32 MiB` RGBA budget, `<= 16-bit`, bounded frame count).
  - Codex v1 (`8×9`, `1536×1872`) and v2 (`8×11`, `1536×2288`) spritesheets are cropped to the 9 standard rows (`8×9`) and downscaled by exact 4:1 divisor (`192×208 → 48×52`) into a `384×468` RGBA PNG + `48×52` `preview.png`, then stripped via `PetPackValidator.inspectPNG(..., stripAncillaryChunks: true)` so every installed pack fits within existing `PetPackValidator` bounds (`<= 512×512`, cell `<= 64×64`, `<= 256` cells, zero text/EXIF/XMP/script chunks).
  - `PetSpriteLayer.loadSpritesheet(data:)` also preflights dimensions (`<= 512×512`, single frame) before decoding.
- **Descriptor-Anchored Installation & Q-11 Read-Only Codex Scan (`PET-MKT-C3` / `PET-MKT-H1`)**:
  - `PetPackImporter` opens `Pets/` with `O_RDONLY | O_DIRECTORY | O_NOFOLLOW`, stages under `.staging-<uuid>` via `mkdirat`/`openat(..., O_CREAT | O_EXCL | O_NOFOLLOW, 0o600)`, rejects built-in ID collisions (`devpilot.*`), requires `allowReplace == true` + matching `expectedExistingDigest` (SHA-256 of existing `sprites.png`) for replacements, verifies `st_dev/st_ino/st_uid` immediately before and after `renameatx_np(RENAME_SWAP)` (rolling back on mismatch), and validates the committed directory directly through the open `committedFD` without reopening by path.
  - `scanLocalCodexPets` and `importLocalCodexPet` scan `~/.codex/pets` strictly read-only via `openat(..., O_NOFOLLOW)`, rejecting symlinks/hardlinks/path traversal and never writing under `~/.codex/`.

## 4. Display Geometry, Pagination & Quick Command Integration

- **Normalized Display Footprint & Filter (`PET-MKT-V1` / `PET-MKT-V2`)**:
  - Classic `<= 32px` packs keep exact integer `cell * scale + 8` and `.nearest` filtering.
  - Transcoded `> 32px` packs (`48×52`) normalize height to `32pt * scale` (`97×104 pt` at `3×`) with `.linear` filtering; `PetPanelController.stageGeometry` computes a single consistent expanded/collapsed/sliver/badge geometry where the expanded frame is a strict superset of the collapsed visible sliver across scales 2–4 and both edges.
- **Bounded Market Browsing (`PET-MKT-V3` / `PET-MKT-V4`)**:
  - Filter before 24-item pagination; thumbnail downloads capped at 4 concurrent tasks, deduplicated by URL, LRU-capped at 48 images in memory with `0700`/`0600` disk cache, cancelled on tab/source/search/page change.
- **Quick Command Workbench (`/pet`)**:
  - Typing `/pet` or `/pet <query>` in the `⇧⌘Space` workbench lists installed pets (hit `↩` to switch & enable immediately) plus a direct shortcut to open the Pet Market tab.

## 5. Verification Gates

- `swift test --package-path apps/mac-devpilot/Packages/DevPilotPetKit -Xswiftc -warnings-as-errors` (17 tests / 2 suites)
- `python3 apps/mac-devpilot/scripts/verify-pet-companion.py` (12 assertions + 0-TCC static scan)
- `python3 apps/mac-devpilot/scripts/verify-pet-market.py` (7 assertions + 3 tab screenshots)
- Cross-family audit record: `docs/mac-devpilot/desktop-assistant-audit/pet-market-review-01-codex.md`
