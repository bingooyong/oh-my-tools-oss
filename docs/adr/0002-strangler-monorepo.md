# ADR 0002: Strangler monorepo layout

## Status

Accepted (2026-07-23)

## Context

Target tree includes `packages/tool-core`, `plugin-sdk`, etc. Day-0 mass migration of IT-Tools breaks Vitest/Playwright/import paths.

## Decision

- Phase 0–2: `apps/web` remains the runnable web app root package (`name: it-tools`).
- Root `package.json` only aliases scripts via `pnpm --filter it-tools`.
- Create real packages only when a second consumer (Tauri bridge, plugin runtime) needs shared code.

## Consequences

- Lower phase-0 risk.
- Registry extraction happens in phase 2 with anti-drift gate, not during fork.
