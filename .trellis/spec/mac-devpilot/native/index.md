# Mac DevPilot native package

Root: `apps/mac-devpilot/`. Swift 6, macOS 14+, SwiftUI/AppKit, a local SPM Core library and bundled Runner. This package is independent of ToolDock's Vue/Tauri applications.

## Pre-Development Checklist

1. Read the active DP task's prd/design/implement and curated JSONL context.
2. Read [native contracts](contracts.md), `docs/mac-devpilot/planning/SECURITY.md` and applicable ADRs.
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

For Clipboard work, read the [native clipboard history contract](clipboard.md). Use named boards or fakes for automated runtime verification. When replacing `/Applications/MacDevPilot.app` or investigating a feature that looks broken on the installed build, also read the local install provenance contract in [native contracts](contracts.md) section 10.

For GitHub tags, packaging and publication, read [release contracts](release.md).

For Smart Break scheduling, versioned preference payloads/recovery, public system signals, fullscreen windows and synchronous shutdown, read [Smart Break contracts](smart-break.md). Its validation section separates real timer/active-resource exit evidence from injected signals and physical hardware acceptance.

For the standalone desktop pet companion (`DevPilotPetKit`), `.petpack` open-format validation, `radar.v1.json` multi-agent integration, 0-TCC invariants and zero-coupling host hooks, read [Desktop Pet contracts](desktop-pet.md). For the open-source Desktop Pet Market (Awesome Codex Pet, Petdex, custom HTTPS Taps, Codex v1/v2 WebP/PNG transcoding, descriptor-anchored install, `~/.codex/pets` read-only scan, and `/pet` switcher), read [Pet Market contracts](pet-market.md).

For the Alfred-style Quick Command Workbench (`⇧⌘Space` default Carbon hotkey), authorized-directory File Search, built-in zero-network micro-tools, 3-tier Translation, deterministic Workflows, and OpenAI-compatible Gateway contracts, read [Alfred Assistant contracts](alfred-assistant.md).
