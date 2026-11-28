## 1. 采用的样式系统

`apps/web` 是仓库中唯一的前端 Web 应用，其视觉样式由三层组合而成：

- **原子化 CSS 引擎**：[UnoCSS](https://unocss.dev/)（`unocss.config.ts`），通过 `presetUno()`、`presetAttributify`、`presetTypography`、`presetScrollbar` 与 `transformerDirectives` / `transformerVariantGroup` 提供按需生成的原子类。
- **组件主题层**：[Naive UI](https://www.naiveui.com/)（`src/plugins/naive.plugin.ts` 中以 `create()` 实例化，并在 `main.ts` 中 `app.use(naive)` 注册），通过 `GlobalThemeOverrides` 覆盖默认主题。
- **全局样式变量**：`@vueuse/head` 注入 `<meta name="theme-color">`，配合 `style.store.ts` 中的 `useDark()` 控制 `<html>` 的 `data-theme="dark"`，实现明暗主题切换。

仓库中不存在任何 `.css` / `.scss` / `.less` 文件（Grep 搜索返回空结果），所有样式均通过 UnoCSS 原子类或 Naive UI 主题配置表达。`base.layout.vue` 中唯一的 `<style lang="less" scoped>` 块仅包含少量布局级样式，且被注释掉的 `::v-deep(.n-layout-scroll-container)` 表明项目有意避免直接侵入第三方组件 DOM。

## 2. 关键文件

| 路径 | 作用 |
|---|---|
| `apps/web/unocss.config.ts` | UnoCSS 预设、主题色 `primary: '#1ea54c'`、快捷键 `bg-surface` / `bg-background` / `divider` / `pretty-scrollbar` |
| `apps/web/src/themes.ts` | Naive UI 明/暗主题覆盖（`lightThemeOverrides`、`darkThemeOverrides`），统一菜单高度、卡片/表格颜色等 |
| `apps/web/src/stores/style.store.ts` | Pinia store 暴露 `isDarkTheme`、`toggleDark`、`isSmallScreen`、`isMenuCollapsed`，以 `700px` 为断点 |
| `apps/web/src/plugins/naive.plugin.ts` | Naive UI 单例创建入口 |
| `apps/web/src/main.ts` | 装配 Pinia、Router、i18n、Naive UI、Plausible、Shadow DOM；导入 `virtual:uno.css` |
| `apps/web/src/layouts/base.layout.vue` | 主布局，使用 UnoCSS 原子类（`flex`、`items-center`、`gap-2`）与自定义 `c-*` 组件 |

## 3. 架构与约定

- **设计令牌集中**：品牌主色 `#1ea54c` 同时出现在 UnoCSS `theme.colors.primary` 与 Naive UI dark theme 的 `common.primaryColor` 等处，形成跨引擎的单点来源。
- **短代码（shortcuts）代替手写样式**：背景、分割线、滚动条等常见模式以 UnoCSS shortcut 形式复用，如 `bg-surface`、`bg-background`、`divider`、`pretty-scrollbar`。
- **响应式策略**：不依赖媒体查询 CSS，而是通过 `useMediaQuery('(max-width: 700px)')` 将断点结果写入 Pinia state（`isSmallScreen`），模板侧用 `v-if` 切换导航结构（`base.layout.vue` 中 `v-if="!styleStore.isSmallScreen"` 的 locale-selector / NavbarButtons）。
- **组件库封装**：业务组件位于 `src/components/` 和 `src/ui/c-*`，对 Naive UI 进行二次封装（`c-button`、`c-link`、`c-tooltip`、`c-card`、`c-input-text`、`c-select`、`c-table`、`c-modal` 等），使上层页面只调用这些 `c-*` 组件而非直接使用 Naive UI 原生组件。
- **无传统 CSS 文件**：经 Grep 确认 `apps/web/src` 下没有 `.css` / `.scss` / `.less` / `.stylus` 文件，所有样式均以 UnoCSS 原子类注入，仅在极少数布局场景使用 `<style lang="less" scoped>` 包裹极少量补充样式。
- **主题持久化**：深色模式状态通过 `useStorage('isMenuCollapsed', ...)` 等同样的 `@vueuse/core` 存储机制保存，确保刷新后保持用户偏好。

## 4. 观察到的约定与约束

- **样式编写方式**：组件内样式优先使用 UnoCSS 原子类（如 `flex items-center justify-center gap-2`、`text-20px`、`ml-2`）；仅在确实需要复杂嵌套或动画时使用 `<style lang="less" scoped>`，且应尽量避免穿透第三方组件 DOM（参考 `base.layout.vue` 中被注释掉的 `::v-deep` 写法）。
- **主题色单一来源**：品牌绿色 `#1ea54c` 在 UnoCSS 与 Naive UI 两处同步声明，新增主题色时应同时更新 `unocss.config.ts` 与 `src/themes.ts`，以保持跨引擎一致。
- **断点常量**：移动端判断硬编码为 `700px`，定义于 `style.store.ts` 的 `useMediaQuery('(max-width: 700px)'` 中；新增响应式断点应沿用此模式并通过 Pinia 暴露给模板。
- **组件命名**：业务封装组件统一以 `c-` 前缀（如 `c-button`、`c-card`），区分底层 Naive UI 原语与上层业务组件。
- **暗黑模式开关**：通过 `useStyleStore().toggleDark()` 切换，模板中不应直接操作 `document.documentElement` 上的 data 属性。
- **无 Tailwind 混用**：项目选择 UnoCSS 作为 Tailwind 兼容替代品，未引入 Tailwind CSS；新增原子类应走 `unocss.config.ts` 的 shortcuts，而非新建 CSS 文件。