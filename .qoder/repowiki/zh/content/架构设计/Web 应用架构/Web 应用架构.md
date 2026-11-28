# Web 应用架构

<cite>
**本文引用的文件**
- [apps/web/package.json](file://apps/web/package.json)
- [apps/web/vite.config.ts](file://apps/web/vite.config.ts)
- [apps/web/src/main.ts](file://apps/web/src/main.ts)
- [apps/web/src/App.vue](file://apps/web/src/App.vue)
- [apps/web/src/router.ts](file://apps/web/src/router.ts)
- [apps/web/src/config.ts](file://apps/web/src/config.ts)
- [apps/web/src/layouts/index.ts](file://apps/web/src/layouts/index.ts)
- [apps/web/src/layouts/base.layout.vue](file://apps/web/src/layouts/base.layout.vue)
- [apps/web/src/layouts/tool.layout.vue](file://apps/web/src/layouts/tool.layout.vue)
- [apps/web/src/tools/index.ts](file://apps/web/src/tools/index.ts)
- [apps/web/src/tools/tool.ts](file://apps/web/src/tools/tool.ts)
- [apps/web/src/tools/tools.types.ts](file://apps/web/src/tools/tools.types.ts)
- [apps/web/src/tools/tools.store.ts](file://apps/web/src/tools/tools.store.ts)
- [apps/web/src/tools/recent-tools.ts](file://apps/web/src/tools/recent-tools.ts)
- [apps/web/src/tools/registry/index.ts](file://apps/web/src/tools/registry/index.ts)
- [apps/web/src/tools/registry/tool-definition.ts](file://apps/web/src/tools/registry/tool-definition.ts)
- [apps/web/src/tools/registry/adapter.ts](file://apps/web/src/tools/registry/adapter.ts)
- [apps/web/src/tools/registry/registry.ts](file://apps/web/src/tools/registry/registry.ts)
- [apps/web/src/components/CollapsibleToolMenu.vue](file://apps/web/src/components/CollapsibleToolMenu.vue)
- [apps/web/src/components/ToolCard.vue](file://apps/web/src/components/ToolCard.vue)
- [apps/web/src/plugins/i18n.plugin.ts](file://apps/web/src/plugins/i18n.plugin.ts)
- [apps/web/src/plugins/plausible.plugin.ts](file://apps/web/src/plugins/plausible.plugin.ts)
- [apps/web/src/stores/style.store.ts](file://apps/web/src/stores/style.store.ts)
- [apps/web/src/modules/command-palette/command-palette.store.ts](file://apps/web/src/modules/command-palette/command-palette.store.ts)
- [apps/web/src/modules/dashboard/store.ts](file://apps/web/src/modules/dashboard/store.ts)
- [apps/desktop/src-tauri/Cargo.toml](file://apps/desktop/src-tauri/Cargo.toml)
- [apps/desktop/src-tauri/tauri.conf.json](file://apps/desktop/src-tauri/tauri.conf.json)
</cite>

## 目录
1. [简介](#简介)
2. [项目结构](#项目结构)
3. [核心组件](#核心组件)
4. [架构总览](#架构总览)
5. [详细组件分析](#详细组件分析)
6. [依赖关系分析](#依赖关系分析)
7. [性能与构建优化](#性能与构建优化)
8. [本地存储策略](#本地存储策略)
9. [Tauri 外壳集成点](#tauri-外壳集成点)
10. [扩展指南：如何添加新工具](#扩展指南如何添加新工具)
11. [故障排查](#故障排查)
12. [结论](#结论)

## 简介
本仓库中的 Web 应用是一个基于 IT-Tools fork 的 Vue 3 开发者工具箱。它以 Vite 为构建工具，使用 vue-router 管理路由，Pinia 管理状态，Naive UI 提供基础 UI，并通过一个统一的工具注册中心组织大量独立工具页面。应用同时作为 ToolDock 桌面端的前端界面，通过自定义事件桥接 Tauri 外壳的路由能力。

该文档面向前端开发者，重点解释以下主题：
- 应用初始化流程与插件装配顺序
- defineTool 包装器、工具类型和分类机制
- 动态路由生成与导航桥接
- 工具注册中心的冻结契约、适配器和派生视图
- 本地存储策略、PWA 配置与性能优化建议
- 与 Tauri 外壳的集成边界

## 项目结构
Web 应用位于 `apps/web`，采用按功能域组织的结构：
- `src/pages`：页面级组件，如首页、仪表板、关于页和工作流页
- `src/layouts`：布局组件，包括通用布局和工具详情页布局
- `src/components`：可复用 UI 组件，如工具卡片、折叠菜单、收藏按钮等
- `src/tools`：工具元数据、分类、注册中心、最近工具和类型定义
- `src/modules`：业务模块，如命令面板、仪表板、国际化组件、追踪器等
- `src/plugins`：Vue 插件，如国际化、统计分析、Naive UI 配置
- `src/composable`：组合式函数，如模糊搜索、下载、校验等
- `src/ui`：内部 UI 库组件
- `src/stores`：全局样式相关 Pinia store
- `src/utils`：纯工具函数

```mermaid
graph TB
  main_ts["main.ts<br/>应用入口"] --> app_vue["App.vue<br/>根组件"]
  app_vue --> router_ts["router.ts<br/>路由系统"]
  app_vue --> layouts_index["layouts/index.ts<br/>布局映射"]
  router_ts --> tools_index["tools/index.ts<br/>工具列表"]
  tools_index --> registry_index["tools/registry/index.ts<br/>注册中心导出"]
  registry_index --> registry_adapter["registry/adapter.ts<br/>适配器"]
  registry_index --> registry_registry["registry/registry.ts<br/>创建注册表"]
  app_vue --> plugins_i18n["plugins/i18n.plugin.ts<br/>国际化"]
  app_vue --> plugins_plausible["plugins/plausible.plugin.ts<br/>统计"]
  app_vue --> style_store["stores/style.store.ts<br/>样式状态"]
  base_layout["layouts/base.layout.vue<br/>主布局"] --> collapsible_menu["components/CollapsibleToolMenu.vue<br/>工具菜单"]
  tool_layout["layouts/tool.layout.vue<br/>工具详情布局"] --> favorite_button["components/FavoriteButton.vue<br/>收藏按钮"]
```

**图表来源**
- [apps/web/src/main.ts:1-29](file://apps/web/src/main.ts#L1-L29)
- [apps/web/src/App.vue:1-52](file://apps/web/src/App.vue#L1-L52)
- [apps/web/src/router.ts:1-84](file://apps/web/src/router.ts#L1-L84)
- [apps/web/src/tools/index.ts:1-200](file://apps/web/src/tools/index.ts#L1-L200)
- [apps/web/src/tools/registry/index.ts:1-3](file://apps/web/src/tools/registry/index.ts#L1-L3)
- [apps/web/src/tools/registry/adapter.ts:1-108](file://apps/web/src/tools/registry/adapter.ts#L1-L108)
- [apps/web/src/tools/registry/registry.ts:1-43](file://apps/web/src/tools/registry/registry.ts#L1-L43)
- [apps/web/src/layouts/index.ts:1-7](file://apps/web/src/layouts/index.ts#L1-L7)
- [apps/web/src/layouts/base.layout.vue:1-200](file://apps/web/src/layouts/base.layout.vue#L1-L200)
- [apps/web/src/layouts/tool.layout.vue:1-135](file://apps/web/src/layouts/tool.layout.vue#L1-L135)
- [apps/web/src/components/CollapsibleToolMenu.vue:1-114](file://apps/web/src/components/CollapsibleToolMenu.vue#L1-L114)

**章节来源**
- [apps/web/package.json:1-157](file://apps/web/package.json#L1-L157)
- [apps/web/vite.config.ts:1-116](file://apps/web/vite.config.ts#L1-L116)
- [apps/web/src/main.ts:1-29](file://apps/web/src/main.ts#L1-L29)
- [apps/web/src/App.vue:1-52](file://apps/web/src/App.vue#L1-L52)

## 核心组件
### 应用入口与插件装配
应用入口创建 Vue 实例后依次安装以下能力：
- Pinia 状态管理
- @vueuse/head 页面头部管理
- 国际化插件
- 路由
- Naive UI
- Plausible 统计分析
- Shadow DOM 支持
- PWA Service Worker 自动注册

初始化顺序决定了全局能力是否可用。例如，路由守卫在路由安装后生效，Pinia store 在 Pinia 安装后可用。

**章节来源**
- [apps/web/src/main.ts:1-29](file://apps/web/src/main.ts#L1-L29)

### 根组件与主题切换
根组件负责：
- 根据当前路由选择布局
- 根据样式 store 切换深色或浅色主题
- 同步语言到本地存储
- 包裹消息提示、通知和全局样式提供者

**章节来源**
- [apps/web/src/App.vue:1-52](file://apps/web/src/App.vue#L1-L52)
- [apps/web/src/stores/style.store.ts:1-21](file://apps/web/src/stores/style.store.ts#L1-L21)

### 路由系统与工具动态路由
路由系统集中维护静态页面和动态工具路由：
- 静态页面：首页、仪表板、关于页、工作流页
- 动态工具路由：从 `tools/index.ts` 的工具列表中生成
- 重定向路由：支持工具的多路径入口
- 开发环境可选 demo 路由
- 404 兜底路由

每个工具路由都会附加 `isTool`、`layout`、`name` 等元信息，用于布局选择和 SEO 标题。

**章节来源**
- [apps/web/src/router.ts:1-84](file://apps/web/src/router.ts#L1-L84)

### 布局系统
布局系统提供两种布局：
- 基础布局：包含侧边栏、顶部导航、工具菜单、版本信息和链接
- 工具布局：继承基础布局，增加工具标题、描述、收藏按钮和内容区域

布局由路由元信息决定，工具类路由默认使用工具布局。

**章节来源**
- [apps/web/src/layouts/index.ts:1-7](file://apps/web/src/layouts/index.ts#L1-L7)
- [apps/web/src/layouts/base.layout.vue:1-200](file://apps/web/src/layouts/base.layout.vue#L1-L200)
- [apps/web/src/layouts/tool.layout.vue:1-135](file://apps/web/src/layouts/tool.layout.vue#L1-L135)

## 架构总览
应用整体分为五层：
- 运行时层：Vue 应用、Vite 构建产物、PWA
- 平台层：Tauri 窗口、托盘、全局快捷键、单实例
- 路由层：vue-router 与动态工具路由
- 数据层：Pinia store、本地存储、国际化资源
- 表现层：Naive UI、UnoCSS、图标、布局与工具页面

```mermaid
graph TB
  tauri["Tauri 外壳<br/>Cargo.toml / tauri.conf.json"] --> web_app["Web 应用<br/>Vue 3 + Vite"]
  web_app --> pwa["PWA<br/>vite-plugin-pwa"]
  web_app --> i18n["国际化<br/>vue-i18n"]
  web_app --> ui_lib["UI 库<br/>Naive UI + UnoCSS"]
  web_app --> router["路由<br/>vue-router"]
  web_app --> stores["状态<br/>Pinia"]
  router --> tool_registry["工具注册中心<br/>registry"]
  stores --> dashboard_store["仪表板 Store"]
  stores --> command_palette["命令面板 Store"]
  web_app --> plausible["Plausible 统计"]
```

**图表来源**
- [apps/desktop/src-tauri/Cargo.toml:1-28](file://apps/desktop/src-tauri/Cargo.toml#L1-L28)
- [apps/desktop/src-tauri/tauri.conf.json:1-41](file://apps/desktop/src-tauri/tauri.conf.json#L1-L41)
- [apps/web/vite.config.ts:1-116](file://apps/web/vite.config.ts#L1-L116)
- [apps/web/src/plugins/i18n.plugin.ts:1-21](file://apps/web/src/plugins/i18n.plugin.ts#L1-L21)
- [apps/web/src/plugins/plausible.plugin.ts:1-38](file://apps/web/src/plugins/plausible.plugin.ts#L1-L38)
- [apps/web/src/router.ts:1-84](file://apps/web/src/router.ts#L1-L84)
- [apps/web/src/tools/registry/registry.ts:1-43](file://apps/web/src/tools/registry/registry.ts#L1-L43)
- [apps/web/src/modules/dashboard/store.ts:1-151](file://apps/web/src/modules/dashboard/store.ts#L1-L151)
- [apps/web/src/modules/command-palette/command-palette.store.ts:1-120](file://apps/web/src/modules/command-palette/command-palette.store.ts#L1-L120)

## 详细组件分析

### 工具定义与 defineTool 包装器
工具定义遵循统一类型接口，包含名称、路径、描述、关键词、懒加载组件、图标、可选重定向路径和新工具标记。`defineTool` 包装器会根据 `createdAt` 判断工具是否为“新工具”，从而在前端展示“新”标签。

```mermaid
classDiagram
    class Tool {
        +string name
        +string path
        +string description
        +string[] keywords
        +component() Promise~Component~
        +Component icon
        +string[] redirectFrom
        +boolean isNew
        +Date createdAt
    }

    class ToolCategory {
        +string name
        +Tool[] components
    }

    class ToolWithCategory {
        +string category
    }

    Tool <|-- ToolWithCategory : "扩展"
```

**图表来源**
- [apps/web/src/tools/tools.types.ts:1-20](file://apps/web/src/tools/tools.types.ts#L1-L20)
- [apps/web/src/tools/tool.ts:1-13](file://apps/web/src/tools/tool.ts#L1-L13)

**章节来源**
- [apps/web/src/tools/tools.types.ts:1-20](file://apps/web/src/tools/tools.types.ts#L1-L20)
- [apps/web/src/tools/tool.ts:1-13](file://apps/web/src/tools/tool.ts#L1-L13)

### 工具分类机制
工具分类由 `tools/index.ts` 显式维护，将工具按 Crypto、Converter、Web、Images and videos、Development、Network、Math、Measurement、Text、Data 等类别分组。最终会扁平化为工具列表，并生成带分类信息的工具集合。

这个设计便于侧边栏菜单、仪表盘、搜索索引和工具卡片渲染。

**章节来源**
- [apps/web/src/tools/index.ts:1-200](file://apps/web/src/tools/index.ts#L1-L200)

### 动态路由生成
路由系统读取工具列表，为每个工具生成路由对象，并把工具元信息注入路由 meta。重定向工具会通过 `redirectFrom` 生成多个旧路径到新路径的重定向规则。

```mermaid
flowchart TD
  Start["开始：加载工具列表"] --> MapTools["映射工具为路由"]
  MapTools --> AddMeta["添加 isTool、layout、name 等元信息"]
  AddMeta --> Redirects["处理 redirectFrom 生成重定向路由"]
  Redirects --> MergeRoutes["合并静态路由、工具路由、重定向路由"]
  MergeRoutes --> AfterEach["afterEach 记录最近工具路径"]
  AfterEach --> End["结束：路由器就绪"]
```

**图表来源**
- [apps/web/src/router.ts:1-84](file://apps/web/src/router.ts#L1-L84)

**章节来源**
- [apps/web/src/router.ts:1-84](file://apps/web/src/router.ts#L1-L84)

### 导航桥接与外部路由
应用暴露 `__TOOLDOCK_ROUTER__` 给外部外壳，并监听 `tooldock:navigate` 自定义事件。当 Tauri 外壳或其他宿主触发该事件时，前端会调用 `router.push` 完成导航。这是 Tauri 与 Web 应用之间的关键集成点。

此外，路由 `afterEach` 钩子会记录最近使用的工具路径，供“最近工具”和“快速可用”体验使用。

**章节来源**
- [apps/web/src/router.ts:1-84](file://apps/web/src/router.ts#L1-L84)

### 工具注册中心设计
工具注册中心是 ToolDock 第二阶段的关键抽象，它把上游 IT-Tools 的工具元数据转换为统一的 `ToolDefinition`，并生成多种派生视图：
- 所有工具
- 路由列表
- 搜索索引
- 快捷面板候选项
- 托盘候选项
- 按 id 和 route 查找的映射

注册中心还包含 MVP 工具的冻结 ID、冻结路由和中文字符串关键字，用于防止路由漂移并提升中文搜索体验。

```mermaid
classDiagram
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
        +ToolDefinition[] all
        +string[] routes
        +SearchIndexEntry[] searchIndex
        +ToolDefinition[] quickPanel
        +ToolDefinition[] trayCandidates
        +Map byId
        +Map byRoute
    }

    class Adapter {
        +toToolDefinition(tool) ToolDefinition
        +buildRegistry(tools) ToolDefinition[]
        +deriveRoutes(registry) string[]
        +deriveSearchIndex(registry) SearchIndexEntry[]
        +deriveQuickPanelCandidates(registry) ToolDefinition[]
        +deriveTrayCandidates(registry, limit) ToolDefinition[]
        +findMvpRouteDrift(registry) DriftReport[]
        +assertMvpAntiDrift(registry) void
    }

    ToolRegistry --> ToolDefinition : "持有"
    Adapter --> ToolDefinition : "创建"
```

**图表来源**
- [apps/web/src/tools/registry/tool-definition.ts:1-59](file://apps/web/src/tools/registry/tool-definition.ts#L1-L59)
- [apps/web/src/tools/registry/adapter.ts:1-108](file://apps/web/src/tools/registry/adapter.ts#L1-L108)
- [apps/web/src/tools/registry/registry.ts:1-43](file://apps/web/src/tools/registry/registry.ts#L1-L43)

**章节来源**
- [apps/web/src/tools/registry/index.ts:1-3](file://apps/web/src/tools/registry/index.ts#L1-L3)
- [apps/web/src/tools/registry/tool-definition.ts:1-59](file://apps/web/src/tools/registry/tool-definition.ts#L1-L59)
- [apps/web/src/tools/registry/adapter.ts:1-108](file://apps/web/src/tools/registry/adapter.ts#L1-L108)
- [apps/web/src/tools/registry/registry.ts:1-43](file://apps/web/src/tools/registry/registry.ts#L1-L43)

### 工具加载时序图
```mermaid
sequenceDiagram
    participant Browser as "浏览器"
    participant Main as "main.ts"
    participant App as "App.vue"
    participant Router as "router.ts"
    participant Tools as "tools/index.ts"
    participant Registry as "tools/registry/registry.ts"
    participant Store as "tools/tools.store.ts"

    Browser->>Main: 加载应用
    Main->>Main: 注册 PWA Service Worker
    Main->>App: 创建 Vue 应用并挂载插件
    App->>Router: 安装路由
    Router->>Tools: 读取工具列表
    Tools-->>Router: 返回工具数组
    Router->>Router: 生成动态路由和重定向
    Router->>Store: afterEach 记录最近工具
    Store->>Store: 持久化最近工具路径
    App->>Registry: 计算工具注册表快照
    Registry-->>App: 返回路由、搜索索引、候选项
```

**图表来源**
- [apps/web/src/main.ts:1-29](file://apps/web/src/main.ts#L1-L29)
- [apps/web/src/App.vue:1-52](file://apps/web/src/App.vue#L1-L52)
- [apps/web/src/router.ts:1-84](file://apps/web/src/router.ts#L1-L84)
- [apps/web/src/tools/index.ts:1-200](file://apps/web/src/tools/index.ts#L1-L200)
- [apps/web/src/tools/registry/registry.ts:1-43](file://apps/web/src/tools/registry/registry.ts#L1-L43)
- [apps/web/src/tools/tools.store.ts:1-96](file://apps/web/src/tools/tools.store.ts#L1-L96)

### 组件层次结构图
```mermaid
graph TB
  app["App.vue"] --> base_layout["base.layout.vue"]
  base_layout --> menu_layout["MenuLayout.vue"]
  base_layout --> collapsible_menu["CollapsibleToolMenu.vue"]
  base_layout --> navbar_buttons["NavbarButtons.vue"]
  base_layout --> command_palette["command-palette"]
  base_layout --> locale_selector["locale-selector"]
  base_layout --> content_slot["RouterView 内容区"]
  tool_layout["tool.layout.vue"] --> base_layout
  tool_layout --> favorite_button["FavoriteButton.vue"]
  collapsible_menu --> menu_icon_item["MenuIconItem.vue"]
  content_slot --> tool_card["ToolCard.vue"]
```

**图表来源**
- [apps/web/src/App.vue:1-52](file://apps/web/src/App.vue#L1-L52)
- [apps/web/src/layouts/base.layout.vue:1-200](file://apps/web/src/layouts/base.layout.vue#L1-L200)
- [apps/web/src/layouts/tool.layout.vue:1-135](file://apps/web/src/layouts/tool.layout.vue#L1-L135)
- [apps/web/src/components/CollapsibleToolMenu.vue:1-114](file://apps/web/src/components/CollapsibleToolMenu.vue#L1-L114)
- [apps/web/src/components/ToolCard.vue:1-41](file://apps/web/src/components/ToolCard.vue#L1-L41)

## 依赖关系分析
### 包依赖概览
Web 应用的核心依赖包括：
- Vue 3 生态：vue、vue-router、pinia、@vueuse/core、@vueuse/head
- UI 与样式：naive-ui、unocss、@tabler/icons-vue、@vicons/tabler、@vicons/material
- 工具库：crypto-js、date-fns、yaml、json5、qrcode、monaco-editor、markdown-it 等
- 构建与测试：vite、vitest、playwright、eslint、prettier
- 统计与分析：plausible-tracker
- 国际化：vue-i18n、@intlify/unplugin-vue-i18n

**章节来源**
- [apps/web/package.json:1-157](file://apps/web/package.json#L1-L157)

### 模块耦合关系
- `router.ts` 强依赖 `tools/index.ts` 和 `config.ts`
- `tools.store.ts` 依赖 `tools/index.ts`、`recent-tools.ts`、`tools/types.ts` 和 `registry/index.ts`
- `base.layout.vue` 依赖 `tools.store.ts`、`config.ts`、`style.store.ts` 和工具类型
- `registry` 模块依赖 `tools/index.ts` 的原始工具数据，并对外输出稳定的 `ToolDefinition` 契约

这种设计使工具定义、路由、菜单、搜索、托盘候选项共享同一份数据源，减少并行维护成本。

**章节来源**
- [apps/web/src/router.ts:1-84](file://apps/web/src/router.ts#L1-L84)
- [apps/web/src/tools/tools.store.ts:1-96](file://apps/web/src/tools/tools.store.ts#L1-L96)
- [apps/web/src/layouts/base.layout.vue:1-200](file://apps/web/src/layouts/base.layout.vue#L1-L200)
- [apps/web/src/tools/registry/registry.ts:1-43](file://apps/web/src/tools/registry/registry.ts#L1-L43)

## 性能与构建优化
### Vite 构建配置要点
- 启用 Vue I18n JIT 编译和仅运行时模式，减少国际化体积
- 使用 unplugin-auto-import 自动导入常用 API，减少样板代码
- 使用 unplugin-vue-components 自动解析 Naive UI 组件和图标
- 使用 vite-plugin-pwa 生成 Service Worker，支持离线和 PWA 行为
- 使用 unocss 原子化 CSS，按需生成样式
- 设置构建目标为 esnext，利于现代浏览器优化
- 通过 define 注入 `PACKAGE_VERSION`，便于运行期显示版本

**章节来源**
- [apps/web/vite.config.ts:1-116](file://apps/web/vite.config.ts#L1-L116)

### 工具组件懒加载
每个工具的 component 字段都是懒加载函数，避免一次性加载所有工具页面。这显著降低首屏体积，适合工具数量较多的场景。

**章节来源**
- [apps/web/src/tools/tools.types.ts:1-20](file://apps/web/src/tools/tools.types.ts#L1-L20)

### 运行时优化建议
- 对大数据量工具结果使用虚拟滚动或分页
- 对图片、二维码等生成结果使用缓存或 Blob URL
- 对复杂计算使用 Web Worker（可通过未来插件运行时扩展）
- 避免在高频回调中频繁更新 Pinia store，必要时合并状态变更
- 合理使用 computed 和 watchEffect，避免不必要的响应式更新

[本节为通用性能指导，不直接分析具体代码行]

## 本地存储策略
### 最近工具与收藏
最近工具和收藏都只存储路径或名称字符串，不存储工具完整对象，符合隐私和安全要求。最近工具最多保留固定数量，并使用去重和插入头部的策略。

存储键包括：
- 最近工具路径：`tooldock.recentToolPaths.v1`
- 收藏工具名称或路径：`favoriteToolsName`
- 菜单分类折叠状态：`menu-tool-option:collapsed-categories`
- 语言偏好：通过 `syncRef` 同步到 `locale`
- 侧边栏折叠状态：`isMenuCollapsed`

**章节来源**
- [apps/web/src/tools/recent-tools.ts:1-35](file://apps/web/src/tools/recent-tools.ts#L1-L35)
- [apps/web/src/tools/tools.store.ts:1-96](file://apps/web/src/tools/tools.store.ts#L1-L96)
- [apps/web/src/components/CollapsibleToolMenu.vue:1-114](file://apps/web/src/components/CollapsibleToolMenu.vue#L1-L114)
- [apps/web/src/App.vue:1-52](file://apps/web/src/App.vue#L1-L52)
- [apps/web/src/stores/style.store.ts:1-21](file://apps/web/src/stores/style.store.ts#L1-L21)

### 仪表板状态存储
仪表板模块有自己的持久化逻辑，负责保存快捷方式、外观、壁纸、列数和笔记。所有修改都会调用持久化函数，确保刷新后状态恢复。

**章节来源**
- [apps/web/src/modules/dashboard/store.ts:1-151](file://apps/web/src/modules/dashboard/store.ts#L1-L151)

## Tauri 外壳集成点
### 构建与运行配置
Tauri 配置指定：
- 产品名：ToolDock
- 版本号：0.1.1
- 标识符：com.bingooyong.tooldock
- 开发时启动 Vite 服务端口 5174
- 生产构建前端目录为 `../../web/dist`
- CSP 安全策略允许 IPC 和本地代理连接
- macOS 最低系统版本 12.0

**章节来源**
- [apps/desktop/src-tauri/tauri.conf.json:1-41](file://apps/desktop/src-tauri/tauri.conf.json#L1-L41)

### Rust 依赖与特性
Rust crate 启用托盘图标、图像 PNG、Shell 插件、单实例、全局快捷键和自动启动能力。发布配置开启 LTO 和 abort panic，有助于减小体积和提高稳定性。

**章节来源**
- [apps/desktop/src-tauri/Cargo.toml:1-28](file://apps/desktop/src-tauri/Cargo.toml#L1-L28)

### 前端导航桥接
前端通过全局对象和自定义事件与外壳通信：
- 暴露 `window.__TOOLDOCK_ROUTER__` 供外壳获取路由实例
- 监听 `tooldock:navigate` 事件并调用 `router.push`

这是 Tauri 外壳驱动 Web 路由的主要通道。

**章节来源**
- [apps/web/src/router.ts:1-84](file://apps/web/src/router.ts#L1-L84)

## 扩展指南：如何添加新工具
### 步骤一：创建工具模块
在每个工具目录下创建一个工具定义文件，导出名为 `tool` 的对象。对象应包含：
- 名称
- 路径
- 描述
- 关键词
- 懒加载组件
- 图标
- 可选重定向路径
- 可选创建时间

然后使用 `defineTool` 包装该对象。

**章节来源**
- [apps/web/src/tools/tool.ts:1-13](file://apps/web/src/tools/tool.ts#L1-L13)
- [apps/web/src/tools/tools.types.ts:1-20](file://apps/web/src/tools/tools.types.ts#L1-L20)

### 步骤二：注册到工具分类
在 `tools/index.ts` 中：
- 导入新工具
- 将其加入对应分类的 `components` 数组
- 保持分类语义清晰，避免工具散落在无关分类中

**章节来源**
- [apps/web/src/tools/index.ts:1-200](file://apps/web/src/tools/index.ts#L1-L200)

### 步骤三：验证路由和菜单
添加工具后，应检查：
- 路由是否正确生成
- 侧边栏菜单是否显示
- 工具卡片是否可点击跳转
- 收藏和最近工具是否正常记录
- 搜索是否能找到该工具

### 步骤四：如需支持 Tauri 托盘或快捷面板
若希望工具出现在托盘候选或快捷面板中，需要关注注册中心适配器生成的 `featured`、`supportsQuickPanel`、`searchBoost` 等字段。对于 MVP 工具，注册中心会自动增强这些字段；普通工具也可根据需要调整关键词和分类。

**章节来源**
- [apps/web/src/tools/registry/adapter.ts:1-108](file://apps/web/src/tools/registry/adapter.ts#L1-L108)
- [apps/web/src/tools/registry/tool-definition.ts:1-59](file://apps/web/src/tools/registry/tool-definition.ts#L1-L59)

## 故障排查
### 路由无法访问工具
常见问题：
- 工具未导入 `tools/index.ts`
- 工具路径与其他路由冲突
- 工具组件懒加载失败
- 路由元信息缺失导致布局异常

排查方法：
- 确认工具已导出并被分类引用
- 检查 `router.ts` 的动态路由生成逻辑
- 打开浏览器控制台查看组件加载错误
- 检查工具布局是否正确使用 `route.meta.name` 和 `route.meta.description`

**章节来源**
- [apps/web/src/router.ts:1-84](file://apps/web/src/router.ts#L1-L84)
- [apps/web/src/layouts/tool.layout.vue:1-135](file://apps/web/src/layouts/tool.layout.vue#L1-L135)

### 收藏或最近工具丢失
常见问题：
- 浏览器禁用本地存储
- 存储键被清理
- 路径格式不正确
- 多标签页状态不一致

排查方法：
- 检查浏览器 Application 面板中的 Local Storage
- 确认存储键是否与 `recent-tools.ts` 一致
- 检查路径是否以 `/` 开头
- 在多标签页场景下注意状态同步

**章节来源**
- [apps/web/src/tools/recent-tools.ts:1-35](file://apps/web/src/tools/recent-tools.ts#L1-L35)
- [apps/web/src/tools/tools.store.ts:1-96](file://apps/web/src/tools/tools.store.ts#L1-L96)

### 国际化文本未显示
常见问题：
- 缺少翻译 key
- 语言未正确同步
- i18n 插件未安装

排查方法：
- 检查 `locales` 下的翻译文件
- 确认 `i18n.plugin.ts` 已安装
- 检查 `App.vue` 中的语言同步逻辑

**章节来源**
- [apps/web/src/plugins/i18n.plugin.ts:1-21](file://apps/web/src/plugins/i18n.plugin.ts#L1-L21)
- [apps/web/src/App.vue:1-52](file://apps/web/src/App.vue#L1-L52)

### Tauri 导航无效
常见问题：
- 外壳未触发 `tooldock:navigate`
- 前端未暴露路由对象
- 事件监听未注册

排查方法：
- 检查 `router.ts` 中是否挂载 `__TOOLDOCK_ROUTER__`
- 检查是否监听 `tooldock:navigate`
- 检查 Tauri 配置中的 CSP 是否允许 IPC

**章节来源**
- [apps/web/src/router.ts:1-84](file://apps/web/src/router.ts#L1-L84)
- [apps/desktop/src-tauri/tauri.conf.json:1-41](file://apps/desktop/src-tauri/tauri.conf.json#L1-L41)

## 结论
oh-my-tools Web 应用以清晰的模块化结构和统一的工具注册中心为核心，将大量独立工具组织成可搜索、可收藏、可导航的开发者工具箱。其优势包括：
- 工具定义与路由解耦，新增工具成本低
- 注册中心提供冻结契约和适配器，便于 ToolDock 桌面端扩展
- 本地存储策略简洁且注重隐私
- Vite 构建配置兼顾现代浏览器性能和开发体验
- Tauri 集成点明确，便于桌面外壳驱动前端路由

对于前端开发者，推荐优先掌握以下扩展模式：
- 使用 `defineTool` 定义工具
- 将工具加入分类
- 利用注册中心派生视图进行托盘、搜索和快捷面板扩展
- 通过 Pinia 和本地存储管理用户偏好
- 遵循懒加载和轻量数据原则，保证性能