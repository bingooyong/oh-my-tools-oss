# 项目结构与 Monorepo

<cite>
**本文引用的文件**   
- [README.md](file://README.md)
- [package.json](file://package.json)
- [pnpm-workspace.yaml](file://pnpm-workspace.yaml)
- [apps/web/package.json](file://apps/web/package.json)
- [apps/desktop/package.json](file://apps/desktop/package.json)
- [apps/desktop/src-tauri/Cargo.toml](file://apps/desktop/src-tauri/Cargo.toml)
- [apps/desktop/src-tauri/tauri.conf.json](file://apps/desktop/src-tauri/tauri.conf.json)
- [apps/desktop/src-tauri/src/main.rs](file://apps/desktop/src-tauri/src/main.rs)
- [packages/plugin-sdk/package.json](file://packages/plugin-sdk/package.json)
- [packages/plugin-sdk/src/index.ts](file://packages/plugin-sdk/src/index.ts)
- [packages/plugin-sdk/src/manifest.ts](file://packages/plugin-sdk/src/manifest.ts)
- [packages/plugin-sdk/src/worker-protocol.ts](file://packages/plugin-sdk/src/worker-protocol.ts)
- [plugins/examples/base64-worker/tool.manifest.json](file://plugins/examples/base64-worker/tool.manifest.json)
- [docs/01-architecture/overview.md](file://docs/01-architecture/overview.md)
- [docs/adr/0002-strangler-monorepo.md](file://docs/adr/0002-strangler-monorepo.md)
</cite>

## 目录
1. [引言](#引言)
2. [项目结构总览](#项目结构总览)
3. [Monorepo 设计与 pnpm workspace](#monorepo-设计与-pnpm-workspace)
4. [子应用职责与关系](#子应用职责与关系)
5. [插件系统与 packages/plugin-sdk](#插件系统与-packagesplugin-sdk)
6. [辅助目录说明](#辅助目录说明)
7. [模块依赖与数据流向](#模块依赖与数据流向)
8. [新开发者入门指南](#新开发者入门指南)
9. [架构决策与收益](#架构决策与收益)
10. [常见问题排查](#常见问题排查)
11. [结论](#结论)

## 引言
oh-my-tools，又名 ToolDock，是一个面向 macOS 本地开发者的工具箱。它的核心目标是：把大量文本转换、编码解码、格式化工具从浏览器搬回本机，并通过菜单栏、全局快捷键和 Tauri 桌面壳提供原生体验。当前仓库同时保留 IT-Tools 的 Web 基线，并以“绞杀者 monorepo”的方式逐步扩展出桌面壳、插件系统和后续能力。

该项目采用 Node.js + pnpm monorepo 组织方式，主入口是根级 `package.json`，Web 应用位于 `apps/web`，Tauri 桌面壳位于 `apps/desktop`，插件类型定义与协议放在 `packages/plugin-sdk`，示例插件放在 `plugins/examples`，产品文档、架构文档和发布流程集中在 `docs`。

## 项目结构总览
顶层结构可以理解为四层：

| 层级 | 目录或文件 | 主要责任 |
|---|---|---|
| 工作区根 | `package.json`、`pnpm-workspace.yaml` | 声明 Node/PNPM 版本、统一脚本、workspace 包列表 |
| 可运行应用层 | `apps/web`、`apps/desktop`、`apps/mac-devpilot` | Web 工具集、Tauri 桌面壳、macOS 菜单栏辅助工具 |
| 共享包层 | `packages/plugin-sdk` | 插件清单、Worker 协议、运行时契约 |
| 辅助资产层 | `plugins/`、`scripts/`、`docs/`、`.github/workflows/` | 示例插件、构建脚本、产品与架构文档、CI |

```mermaid
graph TB
    Root["仓库根<br/>pnpm workspace 根"] --> AppsWeb["apps/web<br/>IT-Tools Web 基线"]
    Root --> AppsDesktop["apps/desktop<br/>Tauri 桌面壳"]
    Root --> PackagesPluginSdk["packages/plugin-sdk<br/>插件 SDK"]
    Root --> PluginsExamples["plugins/examples<br/>示例插件"]
    Root --> ScriptsDir["scripts<br/>通用构建脚本"]
    Root --> DocsDir["docs<br/>产品与架构文档"]
    Root --> GhaWorkflows[".github/workflows<br/>CI 流水线"]
```

**图表来源**
- [pnpm-workspace.yaml:1-7](file://pnpm-workspace.yaml#L1-L7)
- [README.md:87-117](file://README.md#L87-L117)

**章节来源**
- [README.md:1-30](file://README.md#L1-L30)
- [pnpm-workspace.yaml:1-7](file://pnpm-workspace.yaml#L1-L7)

## Monorepo 设计与 pnpm workspace
仓库使用 pnpm workspace 管理多个包。根 `package.json` 只暴露高层命令，例如启动 Web、构建 Web、运行 Tauri、测试插件等；具体实现通过 `--filter` 转发到对应包。

关键约定如下：

| 概念 | 仓库中的体现 |
|---|---|
| 工作区根包 | `name` 为 `oh-my-tools`，`private` 为真，不对外发布 |
| 包发现规则 | `pnpm-workspace.yaml` 中列出 `apps/*` 和 `packages/*` |
| Web 包名 | `apps/web/package.json` 中包名为 `it-tools`，保持上游兼容 |
| 桌面包名 | `apps/desktop/package.json` 中包名为 `@tooldock/desktop` |
| 插件 SDK 包名 | `packages/plugin-sdk/package.json` 中包名为 `@tooldock/plugin-sdk` |
| 构建器白名单 | `allowBuilds` 允许 esbuild 和 vue-demi 在 workspace 内构建 |

```mermaid
flowchart TD
    DevUser["开发者执行根命令"] --> RootPkg["根 package.json 脚本"]
    RootPkg --> FilterWeb["pnpm --filter it-tools ..."]
    RootPkg --> FilterDesktop["pnpm --filter @tooldock/desktop ..."]
    RootPkg --> FilterPluginSdk["pnpm --filter @tooldock/plugin-sdk ..."]
    FilterWeb --> WorkspaceWeb["apps/web 包"]
    FilterDesktop --> WorkspaceDesktop["apps/desktop 包"]
    FilterPluginSdk --> WorkspacePluginSdk["packages/plugin-sdk 包"]
```

**图表来源**
- [package.json:1-33](file://package.json#L1-L33)
- [pnpm-workspace.yaml:1-7](file://pnpm-workspace.yaml#L1-L7)

这种设计的好处是：

1. **低侵入迁移**：Phase 0 先让 Web 基线继续作为 `it-tools` 包运行，避免一开始就重写所有 import 路径。
2. **职责清晰**：Web 前端、Tauri 后端、插件 SDK 各自维护自己的依赖、脚本和测试。
3. **渐进式共享**：只有当第二个消费者真正需要共享代码时，才创建 `packages/*` 下的真实包。
4. **统一命令入口**：开发者不需要记住每个包的完整命令，只需在仓库根执行统一脚本。

**章节来源**
- [package.json:1-33](file://package.json#L1-L33)
- [pnpm-workspace.yaml:1-7](file://pnpm-workspace.yaml#L1-L7)
- [docs/adr/0002-strangler-monorepo.md:1-20](file://docs/adr/0002-strangler-monorepo.md#L1-L20)

## 子应用职责与关系
### apps/web：IT-Tools Web 基线
`apps/web` 是 IT-Tools 的完整 fork，基于 Vue 3、Vite、TypeScript 和 Naive UI。它负责：

- 工具页面集合，包括 Base64、JSON、颜色、正则、哈希、UUID、时间转换等大量开发者常用工具。
- 工具注册表、最近工具、收藏夹、国际化、路由和页面布局。
- 组件库、UI 原子组件、Composable 工具和测试。
- Vite 开发服务器默认端口、Playwright 端到端测试、ESLint、Vitest 单元测试。

该包被标记为私有，并在 README 中明确标注为 vendored（vendored 表示从上游仓库引入并局部维护）。

**章节来源**
- [apps/web/package.json:1-157](file://apps/web/package.json#L1-L157)
- [README.md:31-86](file://README.md#L31-L86)

### apps/desktop：Tauri 2 桌面壳
`apps/desktop` 是一个 Tauri 2 应用，主要负责：

- 打包 Rust 原生二进制和 Web 前端资源。
- 配置菜单栏托盘、单实例、全局快捷键、自动启动等桌面能力。
- 在开发模式启动 Vite 服务，加载 `http://localhost:5174` 的 Web 界面。
- 在生产构建前调用根命令构建 Web 产物，并把 `apps/web/dist` 作为前端输出。
- 通过 Cargo 编译 Tauri 应用，支持 `universal-apple-darwin` 双架构发布。

```mermaid
sequenceDiagram
    participant User as "用户"
    participant Tauri as "Tauri 进程"
    participant Vite as "Vite 开发服务器"
    participant WebApp as "Web 应用"
    
    User->>Tauri: 启动桌面应用
    Tauri->>Vite: 执行 beforeDevCommand
    Vite-->>Tauri: 监听 http://localhost:5174
    Tauri->>WebApp: 打开窗口并加载 devUrl
    WebApp-->>User: 显示工具界面
```

**图表来源**
- [apps/desktop/src-tauri/tauri.conf.json:1-41](file://apps/desktop/src-tauri/tauri.conf.json#L1-L41)
- [apps/desktop/src-tauri/src/main.rs:1-5](file://apps/desktop/src-tauri/src/main.rs#L1-L5)

**章节来源**
- [apps/desktop/package.json:1-17](file://apps/desktop/package.json#L1-L17)
- [apps/desktop/src-tauri/Cargo.toml:1-28](file://apps/desktop/src-tauri/Cargo.toml#L1-L28)
- [apps/desktop/src-tauri/tauri.conf.json:1-41](file://apps/desktop/src-tauri/tauri.conf.json#L1-L41)
- [apps/desktop/src-tauri/src/main.rs:1-5](file://apps/desktop/src-tauri/src/main.rs#L1-L5)

### apps/mac-devpilot：macOS 菜单栏辅助工具
`apps/mac-devpilot` 是一个独立的 Swift 项目，包含 Xcode 工程、Swift 源码、测试、文档和脚本。从结构看，它更像 Mac 菜单栏场景下的独立工具或辅助产品，而不是 oh-my-tools 主 Web/Tauri 流程的一部分。它有自己的构建脚本、验证脚本、文档和测试夹具。

由于当前文档重点在于 oh-my-tools 的 monorepo 架构，而 `apps/mac-devpilot` 没有直接参与 `pnpm-workspace.yaml` 的 web/desktop 构建流，因此在本项目中应把它视为相邻但相对独立的 macOS 工具应用。

**章节来源**
- [README.md:1-117](file://README.md#L1-L117)
- [pnpm-workspace.yaml:1-7](file://pnpm-workspace.yaml#L1-L7)

## 插件系统与 packages/plugin-sdk
### plugin-sdk 的职责
`packages/plugin-sdk` 是插件系统的类型和协议中心。它导出三类内容：

| 文件 | 作用 |
|---|---|
| `src/index.ts` | 聚合导出 manifest、worker-protocol、worker-runtime |
| `src/manifest.ts` | 定义插件清单 v1 的类型、校验逻辑和常量 |
| `src/worker-protocol.ts` | 定义 Host 与 Worker 之间的消息协议 |
| `src/worker-runtime.ts` | 插件运行时相关类型与逻辑（由 SDK 暴露） |

SDK 包本身是 TypeScript 模块，`main` 指向 `dist/index.js`，`types` 指向 `dist/index.d.ts`，并且通过 `exports` 字段直接引用源文件进行类型检查和开发期导入。

**章节来源**
- [packages/plugin-sdk/package.json:1-23](file://packages/plugin-sdk/package.json#L1-L23)
- [packages/plugin-sdk/src/index.ts:1-3](file://packages/plugin-sdk/src/index.ts#L1-L3)

### 插件清单模型
插件清单是插件的元数据契约，核心字段包括：

| 字段 | 含义 |
|---|---|
| `schemaVersion` | 清单版本号，当前为 `1` |
| `id` | 插件唯一标识，需匹配小写字母数字、点、下划线、连字符的正则 |
| `name` | 插件名称 |
| `version` | 语义化版本 |
| `runtime` | 运行环境，可选 `worker` 或 `iframe` |
| `entry` | 插件入口路径，必须相对路径且不允许父目录跳转或绝对路径 |
| `permissions` | 权限数组，如剪贴板、文件系统、网络、Shell、存储等 |
| `timeoutMs` | Worker 工具最大执行时间，默认 5000 毫秒 |
| `homepage`、`license`、`description`、`author`、`keywords` | 元信息 |

清单校验函数会返回是否通过以及错误列表，帮助安装阶段提前拒绝非法插件。

```mermaid
flowchart TD
    Start["收到插件清单"] --> CheckObject["检查是否为对象"]
    CheckObject --> VersionCheck{"schemaVersion 是否为 1"}
    VersionCheck -->|否| AddError["加入错误列表"]
    VersionCheck --> IdCheck["检查 id 格式"]
    IdCheck --> NameCheck["检查 name 是否为非空字符串"]
    NameCheck --> SemverCheck["检查 version 是否符合语义化版本"]
    SemverCheck --> RuntimeCheck["检查 runtime 是否为 worker 或 iframe"]
    RuntimeCheck --> EntryCheck["检查 entry 是否为相对路径"]
    EntryCheck --> PermissionsCheck["检查 permissions 是否为允许权限集合"]
    PermissionsCheck --> TimeoutCheck["检查 timeoutMs 是否在合法范围"]
    TimeoutCheck --> Valid{"是否有错误"}
    Valid -->|是| ReturnErrors["返回校验失败结果"]
    Valid -->|否| ReturnManifest["返回标准化后的清单"]
```

**图表来源**
- [packages/plugin-sdk/src/manifest.ts:1-109](file://packages/plugin-sdk/src/manifest.ts#L1-L109)

### Worker 协议
Host 与 Worker 之间通过结构化消息通信，协议包含以下要素：

| 方向 | 类型 | 用途 |
|---|---|---|
| Host → Worker | `invoke` | 调用插件工具 |
| Host → Worker | `cancel` | 取消正在执行的请求 |
| Host → Worker | `ping` | 探测 Worker 存活状态 |
| Worker → Host | `result` | 返回成功结果 |
| Worker → Host | `error` | 返回错误信息 |
| Worker → Host | `pong` | 响应 ping |
| Worker → Host | `log` | 上报日志 |

每条消息都携带协议版本、请求 ID、插件 ID 和会话 ID，便于调试、追踪和多会话隔离。

```mermaid
classDiagram
    class WorkerRequest {
        +number protocolVersion
        +string type
        +string requestId
        +string pluginId
        +string sessionId
        +unknown payload
    }
    class WorkerResponse {
        +number protocolVersion
        +string type
        +string requestId
        +string pluginId
        +string sessionId
        +unknown result
        +object error
        +string level
        +string message
    }
    WorkerRequest <--> WorkerResponse : "请求-响应"
```

**图表来源**
- [packages/plugin-sdk/src/worker-protocol.ts:1-53](file://packages/plugin-sdk/src/worker-protocol.ts#L1-L53)

### 示例插件
`plugins/examples/base64-worker/tool.manifest.json` 展示了一个 Worker 型插件的最小清单：它声明了 `base64-worker` 插件、`worker` 运行环境、`index.js` 入口、关键词和超时时间。这类示例通常配合 SDK 的 Worker 运行时一起使用。

**章节来源**
- [plugins/examples/base64-worker/tool.manifest.json:1-13](file://plugins/examples/base64-worker/tool.manifest.json#L1-L13)
- [docs/01-architecture/plugins.md:1-15](file://docs/01-architecture/plugins.md#L1-L15)

## 辅助目录说明
| 目录 | 用途 |
|---|---|
| `scripts/build-macos-universal.sh` | 构建 macOS 通用二进制脚本，用于生成同时支持 Apple Silicon 和 Intel 的 DMG |
| `docs/` | 产品文档、架构文档、ADR、开发指南、发布说明、mac-devpilot 文档、CRM 连接器文档等 |
| `plugins/examples/` | 示例插件，供理解插件清单和运行时契约时使用 |
| `.github/workflows/` | CI 工作流，包含常规 CI、mac-devpilot 构建流程和发布流程 |
| `.agents/`、`.claude/`、`.codex/`、`.trellis/`、`.omx/` | AI Agent、Claude、Codex、Trellis 任务与工作区等开发协作配置 |
| `_runtime/`、`tasks/` | 临时运行时数据和任务计划文件 |

这些目录不是主业务逻辑，但对开发者体验、发布质量、AI 辅助开发和长期维护非常重要。

**章节来源**
- [README.md:55-86](file://README.md#L55-L86)
- [docs/01-architecture/overview.md:1-55](file://docs/01-architecture/overview.md#L1-L55)

## 模块依赖与数据流向
### 应用层依赖关系
```mermaid
graph TB
    subgraph "桌面壳"
        DesktopPackage["@tooldock/desktop<br/>Tauri 包"]
        TauriConfig["tauri.conf.json<br/>devUrl / beforeDevCommand"]
        TauriMain["main.rs<br/>启动 tooldock_lib"]
    end
    
    subgraph "Web 应用"
        WebPackage["it-tools<br/>Vue + Vite"]
        WebDist["web/dist<br/>构建产物"]
    end
    
    subgraph "插件系统"
        PluginSdk["@tooldock/plugin-sdk<br/>清单与协议"]
        ExamplePlugin["plugins/examples<br/>示例插件清单"]
    end
    
    DesktopPackage --> TauriConfig
    TauriConfig --> WebPackage
    TauriConfig --> WebDist
    DesktopPackage --> TauriMain
    PluginSdk --> ExamplePlugin
```

**图表来源**
- [apps/desktop/package.json:1-17](file://apps/desktop/package.json#L1-L17)
- [apps/desktop/src-tauri/tauri.conf.json:1-41](file://apps/desktop/src-tauri/tauri.conf.json#L1-L41)
- [apps/desktop/src-tauri/src/main.rs:1-5](file://apps/desktop/src-tauri/src/main.rs#L1-L5)
- [apps/web/package.json:1-157](file://apps/web/package.json#L1-L157)
- [packages/plugin-sdk/package.json:1-23](file://packages/plugin-sdk/package.json#L1-L23)
- [plugins/examples/base64-worker/tool.manifest.json:1-13](file://plugins/examples/base64-worker/tool.manifest.json#L1-L13)

### 数据流说明
1. 开发者在仓库根执行 `pnpm tauri:dev`。
2. 根脚本转发到 `@tooldock/desktop`。
3. Tauri 执行 `beforeDevCommand`，启动 `it-tools` 的 Vite 服务，默认端口 `5174`。
4. Tauri 打开窗口，加载 `devUrl` 中的 Web 应用。
5. Web 应用渲染工具页面，用户执行工具操作。
6. 未来插件路径中，Host 会通过 `@tooldock/plugin-sdk` 定义的 Worker 协议调用 Worker 插件，Worker 返回结果给 Host。

```mermaid
flowchart LR
    DevRoot["根命令"] --> DesktopCmd["Tauri 开发命令"]
    DesktopCmd --> ViteStart["启动 Vite"]
    ViteStart --> WebInterface["Web 工具界面"]
    WebInterface --> UserAction["用户操作工具"]
    UserAction --> Result["工具输出结果"]
```

[本图为概念流程图，不对应具体源码行号]

## 新开发者入门指南
### 快速理解仓库
建议按以下顺序阅读：

1. 先看 `README.md`，了解产品目标、前置条件、基本命令和 upstream pin。
2. 再看 `docs/01-architecture/overview.md`，理解 Phase 0 的产品定位、架构图和未来阶段。
3. 然后看 `docs/adr/0002-strangler-monorepo.md`，理解为什么暂时不立刻拆分复杂包。
4. 接着查看 `pnpm-workspace.yaml` 和 `package.json`，掌握 workspace 结构和根脚本。
5. 再分别浏览 `apps/web/package.json` 和 `apps/desktop/package.json`，区分 Web 与桌面壳。
6. 最后查看 `packages/plugin-sdk/src/manifest.ts` 与 `worker-protocol.ts`，理解插件契约。

### 常见开发任务
| 任务 | 推荐入口 |
|---|---|
| 安装依赖 | 根目录执行 `pnpm install` |
| 启动 Web | `pnpm dev` 或 `pnpm web:dev` |
| 构建 Web | `pnpm web:build` |
| 运行 Tauri 开发模式 | `pnpm tauri:dev` |
| 构建桌面应用 | `pnpm desktop:build` |
| 构建 macOS 通用二进制 | `pnpm desktop:build:universal` 或脚本 |
| 运行单元测试 | `pnpm test` |
| 运行插件 SDK 测试 | `pnpm test:plugins` |
| 类型检查 | `pnpm typecheck` |

### 如何判断某个改动属于哪个包
- 如果改动影响 Web 页面、工具、UI 组件、国际化、Vite 配置，修改 `apps/web`。
- 如果改动影响 Tauri 打包、菜单、快捷键、Rust 插件安装逻辑，修改 `apps/desktop/src-tauri`。
- 如果改动影响插件清单、Worker 协议、插件类型，修改 `packages/plugin-sdk`。
- 如果只是新增一个示例插件，修改 `plugins/examples`。
- 如果只是更新发布脚本或通用构建脚本，修改 `scripts`。
- 如果只是补充产品或架构说明，修改 `docs`。

**章节来源**
- [README.md:1-117](file://README.md#L1-L117)
- [docs/01-architecture/overview.md:1-55](file://docs/01-architecture/overview.md#L1-L55)
- [docs/adr/0002-strangler-monorepo.md:1-20](file://docs/adr/0002-strangler-monorepo.md#L1-L20)
- [package.json:1-33](file://package.json#L1-L33)

## 架构决策与收益
### 为什么选择绞杀者 monorepo
根据 ADR，仓库的目标树包含 `tool-core`、`plugin-sdk` 等更多包，但 Day 0 直接大规模迁移 IT-Tools 会破坏 Vitest、Playwright 和 import 路径。因此决策是：

- Phase 0 到 Phase 2：`apps/web` 保持为可运行的 Web 应用根包。
- 根 `package.json` 只通过 `pnpm --filter` 包装脚本。
- 真正的共享包只在有第二个消费者时才创建。

这降低了初期风险，也让 registry 提取和插件系统在功能稳定后再推进。

### 为什么保留 IT-Tools 作为 Web 基线
IT-Tools 已经提供了大量成熟工具页面和前端基础设施。ToolDock 先 fork 并 vendoring 这个基线，可以快速获得可用工具集合，再通过 Tauri 和本地能力增强体验。

### 为什么把插件 SDK 放在 packages
插件系统需要被多个地方消费：可能是 Web 预览、Tauri Host、安装器、文档和示例插件。把清单类型、权限模型和 Worker 协议集中到一个包中，可以避免重复定义和接口漂移。

### 架构带来的好处
1. **渐进演进**：不必一次性重构整个前端。
2. **边界清晰**：Web、桌面壳、插件 SDK 各有明确职责。
3. **降低回归风险**：Phase 0 先保证 Web 基线和 workspace 稳定。
4. **可扩展性**：后续可逐步引入 `tool-core`、registry、bridge 等包。
5. **多语言协作**：JavaScript/TypeScript 前端、Rust 桌面壳、Swift 菜单栏工具并存，但通过文档和契约协调。

**章节来源**
- [docs/adr/0002-strangler-monorepo.md:1-20](file://docs/adr/0002-strangler-monorepo.md#L1-L20)
- [README.md:1-30](file://README.md#L1-L30)
- [docs/01-architecture/overview.md:1-55](file://docs/01-architecture/overview.md#L1-L55)

## 常见问题排查
### 启动端口冲突
README 明确指出，ToolDock Web 和 Desktop 开发服务器默认使用端口 `5174`。如果端口被占用，需要调整 Tauri 配置或关闭占用进程。

**章节来源**
- [README.md:12-20](file://README.md#L12-L20)
- [apps/desktop/src-tauri/tauri.conf.json:1-41](file://apps/desktop/src-tauri/tauri.conf.json#L1-L41)

### pnpm 安装或 Corepack 问题
README 提到，如果 Corepack 下载 pinned pnpm 版本卡住，可以使用独立 pnpm 二进制，或者在不锁定 `packageManager` 的情况下安装。仓库也保留了 fallback 方式：进入 `apps/web` 并使用 npm 的 legacy peer deps 安装后执行测试和类型检查。

**章节来源**
- [README.md:67-117](file://README.md#L67-L117)

### 插件清单校验失败
如果自定义插件无法安装或加载，优先检查 `tool.manifest.json`：

- `schemaVersion` 是否为 `1`。
- `id` 是否匹配允许的正则。
- `name` 是否为非空字符串。
- `version` 是否符合语义化版本。
- `runtime` 是否为 `worker` 或 `iframe`。
- `entry` 是否为相对路径且不包含父目录跳转。
- `permissions` 是否只包含允许权限。
- `timeoutMs` 是否在 100 到 60000 毫秒之间。

**章节来源**
- [packages/plugin-sdk/src/manifest.ts:1-109](file://packages/plugin-sdk/src/manifest.ts#L1-L109)

## 结论
oh-my-tools 当前是一个以 IT-Tools Web 基线为核心、以 pnpm workspace 为组织方式的 monorepo。`apps/web` 提供开发者工具集，`apps/desktop` 提供 Tauri 桌面壳，`packages/plugin-sdk` 定义插件契约，`plugins/examples` 提供示例，`docs` 保存产品与架构知识。

这种架构的优势在于：先用最小代价恢复可用 Web 基线，再用 Tauri 封装本地体验，最后逐步引入插件系统和更多共享包。对新手来说，最重要的是先理解根脚本、workspace 规则和三个目录边界：`apps/web`、`apps/desktop`、`packages/plugin-sdk`。只要守住这些边界，后续扩展工具、插件和桌面能力就会更可控。