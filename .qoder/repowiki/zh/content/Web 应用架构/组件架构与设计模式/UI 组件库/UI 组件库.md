# UI 组件库

<cite>
**本文引用的文件**
- [apps/web/src/ui/c-button/c-button.vue](file://apps/web/src/ui/c-button/c-button.vue)
- [apps/web/src/ui/c-button/c-button.theme.ts](file://apps/web/src/ui/c-button/c-button.theme.ts)
- [apps/web/src/ui/c-input-text/c-input-text.vue](file://apps/web/src/ui/c-input-text/c-input-text.vue)
- [apps/web/src/ui/c-input-text/c-input-text.theme.ts](file://apps/web/src/ui/c-input-text/c-input-text.theme.ts)
- [apps/web/src/ui/c-card/c-card.vue](file://apps/web/src/ui/c-card/c-card.vue)
- [apps/web/src/ui/c-card/c-card.theme.ts](file://apps/web/src/ui/c-card/c-card.theme.ts)
- [apps/web/src/ui/c-modal/c-modal.vue](file://apps/web/src/ui/c-modal/c-modal.vue)
- [apps/web/src/ui/c-modal/c-modal.theme.ts](file://apps/web/src/ui/c-modal/c-modal.theme.ts)
- [apps/web/src/ui/theme/theme.models.ts](file://apps/web/src/ui/theme/theme.models.ts)
- [apps/web/src/ui/theme/themes.ts](file://apps/web/src/ui/theme/themes.ts)
- [apps/web/src/ui/color/color.models.ts](file://apps/web/src/ui/color/color.models.ts)
- [apps/web/src/themes.ts](file://apps/web/src/themes.ts)
- [apps/web/package.json](file://apps/web/package.json)
- [apps/web/playwright.config.ts](file://apps/web/playwright.config.ts)
- [apps/web/src/ui/c-input-text/c-input-text.test.ts](file://apps/web/src/ui/c-input-text/c-input-text.test.ts)
- [apps/web/src/ui/demo/demo-home.page.vue](file://apps/web/src/ui/demo/demo-home.page.vue)
- [apps/web/src/ui/demo/demo-wrapper.vue](file://apps/web/src/ui/demo/demo-wrapper.vue)
</cite>

## 目录
1. [简介](#简介)
2. [项目结构](#项目结构)
3. [核心组件](#核心组件)
4. [架构总览](#架构总览)
5. [组件详细分析](#组件详细分析)
6. [依赖关系分析](#依赖关系分析)
7. [主题系统与设计令牌](#主题系统与设计令牌)
8. [可访问性与键盘导航](#可访问性与键盘导航)
9. [响应式与跨浏览器兼容](#响应式与跨浏览器兼容)
10. [测试策略](#测试策略)
11. [使用指南与最佳实践](#使用指南与最佳实践)
12. [性能优化建议](#性能优化建议)
13. [故障排查](#故障排查)
14. [结论](#结论)

## 简介
本文件为 oh-my-tools 的自定义 UI 组件库文档，聚焦 c- 前缀组件体系。该组件库基于 Vue 3、Naive UI、UnoCSS 和 Less 构建，采用“每个组件独立主题”的设计模式，通过统一的 `defineThemes` 工具导出 `useTheme`，并在组件中结合应用级主题完成样式渲染。本文档将解释 c-button、c-input-text、c-card、c-modal 等核心组件的职责、API、事件、插槽、样式定制方式，并说明主题机制、可访问性、响应式与兼容性处理、测试方案以及开发最佳实践。

## 项目结构
组件位于 `apps/web/src/ui` 下，每个 c- 组件通常包含：
- 组件实现 `.vue`
- 可选的主题定义 `.theme.ts`
- 可选的演示页面 `.demo.vue`
- 可选的类型定义 `.types.ts`
- 可选的单元测试 `.test.ts`

此外，`ui/theme` 提供统一的主题基础设施，`ui/color` 提供颜色计算工具，根级 `themes.ts` 覆盖 Naive UI 全局主题。

```mermaid
graph TB
  subgraph "UI 组件层"
    CButton["c-button"]
    CInputText["c-input-text"]
    CCard["c-card"]
    CModal["c-modal"]
  end

  subgraph "主题基础设施"
    ThemeModels["theme.models.ts<br/>defineThemes / useTheme"]
    AppThemes["theme/themes.ts<br/>应用色板"]
    ColorModels["color.models.ts<br/>颜色计算"]
  end

  subgraph "应用级配置"
    WebThemes["apps/web/src/themes.ts<br/>Naive UI 全局覆盖"]
  end

  CButton --> ThemeModels
  CInputText --> ThemeModels
  CCard --> ThemeModels
  CModal --> ThemeModels

  CButton --> AppThemes
  CModal --> AppThemes

  ThemeModels --> AppThemes
  CButton --> ColorModels
  WebThemes --> AppThemes
```

图表来源
- [apps/web/src/ui/c-button/c-button.vue:1-120](file://apps/web/src/ui/c-button/c-button.vue#L1-L120)
- [apps/web/src/ui/c-input-text/c-input-text.vue:1-341](file://apps/web/src/ui/c-input-text/c-input-text.vue#L1-L341)
- [apps/web/src/ui/c-card/c-card.vue:1-35](file://apps/web/src/ui/c-card/c-card.vue#L1-L35)
- [apps/web/src/ui/c-modal/c-modal.vue:1-76](file://apps/web/src/ui/c-modal/c-modal.vue#L1-L76)
- [apps/web/src/ui/theme/theme.models.ts:1-13](file://apps/web/src/ui/theme/theme.models.ts#L1-L13)
- [apps/web/src/ui/theme/themes.ts:1-76](file://apps/web/src/ui/theme/themes.ts#L1-L76)
- [apps/web/src/ui/color/color.models.ts:1-33](file://apps/web/src/ui/color/color.models.ts#L1-L33)
- [apps/web/src/themes.ts:1-54](file://apps/web/src/themes.ts#L1-L54)

章节来源
- [apps/web/package.json:1-157](file://apps/web/package.json#L1-L157)

## 核心组件
本节概述 c- 前缀组件的设计理念和命名规范：
- 命名规范：所有自定义组件以 `c-` 前缀命名，如 c-button、c-input-text、c-card、c-modal。这有助于与应用内其他业务组件或第三方组件进行清晰区分。
- 设计原则：
  - 组件职责单一，仅负责展示与基础交互。
  - 每个组件拥有独立的主题文件（`.theme.ts`），通过 `defineThemes` 暴露 `useTheme`。
  - 组件样式使用 Less + UnoCSS，并通过 `v-bind('...')` 绑定主题变量。
  - 组件对外暴露 props、events、slots，并提供类型安全定义。
  - 组件尽量复用应用色板 `appThemes`，保证整体视觉一致性。

关键入口与用法：
- 按钮 c-button：用于触发操作，支持多种类型、变体、尺寸，支持链接与路由跳转。
- 文本输入 c-input-text：封装原生 input/textarea，支持多行、自动高度、密码显示切换、验证反馈、标签布局、前后缀插槽。
- 卡片 c-card：容器型组件，承载标题与内容区域。
- 模态框 c-modal：遮罩与容器，支持受控 open、点击外部关闭、居中布局。

章节来源
- [apps/web/src/ui/c-button/c-button.vue:1-120](file://apps/web/src/ui/c-button/c-button.vue#L1-L120)
- [apps/web/src/ui/c-input-text/c-input-text.vue:1-341](file://apps/web/src/ui/c-input-text/c-input-text.vue#L1-L341)
- [apps/web/src/ui/c-card/c-card.vue:1-35](file://apps/web/src/ui/c-card/c-card.vue#L1-L35)
- [apps/web/src/ui/c-modal/c-modal.vue:1-76](file://apps/web/src/ui/c-modal/c-modal.vue#L1-L76)

## 架构总览
组件库采用分层架构：
- 组件层：各 c-* 组件实现具体交互与展示逻辑。
- 主题层：每个组件通过 `.theme.ts` 声明自己的主题；应用级主题在 `ui/theme/themes.ts` 定义；根级 `apps/web/src/themes.ts` 覆盖 Naive UI 全局主题。
- 工具层：`ui/color/color.models.ts` 提供 lighten/darken/setOpacity 等颜色计算函数。
- 运行时：通过 Pinia store 管理当前主题模式（浅色/深色），组件通过 `useTheme` 订阅并响应主题变化。

```mermaid
sequenceDiagram
  participant Dev as "开发者"
  participant Comp as "c- 组件"
  participant ThemeUse as "useTheme()"
  participant Store as "Pinia style.store"
  participant AppTheme as "应用色板"
  participant Style as "Less/CSS v-bind"

  Dev->>Comp: 传入 props/events/slots
  Comp->>ThemeUse: 调用 useTheme()
  ThemeUse->>Store: 读取 isDarkTheme
  Store-->>ThemeUse: 返回 light/dark
  ThemeUse-->>Comp: 返回对应主题对象
  Comp->>Style: 用 v-bind 绑定主题值
  Style-->>Dev: 渲染最终界面
```

图表来源
- [apps/web/src/ui/theme/theme.models.ts:1-13](file://apps/web/src/ui/theme/theme.models.ts#L1-L13)
- [apps/web/src/ui/theme/themes.ts:1-76](file://apps/web/src/ui/theme/themes.ts#L1-L76)
- [apps/web/src/ui/c-button/c-button.vue:1-120](file://apps/web/src/ui/c-button/c-button.vue#L1-L120)

## 组件详细分析

### c-button
c-button 是一个多功能按钮组件，能够根据 props 动态选择渲染为 `<a>`、`<router-link>` 或 `<button>`，并根据变体和类型应用不同主题。

- Props
  - type：default | primary | warning | error
  - variant：basic | text
  - disabled：boolean
  - round：boolean
  - circle：boolean
  - href：string | undefined
  - to：RouteLocationRaw | undefined
  - size：small | medium | large

- Events
  - click：当按钮未被禁用时触发

- Slots
  - 默认插槽：用于放置按钮内容

- 行为与实现要点
  - 根据 href/to 决定渲染标签。
  - 禁用状态下阻止点击事件冒泡。
  - 通过 useTheme 获取组件主题，按 variant/type/size 组合样式。
  - 焦点状态使用应用主色描边。

```mermaid
flowchart TD
  Start(["点击"]) --> CheckDisabled{"是否禁用?"}
  CheckDisabled -->|是| Stop["不触发事件"]
  CheckDisabled -->|否| EmitClick["发射 click 事件"]
  EmitClick --> End(["结束"])
```

图表来源
- [apps/web/src/ui/c-button/c-button.vue:1-120](file://apps/web/src/ui/c-button/c-button.vue#L1-L120)

#### c-button API 参考
- 基本用法：传入文本作为默认插槽内容。
- 链接按钮：设置 href 或 to。
- 路由按钮：设置 to。
- 形状与尺寸：使用 round/circle 和 size。
- 语义类型：使用 type 表示 default/primary/warning/error。
- 变体风格：basic（带背景）或 text（透明背景）。

章节来源
- [apps/web/src/ui/c-button/c-button.vue:1-120](file://apps/web/src/ui/c-button/c-button.vue#L1-L120)
- [apps/web/src/ui/c-button/c-button.theme.ts:1-105](file://apps/web/src/ui/c-button/c-button.theme.ts#L1-L105)

### c-input-text
c-input-text 是封装了原生 input/textarea 的高级输入组件，支持单行和多行输入、自动高度、密码可见性切换、验证反馈、标签位置与宽度控制、前后缀插槽等。

- Props（节选）
  - value：string
  - id：string（默认自动生成）
  - placeholder：string
  - label：string
  - readonly/disabled：boolean
  - validationRules：验证规则数组
  - validationWatch：监听源
  - validation：自定义验证包装器
  - labelPosition：top | left
  - labelWidth：string
  - labelAlign：left | right
  - clearable：boolean
  - testId：string
  - autocapitalize/autocomplete/autocorrect/spellcheck：字符串或布尔值
  - rawText：boolean（影响自动填充、拼写检查等）
  - type：text | password
  - multiline：boolean
  - rows：number | string
  - autosize：boolean
  - autofocus：boolean
  - monospace：boolean

- Events
  - update:value：双向绑定

- Slots
  - prefix：输入前缀
  - suffix：输入后缀

- 方法与暴露
  - focus()
  - blur()
  - inputWrapperRef：DOM 引用

- 行为与实现要点
  - 使用 useVModel 实现 v-model 双向绑定。
  - 使用 useValidation 或自定义 validation 包装器进行校验。
  - 多行模式下支持自动调整高度。
  - 密码类型下支持显隐切换。
  - 错误状态时边框和反馈文字使用应用错误色。
  - 支持原生属性透传，便于无障碍与浏览器行为。

```mermaid
flowchart TD
  Input["用户输入"] --> UpdateValue["更新 value"]
  UpdateValue --> Validate["运行验证规则"]
  Validate --> IsValid{"是否有效?"}
  IsValid -->|否| ShowFeedback["显示错误反馈"]
  IsValid -->|是| HideFeedback["隐藏错误反馈"]
  ShowFeedback --> Render["渲染错误样式"]
  HideFeedback --> Render
```

图表来源
- [apps/web/src/ui/c-input-text/c-input-text.vue:1-341](file://apps/web/src/ui/c-input-text/c-input-text.vue#L1-L341)

#### c-input-text API 参考
- 基本用法：绑定 value 与 update:value。
- 多行输入：设置 multiline 与 rows。
- 自动高度：设置 autosize。
- 密码输入：type=password，配合显示切换。
- 标签布局：labelPosition=labelWidth=labelAlign。
- 验证：validationRules 或 validation。
- 前后缀：prefix/suffix 插槽。
- 自动化选项：rawText 控制浏览器自动补全、拼写检查等。

章节来源
- [apps/web/src/ui/c-input-text/c-input-text.vue:1-341](file://apps/web/src/ui/c-input-text/c-input-text.vue#L1-L341)
- [apps/web/src/ui/c-input-text/c-input-text.theme.ts:1-20](file://apps/web/src/ui/c-input-text/c-input-text.theme.ts#L1-L20)

### c-card
c-card 是简单的容器组件，提供可选标题和通用背景/边框样式。

- Props
  - title：string

- Slots
  - 默认插槽：承载内容

- 样式特性
  - 背景色与边框色由组件主题提供。
  - 标题具有固定字号与底部间距。

章节来源
- [apps/web/src/ui/c-card/c-card.vue:1-35](file://apps/web/src/ui/c-card/c-card.vue#L1-L35)
- [apps/web/src/ui/c-card/c-card.theme.ts:1-12](file://apps/web/src/ui/c-card/c-card.theme.ts#L1-L12)

### c-modal
c-modal 提供遮罩与内容容器，支持受控 open、点击外部关闭、居中对齐。

- Props
  - open：boolean（受控）
  - centered：boolean

- Events
  - update:open：受控模式下的打开/关闭事件

- 方法（通过 defineExpose）
  - close()
  - open()
  - toggle()
  - isOpen：当前打开状态

- 行为与实现要点
  - 使用 onClickOutside 监听遮罩外部点击并关闭。
  - 过渡动画使用 Vue transition。
  - 容器背景色来自组件主题。

```mermaid
sequenceDiagram
  participant Parent as "父组件"
  participant Modal as "c-modal"
  participant Overlay as "遮罩层"
  participant Container as "内容容器"

  Parent->>Modal: 设置 open=true
  Modal->>Overlay: 显示遮罩
  Overlay->>Container: 渲染内容
  User->>Overlay: 点击外部
  Overlay->>Modal: 触发 close()
  Modal-->>Parent: 发射 update:open=false
```

图表来源
- [apps/web/src/ui/c-modal/c-modal.vue:1-76](file://apps/web/src/ui/c-modal/c-modal.vue#L1-L76)

章节来源
- [apps/web/src/ui/c-modal/c-modal.vue:1-76](file://apps/web/src/ui/c-modal/c-modal.vue#L1-L76)
- [apps/web/src/ui/c-modal/c-modal.theme.ts:1-11](file://apps/web/src/ui/c-modal/c-modal.theme.ts#L1-L11)

## 依赖关系分析
- 组件对主题的依赖：
  - c-button：使用 useTheme 获取组件主题，并使用 appTheme.primary.color 作为焦点边框。
  - c-input-text：使用 useTheme 获取组件主题，并使用 appTheme 中的 text 与 error 色彩。
  - c-card：使用 useTheme 获取背景与边框色。
  - c-modal：使用 useTheme 获取容器背景。

- 主题基础设施依赖：
  - theme.models.ts：定义 defineThemes，封装 light/dark 主题选择逻辑。
  - theme/themes.ts：定义应用色板，供组件主题引用。
  - color.models.ts：提供 lighten/darken/setOpacity，被 c-button 主题使用。

- 应用级主题覆盖：
  - apps/web/src/themes.ts：覆盖 Naive UI 的全局主题，包括菜单、布局、通知、表格等。

```mermaid
graph LR
  CB["c-button"] --> CT["c-button.theme.ts"]
  CIT["c-input-text"] --> CITheme["c-input-text.theme.ts"]
  CC["c-card"] --> CCTheme["c-card.theme.ts"]
  CM["c-modal"] --> CMTheme["c-modal.theme.ts"]

  CT --> AM["appThemes"]
  CMTheme --> AM
  CITheme --> TM["theme.models.ts"]
  CCTheme --> TM
  CMTheme --> TM

  TM --> AT["theme/themes.ts"]
  CT --> CM["color.models.ts"]
  AT --> NUI["Naive UI 全局主题"]
```

图表来源
- [apps/web/src/ui/c-button/c-button.theme.ts:1-105](file://apps/web/src/ui/c-button/c-button.theme.ts#L1-L105)
- [apps/web/src/ui/c-input-text/c-input-text.theme.ts:1-20](file://apps/web/src/ui/c-input-text/c-input-text.theme.ts#L1-L20)
- [apps/web/src/ui/c-card/c-card.theme.ts:1-12](file://apps/web/src/ui/c-card/c-card.theme.ts#L1-L12)
- [apps/web/src/ui/c-modal/c-modal.theme.ts:1-11](file://apps/web/src/ui/c-modal/c-modal.theme.ts#L1-L11)
- [apps/web/src/ui/theme/theme.models.ts:1-13](file://apps/web/src/ui/theme/theme.models.ts#L1-L13)
- [apps/web/src/ui/theme/themes.ts:1-76](file://apps/web/src/ui/theme/themes.ts#L1-L76)
- [apps/web/src/ui/color/color.models.ts:1-33](file://apps/web/src/ui/color/color.models.ts#L1-L33)
- [apps/web/src/themes.ts:1-54](file://apps/web/src/themes.ts#L1-L54)

章节来源
- [apps/web/src/ui/c-button/c-button.vue:1-120](file://apps/web/src/ui/c-button/c-button.vue#L1-L120)
- [apps/web/src/ui/c-input-text/c-input-text.vue:1-341](file://apps/web/src/ui/c-input-text/c-input-text.vue#L1-L341)
- [apps/web/src/ui/c-card/c-card.vue:1-35](file://apps/web/src/ui/c-card/c-card.vue#L1-L35)
- [apps/web/src/ui/c-modal/c-modal.vue:1-76](file://apps/web/src/ui/c-modal/c-modal.vue#L1-L76)

## 主题系统与设计令牌
主题系统分为三层：
1. 应用级色板（App Themes）
   - 位置：apps/web/src/ui/theme/themes.ts
   - 内容：light/dark 两套色板，包含 background、text、default、primary、warning、success、error 等。
   - 作用：为组件主题提供基础色彩令牌。

2. 组件级主题（Component Themes）
   - 位置：各组件的 .theme.ts
   - 内容：组件特定的尺寸、背景、边框、焦点、悬停、按下等样式令牌。
   - 作用：通过 defineThemes 暴露 useTheme，组件内部通过 v-bind 绑定这些令牌。

3. 应用级全局覆盖（Global Overrides）
   - 位置：apps/web/src/themes.ts
   - 内容：覆盖 Naive UI 的 Menu、Layout、AutoComplete、Notification、Card、Table 等组件主题。
   - 作用：保证内置组件与自定义组件在视觉上保持一致。

设计令牌示例：
- c-button 的尺寸令牌 small/medium/large，包含 width 与 fontSize。
- c-button 的变体令牌 basic/text，再细分为 default/primary/warning/error。
- c-input-text 的背景、边框与焦点背景令牌。
- c-card 的背景与边框令牌。
- c-modal 的背景令牌。

章节来源
- [apps/web/src/ui/theme/theme.models.ts:1-13](file://apps/web/src/ui/theme/theme.models.ts#L1-L13)
- [apps/web/src/ui/theme/themes.ts:1-76](file://apps/web/src/ui/theme/themes.ts#L1-L76)
- [apps/web/src/ui/c-button/c-button.theme.ts:1-105](file://apps/web/src/ui/c-button/c-button.theme.ts#L1-L105)
- [apps/web/src/ui/c-input-text/c-input-text.theme.ts:1-20](file://apps/web/src/ui/c-input-text/c-input-text.theme.ts#L1-L20)
- [apps/web/src/ui/c-card/c-card.theme.ts:1-12](file://apps/web/src/ui/c-card/c-card.theme.ts#L1-L12)
- [apps/web/src/ui/c-modal/c-modal.theme.ts:1-11](file://apps/web/src/ui/c-modal/c-modal.theme.ts#L1-L11)
- [apps/web/src/themes.ts:1-54](file://apps/web/src/themes.ts#L1-L54)

## 可访问性与键盘导航
可访问性现状与建议：
- c-button
  - 语义化标签：根据 href/to 渲染 a/router-link/button，有利于屏幕阅读器识别。
  - 焦点状态：使用 outline 描边，颜色来自应用主色，利于键盘导航感知。
  - 禁用状态：通过 disabled 属性与 CSS opacity/cursor 表达禁用。
  - 建议：若需严格 ARIA，可为非 button 元素添加 role="button" 与 tabindex="0"，并确保键盘 Enter/Space 触发点击。

- c-input-text
  - 标签关联：通过 for/id 建立 label 与输入控件关联。
  - 原生属性透传：autocapitalize/autocomplete/autocorrect/spellcheck 等。
  - 错误反馈：无效时显示 .feedback 文本，使用应用错误色。
  - 建议：为错误输入添加 aria-invalid="true" 与 aria-describedby 指向反馈元素。

- c-modal
  - 遮罩与容器：使用 Vue transition 控制显示。
  - 点击外部关闭：提升易用性。
  - 建议：增加焦点陷阱、Esc 关闭、aria-modal="true"、role="dialog" 与标题 aria-labelledby。

- 屏幕阅读器兼容性
  - 组件未直接引入 ARIA 描述或焦点管理库，建议后续增强。
  - 表单元素应确保可聚焦、可操作、有明确标签与错误提示。

章节来源
- [apps/web/src/ui/c-button/c-button.vue:1-120](file://apps/web/src/ui/c-button/c-button.vue#L1-L120)
- [apps/web/src/ui/c-input-text/c-input-text.vue:1-341](file://apps/web/src/ui/c-input-text/c-input-text.vue#L1-L341)
- [apps/web/src/ui/c-modal/c-modal.vue:1-76](file://apps/web/src/ui/c-modal/c-modal.vue#L1-L76)

## 响应式与跨浏览器兼容
- 响应式设计
  - UnoCSS 原子类：组件广泛使用 UnoCSS 的 grid、flex、gap、width、padding 等原子类，便于快速布局。
  - 容器自适应：c-modal 使用 max-w-xl 与 w-full 适配不同视口。
  - 多行输入：c-input-text 的多行模式支持垂直 resize，同时 autosize 模式动态调整高度。

- 跨浏览器兼容
  - 原生输入属性：autocapitalize/autocomplete/autocorrect/spellcheck 在不同浏览器支持度存在差异，组件允许按需透传。
  - 阴影与过渡：使用 box-shadow 与 transition 时，避免过度复杂效果，已在组件中保持简洁。
  - 预览与 E2E：Playwright 配置针对 Chromium/Firefox/Safari 三端执行 E2E 测试，确保跨浏览器一致性。

章节来源
- [apps/web/src/ui/c-input-text/c-input-text.vue:1-341](file://apps/web/src/ui/c-input-text/c-input-text.vue#L1-L341)
- [apps/web/src/ui/c-modal/c-modal.vue:1-76](file://apps/web/src/ui/c-modal/c-modal.vue#L1-L76)
- [apps/web/playwright.config.ts:1-65](file://apps/web/playwright.config.ts#L1-L65)

## 测试策略
- 单元测试
  - 框架：Vitest + jsdom。
  - 用例范围：渲染、props 透传、事件发射、禁用状态、验证反馈、testId 注入等。
  - 示例：c-input-text 的单元测试覆盖了标签、占位符、值、ID、update:value、disabled、验证反馈、testId 等场景。

- 端到端测试
  - 框架：Playwright。
  - 配置：并行执行、CI 重试、trace 收集、locale/timezone 固定。
  - 目标：覆盖主要浏览器（Chromium/Firefox/Safari），支持本地预览服务启动。

- 视觉回归测试
  - 当前仓库未提供专门的视觉回归测试脚本，但可通过 Playwright 截图对比扩展。
  - 建议：为关键组件（c-button、c-input-text、c-modal）创建基准截图，并在主题切换时分别生成快照。

章节来源
- [apps/web/src/ui/c-input-text/c-input-text.test.ts:1-160](file://apps/web/src/ui/c-input-text/c-input-text.test.ts#L1-L160)
- [apps/web/playwright.config.ts:1-65](file://apps/web/playwright.config.ts#L1-L65)
- [apps/web/package.json:1-157](file://apps/web/package.json#L1-L157)

## 使用指南与最佳实践

### 初学者使用指南
- 使用 c-button
  - 基本按钮：传入默认插槽文本。
  - 链接按钮：设置 href。
  - 路由按钮：设置 to。
  - 禁用与形状：disabled、round、circle。
  - 类型与变体：type（default/primary/warning/error）、variant（basic/text）。
  - 尺寸：size（small/medium/large）。

- 使用 c-input-text
  - 双向绑定：v-model:value。
  - 多行输入：multiline 与 rows。
  - 自动高度：autosize。
  - 密码输入：type=password，并可结合显示切换。
  - 标签布局：labelPosition、labelWidth、labelAlign。
  - 验证：validationRules 或 validation。
  - 前后缀：prefix/suffix 插槽。

- 使用 c-card
  - 标题：title。
  - 内容：默认插槽。

- 使用 c-modal
  - 受控显示：v-model:open。
  - 居中：centered。
  - 方法：通过 ref 调用 open/close/toggle。

章节来源
- [apps/web/src/ui/c-button/c-button.vue:1-120](file://apps/web/src/ui/c-button/c-button.vue#L1-L120)
- [apps/web/src/ui/c-input-text/c-input-text.vue:1-341](file://apps/web/src/ui/c-input-text/c-input-text.vue#L1-L341)
- [apps/web/src/ui/c-card/c-card.vue:1-35](file://apps/web/src/ui/c-card/c-card.vue#L1-L35)
- [apps/web/src/ui/c-modal/c-modal.vue:1-76](file://apps/web/src/ui/c-modal/c-modal.vue#L1-L76)

### 高级开发者最佳实践
- 组件设计
  - 保持 props 最小化且语义清晰，必要时提供组合插槽（prefix/suffix）。
  - 使用 withDefaults 与 defineProps 提供类型安全的默认值。
  - 使用 defineEmits 与 useVModel 实现受控与双向绑定。
  - 使用 defineExpose 暴露必要方法与 DOM 引用。

- 主题定制
  - 为每个组件创建 .theme.ts，使用 defineThemes 导出 useTheme。
  - 使用 appThemes 中的语义化颜色令牌，避免硬编码颜色。
  - 使用 color.models.ts 的 lighten/darken 派生悬停/按下态颜色。

- 样式编写
  - 使用 Less 与 UnoCSS 原子类混合，减少重复代码。
  - 使用 v-bind('theme.xxx') 绑定主题变量，确保亮/暗主题无缝切换。
  - 避免过度嵌套，保持选择器可读性。

- 可访问性
  - 为表单元素提供明确的 label 与 id。
  - 为错误状态提供 aria-invalid 与 aria-describedby。
  - 为模态框提供焦点管理与 Esc 关闭。

- 测试
  - 为关键交互编写单元测试，覆盖 props、events、验证与错误反馈。
  - 为关键路径编写 E2E 测试，覆盖多浏览器环境。
  - 逐步引入视觉回归测试，防止主题变更导致的样式漂移。

章节来源
- [apps/web/src/ui/c-button/c-button.vue:1-120](file://apps/web/src/ui/c-button/c-button.vue#L1-L120)
- [apps/web/src/ui/c-input-text/c-input-text.vue:1-341](file://apps/web/src/ui/c-input-text/c-input-text.vue#L1-L341)
- [apps/web/src/ui/c-modal/c-modal.vue:1-76](file://apps/web/src/ui/c-modal/c-modal.vue#L1-L76)
- [apps/web/src/ui/theme/theme.models.ts:1-13](file://apps/web/src/ui/theme/theme.models.ts#L1-L13)
- [apps/web/src/ui/color/color.models.ts:1-33](file://apps/web/src/ui/color/color.models.ts#L1-L33)
- [apps/web/src/ui/c-input-text/c-input-text.test.ts:1-160](file://apps/web/src/ui/c-input-text/c-input-text.test.ts#L1-L160)

## 性能优化建议
- 主题计算
  - useTheme 返回 computed，仅在主题切换时重新计算，开销极低。
  - 避免在模板中进行复杂计算，优先使用 computed 或预计算数据。

- 渲染优化
  - 使用 v-if/v-show 控制条件渲染，避免不必要的 DOM 节点。
  - 对于大列表，考虑虚拟滚动（当前组件库未涉及，可在业务层实现）。

- 样式优化
  - 使用 UnoCSS 原子类减少自定义 CSS 体积。
  - 使用 v-bind 绑定主题变量，避免重复样式定义。

- 输入优化
  - c-input-text 的多行自动高度使用 nextTick 与 scrollHeight，避免频繁重排。
  - 谨慎使用 autofocus，在移动端可能触发键盘遮挡。

[本节为一般性指导，不涉及具体文件分析]

## 故障排查
- 主题不生效
  - 确认组件是否正确导入 useTheme 并从 .theme.ts 导出。
  - 确认应用级主题已正确定义并被 Pinia store 管理。
  - 检查 Naive UI 全局覆盖是否冲突。

- 输入验证不显示
  - 检查 validationRules 或 validation 是否正确传入。
  - 确认 isValid 为 false 时 .feedback 元素是否存在。
  - 检查错误色是否与 appTheme.error.color 一致。

- 模态框无法关闭
  - 检查 open 是否为受控模式，父组件是否正确监听 update:open。
  - 检查点击外部逻辑是否被自定义样式或 z-index 覆盖。

- 按钮点击无响应
  - 检查 disabled 属性是否被设置为 true。
  - 检查 href/to 是否正确设置，导致渲染为 a/router-link。

章节来源
- [apps/web/src/ui/c-input-text/c-input-text.vue:1-341](file://apps/web/src/ui/c-input-text/c-input-text.vue#L1-L341)
- [apps/web/src/ui/c-modal/c-modal.vue:1-76](file://apps/web/src/ui/c-modal/c-modal.vue#L1-L76)
- [apps/web/src/ui/c-button/c-button.vue:1-120](file://apps/web/src/ui/c-button/c-button.vue#L1-L120)
- [apps/web/src/themes.ts:1-54](file://apps/web/src/themes.ts#L1-L54)

## 结论
oh-my-tools 的 c- 前缀组件库通过统一的主题基础设施、清晰的组件职责划分与良好的可测试性，为应用提供了稳定且可扩展的 UI 基础能力。建议在后续迭代中进一步增强可访问性（ARIA、焦点管理）、补充视觉回归测试，并持续完善组件文档与示例页面，以提升开发者体验与产品质量。