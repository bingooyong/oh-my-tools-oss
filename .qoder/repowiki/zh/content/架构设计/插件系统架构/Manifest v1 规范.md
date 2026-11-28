# Manifest v1 规范

<cite>
**本文引用的文件**   
- [packages/plugin-sdk/src/manifest.ts](file://packages/plugin-sdk/src/manifest.ts)
- [packages/plugin-sdk/src/manifest.test.ts](file://packages/plugin-sdk/src/manifest.test.ts)
- [apps/desktop/src-tauri/src/plugin_install.rs](file://apps/desktop/src-tauri/src/plugin_install.rs)
- [plugins/examples/base64-worker/tool.manifest.json](file://plugins/examples/base64-worker/tool.manifest.json)
- [plugins/examples/markdown-preview/tool.manifest.json](file://plugins/examples/markdown-preview/tool.manifest.json)
- [plugins/examples/base64-worker/index.js](file://plugins/examples/base64-worker/index.js)
- [plugins/examples/markdown-preview/index.html](file://plugins/examples/markdown-preview/index.html)
- [docs/01-architecture/plugins.md](file://docs/01-architecture/plugins.md)
</cite>

## 目录
1. [简介](#简介)
2. [项目结构中的插件清单位置](#项目结构中的插件清单位置)
3. [核心概念与运行时模型](#核心概念与运行时模型)
4. [tool.manifest.json 完整字段参考](#toolmanifestjson-完整字段参考)
5. [验证规则与错误处理](#验证规则与错误处理)
6. [TypeScript 类型定义与 JSON Schema 对应关系](#typescript-类型定义与-json-schema-对应关系)
7. [Rust 端安装期校验实现](#rust-端安装期校验实现)
8. [示例清单解析](#示例清单解析)
9. [常见配置模式与最佳实践](#常见配置模式与最佳实践)
10. [依赖关系与架构总览](#依赖关系与架构总览)
11. [故障排查指南](#故障排查指南)
12. [结论](#结论)

## 简介
本文件为 oh-my-tools 插件系统的 **Manifest v1 规范**，聚焦 `tool.manifest.json` 的完整语义、字段约束、验证流程以及 Rust 与 TypeScript 两端的实现差异。该规范适用于两类插件运行时：
- Worker 插件：以 JavaScript Worker 形式运行，适合纯计算型工具，如 Base64 编解码。
- Iframe 插件：以沙箱 iframe HTML 页面形式运行，适合需要 DOM、可视化或富交互的工具，如 Markdown 预览。

一个插件包通常由 zip 压缩包构成，其中至少包含：
- `tool.manifest.json`：描述插件元数据、权限、入口和运行时。
- 一个或多个实际资源文件，例如 `index.js` 或 `index.html`。

```mermaid
flowchart TD
    Zip["插件包 zip"] --> Manifest["读取 tool.manifest.json"]
    Manifest --> RustValidate["Rust 安装期校验"]
    RustValidate --> InstallDir["写入安装目录"]
    InstallDir --> RuntimeChoice{"运行时类型"}
    RuntimeChoice -->|worker| WorkerRuntime["Worker 运行时"]
    RuntimeChoice -->|iframe| IFrameRuntime["Iframe 沙箱宿主"]
```

**图表来源**
- [docs/01-architecture/plugins.md:1-15](file://docs/01-architecture/plugins.md#L1-L15)

**章节来源**
- [docs/01-architecture/plugins.md:1-15](file://docs/01-architecture/plugins.md#L1-L15)

## 项目结构中的插件清单位置
仓库中已经包含两个可直接作为参考的示例插件：
- `plugins/examples/base64-worker/tool.manifest.json`：Worker 插件示例。
- `plugins/examples/markdown-preview/tool.manifest.json`：Iframe 插件示例。

这两个示例展示了最小可用清单与典型扩展字段的写法，包括 `description`、`keywords`、`permissions`、`timeoutMs` 和 `license`。

**章节来源**
- [plugins/examples/base64-worker/tool.manifest.json:1-13](file://plugins/examples/base64-worker/tool.manifest.json#L1-L13)
- [plugins/examples/markdown-preview/tool.manifest.json:1-17](file://plugins/examples/markdown-preview/tool.manifest.json#L1-L17)

## 核心概念与运行时模型
Manifest v1 的核心是声明式描述一个插件“是什么”“如何加载”“需要什么权限”。

| 概念 | 含义 |
|---|---|
| 插件标识符 `id` | 插件的唯一字符串标识，用于内部路由、日志、调试及消息协议。 |
| 名称 `name` | 面向用户展示的名称，不能为空。 |
| 版本 `version` | 使用语义化版本格式，便于升级、兼容性和发布管理。 |
| 运行时 `runtime` | 决定插件加载方式：`worker` 或 `iframe`。 |
| 入口 `entry` | 相对于插件包根目录的资源路径，必须相对且不可越界。 |
| 权限 `permissions` | 可选的权限列表，限制插件可访问的能力范围。 |
| 超时 `timeoutMs` | Worker 插件最大执行时间（毫秒），默认值为 5000。 |
| 元数据 | `description`、`author`、`homepage`、`license`、`keywords` 等增强可读性的可选字段。 |

```mermaid
classDiagram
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

    class PluginRuntime {
    }
    class PluginPermission {
    }

    PluginManifestV1 --> PluginRuntime : "使用"
    PluginManifestV1 --> PluginPermission : "引用"
```

**图表来源**
- [packages/plugin-sdk/src/manifest.ts:3-26](file://packages/plugin-sdk/src/manifest.ts#L3-L26)

**章节来源**
- [packages/plugin-sdk/src/manifest.ts:3-26](file://packages/plugin-sdk/src/manifest.ts#L3-L26)

## tool.manifest.json 完整字段参考
下表给出 Manifest v1 的全部字段及其约束。

| 字段 | 类型 | 必需性 | 默认值 | 说明与约束 |
|---|---|---:|---:|---|
| `schemaVersion` | number | 是 | 无 | 当前固定为 `1`，用于识别清单版本。 |
| `id` | string | 是 | 无 | 必须以字母或小写数字开头，长度最多 64；只能包含小写字母、数字、点、下划线、连字符。 |
| `name` | string | 是 | 无 | 非空字符串，去除首尾空白后仍需有效。 |
| `version` | string | 是 | 无 | 必须符合语义化版本格式，主版本、次版本、修订号均为数字，后可带预发布标签。 |
| `description` | string | 否 | 无 | 插件描述文本。 |
| `author` | string | 否 | 无 | 作者信息。 |
| `runtime` | enum | 是 | 无 | 只能是 `worker` 或 `iframe`。 |
| `entry` | string | 是 | 无 | 插件入口路径；必须是相对路径，不能包含 `..`、不能以 `/` 或 `\` 开头。 |
| `keywords` | string[] | 否 | 空数组 | 关键词数组，会被规范化为字符串数组。 |
| `permissions` | string[] | 否 | 空数组 | 权限数组，仅允许白名单中的值。 |
| `timeoutMs` | number | 否 | 5000 | Worker 插件最大执行时间，取值范围 100 到 60000。 |
| `homepage` | string | 否 | 无 | 插件主页链接。 |
| `license` | string | 否 | 无 | 许可证标识。 |

允许的权限值如下：
- `clipboard-read`
- `clipboard-write`
- `fs-read`
- `fs-write`
- `network`
- `shell`
- `storage`

**章节来源**
- [packages/plugin-sdk/src/manifest.ts:3-26](file://packages/plugin-sdk/src/manifest.ts#L3-L26)
- [packages/plugin-sdk/src/manifest.ts:42-57](file://packages/plugin-sdk/src/manifest.ts#L42-L57)

## 验证规则与错误处理
Manifest 在 TypeScript SDK 中通过 `validateManifest` 进行严格校验，并在 Rust 安装阶段进行安全相关校验。两者职责略有不同：

### TypeScript 端校验重点
- 输入必须是对象。
- `schemaVersion` 必须等于 `1`。
- `id` 必须符合正则表达式。
- `name` 必须是非空字符串。
- `version` 必须符合语义化版本格式。
- `runtime` 必须是 `worker` 或 `iframe`。
- `entry` 必须是相对路径，不允许绝对路径、父目录跳转和反斜杠。
- `permissions` 必须是数组，且每个元素属于白名单。
- `timeoutMs` 必须是 100 到 60000 之间的数字。
- 成功时返回标准化后的 `PluginManifestV1` 对象，缺失可选字段会使用默认值。

### Rust 端校验重点
- 从 zip 中解析 `tool.manifest.json`。
- 检查 `schemaVersion` 是否为 `1`。
- 检查 `id`、`name`、`version` 是否非空。
- 检查 `runtime` 是否为 `worker` 或 `iframe`。
- 对 `entry` 做路径遍历防护：拒绝绝对路径、父目录跳转、空路径、含空字节的路径。
- 限制插件包大小和单个条目大小。

```mermaid
flowchart TD
    Start["收到 manifest 输入"] --> IsObject["是否对象"]
    IsObject -->|否| ErrorNotObject["返回失败：不是对象"]
    IsObject -->|是| CheckSchema["检查 schemaVersion"]
    CheckSchema --> IdCheck["检查 id 格式"]
    IdCheck --> NameCheck["检查 name 是否非空"]
    NameCheck --> VersionCheck["检查 version 是否符合语义化版本"]
    VersionCheck --> RuntimeCheck["检查 runtime 是否 worker 或 iframe"]
    RuntimeCheck --> EntryCheck["检查 entry 是否相对路径"]
    EntryCheck --> PermissionsCheck["检查 permissions 白名单"]
    PermissionsCheck --> TimeoutCheck["检查 timeoutMs 范围"]
    TimeoutCheck --> Success["返回标准化后的 manifest"]
```

**图表来源**
- [packages/plugin-sdk/src/manifest.ts:35-93](file://packages/plugin-sdk/src/manifest.ts#L35-L93)

**章节来源**
- [packages/plugin-sdk/src/manifest.ts:35-109](file://packages/plugin-sdk/src/manifest.ts#L35-L109)
- [apps/desktop/src-tauri/src/plugin_install.rs:20-104](file://apps/desktop/src-tauri/src/plugin_install.rs#L20-L104)

## TypeScript 类型定义与 JSON Schema 对应关系
`packages/plugin-sdk/src/manifest.ts` 同时提供 TypeScript 类型和运行时验证函数，这相当于一个轻量级、代码化的 JSON Schema：

| TypeScript 类型或逻辑 | 对应 JSON 语义 |
|---|---|
| `PluginRuntime = 'worker' | 'iframe'` | `runtime` 枚举字段。 |
| `PluginPermission` 联合类型 | `permissions` 白名单数组。 |
| `PluginManifestV1` 接口 | 顶层 manifest 对象结构。 |
| `ID_RE` 正则 | `id` 的字符集和长度约束。 |
| `SEMVER_RE` 正则 | `version` 的语义化版本约束。 |
| `validateManifest` 返回值 | 校验结果对象，包含 `ok`、`errors` 和可选的标准化 `manifest`。 |

```mermaid
graph TB
    Types["TypeScript 类型定义"] --> Validate["validateManifest 校验函数"]
    Validate --> Result["ManifestValidationResult"]
    Types --> Manifest["PluginManifestV1"]
    Validate --> Normalized["标准化后的 manifest 对象"]
```

**图表来源**
- [packages/plugin-sdk/src/manifest.ts:3-26](file://packages/plugin-sdk/src/manifest.ts#L3-L26)
- [packages/plugin-sdk/src/manifest.ts:35-109](file://packages/plugin-sdk/src/manifest.ts#L35-L109)

**章节来源**
- [packages/plugin-sdk/src/manifest.ts:3-26](file://packages/plugin-sdk/src/manifest.ts#L3-L26)
- [packages/plugin-sdk/src/manifest.ts:35-109](file://packages/plugin-sdk/src/manifest.ts#L35-L109)

## Rust 端安装期校验实现
Rust 模块负责在安装阶段保护文件系统，防止恶意 zip 条目逃逸安装目录。其关键行为如下：

- `MAX_PACKAGE_BYTES`：插件包最大 5 MiB。
- `MAX_ENTRY_BYTES`：单个条目最大 2 MiB。
- `validate_entry_path`：拒绝空路径、绝对路径、父目录跳转、根组件、前缀组件和空字节。
- `validate_package_size`：超过大小限制则报错。
- `validate_manifest_json`：先反序列化，再检查 `schemaVersion`、必填字段、运行时类型，最后调用 `validate_entry_path` 校验入口路径。

```mermaid
flowchart TD
    RawZip["zip 包内容"] --> ParseJson["解析 tool.manifest.json"]
    ParseJson --> Deserialize["反序列化为 PluginManifestV1"]
    Deserialize --> BasicChecks["检查 schemaVersion、id、name、version、runtime"]
    BasicChecks --> EntryPath["validate_entry_path(entry)"]
    EntryPath --> PathOk{"路径安全？"}
    PathOk -->|否| InstallError["返回安装错误"]
    PathOk -->|是| OkManifest["返回已校验 manifest"]
```

**图表来源**
- [apps/desktop/src-tauri/src/plugin_install.rs:10-104](file://apps/desktop/src-tauri/src/plugin_install.rs#L10-L104)

**章节来源**
- [apps/desktop/src-tauri/src/plugin_install.rs:10-104](file://apps/desktop/src-tauri/src/plugin_install.rs#L10-L104)

## 示例清单解析

### 简单 Worker 插件：Base64 转换
示例清单位于 `plugins/examples/base64-worker/tool.manifest.json`，其特点是：
- 使用 `worker` 运行时。
- 入口为 `index.js`。
- 声明了关键词、权限数组和许可证。
- 将超时设置为 3000 毫秒，体现短任务场景。

对应的 Worker 脚本 `plugins/examples/base64-worker/index.js` 实现了：
- 协议版本检查。
- ping/pong 健康探测。
- invoke 方法分发。
- encode/decode 两种 Base64 操作。
- 错误消息统一通过消息协议返回。

```mermaid
sequenceDiagram
    participant Host as "宿主应用"
    participant Worker as "Base64 Worker"
    participant Manifest as "tool.manifest.json"

    Host->>Manifest: 加载并解析清单
    Host->>Worker: 启动 worker 并发送 protocolVersion=1
    Worker-->>Host: pong 或 ready
    Host->>Worker: 发送 invoke，method=encode/decode
    Worker-->>Host: 返回 result 或 error
```

**图表来源**
- [plugins/examples/base64-worker/tool.manifest.json:1-13](file://plugins/examples/base64-worker/tool.manifest.json#L1-L13)
- [plugins/examples/base64-worker/index.js:1-37](file://plugins/examples/base64-worker/index.js#L1-L37)

**章节来源**
- [plugins/examples/base64-worker/tool.manifest.json:1-13](file://plugins/examples/base64-worker/tool.manifest.json#L1-L13)
- [plugins/examples/base64-worker/index.js:1-37](file://plugins/examples/base64-worker/index.js#L1-L37)

### 复杂 Iframe 插件：Markdown 预览
示例清单位于 `plugins/examples/markdown-preview/tool.manifest.json`，其特点是：
- 使用 `iframe` 运行时。
- 入口为 `index.html`。
- 没有声明敏感权限，适合纯前端渲染场景。
- 使用默认或自定义超时。

对应的 HTML 页面 `plugins/examples/markdown-preview/index.html` 实现了：
- 从 URL 参数获取 `sessionId`。
- 监听宿主发来的 `message`。
- 对输入内容进行基础 HTML 转义，避免直接注入危险内容。
- 向宿主发送 `ready` 和 `result` 消息。

```mermaid
sequenceDiagram
    participant Host as "宿主应用"
    participant Frame as "Iframe 页面"
    participant Manifest as "tool.manifest.json"

    Host->>Manifest: 加载并解析清单
    Host->>Frame: 打开 iframe 并传入 sessionId
    Frame-->>Host: 发送 ready
    Host->>Frame: 发送 invoke，包含 text
    Frame->>Frame: 转义并渲染
    Frame-->>Host: 返回 result
```

**图表来源**
- [plugins/examples/markdown-preview/tool.manifest.json:1-17](file://plugins/examples/markdown-preview/tool.manifest.json#L1-L17)
- [plugins/examples/markdown-preview/index.html:1-27](file://plugins/examples/markdown-preview/index.html#L1-L27)

**章节来源**
- [plugins/examples/markdown-preview/tool.manifest.json:1-17](file://plugins/examples/markdown-preview/tool.manifest.json#L1-L17)
- [plugins/examples/markdown-preview/index.html:1-27](file://plugins/examples/markdown-preview/index.html#L1-L27)

## 常见配置模式与最佳实践
| 场景 | 推荐配置模式 | 注意事项 |
|---|---|---|
| 纯计算工具 | 使用 `runtime: "worker"`，入口为 `.js` 文件。 | 控制 `timeoutMs`，避免长时间阻塞。 |
| 富交互工具 | 使用 `runtime: "iframe"`，入口为 `.html` 文件。 | 注意 XSS 防护，对用户输入进行转义或安全渲染。 |
| 文件读写工具 | 在 `permissions` 中添加 `fs-read` 或 `fs-write`。 | 只申请必要权限，保持最小权限原则。 |
| 剪贴板工具 | 添加 `clipboard-read` 或 `clipboard-write`。 | 明确告知用户剪贴板访问行为。 |
| 网络请求工具 | 添加 `network`。 | 避免暴露敏感凭据；必要时配合后端代理。 |
| 系统命令工具 | 添加 `shell`。 | 严格限制命令白名单，防止任意命令执行。 |
| 本地缓存工具 | 添加 `storage`。 | 控制缓存大小，避免占用过多磁盘空间。 |
| 多语言插件 | 使用 `description`、`keywords`、`homepage` 提升可发现性。 | `keywords` 应简洁、准确。 |
| 开源插件 | 填写 `license`。 | 使用标准许可证标识，便于合规审查。 |
| 插件标识符 | 使用小写字母、数字、点、下划线、连字符组成的唯一 `id`。 | 不要使用大写字母、空格或非法起始字符。 |
| 版本号管理 | 使用语义化版本 `X.Y.Z`。 | 升级时应考虑向后兼容，避免破坏已有调用方。 |

**章节来源**
- [packages/plugin-sdk/src/manifest.ts:3-26](file://packages/plugin-sdk/src/manifest.ts#L3-L26)
- [plugins/examples/base64-worker/tool.manifest.json:1-13](file://plugins/examples/base64-worker/tool.manifest.json#L1-L13)
- [plugins/examples/markdown-preview/tool.manifest.json:1-17](file://plugins/examples/markdown-preview/tool.manifest.json#L1-L17)

## 依赖关系与架构总览
Manifest v1 在整个插件生命周期中的作用如下：
1. 插件开发者编写 `tool.manifest.json` 和对应入口文件。
2. TypeScript SDK 提供类型定义和 `validateManifest`，用于开发期和前端校验。
3. Rust 安装器解压 zip，校验清单和路径安全性，然后写入安装目录。
4. 宿主应用根据 `runtime` 选择 Worker 或 iframe 运行时加载插件。

```mermaid
graph TB
    Dev["插件开发者"] --> ManifestFile["tool.manifest.json"]
    ManifestFile --> TSValidate["@tooldock/plugin-sdk 校验"]
    ManifestFile --> RustInstall["Tauri 安装器校验"]
    TSValidate --> Preview["开发期预览与提示"]
    RustInstall --> InstallDir["安装目录"]
    InstallDir --> Runtime["运行时加载"]
    Runtime --> Worker["Worker 插件"]
    Runtime --> IFrame["Iframe 插件"]
```

**图表来源**
- [docs/01-architecture/plugins.md:1-15](file://docs/01-architecture/plugins.md#L1-L15)
- [packages/plugin-sdk/src/manifest.ts:3-26](file://packages/plugin-sdk/src/manifest.ts#L3-L26)
- [apps/desktop/src-tauri/src/plugin_install.rs:10-104](file://apps/desktop/src-tauri/src/plugin_install.rs#L10-L104)

**章节来源**
- [docs/01-architecture/plugins.md:1-15](file://docs/01-architecture/plugins.md#L1-L15)
- [packages/plugin-sdk/src/manifest.ts:3-26](file://packages/plugin-sdk/src/manifest.ts#L3-L26)
- [apps/desktop/src-tauri/src/plugin_install.rs:10-104](file://apps/desktop/src-tauri/src/plugin_install.rs#L10-L104)

## 故障排查指南

### 清单被拒绝：不是对象或缺少必填字段
**可能原因**
- manifest 不是 JSON 对象。
- `schemaVersion` 不是 `1`。
- `id`、`name`、`version`、`runtime`、`entry` 缺失或类型不正确。

**排查建议**
- 确认 `schemaVersion` 为数字 `1`。
- 确认 `id` 符合小写字母和有限字符集合。
- 确认 `name` 不为空。
- 确认 `version` 符合语义化版本格式。
- 确认 `runtime` 是 `worker` 或 `iframe`。
- 确认 `entry` 存在且为字符串。

**章节来源**
- [packages/plugin-sdk/src/manifest.ts:35-57](file://packages/plugin-sdk/src/manifest.ts#L35-L57)
- [apps/desktop/src-tauri/src/plugin_install.rs:84-104](file://apps/desktop/src-tauri/src/plugin_install.rs#L84-L104)

### 入口路径被拒绝：路径遍历或绝对路径
**可能原因**
- `entry` 包含 `..`。
- `entry` 以 `/` 或 `\` 开头。
- Rust 端检测到父目录组件、绝对路径或空路径。

**排查建议**
- 使用相对路径，如 `index.js` 或 `dist/worker.js`。
- 不要引用上级目录。
- 不要在 Windows 上使用反斜杠作为入口路径分隔符。

**章节来源**
- [packages/plugin-sdk/src/manifest.ts:53-57](file://packages/plugin-sdk/src/manifest.ts#L53-L57)
- [apps/desktop/src-tauri/src/plugin_install.rs:44-76](file://apps/desktop/src-tauri/src/plugin_install.rs#L44-L76)

### 权限字段报错：未知权限
**可能原因**
- `permissions` 中包含不在白名单中的值。
- `permissions` 不是数组。

**排查建议**
- 只使用 `clipboard-read`、`clipboard-write`、`fs-read`、`fs-write`、`network`、`shell`、`storage`。
- 如果不需要任何权限，使用空数组。
- 确保 `permissions` 是数组而非字符串或其他类型。

**章节来源**
- [packages/plugin-sdk/src/manifest.ts:57-71](file://packages/plugin-sdk/src/manifest.ts#L57-L71)

### 超时设置不生效或被拒绝
**可能原因**
- `timeoutMs` 不是数字。
- `timeoutMs` 小于 100 或大于 60000。

**排查建议**
- 将 `timeoutMs` 设置在 100 到 60000 之间。
- 对于简单计算，可使用较短超时，如 1000 到 5000。
- 对于复杂任务，可适当提高上限，但不要接近 60000。

**章节来源**
- [packages/plugin-sdk/src/manifest.ts:71-77](file://packages/plugin-sdk/src/manifest.ts#L71-L77)

### 测试用例覆盖的关键边界
仓库中的测试覆盖了以下场景：
- 接受合法的 Worker 插件清单。
- 拒绝路径遍历入口和非法 `id`。
- 拒绝未知权限。

这些测试可作为编写新清单时的自检清单。

**章节来源**
- [packages/plugin-sdk/src/manifest.test.ts:1-45](file://packages/plugin-sdk/src/manifest.test.ts#L1-L45)

## 结论
Manifest v1 是一个简洁但严谨的插件描述契约。它通过 TypeScript 类型定义、运行时校验和 Rust 安装期安全校验共同保证：
- 插件元数据清晰可读。
- 插件入口路径安全可控。
- 插件权限最小化。
- 插件运行时可预测。

在实际开发中，建议：
- 优先从现有示例插件出发复制清单结构。
- 严格按字段参考表填写必填字段。
- 仅声明必要的权限。
- 使用语义化版本管理插件升级。
- 在 Worker 插件中控制执行时间，在 Iframe 插件中做好输入过滤和输出转义。