# macOS development setup (Phase 0 web)

## Prerequisites

- Node.js ≥ 18.18 (see `.nvmrc`)
- Standalone **pnpm ≥ 9.11** recommended. Prefer a real pnpm binary over Corepack shims if Corepack hangs.
  - Example: install from pnpm releases and ensure it is on `PATH`.
- Later for Tauri: Xcode CLT, Rust toolchain.

## Install

```bash
cd /path/to/oh-my-tools
pnpm install
```

If Corepack intercepts `pnpm` and hangs, use a standalone pnpm binary (not `corepack pnpm`) or remove any enforced Corepack download prompt.

## Web commands

```bash
pnpm dev          # Vite dev server for apps/web
pnpm test:unit    # Vitest
pnpm typecheck    # vue-tsc
pnpm web:build    # production build
```

## Notes

- Phase 0 does not require Tauri or code signing.
- Do not commit secrets or Apple certificates.

## Desktop (Tauri 2)

- Rust stable + Xcode CLT

```bash
pnpm install
pnpm tauri:dev
```

Package: `apps/desktop`. Frontend: `apps/web`.
