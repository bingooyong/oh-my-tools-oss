# TD-0-VERIFY evidence (2026-07-23T05:18:08.281355Z)

## Pass
| Check | Result |
| --- | --- |
| IT-Tools vendor | `apps/web` @ `d505845f918e946ec300af7b36efc107e2f66e9e` |
| GPL LICENSE + NOTICE | present |
| pnpm workspace | `pnpm-workspace.yaml` + root scripts |
| `pnpm install` | Done in 12m 20.7s, EXIT 0 |
| unit tests | vitest `run`: 33 files / 138 tests passed |
| Vite production build | `vite build` built in 56.97s (dist present) |
| Architecture docs | overview, ADRs 0001-0003, capabilities, macos-setup |
| Tauri scaffold | `apps/desktop/src-tauri` config + minimal Rust sources |

## Residual / soft fail
| Check | Result |
| --- | --- |
| `vue-tsc` / full `pnpm typecheck` | upstream residual TS errors (ascii-text-drawer, c-select demos, NoInfer) |
| `pnpm web:build` (tsc+vite) | fails on upstream vue-tsc gate; pure vite build works |
| `cargo check` / `pnpm tauri:dev` | blocked/slow on crates.io index update in this environment |
| CLI bin link | `@tauri-apps/cli@2.11.4` in pnpm store; `.bin/tauri` may need reinstall link |

## Commands log paths
- `/tmp/tooldock-ws-install2.log`
- `/tmp/tooldock-test-unit-run.log`
- `/tmp/tooldock-vite-build-only.log`
- `/tmp/tooldock-cargo-check4.log`
