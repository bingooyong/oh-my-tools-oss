# Mac DevPilot native package

Root: `apps/mac-devpilot/`. Swift 6, macOS 14+, SwiftUI/AppKit, a local SPM Core library and bundled Runner. This package is independent of ToolDock's Vue/Tauri applications.

## Pre-Development Checklist

1. Read the active DP task's prd/design/implement and curated JSONL context.
2. Read [native contracts](contracts.md), `docs/mac-devpilot/planning/SECURITY.md` and applicable ADRs.
   For any SwiftUI or AppKit UI change, read [UI design system](ui-design-system.md) and `Apps/MacDevPilot/DevPilotAppearance.swift` first.
   Core consumers also read [domain/configuration contracts](domain.md), [process/diagnostic contracts](processes.md), [Colima adapter contracts](colima.md), [authorization/tmux contracts](tmux-authorization.md), [maintenance cards](maintenance.md) and [known-service controls/settings](lifecycle-settings.md).
3. For Ports work, read [Ports inventory contracts](ports.md). For configuration-driven Services, migration or managed tmux work, read [service catalog contracts](service-catalog.md) — including its **idle publication contract**, which governs what the two-second watcher may publish. Read `docs/mac-devpilot/planning/baseline.md` before using CLI fixtures or resolving local tool paths.
4. Freeze shared interfaces before parallel changes. One owner edits the Xcode project and Package.swift.
5. User approved local implementation with “review and start”; real service mutations still require specific authorization. Tests own their resources.

## Quality Check

- Swift 6 compiler and strict concurrency checks; no ignored concurrency diagnostics or hidden dependencies.
- Focused tests first; Debug/Release builds for arm64/x86_64 at the scaffold and delivery gates.
- Bundle must contain the expected helper, compiled AppIcon.icns/Assets.car (CFBundleIconFile/CFBundleIconName = AppIcon), and MenuBarIcon; unsupported Runner requests fail closed.
- Never use production dsh/Colima/3080 for automated lifecycle tests.
- Record actual command, UTC, platform/tool versions, exit code and evidence path. Build success does not imply native UI/Intel runtime verification.
- Product gaps remain explicit. Do not report unfinished service controls or UI as complete.

When a change affects a shared control or its palette, check both states on the actual surface in
light and dark appearances. Use the rendered sRGB contrast ratio `(Lmax + 0.05) / (Lmin + 0.05)`
with linearized relative luminance. Target at least 4.5:1 for normal enabled text and 3:1 for
essential icons, outlines and switch thumbs against their adjacent colors. Pair color with a
visible shape, glyph or position change. Verify the smallest supported width and both sides of any
layout breakpoint. A screenshot count, AX value or successful action alone cannot establish
legibility. Keep regression fixtures under version control and verify that reproducing the old
colors fails the check. See the [clipboard filter checks](clipboard.md#filter-contrast-and-layout).

For native visual changes with supplied reference states, keep the content bounds in points and
capture them at the reference pixel scale with deterministic data. Use a fresh output directory and
require the declared fixtures and their dimensions. Exercise the view's actual actions separately
in a window harness when focus, input, or confirmation ownership matters. Record differences even
when they follow from a preserved behavior or from system rendering. Keep capture-only proposals in
the harness target and retain read-only previews for proposals that lack a production action.

`verify-ui-v21.py` persists `provenance.json` and the input `capture-manifest.csv` for each
fresh capture. Bind the original and staged Swift, generated entry point, explicitly linked
static libraries, modules, resources, reference images and output files by SHA-256. Verify
input stability through capture and comparison, and retain failed receipts. A successful
capture and dimension check leaves visual approval pending. Updating the live screenshot
registry afterward must preserve the captured manifest and receipt. `--compare-only` retains
the original capture receipt.

Settings panes with their own toolbar and action footer, such as Services and Workflows, own
those regions inside the common navigation rail. Generic panes inherit the shared toolbar and
footer. The Pet pane owns its ScrollView and library scroll target. Route it directly without
an enclosing Settings ScrollView, applying the shared horizontal gutter and content insets
inside its own scroll content. Keep the shared gutter environment definition in
DevPilotAppearance.swift so standalone Pet harnesses can compile without the Settings host.
The shortcut recorder publishes its presentation from the visible row to the full Settings
surface. Keep key capture and registration in the row's recorder and show invalid chord feedback
inside the recording overlay. While the overlay is visible, the background Settings controls
are disabled and hidden from accessibility. Escape dismisses both the recording and the conflict
notice. Inline Smart Break recording only accepts key events for its hosting window and ends
when that window resigns key, restoring its registration. Recheck K03–K05, invalid chord
feedback, Escape cancellation, cross-window input and conflict rollback.

Window harnesses should locate icon-only native controls by their established accessibility
identifier. Open the Settings harness through LaunchServices and verify that it is key before
dispatching local keyboard events. Keep evidence for scripted button actions distinct from
real pointer hits and system-wide shortcut delivery.

For Clipboard work, read the [native clipboard history contract](clipboard.md). Use named boards or fakes for automated runtime verification. When replacing `/Applications/MacDevPilot.app` or investigating a feature that looks broken on the installed build, also read the local install provenance contract in [native contracts](contracts.md) section 10.

For GitHub tags, packaging and publication, read [release contracts](release.md).

For the in-app ToolDock entry and owned loopback web listener, read the
[bundled toolbox contracts](bundled-toolbox.md).

For Smart Break scheduling, versioned preference payloads/recovery, public system signals, fullscreen windows and synchronous shutdown, read [Smart Break contracts](smart-break.md). Its validation section separates real timer/active-resource exit evidence from injected signals and physical hardware acceptance.

For the standalone desktop pet companion (`DevPilotPetKit`), `.petpack` open-format validation, `radar.v1.json` multi-agent integration, 0-TCC invariants and zero-coupling host hooks, read [Desktop Pet contracts](desktop-pet.md). For the open-source Desktop Pet Market (Awesome Codex Pet, Petdex, custom HTTPS Taps, Codex v1/v2 WebP/PNG transcoding, descriptor-anchored install, `~/.codex/pets` read-only scan, and `/pet` switcher), read [Pet Market contracts](pet-market.md).

For the Alfred-style Quick Command Workbench (`⇧⌘Space` default Carbon hotkey), authorized-directory File Search, built-in zero-network micro-tools, 3-tier Translation, deterministic Workflows, and OpenAI-compatible Gateway contracts, read [Alfred Assistant contracts](alfred-assistant.md).

For native Window Management (default-off zero-TCC invariants, `WindowLayoutAXExecutor` isolation & deadlines, owner-token `AXEnhancedUserInterface` leases, public CG window matching, shared hotkey recording leases, `WindowLayoutCycleMode` & 7-key minimal preset, `replaceWindowLayoutGroup` transactions, Loop picker/preview, `/win` pre-present capture, Menu Bar live vs snapshot targeting, fail-closed JSON pre-validation, and undo reconciliation), read [Window Management contracts](window-management.md).

For Pack A Quick Tools (public-IOKit Keep Awake with event-driven low-battery protection & strict UTF-8 prefs, Clipboard auto-clear & TOCTOU boundary, on-demand raw-slice `URLCleanerEngine` with secret scanner guards, and unified `DevPilotShortcutSettings` live overview), read [Keep Awake & Quick Tools contracts](keep-awake-and-quick-tools.md).

For on-device L1 local LLM runtime, GGUF model store (`lstat` non-symlink + uid + SHA-256), loopback-only HTTP transport, `LocalInferenceGuard`, Ollama `/api/tags` model existence check, `ClipboardOrganizerEngine` L0 secret triage, zero-prefix `redactedPreview`, and `LocalLLMSettingsView` / `ClipboardSmartOrganizeView`, read [Local LLM & Clipboard Smart Organize contracts](local-llm-and-organizer.md).

For native UI design tokens, Settings layout/margin ownership, `DevPilotTypography`, `DevPilotMetrics`, iconography/badges, switch-vs-checkbox rules, copy hygiene, contrast across all 4 themes (`midnight`, `daylight`, `pine`, `dusk`), and the UI audit checklist, read [UI design system](ui-design-system.md).

For the default-OFF read-only local clipboard MCP Bridge (`ClipboardMCPServer`, `ClipboardMCPEngine`, `0o700`/`0o600` Unix socket, peer auth, 1 MiB NDJSON cap, full-field egress secret rescan, pre-count app blocklist, and copy-only config snippets), read [Local Read-Only Clipboard MCP Bridge](mcp-bridge.md).

For Pack B zero-TCC developer utilities (screen color sampler & WCAG 2.1 contrast, unified `NetworkProxySnapshot`, picker-based dynamic snippets `/snip`, hardened read-only `~/.ssh/config` launcher `/ssh`, and pure-Swift micro-tools + ToolDock deep-links `/tool`), read [Pack B — Zero-TCC Developer Essentials](pack-b-dev-essentials.md).

For the native SwitchHosts `/etc/hosts` manager (narrow `ADR-HOSTS-01` elevation exception, unified `1 MiB` / `5 MiB` / `128 KiB` caps, strict UTF-8/UTF-16 decoding with `.bin` backup, `0700`/`0600` CAS storage + immutable `0400` `original.hosts`, hardened `HostsPrivilegedWriter`, `paneOwnsChrome` `.hosts` workspace, and non-root negative security matrix), read [Native Hosts Manager](hosts-manager.md).
