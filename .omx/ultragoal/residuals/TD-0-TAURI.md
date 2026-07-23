# Residual — TD-0-TAURI

## What works
- `apps/desktop` package scaffolded (`@tooldock/desktop`)
- `apps/desktop/src-tauri` Tauri 2 Cargo project (lib+main, minimal capabilities)
- `tauri.conf.json` loads `apps/web` via Vite devUrl / dist
- Root scripts: `pnpm tauri:dev`, `pnpm tauri:build`
- ADR 0003 + capability policy stub
- `@tauri-apps/cli@2.11.4` present under pnpm store

## Incomplete
- `cargo fetch` / `cargo check` blocked or very slow on `Updating crates.io index` in this environment
- CLI bin link may need clean `pnpm install` to expose `node_modules/.bin/tauri` (native binding path)
- Full `pnpm tauri:dev` GUI not verified yet

## Blocker type
platform/network (crates.io index)

## Next safe action
1. Ensure network to crates.io, then: `cd apps/desktop/src-tauri && cargo check`
2. `pnpm install` to link `@tauri-apps/cli` bin
3. `pnpm tauri:dev` on macOS with Xcode CLT

## Update 2026-07-23 (resume)
- `cargo check` Finished ok (~2m40s)
- `cargo test --lib` 1 passed (tray command map)
- Full `pnpm tauri:dev` GUI still residual with TD-1-MANUAL
