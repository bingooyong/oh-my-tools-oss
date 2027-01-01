# Domain 1 Research: Quick Paste UX, Rich Previews & Power Ergonomics

> **Scope**: Read-only clean-room comparison of `PasteMemo-app` (GPL-3.0) vs. `MacDevPilot` (`apps/mac-devpilot`).
> **Constraint**: Zero code copied or paraphrased verbatim from `PasteMemo-app`; only feature gaps, UX flows, edge cases, performance/security lessons, and clean-room contracts are recorded.

---

## 1. Executive Summary (Top 5 High-ROI Gaps & Quick Wins)

1. **`Gap-High` | Effort `S` — Delete Undo Window (Non-Blocking Undo Toast)**
   - Deleting an entry in MacDevPilot is currently immediate and irreversible (`ClipboardPanel.swift:2081`, `ClipboardPanel.swift:3036`). PasteMemo uses a single-slot non-stacking 5-second undo window (`ClipItemDeleteUndo.swift:124`) via a floating toast reachable after quick-panel dismiss.
   - **Quick win**: Add a single-slot, in-memory undo snapshot (bounded to 1 deletion batch, cleared on sleep/shutdown/next delete, never keeping raw secret bytes past expiry) + toast pill matching `DevPilotAppearance.swift`. Does not violate disk invariants or instant-dismiss latency.

2. **`Gap-High` | Effort `S` — Rich Color Preview & Multi-Format Copy (HEX/RGB/RGBA/HSL)**
   - MacDevPilot classifies `#RGB/#RGBA/#RRGGBB/#RRGGBBAA` as `.color` (`ClipboardLibrary.swift:18-22`), yet renders it as plain text/markdown with no swatch or format conversion (`ClipboardPanel.swift:2960-2968`).
   - **Quick win**: Pure-Swift color parser (adding `rgb()`/`rgba()`/`hsl()`/`hsla()` detection + sRGB swatch + one-click copy in alternate format). Zero network, zero TCC, zero external dependency, Swift 6 `Sendable` by construction.

3. **`Gap-High` | Effort `M` — `⌘K` Contextual Command Palette (Keyboard-First Action Launcher)**
   - MacDevPilot hides secondary actions (plain-text paste/copy, transform, queue, workflow/bot handoff) inside a mouse-driven `Menu` (`ClipboardPanel.swift:2106-2156`) with `⌥⌘*` chords that are hard to discover. PasteMemo puts context-sensitive actions + single-key mnemonics inside a keyboard-navigable `⌘K` popover (`CommandPaletteView.swift:4-408`).
   - **Quick win**: Bind `⌘K` inside `ClipboardPanelController.handleKey` to an in-panel overlay (avoiding `NSPopover` child-window close lag noted as a known pitfall in `QuickPanelWindowController.swift:235-242`!) using `DevPilotAppearance.swift` tokens and preserving `animationBehavior == .none`.

4. **`Gap-High` | Effort `S–M` — Zero-TCC Quick Panel Positioning Modes**
   - MacDevPilot always opens centered on `NSScreen.main` (`ClipboardPanel.swift:181`, `ClipboardPanel.swift:253-255`). PasteMemo supports 5 modes: remembered, cursor-anchored (IME-style 4-quadrant flip), menu-bar-icon anchored, active-window center, and screen center (`QuickPanelPositioning.swift:5-22`).
   - **Quick win**: Ship 4 **zero-TCC** modes first (`screenCenter`, `remembered`, `cursor`, `menuBarIcon`) plus per-screen display ID fallback. Defer or gate `windowCenter` because it invokes Accessibility (`AXUIElementCreateApplication` + `kAXFocusedWindowAttribute`), conflicting with MacDevPilot's zero-TCC default-off boundary.

5. **`Gap-High` | Effort `M` — Pure-Swift Off-Main Code Language Detection & Highlighting (Replacing JSC)**
   - MacDevPilot detects `.code` using prefix heuristics only (`ClipboardLibrary.swift:30-46`) and renders fenced blocks with a single `palette.success` monochrome color (`ClipboardPanel.swift:3279-3285`). PasteMemo detects 30+ languages and syntax-highlights via `JavaScriptCore` (`highlight.min.js`) on the main actor (`CodeDetector.swift:8`, `HighlightEngine.swift:15-16`, `SyntaxHighlighter.swift:3-10`).
   - **Recommendation**: Do **not** embed JSC/highlight.js on the main actor. Implement a bounded, pure-Swift, detached-task tokenizer for the top developer formats (JSON, YAML, SQL, Shell, Swift, TS/JS, Python, Go, Rust, HTML/XML/CSS, Diff) capped at `ClipboardCapturePolicy.maximumTextBytes` (64 KiB).

---

## 2. Feature-by-Feature Comparison Matrix

> Tags on quantitative claims: `[实测基线]` = directly read from repo source/spec, `[推导估算]` = engineering estimate, `[待业务拍板]` = product/scope decision required.

| Feature | PasteMemo-app Evidence | MacDevPilot Evidence | Classification | Effort | Rationale |
| --- | --- | --- | --- | --- | --- |
| **`⌘K` contextual command palette** | `Sources/Views/QuickPanel/CommandPaletteView.swift:4-408`; `QuickPanelView.swift:1491-1495` | `ClipboardPanel.swift:2106-2156` (mouse `Menu` + `⌥⌘*` chords) | `Gap-High` | `M` | Huge keyboard ergonomics gain; implement as **in-panel overlay**, not `NSPopover`, to keep instant-dismiss. |
| **Slash `/` quick-filter suggestions & pills** | `QuickPanelView.swift:456-700`, `1600-1612` (IME-safe `/` trigger) | `ClipboardPanel.swift:1672-1825` (separate dropdown filter menus) | `Enhance` | `M` | Optional `/` prefix in `NSSearchField` (guarded by `!hasMarkedText`) could unify source/group/tag filtering without breaking existing AX identifiers. |
| **Multi-item selection & batch actions** | `QuickPanelView.swift:235-255`, `1858-1887`; `MainWindowView.swift:866-877` | Single-row selection only (`ClipboardPanel.swift:928`, `1027`) | `Gap-Low` | `L` | Useful for batch delete/merge/tag, but conflicts with simple `⌘1–9` + explicit-paste queue mental model unless clearly separated. |
| **Delete with undo toast** | `Sources/Engine/ClipItemDeleteUndo.swift:10-200` (5s window; comment mismatch says 8s) | Immediate delete via `model.delete(id:)` (`ClipboardPanel.swift:2081`, `3036`) | `Gap-High` | `S` | High safety ROI; single-slot undo prevents accidental loss of unpinned history items. |
| **Paste-and-destroy (`⌘⇧↩`)** | `CommandPaletteView.swift:7-11`, `169-176`; `QuickPanelView.swift:1572-1577`, `2530-2568` | Not present | `Enhance` | `S` | Great for one-shot tokens/OTPs (which still respect secret scanner rules if admitted), suppressed for pinned/favorite items. |
| **Paste + trailing newline (`⇧↩`)** | `QuickPanelView.swift:1583-1584`; `QuickPanelWindowController.swift:253` | Not present (`⇧⌘V` is plain-text paste, `ClipboardPanel.swift:879`) | `Gap-Low` | `S` | Niche ergonomic win for terminal/log entry workflows; requires explicit paste permission (see `clipboard-library.md`). |
| **Paste-and-Enter (submit)** | Not implemented (only `forceNewLine` = trailing newline) | Not present | `Reject` | `S` | High-risk unintended submission in chats/terminals/forms; violates explicit-paste safety ethos. |
| **Content-type detection (categories)** | `ClipItem.swift:15-124` (11 visible + 3 hidden/mixed); `CodeDetector.swift:9-292` (30+ langs via JSC) | `ClipboardLibrary.swift:3-49` (`text`, `link`, `code`, `color`, `image`) | `Enhance` | `M` | Expanding `.color` (`rgb/hsl`) and `.code` (JSON/XML/SQL/Shell/YAML/languages) improves filtering and preview routing without adding unused file-media types. |
| **Code syntax preview & manual lang picker** | `CodePreviewView.swift:1-78`; `HighlightEngine.swift:15-203`; `SyntaxHighlighter.swift:3-272`; `ClipPropertiesView.swift:86-119` | `ClipboardPanel.swift:3279-3285` (monochrome `palette.success` code block in Markdown parser) | `Gap-High` | `M` | Pure-Swift off-main tokenizer for core dev languages avoids JSC main-actor stall and GPL/bundle bloat. |
| **Color swatch & format converter** | `ColorConverter.swift:3-164`; `QuickPreviewPane.swift:259-310`; `ClipDetailView.swift:395-402` (`NSColorPanel`) | Only classifies hex strings (`ClipboardLibrary.swift:18-22`); no swatch preview | `Gap-High` | `S` | High delight/utility for UI devs; pure Swift, zero mutation of original record when copying alternate formats. |
| **Live WebView link preview & remote metadata** | `LinkMetadataFetcher.swift:4-248`; `WebPreviewView.swift:4-245`; `QuickPreviewPane.swift:440-476`, `689-716` | Explicitly no WebKit/network links (`ClipboardPanel.swift:3338-3340`) | `Reject` | `L` | Violates MacDevPilot's privacy/offline boundary (`clipboard.md` explicitly states "no WebKit, attachment loader or active link destinations") and risks silent HTTP exfiltration of internal/secret URLs. |
| **Static offline link preview card** | `QuickPreviewPane.swift:593-664` (host, scheme, path/query, Open in Browser `⌘O`) | Markdown preview strips links (`ClipboardPanel.swift:3339`); raw text only | `Enhance` | `S` | **Offline-only** card showing parsed scheme/host/path/query params + `URLCleanerEngine` tracking-param hint + explicit "在浏览器中打开" button. Zero network requests! |
| **File / Video / Audio previews** | `QuickPreviewPane.swift:161-215`; `VideoThumbnailView.swift:1-108`; `AudioPlayerView.swift:1-120` | Rejected at capture (`clipboard.md:10`, `public.file-url`, promised files, PDF, RTFD) | `Reject` | `L` | Contradicts MacDevPilot's capture boundary (`public.file-url` intentionally excluded). Revisit only if `[待业务拍板]` ever expands to file-URL history. |
| **Quick Look (`Space` / `⌘O` Preview.app)** | `QuickLookHelper.swift:4-136` (writes temp files to `PasteMemo-QL`) | Not present | `Gap-Low` | `S` | Low ROI while file-URLs are excluded; writing plaintext/image history to `/tmp` risks lingering unencrypted copies unless tightly scoped and cleaned. Could offer image-only zoom/fit modal instead. |
| **Zoomable image preview (pinch/actual size)** | `ZoomablePreviewImageView.swift:4-160` (`NSScrollView` 0.25x–8.0x) | Aspect-fit static `Image` (`ClipboardPanel.swift:3049-3074`) | `Enhance` | `S` | Handy for wide screenshots/UI mocks; must reuse `ClipboardImageCache` materialized `CGImage` and never clip/mutate bytes. |
| **Base64 `data:image/` URI preview** | `DataImageURI.swift:5-93`; `QuickPreviewPane.swift:485-511` | Not handled (classified as `.text`, capped at 64 KiB) | `Gap-Low` | `S` | Inline small SVGs/PNG data URIs under 64 KiB can render a safe static preview via off-main `ImageIO` decode (never SVG WebKit/script execution; strip/reject SVG scripts). |
| **Quick panel positioning modes** | `QuickPanelPositioning.swift:5-22`; `QuickPanelWindowController.swift:370-480` (5 modes + snap guides) | Hard-coded `panel.center()` (`ClipboardPanel.swift:181`, `255`) | `Gap-High` | `S–M` | Ship 4 zero-TCC modes (`screenCenter`, `remembered`, `cursor`, `menuBarIcon`) + multi-monitor safe clamping. Exclude/gate AX `windowCenter`. |
| **Panel resize persistence & snap guides** | `QuickPanelWindowController.swift:353-366`, `650-750` (`NSHapticFeedbackManager`) | Fixed 1100×740 capped to `visibleFrame` (`ClipboardPanel.swift:241`, `251`) | `Enhance` | `S` | Remembering user-resized panel dimensions (clamped to `minSize` 560×360 and active `visibleFrame`) improves multi-monitor ergonomics with zero TCC. |
| **Pinned (always-on-top) non-dismissing mode** | `QuickPanelWindowController.swift:82-104`, `617-631`; `QuickPanelView.swift:1496-1502` (`⌘T`) | Auto-dismisses on resign active/key (`ClipboardPanel.swift:115-134`, `209-219`) | `Enhance` | `M` | Nice for multi-copy reference workflows, but conflicts with instant-dismiss + exclusive `⌘1–9` focus contract unless gated behind explicit toggle and careful Carbon hotkey lifecycle. |
| **Sound effects (copy/paste/queue complete)** | `SoundManager.swift:4-149` (default off; 3 custom + 14 system sounds) | Not present | `Gap-Low` | `S` | Strictly optional, **default OFF**, zero bundled WAV bloat (use `NSSound(named:)` system sounds only). |
| **Double-tap modifier key trigger** | `DoubleTapDetector.swift:5-127` (global/local `flagsChanged`, 0.3s window) | Carbon exclusive `RegisterEventHotKey` only (`ClipboardHotKey.swift:100-196`) | `Enhance` | `S–M` | Good opt-in alternative to `⌘1` / `⌘\``; must be default OFF, respect IME/combo cancellation, and never break exclusive Carbon registration contract. |
| **Image masonry grid view** | `QuickImageGridView.swift:1-271`; `QuickPanelPositioning.swift:52-88` (sparse/medium/dense) | Single-column list with 36×36 pt thumbnails (`ClipboardPanel.swift:1968-1988`) | `Enhance` | `M` | Valuable when filtering `category == .image`. Must reuse `ClipboardImageCache` off-main ImageIO thumbnails (consider bumping thumbnail tier or adding bounded grid tier). |
| **Smart groups & `preservesItems` retention shield** | `SmartGroup.swift:4-58` (icon/color/sortOrder/`preservesItems`); `SmartGroupRetention.swift:4-20` | Flat string `group` + `tags` + `note` on `ClipboardAnnotation.swift:3-53`; pin-only retention shield | `Enhance` | `M` | Adding a lightweight group-metadata table (icon + optional `preservesItems` shield) makes group curation meaningful without full SwiftData bloat. |
| **Time-grouped list headers** | `TimeGroupHelper.swift:3-55` (pinned/today/yesterday/week/month/older); `NativeClipHistoryList.swift:10-24` | Flat list sorted by `copiedAt DESC` (`ClipboardPanel.swift:1906-1925`) | `Enhance` | `S` | Subtle sticky/inline section headers ("今天", "昨天", "近 7 天", "更早") improve scannability with minimal cost. |
| **Search match highlighting in preview** | `NativeTextView.swift:17-27` (skipped > 200K chars) | No match highlight in `ClipboardRawText` (`ClipboardPanel.swift:3174-3202`) | `Enhance` | `S` | Safe, fast (64 KiB cap!) token highlight in `NSTextView` using `palette.selection` / `palette.warning` contrast-checked colors. |
| **Sensitive content mask + `⌥` peek** | `SensitiveMask.swift:3-69` (30s auto-rehide + Option-hold peek) | Secret entries rejected at capture; L0 redacted preview in Smart Organize (`ClipboardPanel.swift:3955-3957`) | `Gap-Low` | `S` | Useful mainly for **legacy persisted rows** or manual "标记敏感" opt-in; note MacDevPilot already blocks secrets at capture via `ClipboardSecretScanner`. |
| **Anonymous telemetry (`UsageTracker`)** | `UsageTracker.swift:20-120` (default-ON daily GET ping to `stats.pastememo.lifedever.com`) | Zero telemetry; local storage usage accounting only (`ClipboardLibrary.swift:95-120`, `ClipboardSettingsView.swift:594-665`) | `Reject` | — | **Hard reject.** Violates MacDevPilot's strict zero-network/local-only privacy posture. Note MacDevPilot already has superior local `ClipboardUsage` / `ClipboardDiskUsage` accounting. |
| **Paste-as-file / Save-to-Finder folder** | `QuickPanelView.swift:2383-2467` (Finder save for text/link/image); `cmd.pasteAsFile` is localization-only (no active handler) | Not present | `Gap-Low` | `S` | Explicit "保存为文件…" action (via `NSSavePanel`, **never** silent Finder AX/AppleScript probing) avoids TCC Automation prompts. |
| **AI-ready paste (Markdown formatter)** | `AIReadyPaste.swift:4-61` (unreferenced dead helper wrapping links as `[u](u)` and >3-line text as `> `) | Full `ClipboardTextTransform` + `ClipboardOrganizerEngine` + Workbench/AI Bot handoff (`ClipboardPanel.swift:2128-2135`) | `Parity` (exceeded) | — | MacDevPilot already surpasses this with local transforms, AI Bot handoff, and Local LLM Smart Organize. |
| **Off-main image decode & instant dismiss** | `QuickPanelWindowController.swift:169-247` (optional 0.1s scale/alpha show anim; forces child `orderOut`) | `ClipboardImageDecoder` + `ClipboardImageCache` + `animationBehavior = .none` + focus-first `dismiss()` (`ClipboardPanel.swift:370-395`, `1216-1420`) | `Parity` (MacDevPilot ahead) | — | Preserve MacDevPilot's stricter contracts; do **not** adopt PasteMemo's 0.1s show animation or `NSPopover` command palette. |

---

## 3. Deep-Dive Analysis: UX, Performance & Security Tradeoffs

### 3.1 `⌘K` Contextual Command Palette
- **PasteMemo lesson**: Grouping actions into semantic sections (Paste / Inspect / Copy & Relay / Manage / Automate) with single-letter mnemonics (`CommandPaletteView.swift:120-131`) dramatically reduces mouse travel. However, PasteMemo hit two subtle bugs:
  1. SwiftUI `.popover` (`NSPopover`) dropped letter keystrokes intermittently, forcing a duplicate fallback switch in `QuickPanelView.swift:1400-1431`.
  2. Dismissing the `.popover` before closing the Quick Panel triggered a ~200 ms `NSPopover` close animation that stalled paste handback (`CommandPaletteView.swift:133-138`, `QuickPanelWindowController.swift:235-242`).
- **MacDevPilot clean-room design**:
  - Render as an **in-panel overlay** (ZStack card inside `ClipboardHistoryPanel`) instead of `NSPopover`.
  - Keep `animationBehavior = .none` and synchronous `dismiss(restoringFocus: true)` on paste/copy actions.
  - Guard against IME composition (`!hasMarkedText`) before intercepting `⌘K` or letter mnemonics.
  - Populate with existing `ClipboardHistoryAction` cases (`ClipboardPanel.swift:851-890`) plus future additions (Color format copy, Delete/Undo, Save as file).

### 3.2 Content-Type Detection & Code/Color/Link Previews
- **Code detection & highlighting**:
  - PasteMemo's `CodeDetector.swift:20-23` explicitly caps `hljs.highlightAuto` at 64 KiB because running `JavaScriptCore` on the main actor blocks for seconds on larger inputs `[实测基线]`. Even under 64 KiB, JSC adds startup memory overhead and main-thread risk (`HighlightEngine.swift:15-16`, `SyntaxHighlighter.swift:6-9`).
  - MacDevPilot already bounds all text entries to 64 KiB (`ClipboardCapturePolicy.maximumTextBytes`, `clipboard.md:11`). Running a **pure-Swift, Sendable, regex/lexer-based detector & tokenizer** on `Task.detached(priority: .userInitiated)` (matching `ClipboardMarkdownPreview.parse` at `ClipboardPanel.swift:3245-3252`) stays well under ~5–15 ms `[推导估算]` with zero JS runtime and full Swift 6 strict concurrency compliance.
  - Keep an optional manual override badge in the preview toolbar (e.g., `JSON` / `SQL` / `Swift` / `纯文本`) `[待业务拍板]`—stored in memory or an optional annotation field without mutating raw text bytes.
- **Color detection & swatch converter**:
  - Extend `ClipboardContentCategory.classify(_:)` (`ClipboardLibrary.swift:16-27`) to recognize `rgb(...)`, `rgba(...)`, `hsl(...)`, and `hsla(...)` (bounded value ranges, strict whitespace/separator parsing, zero backtracking).
  - Preview shows a large swatch with subtle hairline border (legible on all 4 themes in `ui-design-system.md`), parsed RGBA channels, and one-click copy chips for `HEX`, `RGB`, `RGBA`, `HSL`. **Never mutate the stored entry** when switching displayed format (unlike PasteMemo's `QuickPreviewPane.swift:278-281`, which destructively overwrites `item.content`!).
- **Link preview (security boundary!)**:
  - PasteMemo's `LinkMetadataFetcher.swift` and `WebPreviewView.swift` make outbound HTTP requests using a spoofed Safari UA (`LinkMetadataFetcher.swift:62`, `WebPreviewView.swift:63`) and execute JavaScript by default (`WebPreviewView.swift:145`). Even with `HEAD` probes and byte caps (`5 MB` HTML / `10 MB` image `[实测基线]`), fetching arbitrary copied URLs creates **three unacceptable risks** for MacDevPilot:
    1. Silent SSRF / internal-network probing when developers copy `http://10.x.x.x` or admin URLs.
    2. Leakage of URL query tokens/paths to third-party hosts (including `google.com/s2/favicons` fallback at `LinkMetadataFetcher.swift:187`).
    3. Re-introducing WebKit surface area into a security-hardened clipboard manager (`clipboard.md` forbids WebKit in preview).
  - **Recommended approach**: Purely **offline static link card** displaying scheme badge, host, path, query parameter count/keys (leveraging existing `URLCleanerEngine` to offer "复制净化链接"), and an explicit "在浏览器中打开" button.
- **File / Media / Quick Look previews**:
  - MacDevPilot intentionally excludes `public.file-url`, Finder icon `public.tiff` copies, promised files, PDF, and RTFD (`clipboard.md:10`). Video/audio players and `QuickLookHelper` temp files therefore have minimal utility today and should be classified `Reject` / `Gap-Low`.
  - **Caveat on Quick Look**: PasteMemo writes plaintext/images to `NSTemporaryDirectory()/PasteMemo-QL` (`QuickLookHelper.swift:100-115`) and only deletes them on toggle-off (`QuickLookHelper.swift:32-33`)—leaving unencrypted history artifacts on disk after normal dismiss or crash. Do not replicate this pattern.
- **Base64 `data:image/` URI preview**:
  - MacDevPilot's 64 KiB text cap limits `data:image/` URIs to small icons/thumbnails/inline SVGs. If added (`Gap-Low`), decode strictly off-main with `ImageIO`, cap decoded pixels, and **never** render `image/svg+xml` via WebKit or execute scripts.

### 3.3 Delete Undo
- **PasteMemo lesson**: `ClipItemDeleteUndo.swift` keeps a single `Pending` slot (no undo stack) for `5` seconds (`ClipItemDeleteUndo.swift:124` — note comments on lines 142 and `CommandPaletteView.swift:7` inaccurately claim `8s`). Preserving the original UUID ensures downstream references stay intact.
- **MacDevPilot tradeoffs**:
  - Soft-delete window (in-memory only, 5–8 s `[待业务拍板]`) keeps the DB clean? Actually, two options exist:
    1. **Deferred-commit**: hide entry immediately in UI selection, commit `repository.delete(id:)` when timer expires or on shutdown/sleep/next delete. *Con*: If process crashes before expiry, item unexpectedly reappears.
    2. **Immediate-delete + in-memory restore snapshot**: matches PasteMemo. *Con*: Must be cleared on sleep/session loss/shutdown and must re-validate retention/capacity on restore. For `.image` entries, holding the snapshot PNG in memory must respect memory caps (e.g., max 1 pending item up to 10 MiB `[实测基线]` from `clipboard.md:12`).
  - Surface via an in-panel / transient bottom pill using `DevPilotPalette` tokens + `⌘Z` hint when panel is visible; **never** block instant-dismiss on copy.

### 3.4 Quick Panel Positioning, Sizing & Snap Guides
- **Zero-TCC positioning modes**:
  - `screenCenter` (current default): zero TCC.
  - `remembered` (relative `rx`/`ry` fraction of `visibleFrame` + `NSScreenNumber`): zero TCC; handle 0-size frame guard during display reconfiguration (avoids `NaN`, a real edge case documented in `QuickPanelWindowController.swift:508-510`).
  - `cursor` (IME-style 4-quadrant anchor with gap + `visibleFrame` clamping): zero TCC (`NSEvent.mouseLocation` requires no Accessibility).
  - `menuBarIcon` (locate MacDevPilot's own `NSStatusBarWindow` frame): zero TCC.
- **TCC-gated mode**:
  - `windowCenter` calls `AXUIElementCreateApplication` (`QuickPanelPositioning.swift:158`). Because MacDevPilot enforces **zero-TCC default-off boundaries**, either omit `windowCenter` or only enable it when `CGPreflightPostEventAccess()` / AX trust is already granted (silently falling back to `activeScreen` center without prompting).
- **Resizing & snap guides**:
  - Persist user width/height clamped to `contentMinSize` (560×360, `ClipboardPanel.swift:250`) and `NSScreen.visibleFrame`. Optional haptic snap guides (`NSHapticFeedbackManager`) are zero-TCC polish.

### 3.5 Sound Effects & Double-Tap Modifier Trigger
- **Sound effects** (`Gap-Low`, Effort `S`):
  - Default **OFF**. Use macOS built-in `NSSound(named:)` names only (no bundled WAV assets, avoiding binary size bloat and audio licensing concerns). Gate behind user preference in `ClipboardSettings`.
- **Double-tap modifier trigger** (`Enhance`, Effort `S–M`):
  - PasteMemo uses `NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged)` + local monitor with a `0.3s` interval and rejects mixed modifier chords (`DoubleTapDetector.swift:43`, `65-115`).
  - Note: macOS allows `.flagsChanged` global monitoring **without** Accessibility permission in many contexts, though Input Monitoring permission prompts can vary by macOS version `[待业务拍板]`—verify empirically on macOS 14/15 before enabling. Keep **default OFF**, leave `ClipboardHotKey` (`⌘1` / `⌘\``) as the primary exclusive Carbon trigger, and ignore double-taps when Secure Event Input is active or during IME composition.
  - Note: `DoubleTapDetector` calls `Task { @MainActor in ... }` from the event monitor closure; under Swift 6 strict concurrency, extract only `modifierFlags` (`Sendable`) before hopping to `@MainActor` (do not capture non-`Sendable` `NSEvent` across isolation boundaries!).

### 3.6 Image Grid (Masonry Waterfall)
- **UX benefit**: Scanning screenshots by visual thumbnail is dramatically faster in a multi-column grid than a 36×36 pt single-column list (`ClipboardPanel.swift:1975`).
- **Performance & invariant interaction**:
  - PasteMemo uses `ImageAspectCache` (dimensions from header) + greedy shortest-column `MasonryLayout` + 4-way arrow navigation (`QuickImageGridView.swift:13-85`). Note its Retina over-sampling lesson (`QuickImageGridView.swift:180-182`): passing `width * 2` into a helper that multiplies by 2 again caused **4× bitmap memory waste**.
  - MacDevPilot's `ClipboardImageCache` currently caches `.thumbnail` at **`64 px` max** (120 entries, 4 MiB limit, `ClipboardPanel.swift:1244-1260`, `clipboard.md:36`). A 165–210 pt grid column needs **330–420 px** Retina thumbnails `[推导估算]` to look sharp!
  - Therefore, adding grid view requires a **third bounded cache tier** (e.g., `.gridThumbnail`, max 384–420 px, ~48 entries, ~24 MiB cost limit `[推导估算]`, cleared on dismiss like `.preview` or capped tighter), preserving off-main ImageIO materialization and `CGImage` cancellation semantics.
  - Keep grid toggle scoped strictly to `category == .image`, preserving existing `accessibilityIdentifier`s and `⌘1–9` shortcut ordering (row-major or explicit badge numbers).

### 3.7 Smart Groups & Retention Shield
- PasteMemo pairs group icons/colors with a `preservesItems` boolean (`SmartGroup.swift:12`, `SmartGroupRetention.swift:4-20`) so auto-cleanup and paste-and-destroy never touch curated collections.
- MacDevPilot stores `group: String` flatly inside `ClipboardAnnotation` (`ClipboardAnnotation.swift:5`), with only `isPinned` (50-item cap, `clipboard.md:27`) protecting entries from expiry/eviction.
- **Upgrade path**: Add an optional lightweight metadata structure (group name → SF Symbol + `preservesItems`) with bounded counts and explicit user confirmation when enabling `preservesItems` (so disk quota caps in `clipboard-library.md` are never silently bypassed!). Retain MacDevPilot's strict `64 MiB` / `1024 MiB` disk limits regardless of `preservesItems`.

### 3.8 Paste-as-File, AI-Ready Paste & Paste+Enter
- **Paste-as-file**: PasteMemo's `cmd.pasteAsFile` only exists in localization strings; the active path is Finder-folder save (`handlePasteTextToFolder`, `handlePasteLinkToFolder`, `handlePasteImageToFolder`, `QuickPanelView.swift:2383-2467`). For MacDevPilot, an explicit **"保存为文件…"** action via `NSSavePanel` gives the same outcome with zero Finder AppleScript/AX TCC prompts and proper extension mapping (`.json`, `.sql`, `.swift`, `.png`, `.txt`).
- **AI-ready paste**: PasteMemo's `AIReadyPaste.swift` is an **unreferenced** 61-line helper. MacDevPilot already exceeds it via `ClipboardTextTransform`, Workbench/AI Bot handoff (`ClipboardPanel.swift:2128-2135`), and Local LLM Smart Organize (`ClipboardPanel.swift:3440-3959`). No action needed.
- **Paste+newline (`⇧↩`) vs. Paste-and-Enter**: Trailing newline (`⇧↩`) is safe and low effort if routed through `ClipboardPasteDelivery` (explicit paste contract). **Auto-posting Return/Enter** after paste is **`Reject`** due to irreversible submit risk (messages, shell commands, production forms).

### 3.9 Usage Tracking / Telemetry
- PasteMemo sends a **default-ON** daily GET ping with version, language, OS, arch, and persistent UUID (`UsageTracker.swift:20-120`), even including existing onboarded users by default (`UsageTracker.swift:58-63`).
- MacDevPilot must **`Reject`** all external telemetry. It already provides **local-only** `ClipboardUsage` and `ClipboardDiskUsage` byte/count/category/source accounting (`ClipboardLibrary.swift:88-120`, `ClipboardSettingsView.swift:594-665`).

---

## 4. Clean-Room Implementation Notes & Spec Contract Interactions

Every proposed enhancement must comply with the following MacDevPilot contracts:

### 4.1 `clipboard.md`
- **Instant-dismiss & `animationBehavior == .none`**: All copy/paste actions triggered from the panel (including a future `⌘K` palette or `⌘⇧↩` paste-and-destroy) must dismiss synchronously without waiting on `NSPopover` fade-outs or pre-close SwiftUI re-renders.
- **Off-main decoding & image cache tiers**: Any new image grid or preview zoom must flow through `ClipboardImageCache` + `ClipboardImageDecoder` with UUID/digest/rendition keys and cancellation checks. Never call `NSImage(data:)` on the main actor for rows.
- **Secret guard & no raw logging**: Color parsers, code tokenizers, undo toast messages, and link cards must never log or persist raw secret values. Undo restore must respect `ClipboardCapturePolicy.permitsText` / `ClipboardSecretScanner` rules (or preserve the exact already-adopted snapshot contract).
- **Zero WebKit / no external requests**: Link previews remain offline-only (`AttributedString` link destinations stripped, matching `ClipboardPanel.swift:3339`).

### 4.2 `clipboard-library.md`
- **Explicit paste boundary**: Features that post synthetic `⌘V` (`⌘⇧↩` paste-and-destroy, `⇧↩` paste+newline, `⌘K` paste actions) **must** route through `ClipboardController.performPasteAction(...)` (`ClipboardController.swift:1532`) so Secure Input checks, original external foreground PID verification, `TISInputSource` keyboard layout resolution, and `CGPreflightPostEventAccess()` gates stay intact.
- **Annotation & transformation invariants**: Color format conversion copies alternate strings without mutating the stored `ClipboardEntry`. Code language overrides (if persisted) must stay inside `ClipboardAnnotation` within existing UTF-8 bounds (`maximumTextBytes` / `maximumEncodedBytes`) and pass `ClipboardSecretScanner`.

### 4.3 `ui-design-system.md`
- **Shared primitives**: Command palette rows, undo toast pill, color format chips, and static link cards must use `DevPilotPalette` (`midnight`, `daylight`, `pine`, `dusk`), `DevPilotTypography`, `DevPilotButtonStyle`, `DevPilotStatusBadge` (glyph + text), and `DevPilotKeycap` from `DevPilotAppearance.swift`.
- **Contrast & Accessibility**: Maintain ≥4.5:1 text contrast and ≥3:1 icon/border/focus contrast across all 4 themes. Preserve existing `accessibilityIdentifier`s (e.g., `devpilot.clipboard.search`, `devpilot.clipboard.entry.<uuid>`, `devpilot.clipboard.favoritesOnly`, `devpilot.clipboard.pinnedOnly`). Honor `reduceMotion`, `reduceTransparency`, and `increasedContrast`.
- **Swift 6 strict concurrency (`-warnings-as-errors`)**: All new parsers/detectors/tokenizers must be `Sendable` / `nonisolated` value functions; never pass `NSEvent`, `NSImage`, or `NSRunningApplication` across actor boundaries.

### 4.4 Recommended Phasing
1. **Phase 1 (Quick Wins, `S`)**: Delete Undo (single-slot 5s toast), Color Swatch + Multi-Format Copy (`HEX`/`RGB`/`RGBA`/`HSL`), Static Offline Link Card (paired with `URLCleanerEngine`), Panel Resize Persistence + 4 Zero-TCC Positioning Modes (`screenCenter`, `remembered`, `cursor`, `menuBarIcon`), Search Match Highlighting (64 KiB cap).
2. **Phase 2 (Power Ergonomics, `M`)**: In-panel `⌘K` Command Palette, Pure-Swift Off-Main Code Detector & Syntax Highlighter, `⌘⇧↩` Paste-and-Destroy, Time-Grouped List Headers, Image Masonry Grid (with bounded `.gridThumbnail` tier).
3. **Phase 3 (Opt-in / `[待业务拍板]`)**: Double-tap modifier trigger (verify macOS 14/15 Input Monitoring behavior), Smart Group icon/`preservesItems` metadata (subject to hard disk quota), Pinned non-dismissing panel mode, optional `NSSound(named:)` cues (default OFF), Explicit "保存为文件…" (`NSSavePanel`).
