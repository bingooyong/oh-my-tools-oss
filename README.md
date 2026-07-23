# oh-my-tools / ToolDock

macOS 本地开发者工具箱（菜单栏 + 本地工具 + 插件化）。

本仓库采用 **Option A：完整 IT-Tools fork + strangler monorepo**。当前 Phase 0 已落地 web 基线与 pnpm workspace。

## Local development

ToolDock web / desktop dev server uses **port 5174** by default (`apps/desktop/src-tauri/tauri.conf.json` `devUrl`).

```bash
pnpm install

# Web only
pnpm --filter it-tools exec vite --port 5174 --strictPort --host localhost

# Desktop shell (starts Vite on 5174 via beforeDevCommand)
pnpm tauri:dev
```

### Workflows settings

Open **`/workflows`** (navbar puzzle icon, or tray **Workflows…**) to list built-in palette workflows, enable/disable them, and edit `pwd` defaults.

### Quick actions (Alfred-style)

`Cmd+K` (in-app) or shell focus still opens the command palette. For **direct use without opening a tool page**, type:

| Keyword | Result |
| --- | --- |
| `pwd` / `pwd 12 1 1` | Generate passwords (letters digits symbols, alfred-pwd-gen style) → Enter copies |
| `uuid` | Generate UUID v4 candidates → Enter copies |
| `token` | Generate API-style tokens → Enter copies |
| `ts` / `now` / `epoch` | Unix / ISO timestamps → Enter copies |

This mirrors Alfred workflow invocation (e.g. [alfred-pwd-gen](https://github.com/fedecalendino/alfred-pwd-gen)): keyword → candidates → copy.

Desktop is an **Accessory** menubar app (no Dock icon). Look for the tray icon / `Cmd+Shift+T`.

## macOS architectures

Release builds are **universal** (`arm64` + `x86_64`) so one DMG works on Apple Silicon and Intel Macs.

```bash
./scripts/build-macos-universal.sh
# or: pnpm desktop:build:universal
```

See [docs/05-release/macos-universal.md](./docs/05-release/macos-universal.md).

## License

GPL-3.0（继承自 [IT-Tools](https://github.com/CorentinTh/it-tools)）。详见 `LICENSE`、`NOTICE`。

## Upstream pin

- Project: CorentinTh/it-tools
- Commit: `d505845f918e946ec300af7b36efc107e2f66e9e`
- Vendored path: `apps/web`
- Details: [docs/upstream-it-tools.md](./docs/upstream-it-tools.md)

## Monorepo layout (Phase 0)

```text
oh-my-tools/
├── apps/web/              # IT-Tools baseline (Vue3 + Vite)
├── packages/              # reserved (empty until second consumer)
├── docs/
├── pnpm-workspace.yaml
├── package.json           # root scripts
├── LICENSE                # GPL-3.0
└── NOTICE                 # attribution
```

## Prerequisites (macOS)

- Node.js ≥ 18.18（推荐 `.nvmrc` = 18.18.2）
- pnpm ≥ 9.11（`packageManager` 字段锁定 `pnpm@9.11.0`）
- Xcode CLT only needed later for Tauri (not required for web)

```bash
# optional
nvm use   # or fnm/asdf reading .nvmrc
# Prefer standalone pnpm binary if Corepack hangs on this host.
# See docs/04-development/macos-setup.md
```

## Commands

| Command | Description |
| --- | --- |
| `pnpm install` | Install workspace dependencies |
| `pnpm dev` | Start IT-Tools web (Vite) |
| `pnpm web:dev` | Alias of `pnpm dev` |
| `pnpm web:build` | Typecheck + production build |
| `pnpm test` / `pnpm test:unit` | Vitest unit tests |
| `pnpm typecheck` | `vue-tsc` typecheck |
| `pnpm lint` | ESLint on `apps/web` |

## Documentation

- [ToolDock 技术路线与 AI Vibe Coding 提示词](./docs/ToolDock-技术路线与-AI-Vibe-Coding-提示词.md)
- [Upstream IT-Tools pin](./docs/upstream-it-tools.md)

## Install notes

- Preferred: `pnpm install` at repo root (workspace).
- If Corepack hangs downloading a pinned pnpm version, use a standalone pnpm binary (e.g. `~/.local/bin/pnpm-bin`) or install without a root `packageManager` pin (current default).
- Fallback verification: `cd apps/web && npm install --legacy-peer-deps` then `npm run test:unit` / `npm run typecheck`.

## Desktop (Tauri 2)

```bash
pnpm tauri:dev
```

See `docs/adr/0003-tauri-desktop-shell.md`.
