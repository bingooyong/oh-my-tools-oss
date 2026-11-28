# UI 组件与布局

<cite>
**本文引用的文件**   
- [main.ts](file://apps/web/src/main.ts)
- [App.vue](file://apps/web/src/App.vue)
- [index.ts](file://apps/web/src/layouts/index.ts)
- [base.layout.vue](file://apps/web/src/layouts/base.layout.vue)
- [tool.layout.vue](file://apps/web/src/layouts/tool.layout.vue)
- [MenuLayout.vue](file://apps/web/src/components/MenuLayout.vue)
- [CollapsibleToolMenu.vue](file://apps/web/src/components/CollapsibleToolMenu.vue)
- [NavbarButtons.vue](file://apps/web/src/components/NavbarButtons.vue)
- [MenuIconItem.vue](file://apps/web/src/components/MenuIconItem.vue)
- [ColoredCard.vue](file://apps/web/src/components/ColoredCard.vue)
- [FavoriteButton.vue](file://apps/web/src/components/FavoriteButton.vue)
- [InputCopyable.vue](file://apps/web/src/components/InputCopyable.vue)
- [copy.ts](file://apps/web/src/composable/copy.ts)
- [queryParams.ts](file://apps/web/src/composable/queryParams.ts)
- [style.store.ts](file://apps/web/src/stores/style.store.ts)
- [themes.ts](file://apps/web/src/themes.ts)
- [config.ts](file://apps/web/src/config.ts)
- [router.ts](file://apps/web/src/router.ts)
- [naive.plugin.ts](file://apps/web/src/plugins/naive.plugin.ts)
- [i18n.plugin.ts](file://apps/web/src/plugins/i18n.plugin.ts)
- [c-button.vue](file://apps/web/src/ui/c-button/c-button.vue)
- [c-card.vue](file://apps/web/src/ui/c-card/c-card.vue)
- [c-input-text.vue](file://apps/web/src/ui/c-input-text/c-input-text.vue)
- [tools.store.ts](file://apps/web/src/tools/tools.store.ts)
- [tools.types.ts](file://apps/web/src/tools/tools.types.ts)
- [tool.ts](file://apps/web/src/tools/tool.ts)
- [index.ts](file://apps/web/src/tools/index.ts)
</cite>

## 目录

1. [引言](#引言)
2. [项目结构](#项目结构)
3. [核心组件](#核心组件)
4. [架构总览](#架构总览)
5. [详细组件分析](#详细组件分析)
6. [依赖关系分析](#依赖关系分析)
7. [性能考量](#性能考量)
8. [故障排查指南](#故障排查指南)
9. [结论](#结论)
10. [附录：接口规范、测试策略与无障碍建议](#附录接口规范测试策略与无障碍建议)

## 引言

本文面向 oh-my-tools 的 Web 前端，聚焦其 UI 组件与布局系统的设计文档。该应用基于 Vue 3、TypeScript、Vite、Naive UI、UnoCSS、Pinia、VueUse、vue-i18n 和 vue-router 构建，采用组合式 API 组织逻辑，通过 Pinia 管理全局样式状态，通过路由元信息驱动页面级布局切换，并通过主题覆盖机制实现亮色与暗色主题。

设计目标包括：

- 统一解释 Vue 组件架构、组件复用模式与组合式 API 使用方式。
- 说明布局系统的选择策略、响应式适配方案和主题切换机制。
- 定义组件接口规范、事件通信与跨组件状态共享模式。
- 梳理样式系统、CSS 变量、Naive UI 主题覆盖和本地 UI 组件主题方案。
- 给出组件开发规范、测试策略、性能优化技巧。
- 补充无障碍访问、键盘导航与屏幕阅读器支持建议。

## 项目结构

Web 应用的 UI 相关代码主要位于 `apps/web/src` 下，整体可划分为以下层次：

| 层次 | 目录或文件 | 职责 |
|---|---|---|
| 应用入口 | `main.ts` | 创建 Vue 应用、注册 Pinia、Head、国际化、路由、Naive UI、Plausible 统计与 Shadow DOM 插件。 |
| 根组件 | `App.vue` | 挂载 Naive UI 全局样式、消息与通知、根据路由元信息选择布局、注入主题与语言设置。 |
| 布局层 | `layouts/` | 提供基础布局与工具页面布局，负责页面标题、描述、关键词、收藏按钮和工具内容容器。 |
| 通用组件 | `components/` | 业务级通用组件，如菜单布局、折叠工具菜单、导航按钮、收藏按钮、复制输入框等。 |
| 基础 UI 组件 | `ui/` | 自研原子组件，如按钮、卡片、文本输入，封装主题、尺寸、变体和交互细节。 |
| 工具注册 | `tools/` | 工具类型、工具清单、工具分类、工具存储、工具最近打开记录与工具注册表。 |
| 组合式函数 | `composable/` | 剪贴板、查询参数、校验、下载等可复用逻辑。 |
| 全局状态 | `stores/` | 样式状态，包含暗色主题、小屏判断、菜单折叠状态。 |
| 主题配置 | `themes.ts` | Naive UI 亮色与暗色主题覆盖。 |
| 配置中心 | `config.ts` | 通过 `figue` 管理环境变量、运行环境和可选功能开关。 |
| 路由 | `router.ts` | 动态生成工具路由、注入默认布局、处理重定向和外部导航桥接。 |
| 插件 | `plugins/` | Naive UI、国际化、埋点等应用级插件。 |

```mermaid
graph TB
    Main["应用入口<br/>main.ts"] --> App["根组件<br/>App.vue"]
    App --> Router["路由<br/>router.ts"]
    App --> Layouts["布局注册<br/>layouts/index.ts"]
    Layouts --> BaseLayout["基础布局<br/>base.layout.vue"]
    Layouts --> ToolLayout["工具布局<br/>tool.layout.vue"]
    BaseLayout --> MenuLayout["菜单布局组件<br/>MenuLayout.vue"]
    BaseLayout --> CollapsibleToolMenu["折叠工具菜单<br/>CollapsibleToolMenu.vue"]
    BaseLayout --> NavbarButtons["导航按钮组<br/>NavbarButtons.vue"]
    ToolLayout --> FavoriteButton["收藏按钮<br/>FavoriteButton.vue"]
    App --> StyleStore["样式状态<br/>stores/style.store.ts"]
    App --> Themes["主题覆盖<br/>themes.ts"]
    App --> I18n["国际化插件<br/>plugins/i18n.plugin.ts"]
    Router --> ToolsIndex["工具清单<br/>tools/index.ts"]
    ToolsIndex --> ToolsStore["工具状态<br/>tools/tools.store.ts"]
```

**图表来源**
- [main.ts:1-29](file://apps/web/src/main.ts#L1-L29)
- [App.vue:1-52](file://apps/web/src/App.vue#L1-L52)
- [index.ts](file://apps/web/src/layouts/index.ts#L1-L7)
- [base.layout.vue](file://apps/web/src/layouts/base.layout.vue#L1-L200)
- [tool.layout.vue:1-135](file://apps/web/src/layouts/tool.layout.vue#L1-L135)
- [MenuLayout.vue:1-51](file://apps/web/src/components/MenuLayout.vue#L1-L51)
- [CollapsibleToolMenu.vue:1-114](file://apps/web/src/components/CollapsibleToolMenu.vue#L1-L114)
- [NavbarButtons.vue:1-55](file://apps/web/src/components/NavbarButtons.vue#L1-L55)
- [FavoriteButton.vue:1-38](file://apps/web/src/components/FavoriteButton.vue#L1-L38)
- [style.store.ts:1-21](file://apps/web/src/stores/style.store.ts#L1-L21)
- [themes.ts:1-54](file://apps/web/src/themes.ts#L1-L54)
- [i18n.plugin.ts:1-21](file://apps/web/src/plugins/i18n.plugin.ts#L1-L21)
- [router.ts:1-84](file://apps/web/src/router.ts#L1-L84)
- [index.ts](file://apps/web/src/tools/index.ts#L1-L202)
- [tools.store.ts:1-96](file://apps/web/src/tools/tools.store.ts#L1-L96)

**章节来源**
- [main.ts:1-29](file://apps/web/src/main.ts#L1-L29)
- [App.vue:1-52](file://apps/web/src/App.vue#L1-L52)
- [index.ts](file://apps/web/src/layouts/index.ts#L1-L7)
- [router.ts:1-84](file://apps/web/src/router.ts#L1-L84)
- [config.ts:1-75](file://apps/web/src/config.ts#L1-L75)

## 核心组件

### 应用初始化与根组件

`main.ts` 是应用启动入口，负责创建 Vue 应用实例，并依次安装：

- Pinia 状态管理。
- `@vueuse/head` 提供的文档头管理。
- PWA 服务注册。
- Vue 国际化插件。
- Vue Router。
- Naive UI。
- Plausible 埋点插件。
- Shadow DOM 插件。

`App.vue` 负责：

- 根据当前路由元信息选择布局。
- 从 `style.store.ts` 读取是否处于暗色主题。
- 根据主题选择 Naive UI 的主题对象和主题覆盖。
- 同步国际化语言到本地存储。
- 挂载全局样式、消息提示和通知。

这种设计把“应用基础设施”和“页面布局选择”解耦：应用启动时不关心具体页面，只关心如何渲染一个受主题、语言和布局包裹的根视图。

**章节来源**
- [main.ts:1-29](file://apps/web/src/main.ts#L1-L29)
- [App.vue:1-52](file://apps/web/src/App.vue#L1-L52)
- [style.store.ts:1-21](file://apps/web/src/stores/style.store.ts#L1-L21)
- [themes.ts:1-54](file://apps/web/src/themes.ts#L1-L54)
- [i18n.plugin.ts:1-21](file://apps/web/src/plugins/i18n.plugin.ts#L1-L21)

### 布局系统

布局系统由 `layouts/index.ts` 集中注册，目前提供：

| 布局键 | 对应组件 | 用途 |
|---|---|---|
| `base` | `base.layout.vue` | 首页、仪表盘、工作流等通用页面的侧边栏、顶部操作区和主内容区。 |
| `toolLayout` | `tool.layout.vue` | 工具详情页的标题、描述、收藏按钮和内容区域。 |

路由层将每个工具的元信息注入到路由中，其中 `layout` 字段指向 `layouts.toolLayout`。因此，工具类页面会自动获得工具专属布局；其他页面则使用默认基础布局。

```mermaid
flowchart TD
    Route["路由匹配"] --> Meta{"是否工具路由"}
    Meta -->|是| ToolLayout["工具布局<br/>tool.layout.vue"]
    Meta -->|否| BaseLayout["基础布局<br/>base.layout.vue"]
    ToolLayout --> Content["工具页面内容"]
    BaseLayout --> PageContent["普通页面内容"]
```

**图表来源**
- [router.ts:1-84](file://apps/web/src/router.ts#L1-L84)
- [index.ts](file://apps/web/src/layouts/index.ts#L1-L7)
- [tool.layout.vue:1-135](file://apps/web/src/layouts/tool.layout.vue#L1-L135)
- [base.layout.vue](file://apps/web/src/layouts/base.layout.vue#L1-L200)

**章节来源**
- [index.ts](file://apps/web/src/layouts/index.ts#L1-L7)
- [router.ts:1-84](file://apps/web/src/router.ts#L1-L84)
- [tool.layout.vue:1-135](file://apps/web/src/layouts/tool.layout.vue#L1-L135)
- [base.layout.vue](file://apps/web/src/layouts/base.layout.vue#L1-L200)

### 响应式布局与菜单

`MenuLayout.vue` 使用 Naive UI 的布局组件，实现左侧固定宽度侧边栏与右侧内容区。关键行为包括：

- 在窄屏时侧边栏位置变为绝对定位，避免破坏内容流。
- 通过遮罩层点击关闭移动端展开的侧边栏。
- 通过 `style.store.ts` 的 `isSmallScreen` 和 `isMenuCollapsed` 控制折叠状态。
- 小屏时自动折叠菜单，并在屏幕尺寸变化时同步。

`CollapsibleToolMenu.vue` 负责按分类展示工具菜单：

- 使用 `useStorage` 持久化每个分类的折叠状态。
- 将工具名称、图标和路径转换为 Naive UI 菜单选项。
- 高亮当前路由对应的工具项。
- 为“新工具”显示徽章。

`NavbarButtons.vue` 提供 GitHub、X、关于页、明暗主题切换按钮，所有文案通过国际化获取，所有可点击元素均提供 `aria-label`。

```mermaid
sequenceDiagram
    participant User as "用户"
    participant Menu as "菜单布局组件"
    participant Store as "样式状态"
    participant MenuItems as "折叠工具菜单"

    User->>Menu: 点击侧边栏收起触发器
    Menu->>Store: 更新 isMenuCollapsed
    Store-->>Menu: 响应式更新菜单折叠状态
    Menu->>MenuItems: 传递 toolsByCategory
    MenuItems->>MenuItems: 计算分类与工具选项
    MenuItems-->>User: 渲染可折叠工具列表
```

**图表来源**
- [MenuLayout.vue:1-51](file://apps/web/src/components/MenuLayout.vue#L1-L51)
- [style.store.ts:1-21](file://apps/web/src/stores/style.store.ts#L1-L21)
- [CollapsibleToolMenu.vue:1-114](file://apps/web/src/components/CollapsibleToolMenu.vue#L1-L114)

**章节来源**
- [MenuLayout.vue:1-51](file://apps/web/src/components/MenuLayout.vue#L1-L51)
- [CollapsibleToolMenu.vue:1-114](file://apps/web/src/components/CollapsibleToolMenu.vue#L1-L114)
- [NavbarButtons.vue:1-55](file://apps/web/src/components/NavbarButtons.vue#L1-L55)
- [style.store.ts:1-21](file://apps/web/src/stores/style.store.ts#L1-L21)

### 工具页面布局

`tool.layout.vue` 继承 `base.layout.vue`，负责：

- 根据路由元信息和国际化生成页面标题和描述。
- 将关键词写入文档元数据。
- 显示工具收藏按钮。
- 为工具内容提供一个自适应网格容器。

该布局让工具开发者只需关注工具表单和输出，无需重复处理页面头部、SEO 元数据和收藏功能。

**章节来源**
- [tool.layout.vue:1-135](file://apps/web/src/layouts/tool.layout.vue#L1-L135)

### 工具模型与状态共享

工具系统围绕 `tools.types.ts` 定义的 `Tool` 和 `ToolCategory` 类型展开。每个工具包含名称、路径、描述、关键词、懒加载组件、图标以及可选的重定向来源。`tool.ts` 中的 `defineTool` 帮助函数会根据创建时间标记“新工具”。

`tools/index.ts` 将所有工具按分类聚合，并导出扁平化工具列表。`tools.store.ts` 在此基础上提供：

- 工具列表、分类分组、收藏夹、最近工具。
- 工具注册表快照。
- 收藏添加、移除、查询和排序方法。
- 最近打开路径记录。

路由的 `afterEach` 钩子会异步记录最近使用的工具路径，从而提升首次可用体验。

```mermaid
classDiagram
    class Tool {
        +string name
        +string path
        +string description
        +string[] keywords
        +component
        +Component icon
        +boolean isNew
        +Date createdAt
    }

    class ToolCategory {
        +string name
        +Tool[] components
    }

    class ToolsStore {
        +ToolWithCategory[] tools
        +ToolCategory[] toolsByCategory
        +Tool[] favoriteTools
        +Tool[] recentTools
        +addToolToFavorites()
        +removeToolFromFavorites()
        +isToolFavorite()
        +recordRecentTool()
    }

    ToolsStore --> Tool : "包含"
    ToolsStore --> ToolCategory : "分组"
```

**图表来源**
- [tools.types.ts:1-20](file://apps/web/src/tools/tools.types.ts#L1-L20)
- [tool.ts:1-13](file://apps/web/src/tools/tool.ts#L1-L13)
- [index.ts](file://apps/web/src/tools/index.ts#L1-L202)
- [tools.store.ts:1-96](file://apps/web/src/tools/tools.store.ts#L1-L96)

**章节来源**
- [tools.types.ts:1-20](file://apps/web/src/tools/tools.types.ts#L1-L20)
- [tool.ts:1-13](file://apps/web/src/tools/tool.ts#L1-L13)
- [index.ts](file://apps/web/src/tools/index.ts#L1-L202)
- [tools.store.ts:1-96](file://apps/web/src/tools/tools.store.ts#L1-L96)
- [router.ts:1-84](file://apps/web/src/router.ts#L1-L84)

## 架构总览

整个 UI 架构可以理解为四层：

1. **应用层**：`main.ts` 和 `App.vue` 负责全局能力装配，包括状态、路由、国际化、主题、消息、通知和埋点。
2. **布局层**：`base.layout.vue` 和 `tool.layout.vue` 决定页面骨架和上下文信息。
3. **业务组件层**：`components/` 下的组件负责导航、菜单、收藏、复制、颜色卡片等业务能力。
4. **原子组件层**：`ui/` 下的组件封装按钮、卡片、输入框等基础交互，并通过主题文件和 CSS 变量驱动外观。

```mermaid
graph TB
    subgraph "应用层"
        Main["main.ts"]
        Root["App.vue"]
        Theme["themes.ts"]
        StyleStore["style.store.ts"]
    end

    subgraph "布局层"
        Base["base.layout.vue"]
        Tool["tool.layout.vue"]
    end

    subgraph "业务组件层"
        Menu["MenuLayout.vue"]
        ToolMenu["CollapsibleToolMenu.vue"]
        NavBtn["NavbarButtons.vue"]
        Fav["FavoriteButton.vue"]
        CopyInput["InputCopyable.vue"]
    end

    subgraph "原子组件层"
        Button["c-button.vue"]
        Card["c-card.vue"]
        Input["c-input-text.vue"]
    end

    Main --> Root
    Root --> Theme
    Root --> StyleStore
    Root --> Base
    Root --> Tool
    Base --> Menu
    Base --> ToolMenu
    Base --> NavBtn
    Tool --> Fav
    CopyInput --> Button
    CopyInput --> Input
    Fav --> Button
    Menu --> Button
    ToolMenu --> Button
    Card --> Button
```

**图表来源**
- [main.ts:1-29](file://apps/web/src/main.ts#L1-L29)
- [App.vue:1-52](file://apps/web/src/App.vue#L1-L52)
- [themes.ts:1-54](file://apps/web/src/themes.ts#L1-L54)
- [style.store.ts:1-21](file://apps/web/src/stores/style.store.ts#L1-L21)
- [base.layout.vue](file://apps/web/src/layouts/base.layout.vue#L1-L200)
- [tool.layout.vue:1-135](file://apps/web/src/layouts/tool.layout.vue#L1-L135)
- [MenuLayout.vue:1-51](file://apps/web/src/components/MenuLayout.vue#L1-L51)
- [CollapsibleToolMenu.vue:1-114](file://apps/web/src/components/CollapsibleToolMenu.vue#L1-L114)
- [NavbarButtons.vue:1-55](file://apps/web/src/components/NavbarButtons.vue#L1-L55)
- [FavoriteButton.vue:1-38](file://apps/web/src/components/FavoriteButton.vue#L1-L38)
- [InputCopyable.vue:1-23](file://apps/web/src/components/InputCopyable.vue#L1-L23)
- [c-button.vue:1-120](file://apps/web/src/ui/c-button/c-button.vue#L1-L120)
- [c-card.vue:1-35](file://apps/web/src/ui/c-card/c-card.vue#L1-L35)
- [c-input-text.vue](file://apps/web/src/ui/c-input-text/c-input-text.vue#L1-L200)

## 详细组件分析

### 主题与样式系统

主题系统分为两个层面：

1. **Naive UI 主题覆盖**：`themes.ts` 定义亮色和暗色的全局主题覆盖，包括主色调、背景色、菜单高度、表格颜色和卡片边框等。
2. **本地 UI 组件主题**：`ui/` 下的组件通过各自主题文件和 CSS 变量渲染样式，例如按钮的尺寸、颜色、悬停态、禁用态和焦点环。

`App.vue` 根据 `style.store.ts` 的 `isDarkTheme` 切换 Naive UI 主题对象和主题覆盖。`NavbarButtons.vue` 调用 `styleStore.toggleDark()` 切换主题，同时更新图标和提示文案。

```mermaid
flowchart TD
    Toggle["切换主题按钮"] --> StyleStore["样式状态"]
    StyleStore --> AppRoot["根组件主题计算"]
    AppRoot --> NaiveTheme["Naive UI 主题覆盖"]
    AppRoot --> AppTheme["应用主题变量"]
    AppTheme --> LocalComponents["本地组件样式"]
    NaiveTheme --> GlobalComponents["Naive UI 组件样式"]
```

**图表来源**
- [App.vue:1-52](file://apps/web/src/App.vue#L1-L52)
- [themes.ts:1-54](file://apps/web/src/themes.ts#L1-L54)
- [style.store.ts:1-21](file://apps/web/src/stores/style.store.ts#L1-L21)
- [NavbarButtons.vue:1-55](file://apps/web/src/components/NavbarButtons.vue#L1-L55)
- [c-button.vue:1-120](file://apps/web/src/ui/c-button/c-button.vue#L1-L120)

**章节来源**
- [themes.ts:1-54](file://apps/web/src/themes.ts#L1-L54)
- [App.vue:1-52](file://apps/web/src/App.vue#L1-L52)
- [style.store.ts:1-21](file://apps/web/src/stores/style.store.ts#L1-L21)
- [c-button.vue:1-120](file://apps/web/src/ui/c-button/c-button.vue#L1-L120)
- [c-card.vue:1-35](file://apps/web/src/ui/c-card/c-card.vue#L1-L35)
- [c-input-text.vue](file://apps/web/src/ui/c-input-text/c-input-text.vue#L1-L200)

### 组件复用模式

项目中存在三种典型的组件复用模式：

| 模式 | 示例 | 说明 |
|---|---|---|
| 组合式 API 复用一个功能 | `useCopy` | 封装剪贴板复制、复制成功状态和可选的消息提示。 |
| 组合式 API 复用界面状态 | `useQueryParam`、`useStyleStore` | 将 URL 查询参数、本地存储、媒体查询和主题切换封装为响应式引用。 |
| 组件组合 | `InputCopyable.vue` 组合 `c-input-text`、`c-button`、`c-tooltip` 和 `useCopy` | 将基础 UI 组件和业务逻辑组合成可直接复用的业务组件。 |

`InputCopyable.vue` 是一个很好的例子：它通过 `useVModel` 实现双向绑定，通过 `useCopy` 完成剪贴板复制，再通过 Tooltip 和 Button 提供友好交互。

**章节来源**
- [copy.ts:1-30](file://apps/web/src/composable/copy.ts#L1-L30)
- [queryParams.ts:1-66](file://apps/web/src/composable/queryParams.ts#L1-L66)
- [InputCopyable.vue:1-23](file://apps/web/src/components/InputCopyable.vue#L1-L23)
- [style.store.ts:1-21](file://apps/web/src/stores/style.store.ts#L1-L21)

### 事件通信与状态共享

项目以单向数据流为主，跨组件通信主要通过以下机制：

| 机制 | 适用场景 | 示例 |
|---|---|---|
| Props 向下传递 | 父组件向子组件传递数据 | 菜单组件接收 `toolsByCategory`。 |
| Emits 向上抛出 | 子组件向父组件或上层逻辑汇报动作 | 按钮组件在点击时发出 `click`。 |
| v-model / useVModel | 表单值双向绑定 | 输入框组件与业务值绑定。 |
| Pinia 全局状态 | 跨层级、跨模块共享状态 | 主题、菜单折叠、收藏、最近工具。 |
| 路由元信息 | 页面级布局和 SEO 元数据 | 工具路由携带 `name`、`description`、`keywords`、`layout`。 |
| 事件总线或自定义事件 | 外部进程与浏览器之间的桥接 | 桌面托盘通过 `tooldock:navigate` 事件驱动路由跳转。 |

```mermaid
sequenceDiagram
    participant Component as "子组件"
    participant Parent as "父组件或布局"
    participant Store as "Pinia 状态"
    participant Router as "路由"

    Component->>Parent: emits("click")
    Parent->>Store: 更新收藏或主题状态
    Store-->>Parent: 响应式更新
    Parent->>Router: 导航或记录最近工具
    Router-->>Component: 路由变化后重新渲染
```

**图表来源**
- [FavoriteButton.vue:1-38](file://apps/web/src/components/FavoriteButton.vue#L1-L38)
- [tools.store.ts:1-96](file://apps/web/src/tools/tools.store.ts#L1-L96)
- [router.ts:1-84](file://apps/web/src/router.ts#L1-L84)
- [c-button.vue:1-120](file://apps/web/src/ui/c-button/c-button.vue#L1-L120)

**章节来源**
- [FavoriteButton.vue:1-38](file://apps/web/src/components/FavoriteButton.vue#L1-L38)
- [tools.store.ts:1-96](file://apps/web/src/tools/tools.store.ts#L1-L96)
- [router.ts:1-84](file://apps/web/src/router.ts#L1-L84)
- [c-button.vue:1-120](file://apps/web/src/ui/c-button/c-button.vue#L1-L120)

### 响应式适配与主题切换机制

响应式适配主要体现在三个维度：

1. **设备尺寸适配**：`style.store.ts` 使用 `useMediaQuery('(max-width: 700px)'` 判断小屏，并据此自动折叠菜单。
2. **布局适配**：`MenuLayout.vue` 在小屏时将侧边栏设为绝对定位，并增加遮罩层。
3. **主题适配**：`App.vue` 根据 `isDarkTheme` 切换 Naive UI 主题对象和主题覆盖；`themes.ts` 分别定义亮色和暗色主题。

主题切换流程如下：

```mermaid
flowchart TD
    Start["用户点击主题切换按钮"] --> Toggle["调用 styleStore.toggleDark()"]
    Toggle --> IsDark{"是否为暗色主题"}
    IsDark -->|是| DarkOverrides["使用暗色主题覆盖"]
    IsDark -->|否| LightOverrides["使用亮色主题覆盖"]
    DarkOverrides --> Render["重新渲染 Naive UI 组件"]
    LightOverrides --> Render
```

**图表来源**
- [style.store.ts:1-21](file://apps/web/src/stores/style.store.ts#L1-L21)
- [App.vue:1-52](file://apps/web/src/App.vue#L1-L52)
- [themes.ts:1-54](file://apps/web/src/themes.ts#L1-L54)
- [NavbarButtons.vue:1-55](file://apps/web/src/components/NavbarButtons.vue#L1-L55)

**章节来源**
- [style.store.ts:1-21](file://apps/web/src/stores/style.store.ts#L1-L21)
- [MenuLayout.vue:1-51](file://apps/web/src/components/MenuLayout.vue#L1-L51)
- [App.vue:1-52](file://apps/web/src/App.vue#L1-L52)
- [themes.ts:1-54](file://apps/web/src/themes.ts#L1-L54)
- [NavbarButtons.vue:1-55](file://apps/web/src/components/NavbarButtons.vue#L1-L55)

## 依赖关系分析

UI 层的依赖关系呈现清晰的分层结构：

```mermaid
graph LR
    A["main.ts"] --> B["App.vue"]
    B --> C["layouts/index.ts"]
    C --> D["base.layout.vue"]
    C --> E["tool.layout.vue"]
    D --> F["components/MenuLayout.vue"]
    D --> G["components/CollapsibleToolMenu.vue"]
    D --> H["components/NavbarButtons.vue"]
    E --> I["components/FavoriteButton.vue"]
    J["stores/style.store.ts"] --> B
    K["themes.ts"] --> B
    L["plugins/i18n.plugin.ts"] --> B
    M["router.ts"] --> N["tools/index.ts"]
    N --> O["tools/tools.store.ts"]
    P["ui/c-button/c-button.vue"] --> Q["ui/theme"]
    R["ui/c-card/c-card.vue"] --> Q
    S["ui/c-input-text/c-input-text.vue"] --> Q
```

**图表来源**
- [main.ts:1-29](file://apps/web/src/main.ts#L1-L29)
- [App.vue:1-52](file://apps/web/src/App.vue#L1-L52)
- [index.ts](file://apps/web/src/layouts/index.ts#L1-L7)
- [base.layout.vue](file://apps/web/src/layouts/base.layout.vue#L1-L200)
- [tool.layout.vue:1-135](file://apps/web/src/layouts/tool.layout.vue#L1-L135)
- [MenuLayout.vue:1-51](file://apps/web/src/components/MenuLayout.vue#L1-L51)
- [CollapsibleToolMenu.vue:1-114](file://apps/web/src/components/CollapsibleToolMenu.vue#L1-L114)
- [NavbarButtons.vue:1-55](file://apps/web/src/components/NavbarButtons.vue#L1-L55)
- [FavoriteButton.vue:1-38](file://apps/web/src/components/FavoriteButton.vue#L1-L38)
- [style.store.ts:1-21](file://apps/web/src/stores/style.store.ts#L1-L21)
- [themes.ts:1-54](file://apps/web/src/themes.ts#L1-L54)
- [i18n.plugin.ts:1-21](file://apps/web/src/plugins/i18n.plugin.ts#L1-L21)
- [router.ts:1-84](file://apps/web/src/router.ts#L1-L84)
- [index.ts](file://apps/web/src/tools/index.ts#L1-L202)
- [tools.store.ts:1-96](file://apps/web/src/tools/tools.store.ts#L1-L96)
- [c-button.vue:1-120](file://apps/web/src/ui/c-button/c-button.vue#L1-L120)
- [c-card.vue:1-35](file://apps/web/src/ui/c-card/c-card.vue#L1-L35)
- [c-input-text.vue](file://apps/web/src/ui/c-input-text/c-input-text.vue#L1-L200)

**章节来源**
- [main.ts:1-29](file://apps/web/src/main.ts#L1-L29)
- [App.vue:1-52](file://apps/web/src/App.vue#L1-L52)
- [router.ts:1-84](file://apps/web/src/router.ts#L1-L84)
- [tools.index.ts](file://apps/web/src/tools/index.ts#L1-L202)
- [tools.store.ts:1-96](file://apps/web/src/tools/tools.store.ts#L1-L96)

## 性能考量

现有代码已经采用了多项性能优化策略：

| 优化点 | 实现方式 | 收益 |
|---|---|---|
| 路由懒加载 | 工具组件和页面组件使用函数式导入。 | 减少首屏体积。 |
| 组件按需引入 | 工具清单通过分类聚合，路由层动态映射。 | 避免一次性加载全部工具实现。 |
| 响应式计算缓存 | 大量使用 `computed` 计算分类、主题、标题和描述。 | 避免频繁重复计算。 |
| 本地存储持久化 | 收藏、最近工具、菜单折叠、语言、主题等状态使用 `useStorage`。 | 减少服务端请求和状态重建成本。 |
| 条件渲染 | 小屏和非小屏分别渲染不同区域。 | 减少不必要的 DOM 和事件监听。 |
| 异步初始化 | 最近工具记录通过 `import().then()` 延迟加载 store。 | 降低路由初始化时的阻塞风险。 |

建议进一步优化的方向包括：

- 对大型工具页面继续采用路由级懒加载，避免单页体积过大。
- 对长列表工具菜单考虑虚拟滚动，尤其是在工具数量持续增长时。
- 对剪贴板操作进行防抖，防止高频复制导致 UI 抖动。
- 对主题切换过程评估是否可以通过 CSS 变量直接切换，减少组件重渲染范围。
- 对埋点和统计逻辑增加错误边界，避免第三方 SDK 失败影响主流程。

[本节为通用性能建议，不直接分析具体文件]

## 故障排查指南

### 主题未生效

可能原因：

- `style.store.ts` 没有正确初始化暗色主题。
- `App.vue` 没有将 `theme` 和 `themeOverrides` 传递给 Naive UI。
- 自定义主题覆盖没有覆盖到目标组件。

排查步骤：

1. 检查 `style.store.ts` 是否暴露 `isDarkTheme`。
2. 检查 `App.vue` 是否根据 `isDarkTheme` 选择主题。
3. 检查 `themes.ts` 是否定义了目标组件的覆盖项。

**章节来源**
- [style.store.ts:1-21](file://apps/web/src/stores/style.store.ts#L1-L21)
- [App.vue:1-52](file://apps/web/src/App.vue#L1-L52)
- [themes.ts:1-54](file://apps/web/src/themes.ts#L1-L54)

### 工具页面没有标题或描述

可能原因：

- 工具路由缺少 `meta.name`、`meta.description` 或 `meta.keywords`。
- 国际化键不存在，回退到默认值。
- `tool.layout.vue` 没有正确拼接国际化 key。

排查步骤：

1. 检查工具定义是否包含必要元信息。
2. 检查路由是否正确注入 `layout: layouts.toolLayout`。
3. 检查国际化文件中是否存在对应 `tools.<path>.title` 和 `tools.<path>.description`。

**章节来源**
- [tool.layout.vue:1-135](file://apps/web/src/layouts/tool.layout.vue#L1-L135)
- [router.ts:1-84](file://apps/web/src/router.ts#L1-L84)
- [i18n.plugin.ts:1-21](file://apps/web/src/plugins/i18n.plugin.ts#L1-L21)

### 菜单无法折叠或状态异常

可能原因：

- `style.store.ts` 的小屏判断与当前设备不符。
- `isMenuCollapsed` 的初始值与 `isSmallScreen` 不一致。
- `MenuLayout.vue` 或 `CollapsibleToolMenu.vue` 没有正确消费状态。

排查步骤：

1. 检查窗口宽度是否小于等于 700px。
2. 检查本地存储中 `isMenuCollapsed` 的值。
3. 检查侧边栏是否在窄屏时使用了绝对定位和遮罩层。

**章节来源**
- [style.store.ts:1-21](file://apps/web/src/stores/style.store.ts#L1-L21)
- [MenuLayout.vue:1-51](file://apps/web/src/components/MenuLayout.vue#L1-L51)
- [CollapsibleToolMenu.vue:1-114](file://apps/web/src/components/CollapsibleToolMenu.vue#L1-L114)

### 复制功能无反馈

可能原因：

- `useCopy` 被传入空源且未提供 `content`。
- 剪贴板权限不可用。
- 消息提示被关闭。

排查步骤：

1. 检查 `InputCopyable.vue` 是否正确绑定 `value`。
2. 检查 `useCopy` 的 `createToast` 配置。
3. 在浏览器控制台查看剪贴板 API 错误。

**章节来源**
- [InputCopyable.vue:1-23](file://apps/web/src/components/InputCopyable.vue#L1-L23)
- [copy.ts:1-30](file://apps/web/src/composable/copy.ts#L1-L30)

## 结论

oh-my-tools 的 UI 组件与布局系统采用清晰的层次化架构：应用入口负责全局能力装配，布局层负责页面骨架，业务组件负责导航与工具上下文，原子组件负责基础交互和视觉样式。主题切换通过 Naive UI 主题覆盖和响应式状态驱动，响应式适配通过媒体查询和条件布局实现，状态共享通过 Pinia 和组合式 API 完成。

该体系的优势在于：

- 布局选择由路由元信息驱动，新增工具页面时无需修改布局逻辑。
- 主题系统兼顾 Naive UI 组件和本地组件，便于统一风格。
- 组合式函数将剪贴板、查询参数、存储和媒体查询等能力抽象为可复用单元。
- 工具模型、分类、收藏和最近记录形成完整的数据闭环。

后续可在虚拟化长列表、CSS 变量主题切换、组件单元测试和端到端测试方面继续增强，以支撑工具数量和复杂度的持续增长。

[本节为总结性内容，不直接分析具体文件]

## 附录：接口规范、测试策略与无障碍建议

### 组件接口规范

| 组件 | 主要属性 | 主要事件 | 行为说明 |
|---|---|---|---|
| `c-button` | `type`、`variant`、`disabled`、`round`、`circle`、`href`、`to`、`size` | `click` | 根据属性渲染 `<a>`、`<router-link>` 或 `<button>`，并应用主题样式。 |
| `c-card` | `title` | 插槽 | 渲染卡片标题和插槽内容，背景与边框来自主题。 |
| `c-input-text` | `value`、`id`、`placeholder`、`label`、`readonly`、`disabled`、`validationRules`、`type`、`multiline`、`autosize` 等 | `update:value` | 支持单行和多行输入、自动调整高度、校验、聚焦和失焦控制。 |
| `InputCopyable` | `value` | `update:value` | 包装输入框并提供复制按钮和复制成功提示。 |
| `FavoriteButton` | `tool` | 内部调用 store 方法 | 切换工具收藏状态，样式根据收藏结果变化。 |

**章节来源**
- [c-button.vue:1-120](file://apps/web/src/ui/c-button/c-button.vue#L1-L120)
- [c-card.vue:1-35](file://apps/web/src/ui/c-card/c-card.vue#L1-L35)
- [c-input-text.vue](file://apps/web/src/ui/c-input-text/c-input-text.vue#L1-L200)
- [InputCopyable.vue:1-23](file://apps/web/src/components/InputCopyable.vue#L1-L23)
- [FavoriteButton.vue:1-38](file://apps/web/src/components/FavoriteButton.vue#L1-L38)

### 测试策略

建议分层测试：

| 层级 | 目标 | 推荐做法 |
|---|---|---|
| 组合式函数 | 验证纯逻辑行为 | 使用 Vitest 测试 `useCopy`、`useQueryParam`、`useQueryParamOrStorage`。 |
| 原子组件 | 验证属性和样式 | 渲染组件后断言 class、props 透传、点击事件和焦点状态。 |
| 业务组件 | 验证交互流程 | 模拟点击收藏、复制、主题切换，断言 store 状态变化。 |
| 布局组件 | 验证结构与响应式 | 断言侧边栏在小屏和大屏下的布局差异。 |
| 路由集成 | 验证工具和元信息 | 断言工具路由是否携带正确 layout、name、description、keywords。 |
| 端到端 | 验证用户流程 | 使用 Playwright 或类似工具验证导航、主题切换、复制和收藏。 |

仓库已包含若干测试文件，例如 `downloadBase64.test.ts`、`validation.test.ts`、`recent-tools.test.ts`、`tools.store.test.ts` 等，可作为新增组件测试的参考。

**章节来源**
- [copy.ts:1-30](file://apps/web/src/composable/copy.ts#L1-L30)
- [queryParams.ts:1-66](file://apps/web/src/composable/queryParams.ts#L1-L66)
- [tools.store.ts:1-96](file://apps/web/src/tools/tools.store.ts#L1-L96)

### 无障碍访问与键盘导航

现有代码已有部分无障碍基础：

- 导航按钮提供 `aria-label`。
- 输入框支持语义化标签、`id`、`for` 关联 label。
- 按钮组件在焦点状态下绘制轮廓环。
- 外链使用 `target="_blank"` 并配合 `rel="noopener"`。

建议补充：

- 为所有图标按钮提供可读的 `aria-label`，避免仅依赖视觉图标。
- 为可折叠菜单提供 `aria-expanded`、`aria-controls` 和键盘展开/收起支持。
- 为工具菜单项提供键盘导航，支持 Enter 或 Space 跳转。
- 为模态框、下拉菜单和命令面板提供焦点陷阱和 Escape 关闭。
- 为复制成功提示提供 `role="status"` 或 `aria-live`，让屏幕阅读器播报。
- 确保主题切换按钮有明确的当前状态描述，例如“当前为暗色主题，点击切换到亮色主题”。

[本节为通用无障碍建议，不直接分析具体文件]