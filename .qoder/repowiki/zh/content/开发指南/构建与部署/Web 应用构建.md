# Web 应用构建

<cite>
**本文引用的文件**   
- [apps/web/package.json](file://apps/web/package.json)
- [apps/web/vite.config.ts](file://apps/web/vite.config.ts)
- [apps/web/unocss.config.ts](file://apps/web/unocss.config.ts)
- [apps/web/tsconfig.app.json](file://apps/web/tsconfig.app.json)
- [apps/web/tsconfig.json](file://apps/web/tsconfig.json)
- [apps/web/index.html](file://apps/web/index.html)
- [apps/web/src/main.ts](file://apps/web/src/main.ts)
- [apps/web/src/plugins/i18n.plugin.ts](file://apps/web/src/plugins/i18n.plugin.ts)
- [apps/web/src/router.ts](file://apps/web/src/router.ts)
- [apps/web/src/tools/index.ts](file://apps/web/src/tools/index.ts)
- [apps/web/locales/en.yml](file://apps/web/locales/en.yml)
- [apps/web/scripts/build-locales-files.mjs](file://apps/web/scripts/build-locales-files.mjs)
- [apps/web/netlify.toml](file://apps/web/netlify.toml)
- [apps/web/Dockerfile](file://apps/web/Dockerfile)
</cite>

## 目录

1. [引言](#引言)
2. [项目结构](#项目结构)
3. [核心组件](#核心组件)
4. [架构总览](#架构总览)
5. [详细组件分析](#详细组件分析)
6. [依赖关系分析](#依赖关系分析)
7. [性能优化策略](#性能优化策略)
8. [开发环境与生产环境差异](#开发环境与生产环境差异)
9. [常见问题排查](#常见问题排查)
10. [结论](#结论)

## 引言

本文聚焦 oh-my-tools 仓库中 `apps/web` 子项目的 Web 应用构建配置，目标是帮助开发者理解以下问题：

- 该 Vue 3 + TypeScript 项目如何基于 Vite 完成从源码到静态产物的构建。
- 代码分割、资源优化和缓存策略是如何通过插件与配置实现的。
- UnoCSS 样式系统如何参与构建流程。
- 国际化资源（YAML）如何被扫描、注入并最终打包进浏览器可加载的模块。
- 开发与生产构建的关键差异，包括热重载、调试支持和 PWA 缓存行为。
- 依赖预构建、Tree Shaking、懒加载等优化手段在项目中的体现与可扩展点。
- 模块解析失败、样式编译错误等常见构建问题的定位思路。

该项目本质是一个工具集合型前端应用，路由以“工具”为组织单位，同时包含页面、组件、状态管理、国际化、图标系统、UI 组件库和主题样式。Vite 是唯一的构建工具链入口，Vue、UnoCSS、i18n、PWA、Markdown、SVG 等资源均通过 Vite 插件在构建管线中集成。

## 项目结构

`apps/web` 是一个独立的 Vite + Vue 3 + TypeScript 前端工程，其关键目录如下：

| 路径 | 职责 |
|---|---|
| `src/main.ts` | 应用入口，创建 Vue 实例并注册插件、路由、状态管理、国际化、PWA 更新逻辑等。 |
| `src/App.vue` | 根组件（由入口挂载）。 |
| `src/router.ts` | Vue Router 路由表，动态生成工具路由，并对非首页页面启用按需加载。 |
| `src/tools/index.ts` | 工具注册中心，汇总所有工具元数据与分类。 |
| `src/pages/*` | 页面组件，如首页、仪表板、关于页、工作流页等。 |
| `src/components/*` | 通用 UI 组件。 |
| `src/ui/*` | 内部设计系统中的基础组件。 |
| `src/plugins/*` | 应用级插件，如 Naive UI、国际化、埋点等。 |
| `locales/*.yml` | 多语言文案，按语言文件和工具目录下的独立 locale 文件组织。 |
| `vite.config.ts` | Vite 主配置，聚合 Vue、UnoCSS、i18n、PWA、组件自动导入、图标、Markdown、SVG 等插件。 |
| `unocss.config.ts` | UnoCSS 预设、主题色、快捷类、指令与变体组合转换器。 |
| `tsconfig.app.json` | 应用 TypeScript 配置，定义模块目标、路径别名、类型声明等。 |
| `index.html` | HTML 模板，声明 `<div id="app">` 和入口脚本。 |
| `Dockerfile` | 使用 Node 构建静态资源，再由 Nginx 提供生产服务。 |
| `netlify.toml` | SPA 路由回退到 `index.html` 的重定向规则。 |

```mermaid
graph TB
    IndexHtml["index.html<br/>HTML 模板"] --> MainTs["src/main.ts<br/>应用入口"]
    MainTs --> AppVue["App.vue<br/>根组件"]
    MainTs --> Router["src/router.ts<br/>路由"]
    MainTs --> I18nPlugin["src/plugins/i18n.plugin.ts<br/>国际化插件"]
    MainTs --> UnoCss["virtual:uno.css<br/>UnoCSS 运行时样式"]
    Router --> ToolsIndex["src/tools/index.ts<br/>工具注册表"]
    Router --> Pages["src/pages/*<br/>页面组件"]
    ToolsIndex --> ToolModules["tools/*<br/>具体工具模块"]
    ViteConfig["vite.config.ts<br/>Vite 构建配置"] --> Plugins["Vue / UnoCSS / i18n / PWA / 组件自动导入 / 图标 / Markdown / SVG"]
```

**图表来源**   
- [apps/web/index.html:43-52](file://apps/web/index.html#L43-L52)
- [apps/web/src/main.ts:1-29](file://apps/web/src/main.ts#L1-L29)
- [apps/web/src/router.ts:1-84](file://apps/web/src/router.ts#L1-L84)
- [apps/web/src/tools/index.ts:1-202](file://apps/web/src/tools/index.ts#L1-L202)
- [apps/web/vite.config.ts:1-116](file://apps/web/vite.config.ts#L1-L116)

**章节来源**   
- [apps/web/index.html:1-52](file://apps/web/index.html#L1-L52)
- [apps/web/src/main.ts:1-29](file://apps/web/src/main.ts#L1-L29)
- [apps/web/vite.config.ts:1-116](file://apps/web/vite.config.ts#L1-L116)

## 核心组件

本节从构建视角梳理对 Web 构建影响最大的五个核心部分：Vite 主配置、Vue 应用入口、路由与懒加载、国际化插件、以及 UnoCSS 样式系统。

### Vite 主配置

`vite.config.ts` 是整个构建流程的核心控制文件。它负责：

1. 引入并注册构建插件：
   - `@intlify/unplugin-vue-i18n/vite`：处理 YAML 国际化资源。
   - `@vitejs/plugin-vue`：编译 `.vue` 单文件组件。
   - `@vitejs/plugin-vue-jsx`：支持 JSX。
   - `unocss/vite`：启用 UnoCSS。
   - `unplugin-auto-import/vite`：自动导入 Vue、VueUse、Naive UI API。
   - `unplugin-icons/vite`：按需加载图标。
   - `unplugin-vue-components/vite`：自动发现并注册 `src/` 下的组件。
   - `vite-plugin-pwa`：生成 Service Worker 与 PWA Manifest。
   - `vite-plugin-vue-markdown`：将 Markdown 作为模块处理。
   - `vite-svg-loader`：将 SVG 作为模块或字符串加载。

2. 设置应用基础路径、模块别名、常量替换。

3. 指定构建目标为现代 JavaScript。

4. 暴露测试排除规则，避免 E2E 测试文件进入单元测试执行范围。

**章节来源**   
- [apps/web/vite.config.ts:1-116](file://apps/web/vite.config.ts#L1-L116)

### Vue 应用入口

`src/main.ts` 是浏览器实际加载的应用启动脚本。它完成以下初始化：

- 调用 `registerSW()` 注册 PWA 自动更新。
- 创建 Vue 应用实例。
- 注册 Pinia 状态管理。
- 注册 `@vueuse/head` 用于文档头信息。
- 注册国际化插件。
- 注册路由。
- 注册 Naive UI、Plausible 埋点、Shadow DOM 插件。
- 挂载到 `#app`。

需要注意：入口直接导入 `virtual:uno.css`，这意味着 UnoCSS 生成的样式会被纳入首屏资源；而 PWA 的 Service Worker 是在 Vue 应用创建前注册的，有利于离线缓存和版本更新。

**章节来源**   
- [apps/web/src/main.ts:1-29](file://apps/web/src/main.ts#L1-L29)

### 路由与懒加载

`src/router.ts` 把“工具”从注册表转换为路由条目，并保留工具元数据。其中：

- `/` 指向首页。
- `/dashboard` 指向仪表板。
- `/about` 和 `/workflows` 使用动态 `import()` 实现路由级代码分割。
- 工具路由来自 `src/tools/index.ts` 的静态导出列表。
- 开发环境下会额外注入演示路由。
- 未知路径统一由 404 页面处理。
- 路由变更后记录最近使用的工具路径。

这种设计使核心页面保持较小体积，同时允许工具模块按需扩展。不过，由于工具路由本身是静态导入的，是否真正触发 Tree Shaking 取决于工具模块自身的导入方式。

**章节来源**   
- [apps/web/src/router.ts:1-84](file://apps/web/src/router.ts#L1-L84)

### 国际化插件

`src/plugins/i18n.plugin.ts` 使用 `vue-i18n` 创建 i18n 实例，并从 `@intlify/unplugin-vue-i18n/messages` 导入已处理的国际化消息。它还暴露一个 `translate` 辅助函数，用于在模板或脚本中以键名安全地获取翻译文本。

构建期由 `@intlify/unplugin-vue-i18n/vite` 插件扫描 `locales/**` 目录，将 YAML 转换为 JavaScript 对象并注入运行时。因此，开发者无需手动维护 JSON 映射，但必须保证语言文件命名与键结构一致。

**章节来源**   
- [apps/web/src/plugins/i18n.plugin.ts:1-21](file://apps/web/src/plugins/i18n.plugin.ts#L1-L21)
- [apps/web/vite.config.ts:16-32](file://apps/web/vite.config.ts#L16-L32)

### UnoCSS 样式系统

`unocss.config.ts` 定义了 UnoCSS 的构建行为：

- 使用原子化预设 `presetUno()`。
- 启用属性模式预设，忽略 `size` 属性以避免冲突。
- 启用排版预设。
- 启用滚动条美化预设。
- 启用指令转换器和变体组合转换器。
- 定义主题色和常用快捷类。

这些配置会在 Vite 构建时生成 CSS，并通过 `virtual:uno.css` 注入到应用中。

**章节来源**   
- [apps/web/unocss.config.ts:1-27](file://apps/web/unocss.config.ts#L1-L27)
- [apps/web/src/main.ts:10-10](file://apps/web/src/main.ts#L10-L10)

## 架构总览

下图展示从浏览器请求到构建产物输出的整体流程，重点标注 Vite、Vue、UnoCSS、i18n、PWA 之间的协作关系。

```mermaid
sequenceDiagram
    participant Browser as "浏览器"
    participant Html as "index.html"
    participant ViteDev as "Vite 开发服务器"
    participant Build as "Vite 构建管线"
    participant Vue as "Vue 插件"
    participant Uno as "UnoCSS 插件"
    participant I18n as "i18n 插件"
    participant Pwa as "PWA 插件"
    
    Browser->>Html: 请求页面
    Html->>Browser: 返回 HTML 与入口脚本
    Browser->>ViteDev: 请求 /src/main.ts
    ViteDev->>Build: 解析依赖
    Build->>I18n: 扫描 locales/**/*.yml
    I18n-->>Build: 注入 messages 模块
    Build->>Uno: 生成原子样式
    Uno-->>Build: virtual:uno.css
    Build->>Vue: 编译 .vue 组件
    Vue-->>Build: 输出模块图
    Build->>Pwa: 生成 Service Worker 与 Manifest
    Pwa-->>Build: 输出缓存策略文件
    Build-->>Browser: 返回打包后的 JS/CSS
```

**图表来源**   
- [apps/web/index.html:43-52](file://apps/web/index.html#L43-L52)
- [apps/web/vite.config.ts:1-116](file://apps/web/vite.config.ts#L1-L116)
- [apps/web/src/main.ts:1-29](file://apps/web/src/main.ts#L1-L29)

## 详细组件分析

### 构建入口与控制流

#### 应用启动序列

```mermaid
sequenceDiagram
    participant Browser as "浏览器"
    participant Entry as "src/main.ts"
    participant PwaReg as "virtual:pwa-register"
    participant VueApp as "Vue 应用"
    participant Store as "Pinia"
    participant Head as "@vueuse/head"
    participant I18n as "i18n 插件"
    participant Router as "路由"
    participant Naive as "Naive UI"
    participant Plausible as "埋点插件"
    participant Shadow as "Shadow DOM"
    
    Browser->>Entry: 加载入口脚本
    Entry->>PwaReg: registerSW()
    Entry->>VueApp: createApp(App)
    VueApp->>Store: use(createPinia())
    VueApp->>Head: use(createHead())
    VueApp->>I18n: use(i18nPlugin)
    VueApp->>Router: use(router)
    VueApp->>Naive: use(naive)
    VueApp->>Plausible: use(plausible)
    VueApp->>Shadow: use(shadow)
    VueApp->>Browser: mount("#app")
```

**图表来源**   
- [apps/web/src/main.ts:1-29](file://apps/web/src/main.ts#L1-L29)

#### 路由生成流程

```mermaid
flowchart TD
    Start(["读取工具注册表"]) --> MapTools["将工具转换为路由条目"]
    MapTools --> Redirects["生成重定向路由"]
    Redirects --> BaseRoutes["添加首页、仪表板、关于页、工作流页"]
    BaseRoutes --> LazyAbout["为 About 和 Workflows 启用动态导入"]
    LazyAbout --> DevRoutes{"是否为开发环境？"}
    DevRoutes -->|是| AddDemo["追加演示路由"]
    DevRoutes -->|否| SkipDemo["跳过演示路由"]
    AddDemo --> NotFound["添加 404 路由"]
    SkipDemo --> NotFound
    NotFound --> AfterEach["注册路由后置钩子"]
    AfterEach --> End(["导出路由实例"])
```

**图表来源**   
- [apps/web/src/router.ts:1-84](file://apps/web/src/router.ts#L1-L84)

**章节来源**   
- [apps/web/src/main.ts:1-29](file://apps/web/src/main.ts#L1-L29)
- [apps/web/src/router.ts:1-84](file://apps/web/src/router.ts#L1-L84)

### 国际化资源打包处理

国际化资源的构建过程如下：

1. 构建脚本可扫描 `locales/*.yml` 和 `src/tools/*/locales/*.yml`，为缺失的语言文件创建空文件，保证语言键一致性。
2. Vite 构建时，`@intlify/unplugin-vue-i18n/vite` 插件根据 `include` 规则扫描 `locales/**`。
3. 插件将 YAML 文件转换为 JavaScript 消息对象。
4. 应用通过 `@intlify/unplugin-vue-i18n/messages` 导入这些消息。
5. `createI18n` 使用这些消息初始化国际化实例。
6. 页面和组件通过 `$t` 或 `useI18n` 访问翻译内容。

```mermaid
flowchart TD
    YamlFiles["locales/*.yml<br/>src/tools/*/locales/*.yml"] --> BuildScript["build-locales-files.mjs<br/>补全缺失语言文件"]
    BuildScript --> ViteScan["vite.config.ts<br>i18n 插件扫描 locales"]
    ViteScan --> MessagesModule["@intlify/unplugin-vue-i18n/messages"]
    MessagesModule --> I18nPlugin["plugins/i18n.plugin.ts<br/>创建 i18n 实例"]
    I18nPlugin --> Components["页面与组件<br/>使用 $t 或 useI18n"]
```

**图表来源**   
- [apps/web/scripts/build-locales-files.mjs:1-61](file://apps/web/scripts/build-locales-files.mjs#L1-L61)
- [apps/web/vite.config.ts:16-32](file://apps/web/vite.config.ts#L16-L32)
- [apps/web/src/plugins/i18n.plugin.ts:1-21](file://apps/web/src/plugins/i18n.plugin.ts#L1-L21)

**章节来源**   
- [apps/web/scripts/build-locales-files.mjs:1-61](file://apps/web/scripts/build-locales-files.mjs#L1-L61)
- [apps/web/vite.config.ts:16-32](file://apps/web/vite.config.ts#L16-L32)
- [apps/web/src/plugins/i18n.plugin.ts:1-21](file://apps/web/src/plugins/i18n.plugin.ts#L1-L21)
- [apps/web/locales/en.yml:1-200](file://apps/web/locales/en.yml#L1-L200)

### UnoCSS 样式构建配置

UnoCSS 在本项目中承担原子化样式职责，其构建行为由 `unocss.config.ts` 决定：

| 配置项 | 作用 |
|---|---|
| `presetUno()` | 提供默认原子化 CSS 预设。 |
| `presetAttributify()` | 启用属性模式，减少模板类名数量。 |
| `presetTypography()` | 提供文章排版相关样式。 |
| `presetScrollbar()` | 提供滚动条美化能力。 |
| `transformerDirectives()` | 支持 `@apply`、`@screen` 等指令。 |
| `transformerVariantGroup()` | 支持 `hover:flex items-center` 这类变体组合语法。 |
| `theme.colors.primary` | 定义主题主色。 |
| `shortcuts` | 复用常用样式组合。 |

构建时，Vite 会将 UnoCSS 生成的样式注入到 `virtual:uno.css`，并在应用入口引入。

**章节来源**   
- [apps/web/unocss.config.ts:1-27](file://apps/web/unocss.config.ts#L1-L27)
- [apps/web/src/main.ts:10-10](file://apps/web/src/main.ts#L10-L10)

### PWA 与缓存策略

`vite.config.ts` 中使用 `vite-plugin-pwa` 的 `generateSW` 策略，这意味着 Service Worker 会在构建阶段自动生成。配置中包含：

- `registerType: 'autoUpdate'`：自动检测并更新 Service Worker。
- `manifest.name`：应用名称。
- `manifest.display: 'standalone'`：以独立应用形式运行。
- `manifest.start_url`：结合环境变量设置带 UTM 参数的起始地址。
- 多种尺寸的 favicon 和 Android 图标。
- 主题色与背景色。

应用入口通过 `registerSW()` 注册 Service Worker，使应用具备离线缓存和版本更新能力。

```mermaid
flowchart TD
    Build["Vite 构建"] --> GenerateSW["generateSW 生成 Service Worker"]
    GenerateSW --> Manifest["生成 PWA Manifest"]
    Manifest --> Register["registerSW() 注册更新"]
    Register --> Cache["浏览器缓存静态资源"]
    Cache --> Update["新版本可用时自动更新"]
```

**图表来源**   
- [apps/web/vite.config.ts:48-89](file://apps/web/vite.config.ts#L48-L89)
- [apps/web/src/main.ts:5-5](file://apps/web/src/main.ts#L5-L5)

**章节来源**   
- [apps/web/vite.config.ts:48-89](file://apps/web/vite.config.ts#L48-L89)
- [apps/web/src/main.ts:5-5](file://apps/web/src/main.ts#L5-L5)

## 依赖关系分析

下图展示构建层面对项目依赖的主要划分：

```mermaid
graph TB
    PackageJson["package.json<br/>依赖与脚本"] --> Vite["vite.config.ts<br/>构建配置"]
    PackageJson --> Scripts["scripts/*<br/>构建脚本"]
    Vite --> Vue["@vitejs/plugin-vue"]
    Vite --> Jsx["@vitejs/plugin-vue-jsx"]
    Vite --> Uno["unocss/vite"]
    Vite --> AutoImport["unplugin-auto-import/vite"]
    Vite --> Icons["unplugin-icons/vite"]
    Vite --> Components["unplugin-vue-components/vite"]
    Vite --> I18n["@intlify/unplugin-vue-i18n/vite"]
    Vite --> Pwa["vite-plugin-pwa"]
    Vite --> Markdown["vite-plugin-vue-markdown"]
    Vite --> Svg["vite-svg-loader"]
    Tsconfig["tsconfig.app.json<br/>TypeScript 配置"] --> Build["vue-tsc / vite build"]
    Dockerfile["Dockerfile<br/>容器构建"] --> Dist["dist 静态产物"]
```

**图表来源**   
- [apps/web/package.json:1-157](file://apps/web/package.json#L1-L157)
- [apps/web/vite.config.ts:1-116](file://apps/web/vite.config.ts#L1-L116)
- [apps/web/tsconfig.app.json:1-20](file://apps/web/tsconfig.app.json#L1-L20)
- [apps/web/Dockerfile:1-17](file://apps/web/Dockerfile#L1-L17)

**章节来源**   
- [apps/web/package.json:1-157](file://apps/web/package.json#L1-L157)
- [apps/web/vite.config.ts:1-116](file://apps/web/vite.config.ts#L1-L116)
- [apps/web/tsconfig.app.json:1-20](file://apps/web/tsconfig.app.json#L1-L20)
- [apps/web/Dockerfile:1-17](file://apps/web/Dockerfile#L1-L17)

## 性能优化策略

### 代码分割

当前项目的代码分割主要体现在以下层面：

| 优化点 | 现状 | 说明 |
|---|---|---|
| 路由级代码分割 | `/about`、`/workflows` 使用动态 `import()` | 首次加载只包含首页和必要路由。 |
| 工具路由 | 工具列表静态导入 | 是否被拆分取决于工具模块自身是否使用动态导入。 |
| 组件自动导入 | 使用 `unplugin-vue-components` | 仅自动注册组件，不等同于代码分割。 |
| 图标 | 使用 `unplugin-icons` | 可按需引入图标，有助于减小体积。 |
| Markdown | 使用 `vite-plugin-vue-markdown` | Markdown 作为模块处理，可配合动态导入。 |

如果希望进一步减少首屏体积，可以考虑：

- 将大型工具组件改为动态 `import()`。
- 将重型第三方库（如编辑器、PDF 工具）延迟加载。
- 对工具路由也采用异步工厂函数。

**章节来源**   
- [apps/web/src/router.ts:14-35](file://apps/web/src/router.ts#L14-L35)
- [apps/web/src/tools/index.ts:1-202](file://apps/web/src/tools/index.ts#L1-L202)
- [apps/web/vite.config.ts:33-47](file://apps/web/vite.config.ts#L33-L47)

### 依赖预构建

Vite 默认会对依赖进行预构建，将其转换为 ES 模块以提升开发服务器启动速度和 HMR 效率。本项目没有禁用该行为，也没有显式配置 `optimizeDeps`，因此依赖预构建由 Vite 默认策略处理。

对于大型依赖，如果出现冷启动慢的问题，可以：

- 在 `vite.config.ts` 中显式配置 `optimizeDeps.include`。
- 排除不需要预构建的静态资源包。
- 锁定 pnpm 依赖树，避免 CI 与本地预构建缓存不一致。

**章节来源**   
- [apps/web/package.json:20-37](file://apps/web/package.json#L20-L37)
- [apps/web/vite.config.ts:1-116](file://apps/web/vite.config.ts#L1-L116)

### Tree Shaking

Vite 基于 Rollup 进行 Tree Shaking。项目中可能受益于 Tree Shaking 的部分包括：

- Vue 运行时默认支持摇树。
- `unplugin-auto-import` 只引入使用的 API。
- `unplugin-icons` 可按需加载图标。
- `naive-ui` 若通过自动导入使用，可裁剪未用组件。
- 第三方库是否被摇树取决于其是否提供 ESM 入口和纯函数接口。

需要注意：

- 大量全局样式、大对象、动态 `require` 可能阻止 Tree Shaking。
- `lodash` 这类传统 CommonJS 库需要谨慎使用，建议改用模块化替代方案。
- 工具注册表集中导入可能导致整个工具模块被保留。

**章节来源**   
- [apps/web/package.json:38-157](file://apps/web/package.json#L38-L157)
- [apps/web/src/tools/index.ts:1-202](file://apps/web/src/tools/index.ts#L1-L202)

### 懒加载配置

项目中已有的懒加载实践包括：

- 路由级懒加载：`/about`、`/workflows`。
- 工具存储延迟加载：路由后置钩子中动态导入 `tools.store`，避免循环依赖和早期初始化成本。
- 组件级懒加载：可通过 `defineAsyncComponent` 或动态 `import()` 对重型组件进行延迟加载。

推荐继续推进的懒加载策略：

- 将编辑器、PDF 工具、二维码生成器等重型功能模块延迟加载。
- 对工具详情页使用异步组件。
- 对仪表盘中的统计数据和外部资源使用条件加载。

**章节来源**   
- [apps/web/src/router.ts:18-35](file://apps/web/src/router.ts#L18-L35)
- [apps/web/src/router.ts:55-66](file://apps/web/src/router.ts#L55-L66)

### 资源优化

当前项目的资源优化体现在：

- SVG 通过 `vite-svg-loader` 处理。
- Markdown 通过 `vite-plugin-vue-markdown` 处理。
- 图标通过 `unplugin-icons` 按需加载。
- PWA 通过 Service Worker 缓存静态资源。
- 构建目标设置为现代 JavaScript。

可选增强：

- 为图片资源添加压缩插件。
- 为字体资源添加专用 loader。
- 配置 CDN 或文件名哈希策略（Vite 默认已开启哈希）。
- 在部署层启用 Gzip/Brotli。

**章节来源**   
- [apps/web/vite.config.ts:33-116](file://apps/web/vite.config.ts#L33-L116)
- [apps/web/index.html:1-52](file://apps/web/index.html#L1-L52)

## 开发环境与生产环境差异

| 维度 | 开发环境 | 生产环境 |
|---|---|---|
| 启动命令 | `pnpm dev` | `pnpm build` |
| 类型检查 | 构建前先执行 `vue-tsc --noEmit` | 构建前先执行 `vue-tsc --noEmit` |
| 内存限制 | 无特殊设置 | `NODE_OPTIONS=--max_old_space_size=4096` |
| 热重载 | Vite 开发服务器提供 HMR | 不适用 |
| 调试支持 | 源码映射通常启用 | 可配置是否保留 source map |
| 代码压缩 | 关闭 | 启用 |
| 资源优化 | 最小化 | 启用 |
| PWA | 可启用但通常不影响开发体验 | 生成 Service Worker 和 Manifest |
| 演示路由 | 根据 `config.app.env === 'development'` 注入 | 不包含 |
| 预览 | `pnpm preview` 提供本地预览 | 由 Nginx 或托管平台提供 |

构建脚本 `build` 先执行 TypeScript 类型检查，再执行 Vite 构建，确保类型错误不会进入最终产物。预览脚本则基于 `vite preview` 并提供固定端口。

**章节来源**   
- [apps/web/package.json:20-37](file://apps/web/package.json#L20-L37)
- [apps/web/src/router.ts:31-35](file://apps/web/src/router.ts#L31-L35)

## 常见问题排查

### 模块解析失败

**现象**  
Vite 报错无法解析某个模块，尤其是 `@/*` 别名或 TypeScript 类型声明。

**排查要点**

1. 确认 `vite.config.ts` 中已配置 `@` 别名为 `./src`。
2. 确认 `tsconfig.app.json` 中 `paths["@/*"]` 指向 `./src/*`。
3. 检查导入路径大小写是否正确。
4. 如果使用 `.vue`、`.md`、`.json` 等后缀，确认对应的 Vite 插件已启用。
5. 检查 `node_modules` 是否完整安装，特别是 pnpm workspace 模式下是否存在链接问题。

**章节来源**   
- [apps/web/vite.config.ts:91-103](file://apps/web/vite.config.ts#L91-L103)
- [apps/web/tsconfig.app.json:1-20](file://apps/web/tsconfig.app.json#L1-L20)

### 样式编译错误

**现象**  
UnoCSS 类名不生效、指令报错或主题变量不可用。

**排查要点**

1. 确认 `unocss.config.ts` 已正确导出默认配置。
2. 确认 `vite.config.ts` 中启用了 `Unocss()` 插件。
3. 确认入口文件引入了 `virtual:uno.css`。
4. 检查是否使用了预设未提供的类名或指令。
5. 检查是否误用了 SCSS/Less 语法，而 UnoCSS 默认生成原生 CSS。
6. 若使用属性模式，确认属性名未被 `ignoreAttributes` 排除。

**章节来源**   
- [apps/web/unocss.config.ts:1-27](file://apps/web/unocss.config.ts#L1-L27)
- [apps/web/vite.config.ts:78-80](file://apps/web/vite.config.ts#L78-L80)
- [apps/web/src/main.ts:10-10](file://apps/web/src/main.ts#L10-L10)

### 国际化键不存在或翻译为空

**现象**  
界面显示原始 key，或新增语言后部分文案缺失。

**排查要点**

1. 确认 `vite.config.ts` 中 `@intlify/unplugin-vue-i18n/vite` 的 `include` 指向 `locales/**`。
2. 确认语言文件位于 `locales/*.yml` 或 `src/tools/*/locales/*.yml`。
3. 使用 `build-locales-files.mjs` 生成缺失的语言文件，保证键结构对齐。
4. 检查 YAML 缩进是否符合规范。
5. 检查 `i18n.plugin.ts` 是否成功注入 `messages`。
6. 清理 Vite 缓存后重新构建，避免旧的消息对象被缓存。

**章节来源**   
- [apps/web/vite.config.ts:16-32](file://apps/web/vite.config.ts#L16-L32)
- [apps/web/scripts/build-locales-files.mjs:1-61](file://apps/web/scripts/build-locales-files.mjs#L1-L61)
- [apps/web/src/plugins/i18n.plugin.ts:1-21](file://apps/web/src/plugins/i18n.plugin.ts#L1-L21)

### PWA 不更新或服务 Worker 异常

**现象**  
发布新版本后，用户仍看到旧版本页面。

**排查要点**

1. 确认 `vite-plugin-pwa` 使用 `generateSW` 策略。
2. 确认 `registerSW()` 在应用入口处调用。
3. 确认部署服务器正确返回 Service Worker 文件。
4. 检查浏览器开发者工具的 Application 面板中 Service Worker 状态。
5. 确认部署平台未对 `*.js` 或 manifest 做不当缓存。
6. 如果是 Netlify 等 SPA 部署平台，确认 `netlify.toml` 已将全部路由回退到 `index.html`。

**章节来源**   
- [apps/web/vite.config.ts:48-89](file://apps/web/vite.config.ts#L48-L89)
- [apps/web/src/main.ts:5-5](file://apps/web/src/main.ts#L5-L5)
- [apps/web/netlify.toml:1-4](file://apps/web/netlify.toml#L1-L4)

### 构建内存不足

**现象**  
生产构建过程中进程崩溃或报堆内存不足。

**排查要点**

1. 构建脚本已设置 `NODE_OPTIONS=--max_old_space_size=4096`。
2. 如果仍不足，可临时提高该值。
3. 检查是否引入了超大依赖或大体积资源。
4. 检查是否有重复依赖导致依赖树膨胀。
5. 在 CI 环境中增加可用内存。

**章节来源**   
- [apps/web/package.json:20-27](file://apps/web/package.json#L20-L27)

### 容器构建失败

**现象**  
Docker 构建阶段安装依赖或执行 `pnpm build` 失败。

**排查要点**

1. 确认基础镜像使用 `node:lts-alpine`。
2. 确认 `pnpm-lock.yaml` 存在且与本地一致。
3. 确认构建阶段先安装依赖再复制源码。
4. 确认 `dist` 目录复制到 Nginx 静态目录。
5. 确认 Nginx 配置文件存在并正确指向 `index.html`。
6. 检查 `.dockerignore` 是否排除了不必要的大目录。

**章节来源**   
- [apps/web/Dockerfile:1-17](file://apps/web/Dockerfile#L1-L17)
- [apps/web/.dockerignore:1-5](file://apps/web/.dockerignore#L1-L5)

## 结论

oh-my-tools 的 Web 应用构建体系以 Vite 为核心，围绕 Vue 3、TypeScript、UnoCSS、国际化、PWA 和工具生态插件形成清晰的构建管线。项目在路由级懒加载、Service Worker 缓存、原子化样式和自动化组件导入方面已有良好基础；在重型工具模块的动态加载、依赖预构建调优、Tree Shaking 强化和部署层缓存策略方面仍有优化空间。

对于后续改进，建议优先关注：

1. 将重型工具模块改为异步加载，降低首屏体积。
2. 明确依赖预构建策略，提升冷启动速度。
3. 审查工具注册表的静态导入是否阻碍了 Tree Shaking。
4. 完善国际化缺失文件的自动化校验流程。
5. 在生产构建中显式配置 Source Map 策略，便于线上问题定位。
6. 在部署层统一启用压缩、缓存失效和 SPA 路由回退。