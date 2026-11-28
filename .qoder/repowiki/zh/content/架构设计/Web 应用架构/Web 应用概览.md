# Web 应用概览

<cite>
**本文引用的文件**   
- [apps/web/package.json](file://apps/web/package.json)
- [apps/web/vite.config.ts](file://apps/web/vite.config.ts)
- [apps/web/README.md](file://apps/web/README.md)
- [apps/web/src/main.ts](file://apps/web/src/main.ts)
- [apps/web/src/App.vue](file://apps/web/src/App.vue)
- [apps/web/src/router.ts](file://apps/web/src/router.ts)
- [apps/web/src/config.ts](file://apps/web/src/config.ts)
- [apps/web/src/layouts/index.ts](file://apps/web/src/layouts/index.ts)
- [apps/web/src/layouts/base.layout.vue](file://apps/web/src/layouts/base.layout.vue)
- [apps/web/src/layouts/tool.layout.vue](file://apps/web/src/layouts/tool.layout.vue)
- [apps/web/src/tools/index.ts](file://apps/web/src/tools/index.ts)
- [apps/web/src/tools/tool.ts](file://apps/web/src/tools/tool.ts)
- [apps/web/src/tools/tools.store.ts](file://apps/web/src/tools/tools.store.ts)
- [apps/web/src/tools/recent-tools.ts](file://apps/web/src/tools/recent-tools.ts)
- [apps/web/src/tools/registry/tool-definition.ts](file://apps/web/src/tools/registry/tool-definition.ts)
- [apps/web/src/tools/registry/adapter.ts](file://apps/web/src/tools/registry/adapter.ts)
- [apps/web/src/tools/registry/registry.ts](file://apps/web/src/tools/registry/registry.ts)
- [apps/web/src/plugins/i18n.plugin.ts](file://apps/web/src/plugins/i18n.plugin.ts)
- [apps/web/src/plugins/naive.plugin.ts](file://apps/web/src/plugins/naive.plugin.ts)
- [apps/web/src/plugins/plausible.plugin.ts](file://apps/web/src/plugins/plausible.plugin.ts)
- [apps/web/src/stores/style.store.ts](file://apps/web/src/stores/style.store.ts)
- [apps/web/src/modules/command-palette/command-palette.store.ts](file://apps/web/src/modules/command-palette/command-palette.store.ts)
- [apps/web/src/modules/dashboard/store.ts](file://apps/web/src/modules/dashboard/store.ts)
- [apps/web/src/modules/tracker/tracker.services.ts](file://apps/web/src/modules/tracker/tracker.services.ts)
- [docs/adr/0001-stack-and-fork.md](file://docs/adr/0001-stack-and-fork.md)
</cite>

## 目录
1. [引言](#引言)
2. [项目结构](#项目结构)
3. [核心组件](#核心组件)
4. [架构总览](#架构总览)
5. [详细组件分析](#详细组件分析)
6. [依赖关系分析](#依赖关系分析)
7. [性能与构建优化](#性能与构建优化)
8. [开发环境快速上手](#开发环境快速上手)
9. [故障排查指南](#故障排查指南)
10. [结论](#结论)

## 引言
本仓库的 Web 应用位于 `apps/web`，是 IT-Tools 的完整内联 fork，基于 Vue 3、TypeScript、Vite、Vue Router、Pinia 和 Naive UI 构建。它作为 ToolDock 桌面外壳（Tauri）中的 Web 前端，提供开发者工具集合、仪表盘、命令面板、工作流等能力，并通过 Tauri 暴露原生能力。

该选择已在 ADR 中明确：使用 GPL-3.0 的 IT-Tools 作为技术起点，配合 pnpm workspace 和 Tauri 2 桌面外壳，以快速获得可用工具集，同时保留上游升级路径。

**章节来源**
- [docs/adr/0001-stack-and-fork.md:1-22](file://docs/adr/0001-stack-and-fork.md#L1-L22)

## 项目结构
`apps/web` 采用“功能域 + 基础层”的组织方式：

| 层级 | 职责 | 关键路径 |
|---|---|---|
| 应用入口 | 创建 Vue 应用、挂载插件、初始化路由与状态 | `src/main.ts` |
| 根组件 | 主题、语言、全局 UI 容器、布局选择 | `src/App.vue` |
| 路由层 | 页面、工具页、重定向、最近工具记录、Tauri 桥接 | `src/router.ts` |
| 配置层 | 环境变量校验与导出 | `src/config.ts` |
| 布局层 | 基础布局与工具页布局 | `src/layouts/*` |
| 工具层 | 工具元数据、分类、注册表、收藏夹与最近访问 | `src/tools/*` |
| 模块层 | 命令面板、仪表盘、追踪器等业务模块 | `src/modules/*` |
| 插件层 | i18n、Naive UI、Plausible 统计 | `src/plugins/*` |
| 状态层 | 样式与主题状态 | `src/stores/style.store.ts` |
| 构建配置 | Vite、PWA、UnoCSS、自动导入、图标解析、Markdown 支持 | `vite.config.ts` |
| 脚本与资源 | 工具生成器、多语言、静态资源 | `scripts/`、`locales/`、`public/` |

```mermaid
graph TB
  subgraph "应用入口"
    M["main.ts"]
    A["App.vue"]
  end

  subgraph "路由与配置"
    R["router.ts"]
    C["config.ts"]
  end

  subgraph "布局"
    LBase["base.layout.vue"]
    LTool["tool.layout.vue"]
  end

  subgraph "工具系统"
    TIndex["tools/index.ts"]
    TStore["tools.store.ts"]
    TReg["tools/registry/*"]
  end

  subgraph "模块"
    CP["command-palette.store.ts"]
    Dash["dashboard/store.ts"]
    Track["tracker.services.ts"]
  end

  subgraph "插件"
    I18N["i18n.plugin.ts"]
    Naive["naive.plugin.ts"]
    Plausible["plausible.plugin.ts"]
  end

  M --> A
  A --> LBase
  A --> LTool
  A --> R
  A --> C
  R --> TIndex
  R --> CP
  R --> Dash
  TStore --> TReg
  CP --> TStore
  Dash --> TStore
  Track --> Plausible
  M --> I18N
  M --> Naive
  M --> Plausible
```

**图表来源**
- [apps/web/src/main.ts:1-29](file://apps/web/src/main.ts#L1-L29)
- [apps/web/src/App.vue:1-52](file://apps/web/src/App.vue#L1-L52)
- [apps/web/src/router.ts:1-84](file://apps/web/src/router.ts#L1-L84)
- [apps/web/src/config.ts:1-75](file://apps/web/src/config.ts#L1-L75)
- [apps/web/src/layouts/base.layout.vue:1-200](file://apps/web/src/layouts/base.layout.vue#L1-L200)
- [apps/web/src/layouts/tool.layout.vue:1-135](file://apps/web/src/layouts/tool.layout.vue#L1-L135)
- [apps/web/src/tools/index.ts:1-200](file://apps/web/src/tools/index.ts#L1-L200)
- [apps/web/src/tools/tools.store.ts:1-96](file://apps/web/src/tools/tools.store.ts#L1-L96)
- [apps/web/src/tools/registry/registry.ts:1-43](file://apps/web/src/tools/registry/registry.ts#L1-L43)
- [apps/web/src/modules/command-palette/command-palette.store.ts:1-120](file://apps/web/src/modules/command-palette/command-palette.store.ts#L1-L120)
- [apps/web/src/modules/dashboard/store.ts:1-151](file://apps/web/src/modules/dashboard/store.ts#L1-L151)
- [apps/web/src/modules/tracker/tracker.services.ts:1-27](file://apps/web/src/modules/tracker/tracker.services.ts#L1-L27)
- [apps/web/src/plugins/i18n.plugin.ts:1-21](file://apps/web/src/plugins/i18n.plugin.ts#L1-L21)
- [apps/web/src/plugins/naive.plugin.ts:1-3](file://apps/web/src/plugins/naive.plugin.ts#L1-L3)
- [apps/web/src/plugins/plausible.plugin.ts:1-38](file://apps/web/src/plugins/plausible.plugin.ts#L1-L38)

**章节来源**
- [apps/web/package.json:1-157](file://apps/web/package.json#L1-L157)
- [apps/web/README.md:1-133](file://apps/web/README.md#L1-L133)

## 核心组件
- **应用初始化**：`main.ts` 创建 Vue 应用，注册 Pinia、Head、i18n、Router、Naive UI、Plausible、Shadow DOM 插件，并启动 PWA Service Worker。
- **根容器**：`App.vue` 根据当前路由选择布局，绑定 Naive UI 主题、消息与通知容器，并同步国际化语言到本地存储。
- **路由系统**：`router.ts` 将 `tools/index.ts` 导出的工具列表动态映射为路由；在开发模式注入演示路由；通过 `afterEach` 记录最近使用的工具；并在浏览器环境下暴露 `__TOOLDOCK_ROUTER__` 供 Tauri 外部导航调用。
- **配置中心**：`config.ts` 使用 `figue` 对版本、基础路径、运行环境、Plausible 埋点开关等进行类型化校验与环境变量加载。
- **布局体系**：`layouts/index.ts` 导出 `base` 与 `toolLayout`；`base.layout.vue` 负责侧边栏、菜单、工具分类、头部按钮；`tool.layout.vue` 负责工具页标题、描述与 SEO 头信息。
- **工具系统**：`tools/index.ts` 聚合所有工具并按分类组织；`tools.store.ts` 计算工具列表、收藏与最近工具；`recent-tools.ts` 管理持久化的最近路径与收藏；`tools/registry/*` 将 IT-Tools 工具元数据适配为 ToolDock 的冻结型注册表定义。
- **模块层**：命令面板提供模糊搜索、快捷动作与工作流集成；仪表盘维护用户自定义快捷方式和外观；追踪模块封装 Plausible 事件上报。
- **插件层**：i18n 插件加载编译后的多语言消息；Naive UI 插件实例化 UI 库；Plausible 插件根据配置启用真实或空实现。

**章节来源**
- [apps/web/src/main.ts:1-29](file://apps/web/src/main.ts#L1-L29)
- [apps/web/src/App.vue:1-52](file://apps/web/src/App.vue#L1-L52)
- [apps/web/src/router.ts:1-84](file://apps/web/src/router.ts#L1-L84)
- [apps/web/src/config.ts:1-75](file://apps/web/src/config.ts#L1-L75)
- [apps/web/src/layouts/index.ts:1-7](file://apps/web/src/layouts/index.ts#L1-L7)
- [apps/web/src/layouts/base.layout.vue:1-200](file://apps/web/src/layouts/base.layout.vue#L1-L200)
- [apps/web/src/layouts/tool.layout.vue:1-135](file://apps/web/src/layouts/tool.layout.vue#L1-L135)
- [apps/web/src/tools/index.ts:1-200](file://apps/web/src/tools/index.ts#L1-L200)
- [apps/web/src/tools/tools.store.ts:1-96](file://apps/web/src/tools/tools.store.ts#L1-L96)
- [apps/web/src/tools/recent-tools.ts:1-35](file://apps/web/src/tools/recent-tools.ts#L1-L35)
- [apps/web/src/tools/registry/tool-definition.ts:1-59](file://apps/web/src/tools/registry/tool-definition.ts#L1-L59)
- [apps/web/src/tools/registry/adapter.ts:1-108](file://apps/web/src/tools/registry/adapter.ts#L1-L108)
- [apps/web/src/tools/registry/registry.ts:1-43](file://apps/web/src/tools/registry/registry.ts#L1-L43)
- [apps/web/src/modules/command-palette/command-palette.store.ts:1-120](file://apps/web/src/modules/command-palette/command-palette.store.ts#L1-L120)
- [apps/web/src/modules/dashboard/store.ts:1-151](file://apps/web/src/modules/dashboard/store.ts#L1-L151)
- [apps/web/src/modules/tracker/tracker.services.ts:1-27](file://apps/web/src/modules/tracker/tracker.services.ts#L1-L27)
- [apps/web/src/plugins/i18n.plugin.ts:1-21](file://apps/web/src/plugins/i18n.plugin.ts#L1-L21)
- [apps/web/src/plugins/naive.plugin.ts:1-3](file://apps/web/src/plugins/naive.plugin.ts#L1-L3)
- [apps/web/src/plugins/plausible.plugin.ts:1-38](file://apps/web/src/plugins/plausible.plugin.ts#L1-L38)

## 架构总览
Web 应用采用“应用壳 + 路由 + 布局 + 工具注册表 + 模块 + 插件”的分层架构。Vite 负责构建与开发体验，Pinia 管理跨组件状态，Vue Router 负责页面与工具导航，Naive UI 提供 UI 组件，UnoCSS 提供原子样式，PWA 提供离线缓存与可安装能力。

```mermaid
graph TB
  Browser["浏览器或 Tauri WebView"] --> AppShell["应用壳<br/>main.ts / App.vue"]
  AppShell --> Router["路由层<br/>router.ts"]
  AppShell --> Store["状态层<br/>Pinia"]
  AppShell --> Layout["布局层<br/>base.layout.vue / tool.layout.vue"]
  Router --> Tools["工具注册表<br/>tools/index.ts + registry/*"]
  Router --> Pages["页面模块<br/>Dashboard / Workflows / About"]
  AppShell --> Plugins["插件层<br/>i18n / Naive / Plausible"]
  Store --> Style["样式状态<br/>style.store.ts"]
  Store --> ToolStore["工具状态<br/>tools.store.ts"]
  Tools --> Registry["ToolDefinition 注册表<br/>registry/adapter.ts / registry.ts"]
  AppShell --> PWA["PWA Service Worker<br/>vite-plugin-pwa"]
```

**图表来源**
- [apps/web/src/main.ts:1-29](file://apps/web/src/main.ts#L1-L29)
- [apps/web/src/App.vue:1-52](file://apps/web/src/App.vue#L1-L52)
- [apps/web/src/router.ts:1-84](file://apps/web/src/router.ts#L1-L84)
- [apps/web/src/tools/index.ts:1-200](file://apps/web/src/tools/index.ts#L1-L200)
- [apps/web/src/tools/registry/adapter.ts:1-108](file://apps/web/src/tools/registry/adapter.ts#L1-L108)
- [apps/web/src/tools/registry/registry.ts:1-43](file://apps/web/src/tools/registry/registry.ts#L1-L43)
- [apps/web/src/stores/style.store.ts:1-21](file://apps/web/src/stores/style.store.ts#L1-L21)
- [apps/web/src/tools/tools.store.ts:1-96](file://apps/web/src/tools/tools.store.ts#L1-L96)
- [apps/web/vite.config.ts:1-116](file://apps/web/vite.config.ts#L1-L116)

## 详细组件分析

### 应用初始化流程
应用从 `main.ts` 启动，按顺序执行以下操作：
1. 注册 PWA Service Worker。
2. 创建 Vue 应用实例。
3. 注册 Pinia、Head、i18n、Router、Naive UI、Plausible、Shadow DOM 插件。
4. 挂载到 `#app` 节点。

```mermaid
sequenceDiagram
  participant Entry as "入口 main.ts"
  participant SW as "PWA Service Worker"
  participant App as "Vue 应用"
  participant Plugin as "已注册插件"
  participant Mount as "DOM 挂载"

  Entry->>SW: 注册 Service Worker
  Entry->>App: 创建应用实例
  Entry->>Plugin: 依次注册 Pinia / Head / i18n / Router / Naive / Plausible / Shadow DOM
  Entry->>Mount: 挂载到 #app
  Note over Entry,Mount: 应用就绪后可由 Router 渲染首页
```

**图表来源**
- [apps/web/src/main.ts:1-29](file://apps/web/src/main.ts#L1-L29)
- [apps/web/vite.config.ts:1-116](file://apps/web/vite.config.ts#L1-L116)

**章节来源**
- [apps/web/src/main.ts:1-29](file://apps/web/src/main.ts#L1-L29)

### 路由与工具注册机制
`router.ts` 的核心逻辑包括：
- 将 `tools/index.ts` 导出的工具数组转换为路由，统一标记 `isTool` 与 `toolLayout`。
- 处理工具的 `redirectFrom` 重定向规则。
- 在开发模式下注入演示路由。
- 在路由变更后记录最近使用的工具路径。
- 暴露 `window.__TOOLDOCK_ROUTER__` 并监听 `tooldock:navigate` 自定义事件，以便 Tauri 外壳驱动前端导航。

```mermaid
flowchart TD
  Start["路由模块加载"] --> MapTools["把 tools 数组映射为路由"]
  MapTools --> Redirects["生成 redirectFrom 重定向路由"]
  Redirects --> EnvRoutes{"是否开发环境？"}
  EnvRoutes -->|是| AddDemo["注入演示路由"]
  EnvRoutes -->|否| SkipDemo["跳过演示路由"]
  AddDemo --> BuildRouter["创建 Vue Router 实例"]
  SkipDemo --> BuildRouter
  BuildRouter --> AfterEach["afterEach 记录最近工具"]
  AfterEach --> Bridge{"是否在浏览器环境？"}
  Bridge -->|是| ExposeBridge["暴露 __TOOLDOCK_ROUTER__ 并监听 tooldock:navigate"]
  Bridge -->|否| End["结束"]
  ExposeBridge --> End
```

**图表来源**
- [apps/web/src/router.ts:1-84](file://apps/web/src/router.ts#L1-L84)
- [apps/web/src/tools/index.ts:1-200](file://apps/web/src/tools/index.ts#L1-L200)

**章节来源**
- [apps/web/src/router.ts:1-84](file://apps/web/src/router.ts#L1-L84)

### 工具系统与注册表
IT-Tools 的工具以分类数组形式集中导出，而 ToolDock 通过注册表将其适配为冻结型的 `ToolDefinition`。

```mermaid
classDiagram
  class Tool {
    +string path
    +string name
    +string description
    +string category
    +string[] keywords
    +string[] redirectFrom
  }

  class ToolWithCategory {
    +string path
    +string name
    +string description
    +string category
    +string[] keywords
    +boolean isNew
  }

  class ToolDefinition {
    +string id
    +string name
    +string description
    +string[] keywords
    +string category
    +string route
    +string runtime
    +string[] permissions
    +boolean supportsQuickPanel
    +boolean supportsClipboardInput
    +string[] redirectFrom
    +boolean featured
    +number searchBoost
  }

  class ToolRegistry {
    +all : ToolDefinition[]
    +routes : string[]
    +searchIndex
    +quickPanel : ToolDefinition[]
    +trayCandidates : ToolDefinition[]
    +byId : Map
    +byRoute : Map
  }

  Tool <|-- ToolWithCategory
  Tool --> ToolDefinition : "adapter.toToolDefinition"
  ToolWithCategory --> ToolDefinition : "adapter.toToolDefinition"
  ToolRegistry --> ToolDefinition : "持有"
```

**图表来源**
- [apps/web/src/tools/tool.ts:1-13](file://apps/web/src/tools/tool.ts#L1-L13)
- [apps/web/src/tools/index.ts:1-200](file://apps/web/src/tools/index.ts#L1-L200)
- [apps/web/src/tools/registry/tool-definition.ts:1-59](file://apps/web/src/tools/registry/tool-definition.ts#L1-L59)
- [apps/web/src/tools/registry/adapter.ts:1-108](file://apps/web/src/tools/registry/adapter.ts#L1-L108)
- [apps/web/src/tools/registry/registry.ts:1-43](file://apps/web/src/tools/registry/registry.ts#L1-L43)

工具注册表的构建过程如下：

```mermaid
flowchart TD
  A["source = toolsWithCategory"] --> B["buildRegistry(source)"]
  B --> C["assertMvpAntiDrift(all)"]
  C --> D["构造 byId / byRoute 索引"]
  D --> E["deriveRoutes(all)"]
  D --> F["deriveSearchIndex(all)"]
  D --> G["deriveQuickPanelCandidates(all)"]
  D --> H["deriveTrayCandidates(all)"]
  E --> I["返回 ToolRegistry"]
  F --> I
  G --> I
  H --> I
```

**图表来源**
- [apps/web/src/tools/registry/registry.ts:1-43](file://apps/web/src/tools/registry/registry.ts#L1-L43)
- [apps/web/src/tools/registry/adapter.ts:1-108](file://apps/web/src/tools/registry/adapter.ts#L1-L108)

**章节来源**
- [apps/web/src/tools/index.ts:1-200](file://apps/web/src/tools/index.ts#L1-L200)
- [apps/web/src/tools/tools.store.ts:1-96](file://apps/web/src/tools/tools.store.ts#L1-L96)
- [apps/web/src/tools/recent-tools.ts:1-35](file://apps/web/src/tools/recent-tools.ts#L1-L35)
- [apps/web/src/tools/registry/tool-definition.ts:1-59](file://apps/web/src/tools/registry/tool-definition.ts#L1-L59)
- [apps/web/src/tools/registry/adapter.ts:1-108](file://apps/web/src/tools/registry/adapter.ts#L1-L108)
- [apps/web/src/tools/registry/registry.ts:1-43](file://apps/web/src/tools/registry/registry.ts#L1-L43)

### 组件层次结构与布局
`App.vue` 是应用根组件，负责：
- 根据路由元信息选择布局。
- 切换 Naive UI 主题与覆盖样式。
- 同步语言设置到本地存储。
- 包裹消息与通知提供者。

`base.layout.vue` 提供主框架：侧边栏、工具分类菜单、顶部操作按钮、国际化选择、支持按钮与 Tracker 事件。  
`tool.layout.vue` 继承基础布局，为工具页提供标题、描述与内容插槽。

```mermaid
graph TB
  Root["App.vue"] --> ConfigProvider["Naive 主题配置"]
  ConfigProvider --> Base["base.layout.vue"]
  Base --> ContentSlot["内容插槽"]
  Root --> ToolLayout["tool.layout.vue"]
  ToolLayout --> Base
  ToolLayout --> ToolContent["工具内容区域"]
```

**图表来源**
- [apps/web/src/App.vue:1-52](file://apps/web/src/App.vue#L1-L52)
- [apps/web/src/layouts/base.layout.vue:1-200](file://apps/web/src/layouts/base.layout.vue#L1-L200)
- [apps/web/src/layouts/tool.layout.vue:1-135](file://apps/web/src/layouts/tool.layout.vue#L1-L135)

**章节来源**
- [apps/web/src/App.vue:1-52](file://apps/web/src/App.vue#L1-L52)
- [apps/web/src/layouts/index.ts:1-7](file://apps/web/src/layouts/index.ts#L1-L7)
- [apps/web/src/layouts/base.layout.vue:1-200](file://apps/web/src/layouts/base.layout.vue#L1-L200)
- [apps/web/src/layouts/tool.layout.vue:1-135](file://apps/web/src/layouts/tool.layout.vue#L1-L135)

### 命令面板与仪表盘
- **命令面板**：聚合工具选项、随机工具、主题切换、GitHub 链接、问题反馈、工作流设置与关于页面；支持模糊搜索；当输入匹配工作流快捷键时优先展示可复制结果。
- **仪表盘**：管理用户自定义快捷方式、外观配置、备注文本，并提供本地持久化、默认值恢复与列数计算。

```mermaid
sequenceDiagram
  participant User as "用户"
  participant Palette as "命令面板 store"
  participant ToolStore as "工具 store"
  participant Router as "Vue Router"
  participant Dashboard as "仪表盘 store"

  User->>Palette: 打开命令面板并输入关键词
  Palette->>ToolStore: 读取工具列表
  Palette->>Palette: 模糊搜索并分组
  Palette->>Router: 选择工具后跳转
  User->>Dashboard: 添加或编辑快捷方式
  Dashboard->>Dashboard: 规范化并持久化
```

**图表来源**
- [apps/web/src/modules/command-palette/command-palette.store.ts:1-120](file://apps/web/src/modules/command-palette/command-palette.store.ts#L1-L120)
- [apps/web/src/tools/tools.store.ts:1-96](file://apps/web/src/tools/tools.store.ts#L1-L96)
- [apps/web/src/modules/dashboard/store.ts:1-151](file://apps/web/src/modules/dashboard/store.ts#L1-L151)

**章节来源**
- [apps/web/src/modules/command-palette/command-palette.store.ts:1-120](file://apps/web/src/modules/command-palette/command-palette.store.ts#L1-L120)
- [apps/web/src/modules/dashboard/store.ts:1-151](file://apps/web/src/modules/dashboard/store.ts#L1-L151)

### 与 Tauri 外壳的集成方式
Web 应用在浏览器环境中暴露一个全局路由对象，并监听来自 Tauri 外壳的自定义导航事件。这使桌面外壳可以：
- 直接调用 `window.__TOOLDOCK_ROUTER__.push(path)` 进行页面跳转。
- 通过 `window.dispatchEvent(new CustomEvent('tooldock:navigate', { detail: { path } }))` 触发导航。

```mermaid
sequenceDiagram
  participant Tauri as "Tauri 外壳"
  participant Window as "浏览器 window"
  participant Router as "Vue Router"

  Tauri->>Window: 触发 tooldock:navigate 事件
  Window->>Router: router.push(event.detail.path)
  Router-->>Window: 完成页面跳转
  Note over Tauri,Router: 外壳可通过全局路由对象直接控制前端
```

**图表来源**
- [apps/web/src/router.ts:1-84](file://apps/web/src/router.ts#L1-L84)

**章节来源**
- [apps/web/src/router.ts:1-84](file://apps/web/src/router.ts#L1-L84)

## 依赖关系分析
Web 应用的技术栈由 `package.json` 与 `vite.config.ts` 共同决定：

| 类别 | 主要依赖 | 作用 |
|---|---|---|
| 运行时框架 | `vue`、`vue-router`、`pinia` | 组件框架、路由、状态管理 |
| UI 组件库 | `naive-ui` | 主题、表单、弹窗、表格等 UI 能力 |
| 构建工具 | `vite`、`@vitejs/plugin-vue`、`@vitejs/plugin-vue-jsx` | 快速构建与热更新 |
| 样式方案 | `unocss`、`less` | 原子样式与预处理器 |
| 国际化 | `vue-i18n`、`@intlify/unplugin-vue-i18n` | 多语言消息与插件 |
| PWA | `vite-plugin-pwa`、`workbox-window` | 可安装与离线缓存 |
| 工具函数与第三方库 | `lodash`、`date-fns`、`crypto-js`、`yaml`、`monaco-editor` 等 | 工具类、加密、编辑器等 |
| 测试 | `vitest`、`@vue/test-utils`、`playwright` | 单元测试与端到端测试 |

```mermaid
graph LR
  Vue["Vue 3"] --> Router["Vue Router"]
  Vue --> Pinia["Pinia"]
  Vue --> I18N["vue-i18n"]
  Vue --> Naive["Naive UI"]
  Vite["Vite"] --> PWA["vite-plugin-pwa"]
  Vite --> Uno["UnoCSS"]
  Vite --> AutoImport["自动导入"]
  Vite --> Icons["图标解析"]
  WebApp["Web 应用"] --> Vue
  WebApp --> Router
  WebApp --> Pinia
  WebApp --> I18N
  WebApp --> Naive
  WebApp --> PWA
  WebApp --> Uno
```

**图表来源**
- [apps/web/package.json:1-157](file://apps/web/package.json#L1-L157)
- [apps/web/vite.config.ts:1-116](file://apps/web/vite.config.ts#L1-L116)

**章节来源**
- [apps/web/package.json:1-157](file://apps/web/package.json#L1-L157)
- [apps/web/vite.config.ts:1-116](file://apps/web/vite.config.ts#L1-L116)

## 性能与构建优化
Vite 配置中包含多项针对性能和开发体验的优化：

- **目标平台**：构建目标设为 `esnext`，减少兼容代码体积。
- **PWA 策略**：使用 `generateSW` 生成 Service Worker，启用自动更新。
- **组件自动导入**：通过 `unplugin-auto-import` 自动引入常用 API，减少样板代码。
- **组件自动注册**：通过 `unplugin-vue-components` 自动注册 `src` 下的 `.vue` 组件，并接入 Naive UI 与图标解析器。
- **图标解析**：通过 `unplugin-icons` 按需解析图标。
- **样式方案**：启用 UnoCSS 提供原子样式能力。
- **Markdown 与 SVG 支持**：启用 Markdown 渲染与 SVG 加载器。
- **环境变量注入**：通过 `define` 注入版本号，便于运行时显示版本信息。
- **测试排除**：测试配置排除端到端测试文件，避免单元测试误跑。

建议在生产部署时关注以下优化方向：
- 确认 `BASE_URL` 与部署路径一致，避免静态资源 404。
- 检查 PWA manifest 中的图标路径是否与静态资源目录一致。
- 若工具数量继续增长，考虑对工具路由进一步懒加载或按分类拆分。
- 监控大型第三方库（如 Monaco Editor、crypto-js）的打包体积，必要时做条件引入或替换轻量实现。

**章节来源**
- [apps/web/vite.config.ts:1-116](file://apps/web/vite.config.ts#L1-L116)

## 开发环境快速上手
根据 `apps/web/README.md` 与 `package.json`，推荐开发流程如下：

| 任务 | 命令 | 说明 |
|---|---|---|
| 安装依赖 | `pnpm install` | 使用 pnpm 安装依赖 |
| 启动开发服务器 | `pnpm dev` | 启动 Vite 开发服务器 |
| 生产构建 | `pnpm build` | 先类型检查再构建 |
| 预览构建产物 | `pnpm preview` | 本地预览构建结果 |
| 单元测试 | `pnpm test` | 使用 Vitest |
| 端到端测试 | `pnpm test:e2e` | 使用 Playwright |
| 类型检查 | `pnpm typecheck` | 使用 vue-tsc |
| 代码检查 | `pnpm lint` | 使用 ESLint |
| 生成新工具 | `pnpm run script:create:tool my-tool-name` | 使用脚手架生成工具模板 |
| 生成 UI 组件模板 | `pnpm run script:create:ui` | 使用 Hygen 生成组件模板 |

环境变量关键点：
- `BASE_URL`：应用基础路径，影响路由历史与 PWA start_url。
- `PACKAGE_VERSION`：应用版本，由 Vite `define` 注入。
- `VITE_VERCEL_ENV`：运行环境枚举，用于控制开发特性。
- `VITE_TRACKER_ENABLED`、`VITE_PLAUSIBLE_DOMAIN`、`VITE_PLAUSIBLE_API_HOST`：控制 Plausible 埋点行为。

**章节来源**
- [apps/web/README.md:1-133](file://apps/web/README.md#L1-L133)
- [apps/web/package.json:1-157](file://apps/web/package.json#L1-L157)
- [apps/web/src/config.ts:1-75](file://apps/web/src/config.ts#L1-L75)

## 故障排查指南
常见问题与定位思路：

| 现象 | 可能原因 | 排查步骤 |
|---|---|---|
| 页面空白或白屏 | 应用未挂载或插件注册失败 | 检查 `main.ts` 中插件注册顺序与错误日志 |
| 路由跳转无效 | `BASE_URL` 配置错误或 Router history 配置不一致 | 核对 `config.app.baseUrl` 与 `vite.base` |
| 工具不显示 | 工具未正确加入 `toolsByCategory` | 检查 `tools/index.ts` 导入与分类数组 |
| 最近工具未记录 | Pinia 未激活或路由 `afterEach` 未执行 | 检查单元测试环境中的异步 store 初始化 |
| 多语言无效 | i18n 插件未注册或消息缺失 | 检查 `i18n.plugin.ts` 与 `locales` 文件 |
| PWA 不可用 | Service Worker 未注册或 manifest 路径错误 | 检查 `vite-plugin-pwa` 配置与静态资源路径 |
| 主题不生效 | Naive UI 主题提供者未包裹应用 | 检查 `App.vue` 中 `n-config-provider` |
| 埋点未上报 | Plausible 未启用或配置为空 | 检查 `config.plausible.isTrackerEnabled` 与实际域名 |

**章节来源**
- [apps/web/src/main.ts:1-29](file://apps/web/src/main.ts#L1-L29)
- [apps/web/src/router.ts:1-84](file://apps/web/src/router.ts#L1-L84)
- [apps/web/src/tools/tools.store.ts:1-96](file://apps/web/src/tools/tools.store.ts#L1-L96)
- [apps/web/src/plugins/i18n.plugin.ts:1-21](file://apps/web/src/plugins/i18n.plugin.ts#L1-L21)
- [apps/web/src/plugins/plausible.plugin.ts:1-38](file://apps/web/src/plugins/plausible.plugin.ts#L1-L38)
- [apps/web/src/App.vue:1-52](file://apps/web/src/App.vue#L1-L52)
- [apps/web/vite.config.ts:1-116](file://apps/web/vite.config.ts#L1-L116)

## 结论
oh-my-tools 的 Web 应用以 IT-Tools 为基础，通过清晰的分层架构把工具元数据、路由、布局、状态、模块与插件解耦。Vite 提供高性能开发与构建能力，Pinia 与 Vue Router 支撑跨组件状态与页面导航，Naive UI 与 UnoCSS 提供一致的界面体验，PWA 增强可安装与离线能力，注册表适配器则为 ToolDock 的冻结型工具模型提供安全演进路径。对于新加入的开发者，建议从 `main.ts` 理解应用启动，从 `router.ts` 理解导航与 Tauri 集成，从 `tools/index.ts` 与 `tools/registry/*` 理解工具注册机制，再从具体模块入手扩展功能。