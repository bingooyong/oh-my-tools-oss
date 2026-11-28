# Web 应用架构

<cite>
**本文引用的文件**   
- [apps/web/package.json](file://apps/web/package.json)
- [apps/web/vite.config.ts](file://apps/web/vite.config.ts)
- [apps/web/tsconfig.app.json](file://apps/web/tsconfig.app.json)
- [apps/web/unocss.config.ts](file://apps/web/unocss.config.ts)
- [apps/web/src/main.ts](file://apps/web/src/main.ts)
- [apps/web/src/App.vue](file://apps/web/src/App.vue)
- [apps/web/src/router.ts](file://apps/web/src/router.ts)
- [apps/web/src/config.ts](file://apps/web/src/config.ts)
- [apps/web/src/layouts/index.ts](file://apps/web/src/layouts/index.ts)
- [apps/web/src/layouts/base.layout.vue](file://apps/web/src/layouts/base.layout.vue)
- [apps/web/src/layouts/tool.layout.vue](file://apps/web/src/layouts/tool.layout.vue)
- [apps/web/src/plugins/naive.plugin.ts](file://apps/web/src/plugins/naive.plugin.ts)
- [apps/web/src/plugins/i18n.plugin.ts](file://apps/web/src/plugins/i18n.plugin.ts)
- [apps/web/src/plugins/plausible.plugin.ts](file://apps/web/src/plugins/plausible.plugin.ts)
- [apps/web/src/stores/style.store.ts](file://apps/web/src/stores/style.store.ts)
- [apps/web/src/themes.ts](file://apps/web/src/themes.ts)
- [apps/web/src/tools/index.ts](file://apps/web/src/tools/index.ts)
- [apps/web/src/tools/tool.ts](file://apps/web/src/tools/tool.ts)
- [apps/web/src/tools/tools.store.ts](file://apps/web/src/tools/tools.store.ts)
- [apps/web/src/tools/tools.types.ts](file://apps/web/src/tools/tools.types.ts)
- [apps/web/src/pages/Home.page.vue](file://apps/web/src/pages/Home.page.vue)
- [apps/web/src/pages/Dashboard.page.vue](file://apps/web/src/pages/Dashboard.page.vue)
- [apps/web/src/pages/404.page.vue](file://apps/web/src/pages/404.page.vue)
- [apps/desktop/src-tauri/tauri.conf.json](file://apps/desktop/src-tauri/tauri.conf.json)
</cite>

## 目录
1. [简介](#简介)
2. [项目结构](#项目结构)
3. [核心组件](#核心组件)
4. [架构总览](#架构总览)
5. [详细组件分析](#详细组件分析)
6. [依赖关系分析](#依赖关系分析)
7. [性能与构建特性](#性能与构建特性)
8. [开发环境搭建指南](#开发环境搭建指南)
9. [样式系统与主题机制](#样式系统与主题机制)
10. [Tauri 桌面集成与导航桥接](#tauri-桌面集成与导航桥接)
11. [扩展实践：添加页面、组件和路由](#扩展实践添加页面组件和路由)
12. [故障排查](#故障排查)
13. [结论](#结论)

## 简介
本仓库的 Web 前端位于 `apps/web`，是一个基于 Vue 3、Vite、TypeScript、Naive UI、UnoCSS、Pinia 和 vue-router 的工具集合应用。它同时作为 Tauri 桌面应用 ToolDock 的前端资源被打包运行。文档面向两类读者：
- 初学者：理解 Vue 3 基础概念、路由、状态管理、组件组织方式。
- 有经验开发者：了解 Vite 插件链、UnoCSS 原子化样式、工具注册表、PWA、国际化、Tauri 集成及自定义能力。

## 项目结构
Web 应用采用“功能目录 + 通用层”的结构：
- `src/pages`：页面级视图，如首页、仪表盘、404。
- `src/components`：跨页面复用的小组件。
- `src/layouts`：布局组件，包括基础布局和工具页布局。
- `src/modules`：业务模块，如命令面板、仪表盘、快速面板、国际化组件、共享逻辑、追踪服务。
- `src/tools`：工具元数据与工具列表注册中心，所有工具通过统一结构导出。
- `src/ui`：可复用的 UI 原子组件，如按钮、卡片、输入框、模态框等。
- `src/plugins`：Vue 插件，如 Naive UI、国际化、Plausible 埋点。
- `src/stores`：Pinia 状态存储，如风格设置、工具收藏与最近访问。
- `src/composable`、`src/utils`：组合式函数与通用工具函数。
- `locales`：多语言文案。
- `public`：静态资源。
- `scripts`：构建脚本与发布辅助脚本。

```mermaid
graph TB
  subgraph "Web 应用 apps/web"
    A["main.ts<br/>应用入口"] --> B["App.vue<br/>根组件"]
    B --> C["router.ts<br/>路由配置"]
    B --> D["plugins/*<br/>插件装配"]
    B --> E["layouts/*<br/>布局系统"]
    B --> F["stores/style.store.ts<br/>全局样式状态"]
    C --> G["pages/*<br/>页面组件"]
    C --> H["tools/*<br/>工具注册与动态路由"]
    H --> I["tools.index.ts<br/>工具分类与清单"]
    H --> J["tools.tools.store.ts<br/>收藏/最近工具状态"]
    K["vite.config.ts<br/>构建与插件"] --> L["unocss.config.ts<br/>原子样式主题"]
    M["package.json<br/>依赖与脚本"] --> K
  end
  N["Tauri 配置 tauri.conf.json"] --> O["前端构建产物 dist"]
```

**图示来源**
- [apps/web/src/main.ts:1-29](file://apps/web/src/main.ts#L1-L29)
- [apps/web/src/App.vue:1-52](file://apps/web/src/App.vue#L1-L52)
- [apps/web/src/router.ts:1-84](file://apps/web/src/router.ts#L1-L84)
- [apps/web/vite.config.ts:1-116](file://apps/web/vite.config.ts#L1-L116)
- [apps/web/unocss.config.ts:1-27](file://apps/web/unocss.config.ts#L1-L27)
- [apps/web/package.json:1-157](file://apps/web/package.json#L1-L157)
- [apps/desktop/src-tauri/tauri.conf.json:1-41](file://apps/desktop/src-tauri/tauri.conf.json#L1-L41)

**章节来源**
- [apps/web/package.json:1-157](file://apps/web/package.json#L1-L157)
- [apps/web/vite.config.ts:1-116](file://apps/web/vite.config.ts#L1-L116)

## 核心组件
- **应用入口**：`main.ts` 创建 Vue 应用实例，装配 Pinia、Head、国际化、路由、Naive UI、Plausible 埋点和 Shadow DOM 插件，并挂载到 `#app`。
- **根组件**：`App.vue` 负责 Naive UI 全局样式与消息通知容器、动态布局选择、语言同步持久化、暗色主题切换。
- **路由**：`router.ts` 定义主页、仪表盘、关于页、工作流页，以及由 `tools` 清单动态生成的工具路由；在开发模式注入演示路由；提供 404 兜底路由；监听路由变化记录最近使用的工具。
- **布局**：`layouts/index.ts` 导出 `base` 和 `toolLayout` 两个布局；`base.layout.vue` 是主侧边栏与顶部工具条布局；`tool.layout.vue` 为工具页提供标题、描述和收藏按钮。
- **插件**：
  - Naive UI：通过 `plugins/naive.plugin.ts` 创建实例并安装。
  - 国际化：`plugins/i18n.plugin.ts` 使用 unplugin-vue-i18n 提供的已编译消息对象。
  - 埋点：`plugins/plausible.plugin.ts` 根据配置启用或禁用统计。
- **状态**：`stores/style.store.ts` 维护暗色模式、屏幕尺寸、菜单折叠状态，并与本地存储同步。
- **工具系统**：`tools/index.ts` 汇总所有工具，按分类导出；`tools.tool.ts` 提供 `defineTool` 辅助；`tools.tools.store.ts` 维护收藏、最近访问、工具类别展示与工具注册表快照。

**章节来源**
- [apps/web/src/main.ts:1-29](file://apps/web/src/main.ts#L1-L29)
- [apps/web/src/App.vue:1-52](file://apps/web/src/App.vue#L1-L52)
- [apps/web/src/router.ts:1-84](file://apps/web/src/router.ts#L1-L84)
- [apps/web/src/layouts/index.ts:1-7](file://apps/web/src/layouts/index.ts#L1-L7)
- [apps/web/src/layouts/base.layout.vue:1-230](file://apps/web/src/layouts/base.layout.vue#L1-L230)
- [apps/web/src/layouts/tool.layout.vue:1-135](file://apps/web/src/layouts/tool.layout.vue#L1-L135)
- [apps/web/src/plugins/naive.plugin.ts:1-3](file://apps/web/src/plugins/naive.plugin.ts#L1-L3)
- [apps/web/src/plugins/i18n.plugin.ts:1-21](file://apps/web/src/plugins/i18n.plugin.ts#L1-L21)
- [apps/web/src/plugins/plausible.plugin.ts:1-38](file://apps/web/src/plugins/plausible.plugin.ts#L1-L38)
- [apps/web/src/stores/style.store.ts:1-21](file://apps/web/src/stores/style.store.ts#L1-L21)
- [apps/web/src/tools/index.ts:1-202](file://apps/web/src/tools/index.ts#L1-L202)
- [apps/web/src/tools/tool.ts:1-13](file://apps/web/src/tools/tool.ts#L1-L13)
- [apps/web/src/tools/tools.store.ts:1-96](file://apps/web/src/tools/tools.store.ts#L1-L96)

## 架构总览
应用初始化与渲染流程如下：

```mermaid
sequenceDiagram
  participant Boot as "启动脚本"
  participant Main as "main.ts"
  participant App as "App.vue"
  participant Router as "router.ts"
  participant Layout as "layouts/*"
  participant Page as "pages/* / tools/*"

  Boot->>Main: "执行入口"
  Main->>Main: "注册 PWA 更新"
  Main->>Main: "创建 Vue 应用"
  Main->>Main: "安装 Pinia、Head、i18n、Router、Naive、Plausible、ShadowDOM"
  Main->>App: "mount('#app')"
  App->>Router: "读取当前路由 meta.layout"
  Router-->>App: "返回布局组件"
  App->>Layout: "渲染布局"
  Layout->>Page: "渲染 RouterView 内容"
```

**图示来源**
- [apps/web/src/main.ts:1-29](file://apps/web/src/main.ts#L1-L29)
- [apps/web/src/App.vue:1-52](file://apps/web/src/App.vue#L1-L52)
- [apps/web/src/router.ts:1-84](file://apps/web/src/router.ts#L1-L84)
- [apps/web/src/layouts/index.ts:1-7](file://apps/web/src/layouts/index.ts#L1-L7)

## 详细组件分析

### 应用初始化与插件装配
`main.ts` 的职责非常清晰：
- 引入并立即调用 `registerSW()` 启用 PWA 自动更新。
- 创建 Vue 应用实例。
- 依次安装 Pinia、@vueuse/head、国际化、路由、Naive UI、Plausible 埋点、Shadow DOM。
- 挂载到 DOM。

这使后续组件可以直接使用 `$t`、`router`、`store`、Naive UI 组件和 Head API。

**章节来源**
- [apps/web/src/main.ts:1-29](file://apps/web/src/main.ts#L1-L29)

### 根组件与主题绑定
`App.vue` 完成以下职责：
- 根据当前路由的 `meta.layout` 动态选择布局。
- 根据 `style.store` 中的 `isDarkTheme` 选择 Naive UI 主题与覆盖项。
- 将国际化语言与本地存储同步。
- 包裹 Naive UI 的全局样式、消息和通知容器。

```mermaid
flowchart TD
  Start["App.vue 初始化"] --> ReadRoute["读取当前路由 meta.layout"]
  ReadRoute --> ChooseLayout{"是否指定 layout？"}
  ChooseLayout -->|否| UseBase["使用 base 布局"]
  ChooseLayout -->|是| UseMeta["使用 meta.layout"]
  UseBase --> RenderProviders["渲染 Naive 主题提供者"]
  UseMeta --> RenderProviders
  RenderProviders --> ThemeCheck{"是否暗色主题？"}
  ThemeCheck -->|是| DarkOverrides["加载暗色覆盖项"]
  ThemeCheck -->|否| LightOverrides["加载浅色覆盖项"]
  DarkOverrides --> RenderView["渲染 RouterView"]
  LightOverrides --> RenderView
```

**图示来源**
- [apps/web/src/App.vue:1-52](file://apps/web/src/App.vue#L1-L52)
- [apps/web/src/stores/style.store.ts:1-21](file://apps/web/src/stores/style.store.ts#L1-L21)
- [apps/web/src/themes.ts:1-54](file://apps/web/src/themes.ts#L1-L54)

**章节来源**
- [apps/web/src/App.vue:1-52](file://apps/web/src/App.vue#L1-L52)
- [apps/web/src/stores/style.store.ts:1-21](file://apps/web/src/stores/style.store.ts#L1-L21)
- [apps/web/src/themes.ts:1-54](file://apps/web/src/themes.ts#L1-L54)

### 路由系统与工具动态注册
`router.ts` 的核心逻辑：
- 使用 `createWebHistory` 并以 `config.app.baseUrl` 作为基础路径。
- 内置路由：首页 `/`、仪表盘 `/dashboard`、关于 `/about`、工作流 `/workflows`。
- 将 `tools` 清单转换为路由数组，并为每个工具设置 `meta.isTool` 和 `meta.layout`。
- 支持工具的 `redirectFrom` 重定向别名。
- 开发模式下注入演示路由。
- 末尾兜底 `/:pathMatch(.*)*` 指向 404 页面。
- `afterEach` 钩子中异步加载 `tools.store` 并记录最近工具路径。
- 暴露 `window.__TOOLDOCK_ROUTER__` 并监听 `tooldock:navigate` 事件，实现与桌面端的导航桥接。

```mermaid
flowchart TD
  Build["构建路由表"] --> StaticRoutes["静态路由：首页/仪表盘/关于/工作流"]
  Build --> ToolsRoutes["从 tools 清单生成工具路由"]
  Build --> RedirectRoutes["从 redirectFrom 生成重定向路由"]
  Build --> DemoRoutes["开发模式下注入演示路由"]
  Build --> NotFound["兜底 404 路由"]
  ToolsRoutes --> RouterInit["createRouter 初始化"]
  RedirectRoutes --> RouterInit
  DemoRoutes --> RouterInit
  NotFound --> RouterInit
  RouterInit --> AfterEach["afterEach 记录最近工具"]
  RouterInit --> DesktopBridge["暴露 __TOOLDOCK_ROUTER__ 并监听 tooldock:navigate"]
```

**图示来源**
- [apps/web/src/router.ts:1-84](file://apps/web/src/router.ts#L1-L84)
- [apps/web/src/tools/index.ts:1-202](file://apps/web/src/tools/index.ts#L1-L202)
- [apps/web/src/config.ts:1-75](file://apps/web/src/config.ts#L1-L75)

**章节来源**
- [apps/web/src/router.ts:1-84](file://apps/web/src/router.ts#L1-L84)
- [apps/web/src/tools/index.ts:1-202](file://apps/web/src/tools/index.ts#L1-L202)
- [apps/web/src/config.ts:1-75](file://apps/web/src/config.ts#L1-L75)

### 布局系统
布局系统分为两层：
- `layouts/index.ts` 集中导出布局映射。
- `base.layout.vue` 包含侧边栏、品牌区、工具分类菜单、顶部快捷按钮、语言切换、支持链接和版本信息。
- `tool.layout.vue` 继承基础布局，为工具页增加标题、描述和收藏按钮，并通过 `useHead` 设置页面标题和元信息。

```mermaid
classDiagram
  class BaseLayout {
    "+侧边栏"
    "+工具分类菜单"
    "+顶部操作按钮"
    "+语言与主题控制"
    "+版本与外部链接"
  }
  class ToolLayout {
    "+工具标题"
    "+工具描述"
    "+收藏按钮"
    "+SEO 标题与元信息"
  }
  BaseLayout <|-- ToolLayout : "继承并使用 slot"
```

**图示来源**
- [apps/web/src/layouts/base.layout.vue:1-230](file://apps/web/src/layouts/base.layout.vue#L1-L230)
- [apps/web/src/layouts/tool.layout.vue:1-135](file://apps/web/src/layouts/tool.layout.vue#L1-L135)

**章节来源**
- [apps/web/src/layouts/index.ts:1-7](file://apps/web/src/layouts/index.ts#L1-L7)
- [apps/web/src/layouts/base.layout.vue:1-230](file://apps/web/src/layouts/base.layout.vue#L1-L230)
- [apps/web/src/layouts/tool.layout.vue:1-135](file://apps/web/src/layouts/tool.layout.vue#L1-L135)

### 工具注册与状态
工具系统是项目的核心扩展点：
- `tools/types.ts` 定义 `Tool`、`ToolCategory`、`ToolWithCategory`。
- `tools/tool.ts` 提供 `defineTool`，根据创建时间判断是否为“新工具”。
- `tools/index.ts` 导入所有工具，并按分类组织成 `toolsByCategory`，最终导出扁平 `tools` 列表。
- `tools.store.ts` 计算工具的多语言名称、分类、收藏列表、最近访问、新工具列表，并提供收藏与最近访问操作方法。
- 路由层将 `tools` 转为路由，并在每次访问后记录最近路径。

```mermaid
flowchart TD
  DefineTool["defineTool(tool)"] --> MarkNew["标记 isNew"]
  MarkNew --> ExportTool["导出工具元数据"]
  ExportTool --> IndexTools["tools/index.ts 汇总分类"]
  IndexTools --> RouterUse["router.ts 生成动态路由"]
  IndexTools --> StoreUse["tools.store.ts 计算分类/收藏/最近"]
  StoreUse --> HomeDisplay["Home.page.vue 展示最近/收藏/全部"]
  RouterUse --> ToolLayout["tool.layout.vue 渲染工具页"]
```

**图示来源**
- [apps/web/src/tools/tool.ts:1-13](file://apps/web/src/tools/tool.ts#L1-L13)
- [apps/web/src/tools/index.ts:1-202](file://apps/web/src/tools/index.ts#L1-L202)
- [apps/web/src/tools/tools.types.ts:1-20](file://apps/web/src/tools/tools.types.ts#L1-L20)
- [apps/web/src/tools/tools.store.ts:1-96](file://apps/web/src/tools/tools.store.ts#L1-L96)
- [apps/web/src/router.ts:1-84](file://apps/web/src/router.ts#L1-L84)
- [apps/web/src/pages/Home.page.vue:1-141](file://apps/web/src/pages/Home.page.vue#L1-L141)
- [apps/web/src/layouts/tool.layout.vue:1-135](file://apps/web/src/layouts/tool.layout.vue#L1-L135)

**章节来源**
- [apps/web/src/tools/tools.types.ts:1-20](file://apps/web/src/tools/tools.types.ts#L1-L20)
- [apps/web/src/tools/tool.ts:1-13](file://apps/web/src/tools/tool.ts#L1-L13)
- [apps/web/src/tools/index.ts:1-202](file://apps/web/src/tools/index.ts#L1-L202)
- [apps/web/src/tools/tools.store.ts:1-96](file://apps/web/src/tools/tools.store.ts#L1-L96)

### 页面组件
- **首页**：展示最近工具、收藏工具（支持拖拽排序）、新工具和全部工具，并显示可选横幅。
- **仪表盘**：提供快捷方式管理、编辑、删除、拖拽排序，支持内部路由跳转或外部链接打开，并保存本地状态。
- **404 页面**：提供返回首页按钮和国际化提示。

```mermaid
graph LR
  Home["Home.page.vue"] --> Recent["最近工具"]
  Home --> Favorites["收藏工具"]
  Home --> NewTools["新工具"]
  Home --> AllTools["全部工具"]
  Dashboard["Dashboard.page.vue"] --> Shortcuts["快捷方式 CRUD"]
  Dashboard --> InternalRoute["内部路由跳转"]
  Dashboard --> ExternalLink["外部链接打开"]
  NotFound["404.page.vue"] --> BackHome["返回首页"]
```

**图示来源**
- [apps/web/src/pages/Home.page.vue:1-141](file://apps/web/src/pages/Home.page.vue#L1-L141)
- [apps/web/src/pages/Dashboard.page.vue:1-720](file://apps/web/src/pages/Dashboard.page.vue#L1-L720)
- [apps/web/src/pages/404.page.vue:1-27](file://apps/web/src/pages/404.page.vue#L1-L27)

**章节来源**
- [apps/web/src/pages/Home.page.vue:1-141](file://apps/web/src/pages/Home.page.vue#L1-L141)
- [apps/web/src/pages/Dashboard.page.vue:1-720](file://apps/web/src/pages/Dashboard.page.vue#L1-L720)
- [apps/web/src/pages/404.page.vue:1-27](file://apps/web/src/pages/404.page.vue#L1-L27)

## 依赖关系分析
关键依赖与职责：
- **Vue 3**：组件框架与组合式 API。
- **Vue Router 4**：声明式路由、动态路由、路由守卫。
- **Pinia**：轻量级状态管理。
- **Naive UI**：UI 组件库与主题覆盖。
- **Unplugin Auto Import**：自动导入常用 API。
- **unplugin-vue-components**：自动注册组件，包括 Naive UI 和图标。
- **UnoCSS**：原子化 CSS 与主题变量。
- **vue-i18n + @intlify/unplugin-vue-i18n**：运行时仅编译的国际化。
- **vite-plugin-pwa**：PWA 与离线缓存。
- **@vueuse/core**：响应式浏览器 API 与工具函数。
- **plausible-tracker**：可选埋点。
- **monaco-editor、markdown-it、highlight.js、yaml、json5**：工具相关依赖。

```mermaid
graph TB
  Vue["Vue 3"] --> Router["Vue Router"]
  Vue --> Pinia["Pinia"]
  Vue --> I18n["vue-i18n"]
  Vue --> Naive["Naive UI"]
  Vue --> Uno["UnoCSS"]
  Vite["Vite"] --> PWA["vite-plugin-pwa"]
  Vite --> AutoImport["unplugin-auto-import"]
  Vite --> Components["unplugin-vue-components"]
  Vite --> Icons["unplugin-icons"]
  Vite --> Markdown["vite-plugin-vue-markdown"]
```

**图示来源**
- [apps/web/package.json:1-157](file://apps/web/package.json#L1-L157)
- [apps/web/vite.config.ts:1-116](file://apps/web/vite.config.ts#L1-L116)

**章节来源**
- [apps/web/package.json:1-157](file://apps/web/package.json#L1-L157)
- [apps/web/vite.config.ts:1-116](file://apps/web/vite.config.ts#L1-L116)

## 性能与构建特性
- **目标平台**：构建目标为 `esnext`，适合现代浏览器。
- **类型检查**：`build` 脚本先执行 `vue-tsc --noEmit`，再进行 Vite 构建。
- **空间限制**：构建时设置 Node 内存上限，避免大型工具集导致构建失败。
- **PWA**：使用 Workbox 生成 Service Worker，启用自动更新策略，并配置 Manifest。
- **代码分割**：路由使用动态导入，工具组件也按需懒加载。
- **组件自动注册**：减少手动 import，提升开发效率。
- **国际化 JIT**：运行时仅编译，减少包体体积。
- **TS 配置**：启用 ES2022 模块解析，路径别名 `@/*`，并包含 Naive UI、i18n 和图标类型。

**章节来源**
- [apps/web/package.json:1-157](file://apps/web/package.json#L1-L157)
- [apps/web/vite.config.ts:1-116](file://apps/web/vite.config.ts#L1-L116)
- [apps/web/tsconfig.app.json:1-20](file://apps/web/tsconfig.app.json#L1-L20)

## 开发环境搭建指南
推荐步骤：
1. 安装 pnpm：确保使用 `pnpm@9.11.0`。
2. 安装依赖：在项目根目录或 `apps/web` 下执行依赖安装。
3. 启动 Web 开发服务器：使用 `pnpm dev`，默认端口为 5173。
4. 预览构建产物：使用 `pnpm preview`，默认端口 5050。
5. 运行单元测试：使用 `pnpm test` 或 `pnpm test:unit`。
6. 运行端到端测试：使用 `pnpm test:e2e`，开发模式可通过 `BASE_URL=http://localhost:5173 NO_WEB_SERVER=true pnpm test:e2e:dev`。
7. 类型检查：使用 `pnpm typecheck`。
8. 代码规范：使用 `pnpm lint`。
9. 生成工具模板：使用 `pnpm script:create:tool`。
10. 生成 UI 组件模板：使用 `pnpm script:create:ui`。

注意事项：
- 环境变量通过 `figue` 加载，例如 `PACKAGE_VERSION`、`VITE_VERCEL_ENV`、`BASE_URL`、`VITE_TRACKER_ENABLED`、`VITE_PLAUSIBLE_DOMAIN`、`VITE_PLAUSIBLE_API_HOST`、`VITE_SHOW_BANNER`、`VITE_SHOW_SPONSOR_BANNER`。
- 构建时会将 `import.meta.env.PACKAGE_VERSION` 替换为实际版本号。
- 开发模式下会注入演示路由 `/c-lib`。

**章节来源**
- [apps/web/package.json:1-157](file://apps/web/package.json#L1-L157)
- [apps/web/src/config.ts:1-75](file://apps/web/src/config.ts#L1-L75)
- [apps/web/vite.config.ts:1-116](file://apps/web/vite.config.ts#L1-L116)

## 样式系统与主题机制
样式系统由三层组成：
1. **UnoCSS 原子化样式**：通过 `unocss.config.ts` 启用预设、变体分组、直接指令、滚动条预设，并定义主色、快捷类名。
2. **Naive UI 主题覆盖**：通过 `themes.ts` 定义浅色和暗色主题覆盖项，包括菜单高度、布局颜色、卡片颜色、表格颜色等。
3. **应用主题切换**：`App.vue` 根据 `style.store` 选择主题，并将语言同步到本地存储。

```mermaid
flowchart TD
  UnoConfig["unocss.config.ts<br/>主色/快捷类/滚动条"] --> Styles["组件中使用原子类"]
  NaiveThemes["themes.ts<br/>浅色/暗色覆盖"] --> AppVue["App.vue<br/>选择主题"]
  StyleStore["style.store.ts<br/>暗色/屏幕尺寸/菜单状态"] --> AppVue
  AppVue --> Providers["Naive 主题提供者"]
  Providers --> GlobalStyle["NGlobalStyle"]
```

**图示来源**
- [apps/web/unocss.config.ts:1-27](file://apps/web/unocss.config.ts#L1-L27)
- [apps/web/src/themes.ts:1-54](file://apps/web/src/themes.ts#L1-L54)
- [apps/web/src/App.vue:1-52](file://apps/web/src/App.vue#L1-L52)
- [apps/web/src/stores/style.store.ts:1-21](file://apps/web/src/stores/style.store.ts#L1-L21)

**章节来源**
- [apps/web/unocss.config.ts:1-27](file://apps/web/unocss.config.ts#L1-L27)
- [apps/web/src/themes.ts:1-54](file://apps/web/src/themes.ts#L1-L54)
- [apps/web/src/App.vue:1-52](file://apps/web/src/App.vue#L1-L52)
- [apps/web/src/stores/style.store.ts:1-21](file://apps/web/src/stores/style.store.ts#L1-L21)

## Tauri 桌面集成与导航桥接
Tauri 配置说明：
- 产品名称：ToolDock。
- 标识符：com.bingooyong.tooldock。
- 开发命令：`beforeDevCommand` 启动 Vite 并固定端口 5174。
- 开发地址：`devUrl` 指向 `http://localhost:5174`。
- 构建命令：`beforeBuildCommand` 执行 Vite 构建。
- 前端输出目录：`frontendDist` 指向 `../../web/dist`。
- 安全策略：允许内联样式、eval 脚本，并允许连接 IPC。

导航桥接机制：
- 当运行在浏览器环境中，`router.ts` 将路由实例挂载到 `window.__TOOLDOCK_ROUTER__`。
- 监听自定义事件 `tooldock:navigate`，从事件详情中提取 `path` 并调用 `router.push`。
- 这使得 Tauri 后端可以通过窗口事件驱动前端导航。

```mermaid
sequenceDiagram
  participant Tauri as "Tauri 桌面进程"
  participant Window as "浏览器窗口"
  participant Router as "router.ts"
  participant App as "Vue 应用"

  Tauri->>Window: "触发 'tooldock:navigate' 事件"
  Window->>Router: "监听器接收事件"
  Router->>Router: "读取 event.detail.path"
  Router->>App: "router.push(path)"
  App-->>Tauri: "页面跳转到目标路由"
```

**图示来源**
- [apps/web/src/router.ts:1-84](file://apps/web/src/router.ts#L1-L84)
- [apps/desktop/src-tauri/tauri.conf.json:1-41](file://apps/desktop/src-tauri/tauri.conf.json#L1-L41)

**章节来源**
- [apps/web/src/router.ts:1-84](file://apps/web/src/router.ts#L1-L84)
- [apps/desktop/src-tauri/tauri.conf.json:1-41](file://apps/desktop/src-tauri/tauri.conf.json#L1-L41)

## 扩展实践：添加页面、组件和路由

### 添加新页面
适用于独立页面，不需要工具元数据：
1. 在 `src/pages` 新增 `.page.vue` 文件。
2. 在 `router.ts` 中添加静态路由，使用懒加载导入该页面。
3. 如需 SEO，可在页面中使用 `useHead` 设置标题与元信息。
4. 如需布局，可在路由 meta 中指定布局，或在页面外层包裹布局组件。

参考路径：
- [apps/web/src/pages/Home.page.vue:1-141](file://apps/web/src/pages/Home.page.vue#L1-L141)
- [apps/web/src/pages/Dashboard.page.vue:1-720](file://apps/web/src/pages/Dashboard.page.vue#L1-L720)
- [apps/web/src/router.ts:1-84](file://apps/web/src/router.ts#L1-L84)

### 添加新工具
适用于需要出现在工具清单、分类、收藏夹、最近访问和动态路由中的功能：
1. 在 `src/tools/<tool-name>` 目录下创建工具模块。
2. 导出一个符合 `Tool` 类型的常量，包含名称、路径、描述、关键词、组件懒加载函数、图标组件，可选重定向别名和新工具标记。
3. 在 `tools/index.ts` 中导入该工具，并将其加入对应分类。
4. 路由层会自动将该工具生成路由。
5. 如果需要工具详情页标题和描述，可在 `tool.layout.vue` 中通过路由 meta 获取。

参考路径：
- [apps/web/src/tools/tools.types.ts:1-20](file://apps/web/src/tools/tools.types.ts#L1-L20)
- [apps/web/src/tools/tool.ts:1-13](file://apps/web/src/tools/tool.ts#L1-L13)
- [apps/web/src/tools/index.ts:1-202](file://apps/web/src/tools/index.ts#L1-L202)
- [apps/web/src/router.ts:1-84](file://apps/web/src/router.ts#L1-L84)
- [apps/web/src/layouts/tool.layout.vue:1-135](file://apps/web/src/layouts/tool.layout.vue#L1-L135)

### 添加可复用组件
适用于跨页面复用的小组件：
1. 在 `src/components` 或 `src/ui/<component-name>` 下创建组件。
2. 如果希望组件自动注册，可直接在模板中使用标签名，无需手动 import。
3. 如果使用图标，可通过 `unplugin-icons` 的解析器自动生成 `<icon-*>` 组件。
4. 样式优先使用 UnoCSS 原子类，复杂样式可使用 Less 或 Scoped CSS。

参考路径：
- [apps/web/vite.config.ts:1-116](file://apps/web/vite.config.ts#L1-L116)
- [apps/web/unocss.config.ts:1-27](file://apps/web/unocss.config.ts#L1-L27)

### 添加新路由
有两种方式：
- 静态路由：在 `router.ts` 中添加固定路径和组件。
- 动态路由：通过工具清单自动生成，适合工具型页面。

参考路径：
- [apps/web/src/router.ts:1-84](file://apps/web/src/router.ts#L1-L84)
- [apps/web/src/tools/index.ts:1-202](file://apps/web/src/tools/index.ts#L1-L202)

### 使用状态管理
- 在组件中通过 `useXxxStore()` 获取 Pinia store。
- 对于全局样式相关状态，使用 `useStyleStore`。
- 对于工具相关状态，使用 `useToolStore`。
- 状态变更会触发响应式更新。

参考路径：
- [apps/web/src/stores/style.store.ts:1-21](file://apps/web/src/stores/style.store.ts#L1-L21)
- [apps/web/src/tools/tools.store.ts:1-96](file://apps/web/src/tools/tools.store.ts#L1-L96)

### 使用国际化
- 在组件中使用 `$t('key')` 或组合式 `useI18n().t('key')`。
- 文案位于 `locales` 目录，由 unplugin-vue-i18n 编译为运行时消息。
- 语言默认英文，可通过 `App.vue` 与本地存储同步。

参考路径：
- [apps/web/src/plugins/i18n.plugin.ts:1-21](file://apps/web/src/plugins/i18n.plugin.ts#L1-L21)
- [apps/web/src/App.vue:1-52](file://apps/web/src/App.vue#L1-L52)

### 使用 Naive UI
- 通过插件安装的 Naive UI 可直接使用组件。
- 通过 `unplugin-vue-components` 的 Naive UI 解析器，许多组件可自动注册。
- 主题覆盖在 `themes.ts` 中定义。

参考路径：
- [apps/web/src/plugins/naive.plugin.ts:1-3](file://apps/web/src/plugins/naive.plugin.ts#L1-L3)
- [apps/web/src/themes.ts:1-54](file://apps/web/src/themes.ts#L1-L54)
- [apps/web/vite.config.ts:1-116](file://apps/web/vite.config.ts#L1-L116)

## 故障排查
常见问题与建议：
- **构建内存不足**：确认 `build` 脚本中设置了 Node 最大堆内存；若仍失败，可进一步增大 `NODE_OPTIONS`。
- **PWA 不生效**：检查 `vite-plugin-pwa` 配置和 Manifest 路径；确保部署环境支持 Service Worker。
- **国际化文案缺失**：确认 `locales` 中存在对应 key；必要时检查 `i18n.plugin.ts` 的消息加载路径。
- **组件未自动注册**：确认组件位于 `src/` 下且文件名符合约定；检查 `unplugin-vue-components` 配置。
- **UnoCSS 样式无效**：确认 `virtual:uno.css` 已在 `main.ts` 中导入；检查 `unocss.config.ts` 的预设和快捷类。
- **Tauri 无法导航**：确认浏览器控制台存在 `tooldock:navigate` 事件；检查 `router.ts` 中的事件监听器。
- **路由基础路径错误**：检查 `config.app.baseUrl` 和 `vite.config.ts` 的 `base`；部署到子路径时需保持一致。

**章节来源**
- [apps/web/package.json:1-157](file://apps/web/package.json#L1-L157)
- [apps/web/vite.config.ts:1-116](file://apps/web/vite.config.ts#L1-L116)
- [apps/web/src/plugins/i18n.plugin.ts:1-21](file://apps/web/src/plugins/i18n.plugin.ts#L1-L21)
- [apps/web/src/main.ts:1-29](file://apps/web/src/main.ts#L1-L29)
- [apps/web/unocss.config.ts:1-27](file://apps/web/unocss.config.ts#L1-L27)
- [apps/web/src/router.ts:1-84](file://apps/web/src/router.ts#L1-L84)
- [apps/web/src/config.ts:1-75](file://apps/web/src/config.ts#L1-L75)

## 结论
oh-my-tools 的 Web 前端是一个结构清晰、扩展性强的工具集合应用。它以 Vue 3 为核心，通过 Vite 插件链实现现代化构建体验；通过工具注册表和动态路由实现低耦合扩展；通过 UnoCSS 和 Naive UI 实现一致的视觉体系；通过 Pinia 和 vue-i18n 提供可靠的状态管理和国际化；通过 Tauri 集成实现桌面端导航桥接。对于初学者，建议从页面和布局入手；对于有经验的开发者，建议从工具注册、主题覆盖、构建优化和 Tauri 集成方向进行深度定制。