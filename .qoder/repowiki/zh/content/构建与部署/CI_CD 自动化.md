# CI/CD 自动化

<cite>
**本文引用的文件**   
- [ci.yml](file://.github/workflows/ci.yml)
- [release.yml](file://.github/workflows/release.yml)
- [mac-devpilot.yml](file://.github/workflows/mac-devpilot.yml)
- [mac-devpilot-release.yml](file://.github/workflows/mac-devpilot-release.yml)
- [package.json](file://package.json)
- [build-macos-universal.sh](file://scripts/build-macos-universal.sh)
- [Cargo.toml](file://apps/desktop/src-tauri/Cargo.toml)
- [tauri.conf.json](file://apps/desktop/src-tauri/tauri.conf.json)
</cite>

## 目录

1. [引言](#引言)
2. [项目结构](#项目结构)
3. [核心组件](#核心组件)
4. [架构总览](#架构总览)
5. [详细组件分析](#详细组件分析)
6. [依赖关系分析](#依赖关系分析)
7. [性能与并行优化](#性能与并行优化)
8. [本地测试与质量门禁](#本地测试与质量门禁)
9. [故障排查指南](#故障排查指南)
10. [扩展、监控与恢复实践](#扩展监控与恢复实践)
11. [结论](#结论)

## 引言

本仓库的持续集成与持续交付体系由 GitHub Actions 驱动，围绕三个主要目标展开：

- **代码质量与可回归性**：在拉取请求和 `main` 分支上运行 Web 单元测试、插件 SDK 测试以及 Tauri Rust 库测试。
- **macOS 桌面应用发布**：基于 Tauri 构建 macOS Universal（arm64 + x86_64）工具栏应用，收集产物并生成 GitHub Release。
- **Mac DevPilot 原生服务管理应用发布**：对独立 Swift 应用执行严格标签校验、全架构构建、打包验证与受控发布。

CI 分为四类流水线：

| 流水线 | 触发方式 | 主要职责 |
|---|---|---|
| `CI` | `push` 到 `main`、所有 `pull_request` | Web 测试、插件 SDK 测试、Rust 库测试 |
| `Release` | 匹配 `v*` 标签或手动触发 | 构建 macOS Universal ToolDock、上传产物、创建 GitHub Release |
| `Mac DevPilot` | 修改 Mac DevPilot 相关路径时触发 PR 或 `main` | 记录工具链、运行单元测试、构建、验证包结构 |
| `Mac DevPilot Release` | 匹配 `mac-devpilot-v*` 标签或手动触发 | 严格版本校验、Universal DMG 构建、完整性校验与发布 |

## 项目结构

CI 配置集中在 `.github/workflows` 目录下，每个文件对应一个独立工作流：

```mermaid
graph TB
    Root["monorepo 根目录"] --> Workflows[".github/workflows"]
    Workflows --> CI[".github/workflows/ci.yml"]
    Workflows --> Release[".github/workflows/release.yml"]
    Workflows --> MacDevPilot[".github/workflows/mac-devpilot.yml"]
    Workflows --> MacDevPilotRelease[".github/workflows/mac-devpilot-release.yml"]
    Root --> Package["package.json"]
    Root --> Desktop["apps/desktop/src-tauri"]
    Desktop --> CargoToml["apps/desktop/src-tauri/Cargo.toml"]
    Desktop --> TauriConf["apps/desktop/src-tauri/tauri.conf.json"]
    Root --> Script["scripts/build-macos-universal.sh"]
```

**图表来源**
- [ci.yml:1-35](file://.github/workflows/ci.yml#L1-L35)
- [release.yml:1-116](file://.github/workflows/release.yml#L1-L116)
- [mac-devpilot.yml:1-47](file://.github/workflows/mac-devpilot.yml#L1-L47)
- [mac-devpilot-release.yml:1-162](file://.github/workflows/mac-devpilot-release.yml#L1-L162)
- [package.json:1-33](file://package.json#L1-L33)
- [Cargo.toml:1-28](file://apps/desktop/src-tauri/Cargo.toml#L1-L28)
- [tauri.conf.json:1-41](file://apps/desktop/src-tauri/tauri.conf.json#L1-L41)

**章节来源**
- [ci.yml:1-35](file://.github/workflows/ci.yml#L1-L35)
- [release.yml:1-116](file://.github/workflows/release.yml#L1-L116)
- [mac-devpilot.yml:1-47](file://.github/workflows/mac-devpilot.yml#L1-L47)
- [mac-devpilot-release.yml:1-162](file://.github/workflows/mac-devpilot-release.yml#L1-L162)
- [package.json:1-33](file://package.json#L1-L33)

## 核心组件

### CI 流水线

`ci.yml` 定义了三个并行 job：

| Job | 运行环境 | 关键步骤 |
|---|---|---|
| `web` | `ubuntu-latest` | 安装 pnpm 9、Node.js 22、缓存依赖、安装依赖、运行 Web 单元测试、运行插件 SDK 测试 |
| `rust` | `ubuntu-latest` | 安装 Rust stable、运行 Tauri Rust 库测试 |
| 完整 Tauri 构建 | 未在此文件中执行 | 注释说明完整 Tauri 构建属于 macOS-only 场景，见 `release.yml` |

该流水线的质量目标是快速反馈前端与 Rust 库层面的问题，而不是在 Linux 上执行需要 macOS 环境的 Tauri 打包。

**章节来源**
- [ci.yml:1-35](file://.github/workflows/ci.yml#L1-L35)
- [package.json:1-33](file://package.json#L1-L33)

### Release 流水线

`release.yml` 是 ToolDock 桌面应用的发布流水线，主要职责包括：

- 在 `macos-14` Runner 上构建 macOS Universal 应用。
- 同时安装 arm64 与 x86_64 Rust 目标。
- 使用 Vite 构建前端静态资源。
- 通过 Tauri 构建 Universal 应用。
- 收集 `.dmg`、`.tar.gz`、`.zip` 及 `ToolDock.app.zip`。
- 生成 SHA-256 校验文件。
- 将产物作为 GitHub Actions Artifact 保存。
- 创建 GitHub Release，并根据 tag 是否为预发布版本自动设置 `prerelease`。

```mermaid
sequenceDiagram
    participant Trigger as "触发器"
    participant GH as "GitHub Actions"
    participant Runner as "macos-14 Runner"
    participant Pnpm as "pnpm 与 Node.js"
    participant Rust as "Rust 工具链"
    participant Tauri as "Tauri 构建"
    participant Artifacts as "Artifact 存储"
    participant Release as "GitHub Release"

    Trigger->>GH: "推送 v* 标签或手动触发"
    GH->>Runner: "启动 macos-14 Runner"
    Runner->>Pnpm: "安装 pnpm 9 与 Node.js 22"
    Runner->>Rust: "安装 stable 与 Apple 双目标"
    Runner->>Pnpm: "安装依赖并构建前端"
    Runner->>Tauri: "构建 universal-apple-darwin"
    Tauri-->>Runner: "生成 macOS 应用与安装包"
    Runner->>Runner: "收集产物并生成校验值"
    Runner->>Artifacts: "上传 tooldock-macos-universal"
    Runner->>Release: "创建 GitHub Release"
```

**图表来源**
- [release.yml:1-116](file://.github/workflows/release.yml#L1-L116)

**章节来源**
- [release.yml:1-116](file://.github/workflows/release.yml#L1-L116)

### Mac DevPilot 流水线

`mac-devpilot.yml` 面向 Mac DevPilot 这个独立的 Swift 应用，主要行为如下：

- 仅监听 `apps/mac-devpilot/**`、其工作流文件以及 `docs/mac-devpilot/**`。
- 在 `macos-15` 上记录本地工具链。
- 按需安装 `tmux` 和 `node`。
- 执行单元测、构建、Bundle 验证。
- 将本地验证证据上传为 Artifact。

该流水线更适合在开发阶段验证 Mac DevPilot 的构建能力，而不直接负责正式 Release 资产。

**章节来源**
- [mac-devpilot.yml:1-47](file://.github/workflows/mac-devpilot.yml#L1-L47)

### Mac DevPilot Release 流水线

`mac-devpilot-release.yml` 是更严格的发布流水线，具备以下特性：

- 仅接受 `mac-devpilot-v*` 标签或手动指定 tag。
- 使用并发组防止重复 tag 的并行干扰。
- 校验 tag 格式、精确 commit、tag 是否位于 `origin/main` 祖先路径、工作区干净。
- 从 `Info.plist` 读取 `CFBundleShortVersionString`，并与 tag 强制对齐。
- 构建 Universal Release，并生成 `release-provenance.json` 与 `SHA256SUMS.txt`。
- 在 Ubuntu 发布 job 中再次校验 SHA-256、资产集合、commit 一致性，并拒绝覆盖已有 Release。

```mermaid
flowchart TD
    Start["开始"] --> Checkout["检出标签对应的提交"]
    Checkout --> ValidateTag["校验标签格式与提交一致性"]
    ValidateTag --> AncestorCheck{"标签是否在 main 之上？"}
    AncestorCheck -->|否| Fail["失败"]
    AncestorCheck -->|是| VersionCheck["解析 Info.plist 版本号"]
    VersionCheck --> VersionMatch{"版本号与标签一致？"}
    VersionMatch -->|否| Fail
    VersionMatch --> Build["构建 Universal Release"]
    Build --> Package["打包 DMG 并生成校验文件"]
    Package --> Upload["上传构建产物"]
    Upload --> Publish["Ubuntu 发布 job 二次校验"]
    Publish --> CreateRelease["创建草稿 Release"]
    CreateRelease --> VerifyAssets["校验上传资产集合"]
    VerifyAssets --> Finalize["取消草稿并发布"]
```

**图表来源**
- [mac-devpilot-release.yml:1-162](file://.github/workflows/mac-devpilot-release.yml#L1-L162)

**章节来源**
- [mac-devpilot-release.yml:1-162](file://.github/workflows/mac-devpilot-release.yml#L1-L162)

## 架构总览

整体 CI/CD 架构可以理解为“轻量快速检查 + macOS 专用构建 + 严格发布”三层结构：

```mermaid
graph TB
    subgraph "快速检查层"
        CIBlock["CI 流水线<br/>Web 测试、插件 SDK 测试、Rust 库测试"]
    end

    subgraph "macOS 构建层"
        ReleaseBlock["Release 流水线<br/>ToolDock macOS Universal"]
        MacDevPilotBlock["Mac DevPilot 流水线<br/>PR 与 main 构建验证"]
    end

    subgraph "发布层"
        ReleasePublish["Release 发布<br/>GitHub Release 与 Artifact"]
        MacDevPilotPublish["Mac DevPilot 发布<br/>严格校验与受控发布"]
    end

    CIBlock --> ReleaseBlock
    CIBlock --> MacDevPilotBlock
    ReleaseBlock --> ReleasePublish
    MacDevPilotBlock --> MacDevPilotPublish
```

**图表来源**
- [ci.yml:1-35](file://.github/workflows/ci.yml#L1-L35)
- [release.yml:1-116](file://.github/workflows/release.yml#L1-L116)
- [mac-devpilot.yml:1-47](file://.github/workflows/mac-devpilot.yml#L1-L47)
- [mac-devpilot-release.yml:1-162](file://.github/workflows/mac-devpilot-release.yml#L1-L162)

## 详细组件分析

### macOS Universal 构建流程

ToolDock 是基于 Tauri 2 的 macOS 菜单栏应用。构建过程涉及前端 Vite 构建、Rust 编译、Tauri 打包和产物收集。

#### 关键构建参数

| 项目 | 配置位置 | 作用 |
|---|---|---|
| 产品名称 | `tauri.conf.json` | 生成 `ToolDock` 应用 |
| 产品标识符 | `tauri.conf.json` | 使用 `com.bingooyong.tooldock` |
| 最低系统版本 | `tauri.conf.json` | macOS 12.0 及以上 |
| Rust crate 类型 | `Cargo.toml` | 静态库、动态库与 rlib |
| 发布优化 | `Cargo.toml` | LTO、单 codegen unit、panic abort |
| Universal 目标 | `release.yml` | `universal-apple-darwin` |
| Rust 目标 | `release.yml` | `aarch64-apple-darwin`、`x86_64-apple-darwin` |

#### 构建序列

```mermaid
sequenceDiagram
    participant Builder as "构建脚本"
    participant Pnpm as "pnpm"
    participant Frontend as "Vite 前端"
    participant Rust as "Rust 编译器"
    participant Tauri as "Tauri 打包器"
    participant Finder as "产物收集器"

    Builder->>Pnpm: "安装依赖"
    Pnpm->>Frontend: "构建 web/dist"
    Frontend-->>Builder: "前端静态资源"
    Builder->>Rust: "添加并编译 Apple 双目标"
    Rust-->>Builder: "Rust 二进制"
    Builder->>Tauri: "构建 universal-apple-darwin"
    Tauri-->>Builder: "DMG、App、压缩包"
    Builder->>Finder: "查找 bundle 产物"
    Finder-->>Builder: "ToolDock.app.zip 与安装包"
```

**图表来源**
- [release.yml:1-116](file://.github/workflows/release.yml#L1-L116)
- [build-macos-universal.sh:1-39](file://scripts/build-macos-universal.sh#L1-L39)
- [tauri.conf.json:1-41](file://apps/desktop/src-tauri/tauri.conf.json#L1-L41)
- [Cargo.toml:1-28](file://apps/desktop/src-tauri/Cargo.toml#L1-L28)

**章节来源**
- [release.yml:1-116](file://.github/workflows/release.yml#L1-L116)
- [build-macos-universal.sh:1-39](file://scripts/build-macos-universal.sh#L1-L39)
- [tauri.conf.json:1-41](file://apps/desktop/src-tauri/tauri.conf.json#L1-L41)
- [Cargo.toml:1-28](file://apps/desktop/src-tauri/Cargo.toml#L1-L28)

### secrets 管理与签名策略

`release.yml` 将 Apple 与 Tauri 签名相关密钥以环境变量形式注入构建步骤：

| Secret 名称 | 用途 |
|---|---|
| `TAURI_SIGNING_PRIVATE_KEY` | Tauri 私钥 |
| `TAURI_SIGNING_PRIVATE_KEY_PASSWORD` | Tauri 私钥密码 |
| `APPLE_CERTIFICATE` | Apple 证书 |
| `APPLE_CERTIFICATE_PASSWORD` | Apple 证书密码 |
| `APPLE_SIGNING_IDENTITY` | Apple 签名身份 |
| `APPLE_ID` | Apple ID |
| `APPLE_PASSWORD` | Apple 应用专用密码或会话密码 |
| `APPLE_TEAM_ID` | Apple Team ID |
| `GITHUB_TOKEN` | 创建 GitHub Release |

当前流水线明确标注“无签名也可构建”，因此即使未配置这些 secret，仍会生成 ad-hoc 或未签名产物；只有提供相应 secret 才能完成 Developer ID 签名与 notarization。

```mermaid
flowchart TD
    Start["开始构建"] --> HasSecrets{"是否配置签名 secret？"}
    HasSecrets -->|否| AdHoc["使用 ad-hoc 或未签名方式构建"]
    HasSecrets -->|是| Sign["注入 Apple/Tauri 签名凭据"]
    AdHoc --> Bundle["生成 macOS 安装包"]
    Sign --> Bundle
    Bundle --> Release["上传 Artifact 并创建 Release"]
```

**图表来源**
- [release.yml:1-116](file://.github/workflows/release.yml#L1-L116)

**章节来源**
- [release.yml:1-116](file://.github/workflows/release.yml#L1-L116)

### Mac DevPilot 发布安全模型

`mac-devpilot-release.yml` 采用更严格的发布安全模型：

1. **标签格式限制**：只接受形如 `mac-devpilot-vX.Y.Z` 的语义化标签。
2. **提交一致性校验**：确保 HEAD 与 tag 指向同一 commit。
3. **主分支祖先校验**：要求 tag 是 `origin/main` 的祖先。
4. **工作区干净校验**：不允许存在未提交的变更。
5. **版本号绑定**：从 `Info.plist` 的 `CFBundleShortVersionString` 推导版本，并与 tag 强一致。
6. **发布防覆盖**：若目标 Release 已存在，则拒绝覆盖资产或发布状态。
7. **资产集合校验**：校验 `release-provenance.json`、`SHA256SUMS.txt` 与预期资产集合。

```mermaid
flowchart TD
    Tag["接收标签"] --> Format["校验标签格式"]
    Format --> CommitCheck["校验提交一致性"]
    CommitCheck --> MainAncestor{"是否在 main 之上？"}
    MainAncestor -->|否| Reject["拒绝构建"]
    MainAncestor -->|是| CleanCheck["检查工作区是否干净"]
    CleanCheck --> Clean{"工作区干净？"}
    Clean -->|否| Reject
    Clean --> VersionParse["解析 Info.plist 版本"]
    VersionParse --> VersionMatch{"版本与标签一致？"}
    VersionMatch -->|否| Reject
    VersionMatch --> BuildAndPackage["构建并打包"]
    BuildAndPackage --> Publish["二次校验后发布"]
```

**图表来源**
- [mac-devpilot-release.yml:1-162](file://.github/workflows/mac-devpilot-release.yml#L1-L162)

**章节来源**
- [mac-devpilot-release.yml:1-162](file://.github/workflows/mac-devpilot-release.yml#L1-L162)

### 缓存策略与并行执行

当前工作流使用的缓存策略相对简单：

| 组件 | 缓存配置 | 效果 |
|---|---|---|
| Node.js / pnpm | `actions/setup-node@v4` 启用 pnpm 缓存 | 复用 pnpm store |
| Rust | 使用 `dtolnay/rust-toolchain@stable` | 未显式缓存 cargo registry 或 target |
| macOS Runner | 使用 GitHub-hosted `macos-14` / `macos-15` | 依赖与 Xcode 工具链由 Runner 提供 |

并行性体现在：

- `ci.yml` 中的 `web` 与 `rust` job 并行执行。
- `release.yml` 中目前只有一个 `build-macos` job。
- `mac-devpilot-release.yml` 使用 `concurrency.group` 避免同 tag 重复并行。

```mermaid
graph LR
    WebJob["Web Job<br/>Linux Runner"] -->|并行| RustJob["Rust Job<br/>Linux Runner"]
    MacBuild["macOS 构建 Job"] -->|串行| Collect["产物收集"]
    Collect --> ReleaseCreate["创建 Release"]
```

**图表来源**
- [ci.yml:1-35](file://.github/workflows/ci.yml#L1-L35)
- [release.yml:1-116](file://.github/workflows/release.yml#L1-L116)
- [mac-devpilot-release.yml:1-162](file://.github/workflows/mac-devpilot-release.yml#L1-L162)

**章节来源**
- [ci.yml:1-35](file://.github/workflows/ci.yml#L1-L35)
- [release.yml:1-116](file://.github/workflows/release.yml#L1-L116)
- [mac-devpilot-release.yml:1-162](file://.github/workflows/mac-devpilot-release.yml#L1-L162)

## 依赖关系分析

### 工作流与代码模块的关系

```mermaid
graph TB
    CI[".github/workflows/ci.yml"] --> WebModule["it-tools 前端"]
    CI --> PluginSDK["@tooldock/plugin-sdk"]
    CI --> TauriLib["apps/desktop/src-tauri Rust 库"]
    Release[".github/workflows/release.yml"] --> TauriApp["ToolDock Tauri 应用"]
    Release --> WebDist["Vite 前端产物"]
    MacDevPilot[".github/workflows/mac-devpilot.yml"] --> SwiftApp["apps/mac-devpilot Swift 应用"]
    MacDevPilotRelease[".github/workflows/mac-devpilot-release.yml"] --> SwiftRelease["Swift 应用发布产物"]
```

**图表来源**
- [ci.yml:1-35](file://.github/workflows/ci.yml#L1-L35)
- [release.yml:1-116](file://.github/workflows/release.yml#L1-L116)
- [mac-devpilot.yml:1-47](file://.github/workflows/mac-devpilot.yml#L1-L47)
- [mac-devpilot-release.yml:1-162](file://.github/workflows/mac-devpilot-release.yml#1-L162)

### 前端与 Tauri 构建依赖

| 层级 | 依赖 | 说明 |
|---|---|---|
| Tauri 应用 | Vite 前端 | `beforeBuildCommand` 调用 `pnpm --filter it-tools exec vite build` |
| Tauri 应用 | Rust 库 | `tooldock_lib` 提供 native 能力 |
| Tauri 插件 | shell、single-instance、global-shortcut、autostart | 桌面应用所需功能 |
| 发布脚本 | `lipo`、`ditto`、`shasum` | macOS 平台原生工具 |

**章节来源**
- [tauri.conf.json:1-41](file://apps/desktop/src-tauri/tauri.conf.json#L1-L41)
- [Cargo.toml:1-28](file://apps/desktop/src-tauri/Cargo.toml#L1-L28)
- [release.yml:1-116](file://.github/workflows/release.yml#L1-L116)

## 性能与并行优化

### 当前优化点

- Web 与 Rust 测试并行执行，缩短 CI 总时长。
- pnpm 缓存减少依赖安装时间。
- macOS 构建在专用 Runner 上执行，避免 Linux Runner 无法构建 macOS 应用的问题。
- Mac DevPilot Release 使用并发组防止重复 tag 构建。

### 建议优化方向

| 优化项 | 建议 | 收益 |
|---|---|---|
| Rust 缓存 | 缓存 `~/.cargo/registry` 与 `target` | 减少 Rust 依赖下载与编译时间 |
| Node 缓存 | 显式缓存 pnpm store 键名 | 提高多 job 间缓存命中率 |
| 构建矩阵 | 如需支持 Windows/Linux，增加 `matrix` 维度 | 扩大多平台覆盖 |
| 增量构建 | 根据 changed files 跳过无关 job | 降低 PR 频繁触发的成本 |
| 超时保护 | 为长时间 job 设置 `timeout-minutes` | 防止卡住 runner |

[本节为通用指导，不直接分析具体文件]

## 本地测试与质量门禁

### 根项目脚本

`package.json` 提供了常用命令，适合在本地复现 CI 行为：

| 脚本 | 用途 |
|---|---|
| `pnpm test:unit` | 运行 it-tools 单元测试 |
| `pnpm test:plugins` | 运行 plugin-sdk 测试 |
| `pnpm desktop:test` | 运行 Tauri Rust 库测试 |
| `pnpm test:all` | 组合运行 Web 单元测试、插件测试与 Rust 库测试 |
| `pnpm web:build` | 构建前端 |
| `pnpm tauri:build` | 构建 Tauri 桌面应用 |
| `pnpm desktop:build:universal` | 构建 Universal 桌面应用 |

### 推荐本地执行顺序

1. 安装依赖：`pnpm install`
2. 运行 Web 单元测试：`pnpm test:unit`
3. 运行插件 SDK 测试：`pnpm test:plugins`
4. 运行 Rust 库测试：`pnpm desktop:test`
5. 构建前端：`pnpm web:build`
6. 构建 Tauri 应用：`pnpm tauri:build`
7. 构建 Universal 应用：`pnpm desktop:build:universal` 或使用 `scripts/build-macos-universal.sh`

### 预提交钩子与质量门禁

当前仓库未在本项目中看到 `.pre-commit-config.yaml`、`husky` 或类似预提交钩子配置。质量门禁主要通过以下方式实现：

- CI 中的单元测试与 Rust 测试。
- Mac DevPilot Release 的严格标签、版本与资产校验。
- Tauri 发布脚本生成的 SHA-256 校验文件。

建议在后续迭代中补充：

- 本地 lint、格式化、类型检查。
- pre-commit 钩子统一执行质量检查。
- PR 分支强制要求 CI 全部通过。
- 发布分支禁止直接 push，只能通过合并到 `main` 或打 tag 触发。

**章节来源**
- [package.json:1-33](file://package.json#L1-L33)
- [mac-devpilot-release.yml:1-162](file://.github/workflows/mac-devpilot-release.yml#L1-L162)
- [release.yml:1-116](file://.github/workflows/release.yml#L1-L116)

## 故障排查指南

### 常见 CI 问题与解决方案

| 现象 | 可能原因 | 解决方案 |
|---|---|---|
| pnpm 依赖下载失败 | 网络不稳定或镜像不可用 | 配置国内 npm/pnpm 镜像；重试 `pnpm install` |
| Node.js 版本不匹配 | 引擎约束与 Runner 版本不一致 | 使用 `actions/setup-node@v4` 固定版本 |
| Rust 目标缺失 | 未安装 `aarch64-apple-darwin` 或 `x86_64-apple-darwin` | 显式执行 `rustup target add` |
| Tauri 构建失败 | 前端未构建或环境变量缺失 | 先运行 `vite build`，再运行 Tauri 构建 |
| macOS 签名失败 | Apple/Tauri secret 未配置或过期 | 检查仓库 Secrets，确认证书、Team ID、Apple ID 有效 |
| Release 被拒绝 | 已有同名 Release 或资产不一致 | 删除草稿 Release 或修正资产集合 |
| Mac DevPilot 版本校验失败 | `Info.plist` 版本与 tag 不一致 | 同步更新 `CFBundleShortVersionString` 与 tag |
| 构建超时 | macOS 构建时间过长 | 增加 `timeout-minutes`，优化缓存与并行 |
| 产物为空 | `find` 未匹配到 bundle 目录 | 确认 Tauri 输出路径和文件名 |
| SHA-256 校验失败 | 产物损坏或遗漏文件 | 重新构建并比对 `SHA256SUMS.txt` |

### 依赖下载失败的定位步骤

1. 查看 CI 日志中 pnpm 或 npm 的安装输出。
2. 检查是否启用了缓存。
3. 确认 Node.js 版本是否符合 `package.json` 的 `engines`。
4. 在本地执行相同命令，观察是否能复现。
5. 如网络受限，切换镜像源或代理。

### 构建超时的处理建议

- 为 macOS 构建设置合理超时。
- 缓存 Rust 与 Node 依赖。
- 拆分长耗时任务为多个 job。
- 避免每次构建都执行不必要的清理或重装。
- 关注 Runner 负载，必要时迁移到更大规格 Runner。

### 签名与公证失败的处理建议

- 确认 `APPLE_CERTIFICATE`、`APPLE_CERTIFICATE_PASSWORD`、`APPLE_SIGNING_IDENTITY`、`APPLE_TEAM_ID`、`APPLE_ID`、`APPLE_PASSWORD` 均已配置。
- 确认证书未过期且包含正确签名权限。
- 如果仅做内部测试，可接受 ad-hoc 构建。
- 如果需要公开发布，应启用 Developer ID 签名与 notarization。

**章节来源**
- [release.yml:1-116](file://.github/workflows/release.yml#L1-L116)
- [mac-devpilot-release.yml:1-162](file://.github/workflows/mac-devpilot-release.yml#L1-L162)
- [package.json:1-33](file://package.json#L1-L33)

## 扩展、监控与恢复实践

### 自定义流水线扩展

可以在 `.github/workflows` 中新增工作流，例如：

- **多平台构建矩阵**：增加 Windows、Linux 构建 job。
- **覆盖率门禁**：聚合 Web 与插件测试覆盖率，未达标时阻止合并。
- **依赖安全检查**：使用 Dependabot、Renovate 或第三方扫描工具。
- **文档构建**：构建 README、文档站点并部署。
- **Staging 发布**：将非正式构建产物推送到临时存储或内部分发渠道。

### 监控与告警

建议补充：

- GitHub Actions 运行失败通知。
- Release 创建成功或失败通知。
- 长期失败 job 的告警规则。
- Artifact 大小异常检测。
- Release 资产数量与 SHA-256 不一致告警。

### 故障恢复最佳实践

- 保留每次 Release 的 Artifact，便于回滚下载。
- 发布前创建草稿 Release，校验成功后再取消草稿。
- 避免覆盖已有 Release，防止误删历史产物。
- 将敏感信息放入 GitHub Secrets，不要写入工作流或日志。
- 使用最小权限原则，例如 Mac DevPilot Release 仅授予必要 `contents` 权限。
- 对关键构建步骤增加重试逻辑与超时保护。
- 对重要产物生成并归档 `release-provenance.json` 等溯源文件。

**本节为通用指导，不直接分析具体文件**

## 结论

该项目的 CI/CD 设计清晰区分了“快速检查”和“macOS 专用构建”，并通过两个不同的发布流水线分别服务 ToolDock 与 Mac DevPilot：

- `ci.yml` 保证 Web、插件 SDK 和 Rust 库的基础质量。
- `release.yml` 负责 ToolDock 的 macOS Universal 构建与 GitHub Release。
- `mac-devpilot.yml` 提供 Mac DevPilot 的日常构建与验证。
- `mac-devpilot-release.yml` 提供严格版本、提交与资产校验的正式发布通道。

未来可进一步引入 Rust 缓存、覆盖率门禁、预提交钩子、多平台矩阵和监控告警，使整个流水线更安全、更快、更可观测。