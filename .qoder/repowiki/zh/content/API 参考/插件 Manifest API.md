# 插件 Manifest API

<cite>
**本文引用的文件**   
- [packages/plugin-sdk/src/manifest.ts](file://packages/plugin-sdk/src/manifest.ts)
- [packages/plugin-sdk/src/manifest.test.ts](file://packages/plugin-sdk/src/manifest.test.ts)
- [plugins/examples/base64-worker/tool.manifest.json](file://plugins/examples/base64-worker/tool.manifest.json)
- [plugins/examples/markdown-preview/tool.manifest.json](file://plugins/examples/markdown-preview/tool.manifest.json)
- [apps/desktop/src-tauri/src/plugin_install.rs](file://apps/desktop/src-tauri/src/plugin_install.rs)
</cite>

## 目录
1. [简介](#简介)
2. [项目结构](#项目结构)
3. [核心类型定义](#核心类型定义)
4. [架构总览](#架构总览)
5. [字段参考：PluginManifestV1](#字段参考pluginmanifestv1)
6. [运行时模型：PluginRuntime](#运行时模型pluginruntime)
7. [权限模型：PluginPermission](#权限模型pluginpermission)
8. [清单验证流程：validateManifest](#清单验证流程validatemanifest)
9. [完整 manifest.json 示例](#完整-manifestjson-示例)
10. [版本兼容性与迁移指南](#版本兼容性与迁移指南)
11. [最佳实践](#最佳实践)
12. [故障排查](#故障排查)
13. [结论](#结论)

## 简介
本文件是 oh-my-tools 插件系统的 Manifest API 参考文档。它围绕 `PluginManifestV1`、`PluginRuntime`、`PluginPermission` 和 `validateManifest` 展开，说明插件清单的字段语义、类型约束、必填性、验证规则、错误处理方式，以及桌面端安装阶段的二次校验行为。读者可据此编写符合规范的 `tool.manifest.json`，并理解平台对插件包的安全性限制。

## 项目结构
与 Manifest API 直接相关的代码位于以下位置：
- SDK 层类型定义与验证逻辑：`packages/plugin-sdk/src/manifest.ts`
- SDK 层单元测试：`packages/plugin-sdk/src/manifest.test.ts`
- 示例插件清单：
  - Worker 模式示例：`plugins/examples/base64-worker/tool.manifest.json`
  - Iframe 模式示例：`plugins/examples/markdown-preview/tool.manifest.json`
- 桌面端 Tauri 安装器中的清单与路径安全校验：`apps/desktop/src-tauri/src/plugin_install.rs`

```mermaid
graph TB
    SDK["SDK 清单类型与验证<br/>packages/plugin-sdk/src/manifest.ts"] --> Test["SDK 单元测试<br/>packages/plugin-sdk/src/manifest.test.ts"]
    SDK --> ExampleWorker["Worker 示例清单<br/>plugins/examples/base64-worker/tool.manifest.json"]
    SDK --> ExampleIframe["Iframe 示例清单<br/>plugins/examples/markdown-preview/tool.manifest.json"]
    Desktop["桌面端安装器校验<br/>apps/desktop/src-tauri/src/plugin_install.rs"] --> ExampleWorker
    Desktop --> ExampleIframe
```

**图表来源**
- [packages/plugin-sdk/src/manifest.ts:1-109](file://packages/plugin-sdk/src/manifest.ts#L1-L109)
- [packages/plugin-sdk/src/manifest.test.ts:1-45](file://packages/plugin-sdk/src/manifest.test.ts#L1-L45)
- [plugins/examples/base64-worker/tool.manifest.json:1-13](file://plugins/examples/base64-worker/tool.manifest.json#L1-L13)
- [plugins/examples/markdown-preview/tool.manifest.json:1-17](file://plugins/examples/markdown-preview/tool.manifest.json#L1-L17)
- [apps/desktop/src-tauri/src/plugin_install.rs:1-137](file://apps/desktop/src-tauri/src/plugin_install.rs#L1-L137)

**章节来源**
- [packages/plugin-sdk/src/manifest.ts:1-109](file://packages/plugin-sdk/src/manifest.ts#L1-L109)
- [apps/desktop/src-tauri/src/plugin_install.rs:1-137](file://apps/desktop/src-tauri/src/plugin_install.rs#L1-L137)

## 核心类型定义
Manifest API 的核心由以下类型组成：
- `PluginRuntime`：插件运行环境枚举，取值为 `worker` 或 `iframe`。
- `PluginPermission`：权限字符串枚举，包括剪贴板、文件系统、网络、Shell 和本地存储等权限。
- `PluginManifestV1`：v1 版插件清单接口，声明插件元数据、入口、运行时和权限。
- `ManifestValidationResult`：`validateManifest` 的返回结果，包含是否通过、错误列表和规范化后的清单对象。

```mermaid
classDiagram
    class PluginRuntime {
        <<enumeration>>
        "worker"
        "iframe"
    }

    class PluginPermission {
        <<enumeration>>
        "clipboard-read"
        "clipboard-write"
        "fs-read"
        "fs-write"
        "network"
        "shell"
        "storage"
    }

    class PluginManifestV1 {
        +number schemaVersion
        +string id
        +string name
        +string version
        +string description
        +string author
        +PluginRuntime runtime
        +string entry
        +string[] keywords
        +PluginPermission[] permissions
        +number timeoutMs
        +string homepage
        +string license
    }

    class ManifestValidationResult {
        +boolean ok
        +string[] errors
        +PluginManifestV1 manifest
    }

    PluginManifestV1 --> PluginRuntime : "使用"
    PluginManifestV1 --> PluginPermission : "引用"
```

**图表来源**
- [packages/plugin-sdk/src/manifest.ts:1-33](file://packages/plugin-sdk/src/manifest.ts#L1-L33)
- [packages/plugin-sdk/src/manifest.ts:35-44](file://packages/plugin-sdk/src/manifest.ts#L35-L44)

**章节来源**
- [packages/plugin-sdk/src/manifest.ts:1-44](file://packages/plugin-sdk/src/manifest.ts#L1-L44)

## 架构总览
插件清单在两个阶段被校验：
1. SDK 层 JavaScript/TypeScript 侧的 `validateManifest` 负责结构化类型检查、字段格式校验和默认值填充。
2. 桌面端 Tauri 安装器在解压插件包后再次校验清单字段和条目路径，防止路径穿越、绝对路径、符号链接和超大包。

```mermaid
sequenceDiagram
    participant Dev as "插件开发者"
    participant SDK as "SDK validateManifest"
    participant Installer as "桌面端安装器"
    participant Runtime as "插件运行时"

    Dev->>SDK: 提供 manifest.json
    SDK-->>Dev: 返回验证结果与规范化清单
    Dev->>Installer: 打包并提交插件
    Installer->>Installer: 校验包大小与条目路径
    Installer->>Installer: 解析并校验 schemaVersion、id、name、version、runtime、entry
    Installer-->>Dev: 拒绝非法包或清单
    Installer->>Runtime: 加载允许的安全清单
    Runtime-->>Dev: 以 worker 或 iframe 方式运行插件
```

**图表来源**
- [packages/plugin-sdk/src/manifest.ts:46-109](file://packages/plugin-sdk/src/manifest.ts#L46-L109)
- [apps/desktop/src-tauri/src/plugin_install.rs:1-137](file://apps/desktop/src-tauri/src/plugin_install.rs#L1-L137)

**章节来源**
- [packages/plugin-sdk/src/manifest.ts:46-109](file://packages/plugin-sdk/src/manifest.ts#L46-L109)
- [apps/desktop/src-tauri/src/plugin_install.rs:1-137](file://apps/desktop/src-tauri/src/plugin_install.rs#L1-L137)

## 字段参考：PluginManifestV1
| 字段 | 类型 | 必填 | 默认值 | 验证规则与约束 |
|---|---|---:|---:|---|
| `schemaVersion` | `1` | 是 | 无 | 必须为数字 `1`；当前只支持 v1。 |
| `id` | `string` | 是 | 无 | 必须是字符串，匹配正则 `[a-z0-9][a-z0-9._-]{1,63}`。首字符必须是字母或小写数字，后续最多 63 个合法字符，仅允许小写字母、数字、点、下划线和连字符。 |
| `name` | `string` | 是 | 无 | 必须是字符串且去除空白后非空。 |
| `version` | `string` | 是 | 无 | 必须符合语义化版本格式 `X.Y.Z`，可选附加预发布标识。 |
| `description` | `string` | 否 | 未定义 | 若存在则为字符串；不强制非空。 |
| `author` | `string` | 否 | 未定义 | 若存在则为字符串；不强制非空。 |
| `runtime` | `'worker' \| 'iframe'` | 是 | 无 | 必须为 `worker` 或 `iframe`。 |
| `entry` | `string` | 是 | 无 | 必须是字符串且去除空白后非空；不能包含 `..`、不能以 `/` 或 `\` 开头；SDK 还会拒绝包含反斜杠的路径。 |
| `keywords` | `string[]` | 否 | 空数组 | 若提供则按元素转换为字符串；否则默认为空数组。 |
| `permissions` | `PluginPermission[]` | 否 | 空数组 | 若提供则必须是数组；每个元素必须是允许权限之一。未知权限会报错。 |
| `timeoutMs` | `number` | 否 | `5000` | 若提供则必须是数字且在 `100` 到 `60000` 之间。 |
| `homepage` | `string` | 否 | 未定义 | 若存在则为字符串；不强制非空。 |
| `license` | `string` | 否 | 未定义 | 若存在则为字符串；不强制非空。 |

注意：
- `validateManifest` 会将通过验证的字段统一转为对应类型，例如把 `keywords` 中所有元素转为字符串，把 `permissions` 保留为允许权限集合中的值。
- 未提供的可选字段在返回的 `manifest` 中可能为 `undefined`（如 `description`、`author`、`homepage`、`license`），也可能有默认值（如 `keywords` 为空数组、`permissions` 为空数组、`timeoutMs` 为 `5000`）。

**章节来源**
- [packages/plugin-sdk/src/manifest.ts:1-44](file://packages/plugin-sdk/src/manifest.ts#L1-L44)
- [packages/plugin-sdk/src/manifest.ts:46-109](file://packages/plugin-sdk/src/manifest.ts#L46-L109)

## 运行时模型：PluginRuntime
`PluginRuntime` 只有两个值：
- `worker`：表示插件以 Web Worker 的方式运行。适合执行纯计算、数据处理、编码解码等不需要浏览器 DOM 的任务。Worker 模式下可通过 `timeoutMs` 控制最长执行时间，避免阻塞主线程。
- `iframe`：表示插件以 iframe 沙箱方式运行。适合需要 HTML/CSS/JS 页面渲染能力的场景，例如 Markdown 预览、可视化界面等。

选择建议：
- 如果插件只是工具函数或数据处理逻辑，优先使用 `worker`。
- 如果插件需要提供用户界面、HTML 页面或与浏览器 UI 能力交互，使用 `iframe`。
- 不要为了“能访问更多 API”而随意扩大权限范围；应结合运行时能力和实际功能最小化申请权限。

**章节来源**
- [packages/plugin-sdk/src/manifest.ts:1-13](file://packages/plugin-sdk/src/manifest.ts#L1-L13)
- [plugins/examples/base64-worker/tool.manifest.json:1-13](file://plugins/examples/base64-worker/tool.manifest.json#L1-L13)
- [plugins/examples/markdown-preview/tool.manifest.json:1-17](file://plugins/examples/markdown-preview/tool.manifest.json#L1-L17)

## 权限模型：PluginPermission
当前支持的权限如下：

| 权限 | 作用域 | 使用限制与建议 |
|---|---|---|
| `clipboard-read` | 读取系统剪贴板内容 | 仅在插件确实需要读取剪贴板时申请；应避免频繁读取敏感信息。 |
| `clipboard-write` | 写入系统剪贴板内容 | 仅在插件确实需要复制输出内容时申请；应在用户明确触发操作后写入。 |
| `fs-read` | 读取本地文件系统 | 仅在需要读取文件时使用；需配合安装器的路径安全检查，避免访问任意路径。 |
| `fs-write` | 写入本地文件系统 | 高风险权限；仅当插件确需创建或修改文件时申请，并限制写入目标目录。 |
| `network` | 发起网络请求 | 用于调用外部 API 或下载资源；应限制目标域名或协议，避免意外外泄数据。 |
| `shell` | 执行 Shell 命令 | 高风险权限；应避免拼接用户输入直接执行命令，必要时做白名单校验。 |
| `storage` | 本地持久化存储 | 用于保存插件配置、缓存等；不应滥用存储用户敏感数据。 |

重要约束：
- `permissions` 是可选字段；如果不提供，SDK 会将其规范化为空数组。
- 任何不在允许集合中的权限都会导致验证失败。
- 权限只是清单声明；实际能力还受运行时、宿主应用和安全策略限制。

**章节来源**
- [packages/plugin-sdk/src/manifest.ts:1-13](file://packages/plugin-sdk/src/manifest.ts#L1-L13)
- [packages/plugin-sdk/src/manifest.ts:62-79](file://packages/plugin-sdk/src/manifest.ts#L62-L79)

## 清单验证流程：validateManifest
`validateManifest(input)` 接收任意输入，返回标准化结果。

### 输入与输出
- **输入**：`unknown`，通常是从 JSON 解析得到的对象。
- **输出**：`ManifestValidationResult`，包含：
  - `ok`：布尔值，表示是否通过验证。
  - `errors`：字符串数组，包含所有验证失败的错误消息。
  - `manifest`：通过验证时的规范化 `PluginManifestV1` 对象。

### 验证规则顺序
```mermaid
flowchart TD
    Start(["开始 validateManifest"]) --> CheckObject["检查输入是否为对象"]
    CheckObject -->|不是对象| ReturnError["返回失败与错误消息"]
    CheckObject -->|是对象| Schema["检查 schemaVersion 是否为 1"]
    Schema --> IdCheck["检查 id 是否为合法字符串"]
    IdCheck --> NameCheck["检查 name 是否非空字符串"]
    NameCheck --> VersionCheck["检查 version 是否符合语义化版本"]
    VersionCheck --> RuntimeCheck["检查 runtime 是否为 worker 或 iframe"]
    RuntimeCheck --> EntryCheck["检查 entry 是否为非空相对路径"]
    EntryCheck --> PermissionsCheck["检查 permissions 是否为允许权限数组"]
    PermissionsCheck --> TimeoutCheck["检查 timeoutMs 是否在 100 到 60000 之间"]
    TimeoutCheck --> HasErrors{"是否存在错误"}
    HasErrors -->|是| ReturnFail["返回失败结果"]
    HasErrors -->|否| Normalize["规范化并返回成功结果"]
```

**图表来源**
- [packages/plugin-sdk/src/manifest.ts:46-109](file://packages/plugin-sdk/src/manifest.ts#L46-L109)

### 关键验证细节
- 输入必须是非空的普通对象；否则直接返回失败。
- `schemaVersion` 必须等于 `1`。
- `id` 必须匹配 `[a-z0-9][a-z0-9._-]{1,63}`。
- `name` 必须是去除空白后非空的字符串。
- `version` 必须符合语义化版本格式。
- `runtime` 必须是 `worker` 或 `iframe`。
- `entry` 必须是去除空白后非空的字符串，且不能包含 `..`、不能以 `/` 或 `\` 开头。
- `permissions` 如果是数组，则每个元素必须在允许集合内；否则报告未知权限。
- `timeoutMs` 如果是数字，必须在 `100` 到 `60000` 之间。
- 通过验证后，`keywords`、`permissions` 会被规范化为数组，`timeoutMs` 默认值为 `5000`。

**章节来源**
- [packages/plugin-sdk/src/manifest.ts:46-109](file://packages/plugin-sdk/src/manifest.ts#L46-L109)

## 完整 manifest.json 示例
以下是仓库中已有的两个示例清单，可用于对照填写字段：

- Worker 示例：[base64-worker/tool.manifest.json](file://plugins/examples/base64-worker/tool.manifest.json#L1-L13)
- Iframe 示例：[markdown-preview/tool.manifest.json](file://plugins/examples/markdown-preview/tool.manifest.json#L1-L17)

它们展示了：
- 两种 `runtime` 值的用法。
- `entry` 指向 JS 文件或 HTML 文件。
- `keywords`、`permissions`、`timeoutMs`、`license` 等可选字段的配置方式。

开发者可在此基础上添加 `description`、`author`、`homepage` 等元数据，并根据插件能力按需添加权限。

**章节来源**
- [plugins/examples/base64-worker/tool.manifest.json:1-13](file://plugins/examples/base64-worker/tool.manifest.json#L1-L13)
- [plugins/examples/markdown-preview/tool.manifest.json:1-17](file://plugins/examples/markdown-preview/tool.manifest.json#L1-L17)

## 版本兼容性与迁移指南
### 当前版本
- 当前清单版本固定为 `schemaVersion: 1`。
- SDK 和桌面端安装器都要求该字段为 `1`。

### 向后兼容策略
- SDK 会在通过验证后规范化字段类型，因此即使 JSON 中的某些字段类型不够严格，只要能通过基础类型检查和正则校验，也会得到一致的 `PluginManifestV1`。
- 可选字段缺失时会有合理默认值：`keywords` 和 `permissions` 为空数组，`timeoutMs` 为 `5000`。
- 新增可选字段不会影响已有清单；旧清单仍可被接受。

### 迁移建议
- 如果从早期自定义清单迁移到 v1，应确保 `schemaVersion` 设为 `1`。
- 将 `id` 改为符合 `[a-z0-9][a-z0-9._-]{1,63}` 的小写标识符。
- 将 `version` 改为语义化版本格式。
- 明确设置 `runtime` 为 `worker` 或 `iframe`。
- 将 `entry` 改为相对路径，不使用 `..`、绝对路径或反斜杠。
- 如需访问剪贴板、文件系统、网络、Shell 或本地存储，再显式添加对应权限。
- 如需限制 Worker 执行时间，设置 `timeoutMs` 并在 `100` 到 `60000` 之间。

**章节来源**
- [packages/plugin-sdk/src/manifest.ts:1-44](file://packages/plugin-sdk/src/manifest.ts#L1-L44)
- [packages/plugin-sdk/src/manifest.ts:46-109](file://packages/plugin-sdk/src/manifest.ts#L46-L109)
- [apps/desktop/src-tauri/src/plugin_install.rs:27-96](file://apps/desktop/src-tauri/src/plugin_install.rs#L27-L96)

## 最佳实践
- 保持 `id` 简洁、稳定且唯一；一旦发布，尽量不再变更。
- 使用语义化版本号管理插件迭代。
- 只在确实需要的情况下申请权限，遵循最小权限原则。
- 使用 `worker` 处理纯计算任务，使用 `iframe` 处理需要 UI 的任务。
- 将 `timeoutMs` 设置为合理的上限，避免长时间阻塞。
- 使用相对路径作为 `entry`，避免路径穿越风险。
- 在插件代码中对用户输入进行校验，尤其是使用 `shell` 或 `fs-write` 权限时。
- 在清单中填写 `description`、`keywords`、`license` 等元数据，便于搜索和维护。

**章节来源**
- [packages/plugin-sdk/src/manifest.ts:1-13](file://packages/plugin-sdk/src/manifest.ts#L1-L13)
- [packages/plugin-sdk/src/manifest.ts:46-109](file://packages/plugin-sdk/src/manifest.ts#L46-L109)

## 故障排查
常见问题及原因：

| 现象 | 可能原因 | 处理方法 |
|---|---|---|
| 验证失败并提示 `id` 不符合规范 | `id` 包含大写字母、非法字符或长度不符合要求 | 改为以小写字母或数字开头，仅使用小写字母、数字、点、下划线、连字符，总长度不超过 64。 |
| 验证失败并提示 `name` 必填 | `name` 为空或只有空白字符 | 填写有意义的插件名称。 |
| 验证失败并提示 `version` 不符合语义化版本 | `version` 不是 `X.Y.Z` 格式 | 改为标准语义化版本，例如 `1.0.0`。 |
| 验证失败并提示 `runtime` 无效 | `runtime` 不是 `worker` 或 `iframe` | 选择正确的运行模式。 |
| 验证失败并提示 `entry` 路径不安全 | `entry` 包含 `..`、以 `/` 或 `\` 开头 | 改为相对路径，例如 `index.js` 或 `dist/main.js`。 |
| 验证失败并提示未知权限 | `permissions` 中包含不允许的值 | 只使用允许的权限枚举。 |
| 验证失败并提示 `timeoutMs` 超出范围 | `timeoutMs` 小于 `100` 或大于 `60000` | 设置在 `100` 到 `60000` 之间。 |
| 插件包在桌面端安装失败 | 包过大、条目路径穿越、绝对路径或清单缺少必填字段 | 检查包大小限制、清理路径中的 `..` 和绝对路径，并确保清单包含必要字段。 |

相关测试覆盖了典型场景：
- 接受合法的 worker 清单。
- 拒绝路径穿越和非法 `id`。
- 拒绝未知权限。

**章节来源**
- [packages/plugin-sdk/src/manifest.ts:46-109](file://packages/plugin-sdk/src/manifest.ts#L46-L109)
- [packages/plugin-sdk/src/manifest.test.ts:1-45](file://packages/plugin-sdk/src/manifest.test.ts#L1-L45)
- [apps/desktop/src-tauri/src/plugin_install.rs:1-137](file://apps/desktop/src-tauri/src/plugin_install.rs#L1-L137)

## 结论
oh-my-tools 的插件 Manifest API 通过 `PluginManifestV1` 定义了清晰的插件元数据模型，并通过 `validateManifest` 提供强一致的类型与格式校验。`PluginRuntime` 明确区分 worker 与 iframe 两种运行环境，`PluginPermission` 限定可申请的权限集合。桌面端安装器进一步对插件包大小、清单字段和条目路径进行安全校验，形成从开发端到运行端的完整保护链。

对于插件开发者而言，最重要的原则是：
- 正确填写必填字段。
- 使用最小权限。
- 使用安全的相对路径。
- 根据功能选择合适的运行时。
- 使用语义化版本管理迭代。