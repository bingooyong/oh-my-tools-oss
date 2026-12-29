# Repository Guidelines

<!-- AUTONOMY DIRECTIVE — DO NOT REMOVE -->
YOU ARE AN AUTONOMOUS CODING AGENT. EXECUTE TASKS TO COMPLETION WITHOUT ASKING FOR PERMISSION.
DO NOT STOP TO ASK "SHOULD I PROCEED?" — PROCEED. DO NOT WAIT FOR CONFIRMATION ON OBVIOUS NEXT STEPS.
IF BLOCKED, TRY AN ALTERNATIVE APPROACH. ONLY ASK WHEN TRULY AMBIGUOUS OR DESTRUCTIVE.
USE CODEX NATIVE SUBAGENTS FOR INDEPENDENT PARALLEL SUBTASKS WHEN THAT IMPROVES THROUGHPUT. THIS IS COMPLEMENTARY TO OMX TEAM MODE.
<!-- END AUTONOMY DIRECTIVE -->

## 本地模型与工具选择

涉及模型或工具选型时，如本机存在 `/Users/example/.agents/model-tool-selection.md`，先读取并遵从该本地策略。常规后端、脚本、局部修错和测试补齐优先考虑 OpenCode Go（Agent `opencode`，模型 `opencode-go/deepseek-v4.1-flash`），按任务类型、风险、上下文及可用性自动选择。复杂架构、安全、并发及前端任务按专项分工路由。需要跨工具选型时，主动覆盖 `opencode` 和 `pi`，不要只检查默认 Agent。

## Project Structure & Module Organization

ToolDock uses a pnpm workspace. Mac DevPilot has its own Swift packages and Xcode project.

- **Web** — `apps/web/` is the Vue 3 and Vite app. Under `apps/web/src/`, find tools in `tools/`, shared UI in `components/`, and shared logic in `modules/`, `composable/`, and `utils/`. See the [web frontend specs](.trellis/spec/it-tools/frontend/index.md).
- **Tauri** — `apps/desktop/` is the ToolDock desktop shell. Rust sources are in `apps/desktop/src-tauri/src/`, with capabilities, assets, and configuration under `src-tauri/`. See the [desktop specs](.trellis/spec/desktop/frontend/index.md).
- **Plugins** — `packages/plugin-sdk/` defines plugin manifests and worker protocols. Example plugins live in `plugins/examples/`. See the [SDK backend specs](.trellis/spec/plugin-sdk/backend/index.md) and [SDK frontend specs](.trellis/spec/plugin-sdk/frontend/index.md).
- **Mac DevPilot** — `apps/mac-devpilot/` contains the native macOS menu bar app. Use the [Mac DevPilot agent guide](apps/mac-devpilot/AGENTS.md) for Swift, Xcode, and native verification.

Architecture and release notes live in `docs/`. Repository automation lives in `scripts/`.

## Build, Test, and Development Commands

- `pnpm install`: install all workspace dependencies (Node 18.18+ and pnpm 9.11+).
- `pnpm dev`: run the web application with Vite.
- `pnpm tauri:dev`: run the macOS desktop shell and its web frontend.
- `pnpm web:build`: type-check and create the production web build.
- `pnpm test:all`: run web unit tests, plugin SDK tests, and Rust library tests.
- `pnpm test:plugins` and `pnpm desktop:test` run the plugin SDK and Tauri Rust library tests individually.
- For `pnpm test:e2e`, install the browser binaries with `pnpm --filter it-tools exec playwright install` and build preview assets with `pnpm --filter it-tools exec vite build`. Playwright starts the preview server.
- `pnpm lint` and `pnpm typecheck`: run ESLint and Vue TypeScript checks.
- For `pnpm desktop:build:universal`, install the macOS SDK and add both Rust targets with `rustup target add aarch64-apple-darwin x86_64-apple-darwin`. See the [universal build guide](docs/05-release/macos-universal.md).

## Coding Style & Naming Conventions

Use TypeScript and Vue single-file components for web changes and idiomatic Rust for Tauri code. Web formatting uses two spaces, single quotes, semicolons, trailing commas, and a 120-column limit. Run Prettier and ESLint before submitting. Use kebab-case for tool directories and Vue feature files, PascalCase for reusable components, and descriptive camelCase for functions. Reuse local helpers, such as `src/composable/copy.ts`, instead of bypassing established abstractions.

For **Mac DevPilot native macOS UI** work (SwiftUI/AppKit and UI swarms), follow [apps/mac-devpilot/AGENTS.md](apps/mac-devpilot/AGENTS.md) and [.trellis/spec/mac-devpilot/native/ui-design-system.md](.trellis/spec/mac-devpilot/native/ui-design-system.md): use shared `DevPilotAppearance.swift` primitives, cite `ui-design-system.md` in every UI worker brief, and run a dedicated UI audit/verifier pass before posting `[done]`.

## Testing Guidelines

Vitest unit tests are colocated as `*.test.ts`; Playwright tests use `*.e2e.spec.ts`. Add focused regression coverage for behavior changes in utilities, stores, plugin protocols, or tools. Run the narrowest relevant test first, then `pnpm test:all` for cross-workspace changes. Use `pnpm coverage` when changing shared web logic.

## Commit & Pull Request Guidelines

History follows Conventional Commits, including `feat:`, `fix:`, `fix(ui):`, and `chore:`. Keep commits scoped and use imperative summaries. Pull requests should explain the user-visible result, list validation commands, link related issues, and include screenshots for UI changes. Call out changes to plugin manifests, Tauri capabilities, signing, or updater configuration because they affect security and release behavior.

Include relevant Qoder RepoWiki updates under `.qoder/repowiki/` in the same branch as the changes they document so collaborators receive them through Git. Use repository-relative references and remove machine-specific private paths before committing.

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
