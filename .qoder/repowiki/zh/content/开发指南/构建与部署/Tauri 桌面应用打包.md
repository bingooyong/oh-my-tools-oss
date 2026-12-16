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
- [apps/mac-devpilot/scripts/generate-app-icon.py](file://apps/mac-devpilot/scripts/generate-app-icon.py)
- [apps/mac-devpilot/MacDevPilot.xcodeproj/project.pbxproj](file://apps/mac-devpilot/MacDevPilot.xcodeproj/project.pbxproj)
- [apps/mac-devpilot/Tests/NativeAlfredHarness/NativeAlfredHarness.swift](file://apps/mac-devpilot/Tests/NativeAlfredHarness/NativeAlfredHarness.swift)
- [apps/mac-devpilot/docs/evidence/GitHubRelease-0.1.1/github-build.json](file://apps/mac-devpilot/docs/evidence/GitHubRelease-0.1.1/github-build.json)
- [apps/mac-devpilot/docs/evidence/GitHubRelease-0.1.1/package.json](file://apps/mac-devpilot/docs/evidence/GitHubRelease-0.1.1/package.json)
- [apps/mac-devpilot/docs/evidence/GitHubRelease-0.1.1/release-provenance.json](file://apps/mac-devpilot/docs/evidence/GitHubRelease-0.1.1/release-provenance.json)
- [apps/mac-devpilot/docs/evidence/GitHubRelease-0.1.1/upload-receipts.json](file://apps/mac-devpilot/docs/evidence/GitHubRelease-0.1.1/upload-receipts.json)
- [apps/mac-devpilot/docs/evidence/GitHubRelease-0.1.1/core-tests.json](file://apps/mac-devpilot/docs/evidence/GitHubRelease-0.1.1/core-tests.json)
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

除 ToolDock 外，仓库还包含一个独立的 Mac DevPilot macOS 应用。它不使用 Tauri，而是一个完整的 Swift/Xcode 工程。最新的 Xcode 工程中新增了 Alfred 工作区集成（`AlfredCommandCoordinator.swift`、`AlfredSettingsViews.swift`、`AlfredWorkflowEditorView.swift`）、确认流程与文件系统监听（`ConfirmationArbiter.swift`、`FileSearchMonitor.swift`）、全局快捷键注册（`GlobalHotKeyRegistry.swift`），以及宠物生态的桥接与界面（`PetCompanionBridge.swift`、`PetMarketController.swift`、`PetSettingsView.swift`）和快速命令面板（`QuickCommandPanel.swift`）。这些源文件在 Tauri 打包之外由 Xcode 独立编译，并为 Alfred 与宠物功能新增 `Tests/NativeAlfredHarness` 原生测试 harness。理解这一“Tauri 外壳 + 原生 Swift 应用”双构建并行的结构，对正确组织打包脚本、签名流水线和发布证据至关重要。

## 项目结构
本项目采用多包工作区结构，桌面端位于 `apps/desktop`，其中：
- `package.json` 定义 Tauri CLI 脚本与 Node 依赖。
- `src-tauri` 是 Rust/Tauri 工程根，包含 Cargo 配置、构建脚本、Tauri 配置、能力声明和 Rust 源码。
- `web/dist` 是 Vite 构建产物，由 Tauri 在打包时作为前端资源加载。
- CI 工作流在 `.github/workflows/release.yml` 中触发 macOS 通用构建与发布。
- ADR 文档记录 Tauri 2 外壳的选型决策。
- `scripts/build-macos-universal.sh` 提供本地可重复的通用构建入口。
- `apps/mac-devpilot/MacDevPilot.xcodeproj` 是一个独立的 Xcode 工程，通过 `project.pbxproj` 管理 Swift 源码、Frameworks 依赖、Resources 和资源生成规则，并包含 `Tools/DevPilotRunner`、`Packages/DevPilotCore` 与 `Packages/DevPilotPetKit` 等多个目标及测试 harness。

```mermaid
graph TB
    Root["仓库根"] --> Desktop["apps/desktop<br/>Tauri 2 外壳"]
    Root --> Web["apps/web<br/>Vite 前端"]
    Root --> MacDevPilot["apps/mac-devpilot<br/>原生 macOS 菜单栏工具"]
    Root --> CI[".github/workflows/release.yml<br/>ToolDock CI"]
    Root --> MacDevPilotCI[".github/workflows/mac-devpilot-release.yml<br/>Mac DevPilot CI"]
    Root --> Scripts["scripts/build-macos-universal.sh<br/>本地通用构建脚本"]
    Desktop --> TauriConf["src-tauri/tauri.conf.json"]
    Desktop --> Cargo["src-tauri/Cargo.toml"]
    Desktop --> BuildRs["src-tauri/build.rs"]
    Desktop --> Cap["src-tauri/capabilities/default.json"]
    Desktop --> MainRs["src-tauri/src/main.rs"]
    Web --> Dist["web/dist<br/>Vite 构建产物"]
    MacDevPilot --> IconGen["scripts/generate-app-icon.py"]
    MacDevPilot --> XcodeProj["Apps/MacDevPilot<br/>Xcode 工程与 Assets.xcassets"]
    MacDevPilot --> AlfredHarness["Tests/NativeAlfredHarness<br/>NativeAlfredHarness.swift"]
    MacDevPilot --> Evidence["docs/evidence/GitHubRelease-0.1.1/*<br/>发布证据"]
    CI --> Artifacts["GitHub Release 产物"]
    MacDevPilotCI --> MacArtifacts["mac-devpilot-release-assets"]
    Scripts --> Dist
```

**图示来源**
- [apps/desktop/package.json:1-17](file://apps/desktop/package.json#L1-L17)
- [apps/desktop/src-tauri/tauri.conf.json:1-41](file://apps/desktop/src-tauri/tauri.conf.json#L1-L41)
- [apps/desktop/src-tauri/Cargo.toml:1-28](file://apps/desktop/src-tauri/Cargo.toml#L1-L28)
- [apps/desktop/src-tauri/build.rs:1-3](file://apps/desktop/src-tauri/build.rs#L1-L3)
- [apps/desktop/src-tauri/capabilities/default.json:1-14](file://apps/desktop/src-tauri/capabilities/default.json#L1-L14)
- [apps/desktop/src-tauri/src/main.rs:1-5](file://apps/desktop/src-tauri/src/main.rs#L1-L5)
- [scripts/build-macos-universal.sh:1-39](file://scripts/build-macos-universal.sh#L1-L39)
- [.github/workflows/mac-devpilot-release.yml:1-166](file://.github/workflows/mac-devpilot-release.yml#L1-L166)
- [apps/mac-devpilot/scripts/generate-app-icon.py:1-20](file://apps/mac-devpilot/scripts/generate-app-icon.py#L1-L20)
- [apps/mac-devpilot/MacDevPilot.xcodeproj/project.pbxproj:1-169](file://apps/mac-devpilot/MacDevPilot.xcodeproj/project.pbxproj#L1-L169)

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

此外，Tauri 打包不关心 `apps/mac-devpilot` 下的 Swift 源文件及其 Xcode 工程；后者由 `mac-devpilot-release.yml` 中的 `build-app.sh` 与 `package-release.py` 分别负责独立编译、ad-hoc 签名和 DMG 封装。两者共享仓库根，但在生命周期上完全解耦。

**章节来源**
- [apps/desktop/src-tauri/tauri.conf.json:1-41](file://apps/desktop/src-tauri/tauri.conf.json#L1-L41)
- [apps/desktop/src-tauri/Cargo.toml:1-28](file://apps/desktop/src-tauri/Cargo.toml#L1-L28)
- [apps/desktop/src-tauri/build.rs:1-3](file://apps/desktop/src-tauri/build.rs#L1-L3)
- [apps/desktop/src-tauri/capabilities/default.json:1-14](file://apps/desktop/src-tauri/capabilities/default.json#L1-L14)
- [apps/desktop/src-tauri/src/main.rs:1-5](file://apps/desktop/src-tauri/src/main.rs#L1-L5)

## 架构总览
Tauri 2 桌面应用的构建分为前端构建、Rust 编译、Tauri 打包三个阶段。前端由 Vite 构建到 `web/dist`，Rust 侧通过 `tauri.conf.json` 读取该目录；`build.rs` 触发 Tauri 代码生成；最终由 Tauri CLI 输出 macOS 应用程序、DMG 和其他目标产物。

同时，Mac DevPilot 代表另一种发布模型：Swift/Xcode 原生工程、本地 ad-hoc 签名、Python 包装脚本负责校验、打包和证据写入，并在 GitHub Actions 中产出带 checksum、provenance 和资产清单的发布包。两者的共同目标是可验证、可复现、可读的 macOS 发布流水线。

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
- `description`: `Phase 1 capabilities (Rust-side tray/hotkey/autostart; minimal frontend surface)`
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
        +string description
    }
    class DefaultCapability {
        +identifier "default"
        +description "Phase 1 capabilities (Rust-side tray/hotkey/autostart; minimal frontend surface)"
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

### Xcode 工程的独立 Swift 构建范围
在 Tauri 外壳之外，`apps/mac-devpilot/MacDevPilot.xcodeproj/project.pbxproj` 定义了三类目标：`MacDevPilot`（菜单栏应用，`com.apple.product-type.application`）、`DevPilotRunner`（辅助命令行工具，`com.apple.product-type.tool`）和 `MacDevPilotUITests`（UI Testing Bundle，`com.apple.product-type.bundle.ui-testing`）。它们共用三个构建阶段：Sources、Frameworks 和 Resources，并依赖 `DevPilotCore`、`DevPilotPetCore`、`DevPilotPetUI` 三个 Swift 本地包。

最新工程中 `PBXGroup`、`PBXBuildFile`、`PBXFileReference` 和 `PBXSourcesBuildPhase` 已同步包含一组新增 Swift 源文件，它们不进入 Tauri 打包流程，而由 Xcode 独立编译为 `MacDevPilot.app`：

| 新增 Swift 源文件 | 所属构建目标 | 职责概述 |
|---|---|---|
| `AlfredCommandCoordinator.swift` | MacDevPilot | 协调 Alfred 工作区命令与快捷方式，串联搜索路由、工作流文档与 HotKey 偏好 |
| `AlfredSettingsViews.swift` | MacDevPilot | 呈现 Alfred 集成相关的首选项视图 |
| `AlfredWorkflowEditorView.swift` | MacDevPilot | 编辑 Alfred 工作流文档 |
| `ConfirmationArbiter.swift` | MacDevPilot | 集中处理需要用户确认的关键操作 |
| `FileSearchMonitor.swift` | MacDevPilot | 监控文件系统变化，支撑快速命令的文件查找场景 |
| `GlobalHotKeyRegistry.swift` | MacDevPilot | 统一管理全局快捷键注册与冲突检测 |
| `PetCompanionBridge.swift` | MacDevPilot | 连接宠物 Companion 能力的 Swift 桥接层 |
| `PetMarketController.swift` | MacDevPilot | 管理宠物市场的数据与状态 |
| `PetSettingsView.swift` | MacDevPilot | 宠物生态首选项视图 |
| `QuickCommandPanel.swift` | MacDevPilot | 快速命令面板，支持 `/find`、`@bot`、`/wf` 等前缀路由与剪贴板搜索 |

`project.pbxproj` 中的 `XCBuildConfiguration` 规定 Debug 与 Release 均使用 Swift 6、严格并发检查、警告即错误；Application Target 开启自动签名、强制签名、Info.plist 输入及 `ASSETCATALOG_COMPILER_APPICON_NAME = AppIcon`。Test Target 则以 `TEST_TARGET_NAME = MacDevPilot` 关联被测应用。

`Tests/NativeAlfredHarness` 新增的原生 harness 提供 `--focus-fixture` 焦点 fixtures 模式和主 harness 模式，通过自定义的 `HarnessLogin`、`HarnessHotKey`、`HarnessClipboardKey` 代理真实的服务协议，验证 QuickCommandPanel 的前缀路由分发、快捷键升级兼容性和剪贴板热键冲突检测，最终将 PASS/FAIL、断言明细与错误栈写入报告 JSON。由于 harness 依赖 `AppKit`、`Carbon.HIToolbox`、`Combine`、`DevPilotCore` 和 `Foundation`，它的编译必须走 Xcode 或 `swift build/test` 体系，不能通过 Tauri 的 Rust 工具链处理。

```mermaid
flowchart TD
    PBX["project.pbxproj<br/>PBXNativeTarget / Sources / Frameworks / Resources"] --> AppTarget["MacDevPilot<br/>菜单栏应用"]
    PBX --> RunnerTarget["DevPilotRunner<br/>辅助工具"]
    PBX --> UITestTarget["MacDevPilotUITests<br/>UI 测试 Bundle"]
    AppTarget --> NewSwift["新增 10 个 Swift 源文件<br/>Alfred / Confirmation / FileSearch<br/>GlobalHotKey / Pet / QuickCommand"]
    NewSwift --> Harness["Tests/NativeAlfredHarness<br/>NativeAlfredHarness.swift"]
    Harness --> Report["PASS/FAIL + assertions report"]
```

**图示来源**
- [apps/mac-devpilot/MacDevPilot.xcodeproj/project.pbxproj:1-169](file://apps/mac-devpilot/MacDevPilot.xcodeproj/project.pbxproj#L1-L169)
- [apps/mac-devpilot/Tests/NativeAlfredHarness/NativeAlfredHarness.swift:1-200](file://apps/mac-devpilot/Tests/NativeAlfredHarness/NativeAlfredHarness.swift#L1-L200)

**章节来源**
- [apps/mac-devpilot/MacDevPilot.xcodeproj/project.pbxproj:1-169](file://apps/mac-devpilot/MacDevPilot.xcodeproj/project.pbxproj#L1-L169)
- [apps/mac-devpilot/Tests/NativeAlfredHarness/NativeAlfredHarness.swift:1-200](file://apps/mac-devpilot/Tests/NativeAlfredHarness/NativeAlfredHarness.swift#L1-L200)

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
    XcodeProj["apps/mac-devpilot/MacDevPilot.xcodeproj<br/>project.pbxproj"] --> NativeApp["MacDevPilot.app"]
    NativeApp --> AlfredHarness["Tests/NativeAlfredHarness"]
    MacDevPilotCI[".github/workflows/mac-devpilot-release.yml"] --> NativeApp
```

**图示来源**
- [apps/desktop/package.json:1-17](file://apps/desktop/package.json#L1-L17)
- [apps/desktop/src-tauri/tauri.conf.json:1-41](file://apps/desktop/src-tauri/tauri.conf.json#L1-L41)
- [apps/desktop/src-tauri/Cargo.toml:1-28](file://apps/desktop/src-tauri/Cargo.toml#L1-L28)
- [apps/desktop/src-tauri/build.rs:1-3](file://apps/desktop/src-tauri/build.rs#L1-L3)
- [apps/mac-devpilot/MacDevPilot.xcodeproj/project.pbxproj:1-169](file://apps/mac-devpilot/MacDevPilot.xcodeproj/project.pbxproj#L1-L169)
- [.github/workflows/mac-devpilot-release.yml:1-166](file://.github/workflows/mac-devpilot-release.yml#L1-L166)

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

### Universal DMG 生成与发布证据
对于 Tauri 项目，Universal DMG 主要由 `tauri build --target universal-apple-darwin` 生成，再由 CI 收集、校验并发布。而 Mac DevPilot 项目的 DMG 由 `scripts/build-app.sh` 构建通用 Release、`scripts/package-release.py` 封装，并由 `mac-devpilot-release.yml` 执行严格验证与上传。二者都强调“可审计产物”。

Mac DevPilot 在 `mac-devpilot-release.yml` 中的发布流程如下：
1. 校验 tag 格式、精确 commit、与 `origin/main` 的祖先关系和本地工作树干净。
2. 从 `apps/mac-devpilot/Apps/MacDevPilot/Info.plist` 解析 `CFBundleShortVersionString`，断言其与 tag 一致，并输出 version、commit。
3. 运行 `scripts/doctor.sh` 记录工具链。
4. 安装 tmux 与 Node，并执行单元用例：`scripts/verify.sh unit`，即 `swift test --warnings-as-errors --no-parallel`。
5. 以 `--configuration Release --local` 构建通用 Release，并使用本地 ad-hoc 签名。
6. 调用 `scripts/record-command.py` 记录 `scripts/package-release.py --tag "$RELEASE_TAG"` 的完整命令行、工作目录、时间与输出摘要。
7. 进入 `apps/mac-devpilot/build/release`，用 `shasum -a 256 -c SHA256SUMS.txt` 校验发布包。
8. 上传 `build/release/` 为 release assets，上传 `build/evidence/` 为发布证据。
9. 发布任务在 `ubuntu-latest` 上下载 artifact，再次校验 `SHA256SUMS.txt` 和 `release-provenance.json` 的 sourceCommit、tag、version、sourceDirty，并用 `gh release create` 以 `--verify-tag --draft --latest=false` 创建草稿，最后取消 draft。

`release-provenance.json` 记录了产品名、版本、构建号、tag、sourceCommit、sourceDirty、创建时间、最低 macOS 版本、签名方式、两个可执行文件的 arm64 和 x86_64 架构及 SHA256、payload 清单、DMG 文件名与哈希，以及 signature、universalArchitectures、helperRefusesUnsupportedRequests、dmgReadOnlyMount、mountedPayloadMatchesSource、appLaunched 等验证结果。

`package.json` 记录 `scripts/package-release.py --tag mac-devpilot-v0.1.1 --output-dir ...` 的执行上下文、耗时、操作系统、CPU 架构、退出码、PASS/FAIL 结论、输出文件和输出 SHA256，并在 outputTail 中给出 DMG 名称、SHA256，以及 signature、universalArchitectures、helperRefusesUnsupportedRequests、dmgReadOnlyMount、mountedPayloadMatchesSource、appLaunched 等检查摘要。

`upload-receipts.json` 记录已上传资源的 id、name、size、sha256、state 与浏览器下载地址。`core-tests.json` 记录 swift test 的完整命令行、cwd、起止时间、耗时、exitCode、result 和输出尾行，例如确认 532 个测试、50 个套件成功。

这些 JSON 文件集中在 `apps/mac-devpilot/docs/evidence/GitHubRelease-0.1.1/`，构成独立于二进制之外的可审计证据集。它们不是运行时组件，但在排查 DMG 是否为真实构建产物、架构是否符合预期、签名状态是否正确、checksum 是否与 GitHub 上传一致时非常有价值。

```mermaid
flowchart TD
    Tag["push mac-devpilot-v* 或 workflow_dispatch"] --> VerifyTag["校验 tag、commit、分支祖先、Info.plist 版本"]
    VerifyTag --> Doctor["scripts/doctor.sh 记录工具链"]
    Doctor --> CoreTests["swift test --warnings-as-errors --no-parallel"]
    CoreTests --> BuildRel["build-app.sh Release local 通用构建"]
    BuildRel --> RecordCmd["record-command.py 记录 package-release.py 参数"]
    RecordCmd --> Pack["package-release.py 生成 DMG 与 payload 清单"]
    Pack --> SumCheck["shasum -a 256 -c SHA256SUMS.txt"]
    SumCheck --> UploadArtifacts["上传 release assets"]
    SumCheck --> UploadEvidence["上传 build/evidence 证据"]
    UploadEvidence --> Publish["Ubuntu 二次校验 provenance 并 gh release create"]
```

**图示来源**
- [.github/workflows/mac-devpilot-release.yml:27-162](file://.github/workflows/mac-devpilot-release.yml#L27-L162)
- [apps/mac-devpilot/docs/evidence/GitHubRelease-0.1.1/release-provenance.json:1-50](file://apps/mac-devpilot/docs/evidence/GitHubRelease-0.1.1/release-provenance.json#L1-L50)
- [apps/mac-devpilot/docs/evidence/GitHubRelease-0.1.1/package.json:1-41](file://apps/mac-devpilot/docs/evidence/GitHubRelease-0.1.1/package.json#L1-L41)
- [apps/mac-devpilot/docs/evidence/GitHubRelease-0.1.1/upload-receipts.json:1-26](file://apps/mac-devpilot/docs/evidence/GitHubRelease-0.1.1/upload-receipts.json#L1-L26)
- [apps/mac-devpilot/docs/evidence/GitHubRelease-0.1.1/core-tests.json:1-42](file://apps/mac-devpilot/docs/evidence/GitHubRelease-0.1.1/core-tests.json#L1-L42)

需要注意的是，当前 `github-build.json` 中的 hosted action run status 为 completed、conclusion 为 failure，原因是账户支付或消费额度问题导致托管作业未真正完成构建。该文件保留了 fallback 说明，提醒维护者优先信任本地 clean tag 构建、test、package、checksum 的结果，不要把 hosted CI 的单一运行视为唯一可信源。

**章节来源**
- [.github/workflows/mac-devpilot-release.yml:1-166](file://.github/workflows/mac-devpilot-release.yml#L1-L166)
- [apps/mac-devpilot/docs/evidence/GitHubRelease-0.1.1/github-build.json:1-21](file://apps/mac-devpilot/docs/evidence/GitHubRelease-0.1.1/github-build.json#L1-L21)
- [apps/mac-devpilot/docs/evidence/GitHubRelease-0.1.1/release-provenance.json:1-50](file://apps/mac-devpilot/docs/evidence/GitHubRelease-0.1.1/release-provenance.json#L1-L50)
- [apps/mac-devpilot/docs/evidence/GitHubRelease-0.1.1/package.json:1-41](file://apps/mac-devpilot/docs/evidence/GitHubRelease-0.1.1/package.json#L1-L41)
- [apps/mac-devpilot/docs/evidence/GitHubRelease-0.1.1/upload-receipts.json:1-26](file://apps/mac-devpilot/docs/evidence/GitHubRelease-0.1.1/upload-receipts.json#L1-L26)
- [apps/mac-devpilot/docs/evidence/GitHubRelease-0.1.1/core-tests.json:1-42](file://apps/mac-devpilot/docs/evidence/GitHubRelease-0.1.1/core-tests.json#L1-L42)

### AppIcon 资源生成与 Xcode 构建
Mac DevPilot 的 AppIcon 由 Python 脚本 `apps/mac-devpilot/scripts/generate-app-icon.py` 生成，产物位于 `apps/mac-devpilot/Apps/MacDevPilot/Assets.xcassets/AppIcon.appiconset/`。脚本并不直接写入 `Icons/` 目录，而是输出 `icon_16x16.png`、`icon_16x16@2x.png`、`icon_32x32.png`、`icon_32x32@2x.png`、`icon_128x128.png`、`icon_128x128@2x.png`、`icon_256x256.png`、`icon_256x256@2x.png`、`icon_512x512.png`、`icon_512x512@2x.png`，并再生成对应的 `Contents.json`。

Xcode 工程通过 `ASSETCATALOG_COMPILER_APPICON_NAME = AppIcon` 引用该资源目录：
- Debug 与 Release 构建配置都指定 `ASSETCATALOG_COMPILER_APPICON_NAME` 为 `AppIcon`。
- `project.pbxproj` 将 `Assets.xcassets` 加入 Resources 构建阶段。
- `Info.plist` 作为 Info plist 输入参与构建，版本号通过 git tag 与 bundle version 的一致性校验间接保护。

生成的每个 PNG 都会经过 `validate_png` 检查：必须是 RGBA、正方形像素、四角透明、且 1024 版本不得超出 macOS 阴影安全边界（60..964）。小图标使用带光学缩放的小字体前景 SVG，大图标使用完整高光、阴影和投影。最终还会生成一张明暗 Finder 对照预览图。

```mermaid
flowchart TD
    Run["python3 generate-app-icon.py"] --> Mkdir["创建 AppIcon.appiconset"]
    Mkdir --> MaskSvg["生成 1024px squircle mask SVG"]
    MaskSvg --> RenderMask["rsvg-convert 导出 mask-1024.png"]
    RenderMask --> TileBase["构造双层高斯阴影+渐变底砖"]
    TileBase --> FGStandard["生成标准前景 SVG"]
    TileBase --> FGSmall["生成小图标光学修正 SVG"]
    FGStandard --> RenderFG["rsvg-convert 逐尺寸渲染 PNG"]
    FGSmall --> RenderFG
    RenderFG --> Compose["图层合成并 LANCZOS 缩放到目标尺寸"]
    Compose --> Validate["验证 RGBA、像素、四角透明、阴影边界"]
    Validate --> WriteJSON["写入 Contents.json"]
    WriteJSON --> Preview["生成明暗 Finder 预览页"]
```

**图示来源**
- [apps/mac-devpilot/scripts/generate-app-icon.py:15-32](file://apps/mac-devpilot/scripts/generate-app-icon.py#L15-L32)
- [apps/mac-devpilot/scripts/generate-app-icon.py:43-57](file://apps/mac-devpilot/scripts/generate-app-icon.py#L43-L57)
- [apps/mac-devpilot/scripts/generate-app-icon.py:300-342](file://apps/mac-devpilot/scripts/generate-app-icon.py#L300-L342)
- [apps/mac-devpilot/scripts/generate-app-icon.py:344-405](file://apps/mac-devpilot/scripts/generate-app-icon.py#L344-L405)
- [apps/mac-devpilot/Apps/MacDevPilot/Assets.xcassets/AppIcon.appiconset/Contents.json:1-68](file://apps/mac-devpilot/Apps/MacDevPilot/Assets.xcassets/AppIcon.appiconset/Contents.json#L1-L68)
- [apps/mac-devpilot/MacDevPilot.xcodeproj/project.pbxproj:32-117](file://apps/mac-devpilot/MacDevPilot.xcodeproj/project.pbxproj#L32-L117)

如果更新图标，应重新运行脚本并确保 Git 提交包含新 PNG 和新的 `Contents.json`。若脚本缺失 `rsvg-convert`、Pillow、numpy 等依赖，则无法生成产物，Xcode 构建可能因缺少对应尺寸的 appiconset 资源而出错或在 Finder、菜单栏显示不完整图标。

**章节来源**
- [apps/mac-devpilot/scripts/generate-app-icon.py:1-405](file://apps/mac-devpilot/scripts/generate-app-icon.py#L1-L405)
- [apps/mac-devpilot/Apps/MacDevPilot/Assets.xcassets/AppIcon.appiconset/Contents.json:1-68](file://apps/mac-devpilot/Apps/MacDevPilot/Assets.xcassets/AppIcon.appiconset/Contents.json#L1-L68)
- [apps/mac-devpilot/MacDevPilot.xcodeproj/project.pbxproj:32-117](file://apps/mac-devpilot/MacDevPilot.xcodeproj/project.pbxproj#L32-L117)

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
- 产物校验和发布逻辑更严格，包含 provenance、checksum 清单、asset 集合断言和资源上传回执。
- 证据文件集中保存在 `docs/evidence/GitHubRelease-0.1.1/`，可作为 Tauri 项目在需要更高证明力时的参考模板。

新增的 `Tests/NativeAlfredHarness`、`Tests/NativePetHarness`、`Tests/NativePetMarketHarness` 原生 harness 属于 Swift 测试体系，由 `swift test --warnings-as-errors --no-parallel` 驱动；它们在 macOS runner 上运行，不产生 Tauri 产物，也不影响 `tauri build` 的输出。因此，这两个构建管线应在文档和 CI 中以彼此独立的方式维护，避免误以为新增 Swift 源文件会影响 Tauri 打包路径。

**章节来源**
- [.github/workflows/mac-devpilot-release.yml:1-166](file://.github/workflows/mac-devpilot-release.yml#L1-L166)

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
| `generate-app-icon.py` 依赖缺失 | 缺少 rsvg-convert、Pillow、numpy | 安装 SVG 转 PNG 工具和 Python 图像处理依赖后再运行 |
| `Contents.json` 与 PNG 不一致 | Xcode 资源目录不同步 | 删除旧 PNG 后重新生成，并提交新的 `Contents.json` |
| hosted CI 构建失败但仍需发版 | 托管 runner 被限流或计费异常 | 参考 `release-provenance.json`、`package.json`、`SHAs` 验证本地 clean 构建结果 |
| 新增 Alfred/Pet/QuickCommand Swift 源文件后 Xcode 编译失败 | `project.pbxproj` 未将其列入 PBXBuildFile、PBXFileReference、PBXGroup、PBXSourcesBuildPhase 四个位置 | 对照现有条目补全四项引用，再执行 clean build |
| Alfred harness 提示 `Carbon.HIToolbox`、`AppKit` 找不到 | harness 未纳入 Xcode 测试 target 或缺少依赖 package | 确认 Harness 由独立 harness target 编译，而不是交给 Tauri 的 Rust 编译环节 |
| `swift test` 报语法错误或 strict concurrency 告警 | Swift 6 开启严格并发且警告即错误 | 按 `SWIFT_TREAT_WARNINGS_AS_ERRORS = YES` 的要求修复所有告警 |
| `project.pbxproj` 修改后 Xcode 报索引损坏 | objectVersion 与 Xcode 版本不一致 | 用新版 Xcode 打开并重新保存 `.pbxproj`，不要手工拼接 UUID |

排查顺序建议：
1. 先确认 Node、pnpm、Rust、Apple 目标是否就绪。
2. 单独运行 Vite 构建，确认前端产物存在。
3. 单独运行 `cargo build`，确认 Rust 编译正常。
4. 再运行 `tauri build`，观察具体失败阶段。
5. 如涉及 Mac DevPilot，先用 `scripts/doctor.sh` 和 `scripts/verify.sh unit` 自检工具链与单元测试。
6. 如涉及图标，重新运行 `generate-app-icon.py` 并比较 `Contents.json` 与实际 PNG 尺寸。
7. 如涉及发布，先校验 `SHA256SUMS.txt`、`release-provenance.json`、上传收据，再核对 `gh release` 上的 asset。
8. 如涉及签名，优先检查 Secrets 和本地 Keychain。
9. 如新增 Swift 源文件，请同步检查 `project.pbxproj` 的 PBXBuildFile、PBXFileReference、PBXGroup、PBXSourcesBuildPhase，并按需新增对应 harness target。

**章节来源**
- [scripts/build-macos-universal.sh:1-39](file://scripts/build-macos-universal.sh#L1-L39)
- [apps/desktop/src-tauri/tauri.conf.json:5-22](file://apps/desktop/src-tauri/tauri.conf.json#L5-L22)
- [apps/desktop/src-tauri/Cargo.toml:1-28](file://apps/desktop/src-tauri/Cargo.toml#L1-L28)
- [apps/desktop/src-tauri/src/main.rs:1-5](file://apps/desktop/src-tauri/src/main.rs#L1-L5)
- [apps/mac-devpilot/scripts/generate-app-icon.py:344-405](file://apps/mac-devpilot/scripts/generate-app-icon.py#L344-L405)
- [apps/mac-devpilot/MacDevPilot.xcodeproj/project.pbxproj:1-169](file://apps/mac-devpilot/MacDevPilot.xcodeproj/project.pbxproj#L1-L169)
- [.github/workflows/mac-devpilot-release.yml:73-162](file://.github/workflows/mac-devpilot-release.yml#L73-L162)
- [docs/05-release/code-signing.md:1-19](file://docs/05-release/code-signing.md#L1-L19)

## 性能与优化建议
- 保持 `lto = true` 和 `codegen-units = 1` 用于发布构建，以获得更小体积和更好运行性能。
- 开发构建可使用 debug profile，避免 LTO 带来的长编译时间。
- 前端构建应缓存依赖和构建产物，CI 中已启用 pnpm 缓存。
- 仅启用必要能力，减少前端可访问的 API 面，降低安全风险和运行时开销。
- 若未来引入大量 Rust 计算任务，可考虑将重型逻辑放入独立线程或插件进程，避免阻塞 UI。
- 对原生图标资源而言，应尽量复用脚本生成的 PNG，而不是手工裁剪，从而保证透明度、边界框和分辨率符合 Xcode 资源目录约定。
- 若希望增强 Tauri 发布的可审计性，可参照 Mac DevPilot 的证据模型，在 `release.yml` 中将 checksum、provenance 和上传回执一并上传。
- Swift 侧新增的 Alfred、Pet、QuickCommand 等功能应尽量使用 `ProjectDependency`（如 `DevPilotCore`、`DevPilotPetKit`）而非引入额外 framework，以降低 Linking 时间。
- `tests/unit` 的 `--no-parallel` 策略保证了 Alfred 与宠物功能的 harness 不会互相抢占全局快捷键与剪贴板资源；在大规模并行测试环境中应保持该约束。

[本节为通用建议，不直接分析具体代码文件]

## 结论
该 Tauri 2 桌面应用采用清晰的分层架构：前端由 Vite 构建，Rust 侧通过 Tauri 提供桌面能力，并通过 GitHub Actions 自动化构建 macOS 通用二进制。`tauri.conf.json` 是前端与打包行为的中心，`Cargo.toml` 控制 Rust 依赖和优化策略，`build.rs` 负责 Tauri 代码生成，`capabilities/default.json` 实施最小权限模型。

与此同时，仓库内的 Mac DevPilot 是一个完全不依赖 Tauri 的原生 macOS 菜单栏应用，其 `project.pbxproj` 管理 Swift 源码、框架依赖和资源，并把 Alfred 工作区、确认流程、文件系统监控、全局快捷键、宠物桥接、宠物市场与快速命令面板等内容纳入 Xcode 独立编译链路。最新的 `Tests/NativeAlfredHarness`、`Tests/NativePetHarness`、`Tests/NativePetMarketHarness` 原生 harness 进一步扩展了该链路的断言范围。两条构建管线共享同一仓库，但职责分离：Tauri 负责 ToolDock 外壳，Xcode + Swift 负责 Mac DevPilot 应用与证据化发布。

对于 macOS 用户和项目维护者，最关键的是确保 Node、pnpm、Rust 和 Apple 目标环境正确，并根据是否需要签名选择合适的构建策略；同时不要误以为新增 Swift 源文件或 harness 会改变 `tauri build` 的行为。若需要更强的发布证明力，可参考 Mac DevPilot 的 `mac-devpilot-release.yml`、`release-provenance.json`、`package.json`、`upload-receipts.json`、`core-tests.json` 和 AppIcon 生成管线，把单元测试、checksum、provenance、上传回执和图标资源变更纳入同一可审计链条。

[本节为总结性内容，不直接分析具体代码文件]