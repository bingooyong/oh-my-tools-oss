# Changelog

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
