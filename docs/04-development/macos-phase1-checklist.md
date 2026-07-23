# Phase 1 manual macOS checklist

Run after `pnpm tauri:dev` on macOS 12+.

| ID | Step | Pass? |
| --- | --- | --- |
| P1-M1 | Tray icon visible after launch | |
| P1-M2 | Tray left-click toggles window | |
| P1-M3 | Close window hides; tray remains | |
| P1-M4 | Cmd+Shift+T toggles from other apps | |
| P1-M5 | Second launch focuses existing | |
| P1-M6 | Quit exits process | |
| P1-M7 | Autostart toggle works (settings later) | |
| P1-M8 | Quick panel / search focuses after hotkey open | |
| P1-M9 | Escape closes command palette | |
| P1-M10 | Hotkey conflict prints clear stderr if registration fails | |

## Automated coverage
| ID | Coverage |
| --- | --- |
| P1-T9 | Rust unit: tray command id map (`cargo test`) |
| P1-T10 | Vitest: quick-panel keyboard nav model |

## Residual
Manual P1-M* requires interactive GUI session. Document results under `.omx/ultragoal/evidence/TD-1-VERIFY.md`.
