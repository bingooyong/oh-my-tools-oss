# TD-1-VERIFY evidence (2026-07-23T06:28:12.356Z)

## Automated
| Check | Result |
| --- | --- |
| `cargo test --lib` (tray command map P1-T9) | 1 passed — `/tmp/tooldock-cargo-test-phase1.log` |
| `cargo check` (prior) | Finished ok — `/tmp/tooldock-cargo-check6.log` / resume |
| Vitest keyboard nav (P1-T10) | `src/modules/quick-panel/keyboard-nav.test.ts` passed in full suite |
| Shell sources | `apps/desktop/src-tauri/src/lib.rs` tray/menu/hotkey/single-instance/autostart/hide-on-close |
| Capabilities | minimal: core:default, tray, window, shell:allow-open |
| Focus search bridge | emit `tooldock-focus-search` + `window` CustomEvent `tooldock:focus-search` |
| Hotkey conflict UX | register error → stderr message (P1-T7) |
| Docs | ADR 0004, `docs/04-development/macos-phase1-checklist.md` |

## Manual residual (GUI session required)
| ID | Status |
| --- | --- |
| P1-M1…P1-M10 tray/hotkey/single-instance/autostart | **residual** — needs interactive `pnpm tauri:dev` on macOS |

Residual file: `.omx/ultragoal/residuals/TD-1-MANUAL.md`
