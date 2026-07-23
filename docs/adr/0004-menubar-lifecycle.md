# ADR 0004: Menubar lifecycle (phase 1)

## Status
Accepted (2026-07-23)

## Decision
- macOS activation policy: `Accessory` (no Dock icon; tray is primary)
- Close window → hide, keep process + tray
- Quit only via tray Quit
- Single instance focuses existing window
- Global hotkey default: Cmd+Shift+T (SUPER+SHIFT+T)
- Optional autostart via `tauri-plugin-autostart` LaunchAgent

## Manual verification checklist
1. Launch app → tray icon appears
2. Left-click tray → toggles window
3. Close window → app remains (tray visible)
4. Cmd+Shift+T from another app → toggles ToolDock
5. Second launch → focuses existing instance
6. Quit from tray → process exits
