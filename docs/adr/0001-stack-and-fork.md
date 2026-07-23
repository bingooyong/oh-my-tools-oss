# ADR 0001: Stack and IT-Tools fork

## Status

Accepted (2026-07-23)

## Context

ToolDock needs many developer utilities quickly, with local-first privacy and a macOS menubar shell. IT-Tools already provides Vue3/TS tools, Vitest, and create-tool scaffolding under GPL-3.0. Open-source GPL path is accepted for this repo.

## Decision

1. Full-vendor IT-Tools into `apps/web` (Option A).
2. Desktop shell: Tauri 2 (not Electron).
3. Package manager: pnpm workspace (strangler; no empty package shells).
4. License: GPL-3.0-only at repo root with `NOTICE` attribution.

## Consequences

- Fast path to first usable tools.
- License remains GPL while derived code is retained.
- Upstream upgrades require pin updates in `apps/web/UPSTREAM_COMMIT` and `docs/upstream-it-tools.md`.
