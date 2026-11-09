# Repository Guidelines

## Project Structure & Module Organization

This repository is a pnpm workspace for ToolDock. `apps/web/` contains the Vue 3 and Vite application; tools live under `apps/web/src/tools/`, shared UI under `components/`, and cross-cutting logic under `modules/`, `composable/`, and `utils/`. `apps/desktop/` contains the Tauri shell, with Rust sources in `src-tauri/src/` and desktop assets/configuration beside them. `packages/plugin-sdk/` defines plugin manifests and worker protocols. Example plugins are in `plugins/examples/`, architecture and release notes are in `docs/`, and repository automation is in `scripts/`.

## Build, Test, and Development Commands

- `pnpm install`: install all workspace dependencies (Node 18.18+ and pnpm 9.11+).
- `pnpm dev`: run the web application with Vite.
- `pnpm tauri:dev`: run the macOS desktop shell and its web frontend.
- `pnpm web:build`: type-check and create the production web build.
- `pnpm test:all`: run web unit tests, plugin SDK tests, and Rust library tests.
- `pnpm test:e2e`: run Playwright browser tests against the preview server.
- `pnpm lint` and `pnpm typecheck`: run ESLint and Vue TypeScript checks.
- `pnpm desktop:build:universal`: build the universal macOS application.

## Coding Style & Naming Conventions

Use TypeScript and Vue single-file components for web changes and idiomatic Rust for Tauri code. Web formatting uses two spaces, single quotes, semicolons, trailing commas, and a 120-column limit. Run Prettier and ESLint before submitting. Use kebab-case for tool directories and Vue feature files, PascalCase for reusable components, and descriptive camelCase for functions. Reuse local helpers, such as `src/composable/copy.ts`, instead of bypassing established abstractions.

## Testing Guidelines

Vitest unit tests are colocated as `*.test.ts`; Playwright tests use `*.e2e.spec.ts`. Add focused regression coverage for behavior changes in utilities, stores, plugin protocols, or tools. Run the narrowest relevant test first, then `pnpm test:all` for cross-workspace changes. Use `pnpm coverage` when changing shared web logic.

## Commit & Pull Request Guidelines

History follows Conventional Commits, including `feat:`, `fix:`, `fix(ui):`, and `chore:`. Keep commits scoped and use imperative summaries. Pull requests should explain the user-visible result, list validation commands, link related issues, and include screenshots for UI changes. Call out changes to plugin manifests, Tauri capabilities, signing, or updater configuration because they affect security and release behavior.

## Project-Specific Safety Constraints

- Treat OAuth credentials, session material, TOTP seeds, cookies, and exported account bundles as secrets. Never copy real values into source, tests, logs, screenshots, handoff documents, or issue text; use synthetic placeholders.
- The `/2fa` and `/cpa-sub2api-converter` tools are browser-local workflows. Do not add network submission, analytics payloads containing input, or server-side credential processing.
- The 2FA parser may read pipe-delimited rows containing passwords, but it must retain only account metadata and the normalized TOTP seed. Password columns must never enter storage or exports.
- 2FA persistence uses `localStorage` key `tooldock.2fa.accounts.v1`. Preserve corrupt or unsupported stored data until the user explicitly confirms reset.
- Plaintext 2FA export requires an explicit confirmation step. Import and QR decoding must enforce existing size, dimension, TOTP profile, and payload limits.
- CPA/sub2api conversion must continue accepting CPA auth objects, prose followed by consecutive JSON objects, individual sub2api account objects, and full account bundles without mutating unknown account fields.
- Web unit tests that mount Vue components must run with jsdom: `pnpm --dir apps/web exec vitest run --environment jsdom`.
- Preserve the dirty worktree. Do not revert generated registrations, locale updates, 2FA work, converter work, or unrelated user edits.
- Read `HANDOFF.md` first when resuming this work, then the relevant file under `docs/ai-knowledge/`.
<!-- TRELLIS:START -->
# Trellis Instructions

These instructions are for AI assistants working in this project.

This project is managed by Trellis. The working knowledge you need lives under `.trellis/`:

- `.trellis/workflow.md` — development phases, when to create tasks, skill routing
- `.trellis/spec/` — package- and layer-scoped coding guidelines (read before writing code in a given layer)
- `.trellis/workspace/` — per-developer journals and session traces
- `.trellis/tasks/` — active and archived tasks (PRDs, research, jsonl context)

If a Trellis command is available on your platform (e.g. `/trellis:finish-work`, `/trellis:continue`), prefer it over manual steps. Not every platform exposes every command.

If you're using Codex or another agent-capable tool, additional project-scoped helpers may live in:
- `.agents/skills/` — reusable Trellis skills
- `.codex/agents/` — optional custom subagents

Managed by Trellis. Edits outside this block are preserved; edits inside may be overwritten by a future `trellis update`.

<!-- TRELLIS:END -->
