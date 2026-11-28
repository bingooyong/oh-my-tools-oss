# Tauri 桌面应用打包

<cite>
**本文引用的文件**   
- [apps/desktop/src-tauri/tauri.conf.json](file://apps/desktop/src-tauri/tauri.conf.json)
- [apps/desktop/src-tauri/Cargo.toml](file://apps/desktop/src-tauri/Cargo.toml)
- [apps/desktop/src-tauri/build.rs](file://apps/desktop/src-tauri/build.rs)
- [apps/desktop/src-tauri/capabilities/default.json](file://apps/desktop/src-tauri/capabilities/default.json)
- [apps/desktop/src-tauri/src/main.rs](file://apps/desktop/src-tauri/src/main.rs)
- [apps/desktop/package.json](file://apps/desktop/package.json)
- [.github/workflows/release.yml](file://.github/workflows/release.yml)
- [.github/workflows/mac-devpilot-release.yml](file://.github/workflows/mac-devpilot-release.yml)
- [scripts/build-macos-universal.sh](file://scripts/build-macos-universal.sh)
- [docs/05-release/code-signing.md](file://docs/05-release/code-signing.md)
- [docs/05-release/macos-universal.md](file://docs/05-release/macos-universal.md)
- [docs/adr/0003-tauri-desktop-shell.md](file://docs/adr/0003-tauri-desktop-shell.md)
</cite>

## 目录
1. [简介](#简介)
2. [项目结构](#项目结构)
3. [核心构建组件](#核心构建组件)
4. [架构总览](#架构总览)
5. [详细组件分析](#详细组件分析)
6. [依赖与编译关系分析](#依赖与编译关系分析)
7. [平台差异与打包注意事项](#平台差异与打包注意事项)
8. [Rust 环境配置要求](#rust-环境配置要求)
9. [常见编译错误与排错](#常见编译错误与排错)
10. [性能与优化建议](#性能与优化建议)
11. [结论](#结论)

## 简介
本文围绕 `apps/desktop` 中的 Tauri 2 桌面应用，系统说明其打包流程、Rust 编译过程、Tauri 配置、能力权限模型以及不同平台的发布差异。该项目是一个以 macOS 菜单栏工具为主的桌面外壳：前端位于 `apps/web`，通过 Vite 开发或构建；Rust 侧使用 Tauri 2 提供窗口、托盘、全局快捷键和自启动等能力，并通过 GitHub Actions 输出 macOS 通用二进制。

## 项目结构
本项目采用多包工作区结构，桌面端位于 `apps/desktop`，其中：
- `package.json` 定义 Tauri CLI 脚本与 Node 依赖。
- `src-tauri` 是 Rust/Tauri 工程根，包含 Cargo 配置、构建脚本、Tauri 配置、能力声明和 Rust 源码。
- `web/dist` 是 Vite 构建产物，由 Tauri 在打包时作为前端资源加载。
- CI 工作流在 `.github/workflows/release.yml` 中触发 macOS 通用构建与发布。
- ADR 文档记录 Tauri 2 外壳的选型决策。

```mermaid
graph TB
    Root["仓库根"] --> Desktop["apps/desktop<br/>Tauri 2 外壳"]
    Root --> Web["apps/web<br/>Vite 前端"]
    Root --> CI[".github/workflows/release.yml<br/>CI 发布流程"]
    Root --> Scripts["scripts/build-macos-universal.sh<br/>本地通用构建脚本"]
    Desktop --> TauriConf["src-tauri/tauri.conf.json"]
    Desktop --> Cargo["src-tauri/Cargo.toml"]
    Desktop --> BuildRs["src-tauri/build.rs"]
    Desktop --> Cap["src-tauri/capabilities/default.json"]
    Desktop --> MainRs["src-tauri/src/main.rs"]
    Web --> Dist["web/dist<br/>Vite 构建产物"]
    CI --> Artifacts["GitHub Release 产物"]
    Scripts --> Dist
```

**图示来源**
- [apps/desktop/package.json:1-17](file://apps/desktop/package.json#L1-L17)
- [apps/desktop/src-tauri/tauri.conf.json:1-41](file://apps/desktop/src-tauri/tauri.conf.json#L1-L41)
- [apps/desktop/src-tauri/Cargo.toml:1-28](file://apps/desktop/src-tauri/Cargo.toml#L1-L28)
- [apps/desktop/src-tauri/build.rs:1-3](file://apps/desktop/src-tauri/build.rs#L1-L3)
- [apps/desktop/src-tauri/capabilities/default.json:1-14](file://apps/desktop/src-tauri/capabilities/default.json#L1-L14)
- [apps/desktop/src-tauri/src/main.rs:1-5](file://apps/desktop/src-tauri/src/main.rs#L1-L5)
- [.github/workflows/release.yml:1-116](file://.github/workflows/release.yml#L1-L116)
- [scripts/build-macos-universal.sh:1-39](file://scripts/build-macos-universal.sh#L1-L39)

**章节来源**
- [apps/desktop/package.json:1-17](file://apps/desktop/package.json#L1-L17)
- [apps/desktop/src-tauri/tauri.conf.json:1-41](file://apps/desktop/src-tauri/tauri.conf.json#L1-L41)
- [docs/adr/0003-tauri-desktop-shell.md:1-9](file://docs/adr/0003-tauri-desktop-shell.md#L1-L9)

## 核心构建组件
本节聚焦五个关键文件：Tauri 配置、Cargo 配置、构建脚本、能力声明、Rust 入口。

| 文件 | 职责 | 对打包的影响 |
|---|---|---|
| `tauri.conf.json` | 定义产品名称、版本、标识符、前端构建命令、开发地址、窗口和安全策略、打包目标和图标 | 决定 Tauri 如何构建前端、打包哪些资源、生成哪个 `.app` |
| `Cargo.toml` | 定义 Rust 包元数据、依赖、特性开关、发布优化选项 | 决定 Rust 编译产物、链接行为、是否启用托盘等能力 |
| `build.rs` | 调用 `tauri_build::build()` | 触发 Tauri 代码生成，将配置和能力转换为 Rust 可识别类型 |
| `capabilities/default.json` | 声明默认能力、作用窗口和允许的能力权限 | 控制前端和后端能访问的系统资源 |
| `main.rs` | Windows 子系统控制与应用入口 | 决定 Windows 下隐藏控制台并调用库函数启动应用 |

**章节来源**
- [apps/desktop/src-tauri/tauri.conf.json:1-41](file://apps/desktop/src-tauri/tauri.conf.json#L1-L41)
- [apps/desktop/src-tauri/Cargo.toml:1-28](file://apps/desktop/src-tauri/Cargo.toml#L1-L28)
- [apps/desktop/src-tauri/build.rs:1-3](file://apps/desktop/src-tauri/build.rs#L1-L3)
- [apps/desktop/src-tauri/capabilities/default.json:1-14](file://apps/desktop/src-tauri/capabilities/default.json#L1-L14)
- [apps/desktop/src-tauri/src/main.rs:1-5](file://apps/desktop/src-tauri/src/main.rs#L1-L5)

## 架构总览
Tauri 2 桌面应用的构建分为前端构建、Rust 编译、Tauri 打包三个阶段。前端由 Vite 构建到 `web/dist`，Rust 侧通过 `tauri.conf.json` 读取该目录；`build.rs` 触发 Tauri 代码生成；最终由 Tauri CLI 输出 macOS 应用程序、DMG 和其他目标产物。

```mermaid
sequenceDiagram
    participant Dev as "开发者"
    participant PNPM as "pnpm"
    participant Vite as "Vite"
    participant TauriCLI as "Tauri CLI"
    participant Cargo as "Cargo/Rustc"
    participant Builder as "tauri-build"
    participant Bundle as "Tauri 打包器"

    Dev->>PNPM: 执行 tauri build
    PNPM->>TauriCLI: 调用 tauri build
    TauriCLI->>Vite: 执行 beforeBuildCommand
    Vite-->>TauriCLI: 生成 web/dist
    TauriCLI->>Builder: 运行 build.rs
    Builder-->>Cargo: 生成 Tauri 相关 Rust 代码
    Cargo-->>Bundle: 编译 Rust 二进制
    Bundle-->>Dev: 输出 .app / .dmg / 其他产物
```

**图示来源**
- [apps/desktop/package.json:6-12](file://apps/desktop/package.json#L6-L12)
- [apps/desktop/src-tauri/tauri.conf.json:5-11](file://apps/desktop/src-tauri/tauri.conf.json#L5-L11)
- [apps/desktop/src-tauri/build.rs:1-3](file://apps/desktop/src-tauri/build.rs#L1-L3)
- [.github/workflows/release.yml:38-48](file://.github/workflows/release.yml#L38-L48)

## 详细组件分析

### Tauri 配置文件：`tauri.conf.json`
该文件是 Tauri 打包的核心配置，涵盖以下方面：

| 配置段 | 作用 | 当前实现要点 |
|---|---|---|
| 应用元数据 | `productName`、`version`、`identifier` | 产品名为 ToolDock，版本为 0.1.1，Bundle ID 为 `com.bingooyong.tooldock` |
| `build` | 前端构建命令和静态资源目录 | 开发模式使用 Vite 在本地端口 5174 启动；生产构建使用 Vite 构建到 `../../web/dist` |
| `app.windows` | 窗口列表 | 定义一个主窗口，标签为 `main`，尺寸 1100×760，可调整大小，非全屏，可见 |
| `app.security.csp` | 内容安全策略 | 限制资源来源，允许 IPC、内联样式、内联脚本等 |
| `bundle` | 打包目标、图标、平台设置 | 启用打包，目标为全部平台；macOS 最低系统版本为 12.0 |

需要注意：
- `beforeBuildCommand` 会在每次 Tauri 构建前执行 Vite 构建，因此前端变更会重新构建。
- `frontendDist` 指向仓库上层的 `web/dist`，避免重复拷贝逻辑。
- 当前仅显式启用 `all` 打包目标；实际 CI 中通过 `--target universal-apple-darwin` 指定 macOS 通用目标。
- 图标路径使用相对 `icons/` 目录下的 PNG 文件，缺失会导致打包失败。

**章节来源**
- [apps/desktop/src-tauri/tauri.conf.json:1-41](file://apps/desktop/src-tauri/tauri.conf.json#L1-L41)

### Rust 依赖与编译选项：`Cargo.toml`
Cargo 配置定义了 Rust 包的元数据和依赖：

| 字段 | 含义 | 影响 |
|---|---|---|
| `name`、`version`、`edition`、`rust-version` | Rust 包元数据 | 包名 `tooldock`，Rust 版本要求 1.77.2 |
| `[lib] crate-type` | 库类型 | 同时生成静态库、动态库和 RLib，便于被其他 Rust 代码或外部系统集成 |
| `tauri` 特性 | 启用托盘图标和 PNG 图像解码 | 支持系统托盘和托盘图标显示 |
| `tauri-plugin-*` | Tauri 插件 | 启用 shell、单实例、全局快捷键、自启动 |
| `serde`、`serde_json` | 序列化 | 用于配置、事件或插件数据交换 |
| `[profile.release]` | 发布优化 | 关闭 panic 恢复、开启 LTO、减少 codegen units，提升体积和性能 |

风险点：
- `panic = "abort"` 意味着发布模式下不执行 panic 清理，适合追求稳定性的原生应用，但调试信息可能减少。
- `codegen-units = 1` 与 `lto = true` 会显著增加编译时间，但通常能获得更小的二进制和更好性能。

**章节来源**
- [apps/desktop/src-tauri/Cargo.toml:1-28](file://apps/desktop/src-tauri/Cargo.toml#L1-L28)

### 构建脚本：`build.rs`
构建脚本非常简洁，只调用 `tauri_build::build()`。它的作用不是复制前端资源，而是让 Tauri 在 Rust 编译阶段生成类型安全的 API 绑定和配置常量。前端资源复制由 Tauri 根据 `tauri.conf.json` 自动完成。

```mermaid
flowchart TD
    Start["cargo build 开始"] --> Invoke["执行 build.rs"]
    Invoke --> TauriBuild["调用 tauri_build::build()"]
    TauriBuild --> Generate["生成 Tauri 类型和配置绑定"]
    Generate --> Compile["继续 Rust 编译"]
    Compile --> End["生成 tooldock 二进制"]
```

**图示来源**
- [apps/desktop/src-tauri/build.rs:1-3](file://apps/desktop/src-tauri/build.rs#L1-L3)
- [apps/desktop/src-tauri/Cargo.toml:11-13](file://apps/desktop/src-tauri/Cargo.toml#L11-L13)

**章节来源**
- [apps/desktop/src-tauri/build.rs:1-3](file://apps/desktop/src-tauri/build.rs#L1-L3)
- [apps/desktop/src-tauri/Cargo.toml:11-13](file://apps/desktop/src-tauri/Cargo.toml#L11-L13)

### Tauri 能力系统：`capabilities/default.json`
能力系统是 Tauri 2 的权限模型，用于控制前端和 Rust 后端能调用的功能。

当前默认能力：
- `identifier`: `default`
- `windows`: 作用于主窗口 `main`
- `permissions`:
  - `core:default`：启用 Tauri 核心基础能力
  - `core:tray:default`：允许创建和交互系统托盘
  - `core:window:default`：允许窗口管理
  - `shell:allow-open`：允许打开 URL 或文件

能力系统的意义：
- 最小权限原则：只有显式声明的权限才可用。
- 窗口隔离：能力可以限定到特定窗口标签。
- 扩展性：新增能力需要在能力和权限列表中明确添加。

```mermaid
classDiagram
    class Capability {
        +string identifier
        +list~string~ windows
        +list~string~ permissions
    }
    class DefaultCapability {
        +identifier "default"
        +windows ["main"]
        +permissions [
            "core:default",
            "core:tray:default",
            "core:window:default",
            "shell:allow-open"
        ]
    }
    Capability <|-- DefaultCapability
```

**图示来源**
- [apps/desktop/src-tauri/capabilities/default.json:1-14](file://apps/desktop/src-tauri/capabilities/default.json#L1-L14)

**章节来源**
- [apps/desktop/src-tauri/capabilities/default.json:1-14](file://apps/desktop/src-tauri/capabilities/default.json#L1-L14)

### Rust 入口：`main.rs`
`main.rs` 是应用进程入口：
- 在 Windows 非调试模式下隐藏控制台窗口。
- 调用 `tooldock_lib::run()`，把真正初始化逻辑放在库模块中。

这种设计有利于：
- 复用 Rust 库逻辑。
- 将 UI 生命周期与底层业务解耦。
- 方便测试和二次集成。

**章节来源**
- [apps/desktop/src-tauri/src/main.rs:1-5](file://apps/desktop/src-tauri/src/main.rs#L1-L5)

## 依赖与编译关系分析
Tauri 2 外壳依赖前端构建产物、Rust 标准库、Tauri 运行时和相关插件。下图展示关键依赖关系：

```mermaid
graph LR
    PackageJson["@tooldock/desktop<br/>package.json"] --> TauriCLI["@tauri-apps/cli"]
    TauriCLI --> TauriConf["tauri.conf.json"]
    TauriConf --> Vite["Vite 构建前端"]
    Vite --> WebDist["web/dist"]
    TauriCLI --> Cargo["Cargo 构建 Rust"]
    Cargo --> TauriRuntime["tauri 运行时"]
    Cargo --> Plugins["Tauri 插件"]
    Cargo --> BuildRs["build.rs"]
    BuildRs --> CodeGen["Tauri 代码生成"]
    TauriRuntime --> AppBinary["tooldock 二进制"]
    TauriRuntime --> Bundle["打包 .app/.dmg"]
```

**图示来源**
- [apps/desktop/package.json:1-17](file://apps/desktop/package.json#L1-L17)
- [apps/desktop/src-tauri/tauri.conf.json:1-41](file://apps/desktop/src-tauri/tauri.conf.json#L1-L41)
- [apps/desktop/src-tauri/Cargo.toml:1-28](file://apps/desktop/src-tauri/Cargo.toml#L1-L28)
- [apps/desktop/src-tauri/build.rs:1-3](file://apps/desktop/src-tauri/build.rs#L1-L3)

**章节来源**
- [apps/desktop/package.json:1-17](file://apps/desktop/package.json#L1-L17)
- [apps/desktop/src-tauri/Cargo.toml:1-28](file://apps/desktop/src-tauri/Cargo.toml#L1-L28)

## 平台差异与打包注意事项

### macOS 通用构建
项目明确面向 macOS 通用二进制，同时支持 Apple Silicon 和 Intel：
- 目标三元组：`aarch64-apple-darwin` 和 `x86_64-apple-darwin`。
- 本地构建可通过脚本 `scripts/build-macos-universal.sh` 或 npm script 触发。
- CI 在 `macos-14` 上使用 `universal-apple-darwin` 目标构建。
- 产物包括 `.app`、`.dmg`，并生成 SHA256 校验文件。

```mermaid
flowchart TD
    Start["开始构建"] --> AddTargets["安装 Apple 双架构目标"]
    AddTargets --> InstallPNPM["pnpm install"]
    InstallPNPM --> BuildFrontend["Vite 构建前端"]
    BuildFrontend --> TauriBuild["Tauri 构建通用 macOS"]
    TauriBuild --> CollectArtifacts["收集 .app 和 DMG"]
    CollectArtifacts --> VerifyArch["检查 lipo 架构"]
    VerifyArch --> Done["完成"]
```

**图示来源**
- [scripts/build-macos-universal.sh:1-39](file://scripts/build-macos-universal.sh#L1-L39)
- [.github/workflows/release.yml:18-48](file://.github/workflows/release.yml#L18-L48)

**章节来源**
- [docs/05-release/macos-universal.md:1-45](file://docs/05-release/macos-universal.md#L1-L45)
- [scripts/build-macos-universal.sh:1-39](file://scripts/build-macos-universal.sh#L1-L39)
- [.github/workflows/release.yml:18-48](file://.github/workflows/release.yml#L18-L48)

### CI 发布流程
`release.yml` 的工作流：
- 在 push tag `v*` 或手动触发时运行。
- 安装 pnpm、Node、Rust toolchain，并添加两个 Apple 目标。
- 跳过 Vite 残留类型检查步骤，直接构建前端。
- 使用 Tauri 构建通用 macOS 应用。
- 收集 `.dmg`、`.tar.gz`、`.zip` 和 `.app`。
- 生成 `SHA256SUMS.txt` 并发布到 GitHub Release。

签名和公证：
- 密钥通过 GitHub Secrets 注入。
- 若缺少签名密钥，CI 仍可进行 ad-hoc 或未签名构建，不影响流水线绿色。
- 文档建议保留“软残留策略”，即无密钥时允许未签名构建成功。

**章节来源**
- [.github/workflows/release.yml:1-116](file://.github/workflows/release.yml#L1-L116)
- [docs/05-release/code-signing.md:1-19](file://docs/05-release/code-signing.md#L1-L19)

### 与 Mac DevPilot 发布的区别
另一个工作流 `mac-devpilot-release.yml` 属于独立的 Mac DevPilot 项目，不直接使用 Tauri：
- 基于 Swift/Xcode 工程。
- 使用本地 ad-hoc 签名和自定义打包脚本。
- 产物校验和发布逻辑更严格，包含 provenance 验证。
- 该工作流可作为对比参考，理解 Tauri 项目为何选择更轻量的 macOS 通用构建路径。

**章节来源**
- [.github/workflows/mac-devpilot-release.yml:1-162](file://.github/workflows/mac-devpilot-release.yml#L1-L162)

## Rust 环境配置要求
要成功构建该 Tauri 项目，需要满足以下条件：

| 环境 | 要求 | 说明 |
|---|---|---|
| Rust toolchain | 至少 1.77.2 | `Cargo.toml` 中声明 `rust-version` |
| Apple 目标 | `aarch64-apple-darwin`、`x86_64-apple-darwin` | 通用构建必须提前安装 |
| Xcode CLT | 必需 | 提供 macOS SDK 和链接工具链 |
| Node.js 与 pnpm | Node 22、pnpm 9 | CI 使用这些版本；本地建议使用相近版本 |
| Tauri CLI | `@tauri-apps/cli` ^2 | 通过 npm script 或 pnpm filter 调用 |
| 签名密钥（可选） | Apple Developer ID、Team ID、Tauri updater 私钥 | 用于签名和公证；缺失时可走 ad-hoc 构建 |

常见环境变量：
- `TAURI_SIGNING_PRIVATE_KEY`
- `TAURI_SIGNING_PRIVATE_KEY_PASSWORD`
- `APPLE_CERTIFICATE`
- `APPLE_CERTIFICATE_PASSWORD`
- `APPLE_SIGNING_IDENTITY`
- `APPLE_ID`
- `APPLE_PASSWORD`
- `APPLE_TEAM_ID`

**章节来源**
- [apps/desktop/src-tauri/Cargo.toml:1-10](file://apps/desktop/src-tauri/Cargo.toml#L1-L10)
- [docs/05-release/macos-universal.md:27-45](file://docs/05-release/macos-universal.md#L27-L45)
- [.github/workflows/release.yml:18-48](file://.github/workflows/release.yml#L18-L48)
- [docs/05-release/code-signing.md:1-19](file://docs/05-release/code-signing.md#L1-L19)

## 常见编译错误与排错

| 现象 | 可能原因 | 处理建议 |
|---|---|---|
| `pnpm not found` | 本地未安装 pnpm 或未加入 PATH | 安装 pnpm 或使用 `scripts/build-macos-universal.sh` |
| 缺少 Apple 目标 | 未执行 `rustup target add` | 手动添加 `aarch64-apple-darwin` 和 `x86_64-apple-darwin` |
| Vite 构建失败 | 前端依赖缺失或端口占用 | 先运行 `pnpm install`，确认端口 5174 未被占用 |
| Tauri 找不到前端资源 | `frontendDist` 不存在或路径错误 | 确保已执行 Vite 构建，产物位于 `web/dist` |
| 图标缺失导致打包失败 | `icons/` 下 PNG 文件不完整 | 补齐 32x32、128x128、128x128@2x 和 icon.png |
| 签名失败 | 缺少证书或密钥 | 配置 GitHub Secrets 或本地签名环境 |
| 构建时间过长 | LTO 和 codegen-units=1 | 开发时可临时关闭发布优化，生产保持优化 |
| Windows 控制台闪退 | 非调试模式隐藏控制台但未正确初始化 | 检查 `main.rs` 的 Windows 子系统属性和库入口 |

排查顺序建议：
1. 先确认 Node、pnpm、Rust、Apple 目标是否就绪。
2. 单独运行 Vite 构建，确认前端产物存在。
3. 单独运行 `cargo build`，确认 Rust 编译正常。
4. 再运行 `tauri build`，观察具体失败阶段。
5. 如涉及签名，优先检查 Secrets 和本地 Keychain。

**章节来源**
- [scripts/build-macos-universal.sh:1-39](file://scripts/build-macos-universal.sh#L1-L39)
- [apps/desktop/src-tauri/tauri.conf.json:5-22](file://apps/desktop/src-tauri/tauri.conf.json#L5-L22)
- [apps/desktop/src-tauri/Cargo.toml:1-28](file://apps/desktop/src-tauri/Cargo.toml#L1-L28)
- [apps/desktop/src-tauri/src/main.rs:1-5](file://apps/desktop/src-tauri/src/main.rs#L1-L5)
- [docs/05-release/code-signing.md:1-19](file://docs/05-release/code-signing.md#L1-L19)

## 性能与优化建议
- 保持 `lto = true` 和 `codegen-units = 1` 用于发布构建，以获得更小体积和更好运行性能。
- 开发构建可使用 debug profile，避免 LTO 带来的长编译时间。
- 前端构建应缓存依赖和构建产物，CI 中已启用 pnpm 缓存。
- 仅启用必要能力，减少前端可访问的 API 面，降低安全风险和运行时开销。
- 若未来引入大量 Rust 计算任务，可考虑将重型逻辑放入独立线程或插件进程，避免阻塞 UI。

[本节为通用建议，不直接分析具体代码文件]

## 结论
该 Tauri 2 桌面应用采用清晰的分层架构：前端由 Vite 构建，Rust 侧通过 Tauri 提供桌面能力，并通过 GitHub Actions 自动化构建 macOS 通用二进制。`tauri.conf.json` 是前端与打包行为的中心，`Cargo.toml` 控制 Rust 依赖和优化策略，`build.rs` 负责 Tauri 代码生成，`capabilities/default.json` 实施最小权限模型。对于 macOS 用户和项目维护者，最关键的是确保 Node、pnpm、Rust 和 Apple 目标环境正确，并根据是否需要签名选择合适的构建策略。

[本节为总结性内容，不直接分析具体代码文件]