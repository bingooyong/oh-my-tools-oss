# 构建系统总览

Oh My Tools 是一个基于 **pnpm workspace** 的 monorepo，聚合了三个独立产物：
- `apps/web`（it-tools）：Vue 3 + Vite Web 工具箱，作为 ToolDock 内置工具集。
- `apps/desktop`（@tooldock/desktop）：Tauri 2 macOS 菜单栏壳，打包 Rust + Web dist 为 universal `.dmg`。
- `apps/mac-devpilot`：Swift/SwiftPM macOS 菜单栏应用，自带 Xcode project、测试夹具和 shell/Python 验证脚本。
- `packages/plugin-sdk`：供宿主与插件共享的 TypeScript Worker SDK。
- `plugins/examples/*`：ToolDock 插件示例（Worker / iframe）。

根 `package.json` 通过 `pnpm --filter <pkg>` 把各子应用的 dev/build/test 命令统一暴露为顶层脚本；`pnpm-workspace.yaml` 声明 `apps/*` 与 `packages/*` 两个工作区目录，并允许 esbuild/vue-demi 的预构建。仓库根版本 `0.1.1` 与 `apps/web`、`apps/desktop` 的 `package.json` 保持同步（由发布脚本维护），作为 monorepo 的统一版本号来源。

## 关键文件与职责

| 路径 | 职责 |
|---|---|
| `package.json` | 顶层 pnpm 入口，聚合 web/dev/build/test/tauri 等脚本 |
| `pnpm-workspace.yaml` | 定义 workspace 包集合，启用 esbuild/vue-demi allowBuilds |
| `apps/web/package.json` | it-tools 的 Vite/Vitest/Playwright/Eslint/Prettier 脚本与依赖 |
| `apps/desktop/package.json` | Tauri CLI 脚本，`build` 默认走 `--target universal-apple-darwin` |
| `scripts/build-macos-universal.sh` | 本地一键构建 universal ToolDock（自动 rustup target + pnpm install + vite build + tauri build） |
| `apps/mac-devpilot/scripts/doctor.sh` | 记录本机 Swift/Xcode 工具链信息 |
| `apps/mac-devpilot/scripts/verify.sh` | 驱动 mac-devpilot 的 unit/build/bundle 三类验证 |
| `.github/workflows/ci.yml` | PR/main 触发：web vitest + plugin-sdk vitest + Rust lib test |
| `.github/workflows/release.yml` | tag `v*` 或 workflow_dispatch 触发：macOS 上构建 universal dmg/app.zip 并发布 GitHub Release |
| `.github/workflows/mac-devpilot.yml` | 针对 `apps/mac-devpilot/**` 变更触发 native scaffold 验证（含剪贴板历史能力的相关 verify-* 脚本） |
| `apps/web/Dockerfile` | Web 静态资源镜像（Nginx 部署用，见 `nginx.conf`） |
| `apps/web/netlify.toml` / `vercel.json` | Web 在 Netlify/Vercel 的托管配置 |

## CI 流水线

### `ci.yml`（PR 与 main push）
- **web job**（ubuntu-latest）：pnpm v9 + Node 22，执行 `pnpm --filter it-tools exec vitest run --environment jsdom`。
- **plugin-sdk job**（ubuntu-latest）：`pnpm --filter @tooldock/plugin-sdk exec vitest run --environment node`。
- **rust job**（ubuntu-latest）：dtolnay/rust-toolchain stable，仅运行 `cargo test --lib`（不构建桌面端，因为 Tauri 需要 macOS）。注释说明完整 Tauri 构建放在 release.yml。

### `release.yml`（tag `v*` 或 workflow_dispatch）
- 运行环境：`macos-14`，安装 pnpm v9、Node 22、Rust stable，并通过 `targets: aarch64-apple-darwin,x8_64-apple-darwin` 注册双架构目标。
- 先跑 `pnpm --filter it-tools exec vite build` 生成前端 dist。
- 再调用 `pnpm --filter @tooldock/desktop exec tauri build --target universal-apple-darwin --ci --config '{"build":{"beforeBuildCommand":""}}'`，传入 `TAURI_SIGNING_*`、`APPLE_CERTIFICATE*`、`APPLE_SIGNING_IDENTITY`、`APPLE_ID`、`APPLE_PASSWORD`、`APPLE_TEAM_ID` 等 secrets 以支持签名/公证（未提供时退化为 adhoc/unsigned）。
- 收集 `*.dmg`、`*.tar.gz`、`*.zip` 以及 `ToolDock.app`，用 `lipo -info` 打印二进制架构，生成 `SHA256SUMS.txt`。
- 使用 `softprops/action-gh-release@v2` 创建 GitHub Release（含 prerelease 判定、自动生成 release notes），上传所有 artifact。

### `mac-devpilot.yml`
- 触发条件限定在 `apps/mac-devpilot/**`、对应 workflow 文件和 `docs/mac-devpilot/**`。
- 在 `macos-15` 上运行 `doctor.sh`、安装 tmux/node（brew）、依次执行 `verify.sh unit` → `verify.sh build` → `verify.sh bundle`。
- 将 `apps/mac-devpilot/build/evidence/` 作为 artifact 上传，用于留存可复现的构建证据。
- 该流程通过 `verify-smart-break.py`、`verify-settings-window.py`、`verify-ports-ui.py`、`verify-clipboard-sampler.py` 等脚本覆盖智能休息、设置窗口、端口管理与剪贴板历史的运行时验收（这些脚本随 Xcode 同一目标的 `project.pbxproj` 被纳入验证管线）。

## 本地开发约定

- 前端：`pnpm web:dev` / `pnpm web:build` / `pnpm test:unit` / `pnpm lint`。
- 桌面端：`pnpm desktop:dev`（即 `pnpm tauri:dev`）/ `pnpm desktop:build`（即 `pnpm tauri:build`）。
- 全量测试：`pnpm test:all` = web unit + plugin-sdk test + cargo lib test。
- 本地 universal 构建：`./scripts/build-macos-universal.sh`，内部顺序是 rustup target → pnpm install → vite build → tauri build --target universal-apple-darwin --ci，并打印 lipo/file 信息。
- Mac DevPilot 本地验证：`apps/mac-devpilot/scripts/verify.sh {unit|build|bundle}`。

## 版本与发布约束

- 仓库采用单版本策略：根 `package.json.version`、`apps/web/package.json.version`、`apps/desktop/package.json.version` 三者保持一致（当前均为 `0.1.1`）。
- 发布通过 Git tag `v*` 触发 release.yml；tag 中是否包含 `-` 决定是否为 prerelease。
- macOS 产物必须是 **universal binary**（arm64 + x8_64），通过 Tauri 的 `--target universal-apple-darwin` 实现；Linux/Windows 明确不在本产品的发布范围内（release body 中声明）。
- 签名与公证使用 Apple Developer secrets；缺失时构建仍可完成但产物为 adhoc/unsigned。
- 前端类型检查 `vue-tsc` 在上游 it-tools 中存在残余错误，CI 中显式跳过（注释说明 "not a hard PR gate yet"），但 `apps/web/package.json` 的 `build` 脚本仍会先执行 `vue-tsc --noEmit`。

## 约束规则（来自源码/配置的直接事实）

1. Node 与 pnpm 版本受根 `package.json.engines` 约束：`node >=18.18.0`、`pnpm >=9.11.0`；CI 固定使用 Node 22 与 pnpm 9。
2. Workspace 包集合由 `pnpm-workspace.yaml` 声明，新增子应用需加入 `apps/*` 或 `packages/*` 才会被 pnpm 识别。
3. CI 对 web 与 plugin-sdk 的测试分别使用 jsdom 与 node 环境，不可混用。
4. Tauri 桌面端构建仅在 macOS runner 上执行（`ci.yml` 注释明确“Full tauri build is macOS-only”）。
5. Universal 构建要求同时注册 `aarch64-apple-darwin` 与 `x86_64-apple-darwin` 两个 Rust target。
6. mac-devpilot 的 CI 触发范围通过 `paths:` 精确限定到 `apps/mac-devpilot/**`、其自身 workflow 及 `docs/mac-devpilot/**`。
7. Docker 仅服务于 `apps/web` 的静态资源分发（`apps/web/Dockerfile` + `nginx.conf`），仓库无跨语言的通用 Docker 构建层。
8. Mac DevPilot 的构建与验证以 Xcode single-target（MacDevPilot.xcodeproj/project.pbxproj）为中心，`Scripts/` 下的 `doctor.sh`、`verify.sh` 以及 `verify-{smart-break,settings-window,ports-ui,clipboard-sampler,tmux-argv}.py` 构成其本机验证链路，且与 Service Browser Controller、Ports View、SmartBreak 控制器同属一个构建产物，新能力（如剪贴板历史相关组件）应延续这一组织方式以保持构建一致。