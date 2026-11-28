# Manifest 规范

<cite>
**本文引用的文件**   
- [manifest.ts](file://packages/plugin-sdk/src/manifest.ts)
- [manifest.test.ts](file://packages/plugin-sdk/src/manifest.test.ts)
- [index.ts](file://packages/plugin-sdk/src/index.ts)
- [tool.manifest.json（Base64 Worker 示例）](file://plugins/examples/base64-worker/tool.manifest.json)
- [index.js（Base64 Worker 插件入口）](file://plugins/examples/base64-worker/index.js)
- [tool.manifest.json（Markdown Preview 示例）](file://plugins/examples/markdown-preview/tool.manifest.json)
- [index.html（Markdown Preview iframe 页面）](file://plugins/examples/markdown-preview/index.html)
- [plugin_install.rs](file://apps/desktop/src-tauri/src/plugin_install.rs)
</cite>

## 目录

1. [简介](#简介)
2. [项目结构定位](#项目结构定位)
3. [核心数据模型](#核心数据模型)
4. [字段完整定义](#字段完整定义)
5. [权限模型与安全含义](#权限模型与安全含义)
6. [超时机制与 timeoutMs](#超时机制与-timeoutms)
7. [Manifest 验证规则](#manifest-验证规则)
8. [安装期安全校验](#安装期安全校验)
9. [完整示例](#完整示例)
10. [插件运行时通信约定](#插件运行时通信约定)
11. [常见错误与排错](#常见错误与排错)
12. [最佳实践与命名约定](#最佳实践与命名约定)
13. [结论](#结论)

## 简介

oh-my-tools 的插件通过一个名为 `tool.manifest.json` 的清单文件声明其元信息、运行方式和资源入口。该清单由 **PluginManifestV1** 接口描述，并由 SDK 中的 `validateManifest` 函数进行严格校验。

当前只支持 schema 版本 `1`。插件可以以两种模式运行：

- **worker**：在 Web Worker 中执行 JavaScript 工具逻辑。
- **iframe**：在隔离的 iframe 中加载前端页面，适合 Markdown 预览、可视化编辑器等富交互场景。

本参考文档面向插件开发者，目标是帮助读者准确理解 PluginManifestV1 的所有字段、验证规则、权限语义和典型用法。

## 项目结构定位

插件清单规范主要分布在以下位置：

| 组件 | 路径 | 职责 |
|---|---|---|
| TypeScript 类型与验证器 | [packages/plugin-sdk/src/manifest.ts](file://packages/plugin-sdk/src/manifest.ts) | 定义 PluginManifestV1、权限枚举、清单文件名和验证逻辑 |
| SDK 导出入口 | [packages/plugin-sdk/src/index.ts](file://packages/plugin-sdk/src/index.ts) | 统一导出 manifest、worker 协议和 worker 运行时相关类型 |
| 单元测试 | [packages/plugin-sdk/src/manifest.test.ts](file://packages/plugin-sdk/src/manifest.test.ts) | 覆盖有效清单、非法 id、路径穿越和未知权限等用例 |
| Base64 Worker 示例 | [plugins/examples/base64-worker/tool.manifest.json](file://plugins/examples/base64-worker/tool.manifest.json) | 展示最小可用的 worker 插件清单 |
| Markdown Preview 示例 | [plugins/examples/markdown-preview/tool.manifest.json](file://plugins/examples/markdown-preview/tool.manifest.json) | 展示 iframe 插件清单 |
| Tauri 安装期校验 | [apps/desktop/src-tauri/src/plugin_install.rs](file://apps/desktop/src-tauri/src/plugin_install.rs) | 在桌面端安装包解压阶段再次校验清单和资源路径 |

```mermaid
graph TB
    SDK["SDK 清单模块<br/>manifest.ts"] --> Test["清单单元测试<br/>manifest.test.ts"]
    SDK --> ExampleWorker["Base64 Worker 示例<br/>tool.manifest.json"]
    SDK --> ExampleIframe["Markdown Preview 示例<br/>tool.manifest.json"]
    Desktop["Tauri 安装器<br/>plugin_install.rs"] --> ExampleWorker
    Desktop --> ExampleIframe
```

**图表来源**
- [manifest.ts:1-109](file://packages/plugin-sdk/src/manifest.ts#L1-L109)
- [manifest.test.ts:1-45](file://packages/plugin-sdk/src/manifest.test.ts#L1-L45)
- [plugin_install.rs:1-137](file://apps/desktop/src-tauri/src/plugin_install.rs#L1-L137)

**章节来源**
- [manifest.ts:1-109](file://packages/plugin-sdk/src/manifest.ts#L1-L109)
- [index.ts:1-3](file://packages/plugin-sdk/src/index.ts#L1-L3)
- [plugin_install.rs:1-137](file://apps/desktop/src-tauri/src/plugin_install.rs#L1-L137)

## 核心数据模型

PluginManifestV1 是 oh-my-tools 插件清单的核心数据结构。它同时承担两个角色：

1. 作为插件开发者的契约：告诉宿主应用这个插件是什么、如何运行、需要哪些权限。
2. 作为 SDK 的校验目标：被 `validateManifest` 转换为规范化后的清单对象。

```mermaid
classDiagram
    class PluginManifestV1 {
        +number schemaVersion
        +string id
        +string name
        +string version
        +string description
        +string author
        +string runtime
        +string entry
        +string[] keywords
        +string[] permissions
        +number timeoutMs
        +string homepage
        +string license
    }

    class ManifestValidationResult {
        +boolean ok
        +string[] errors
        +PluginManifestV1 manifest
    }

    class validateManifest {
        +function(input) ManifestValidationResult
    }

    PluginManifestV1 <.. validateManifest : "输入并返回"
    ManifestValidationResult <.. validateManifest : "产出"
```

**图表来源**
- [manifest.ts:1-109](file://packages/plugin-sdk/src/manifest.ts#L1-L109)

**章节来源**
- [manifest.ts:1-109](file://packages/plugin-sdk/src/manifest.ts#L1-L109)

## 字段完整定义

### 必填字段

| 字段 | 类型 | 是否必填 | 默认值 | 约束与说明 |
|---|---|---:|---:|---|
| `schemaVersion` | `number` | 是 | 无 | 当前固定为 `1`。不支持其他版本。 |
| `id` | `string` | 是 | 无 | 必须匹配正则 `[a-z0-9][a-z0-9._-]{1,63}`。必须以字母或数字开头，总长度最多 64 个字符，仅允许小写字母、数字、点、下划线和连字符。 |
| `name` | `string` | 是 | 无 | 必须是字符串且去除首尾空白后非空。用于用户界面显示。 |
| `version` | `string` | 是 | 无 | 必须符合语义化版本格式 `X.Y.Z`，可选附加预发布标识。 |
| `runtime` | `'worker' \| 'iframe'` | 是 | 无 | 决定插件运行方式。只能是 `worker` 或 `iframe`。 |
| `entry` | `string` | 是 | 无 | 插件资源入口路径。必须是相对路径，不能包含 `..`、不能以 `/` 或 `\` 开头。 |

### 可选字段

| 字段 | 类型 | 默认值 | 用途与约束 |
|---|---|---:|---|
| `description` | `string` | `undefined` | 插件描述。会被转为字符串。 |
| `author` | `string` | `undefined` | 插件作者信息。会被转为字符串。 |
| `keywords` | `string[]` | `[]` | 插件关键词数组。每个元素会被转为字符串。 |
| `permissions` | `PluginPermission[]` | `[]` | 插件请求的系统能力。未提供时等价于空数组。 |
| `timeoutMs` | `number` | `5000` | Worker 插件的最大执行时间，单位毫秒。必须在 `100` 到 `60000` 之间。 |
| `homepage` | `string` | `undefined` | 插件主页链接。会被转为字符串。 |
| `license` | `string` | `undefined` | 许可证信息。会被转为字符串。 |

### 字段关系图

```mermaid
flowchart TD
    Start["插件清单 JSON"] --> Schema["检查 schemaVersion 是否为 1"]
    Schema --> Id["校验 id 正则"]
    Schema --> Name["检查 name 是否为非空字符串"]
    Schema --> Version["校验 semver X.Y.Z"]
    Schema --> Runtime{"runtime 是 worker 还是 iframe"}
    Schema --> Entry["校验 entry 相对路径"]
    Schema --> Permissions{"permissions 是否合法"}
    Schema --> Timeout["校验 timeoutMs 范围"]
    Id --> Result["生成 ManifestValidationResult"]
    Name --> Result
    Version --> Result
    Runtime --> Result
    Entry --> Result
    Permissions --> Result
    Timeout --> Result
```

**图表来源**
- [manifest.ts:20-109](file://packages/plugin-sdk/src/manifest.ts#L20-L109)

**章节来源**
- [manifest.ts:1-109](file://packages/plugin-sdk/src/manifest.ts#L1-L109)

## 权限模型与安全含义

### 支持的权限类型

PluginManifestV1 的 `permissions` 字段是一个受限字符串集合：

| 权限 | 安全含义 | 使用建议 |
|---|---|---|
| `clipboard-read` | 读取剪贴板内容 | 适用于从外部粘贴文本后处理的工具。应避免自动写入剪贴板。 |
| `clipboard-write` | 写入剪贴板内容 | 适用于复制结果给用户。应在用户明确触发时写入。 |
| `fs-read` | 读取文件系统 | 仅在确实需要访问本地文件时使用，并注意路径限制。 |
| `fs-write` | 写入文件系统 | 高敏感权限；应尽量避免，除非插件确实需要保存用户文件。 |
| `network` | 发起网络请求 | 仅当插件需要访问远程服务时使用。避免在清单中滥用。 |
| `shell` | 调用系统 shell | 高敏感权限，可能执行系统命令。应严格限制输入和命令白名单。 |
| `storage` | 访问持久存储 | 用于本地缓存或状态持久化。注意隐私数据不应明文长期存储。 |

### 权限数组的规则

- `permissions` 是可选字段。
- 如果提供，则必须是数组。
- 每个元素都会被转换为字符串。
- 不在允许集合中的权限会触发验证错误。
- 允许集合包括：`clipboard-read`、`clipboard-write`、`fs-read`、`fs-write`、`network`、`shell`、`storage`。

### 权限与运行时选择的关系

- **worker 插件**更适合纯计算型工具，例如 Base64 编解码、哈希、格式转换。
- **iframe 插件**更适合需要浏览器 UI 能力的工具，例如 Markdown 预览、颜色选择器、二维码生成器。
- 权限不应仅因“未来可能用到”而提前声明。应按最小权限原则申请。

**章节来源**
- [manifest.ts:3-16](file://packages/plugin-sdk/src/manifest.ts#L3-L16)
- [manifest.ts:55-69](file://packages/plugin-sdk/src/manifest.ts#L55-L69)

## 超时机制与 timeoutMs

`timeoutMs` 专门用于 worker 插件的执行超时控制。

### 取值范围

| 配置项 | 要求 |
|---|---|
| 最小值 | `100` 毫秒 |
| 最大值 | `60000` 毫秒 |
| 默认值 | `5000` 毫秒 |
| 类型 | 数字 |

### 行为说明

- 如果未提供 `timeoutMs`，SDK 会将规范化后的清单设置为 `5000`。
- 如果提供的值小于 `100` 或大于 `60000`，验证会失败。
- 对于不需要长时间计算的轻量工具，建议使用较短超时。
- 对于复杂计算任务，应评估是否需要拆分调用或使用 iframe 渲染。

### 流程图

```mermaid
flowchart TD
    Start["解析 timeoutMs"] --> HasValue{"是否存在 timeoutMs"}
    HasValue -->|否| UseDefault["使用默认值 5000"]
    HasValue -->|是| IsNumber{"是否是数字"}
    IsNumber -->|否| ErrorType["验证错误：不是数字"]
    IsNumber -->|是| InRange{"是否在 100 到 60000 之间"}
    InRange -->|是| Accept["接受该超时值"]
    InRange -->|否| ErrorRange["验证错误：超出范围"]
    UseDefault --> End["完成"]
    Accept --> End
    ErrorType --> End
    ErrorRange --> End
```

**图表来源**
- [manifest.ts:70-83](file://packages/plugin-sdk/src/manifest.ts#L70-L83)
- [manifest.ts:90-109](file://packages/plugin-sdk/src/manifest.ts#L90-L109)

**章节来源**
- [manifest.ts:24-26](file://packages/plugin-sdk/src/manifest.ts#L24-L26)
- [manifest.ts:70-83](file://packages/plugin-sdk/src/manifest.ts#L70-L83)
- [manifest.ts:90-109](file://packages/plugin-sdk/src/manifest.ts#L90-L109)

## Manifest 验证规则

`validateManifest` 是清单验证的核心函数。它接收任意输入，并返回 `ManifestValidationResult`。

### 验证流程

```mermaid
flowchart TD
    Input["输入 input"] --> IsObject{"是否为对象"}
    IsObject -->|否| FailNotObject["返回错误：清单必须是对象"]
    IsObject -->|是| CheckSchema["检查 schemaVersion === 1"]
    CheckSchema --> CheckId["检查 id 是否符合正则"]
    CheckId --> CheckName["检查 name 是否为非空字符串"]
    CheckName --> CheckVersion["检查 version 是否符合 semver"]
    CheckVersion --> CheckRuntime["检查 runtime 是否为 worker 或 iframe"]
    CheckRuntime --> CheckEntry["检查 entry 是否为相对路径"]
    CheckEntry --> CheckPermissions["检查 permissions 是否为允许权限集合"]
    CheckPermissions --> CheckTimeout["检查 timeoutMs 是否在范围内"]
    CheckTimeout --> Errors{"是否有错误"}
    Errors -->|是| ReturnErrors["返回 ok=false 和错误列表"]
    Errors -->|否| Normalize["规范化字段并返回成功结果"]
```

**图表来源**
- [manifest.ts:28-109](file://packages/plugin-sdk/src/manifest.ts#L28-L109)

### 关键验证规则汇总

| 规则 | 失败时的语义 |
|---|---|
| 输入不是对象 | 清单必须是对象 |
| schemaVersion 不是 `1` | schemaVersion 必须为 `1` |
| id 不符合正则 | id 必须匹配指定格式 |
| name 为空或不是字符串 | name 是必填字段 |
| version 不符合语义化版本 | version 必须是语义化版本 |
| runtime 不是 worker 或 iframe | runtime 必须是 worker 或 iframe |
| entry 不是字符串、为空、包含 `..`、以 `/` 或 `\` 开头 | entry 必须是相对路径，不能包含父目录引用或绝对根 |
| permissions 不是数组 | permissions 必须是数组 |
| permissions 包含未知权限 | 报告未知权限 |
| timeoutMs 不是数字或不在范围内 | timeoutMs 必须是 100 到 60000 之间的数字 |

### 测试覆盖的关键场景

- 接受有效的 worker 插件清单。
- 拒绝包含路径穿越的 entry。
- 拒绝非法 id。
- 拒绝未知的 permission。

**章节来源**
- [manifest.ts:28-109](file://packages/plugin-sdk/src/manifest.ts#L28-L109)
- [manifest.test.ts:1-45](file://packages/plugin-sdk/src/manifest.test.ts#L1-L45)

## 安装期安全校验

oh-my-tools 的桌面端还包含 Rust 侧的安装期校验逻辑。这部分逻辑位于 Tauri 应用中，负责在解压插件包时对清单和资源路径做二次安全检查。

### 安装期保护要点

| 项目 | 规则 |
|---|---|
| 最大包大小 | 5 MiB |
| 单个条目最大大小 | 2 MiB |
| 禁止绝对路径 | entry 不能以 `/` 或 `\` 开头 |
| 禁止路径穿越 | 不允许 `..` 等父目录跳转 |
| 禁止符号链接 | 安装时拒绝符号链接 |
| 清单字段校验 | 要求 schemaVersion、id、name、version、runtime、entry |

### 安装期与 SDK 校验的区别

| 维度 | SDK 清单校验 | Tauri 安装期校验 |
|---|---|---|
| 语言 | TypeScript | Rust |
| 主要目的 | 客户端加载前校验清单结构和语义 | 安装包解压阶段的安全防护 |
| 字段粒度 | 包含 semver、正则 id、权限集合、超时范围 | 更基础的结构和路径安全校验 |
| 包大小限制 | 不直接在此处检查 | 有明确的 5 MiB 限制 |
| 路径安全 | 检查 `..`、绝对路径 | 检查父目录组件、符号链接、NUL 字节 |

```mermaid
sequenceDiagram
    participant Dev as "插件开发者"
    participant SDK as "SDK 清单验证"
    participant Installer as "Tauri 安装器"
    participant Disk as "磁盘安装目录"

    Dev->>SDK: 提交 tool.manifest.json
    SDK-->>Dev: 返回验证结果
    Dev->>Installer: 安装插件压缩包
    Installer->>Installer: 检查压缩包大小
    Installer->>Installer: 检查 zip 条目路径
    Installer->>Installer: 解析并校验清单
    Installer->>Disk: 写入受控目录
    Installer-->>Dev: 安装成功或失败
```

**图表来源**
- [plugin_install.rs:1-137](file://apps/desktop/src-tauri/src/plugin_install.rs#L1-L137)

**章节来源**
- [plugin_install.rs:1-137](file://apps/desktop/src-tauri/src/plugin_install.rs#L1-L137)

## 完整示例

### 简单 Base64 Worker 插件

这是一个最小化的 worker 插件示例，演示了：

- 使用 `runtime: "worker"`。
- 将 `entry` 指向 JavaScript 入口文件。
- 使用空权限数组。
- 自定义较短的超时时间。
- 提供关键词和许可证信息。

清单文件路径：[plugins/examples/base64-worker/tool.manifest.json](file://plugins/examples/base64-worker/tool.manifest.json)  
Worker 入口路径：[plugins/examples/base64-worker/index.js](file://plugins/examples/base64-worker/index.js)

该示例体现了 worker 插件的典型特征：

- 使用 `self.onmessage` 处理消息。
- 通过 `self.postMessage` 返回结果。
- 实现 encode 和 decode 方法。
- 遵循协议版本号检查。

### 复杂 Markdown Preview iframe 插件

这是一个基于 iframe 的前端插件示例，演示了：

- 使用 `runtime: "iframe"`。
- 将 `entry` 指向 HTML 页面。
- 通过 iframe 与父窗口通信。
- 对输入内容进行 HTML 转义，避免 XSS。
- 使用较宽松的超时时间。

清单文件路径：[plugins/examples/markdown-preview/tool.manifest.json](file://plugins/examples/markdown-preview/tool.manifest.json)  
iframe 页面路径：[plugins/examples/markdown-preview/index.html](file://plugins/examples/markdown-preview/index.html)

该示例体现了 iframe 插件的典型特征：

- 使用 `parent.postMessage` 向宿主发送消息。
- 通过 URL 参数获取 sessionId。
- 监听来自父窗口的 invoke 消息。
- 使用安全的文本渲染方式。

### 示例对比表

| 维度 | Base64 Worker | Markdown Preview |
|---|---|---|
| runtime | worker | iframe |
| entry | JavaScript 文件 | HTML 页面 |
| 主要能力 | 数据处理 | 前端渲染 |
| 安全风险 | 计算开销、内存占用 | DOM 操作、跨窗口通信 |
| 推荐权限 | 通常不需要额外权限 | 通常不需要额外权限 |
| 典型超时 | 可设置较短超时 | 可设置中等超时 |

**章节来源**
- [tool.manifest.json（Base64 Worker 示例）:1-13](file://plugins/examples/base64-worker/tool.manifest.json#L1-L13)
- [index.js（Base64 Worker 插件入口）:1-37](file://plugins/examples/base64-worker/index.js#L1-L37)
- [tool.manifest.json（Markdown Preview 示例）:1-17](file://plugins/examples/markdown-preview/tool.manifest.json#L1-L17)
- [index.html（Markdown Preview iframe 页面）:1-27](file://plugins/examples/markdown-preview/index.html#L1-L27)

## 插件运行时通信约定

虽然 Manifest 本身不定义运行时 API，但示例插件展示了 oh-my-tools 插件通信的基本模式。

### Worker 插件通信

Worker 插件通过 `self.onmessage` 接收消息，并通过 `self.postMessage` 返回结果。消息结构包含：

| 字段 | 用途 |
|---|---|
| `protocolVersion` | 协议版本号 |
| `type` | 消息类型，如 ping、invoke、result、error |
| `requestId` | 请求标识 |
| `pluginId` | 插件标识 |
| `sessionId` | 会话标识 |
| `payload` | 方法调用参数 |

### iframe 插件通信

iframe 插件通过 `parent.postMessage` 与宿主通信，并监听来自父窗口的消息。它与 Worker 插件共享类似的协议字段。

```mermaid
sequenceDiagram
    participant Host as "宿主应用"
    participant Plugin as "插件运行时"
    participant User as "用户"

    User->>Host: 调用插件工具
    Host->>Plugin: 发送 invoke 消息
    Plugin->>Plugin: 执行业务逻辑
    Plugin-->>Host: 返回 result 或 error
    Host-->>User: 展示结果或错误
```

**图表来源**
- [index.js（Base64 Worker 插件入口）:1-37](file://plugins/examples/base64-worker/index.js#L1-L37)
- [index.html（Markdown Preview iframe 页面）:1-27](file://plugins/examples/markdown-preview/index.html#L1-L27)

**章节来源**
- [index.js（Base64 Worker 插件入口）:1-37](file://plugins/examples/base64-worker/index.js#L1-L37)
- [index.html（Markdown Preview iframe 页面）:1-27](file://plugins/examples/markdown-preview/index.html#L1-L27)

## 常见错误与排错

### 清单结构错误

| 现象 | 可能原因 | 处理方法 |
|---|---|---|
| 清单不是对象 | JSON 格式错误或顶层结构异常 | 确保清单是合法的 JSON 对象 |
| schemaVersion 不是 `1` | 使用了错误的 schema 版本 | 将 schemaVersion 改为 `1` |
| id 无效 | id 包含大写、特殊字符或长度超限 | 使用小写字母、数字、点、下划线、连字符 |
| name 为空 | name 缺失或只有空白字符 | 填写有意义的插件名称 |
| version 无效 | 不符合语义化版本 | 使用类似 `1.0.0` 的版本号 |
| runtime 无效 | 填入了非 worker 或非 iframe 的值 | 改为 `worker` 或 `iframe` |
| entry 无效 | 使用了绝对路径或父目录引用 | 使用相对于清单文件的相对路径 |

### 权限相关错误

| 现象 | 可能原因 | 处理方法 |
|---|---|---|
| permissions 不是数组 | 传入了字符串或其他类型 | 改为数组形式 |
| 出现未知权限 | 使用了未支持的权限名 | 从允许集合中选择正确权限 |
| 权限过多 | 过度申请系统能力 | 按最小权限原则精简权限 |

### 超时相关错误

| 现象 | 可能原因 | 处理方法 |
|---|---|---|
| timeoutMs 不是数字 | 传入了字符串或其他类型 | 使用整数或浮点数 |
| timeoutMs 太小 | 小于 100 毫秒 | 调整为至少 100 |
| timeoutMs 太大 | 超过 60000 毫秒 | 调整到 60000 以内 |
| 插件频繁超时 | 计算过于复杂或未优化 | 优化算法或改用 iframe |

### 路径安全问题

| 现象 | 可能原因 | 处理方法 |
|---|---|---|
| entry 包含 `..` | 试图访问父目录 | 改为相对子路径 |
| entry 以 `/` 开头 | 使用了 Unix 绝对路径 | 改为相对路径 |
| entry 以 `\` 开头 | 使用了 Windows 风格绝对路径 | 改为相对路径 |
| 安装包被拒绝 | 包含符号链接或路径穿越 | 清理打包内容并确保路径安全 |

**章节来源**
- [manifest.ts:28-109](file://packages/plugin-sdk/src/manifest.ts#L28-L109)
- [manifest.test.ts:1-45](file://packages/plugin-sdk/src/manifest.test.ts#L1-L45)
- [plugin_install.rs:1-137](file://apps/desktop/src-tauri/src/plugin_install.rs#L1-L137)

## 最佳实践与命名约定

### 清单字段最佳实践

1. **始终使用 schemaVersion 1**  
   不要尝试兼容其他版本，因为当前只支持 `1`。

2. **使用稳定且唯一的 id**  
   id 一旦发布就应尽量保持不变，避免破坏已安装的插件索引。

3. **使用语义化版本号**  
   遵循 `主版本.次版本.修订版本` 的格式。

4. **选择合适的 runtime**  
   - 纯计算工具优先使用 `worker`。
   - 需要 DOM、CSS、第三方前端库的工具使用 `iframe`。

5. **谨慎声明权限**  
   只在确实需要时才申请权限，避免滥用 `fs-write`、`shell`、`network` 等高敏感权限。

6. **合理配置 timeoutMs**  
   根据实际计算复杂度设置超时，不要盲目调大。

### id 命名约定

- 全小写。
- 使用英文单词或缩写。
- 可用连字符或下划线分隔。
- 避免使用保留字或通用词。
- 保持简短且具有唯一性。

### 目录与入口约定

- 清单文件统一命名为 `tool.manifest.json`。
- worker 插件的 entry 通常指向 `.js` 文件。
- iframe 插件的 entry 通常指向 `.html` 页面。
- 避免在 entry 中使用父目录引用。

### 安全性最佳实践

1. **最小权限原则**  
   只申请插件功能真正需要的权限。

2. **输入消毒**  
   iframe 插件应避免直接拼接用户输入到 HTML。

3. **避免执行任意命令**  
   不使用 `shell` 权限执行不受信任的命令。

4. **限制网络访问**  
   如需网络访问，应限制域名和请求类型。

5. **防止路径穿越**  
   不仅要在清单层面对 entry 做校验，也要在插件逻辑中校验用户输入。

6. **尊重超时**  
   插件应主动检测超时并在必要时中断长耗时任务。

### 可维护性建议

- 在 `description` 中清楚说明插件用途。
- 在 `keywords` 中添加用户可能搜索的词。
- 在 `license` 中明确开源许可。
- 在 `homepage` 中指向文档或源码仓库。
- 保持插件体积较小，尤其要关注 Tauri 端的 5 MiB 包大小限制。

**章节来源**
- [manifest.ts:1-109](file://packages/plugin-sdk/src/manifest.ts#L1-L109)
- [plugin_install.rs:1-137](file://apps/desktop/src-tauri/src/plugin_install.rs#L1-L137)
- [tool.manifest.json（Base64 Worker 示例）:1-13](file://plugins/examples/base64-worker/tool.manifest.json#L1-L13)
- [tool.manifest.json（Markdown Preview 示例）:1-17](file://plugins/examples/markdown-preview/tool.manifest.json#L1-L17)

## 结论

oh-my-tools 的 PluginManifestV1 规范通过清晰的字段定义、严格的验证规则和分层安全机制，为插件生态提供了稳定可扩展的基础。开发者应重点关注以下三点：

1. **准确填写清单字段**，尤其是 id、name、version、runtime 和 entry。
2. **遵循最小权限原则**，只在必要时申请 clipboard、filesystem、network、shell 或 storage 权限。
3. **合理配置 timeoutMs**，并根据插件复杂度选择 worker 或 iframe 运行时。

对于简单数据处理工具，Base64 Worker 示例提供了可直接复用的模板；对于需要前端渲染的场景，Markdown Preview iframe 示例展示了安全的跨窗口通信方式。在安装阶段，Tauri 侧的路径、大小和清单校验进一步保障了插件生态的安全性。