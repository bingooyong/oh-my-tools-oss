## 1. 使用的系统与方法

本仓库是一个跨语言 monorepo，采用**分层包管理器策略**：

- **JavaScript / TypeScript 层**：使用 `pnpm`（≥9.11.0）作为唯一包管理器，通过 `pnpm-workspace.yaml` 声明 workspace，并在根 `package.json` 中用 `engines` 字段强制运行时版本。
- **Rust 层**（ToolDock Tauri 桌面壳）：使用 Cargo，依赖声明在 `apps/desktop/src-tauri/Cargo.toml`，并通过 `Cargo.lock` 锁定版本。
- **Swift 层**（Mac DevPilot）：使用 Xcode + Swift Package Manager，依赖锁定在 `Package.resolved`。

仓库没有全局私有 registry 或镜像配置——`.npmrc` 仅包含安装行为开关，未设置 `registry=`、`@scope:registry=` 或 `GOPRIVATE`。

## 2. 关键文件与包

- `package.json`：根 workspace 入口，集中声明跨应用脚本（`web:*`、`tauri:*`、`test:*`），并统一要求 Node ≥18.18.0、pnpm ≥9.11.0。
- `pnpm-workspace.yaml`：workspace 成员为 `apps/*` 和 `packages/*`；显式允许 `esbuild`、`vue-demi` 构建。
- `.npmrc`：启用 `shamefully-hoist=true`、`auto-install-peers=true`、`strict-peer-dependencies=false`、`engine-strict=false`，以兼容被 fork 的 `it-tools` 上游。
- `apps/web/package.json`：Web 工具箱本体（name=`it-tools`），声明 ~60 个运行时依赖（naive-ui、monaco-editor、pinia、vite 等）及大量 devDependencies。
- `apps/web/renovate.json`：开启 Renovate Bot 自动更新 PR，继承 `config:base`。
- `apps/desktop/package.json`：Tauri 壳 (`@tooldock/desktop`)，devDependency 仅 `@tauri-apps/cli`。
- `apps/desktop/src-tauri/Cargo.toml`：Rust 依赖（tauri 2、serde、插件 tauri-plugin-*），指定 `rust-version = "1.77.2"`。
- `packages/plugin-sdk/package.json`：内部共享 SDK (`@tooldock/plugin-sdk`)，`private: true`，不发布，仅提供 TS 类型与 Worker 运行时。
- `apps/mac-devpilot/MacDevPilot.xcodeproj/project.pbxproj`：Xcode 工程引用外部框架 `DevPilotCore` 与辅助二进制 `DevPilotRunner`。
- 各子模块自身的 lockfile：`pnpm-lock.yaml`、`apps/desktop/src-tauri/Cargo.lock`、`apps/mac-devpilot/MacDevPilot.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved`。

## 3. 架构与约定

- **Monorepo 拓扑**：根 package.json 通过 `pnpm --filter <pkg>` 调度所有子项目脚本，避免在各子包重复定义通用命令。Workspace 模式让 `@tooldock/plugin-sdk` 可直接被宿主和插件以源码路径解析（见 plugin-sdk 的 `exports` 映射到 `./src/index.ts`）。
- **fork 兼容层**：Web 应用是上游 `IT-Tools` 的 fork，`.npmrc` 中 `shamefully-hoist` 与 `engine-strict=false` 是为兼容上游 `it-tools` 对 pnpm hoist 和 engine 校验的不规范用法而特意放宽。
- **版本号管理**：根 `package.json` 与 `apps/web/package.json` 均维护 `version: "0.1.1"`，但 apps/web 额外保留上游 author/license/repository 元信息以便溯源。
- **自动更新**：Renovate 仅在 `apps/web/` 下启用，意味着 JS 依赖由机器人自动发起 PR；Rust 与 Swift 依赖需手动更新（无对应 renovate 配置）。
- **内部分发**：`@tooldock/plugin-sdk` 标记 `private: true`，不发布至 npm，仅通过 pnpm workspace 本地链接供 `@tooldock/desktop` 和其他插件消费。

## 4. 约定与约束

- **Node/pnpm 版本锁定**：根 `package.json` 的 `engines` 字段要求 Node ≥18.18.0、pnpm ≥9.11.0；apps/web 内还通过 `packageManager: "pnpm@9.11.0"` 进一步固定 pnpm 精确版本（参考 Corepack 协议）。
- **pnpm 安装行为**：`.npmrc` 强制 `shamefully-hoist=true`、`auto-install-peers=true`、`strict-peer-dependencies=false`、`engine-strict=false`——这是仓库级硬约束，用于兼容上游 it-tools 的依赖布局。
- **workspace 成员范围**：`pnpm-workspace.yaml` 将 `apps/*` 与 `packages/*` 纳入 workspace；新增子包需同时放入该目录并按此命名空间组织。
- **Rust 工具链锁定**：`Cargo.toml` 通过 `rust-version = "1.77.2"` 锁定最低 Rust 版本。
- **Swift 依赖锁定**：SwiftPM 的 `Package.resolved` 已提交到 git，确保团队与 CI 使用一致的第三方库版本。
- **无私有 registry**：仓库未配置任何私有 npm registry、GOPRIVATE 或 GitLab/GitHub Packages token；所有 JS/Rust/Swift 依赖均来自公共源。
- **自动更新边界**：仅 `apps/web/renovate.json` 存在，说明只有 Web 前端依赖接受自动化升级；其他子包的依赖升级需人工 PR。
- **no vendoring for JS**：依赖从 npm 拉取而非 vendored；Rust 使用 Cargo.lock 锁定，Swift 使用 Package.resolved 锁定，三者均为“可重现构建”的锁文件方案。