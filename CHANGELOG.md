# Changelog

## 0.1.1 — 2026-07-23

### Added
- macOS **universal** release build (`arm64` + `x86_64`) for Apple Silicon and Intel Macs
- `scripts/build-macos-universal.sh` and `pnpm desktop:build:universal`
- Release workflow installs both Rust Apple targets and packages a single DMG/app

### Notes
- Windows/Linux remain out of scope for the menu-bar product surface
- Signing/notarization still optional (adhoc when secrets are absent)

## 0.1.0 — 2026-07-23

### Added
- ToolDock monorepo: IT-Tools fork (`apps/web`) + Tauri 2 menubar shell (`apps/desktop`)
- Menu bar tray, hide-on-close, single-instance, autostart, global hotkey `Cmd+Shift+T`
- Tool registry baseline for MVP tools
- Alfred-style command-palette quick actions: `pwd`, `uuid`, `token`, `ts`
- Plugin SDK + example plugins, local loopback server, updater stub
- GitHub Actions CI and tag-triggered macOS release workflow

### Notes
- First public release cut; macOS packaging may be adhoc/unsigned without Apple signing secrets
- Desktop dev server defaults to port `5174`
