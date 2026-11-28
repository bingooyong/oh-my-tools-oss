# Monorepo 结构说明

<cite>
**本文引用的文件**
- [package.json](file://package.json)
- [pnpm-workspace.yaml](file://pnpm-workspace.yaml)
- [README.md](file://README.md)
- [apps/web/package.json](file://apps/web/package.json)
- [apps/desktop/package.json](file://apps/desktop/package.json)
- [apps/desktop/src-tauri/Cargo.toml](file://apps/desktop/src-tauri/Cargo.toml)
- [apps/desktop/src-tauri/tauri.conf.json](file://apps/desktop/src-tauri/tauri.conf.json)
- [apps/mac-devpilot/README.md](file://apps/mac-devpilot/README.md)
- [packages/plugin-sdk/package.json](file://packages/plugin-sdk/package.json)
- [packages/plugin-sdk/src/index.ts](file://packages/plugin-sdk/src/index.ts)
- [packages/plugin-sdk/src/manifest.ts](file://packages/plugin-sdk/src/manifest.ts)
- [packages/plugin-sdk/src/worker-runtime.ts](file://packages/plugin-sdk/src/worker-runtime.ts)
- [plugins/examples/base64-worker/tool.manifest.json](file://plugins/examples/base64-worker/tool.manifest.json)
</cite>

## 目录
1. [引言](#引言)
2. [项目结构](#项目结构)
3. [核心组件](#核心组件)
4. [架构总览](#架构总览)
5. [详细组件分析](#详细组件分析)
6. [依赖关系分析](#依赖关系分析)
7. [构建流程](#构建流程)
8. [性能与可维护性](#性能与可维护性)
9. [故障排查指南](#故障排查指南)
10. [结论](#结论)
11. [附录：新模块最佳实践与命名约定](#附录新模块最佳实践与命名约定)

## 引言
本仓库是 oh-my-tools（亦称 ToolDock）的 monorepo，目标是把原有的 IT-Tools 前端工具集演进为 macOS 本地开发者工具箱，并提供菜单栏应用、桌面外壳和插件化能力。当前采用“完整 fork + strangler monorepo”策略：以 `apps/web` 中的 Vue 3 前端为基线，逐步引入 Tauri 2 桌面外壳、macOS 原生开发助手以及插件体系。

项目通过 pnpm workspace 统一管理多个子应用与共享包，顶层脚本统一暴露常用命令，避免在每个子项目中重复编排安装、类型检查、测试和构建流程。

**章节来源**
- [README.md:1-20](file://README.md#L1-L20)
- [README.md:84-117](file://README.md#L84-L117)

## 项目结构
仓库根目录按职责划分四个主要区域：

| 目录 | 职责 | 关键特征 |
|---|---|---|
| `apps` | 可运行应用程序集合 | 包含 web 前端、Tauri 桌面外壳、macOS 原生助手 |
| `packages` | 共享包与 SDK | 当前已定义 `plugin-sdk`，用于插件契约与运行时协议 |
| `plugins` | 示例插件与插件清单 | 展示 worker 与 iframe 两种插件形态的 manifest |
| `docs` | 产品、架构、发布与开发文档 | ADR、版本规划、macOS 打包与签名说明等 |

```mermaid
graph TB
    Root["仓库根目录<br/>pnpm workspace"] --> Apps["apps：应用程序"]
    Root --> Packages["packages：共享包"]
    Root --> Plugins["plugins：示例插件"]
    Root --> Docs["docs：项目文档"]

    Apps --> Web["apps/web<br/>Vue 3 前端工具集"]
    Apps --> Desktop["apps/desktop<br/>Tauri 2 桌面外壳"]
    Apps --> MacPilot["apps/mac-devpilot<br/>macOS 菜单栏开发助手"]

    Packages --> PluginSdk["packages/plugin-sdk<br/>插件契约与 Worker 运行时"]
    Plugins --> Base64["plugins/examples/base64-worker<br/>Worker 示例插件"]
    Plugins --> Markdown["plugins/examples/markdown-preview<br/>iframe 示例插件"]
```

**图示来源**
- [pnpm-workspace.yaml:1-7](file://pnpm-workspace.yaml#L1-L7)
- [README.md:84-117](file://README.md#L84-L117)

**章节来源**
- [pnpm-workspace.yaml:1-7](file://pnpm-workspace.yaml#L1-L7)
- [README.md:84-117](file://README.md#L84-L117)

## 核心组件
- **apps/web**：基于 Vue 3、Vite、TypeScript 的前端工具集，被 vendored 进该仓库，承担大量在线工具的 UI 与业务逻辑。
- **apps/desktop**：基于 Tauri 2 的桌面外壳，负责启动 web 前端、注册托盘菜单、全局快捷键、自动启动等系统级能力。
- **apps/mac-devpilot**：纯 Swift / SwiftUI 的 macOS 菜单栏应用，管理 dsh、Colima、端口、服务设置等本地开发辅助功能。
- **packages/plugin-sdk**：定义插件清单类型、权限模型、Worker 通信协议和 Worker 运行时，是未来宿主应用加载 JS 插件的契约层。
- **plugins/examples**：示例插件，演示如何声明 `tool.manifest.json` 并实现 worker 或 iframe 入口。

**章节来源**
- [apps/web/package.json:1-30](file://apps/web/package.json#L1-L30)
- [apps/desktop/package.json:1-17](file://apps/desktop/package.json#L1-L17)
- [apps/mac-devpilot/README.md:1-46](file://apps/mac-devpilot/README.md#L1-L46)
- [packages/plugin-sdk/package.json:1-23](file://packages/plugin-sdk/package.json#L1-L23)
- [plugins/examples/base64-worker/tool.manifest.json:1-13](file://plugins/examples/base64-worker/tool.manifest.json#L1-L13)

## 架构总览
从运行时角度看，oh-my-tools 目前形成“web 前端 + 桌面外壳 + 原生助手 + 插件 SDK”四层协作关系：

```mermaid
graph TB
    subgraph "用户界面"
        Web["Web 前端<br/>Vue 3 + Vite"]
        MacPilot["Mac DevPilot<br/>SwiftUI 菜单栏应用"]
    end

    subgraph "桌面壳层"
        Desktop["Desktop Shell<br/>Tauri 2 + Rust"]
    end

    subgraph "扩展与共享"
        PluginSdk["Plugin SDK<br/>清单、协议、Worker 运行时"]
        Examples["示例插件<br/>base64-worker、markdown-preview"]
    end

    subgraph "系统能力"
        System["macOS 系统<br/>托盘、快捷键、自动启动"]
    end

    Web --> Desktop
    MacPilot --> System
    Desktop --> Web
    Desktop -.-> PluginSdk
    Examples --> PluginSdk
```

**图示来源**
- [apps/desktop/src-tauri/tauri.conf.json:1-41](file://apps/desktop/src-tauri/tauri.conf.json#L1-L41)
- [apps/desktop/src-tauri/Cargo.toml:1-28](file://apps/desktop/src-tauri/Cargo.toml#L1-L28)
- [packages/plugin-sdk/src/index.ts:1-3](file://packages/plugin-sdk/src/index.ts#L1-L3)
- [packages/plugin-sdk/src/worker-runtime.ts:1-108](file://packages/plugin-sdk/src/worker-runtime.ts#L1-L108)
- [plugins/examples/base64-worker/tool.manifest.json:1-13](file://plugins/examples/base64-worker/tool.manifest.json#L1-L13)

## 详细组件分析

### apps/web：Vue 3 前端工具集
- 技术栈：Vue 3、Vite、TypeScript、Naive UI、Pinia、Vue Router、i18n、UnoCSS 等。
- 角色：承载 IT-Tools 的大量开发者工具页面，作为 Tauri 外壳嵌入的富客户端界面。
- 工程配置：保留原有 scripts，包括 dev、build、preview、test、typecheck、lint 等。
- 与 monorepo 的关系：在根 `pnpm-workspace.yaml` 中通过 `apps/*` 纳入 workspace；根脚本通过 `--filter it-tools` 调用其命令。

```mermaid
flowchart TD
    Start["进入 apps/web"] --> Install["pnpm install 解析 workspace 依赖"]
    Install --> Dev["vite dev 启动开发服务器"]
    Dev --> Build["vue-tsc 类型检查 + vite build 生产构建"]
    Build --> Dist["输出到 web/dist"]
```

**图示来源**
- [apps/web/package.json:1-60](file://apps/web/package.json#L1-L60)
- [pnpm-lock.yaml:1-80](file://pnpm-lock.yaml#L1-L80)

**章节来源**
- [apps/web/package.json:1-157](file://apps/web/package.json#L1-L157)

### apps/desktop：Tauri 2 桌面外壳
- 技术栈：Rust + Tauri 2 CLI，提供托盘图标、单实例、全局快捷键、自动启动等能力。
- 前端集成：`beforeDevCommand` 启动 web 前端的 Vite 服务，`devUrl` 指向 `http://localhost:5174`。
- 构建产物：`frontendDist` 指向 `../../web/dist`，因此 web 必须先构建或由 Tauri 在构建前触发构建。
- 包名：`@tooldock/desktop`，属于 workspace 中的 desktop 应用。

```mermaid
sequenceDiagram
    participant User as "用户"
    participant Root as "根脚本"
    participant TauriCli as "Tauri CLI"
    participant WebVite as "Web Vite 开发服务器"
    participant App as "ToolDock 桌面应用"

    User->>Root: 执行 tauri:dev
    Root->>TauriCli: 调用 @tooldock/desktop dev
    TauriCli->>WebVite: beforeDevCommand 启动 Vite 5174
    WebVite-->>TauriCli: 开发服务器就绪
    TauriCli->>App: 启动 Tauri 应用窗口
    App->>WebVite: 加载 http://localhost:5174
    App-->>User: 显示 ToolDock 界面
```

**图示来源**
- [package.json:1-33](file://package.json#L1-L33)
- [apps/desktop/package.json:1-17](file://apps/desktop/package.json#L1-L17)
- [apps/desktop/src-tauri/tauri.conf.json:1-41](file://apps/desktop/src-tauri/tauri.conf.json#L1-L41)

**章节来源**
- [apps/desktop/package.json:1-17](file://apps/desktop/package.json#L1-L17)
- [apps/desktop/src-tauri/Cargo.toml:1-28](file://apps/desktop/src-tauri/Cargo.toml#L1-L28)
- [apps/desktop/src-tauri/tauri.conf.json:1-41](file://apps/desktop/src-tauri/tauri.conf.json#L1-L41)

### apps/mac-devpilot：macOS 开发助手
- 技术栈：Swift、SwiftUI、Xcode 项目，使用 Yams 处理 YAML 配置。
- 角色：菜单栏原生应用，管理 dsh、Colima、端口、服务启停、设置窗口、登录自启动等。
- 验证流程：通过 `scripts/doctor.sh`、`scripts/verify.sh` 进行环境检查、单元测试、构建、bundle 校验和冒烟测试。
- 当前状态：README 明确标注部分验收项仍为 BLOCKED，属于渐进式交付的 macOS 原生模块。

```mermaid
flowchart TD
    Setup["macOS 开发环境"] --> Doctor["scripts/doctor.sh 检查环境"]
    Doctor --> Verify["scripts/verify.sh scaffold"]
    Verify --> Build["scripts/build-app.sh Debug/Release"]
    Build --> Open["打开 MacDevPilot.app"]
    Open --> Validate["独立验证：端口、设置窗口、服务行为"]
```

**图示来源**
- [apps/mac-devpilot/README.md:1-46](file://apps/mac-devpilot/README.md#L1-L46)

**章节来源**
- [apps/mac-devpilot/README.md:1-46](file://apps/mac-devpilot/README.md#L1-L46)

### packages/plugin-sdk：插件契约与 Worker 运行时
Plugin SDK 是 oh-my-tools 插件体系的核心抽象，提供三类内容：

| 导出路径 | 职责 |
|---|---|
| `manifest.ts` | 定义插件清单类型、权限枚举、清单校验逻辑 |
| `worker-protocol.ts` | 定义 Worker 请求与响应协议类型（由 index 统一导出） |
| `worker-runtime.ts` | 提供 `PluginWorkerRuntime`，支持注册方法、超时控制、取消、权限断言 |

```mermaid
classDiagram
    class PluginManifestV1 {
        +number schemaVersion
        +string id
        +string name
        +string version
        +string description
        +string author
        +string runtime
        +string entry
        +string[] keywords
        +string[] permissions
        +number timeoutMs
        +string homepage
        +string license
    }

    class ManifestValidationResult {
        +boolean ok
        +string[] errors
        +PluginManifestV1 manifest
    }

    class PluginWorkerRuntime {
        -Map handlers
        -Map controllers
        +constructor(options)
        +register(method, handler)
        +handle(message) Promise~WorkerResponse~
    }

    class ManifestValidator {
        +validateManifest(input) ManifestValidationResult
    }

    PluginWorkerRuntime --> PluginManifestV1 : "使用插件配置"
    ManifestValidator --> PluginManifestV1 : "产出类型安全的清单"
```

**图示来源**
- [packages/plugin-sdk/src/manifest.ts:1-109](file://packages/plugin-sdk/src/manifest.ts#L1-L109)
- [packages/plugin-sdk/src/worker-runtime.ts:1-108](file://packages/plugin-sdk/src/worker-runtime.ts#L1-L108)
- [packages/plugin-sdk/src/index.ts:1-3](file://packages/plugin-sdk/src/index.ts#L1-L3)

#### 清单校验流程
清单校验器对 `schemaVersion`、`id`、`name`、`version`、`runtime`、`entry`、`permissions`、`timeoutMs` 等字段进行严格校验，并把未显式提供的可选字段归一化为默认值。

```mermaid
flowchart TD
    Input["接收未知输入"] --> IsObject{"是否为对象？"}
    IsObject -->|否| ErrorInvalid["返回无效清单错误"]
    IsObject -->|Yes| CheckSchema["校验 schemaVersion"]
    CheckSchema --> CheckId["校验 id 格式"]
    CheckId --> CheckName["校验 name 非空"]
    CheckName --> CheckVersion["校验 semver 版本"]
    CheckVersion --> CheckRuntime["校验 runtime 为 worker 或 iframe"]
    CheckRuntime --> CheckEntry["校验 entry 相对路径且无回跳"]
    CheckEntry --> CheckPermissions["校验 permissions 白名单"]
    CheckPermissions --> CheckTimeout["校验 timeoutMs 范围"]
    CheckTimeout --> Valid{"是否全部通过？"}
    Valid -->|否| ErrorList["返回错误列表"]
    Valid -->|是| Normalize["归一化可选字段"]
    Normalize --> Result["返回成功结果与标准化清单"]
```

**图示来源**
- [packages/plugin-sdk/src/manifest.ts:1-109](file://packages/plugin-sdk/src/manifest.ts#L1-L109)

#### Worker 运行时处理流程
Worker 运行时支持 ping、cancel、invoke 三种消息，并对 pluginId、权限、方法注册、超时和取消做保护。

```mermaid
flowchart TD
    Enter["收到 Worker 消息"] --> ValidateReq{"是否合法 WorkerRequest？"}
    ValidateReq -->|否| RespInvalid["返回 invalid_request"]
    ValidateReq -->|是| MatchPlugin{"pluginId 匹配？"}
    MatchPlugin -->|否| RespMismatch["返回 plugin_mismatch"]
    MatchPlugin -->|是| MessageType{"消息类型"}
    MessageType -->|ping| Pong["返回 pong"]
    MessageType -->|cancel| Cancel["中止对应控制器并返回 cancelled"]
    MessageType -->|invoke| CheckPerm{"是否要求权限？"}
    CheckPerm -->|需要且缺失| RespDenied["返回 permission_denied"]
    CheckPerm -->|允许| FindHandler{"是否注册方法？"}
    FindHandler -->|否| RespUnknown["返回 unknown_method"]
    FindHandler -->|是| Run["执行处理器并超时保护"]
    Run --> Success["返回 result"]
    Run --> Failure["返回 timeout 或 runtime_error"]
```

**图示来源**
- [packages/plugin-sdk/src/worker-runtime.ts:1-108](file://packages/plugin-sdk/src/worker-runtime.ts#L1-L108)

**章节来源**
- [packages/plugin-sdk/package.json:1-23](file://packages/plugin-sdk/package.json#L1-L23)
- [packages/plugin-sdk/src/index.ts:1-3](file://packages/plugin-sdk/src/index.ts#L1-L3)
- [packages/plugin-sdk/src/manifest.ts:1-109](file://packages/plugin-sdk/src/manifest.ts#L1-L109)
- [packages/plugin-sdk/src/worker-runtime.ts:1-108](file://packages/plugin-sdk/src/worker-runtime.ts#L1-L108)

### plugins/examples：示例插件
示例插件展示了插件清单的最小可用形态，尤其是 base64-worker：
- `schemaVersion` 固定为 `1`。
- `id` 使用小写字母、数字、点、下划线和连字符。
- `version` 遵循 semver。
- `runtime` 指定为 `worker`。
- `entry` 指向插件入口文件。
- `permissions` 为空数组表示不申请额外权限。
- `timeoutMs` 设置为 3000，覆盖 SDK 默认值。

**章节来源**
- [plugins/examples/base64-worker/tool.manifest.json:1-13](file://plugins/examples/base64-worker/tool.manifest.json#L1-L13)

## 依赖关系分析
workspace 中的依赖关系可分为两类：

1. **pnpm workspace 内部依赖**
   - 根 `pnpm-workspace.yaml` 将 `apps/*` 和 `packages/*` 纳入 workspace。
   - 根 `package.json` 的 scripts 通过 `--filter` 选择子包执行命令。
   - `apps/desktop` 与 `apps/web` 之间没有直接 npm 依赖，而是通过 Tauri 的 `beforeDevCommand` 和 `beforeBuildCommand` 间接协作。

2. **外部运行时依赖**
   - `apps/web` 依赖大量前端库，构成工具集的功能层。
   - `apps/desktop` 依赖 Tauri 2 相关 Rust crate，负责系统能力。
   - `packages/plugin-sdk` 仅依赖 TypeScript 和 Vitest，保持轻量契约包定位。

```mermaid
graph LR
    RootPkg["根 package.json"] --> FilterWeb["--filter it-tools"]
    RootPkg --> FilterDesktop["--filter @tooldock/desktop"]
    RootPkg --> FilterPluginSdk["--filter @tooldock/plugin-sdk"]

    Workspace["pnpm-workspace.yaml"] --> AppsWeb["apps/web"]
    Workspace --> AppsDesktop["apps/desktop"]
    Workspace --> PackagesPluginSdk["packages/plugin-sdk"]

    AppsDesktop --> Tauri["Tauri 2 + Rust"]
    AppsWeb --> Vite["Vite + Vue 3"]
    PackagesPluginSdk --> Types["TypeScript 类型与运行时协议"]
```

**图示来源**
- [package.json:1-33](file://package.json#L1-L33)
- [pnpm-workspace.yaml:1-7](file://pnpm-workspace.yaml#L1-L7)
- [apps/desktop/package.json:1-17](file://apps/desktop/package.json#L1-L17)
- [apps/web/package.json:1-60](file://apps/web/package.json#L1-L60)
- [packages/plugin-sdk/package.json:1-23](file://packages/plugin-sdk/package.json#L1-L23)

**章节来源**
- [package.json:1-33](file://package.json#L1-L33)
- [pnpm-workspace.yaml:1-7](file://pnpm-workspace.yaml#L1-L7)

## 构建流程
### 根命令
根 `package.json` 提供以下常用入口：
- `pnpm dev` / `pnpm web:dev`：启动 web 前端。
- `pnpm web:build`：构建 web 前端。
- `pnpm tauri:dev` / `pnpm desktop:dev`：启动 Tauri 桌面外壳。
- `pnpm tauri:build` / `pnpm desktop:build`：构建桌面应用。
- `pnpm test:plugins` / `pnpm plugin:test`：运行 plugin-sdk 测试。
- `pnpm test:all`：同时运行前端单元、插件 SDK、Rust 库测试。

### Web 构建
- `pnpm --filter it-tools build` 会先执行 `vue-tsc --noEmit`，再执行 `vite build`。
- 产物写入 `apps/web/dist`，供 Tauri 打包使用。

### Desktop 构建
- Tauri 开发模式下，`beforeDevCommand` 会启动 Vite 监听 5174 端口。
- 构建模式下，`beforeBuildCommand` 会先构建 web，再把 `frontendDist` 指向的目录打包进 Tauri bundle。
- 目标平台为 universal Apple Darwin，适合 macOS 双架构分发。

```mermaid
flowchart TD
    Start["pnpm install"] --> WebBuild["pnpm web:build 构建前端"]
    WebBuild --> DesktopBuild["pnpm desktop:build 构建 Tauri"]
    DesktopBuild --> Bundle["生成 universal-apple-darwin 安装包"]
    Start --> TauriDev["pnpm tauri:dev 启动桌面外壳"]
    TauriDev --> ViteDev["beforeDevCommand 启动 Vite"]
    ViteDev --> Window["Tauri 窗口加载 localhost:5174"]
```

**图示来源**
- [package.json:1-33](file://package.json#L1-L33)
- [apps/web/package.json:1-60](file://apps/web/package.json#L1-L60)
- [apps/desktop/src-tauri/tauri.conf.json:1-41](file://apps/desktop/src-tauri/tauri.conf.json#L1-L41)

**章节来源**
- [package.json:1-33](file://package.json#L1-L33)
- [apps/web/package.json:1-60](file://apps/web/package.json#L1-L60)
- [apps/desktop/src-tauri/tauri.conf.json:1-41](file://apps/desktop/src-tauri/tauri.conf.json#L1-L41)

## 性能与可维护性
- **Workspace 单一锁文件**：pnpm lockfile 集中管理所有包的依赖树，减少依赖重复和版本漂移。
- **前端体积较大**：`apps/web` 依赖众多第三方库，构建时启用 Node 堆内存放大选项，适合大型工具集场景。
- **Tauri 优化**：Rust release profile 开启 LTO、panic=abort、减少 codegen units，有助于减小二进制体积和提高启动性能。
- **插件隔离**：SDK 通过 timeout、AbortController、permission check 和 method 注册机制限制插件行为，降低宿主风险。

[本节为通用建议，不直接分析具体代码文件]

## 故障排查指南
- **web 端口冲突**：默认开发端口为 5174，若被占用需调整 Vite 启动参数或 Tauri 的 `devUrl`。
- **Tauri 无法加载 web**：确认 `beforeDevCommand` 已成功启动 Vite，且 `frontendDist` 指向正确的构建产物。
- **plugin-sdk 类型检查失败**：检查 SDK 的 tsconfig 和 vitest 配置，确保只引用必要的源文件。
- **示例插件清单校验失败**：检查 `tool.manifest.json` 是否符合 schemaVersion、id、version、runtime、entry、permissions 等约束。
- **mac-devpilot 构建问题**：优先运行 `scripts/doctor.sh` 检查 Xcode、Swift、Python 和依赖；再用 `scripts/verify.sh` 逐步定位 unit、build、bundle、smoke 阶段的问题。

**章节来源**
- [README.md:6-20](file://README.md#L6-L20)
- [apps/desktop/src-tauri/tauri.conf.json:1-41](file://apps/desktop/src-tauri/tauri.conf.json#L1-L41)
- [apps/mac-devpilot/README.md:1-46](file://apps/mac-devpilot/README.md#L1-L46)
- [packages/plugin-sdk/src/manifest.ts:1-109](file://packages/plugin-sdk/src/manifest.ts#L1-L109)

## 结论
oh-my-tools 当前是一个以 web 前端为基线、逐步向桌面化和原生化演进的 monorepo。pnpm workspace 提供了统一的依赖管理和脚本入口，Tauri 外壳将 web 前端封装为桌面应用，mac-devpilot 则专注 macOS 原生开发体验，plugin-sdk 为未来的 JS 插件生态打下契约基础。随着更多包进入 `packages/*` 并被多个 app 引用，strangler monorepo 策略将进一步收敛上游 IT-Tools 的变更影响，提高可维护性。

[本节为总结性内容，不直接分析具体代码文件]

## 附录：新模块最佳实践与命名约定

### 新增子应用（放在 `apps/`）
- 每个子应用应有独立的 `package.json` 或原生工程配置。
- 如果子应用是 JavaScript/TypeScript，应加入 workspace，并通过根脚本暴露常用命令。
- 桌面外壳类应用应遵循 Tauri 配置约定，明确 `beforeDevCommand`、`beforeBuildCommand`、`devUrl` 和 `frontendDist`。

### 新增共享包（放在 `packages/`）
- 共享逻辑应放入 `packages/*`，而不是复制粘贴到多个 app。
- 包名建议使用 scope，例如 `@tooldock/plugin-sdk`。
- 对外只暴露必要类型与 API，避免把实现细节泄漏给消费者。
- 保留独立的测试脚本和类型检查脚本，便于 workspace 内单独运行。

### 新增插件（放在 `plugins/`）
- 使用 `tool.manifest.json` 声明插件元数据。
- 根据用途选择 `worker` 或 `iframe` 运行时。
- 尽量最小化 `permissions`，只在确实需要时才申请。
- 示例插件应与真实插件保持一致的结构，方便复用模板。

### 命名约定
- 应用目录：小写短横线风格，如 `web`、`desktop`、`mac-devpilot`。
- 包名：带 scope 的 npm 包名，如 `@tooldock/plugin-sdk`。
- 插件 ID：小写字母、数字、点、下划线和连字符组成的字符串，避免绝对路径和回跳路径。
- 清单版本：使用语义化版本，主版本变化时应考虑向后兼容或迁移方案。

### 工作流建议
- 先在 workspace 中验证依赖安装和类型检查。
- 在独立子应用中运行单元测试。
- 使用根 `test:all` 或分层测试命令保证 CI 可重复。
- 修改 shared SDK 后，同步更新示例插件和可能消费该 SDK 的宿主应用。

**章节来源**
- [pnpm-workspace.yaml:1-7](file://pnpm-workspace.yaml#L1-L7)
- [package.json:1-33](file://package.json#L1-L33)
- [packages/plugin-sdk/src/manifest.ts:1-109](file://packages/plugin-sdk/src/manifest.ts#L1-L109)
- [plugins/examples/base64-worker/tool.manifest.json:1-13](file://plugins/examples/base64-worker/tool.manifest.json#L1-L13)