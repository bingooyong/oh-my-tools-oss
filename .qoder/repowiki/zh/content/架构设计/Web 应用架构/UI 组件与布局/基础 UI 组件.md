# 基础 UI 组件

<cite>
**本文引用的文件**   
- [c-button.vue](file://apps/web/src/ui/c-button/c-button.vue)
- [c-button.theme.ts](file://apps/web/src/ui/c-button/c-button.theme.ts)
- [c-button.demo.vue](file://apps/web/src/ui/c-button/c-button.demo.vue)
- [c-input-text.vue](file://apps/web/src/ui/c-input-text/c-input-text.vue)
- [c-input-text.theme.ts](file://apps/web/src/ui/c-input-text/c-input-text.theme.ts)
- [c-input-text.test.ts](file://apps/web/src/ui/c-input-text/c-input-text.test.ts)
- [c-input-text.demo.vue](file://apps/web/src/ui/c-input-text/c-input-text.demo.vue)
- [c-select.vue](file://apps/web/src/ui/c-select/c-select.vue)
- [c-select.types.ts](file://apps/web/src/ui/c-select/c-select.types.ts)
- [c-select.theme.ts](file://apps/web/src/ui/c-select/c-select.theme.ts)
- [c-select.demo.vue](file://apps/web/src/ui/c-select/c-select.demo.vue)
- [c-card.vue](file://apps/web/src/ui/c-card/c-card.vue)
- [c-card.theme.ts](file://apps/web/src/ui/c-card/c-card.theme.ts)
- [c-card.demo.vue](file://apps/web/src/ui/c-card/c-card.demo.vue)
- [c-modal.vue](file://apps/web/src/ui/c-modal/c-modal.vue)
- [c-modal.theme.ts](file://apps/web/src/ui/c-modal/c-modal.theme.ts)
- [c-modal.demo.vue](file://apps/web/src/ui/c-modal/c-modal.demo.vue)
- [c-table.vue](file://apps/web/src/ui/c-table/c-table.vue)
- [c-table.types.ts](file://apps/web/src/ui/c-table/c-table.types.ts)
- [c-table.demo.vue](file://apps/web/src/ui/c-table/c-table.demo.vue)
- [c-alert.vue](file://apps/web/src/ui/c-alert/c-alert.vue)
- [c-alert.theme.ts](file://apps/web/src/ui/c-alert/c-alert.theme.ts)
- [c-alert.demo.vue](file://apps/web/src/ui/c-alert/c-alert.demo.vue)
</cite>

## 目录
1. [引言](#引言)
2. [项目结构](#项目结构)
3. [核心组件总览](#核心组件总览)
4. [架构概览](#架构概览)
5. [组件详细分析](#组件详细分析)
6. [依赖关系分析](#依赖关系分析)
7. [性能与可访问性](#性能与可访问性)
8. [测试策略](#测试策略)
9. [故障排查](#故障排查)
10. [结论](#结论)

## 引言
本文件面向 oh-my-tools 前端 Web 应用中的基础 UI 组件系统，重点覆盖 c-button、c-input-text、c-select、c-card、c-modal、c-table、c-alert 等组件。文档从设计模式、Props 接口、事件、插槽、样式主题、组合方式、状态管理、错误处理、可访问性、测试与性能优化等方面展开，帮助开发者快速理解并正确使用这些组件。

## 项目结构
基础 UI 组件位于 `apps/web/src/ui` 目录下，每个组件通常由以下文件组成：
- 组件实现 `.vue` 文件
- 主题配置 `*.theme.ts`
- 类型定义 `*.types.ts`（部分组件）
- 演示示例 `*.demo.vue`
- 单元测试 `*.test.ts`（部分组件）

```mermaid
graph TB
  subgraph "UI 基础组件"
    btn["c-button"]
    input["c-input-text"]
    select["c-select"]
    card["c-card"]
    modal["c-modal"]
    table["c-table"]
    alert["c-alert"]
  end

  subgraph "共享能力"
    theme["主题系统<br/>useTheme / defineThemes"]
    appTheme["应用主题<br/>useAppTheme"]
    label["c-label 标签包装"]
    validation["useValidation 校验"]
    fuzzy["fuzzySearch 模糊搜索"]
  end

  btn --> theme
  input --> theme
  input --> validation
  select --> theme
  select --> label
  select --> fuzzy
  card --> theme
  modal --> theme
  table -.-> label
  alert --> theme
```

**图示来源**
- [c-button.vue:1-120](file://apps/web/src/ui/c-button/c-button.vue#L1-L120)
- [c-input-text.vue:1-200](file://apps/web/src/ui/c-input-text/c-input-text.vue#L1-L200)
- [c-select.vue:1-200](file://apps/web/src/ui/c-select/c-select.vue#L1-L200)
- [c-card.vue:1-35](file://apps/web/src/ui/c-card/c-card.vue#L1-L35)
- [c-modal.vue:1-76](file://apps/web/src/ui/c-modal/c-modal.vue#L1-L76)
- [c-table.vue:1-65](file://apps/web/src/ui/c-table/c-table.vue#L1-L65)
- [c-alert.vue:1-38](file://apps/web/src/ui/c-alert/c-alert.vue#L1-L38)

**章节来源**
- [c-button.vue:1-120](file://apps/web/src/ui/c-button/c-button.vue#L1-L120)
- [c-input-text.vue:1-200](file://apps/web/src/ui/c-input-text/c-input-text.vue#L1-L200)
- [c-select.vue:1-200](file://apps/web/src/ui/c-select/c-select.vue#L1-L200)
- [c-card.vue:1-35](file://apps/web/src/ui/c-card/c-card.vue#L1-L35)
- [c-modal.vue:1-76](file://apps/web/src/ui/c-modal/c-modal.vue#L1-L76)
- [c-table.vue:1-65](file://apps/web/src/ui/c-table/c-table.vue#L1-L65)
- [c-alert.vue:1-38](file://apps/web/src/ui/c-alert/c-alert.vue#L1-L38)

## 核心组件总览
| 组件 | 主要职责 | 关键特性 |
|---|---|---|
| c-button | 可点击的按钮元素 | 多变体、尺寸、圆角/圆形、链接或路由导航、禁用态、焦点样式 |
| c-input-text | 文本输入控件 | 单行/多行、密码显示切换、自动调整高度、清除按钮、表单校验、聚焦控制 |
| c-select | 下拉选择控件 | 支持字符串或对象选项、模糊搜索、键盘导航、自定义展示内容、标签包装 |
| c-card | 卡片容器 | 可选标题、统一背景与边框、主题适配 |
| c-modal | 模态对话框 | v-model 双向绑定、点击遮罩关闭、透传属性、居中布局 |
| c-table | 数据表格 | 多种表头配置、列插槽定制、无障碍标签、滚动容器 |
| c-alert | 提示告警 | 警告/错误两种类型、图标与配色、标题和内容区域 |

**章节来源**
- [c-button.vue:1-120](file://apps/web/src/ui/c-button/c-button.vue#L1-L120)
- [c-input-text.vue:1-200](file://apps/web/src/ui/c-input-text/c-input-text.vue#L1-L200)
- [c-select.vue:1-200](file://apps/web/src/ui/c-select/c-select.vue#L1-L200)
- [c-card.vue:1-35](file://apps/web/src/ui/c-card/c-card.vue#L1-L35)
- [c-modal.vue:1-76](file://apps/web/src/ui/c-modal/c-modal.vue#L1-L76)
- [c-table.vue:1-65](file://apps/web/src/ui/c-table/c-table.vue#L1-L65)
- [c-alert.vue:1-38](file://apps/web/src/ui/c-alert/c-alert.vue#L1-L38)

## 架构概览
组件系统采用“薄视图 + 主题配置 + 共享能力”的模式：
- 组件负责最小化的渲染逻辑、事件分发与状态协调。
- 主题通过 `defineThemes` 暴露 `useTheme`，组件按变体/尺寸映射到颜色、字号、间距等视觉值。
- 共享能力包括应用主题、表单校验、模糊搜索、标签包装等。

```mermaid
flowchart TD
  Start(["组件使用方"]) --> View["组件视图层<br/>c-button / c-input-text / ..."]
  View --> Theme["主题系统<br/>useTheme()"]
  View --> Shared["共享能力<br/>useAppTheme / useValidation / fuzzySearch"]
  Theme --> AppTheme["应用主题色板"]
  Shared --> Validation["表单校验结果"]
  Shared --> Search["搜索结果"]
  View --> Output["DOM 输出与事件"]
```

**图示来源**
- [c-button.theme.ts:1-105](file://apps/web/src/ui/c-button/c-button.theme.ts#L1-L105)
- [c-input-text.vue:1-200](file://apps/web/src/ui/c-input-text/c-input-text.vue#L1-L200)
- [c-select.vue:1-200](file://apps/web/src/ui/c-select/c-select.vue#L1-L200)

**章节来源**
- [c-button.theme.ts:1-105](file://apps/web/src/ui/c-button/c-button.theme.ts#L1-L105)
- [c-input-text.vue:1-200](file://apps/web/src/ui/c-input-text/c-input-text.vue#L1-L200)
- [c-select.vue:1-200](file://apps/web/src/ui/c-select/c-select.vue#L1-L200)

## 组件详细分析

### c-button：通用按钮
c-button 是基础交互入口，支持多种变体和尺寸，并可作为链接或路由导航按钮。

#### Props 接口
| 名称 | 类型 | 默认值 | 说明 |
|---|---|---:|---|
| type | `'default' \| 'primary' \| 'warning' \| 'error'` | `'default'` | 语义化颜色类型 |
| variant | `'basic' \| 'text'` | `'basic'` | 外观变体，基础填充或纯文字 |
| disabled | `boolean` | `false` | 是否禁用 |
| round | `boolean` | `false` | 圆角胶囊形状 |
| circle | `boolean` | `false` | 圆形按钮 |
| href | `string \| undefined` | `undefined` | 原生链接地址 |
| to | `RouteLocationRaw \| undefined` | `undefined` | Vue Router 路由目标 |
| size | `'small' \| 'medium' \| 'large'` | `'medium'` | 尺寸 |

#### 事件
- `click`: 当未禁用时触发，回调参数为原始鼠标事件。

#### 插槽
- 默认插槽：用于按钮内容，支持文本、图标或其他组件。

#### 渲染行为
- 根据 `href` 和 `to` 动态选择渲染为 `<a>`、`router-link` 或 `<button>`。
- 通过主题系统计算字体大小、宽高与颜色。
- 支持 hover、active、focus、disabled 状态样式。

#### 可访问性与键盘交互
- 以原生 button 为基础时具备默认键盘行为；作为 router-link 或 a 时保持链接语义。
- focus 时显示应用主色调轮廓线。

```mermaid
flowchart TD
  Click["用户点击"] --> CheckDisabled{"是否禁用"}
  CheckDisabled -->|是| Ignore["忽略点击"]
  CheckDisabled -->|否| EmitClick["触发 click 事件"]
  Render["渲染标签选择"] --> IsHref{"是否有 href"}
  IsHref -->|是| TagA["渲染 <a>"]
  IsHref -->|否| IsTo{"是否有 to"}
  IsTo -->|是| TagLink["渲染 router-link"]
  IsTo -->|否| TagButton["渲染 <button>"]
```

**图示来源**
- [c-button.vue:1-120](file://apps/web/src/ui/c-button/c-button.vue#L1-L120)

**章节来源**
- [c-button.vue:1-120](file://apps/web/src/ui/c-button/c-button.vue#L1-L120)
- [c-button.theme.ts:1-105](file://apps/web/src/ui/c-button/c-button.theme.ts#L1-L105)
- [c-button.demo.vue:1-50](file://apps/web/src/ui/c-button/c-button.demo.vue#L1-L50)

### c-input-text：文本输入框
c-input-text 提供单行与多行输入、密码显示切换、自动高度、清除功能与表单校验。

#### Props 接口
| 名称 | 类型 | 默认值 | 说明 |
|---|---|---:|---|
| value | `string` | `''` | 输入值，支持 v-model |
| id | `string` | 随机生成 | 输入框 ID |
| placeholder | `string` | `'Input text'` | 占位文本 |
| label | `string \| undefined` | `undefined` | 标签文本 |
| readonly | `boolean` | `false` | 只读 |
| disabled | `boolean` | `false` | 禁用 |
| validationRules | `UseValidationRule<string>[]` | `[]` | 校验规则数组 |
| validationWatch | `Ref<unknown>[]` | `undefined` | 额外监听源 |
| validation | `ReturnType<typeof useValidation>` | `undefined` | 外部校验实例 |
| labelPosition | `'top' \| 'left'` | `'top'` | 标签位置 |
| labelWidth | `string` | `'auto'` | 标签宽度 |
| labelAlign | `'left' \| 'right'` | `'left'` | 标签对齐 |
| clearable | `boolean` | `false` | 显示清除按钮 |
| testId | `string \| undefined` | `undefined` | 测试用 data-test-id |
| autocapitalize | `string` | 受 rawText 影响 | 自动大写 |
| autocomplete | `string` | 受 rawText 影响 | 自动完成 |
| autocorrect | `string` | 受 rawText 影响 | 自动更正 |
| spellcheck | `boolean \| 'true' \| 'false'` | 受 rawText 影响 | 拼写检查 |
| rawText | `boolean` | `false` | 原始文本模式，关闭浏览器增强输入 |
| type | `'text' \| 'password'` | `'text'` | 输入类型 |
| multiline | `boolean` | `false` | 多行文本域 |
| rows | `number \| string` | `3` | 多行初始行数 |
| autosize | `boolean` | `false` | 自动调整高度 |
| autofocus | `boolean` | `false` | 自动聚焦 |
| monospace | `boolean` | `false` | 等宽字体 |

#### 事件
- `update:value`: 输入变化时发出，配合 v-model 更新父组件值。

#### 插槽
- `prefix`: 在输入前插入内容，例如图标或附加按钮。

#### 方法与暴露
- `focus()`：聚焦输入框或文本域。
- `blur()`：失焦输入框或文本域。
- `inputWrapperRef`：获取外层容器引用，便于定位与测量。

#### 校验与反馈
- 内置基于 `useValidation` 的校验机制，支持 rules 与 watch。
- 校验失败时显示反馈信息，成功时隐藏。
- 可通过外部传入 `validation` 实例复用校验状态。

#### 自动高度
- 当启用 `multiline` 且 `autosize` 时，根据 textarea 的 scrollHeight 动态设置外层容器高度。

```mermaid
sequenceDiagram
  participant User as "用户"
  participant Input as "c-input-text"
  participant Validation as "useValidation"
  participant Parent as "父组件"

  User->>Input: 输入字符
  Input->>Input: 更新内部 value
  Input->>Validation: 执行校验规则
  Validation-->>Input: 返回 isValid / message
  Input-->>Parent: emit update:value(value)
  Note over Input,Validation: 校验失败显示反馈，成功则隐藏
```

**图示来源**
- [c-input-text.vue:1-200](file://apps/web/src/ui/c-input-text/c-input-text.vue#L1-L200)

**章节来源**
- [c-input-text.vue:1-200](file://apps/web/src/ui/c-input-text/c-input-text.vue#L1-L200)
- [c-input-text.theme.ts:1-20](file://apps/web/src/ui/c-input-text/c-input-text.theme.ts#L1-L20)
- [c-input-text.test.ts:1-160](file://apps/web/src/ui/c-input-text/c-input-text.test.ts#L1-L160)
- [c-input-text.demo.vue:1-79](file://apps/web/src/ui/c-input-text/c-input-text.demo.vue#L1-L79)

### c-select：下拉选择
c-select 是一个泛型下拉选择组件，支持字符串数组与结构化选项对象，并提供模糊搜索与键盘导航。

#### Props 接口
| 名称 | 类型 | 默认值 | 说明 |
|---|---|---:|---|
| options | `readonly CSelectOption<T>[] \| readonly string[]` | `[]` | 选项列表 |
| value | `T` | `undefined` | 当前选中值，支持 v-model |
| placeholder | `string \| undefined` | `undefined` | 空选时的占位文本 |
| size | `'small' \| 'medium' \| 'large'` | `'medium'` | 尺寸 |
| searchable | `boolean` | `false` | 是否开启搜索 |

同时继承 c-label 的标签相关 props，如 label、labelPosition、labelWidth、labelAlign。

#### 事件
- `update:value`: 选中项变化时发出。

#### 插槽
- `displayed-value`: 自定义已选项的展示内容，支持图标或富文本。
- `empty`: 自定义无匹配结果时的内容。

#### 选项格式
- 字符串数组会被转换为 `{ label: 字符串, value: 字符串 }`。
- 也可传入结构化对象 `CSelectOption<Value>`，其中 `Value` 可为任意类型。

#### 交互与键盘
- 支持 Enter 打开/确认选择，方向键移动焦点。
- 搜索时重置焦点索引。
- 点击外部区域或按 Escape 关闭下拉。

```mermaid
classDiagram
  class CSelect {
    +options
    +value
    +placeholder
    +size
    +searchable
    +emit("update:value")
    +slot("displayed-value")
    +slot("empty")
  }
  class CSelectOption {
    +label
    +value
  }
  CSelect --> CSelectOption : "使用"
```

**图示来源**
- [c-select.vue:1-200](file://apps/web/src/ui/c-select/c-select.vue#L1-L200)
- [c-select.types.ts:1-4](file://apps/web/src/ui/c-select/c-select.types.ts#L1-L4)

**章节来源**
- [c-select.vue:1-200](file://apps/web/src/ui/c-select/c-select.vue#L1-L200)
- [c-select.types.ts:1-4](file://apps/web/src/ui/c-select/c-select.types.ts#L1-L4)
- [c-select.theme.ts:1-60](file://apps/web/src/ui/c-select/c-select.theme.ts#L1-L60)
- [c-select.demo.vue:1-52](file://apps/web/src/ui/c-select/c-select.demo.vue#L1-L52)

### c-card：卡片容器
c-card 是最轻量的内容容器，提供统一背景、边框与标题展示。

#### Props 接口
| 名称 | 类型 | 默认值 | 说明 |
|---|---|---:|---|
| title | `string \| undefined` | `undefined` | 卡片标题 |

#### 插槽
- 默认插槽：承载卡片内容。

**章节来源**
- [c-card.vue:1-35](file://apps/web/src/ui/c-card/c-card.vue#L1-L35)
- [c-card.theme.ts:1-12](file://apps/web/src/ui/c-card/c-card.theme.ts#L1-L12)
- [c-card.demo.vue:1-11](file://apps/web/src/ui/c-card/c-card.demo.vue#L1-L11)

### c-modal：模态对话框
c-modal 提供模态窗口能力，支持 v-model 控制显隐、点击遮罩关闭、居中布局与属性透传。

#### Props 接口
| 名称 | 类型 | 默认值 | 说明 |
|---|---|---:|---|
| open | `boolean` | `false` | 是否打开，支持 v-model:open |
| centered | `boolean` | `true` | 是否垂直居中 |

#### 暴露方法
- `close()`：关闭模态。
- `open()`：打开模态。
- `toggle()`：切换显隐。
- `isOpen`：当前打开状态。

#### 行为
- 点击遮罩层关闭。
- 透传所有外部属性到容器节点，便于添加 aria、id 等。

```mermaid
sequenceDiagram
  participant Caller as "调用方"
  participant Modal as "c-modal"
  participant Overlay as "遮罩层"

  Caller->>Modal: ref.open()
  Modal->>Modal: isOpen = true
  Caller->>Overlay: 点击遮罩
  Overlay->>Modal: onClickOutside
  Modal->>Modal: close()
  Modal-->>Caller: isOpen = false
```

**图示来源**
- [c-modal.vue:1-76](file://apps/web/src/ui/c-modal/c-modal.vue#L1-L76)

**章节来源**
- [c-modal.vue:1-76](file://apps/web/src/ui/c-modal/c-modal.vue#L1-L76)
- [c-modal.theme.ts:1-11](file://apps/web/src/ui/c-modal/c-modal.theme.ts#L1-L11)
- [c-modal.demo.vue:1-15](file://apps/web/src/ui/c-modal/c-modal.demo.vue#L1-L15)

### c-table：数据表格
c-table 将数据渲染为表格，支持多种表头配置与列插槽定制，并带有无障碍标签。

#### Props 接口
| 名称 | 类型 | 默认值 | 说明 |
|---|---|---:|---|
| data | `Record<string, unknown>[]` | `[]` | 表格数据 |
| headers | `HeaderConfiguration \| undefined` | `undefined` | 表头配置 |
| hideHeaders | `boolean` | `false` | 隐藏表头 |
| description | `string` | `'Data table'` | 无障碍描述 |

#### 表头配置
- 字符串数组：每项表示一个 key，label 默认等于 key。
- 对象数组：每项包含 `key` 与可选 `label`。
- 对象映射：键为 key，值为 label。
- 未提供 headers 时，自动从第一条数据提取键集合。

#### 插槽
- 列插槽：以 `header.key` 命名，传入 `row`、`headers`、`value`，可自定义单元格渲染。

```mermaid
flowchart TD
  Data["data"] --> AutoHeaders["自动提取键集合"]
  Headers["headers"] --> Normalize["规范化为 {key,label}"]
  AutoHeaders --> Rows["渲染行"]
  Normalize --> Rows
  Rows --> Columns["遍历表头渲染列"]
  Columns --> Slot["列插槽定制"]
```

**图示来源**
- [c-table.vue:1-65](file://apps/web/src/ui/c-table/c-table.vue#L1-L65)
- [c-table.types.ts:1-4](file://apps/web/src/ui/c-table/c-table.types.ts#L1-L4)

**章节来源**
- [c-table.vue:1-65](file://apps/web/src/ui/c-table/c-table.vue#L1-L65)
- [c-table.types.ts:1-4](file://apps/web/src/ui/c-table/c-table.types.ts#L1-L4)
- [c-table.demo.vue:1-20](file://apps/web/src/ui/c-table/c-table.demo.vue#L1-L20)

### c-alert：提示告警
c-alert 用于展示警告或错误提示，支持图标、标题与内容区域。

#### Props 接口
| 名称 | 类型 | 默认值 | 说明 |
|---|---|---:|---|
| type | `'warning' \| 'error'` | `'warning'` | 告警类型 |
| title | `string \| undefined` | `undefined` | 标题 |

#### 插槽
- 默认插槽：告警正文内容。
- `icon`：自定义图标，默认根据类型选择图标组件。

**章节来源**
- [c-alert.vue:1-38](file://apps/web/src/ui/c-alert/c-alert.vue#L1-L38)
- [c-alert.theme.ts:1-37](file://apps/web/src/ui/c-alert/c-alert.theme.ts#L1-L37)
- [c-alert.demo.vue:1-19](file://apps/web/src/ui/c-alert/c-alert.demo.vue#L1-L19)

## 依赖关系分析
组件之间的耦合度较低，主要通过主题系统与共享 composable 协作。

```mermaid
graph LR
  Button["c-button"] --> BtnTheme["c-button.theme.ts"]
  Input["c-input-text"] --> InpTheme["c-input-text.theme.ts"]
  Input --> Validation["useValidation"]
  Select["c-select"] --> SelTheme["c-select.theme.ts"]
  Select --> Label["c-label"]
  Select --> Fuzzy["fuzzySearch"]
  Card["c-card"] --> CardTheme["c-card.theme.ts"]
  Modal["c-modal"] --> ModalTheme["c-modal.theme.ts"]
  Table["c-table"] --> TableTypes["c-table.types.ts"]
  Alert["c-alert"] --> AlertTheme["c-alert.theme.ts"]
```

**图示来源**
- [c-button.theme.ts:1-105](file://apps/web/src/ui/c-button/c-button.theme.ts#L1-L105)
- [c-input-text.theme.ts:1-20](file://apps/web/src/ui/c-input-text/c-input-text.theme.ts#L1-L20)
- [c-select.theme.ts:1-60](file://apps/web/src/ui/c-select/c-select.theme.ts#L1-L60)
- [c-card.theme.ts:1-12](file://apps/web/src/ui/c-card/c-card.theme.ts#L1-L12)
- [c-modal.theme.ts:1-11](file://apps/web/src/ui/c-modal/c-modal.theme.ts#L1-L11)
- [c-table.types.ts:1-4](file://apps/web/src/ui/c-table/c-table.types.ts#L1-L4)
- [c-alert.theme.ts:1-37](file://apps/web/src/ui/c-alert/c-alert.theme.ts#L1-L37)

**章节来源**
- [c-button.theme.ts:1-105](file://apps/web/src/ui/c-button/c-button.theme.ts#L1-L105)
- [c-input-text.vue:1-200](file://apps/web/src/ui/c-input-text/c-input-text.vue#L1-L200)
- [c-select.vue:1-200](file://apps/web/src/ui/c-select/c-select.vue#L1-L200)
- [c-card.theme.ts:1-12](file://apps/web/src/ui/c-card/c-card.theme.ts#L1-L12)
- [c-modal.theme.ts:1-11](file://apps/web/src/ui/c-modal/c-modal.theme.ts#L1-L11)
- [c-table.types.ts:1-4](file://apps/web/src/ui/c-table/c-table.types.ts#L1-L4)
- [c-alert.theme.ts:1-37](file://apps/web/src/ui/c-alert/c-alert.theme.ts#L1-L37)

## 性能与可访问性

### 性能要点
- c-button：避免在大型列表中重复创建复杂子树；合理使用 `circle` 与固定尺寸减少重排。
- c-input-text：多行自动调整高度时使用 `nextTick` 避免频繁同步布局；对长文本建议结合虚拟滚动或分页。
- c-select：大量选项时开启 `searchable` 并使用模糊搜索；避免在每次输入中重建大数组。
- c-table：大数据集应配合分页、懒加载或虚拟化；列插槽应避免昂贵计算。
- c-modal：仅在需要时挂载 DOM，避免常驻开销。
- c-card、c-alert：轻量容器，注意嵌套层级，避免过度阴影与渐变。

### 可访问性与屏幕阅读器
- c-button：原生 button 语义良好；作为 link 时保留链接语义；focus 轮廓清晰。
- c-input-text：label 与 input 通过 for/id 关联；校验失败时反馈可见；rawText 可关闭浏览器增强输入，但需确保提示信息可被朗读。
- c-select：外层可聚焦，支持 Enter 与方向键；下拉列表适合增加 aria-expanded、aria-controls 等属性以增强辅助技术体验。
- c-table：使用 `role="table"` 与 `aria-label`；表头使用 `scope="col"`。
- c-modal：建议增加 `aria-modal="true"` 与焦点陷阱；当前实现未内建焦点管理，应在上层封装补充。
- c-alert：建议使用 `role="alert"` 或 `role="status"` 区分即时提示与静态状态。

**章节来源**
- [c-button.vue:1-120](file://apps/web/src/ui/c-button/c-button.vue#L1-L120)
- [c-input-text.vue:1-200](file://apps/web/src/ui/c-input-text/c-input-text.vue#L1-L200)
- [c-select.vue:1-200](file://apps/web/src/ui/c-select/c-select.vue#L1-L200)
- [c-table.vue:1-65](file://apps/web/src/ui/c-table/c-table.vue#L1-L65)
- [c-modal.vue:1-76](file://apps/web/src/ui/c-modal/c-modal.vue#L1-L76)

## 测试策略
c-input-text 提供了较完整的单元测试示例，可作为其他组件测试参考：
- 渲染断言：验证 label、placeholder、value、id 等。
- 交互断言：输入变更触发 `update:value`。
- 状态断言：disabled 阻止编辑。
- 校验断言：无效规则显示反馈，有效时隐藏。
- 外部校验实例：验证复用 `useValidation` 的行为。
- 测试标识：通过 `testId` 验证 `data-test-id`。

建议扩展到其他组件的测试场景：
- c-button：点击事件、禁用态、链接与路由渲染。
- c-select：打开/关闭、键盘导航、搜索过滤、选中值更新。
- c-table：表头解析、列插槽渲染、无障碍标签。
- c-modal：open 状态切换、遮罩关闭、方法暴露。
- c-alert：类型对应的图标与配色。

**章节来源**
- [c-input-text.test.ts:1-160](file://apps/web/src/ui/c-input-text/c-input-text.test.ts#L1-L160)

## 故障排查
- c-button 不触发 click：
  - 检查 `disabled` 是否为真。
  - 确认没有拦截默认行为的父级事件。
- c-input-text 不更新值：
  - 检查是否传递了 `v-model:value` 或监听 `update:value`。
  - 检查 `disabled` 或 `readonly`。
  - 校验规则是否持续报错。
- c-select 无法选中：
  - 检查 options 数据结构是否与 value 类型一致。
  - 确认 searchQuery 未干扰 selectedOption。
- c-modal 点击遮罩不关闭：
  - 检查是否在父级阻止了点击冒泡。
  - 确认 isOpen 状态正确响应。
- c-table 列未渲染：
  - 检查 headers 配置是否正确。
  - 确认 row[key] 存在。
- c-alert 图标不显示：
  - 检查 theme 中对应类型的 icon 是否存在。
  - 检查图标库是否引入。

**章节来源**
- [c-button.vue:1-120](file://apps/web/src/ui/c-button/c-button.vue#L1-L120)
- [c-input-text.vue:1-200](file://apps/web/src/ui/c-input-text/c-input-text.vue#L1-L200)
- [c-select.vue:1-200](file://apps/web/src/ui/c-select/c-select.vue#L1-L200)
- [c-modal.vue:1-76](file://apps/web/src/ui/c-modal/c-modal.vue#L1-L76)
- [c-table.vue:1-65](file://apps/web/src/ui/c-table/c-table.vue#L1-L65)
- [c-alert.vue:1-38](file://apps/web/src/ui/c-alert/c-alert.vue#L1-L38)

## 结论
oh-my-tools 的基础 UI 组件以主题驱动、事件驱动和插槽扩展为核心设计原则。c-button、c-input-text、c-select、c-card、c-modal、c-table、c-alert 覆盖了常见交互与展示场景，并通过统一的 `useTheme` 与共享能力保持一致的体验。在实际使用中，建议：
- 优先使用 props 控制组件行为，避免直接操作 DOM。
- 使用插槽进行局部定制，保持组件职责清晰。
- 利用主题文件扩展视觉风格，而不是在组件内硬编码颜色。
- 完善可访问性与键盘交互，提升无障碍体验。
- 建立组件级测试用例，覆盖渲染、交互与状态分支。