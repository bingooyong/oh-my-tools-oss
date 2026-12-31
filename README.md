# oh-my-tools

English | [简体中文](README.zh-CN.md)

[![CI](https://github.com/bingooyong/oh-my-tools-oss/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/bingooyong/oh-my-tools-oss/actions/workflows/ci.yml)
[![Mac DevPilot CI](https://github.com/bingooyong/oh-my-tools-oss/actions/workflows/mac-devpilot.yml/badge.svg?branch=main)](https://github.com/bingooyong/oh-my-tools-oss/actions/workflows/mac-devpilot.yml)
[![Latest Tag](https://img.shields.io/github/v/tag/bingooyong/oh-my-tools-oss?label=tag&color=2563eb)](https://github.com/bingooyong/oh-my-tools-oss/tags)
[![macOS 14+](https://img.shields.io/badge/macOS-14%2B%20(arm64%20%7C%20x86__64)-0f172a?logo=apple)](#mac-devpilot-swiftui)
[![Swift 6](https://img.shields.io/badge/Swift-6-f05138?logo=swift&logoColor=white)](#mac-devpilot-swiftui)
[![Vue 3 + Tauri](https://img.shields.io/badge/Vue%203%20%2B%20Tauri-v2-24c8db?logo=tauri&logoColor=white)](#tooldock-tauri)
[![License: GPL-3.0](https://img.shields.io/github/license/bingooyong/oh-my-tools-oss?color=16a34a)](LICENSE)
[![GitHub Stars](https://img.shields.io/github/stars/bingooyong/oh-my-tools-oss?style=social)](https://github.com/bingooyong/oh-my-tools-oss/stargazers)

`oh-my-tools` is a monorepo containing a browser-based developer toolbox and two standalone macOS menu bar applications. Run all commands below from the repository root.

## Web Toolbox

Run everyday developer utilities—JSON formatting and conversion, Base64 encoding/decoding, UUID generation, and more—directly in your browser. Sensitive workflows such as two-factor authenticator management (`/2fa`) and CPA ↔ sub2api account format conversion (`/cpa-sub2api-converter`) are processed strictly locally in the browser.

Requires **Node.js 22** and **pnpm 12.30.1** (matching `apps/web/package.json` and the CI toolchain).

```sh
pnpm install
pnpm dev
```

Open the URL printed by Vite in your terminal. Run `pnpm web:build` to generate `apps/web/dist/`.

[Create a Web Tool](docs/04-development/create-a-tool.md) · [Upstream IT-Tools README](apps/web/README.md)

## ToolDock (Tauri)

Packages the same web toolbox into a lightweight macOS menu bar app. Click the menu bar icon or press `⌘⇧T` to toggle the window, and press `⌘K` inside the window to open the command palette (`pwd`, `uuid`, `ts`, etc.). Quick actions can be customized on the `/workflows` page.

Requires the Node.js and pnpm versions above, plus **Rust stable** and **Xcode Command Line Tools**.

```sh
pnpm install
pnpm tauri:dev
```

Tauri automatically starts the Vite dev server on `http://localhost:5174`. The release workflow builds universal macOS packages from `v*` tags.

[ToolDock macOS Universal Build Guide](docs/05-release/macos-universal.md) · [ToolDock Release Workflow](.github/workflows/release.yml)

## Mac DevPilot (SwiftUI)

A standalone native macOS menu bar application (currently version `0.1.9`) for managing Colima environments, local development services, and listening TCP ports. It also includes:

- **Clipboard History**: Automatically records newly copied text and images locally (30-day default retention for normal items), with collection pause, retention/capacity controls, local OCR, encrypted backups, and opt-in auto-clear (delay or sleep/lock) plus on-demand URL tracking-parameter cleaning.
- **Quick Command Workbench (`⇧⌘Space`)**: Spotlight/Alfred-style panel with authorized-directory file search (`/find`), built-in zero-network micro-tools (`b64`, `url`, `pwd`, `json`, `ts`, `uuid`, `hash`, `jwt`, `=`, `cleanurl`), 3-tier translation (`tr`, `yd`), deterministic workflows (`/wf`), and OpenAI-compatible gateway (`@bot`).
- **Window Management**: Loop-style quick layout picker (`⌃⌥Space`) with live preview overlay, inline `/win` commands (`/win left 1/2`, `/win right 2/3`, `/win center 80%`, `/win next`, `/win undo`), Magnet-style global hotkeys, and a 7-key minimal repeat-cycle preset (`1/2 → 1/4 → 3/4`).
- **Keep Awake**: Timed sleep-prevention pills (`15m`–`8h`, `∞`, `Until…`) powered by public IOKit assertions, optional display sleep, and event-driven low-battery auto-stop.
- **On-Device Local LLM & Clipboard AI Smart Organize**: Loopback-only offline `@bot` inference via `llama-server` or local Ollama (`127.0.0.1`, no proxy, 0-TCC), plus L0 secret triage and L1 batch organization for clipboard history with sensitive items kept off-inference.
- **Unified Shortcuts, Smart Break & Desktop Pet**: Searchable central shortcuts overview, fullscreen eye-care rest reminders (`⌘⇧P`), an optional desktop pet companion with open-source pet market, and an on-demand bundled ToolDock listener (`http://127.0.0.1:17653/`).

Building from source requires **macOS 14+**, **Xcode with Swift 6 support**, and **Python 3**.

```sh
apps/mac-devpilot/scripts/build-app.sh --configuration Debug --local
```

See the app README for local launch details and the installation guide after downloading a DMG. The native release workflow builds from `mac-devpilot-vX.Y.Z` tags.

[Install Guide](apps/mac-devpilot/docs/INSTALL.md) · [Release Process](apps/mac-devpilot/docs/RELEASE.md) · [Mac DevPilot Release Workflow](.github/workflows/mac-devpilot-release.yml)

[Overview & Architecture (zh-CN)](apps/mac-devpilot/docs/DEV-PILOT-OVERVIEW.zh-CN.md) · [App README](apps/mac-devpilot/README.md) · [Mac DevPilot Docs Index](docs/mac-devpilot/README.md)

## Releases & Verification

Mac DevPilot is currently at version `0.1.9` in source. Tags `mac-devpilot-v0.1.0` through `mac-devpilot-v0.1.8` and ToolDock tags `v0.1.0` / `v0.1.1` do not yet have published GitHub Release binaries attached in this repository: [GitHub Releases](https://github.com/bingooyong/oh-my-tools-oss/releases).

- **Web & ToolDock**: CI runs web unit tests, plugin SDK tests, and desktop Rust library tests (run locally with `pnpm test:all`). [CI Workflow](.github/workflows/ci.yml)
- **Mac DevPilot**: Dedicated CI runs Core tests, universal (`arm64` + `x86_64`) builds, and bundle verification. [Mac DevPilot CI Workflow](.github/workflows/mac-devpilot.yml)

V2 product planning, requirements, and roadmaps are archived separately; delivered scope is defined by each app's release notes and verification records: [V2 Planning Documentation](docs/Oh-My-Tools-V2.0-Documentation/README.md).

## License & Acknowledgments

This repository is licensed under the **GNU GPL v3.0**. `apps/web/` is derived from Corentin Thomasset's [IT-Tools](https://github.com/CorentinTh/it-tools) (upstream baseline commit `d505845f918e946ec300af7b36efc107e2f66e9e`). Please preserve upstream attribution and licensing on redistribution.

[LICENSE](LICENSE) · [NOTICE](NOTICE) · [Upstream Repository](https://github.com/CorentinTh/it-tools) · [Upstream Version Notes](docs/upstream-it-tools.md)
