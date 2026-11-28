# Pinia Store 架构设计

<cite>
**本文引用的文件**
- [style.store.ts](file://apps/web/src/stores/style.store.ts)
- [tools.store.ts](file://apps/web/src/tools/tools.store.ts)
- [tools.types.ts](file://apps/web/src/tools/tools.types.ts)
- [index.ts](file://apps/web/src/tools/index.ts)
- [tool.ts](file://apps/web/src/tools/tool.ts)
- [recent-tools.ts](file://apps/web/src/tools/recent-tools.ts)
- [recent-tools.test.ts](file://apps/web/src/tools/recent-tools.test.ts)
- [tools.store.test.ts](file://apps/web/src/tools/tools.store.test.ts)
- [registry.ts](file://apps/web/src/tools/registry/registry.ts)
- [adapter.ts](file://apps/web/src/tools/registry/adapter.ts)
- [tool-definition.ts](file://apps/web/src/tools/registry/tool-definition.ts)
- [App.vue](file://apps/web/src/App.vue)
- [base.layout.vue](file://apps/web/src/layouts/base.layout.vue)
- [command-palette.store.ts](file://apps/web/src/modules/command-palette/command-palette.store.ts)
- [FavoriteButton.vue](file://apps/web/src/components/FavoriteButton.vue)
- [router.ts](file://apps/web/src/router.ts)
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
10. [附录](#附录)

## 引言
本文面向 oh-my-tools Web 端的 Pinia Store 架构，聚焦以下目标：
- 解释 style.store.ts 中的主题状态管理、深色/浅色切换与响应式更新机制。
- 深入分析 tools.store.ts 的工具注册、分类、收藏、最近使用、搜索索引和性能优化策略。
- 梳理 store 之间的通信模式、数据流向和事件处理机制。
- 总结状态持久化方案、版本迁移思路和数据备份恢复建议。
- 提供测试方法、调试技巧与性能监控最佳实践。

本仓库的 Web 应用基于 Vue 3 + Pinia + Naive UI + VueUse，工具通过集中注册表暴露给路由、侧边栏、命令面板和快速面板等模块。Store 层只承担状态管理与轻量派生逻辑，复杂业务被下沉到纯函数或组合式工具中。

## 项目结构
Pinia Store 相关代码集中在两个层次：
- 全局样式与布局相关状态：`apps/web/src/stores/style.store.ts`
- 工具元数据、分类、收藏、最近使用与注册表：`apps/web/src/tools/` 目录下的多个文件

```mermaid
graph TB
  subgraph "应用入口"
    APP["App.vue"]
  end

  subgraph "样式与主题"
    STYLE_STORE["style.store.ts"]
    BASE_LAYOUT["base.layout.vue"]
    COMMAND_PALETTE["command-palette.store.ts"]
  end

  subgraph "工具域"
    TOOLS_STORE["tools.store.ts"]
    TOOLS_INDEX["tools/index.ts"]
    TOOLS_TYPES["tools/types.ts"]
    TOOL_DEFINE["tools/tool.ts"]
    RECENT_HELPERS["tools/recent-tools.ts"]
    REGISTRY_CORE["tools/registry/registry.ts"]
    REGISTRY_ADAPTER["tools/registry/adapter.ts"]
    REGISTRY_DEF["tools/registry/tool-definition.ts"]
  end

  ROUTER["router.ts"]
  FAV_BTN["components/FavoriteButton.vue"]

  APP --> STYLE_STORE
  BASE_LAYOUT --> STYLE_STORE
  BASE_LAYOUT --> TOOLS_STORE
  COMMAND_PALETTE --> STYLE_STORE
  COMMAND_PALETTE --> TOOLS_STORE
  ROUTER --> TOOLS_STORE
  FAV_BTN --> TOOLS_STORE

  TOOLS_STORE --> TOOLS_INDEX
  TOOLS_STORE --> RECENT_HELPERS
  TOOLS_STORE --> REGISTRY_CORE
  REGISTRY_CORE --> REGISTRY_ADAPTER
  REGISTRY_ADAPTER --> REGISTRY_DEF
  TOOLS_INDEX --> TOOLS_TYPES
  TOOL_DEFINE --> TOOLS_TYPES
```

**图示来源**
- [App.vue:1-52](file://apps/web/src/App.vue#L1-L52)
- [style.store.ts:1-21](file://apps/web/src/stores/style.store.ts#L1-L21)
- [base.layout.vue:1-60](file://apps/web/src/layouts/base.layout.vue#L1-L60)
- [tools.store.ts:1-96](file://apps/web/src/tools/tools.store.ts#L1-L96)
- [tools/index.ts:190-202](file://apps/web/src/tools/index.ts#L190-L202)
- [recent-tools.ts:1-35](file://apps/web/src/tools/recent-tools.ts#L1-L35)
- [registry.ts:1-43](file://apps/web/src/tools/registry/registry.ts#L1-L43)
- [adapter.ts:1-108](file://apps/web/src/tools/registry/adapter.ts#L1-L108)
- [tool-definition.ts:1-59](file://apps/web/src/tools/registry/tool-definition.ts#L1-L59)
- [router.ts:1-84](file://apps/web/src/router.ts#L1-L84)
- [FavoriteButton.vue:1-38](file://apps/web/src/components/FavoriteButton.vue#L1-L38)

**章节来源**
- [App.vue:1-52](file://apps/web/src/App.vue#L1-L52)
- [style.store.ts:1-21](file://apps/web/src/stores/style.store.ts#L1-L21)
- [tools.store.ts:1-96](file://apps/web/src/tools/tools.store.ts#L1-L96)

## 核心组件
当前仓库中与“Pinia Store 架构”直接相关的核心文件包括：
- `style.store.ts`：主题、屏幕尺寸、菜单折叠等全局样式状态。
- `tools.store.ts`：工具列表、分类视图、收藏、最近使用、新工具筛选与工具注册快照。
- `tools.types.ts`：工具类型定义。
- `tools/index.ts`：工具清单与分类聚合。
- `tools/tool.ts`：工具“是否新工具”计算逻辑。
- `tools/recent-tools.ts`：最近使用与收藏路径操作的纯函数。
- `tools/registry/*`：从工具元数据构建冻结型注册表的适配器与守卫。

这些组件共同构成一个以工具为中心、以样式为横切关注点的状态体系。

**章节来源**
- [style.store.ts:1-21](file://apps/web/src/stores/style.store.ts#L1-L21)
- [tools.store.ts:1-96](file://apps/web/src/tools/tools.store.ts#L1-L96)
- [tools.types.ts:1-20](file://apps/web/src/tools/tools.types.ts#L1-L20)
- [tools/index.ts:190-202](file://apps/web/src/tools/index.ts#L190-L202)
- [tool.ts:1-13](file://apps/web/src/tools/tool.ts#L1-L13)
- [recent-tools.ts:1-35](file://apps/web/src/tools/recent-tools.ts#L1-L35)
- [registry.ts:1-43](file://apps/web/src/tools/registry/registry.ts#L1-L43)

## 架构总览
整个系统可以抽象为四层：
- 表现层：页面、布局、组件读取 store 状态并触发动作。
- Store 层：Pinia 实例维护响应式状态、计算属性和动作。
- 工具领域层：工具注册、分类、国际化、搜索索引、权限与运行时元数据。
- 持久层：VueUse 的 `useStorage` 将收藏、最近使用、语言偏好等写入浏览器存储。

```mermaid
flowchart TD
  UI["UI 组件<br/>布局、按钮、命令面板"] --> STORES["Pinia Store<br/>style.store / tools.store"]
  STORES --> DOMAIN["工具领域<br/>tools/index / registry / types"]
  STORES --> PERSIST["浏览器存储<br/>useStorage"]
  ROUTER["路由守卫"] --> STORES
  PERSIST --> STORES
  DOMAIN --> STORES
```

**图示来源**
- [App.vue:1-52](file://apps/web/src/App.vue#L1-L52)
- [base.layout.vue:1-60](file://apps/web/src/layouts/base.layout.vue#L1-L60)
- [command-palette.store.ts:1-120](file://apps/web/src/modules/command-palette/command-palette.store.ts#L1-L120)
- [tools.store.ts:1-96](file://apps/web/src/tools/tools.store.ts#L1-L96)
- [tools/index.ts:190-202](file://apps/web/src/tools/index.ts#L190-L202)
- [registry.ts:1-43](file://apps/web/src/tools/registry/registry.ts#L1-L43)
- [router.ts:60-84](file://apps/web/src/router.ts#L60-L84)

## 详细组件分析

### 样式与主题 Store：`style.store.ts`
该 store 负责三类全局样式相关状态：
- 深色/浅色主题开关
- 小屏设备检测
- 菜单折叠状态及其与屏幕尺寸的联动

它使用 VueUse 提供的能力：
- `useDark()`：获取并监听系统或用户主题设置。
- `useToggle()`：生成布尔值的切换函数。
- `useMediaQuery()`：响应式监听媒体查询条件。
- `useStorage()`：将菜单折叠状态持久化到浏览器存储。
- `watch()`：当屏幕宽度变化时自动同步菜单折叠状态。

主题影响范围包括：
- Naive UI 的 dark theme 选择
- 主题覆盖对象的选择
- 命令面板中的“切换深色模式”动作

```mermaid
classDiagram
  class StyleStore {
    +isDarkTheme
    +toggleDark()
    +isMenuCollapsed
    +isSmallScreen
  }

  class AppLayer {
    +theme
    +themeOverrides
  }

  class CommandPalette {
    +toggleDarkAction
  }

  StyleStore <.. AppLayer : "消费主题状态"
  StyleStore <.. CommandPalette : "切换主题"
```

**图示来源**
- [style.store.ts:1-21](file://apps/web/src/stores/style.store.ts#L1-L21)
- [App.vue:1-52](file://apps/web/src/App.vue#L1-L52)
- [command-palette.store.ts:1-120](file://apps/web/src/modules/command-palette/command-palette.store.ts#L1-L120)

#### 深色/浅色主题切换机制
- 初始值来自 `useDark()`，反映系统或用户已配置的主题。
- `toggleDark()` 是双向开关，调用后会改变 `isDarkTheme`。
- `App.vue` 根据 `isDarkTheme` 选择 Naive UI 的 dark theme 和对应主题覆盖。
- 命令面板暴露“切换深色模式”选项，直接调用 `styleStore.toggleDark()`。

注意：当前实现未显式向 CSS 变量注入主题值；主题外观由 Naive UI 的 dark theme 及主题覆盖控制，而不是手动操作 CSS 变量。

**章节来源**
- [style.store.ts:1-21](file://apps/web/src/stores/style.store.ts#L1-L21)
- [App.vue:1-52](file://apps/web/src/App.vue#L1-L52)
- [command-palette.store.ts:1-120](file://apps/web/src/modules/command-palette/command-palette.store.ts#L1-L120)

#### 响应式更新机制
- 主题状态变化会触发所有订阅者重新计算，例如主题覆盖、命令面板行为、导航栏展示。
- 小屏检测会驱动菜单折叠状态的初始化与同步。
- 菜单折叠可通过布局按钮直接修改，也可在屏幕尺寸变化时自动调整。

```mermaid
sequenceDiagram
  participant User as "用户"
  participant Palette as "命令面板"
  participant Style as "style.store"
  participant App as "App.vue"

  User->>Palette: 点击“切换深色模式”
  Palette->>Style: toggleDark()
  Style-->>App: isDarkTheme 变化
  App->>App: 重新计算 theme 与 themeOverrides
  App-->>User: 界面切换深色/浅色
```

**图示来源**
- [command-palette.store.ts:1-120](file://apps/web/src/modules/command-palette/command-palette.store.ts#L1-L120)
- [style.store.ts:1-21](file://apps/web/src/stores/style.store.ts#L1-L21)
- [App.vue:1-52](file://apps/web/src/App.vue#L1-L52)

### 工具 Store：`tools.store.ts`
该 store 是工具域的核心状态中心，主要职责包括：
- 提供带分类信息的工具列表
- 按分类组织工具
- 管理收藏工具
- 管理最近使用的工具
- 提供工具注册快照
- 暴露新工具筛选结果
- 提供收藏与最近使用的操作方法

#### 状态与计算属性
- `tools`：对原始工具列表进行国际化处理，添加本地化后的名称、描述和分类。
- `toolsByCategory`：按分类分组，生成侧边栏可用的分类树。
- `favoriteTools`：根据持久化的收藏路径解析出完整工具对象。
- `recentTools`：根据最近使用路径解析出最近打开过的工具。
- `registry`：从上游工具列表构建冻结型注册表快照。
- `newTools`：筛选标记为新工具的工具。

#### 动作方法
- `addToolToFavorites`：添加收藏工具。
- `removeToolFromFavorites`：移除收藏工具。
- `isToolFavorite`：判断工具是否为收藏。
- `updateFavoriteTools`：批量更新收藏顺序。
- `recordRecentTool`：记录最近打开的工具路径。
- `clearRecentTools`：清空最近使用列表。

```mermaid
classDiagram
  class ToolStore {
    +tools
    +toolsByCategory
    +favoriteTools
    +recentTools
    +registry
    +newTools
    +favoriteToolsName
    +recentToolPaths
    +addToolToFavorites(params)
    +removeToolFromFavorites(params)
    +isToolFavorite(params)
    +updateFavoriteTools(order)
    +recordRecentTool(pathOrTool)
    +clearRecentTools()
  }

  class RecentHelpers {
    +pushRecentPath(paths, path, limit)
    +resolveToolsByPaths(paths, tools)
    +toggleFavoritePath(favorites, path, add)
    +isFavoritePath(favorites, path, name)
  }

  class Registry {
    +all
    +routes
    +searchIndex
    +quickPanel
    +trayCandidates
    +byId
    +byRoute
  }

  ToolStore --> RecentHelpers : "使用纯函数"
  ToolStore --> Registry : "构建注册表快照"
```

**图示来源**
- [tools.store.ts:1-96](file://apps/web/src/tools/tools.store.ts#L1-L96)
- [recent-tools.ts:1-35](file://apps/web/src/tools/recent-tools.ts#L1-L35)
- [registry.ts:1-43](file://apps/web/src/tools/registry/registry.ts#L1-L43)

#### 工具注册与分类管理
- 工具元数据来源于 `tools/index.ts` 导出的分类列表。
- `toolsWithCategory` 将每个工具附加其所属分类名。
- `tools.store.ts` 在此基础上做国际化增强，形成最终供 UI 渲染的 `tools`。
- `toolsByCategory` 使用 lodash 的分组能力，生成侧边栏分类树。
- 工具“是否新”由 `tool.ts` 的 `defineTool` 根据创建时间与当前时间差决定。

```mermaid
flowchart TD
  RAW_TOOLS["tools/index.ts<br/>分类与工具清单"] --> I18N_ENRICH["tools.store.ts<br/>国际化增强"]
  I18N_ENRICH --> CATEGORIES["toolsByCategory<br/>分类视图"]
  I18N_ENRICH --> ALL_TOOLS["tools<br/>完整工具列表"]
  RAW_TOOLS --> REGISTRY["registry.ts<br/>冻结注册表"]
```

**图示来源**
- [tools/index.ts:190-202](file://apps/web/src/tools/index.ts#L190-L202)
- [tools.store.ts:1-96](file://apps/web/src/tools/tools.store.ts#L1-L96)
- [registry.ts:1-43](file://apps/web/src/tools/registry/registry.ts#L1-L43)
- [tool.ts:1-13](file://apps/web/src/tools/tool.ts#L1-L13)

#### 收藏与最近使用
收藏与最近使用都采用“路径优先”的策略，避免在持久化数据中保存完整工具负载。

- 收藏使用 `FAVORITE_STORAGE_KEY` 存储工具路径数组。
- 最近使用使用 `RECENT_STORAGE_KEY` 存储最多固定数量的路径数组。
- `recent-tools.ts` 提供纯函数，确保无副作用、可测试性强。
- `tools.store.ts` 仅封装 Pinia 状态读写与简单参数解包。

```mermaid
flowchart TD
  ACTION["用户操作<br/>收藏/打开工具"] --> STORE["tools.store.ts"]
  STORE --> HELPERS["recent-tools.ts<br/>纯函数"]
  HELPERS --> STORAGE["浏览器存储<br/>useStorage"]
  STORAGE --> STORE
  STORE --> RESOLVED["resolved favoriteTools / recentTools"]
```

**图示来源**
- [tools.store.ts:1-96](file://apps/web/src/tools/tools.store.ts#L1-L96)
- [recent-tools.ts:1-35](file://apps/web/src/tools/recent-tools.ts#L1-L35)

#### 搜索索引与注册表
工具注册表通过 adapter 将工具元数据转换为统一的 `ToolDefinition`，并执行 MVP 工具防漂移校验。

- `buildRegistry`：将所有工具转为注册表条目。
- `assertMvpAntiDrift`：保证 MVP 工具的 id 与 route 不被意外改动。
- `deriveSearchIndex`：导出可用于搜索的数据结构。
- `deriveQuickPanelCandidates`：筛选支持快速面板的工具。
- `deriveTrayCandidates`：筛选托盘候选项，并按搜索权重排序。

```mermaid
flowchart TD
  INPUT["toolsWithCategory"] --> ADAPTER["adapter.ts<br/>toToolDefinition"]
  ADAPTER --> CHECK["assertMvpAntiDrift"]
  CHECK --> MAPS["byId / byRoute"]
  MAPS --> OUTPUT["ToolRegistry<br/>routes / searchIndex / quickPanel / trayCandidates"]
```

**图示来源**
- [adapter.ts:1-108](file://apps/web/src/tools/registry/adapter.ts#L1-L108)
- [registry.ts:1-43](file://apps/web/src/tools/registry/registry.ts#L1-L43)
- [tool-definition.ts:1-59](file://apps/web/src/tools/registry/tool-definition.ts#L1-L59)

### Store 之间的通信模式
- 样式 Store 是横向依赖：布局和命令面板都依赖它控制主题与小屏行为。
- 工具 Store 是纵向核心：被布局、收藏按钮、命令面板、路由守卫引用。
- 路由守卫在每次工具页面跳转后，异步调用 `recordRecentTool`，避免循环依赖和单元测试环境中的 Pinia 初始化问题。
- 收藏按钮组件直接调用 `isToolFavorite`、`addToolToFavorites`、`removeToolFromFavorites`，不直接操作持久化数据。

```mermaid
sequenceDiagram
  participant Router as "router.ts"
  participant Store as "tools.store.ts"
  participant Helpers as "recent-tools.ts"
  participant Storage as "浏览器存储"

  Router->>Router: 路由变更后
  Router->>Store: recordRecentTool(to.path)
  Store->>Helpers: pushRecentPath(recentToolPaths, path)
  Helpers-->>Store: 新的路径数组
  Store->>Storage: 写入最近使用
```

**图示来源**
- [router.ts:60-84](file://apps/web/src/router.ts#L60-L84)
- [tools.store.ts:1-96](file://apps/web/src/tools/tools.store.ts#L1-L96)
- [recent-tools.ts:1-35](file://apps/web/src/tools/recent-tools.ts#L1-L35)

### 数据流向与事件处理
- 用户交互：点击收藏按钮、打开工具、切换主题、使用命令面板。
- Store 动作：更新收藏、最近使用、主题状态。
- 持久化：通过 `useStorage` 将收藏路径、最近路径、菜单折叠状态、语言偏好保存到浏览器。
- 派生状态：`favoriteTools`、`recentTools`、`toolsByCategory`、`registry` 等计算属性自动刷新。
- 外部事件：路由守卫在工具页面访问后记录最近使用；命令面板通过自定义事件桥接桌面端导航（由 router 暴露的全局桥处理）。

**章节来源**
- [FavoriteButton.vue:1-38](file://apps/web/src/components/FavoriteButton.vue#L1-L38)
- [router.ts:60-84](file://apps/web/src/router.ts#L60-L84)
- [command-palette.store.ts:1-120](file://apps/web/src/modules/command-palette/command-palette.store.ts#L1-L120)

### 状态持久化方案
当前实现使用 VueUse 的 `useStorage`：
- 收藏：`FAVORITE_STORAGE_KEY`，值为工具路径数组。
- 最近使用：`RECENT_STORAGE_KEY`，值为最多固定数量的工具路径数组。
- 菜单折叠：`isMenuCollapsed`，默认在小屏时折叠。
- 语言偏好：在 `App.vue` 中同步 i18n locale。

这些键名直接暴露在 `recent-tools.ts` 中，便于测试和后续迁移。

**章节来源**
- [tools.store.ts:1-96](file://apps/web/src/tools/tools.store.ts#L1-L96)
- [recent-tools.ts:1-35](file://apps/web/src/tools/recent-tools.ts#L1-L35)
- [style.store.ts:1-21](file://apps/web/src/stores/style.store.ts#L1-L21)
- [App.vue:1-52](file://apps/web/src/App.vue#L1-L52)

### 版本迁移与数据备份恢复
仓库中没有显式的版本迁移脚本。结合现有设计，建议如下：
- 为持久化键增加语义化版本号，例如 `tooldock.recentToolPaths.v1`，以便未来升级时识别旧格式。
- 在应用启动时检查存储版本，若不一致则执行迁移函数，把旧路径映射到新结构。
- 迁移前导出备份，迁移失败时回滚。
- 对于收藏和最近使用这类关键数据，建议在迁移过程中保留原键作为过渡期兼容字段。
- 在测试中加入迁移用例，验证空值、缺失键、非法值和跨版本数据。

目前 `recent-tools.ts` 已经明确标注“路径标识符优先，从不持久化工具负载”，这降低了数据膨胀和隐私风险，也简化了迁移复杂度。

[本节为通用建议，不直接分析具体源码]

### 测试方法与调试技巧
- 纯函数测试：`recent-tools.test.ts` 验证最近路径去重、路径过滤、工具解析顺序、收藏切换行为。
- Store 集成测试：`tools.store.test.ts` 说明 Pinia+i18n 需要完整应用启动，因此重点回归到纯函数测试。
- 调试建议：
  - 使用浏览器开发者工具的存储面板查看收藏与最近使用键值。
  - 在路由守卫处打断点，确认 `recordRecentTool` 是否在工具页面跳转后被调用。
  - 在收藏按钮点击处断点，确认 `isToolFavorite`、`addToolToFavorites`、`removeToolFromFavorites` 调用链。
  - 在命令面板中观察“切换深色模式”是否真正调用 `styleStore.toggleDark()`。

**章节来源**
- [recent-tools.test.ts:1-44](file://apps/web/src/tools/recent-tools.test.ts#L1-L44)
- [tools.store.test.ts:1-8](file://apps/web/src/tools/tools.store.test.ts#L1-L8)
- [router.ts:60-84](file://apps/web/src/router.ts#L60-L84)
- [FavoriteButton.vue:1-38](file://apps/web/src/components/FavoriteButton.vue#L1-L38)
- [command-palette.store.ts:1-120](file://apps/web/src/modules/command-palette/command-palette.store.ts#L1-L120)

## 依赖关系分析

```mermaid
graph LR
  STYLE["style.store.ts"] --> VUEUSE["@vueuse/core"]
  STYLE --> PINIA["pinia"]
  STYLE --> VUE["vue"]

  TOOLS_STORE["tools.store.ts"] --> PINIA
  TOOLS_STORE --> Lodash["lodash"]
  TOOLS_STORE --> VUEUSE
  TOOLS_STORE --> TOOLS_INDEX["tools/index.ts"]
  TOOLS_STORE --> RECENT["recent-tools.ts"]
  TOOLS_STORE --> REGISTRY["registry.ts"]

  REGISTRY --> ADAPTER["adapter.ts"]
  ADAPTER --> DEF["tool-definition.ts"]
  TOOLS_INDEX --> TYPES["tools.types.ts"]
  TOOL_HELPER["tool.ts"] --> TYPES

  APP["App.vue"] --> STYLE
  BASE["base.layout.vue"] --> STYLE
  BASE --> TOOLS_STORE
  PALETTE["command-palette.store.ts"] --> STYLE
  PALETTE --> TOOLS_STORE
  FAV["FavoriteButton.vue"] --> TOOLS_STORE
  ROUTER["router.ts"] --> TOOLS_STORE
```

**图示来源**
- [style.store.ts:1-21](file://apps/web/src/stores/style.store.ts#L1-L21)
- [tools.store.ts:1-96](file://apps/web/src/tools/tools.store.ts#L1-L96)
- [tools/index.ts:190-202](file://apps/web/src/tools/index.ts#L190-L202)
- [recent-tools.ts:1-35](file://apps/web/src/tools/recent-tools.ts#L1-L35)
- [registry.ts:1-43](file://apps/web/src/tools/registry/registry.ts#L1-L43)
- [adapter.ts:1-108](file://apps/web/src/tools/registry/adapter.ts#L1-L108)
- [tool-definition.ts:1-59](file://apps/web/src/tools/registry/tool-definition.ts#L1-L59)
- [tool.ts:1-13](file://apps/web/src/tools/tool.ts#L1-L13)
- [App.vue:1-52](file://apps/web/src/App.vue#L1-L52)
- [base.layout.vue:1-60](file://apps/web/src/layouts/base.layout.vue#L1-L60)
- [command-palette.store.ts:1-120](file://apps/web/src/modules/command-palette/command-palette.store.ts#L1-L120)
- [FavoriteButton.vue:1-38](file://apps/web/src/components/FavoriteButton.vue#L1-L38)
- [router.ts:1-84](file://apps/web/src/router.ts#L1-L84)

### 耦合性与内聚性
- `style.store.ts` 内聚度高，只关心样式相关状态，对外暴露最小接口。
- `tools.store.ts` 内聚度中等偏高，但依赖较多领域模块；不过它只做状态包装，复杂逻辑下沉到 `recent-tools.ts` 和 `registry.ts`。
- 组件与 store 的耦合较弱，主要通过 Pinia 访问状态和方法，没有直接操作浏览器存储。
- 路由守卫与 store 的耦合通过延迟导入降低模块加载时的循环依赖风险。

### 潜在循环依赖
- `router.ts` 通过动态导入 `tools.store.ts` 避免初始化阶段循环依赖。
- `tools.store.ts` 不反向依赖路由，而是通过路径字符串参与最近使用逻辑。
- 组件不直接依赖路由，而是通过 store 提供的工具路径或动作完成导航。

**章节来源**
- [router.ts:60-84](file://apps/web/src/router.ts#L60-L84)
- [tools.store.ts:1-96](file://apps/web/src/tools/tools.store.ts#L1-L96)
- [command-palette.store.ts:1-120](file://apps/web/src/modules/command-palette/command-palette.store.ts#L1-L120)

## 性能考量
- 计算属性缓存：`tools`、`toolsByCategory`、`favoriteTools`、`recentTools`、`registry`、`newTools` 都是 computed，避免重复计算。
- 路径优先持久化：收藏和最近使用只保存路径，不保存工具对象，减少序列化体积。
- 最近使用限制：通过 `RECENT_LIMIT` 限制最近路径数量，避免无限增长。
- 懒加载与延迟导入：
  - 路由守卫使用动态导入 `tools.store.ts`，避免应用启动时立即初始化 store。
  - 工具组件通常通过异步组件方式加载，减少首屏体积。
- 搜索与分类：
  - 分类分组使用 lodash，适合中等规模工具集合。
  - 命令面板使用模糊搜索组合式工具，对搜索结果进行分组和截断。
- 主题切换：
  - 主题状态变化是局部且轻量的，主要影响 Naive UI 主题与少量计算属性。

建议进一步优化：
- 如果工具数量显著增长，可对 `toolsByCategory` 的分组结果做更细粒度缓存。
- 对搜索索引考虑增量更新，只在工具注册表变化时重建。
- 对收藏与最近使用变更做批量提交，避免频繁写存储。
- 对大型工具组件继续采用路由级或页面级懒加载。

[本节为通用指导，不直接分析具体源码]

## 故障排查指南
常见问题与定位思路：
- 主题没有切换：
  - 检查命令面板是否调用 `styleStore.toggleDark()`。
  - 检查 `App.vue` 是否正确根据 `isDarkTheme` 选择 Naive UI 主题。
- 收藏按钮无效：
  - 检查 `FavoriteButton.vue` 是否正确调用 `isToolFavorite`、`addToolToFavorites`、`removeToolFromFavorites`。
  - 检查 `recent-tools.ts` 中的路径是否以 `/` 开头，避免非法路径进入收藏。
- 最近使用没有更新：
  - 检查路由守卫是否在工具页面跳转后调用 `recordRecentTool`。
  - 检查 `pushRecentPath` 是否返回合法路径数组。
- 注册表异常：
  - 检查 MVP 工具 id 与 route 是否与 `tool-definition.ts` 保持一致。
  - 检查 `assertMvpAntiDrift` 是否抛出错误，用于发现漂移。

**章节来源**
- [command-palette.store.ts:1-120](file://apps/web/src/modules/command-palette/command-palette.store.ts#L1-L120)
- [App.vue:1-52](file://apps/web/src/App.vue#L1-L52)
- [FavoriteButton.vue:1-38](file://apps/web/src/components/FavoriteButton.vue#L1-L38)
- [recent-tools.ts:1-35](file://apps/web/src/tools/recent-tools.ts#L1-L35)
- [router.ts:60-84](file://apps/web/src/router.ts#L60-L84)
- [adapter.ts:1-108](file://apps/web/src/tools/registry/adapter.ts#L1-L108)

## 结论
oh-my-tools 的 Pinia Store 架构围绕两个核心展开：
- 样式 Store 提供轻量、响应式的全局主题与布局状态。
- 工具 Store 提供工具元数据、分类、收藏、最近使用和注册表快照，并通过纯函数与适配器降低副作用和耦合。

该设计强调：
- 状态与业务逻辑分离
- 持久化数据最小化
- 测试优先于复杂 store 逻辑
- 通过注册表约束工具元数据稳定性

未来可在版本迁移、搜索索引增量更新、存储批量化等方面进一步增强健壮性和性能。

[本节为总结，不直接分析具体源码]

## 附录

### 关键数据结构摘要
- `Tool`：工具基本元数据，包含名称、路径、描述、关键词、组件工厂、图标、重定向、新工具标记和创建时间。
- `ToolCategory`：分类容器，包含分类名和组件列表。
- `ToolWithCategory`：带有分类名的工具。
- `ToolDefinition`：注册表条目，包含 id、名称、描述、关键词、分类、路由、运行时、权限、快速面板支持、剪贴板输入支持、重定向、推荐标记和搜索权重。
- `ToolRegistry`：注册表快照，包含全部条目、路由列表、搜索索引、快速面板候选、托盘候选以及按 id 和路由查找的 Map。

**章节来源**
- [tools.types.ts:1-20](file://apps/web/src/tools/tools.types.ts#L1-L20)
- [tool-definition.ts:1-59](file://apps/web/src/tools/registry/tool-definition.ts#L1-L59)
- [registry.ts:1-43](file://apps/web/src/tools/registry/registry.ts#L1-L43)