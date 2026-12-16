## 1. 使用的系统与方法

本仓库为跨语言 monorepo，采用**按语言分层的包管理器策略**，各层互不干扰：

- **JavaScript / TypeScript 层**：以 `pnpm`（≥9.11.0）为唯一包管理器；根 `package.json` 的 `engines` 字段声明运行时约束，`pnpm-workspace.yaml` 声明 workspace 成员。
- **Rust 层**（ToolDock Tauri 桌面壳 `apps/desktop/src-tauri`）：使用 Cargo 与 `Cargo.lock` 锁定版本。
- **Swift 层**（Mac DevPilot `apps/mac-devpilot`）：Xcode + Swift Package Manager，依赖锁定在已提交的 `Package.resolved`。

仓库没有全局私有 registry 或镜像配置——`.npmrc` 仅包含安装行为开关，未设置 `registry=`、`@scope:registry=` 或 `GOPRIVATE`。所有 JS/Rust/Swift 依赖均来自公共源。

## 2. 关键文件与包

- `package.json`（根）：`private: true`，集中定义跨应用脚本（`web:*`、`tauri:*`、`test:*`、`desktop:*`），通过 `pnpm --filter <pkg>` 调度，并用 `engines` 要求 Node ≥18.18.0、pnpm ≥9.11.0。
- `.npmrc`：启用 `shamefully-hoist=true`、`strict-peer-dependencies=false`、`auto-install-peers=true`、`engine-strict=false`——这是仓库级硬约束，注释说明其用途是兼容上游 it-tools 对 hoist 和 engine 校验的不规范用法；同时显式注释根目录省略 `packageManager` 字段以避免 Corepack shim 在某些主机上挂起。
- `pnpm-workspace.yaml`：workspace 成员为 `apps/*` 与 `packages/*`；`allowBuilds` 仅放行 `esbuild`、`vue-demi` 两个原生构建脚本。
- `apps/web/package.json`：Web 工具箱本体（name=`it-tools`），约 60 个运行时依赖（naive-ui、monaco-editor、pinia、vite、vue-router 等）及大量 devDependencies；`packageManager: "pnpm@9.11.0"` 固定精确版本。
- `apps/web/renovate.json`：开启 Renovate Bot 自动更新 PR，继承 `config:base`，范围仅在 `apps/web/`。
- `apps/desktop/package.json`：Tauri 壳 (`@tooldock/desktop`)，devDependency 仅 `@tauri-apps/cli ^2`，构建脚本经 Tauri CLI 转调。
- `apps/desktop/src-tauri/Cargo.toml`：Rust 依赖（tauri 2、serde、tauri-plugin-shell/single-instance/global-shortcut/autostart），指定 `rust-version = "1.77.2"`。
- `packages/plugin-sdk/package.json`：内部共享 SDK (`@tooldock/plugin-sdk`)，`private: true` 且 `exports` 直连 `./src/index.ts`，不发布 npm，仅作源码路径解析。
- `apps/mac-devpilot/MacDevPilot.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved`：锁定第三方 Swift 依赖 `yams`（`github.com/jpsim/Yams.git`，revision `a27b21e…`）。此外 Xcode 工程还引用外部框架 `DevPilotCore` 与辅助二进制 `DevPilotRunner`。

## 3. 架构与约定

- **Monorepo 拓扑**：根 package.json 通过 `pnpm --filter <pkg>` 统一调度 Web 与 desktop 子项目脚本；Workspace 模式让 `@tooldock/plugin-sdk` 被宿主与其他插件以源码路径解析。
- **fork 兼容层**：`apps/web` 是上游 `IT-Tools` 的 fork，`.npmrc` 中放宽 hoist 与 engine 校验是为兼容上游布局。
- **版本号同步**：根 `package.json` 与 `apps/web/package.json` 均维护 `version: "0.1.1"`；`packages/plugin-sdk` 独立为 `0.1.0`，Rust crate `tooldock_lib` 同样为 `0.1.1`。
- **自动更新边界**：Renovate 仅在 `apps/web/renovate.json` 启用；Rust 与 Swift 依赖无对应配置，需人工更新。
- **内部分发**：`@tooldock/plugin-sdk` 标记 `private: true`，仅通过 pnpm workspace 本地链接供 `@tooldock/desktop` 及其他插件消费，不经由任何私有 npm registry。

## 4. 约定与约束

- **Node/pnpm 版本锁定**：根 `package.json` 的 `engines` 要求 Node ≥18.18.0、pnpm ≥9.11.0；`apps/web/package.json` 额外用 `packageManager: "pnpm@9.11.0"` 固定 pnpm 精确版本。
- **pnpm 安装行为**：`.npmrc` 强制 `shamefully-hoist=true`、`strict-peer-dependencies=false`、`auto-install-peers=true`、`engine-strict=false`——该文件注释表明此仓库级约束用于兼容上游 it-tools 依赖布局，不可随意放宽。
- **workspace 成员范围**：`pnpm-workspace.yaml` 将 `apps/*` 与 `packages/*` 纳入 workspace；新增子包需放入对应目录并按此命名空间组织，原生 build 需额外声明到 `allowBuilds` 才能执行。
- **Rust 工具链锁定**：`apps/desktop/src-tauri/Cargo.toml` 以 `rust-version = "1.77.2"` 限定最低 Rust 版本，依赖统一通过 `Cargo.lock` 锁定。
- **Swift 依赖锁定**：SwiftPM 的 `Package.resolved` 已提交至 git，确保团队与 CI 使用一致的外部 Swift 包版本（当前只有 `yams`）。
- **无私有 registry**：仓库未配置任何私有 npm registry、GOPRIVATE 或 GitLab/GitHub Packages token；所有 JS/Rust/Swift 依赖来自公共源。
- **自动更新边界**：仅 `apps/web/renovate.json` 存在，说明只有 Web 前端依赖接受自动化升级；其他子包的依赖升级需人工发起 PR。
- **JS 不使用 vendoring**：依赖从 npm 拉取而非 vendored；Rust 使用 `Cargo.lock` 锁定，Swift 使用 `Package.resolved` 锁定，三者共同构成可重现构建方案。