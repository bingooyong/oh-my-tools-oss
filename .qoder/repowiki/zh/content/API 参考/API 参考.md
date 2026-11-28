# API 参考

<cite>
**本文引用的文件**   
- [manifest.ts](file://packages/plugin-sdk/src/manifest.ts)
- [worker-protocol.ts](file://packages/plugin-sdk/src/worker-protocol.ts)
- [worker-runtime.ts](file://packages/plugin-sdk/src/worker-runtime.ts)
- [index.ts](file://packages/plugin-sdk/src/index.ts)
- [lib.rs](file://apps/desktop/src-tauri/src/lib.rs)
- [plugin_install.rs](file://apps/desktop/src-tauri/src/plugin_install.rs)
- [tauri.conf.json](file://apps/desktop/src-tauri/tauri.conf.json)
- [tool.manifest.json（Base64 Worker）](file://plugins/examples/base64-worker/tool.manifest.json)
- [tool.manifest.json（Markdown Iframe）](file://plugins/examples/markdown-preview/tool.manifest.json)
- [index.js（Base64 Worker 示例）](file://plugins/examples/base64-worker/index.js)
- [tools.types.ts](file://apps/web/src/tools/tools.types.ts)
- [tool.ts](file://apps/web/src/tools/tool.ts)
- [ADR 0005：工具注册表](file://docs/adr/0005-tool-registry.md)
- [ADR 0006：Worker 优先插件运行时](file://docs/adr/0006-plugin-runtime.md)
</cite>

## 目录

1. [引言](#引言)
2. [项目结构](#项目结构)
3. [核心 API 总览](#核心-api-总览)
4. [插件清单 Manifest API](#插件清单-manifest-api)
5. [Worker 通信协议](#worker-通信协议)
6. [插件运行时与权限模型](#插件运行时与权限模型)
7. [Tauri IPC 与桌面能力](#tauri-ipc-与桌面能力)
8. [Web 前端工具类型定义](#web-前端工具类型定义)
9. [API 调用流程](#api-调用流程)
10. [错误处理模式](#错误处理模式)
11. [版本兼容性与迁移指南](#版本兼容性与迁移指南)
12. [最佳实践](#最佳实践)
13. [故障排查](#故障排查)
14. [结论](#结论)

## 引言

oh-my-tools 的插件体系围绕三类接口展开：

- **插件清单 Manifest API**：描述插件身份、运行时类型、入口文件和权限。
- **Worker 通信协议**：主机进程与 Worker 插件之间通过 `postMessage` 交换结构化消息。
- **Tauri IPC 与桌面能力**：提供托盘菜单、全局快捷键、窗口控制等系统级交互。
- **Web 前端工具类型定义**：为内置工具页面提供统一的工具描述和注册方式。

本 API 参考文档面向两类读者：

| 读者角色 | 关注点 |
| --- | --- |
| 插件开发者 | Manifest 字段、Worker 消息格式、方法调用、取消与超时、权限限制。 |
| 系统集成开发者 | Tauri 事件、窗口控制、CSP 配置、安装路径校验和安全约束。 |

当前实现以 **Worker 优先** 为核心策略，Iframe 作为浏览器沙箱扩展方向；原生二进制动态加载不在第一阶段范围内。

**章节来源**
- [ADR 0006：Worker 优先插件运行时:1-15](file://docs/adr/0006-plugin-runtime.md#L1-L15)

## 项目结构

```mermaid
graph TB
    subgraph "插件 SDK"
        M["manifest.ts<br/>Manifest 类型与验证"]
        P["worker-protocol.ts<br/>请求与响应类型"]
        R["worker-runtime.ts<br/>插件运行时"]
        I["index.ts<br/>公共导出"]
    end

    subgraph "桌面应用"
        L["lib.rs<br/>Tauri 启动、托盘、快捷键"]
        PI["plugin_install.rs<br/>插件包安装与安全校验"]
        C["tauri.conf.json<br/>窗口、安全 CSP、构建配置"]
    end

    subgraph "Web 前端"
        TT["tools.types.ts<br/>Tool 类型"]
        TD["tool.ts<br/>defineTool 包装"]
    end

    subgraph "插件示例"
        BM["base64 worker manifest"]
        IM["markdown iframe manifest"]
        BJ["base64 worker index.js"]
    end

    I --> M
    I --> P
    I --> R
    L --> PI
    L --> C
    BM --> M
    IM --> M
    BJ --> P
    TD --> TT
```

**图表来源**
- [manifest.ts:1-109](file://packages/plugin-sdk/src/manifest.ts#L1-L109)
- [worker-protocol.ts:1-53](file://packages/plugin-sdk/src/worker-protocol.ts#L1-L53)
- [worker-runtime.ts:1-108](file://packages/plugin-sdk/src/worker-runtime.ts#L1-L108)
- [index.ts:1-3](file://packages/plugin-sdk/src/index.ts#L1-L3)
- [lib.rs:1-194](file://apps/desktop/src-tauri/src/lib.rs#L1-L194)
- [plugin_install.rs:1-137](file://apps/desktop/src-tauri/src/plugin_install.rs#L1-L137)
- [tauri.conf.json:1-41](file://apps/desktop/src-tauri/tauri.conf.json#L1-L41)
- [tools.types.ts:1-20](file://apps/web/src/tools/tools.types.ts#L1-L20)
- [tool.ts:1-13](file://apps/web/src/tools/tool.ts#L1-L13)

**章节来源**
- [index.ts:1-3](file://packages/plugin-sdk/src/index.ts#L1-L3)
- [ADR 0006：Worker 优先插件运行时:1-15](file://docs/adr/0006-plugin-runtime.md#L1-L15)

## 核心 API 总览

| API 类别 | 主要职责 | 关键类型或函数 |
| --- | --- | --- |
| Manifest 验证 | 校验插件清单并规范化字段 | `PluginManifestV1`、`validateManifest` |
| Worker 协议 | 定义 Host 与 Worker 的消息格式 | `WorkerRequest`、`WorkerResponse` |
| Worker 运行时 | 注册方法、执行超时、取消、权限检查 | `PluginWorkerRuntime` |
| 插件安装校验 | 校验压缩包大小、路径遍历、Manifest | `validate_entry_path`、`validate_manifest_json` |
| Tauri 桌面能力 | 托盘菜单、全局快捷键、窗口控制 | `run`、托盘事件、窗口事件 |
| Web 工具类型 | 描述前端工具元数据 | `Tool`、`ToolCategory`、`defineTool` |

这些 API 共同构成 oh-my-tools 的插件生态边界：

1. 插件通过 `tool.manifest.json` 声明自身。
2. Host 在加载前校验 Manifest 和安装包。
3. Worker 插件通过标准消息协议接收调用并返回结果。
4. 前端使用统一 `Tool` 类型展示工具元数据。
5. Tauri 负责桌面外壳能力，不直接承担业务逻辑。

**章节来源**
- [manifest.ts:1-109](file://packages/plugin-sdk/src/manifest.ts#L1-L109)
- [worker-protocol.ts:1-53](file://packages/plugin-sdk/src/worker-protocol.ts#L1-L53)
- [worker-runtime.ts:1-108](file://packages/plugin-sdk/src/worker-runtime.ts#L1-L108)
- [plugin_install.rs:1-137](file://apps/desktop/src-tauri/src/plugin_install.rs#L1-L137)
- [tools.types.ts:1-20](file://apps/web/src/tools/tools.types.ts#L1-L20)

## 插件清单 Manifest API

### 清单文件名与位置

插件清单固定文件名为 `tool.manifest.json`。示例插件位于 `plugins/examples` 下，分别覆盖 Worker 和 Iframe 两种运行时。

**章节来源**
- [manifest.ts:26-27](file://packages/plugin-sdk/src/manifest.ts#L26-L27)
- [tool.manifest.json（Base64 Worker）:1-13](file://plugins/examples/base64-worker/tool.manifest.json#L1-L13)
- [tool.manifest.json（Markdown Iframe）:1-17](file://plugins/examples/markdown-preview/tool.manifest.json#L1-L17)

### 顶层字段定义

| 字段 | 类型 | 是否必需 | 默认值 | 说明 |
| --- | --- | ---: | ---: | --- |
| `schemaVersion` | `1` | 是 | 无 | 当前仅支持版本 `1`。 |
| `id` | 字符串 | 是 | 无 | 插件唯一标识，必须以小写字母数字开头，长度最多 64，允许 `.`、`_`、`-`。 |
| `name` | 字符串 | 是 | 无 | 人类可读名称，不能为空或纯空白。 |
| `version` | 字符串 | 是 | 无 | 必须符合语义化版本 `X.Y.Z`，可带预发布标签。 |
| `description` | 字符串 | 否 | 未定义 | 插件描述。 |
| `author` | 字符串 | 否 | 未定义 | 作者信息。 |
| `runtime` | `'worker' \| 'iframe'` | 是 | 无 | 插件运行环境。 |
| `entry` | 字符串 | 是 | 无 | 插件入口文件路径，必须是相对路径，不允许 `..`、绝对根路径和反斜杠。 |
| `keywords` | 字符串数组 | 否 | `[]` | 用于搜索和分类的关键词。 |
| `permissions` | 权限数组 | 否 | `[]` | 可选权限列表。 |
| `timeoutMs` | 数字 | 否 | `5000` | Worker 工具最大执行时间，范围 100 到 60000 毫秒。 |
| `homepage` | 字符串 | 否 | 未定义 | 插件主页地址。 |
| `license` | 字符串 | 否 | 未定义 | 许可证标识。 |

### 运行时类型

| 运行时 | 含义 | 适用场景 |
| --- | --- | --- |
| `worker` | 使用浏览器 Worker 或类 Worker 运行时。 | 计算型、转换型、无 DOM 依赖的工具。 |
| `iframe` | 使用浏览器 Iframe 沙箱。 | 需要渲染 HTML、预览、富文本等界面能力的工具。 |

### 权限模型

当前支持的权限如下：

| 权限 | 含义 |
| --- | --- |
| `clipboard-read` | 读取剪贴板。 |
| `clipboard-write` | 写入剪贴板。 |
| `fs-read` | 读取文件系统。 |
| `fs-write` | 写入文件系统。 |
| `network` | 发起网络请求。 |
| `shell` | 调用系统 Shell。 |
| `storage` | 访问持久化存储。 |

若声明了未识别的权限，Manifest 验证会报错。

### Manifest 验证规则

`validateManifest` 的执行流程如下：

```mermaid
flowchart TD
    Start(["输入 unknown"]) --> IsObject{"是否为对象？"}
    IsObject -->|否| FailObject["返回失败：清单必须是对象"]
    IsObject -->|是| CheckSchema["检查 schemaVersion"]
    CheckSchema --> CheckId["校验 id 正则"]
    CheckId --> CheckName["检查 name 非空"]
    CheckName --> CheckVersion["校验 semver 版本"]
    CheckVersion --> CheckRuntime["检查 runtime 是否为 worker 或 iframe"]
    CheckRuntime --> CheckEntry["校验 entry 路径"]
    CheckEntry --> CheckPermissions{"是否存在 permissions？"}
    CheckPermissions -->|否| CheckTimeout["检查 timeoutMs"]
    CheckPermissions -->|是| ValidatePermissions["校验每个权限是否在白名单"]
    ValidatePermissions --> CheckTimeout
    CheckTimeout --> HasErrors{"是否有错误？"}
    HasErrors -->|是| ReturnFail["返回失败及错误列表"]
    HasErrors -->|否| Normalize["规范化输出字段"]
    Normalize --> ReturnOk["返回成功与规范化后的 manifest"]
```

**图表来源**
- [manifest.ts:28-109](file://packages/plugin-sdk/src/manifest.ts#L28-L109)

**章节来源**
- [manifest.ts:1-109](file://packages/plugin-sdk/src/manifest.ts#L1-L109)

## Worker 通信协议

### 协议版本

协议版本常量定义为 `1`。Worker 示例中显式检查 `protocolVersion`，若不一致则返回协议错误。

**章节来源**
- [worker-protocol.ts:1-10](file://packages/plugin-sdk/src/worker-protocol.ts#L1-L10)
- [index.js:9-14](file://plugins/examples/base64-worker/index.js#L9-L14)

### 请求消息 `WorkerRequest`

| 字段 | 类型 | 必填 | 说明 |
| --- | --- | ---: | --- |
| `protocolVersion` | `1` | 是 | 协议版本号。 |
| `type` | `'invoke' \| 'cancel' \| 'ping'` | 是 | 请求类型。 |
| `requestId` | 字符串 | 是 | 调用唯一标识，用于匹配请求与响应。 |
| `pluginId` | 字符串 | 是 | 目标插件标识。 |
| `sessionId` | 字符串 | 是 | 会话标识。 |
| `payload` | `unknown` | 否 | 调用参数；Host 默认不会记录该字段。 |

`type='invoke'` 时，`payload` 通常包含：

| 字段 | 类型 | 默认行为 |
| --- | --- | --- |
| `method` | 字符串 | 若未提供，运行时默认使用 `'run'`。 |
| `args` | `unknown` | 传入 Worker Handler 的参数。 |

**章节来源**
- [worker-protocol.ts:12-26](file://packages/plugin-sdk/src/worker-protocol.ts#L12-L26)
- [worker-runtime.ts:74-80](file://packages/plugin-sdk/src/worker-runtime.ts#L74-L80)

### 响应消息 `WorkerResponse`

| 字段 | 类型 | 说明 |
| --- | --- | --- |
| `protocolVersion` | `1` | 协议版本号。 |
| `type` | `'result' \| 'error' \| 'pong' \| 'log'` | 响应类型。 |
| `requestId` | 字符串 | 对应请求 ID。 |
| `pluginId` | 字符串 | 插件标识。 |
| `sessionId` | 字符串 | 会话标识。 |
| `result` | `unknown` | 成功返回值。 |
| `error.code` | 字符串 | 错误代码。 |
| `error.message` | 字符串 | 人类可读错误信息。 |
| `level` | `'info' \| 'warn' \| 'error'` | 日志级别，可用于日志消息。 |
| `message` | 字符串 | 日志内容。 |

### 消息类型语义

| 请求类型 | 典型响应 | 行为 |
| --- | --- | --- |
| `ping` | `pong` | 健康检查。 |
| `invoke` | `result` 或 `error` | 调用 Worker 方法。 |
| `cancel` | `result`，包含 `{ cancelled: true }` | 取消正在执行的调用。 |

**章节来源**
- [worker-protocol.ts:12-53](file://packages/plugin-sdk/src/worker-protocol.ts#L12-L53)
- [worker-runtime.ts:44-72](file://packages/plugin-sdk/src/worker-runtime.ts#L44-L72)

## 插件运行时与权限模型

### 运行时能力

`PluginWorkerRuntime` 提供以下核心能力：

- **方法注册**：通过 `register(method, handler)` 绑定 Worker 方法。
- **消息处理**：统一解析 `WorkerRequest`，路由到具体 handler。
- **超时控制**：基于 `AbortController` 和定时器实现超时。
- **取消支持**：收到 `cancel` 后触发对应请求的 abort。
- **权限前置检查**：可通过 `assertPermission` 在 invoke 前拒绝缺失权限的请求。
- **错误归一化**：将超时、取消和运行时异常转换为结构化错误响应。

```mermaid
classDiagram
    class PluginWorkerRuntime {
        -handlers Map~string, WorkerHandler~
        -controllers Map~string, AbortController~
        +constructor(options)
        +register(method, handler) void
        +handle(message) Promise~WorkerResponse~
    }

    class WorkerHandler {
        <<function>>
        +(payload, signal) Promise~unknown~ | unknown
    }

    class WorkerRuntimeOptions {
        +string pluginId
        +string sessionId
        +number timeoutMs
        +string[] permissions
        +assertPermission(perm) boolean
        +string requiredPermission
    }

    PluginWorkerRuntime --> WorkerHandler : "注册"
    PluginWorkerRuntime --> WorkerRuntimeOptions : "依赖"
```

**图表来源**
- [worker-runtime.ts:1-108](file://packages/plugin-sdk/src/worker-runtime.ts#L1-L108)

### 执行流程

```mermaid
sequenceDiagram
    participant Host as "主机"
    participant Runtime as "PluginWorkerRuntime"
    participant Handler as "Worker Handler"
    participant Timer as "超时控制器"

    Host->>Runtime: "handle(WorkerRequest)"
    Runtime->>Runtime: "校验协议与 pluginId"
    alt ping
        Runtime-->>Host: "pong"
    else cancel
        Runtime->>Timer: "abort(requestId)"
        Runtime-->>Host: "result{cancelled:true}"
    else invoke
        Runtime->>Runtime: "权限检查"
        Runtime->>Timer: "创建超时定时器"
        Runtime->>Handler: "handler(args, signal)"
        alt 成功
            Handler-->>Runtime: "result"
            Runtime-->>Host: "result"
        else 异常
            Handler--xRuntime: "抛出错误"
            Runtime-->>Host: "error{code,message}"
        end
        Timer--xRuntime: "超时触发 abort"
    end
```

**图表来源**
- [worker-runtime.ts:29-108](file://packages/plugin-sdk/src/worker-runtime.ts#L29-L108)

### 错误码

| 错误码 | 触发条件 | 建议处理方式 |
| --- | --- | --- |
| `invalid_request` | 消息不符合 `WorkerRequest` 结构。 | 丢弃或上报协议错误。 |
| `plugin_mismatch` | 请求中的 `pluginId` 与运行时配置不一致。 | 检查插件加载路径和消息构造。 |
| `unsupported` | 收到非 `invoke`、`cancel`、`ping` 的 type。 | 忽略未知类型。 |
| `permission_denied` | 缺少所需权限且 `assertPermission` 返回 false。 | 提示用户授权或降级功能。 |
| `unknown_method` | 未注册对应 method。 | 插件应注册默认 `run` 或明确方法名。 |
| `timeout` | 执行超过 `timeoutMs` 或被取消。 | 清理状态并向用户反馈中断。 |
| `runtime_error` | Handler 抛出异常。 | 显示用户友好的错误信息。 |

**章节来源**
- [worker-runtime.ts:1-108](file://packages/plugin-sdk/src/worker-runtime.ts#L1-L108)

## Tauri IPC 与桌面能力

### 当前 Tauri 能力范围

当前 Tauri 层主要提供桌面外壳能力，包括：

- 托盘图标与菜单。
- 全局快捷键 `Cmd+Shift+T`。
- 主窗口显示、隐藏、聚焦。
- 自定义事件通知前端。
- 单实例控制。
- 自动启动（macOS LaunchAgent）。
- 开发模式下打开本地调试服务。

```mermaid
graph TB
    User["用户"] --> Tray["托盘菜单"]
    User --> Shortcut["全局快捷键"]
    Tray --> App["Tauri 应用"]
    Shortcut --> App
    App --> Window["main 窗口"]
    App --> Frontend["Web 前端"]
    Frontend --> Router["路由跳转"]
```

**图表来源**
- [lib.rs:1-194](file://apps/desktop/src-tauri/src/lib.rs#L1-L194)

### 窗口与事件

| 能力 | 行为 |
| --- | --- |
| 显示主窗口 | 显示、恢复最小化、聚焦，并触发前端搜索焦点事件。 |
| 切换窗口 | 可见时隐藏；不可见时显示。 |
| 托盘菜单 | 打开、快捷面板、浏览器、仪表板、设置、退出。 |
| 全局快捷键 | 按下时切换主窗口。 |
| 关闭事件 | 阻止默认关闭，改为隐藏窗口。 |
| 导航事件 | 向 `main` 窗口派发 `tooldock:navigate` 自定义事件。 |
| 搜索焦点事件 | 派发 `tooldock-focus-search` 和对应的 `CustomEvent`。 |

### CSP 与安全配置

Tauri 配置中包含 CSP 策略，允许：

- 同域资源。
- `ipc:` 和 `http://ipc.localhost` 连接源。
- 图片允许 data URL 和 blob URL。
- 样式允许内联样式。
- 脚本允许内联脚本和 `eval`。

这对集成方意味着：

- 前端可以监听 Tauri 触发的自定义事件。
- 插件本身不应假设可以直接访问 Tauri API，除非通过权限机制暴露。
- Worker 插件默认无 DOM、FS、网络和 Shell 能力。

**章节来源**
- [lib.rs:1-194](file://apps/desktop/src-tauri/src/lib.rs#L1-L194)
- [tauri.conf.json:1-41](file://apps/desktop/src-tauri/tauri.conf.json#L1-L41)

## Web 前端工具类型定义

### `Tool` 类型

Web 前端工具采用统一的 `Tool` 类型，用于仪表盘、搜索、收藏和最近工具等 UI 功能。

| 字段 | 类型 | 说明 |
| --- | --- | --- |
| `name` | 字符串 | 工具名称。 |
| `path` | 字符串 | 工具路由路径。 |
| `description` | 字符串 | 工具描述。 |
| `keywords` | 字符串数组 | 搜索关键词。 |
| `component` | 函数 | 懒加载 Vue 组件工厂。 |
| `icon` | 组件 | 工具图标。 |
| `redirectFrom` | 字符串数组 | 旧路由重定向来源。 |
| `isNew` | 布尔值 | 是否标记为新工具。 |
| `createdAt` | `Date` | 可选创建时间。 |

此外还定义了：

| 类型 | 说明 |
| --- | --- |
| `ToolCategory` | 分类名称与一组工具。 |
| `ToolWithCategory` | 携带分类信息的工具。 |

**章节来源**
- [tools.types.ts:1-20](file://apps/web/src/tools/tools.types.ts#L1-L20)

### `defineTool` 包装器

`defineTool` 接受一个 `Tool`，并在未提供 `createdAt` 时判断工具是否属于近期新增。它返回增强后的对象，保留原始字段并补充 `isNew`。

该设计使历史工具仍可沿用现有注册方式，同时让新工具获得统一的 UI 标记。

**章节来源**
- [tool.ts:1-13](file://apps/web/src/tools/tool.ts#L1-L13)
- [ADR 0005：工具注册表:1-24](file://docs/adr/0005-tool-registry.md#L1-L24)

## API 调用流程

### 插件加载流程

```mermaid
flowchart TD
    A["用户安装插件包"] --> B["Rust 校验压缩包大小"]
    B --> C["校验 entry 路径"]
    C --> D["解析 tool.manifest.json"]
    D --> E["校验 schemaVersion、id、name、version、runtime、entry"]
    E --> F{"校验通过？"}
    F -->|否| G["拒绝安装"]
    F -->|是| H["启用插件"]
```

**图表来源**
- [plugin_install.rs:1-137](file://apps/desktop/src-tauri/src/plugin_install.rs#L1-L137)

### Worker 工具调用流程

```mermaid
sequenceDiagram
    participant UI as "前端工具 UI"
    participant Host as "Host 插件宿主"
    participant Runtime as "PluginWorkerRuntime"
    participant JS as "Worker index.js"

    UI->>Host: "调用 Base64 encode/decode"
    Host->>Runtime: "handle(invoke)"
    Runtime->>JS: "postMessage(WorkerRequest)"
    JS->>JS: "根据 payload.method 分派"
    JS-->>Host: "postMessage(result 或 error)"
    Host-->>UI: "返回结果或错误"
```

**图表来源**
- [worker-runtime.ts:29-108](file://packages/plugin-sdk/src/worker-runtime.ts#L29-L108)
- [index.js:15-37](file://plugins/examples/base64-worker/index.js#L15-L37)

### 示例：Base64 Worker

示例插件实现了两个方法：

| 方法 | 参数 | 返回值 |
| --- | --- | --- |
| `encode` | `text` | Base64 编码字符串。 |
| `decode` | `text` | 解码后的原始文本。 |

其入口通过 `self.onmessage` 处理协议消息，并根据 `payload.method` 分发到对应实现。

**章节来源**
- [index.js:1-37](file://plugins/examples/base64-worker/index.js#L1-L37)

## 错误处理模式

### Manifest 错误

Manifest 验证失败时会返回结构化错误数组，而不是只返回布尔值。常见错误包括：

- 清单不是对象。
- `schemaVersion` 不为 `1`。
- `id` 不符合正则。
- `name` 为空。
- `version` 不符合语义化版本。
- `runtime` 不是 `worker` 或 `iframe`。
- `entry` 为空、包含 `..`、是绝对路径或使用反斜杠。
- `permissions` 不是数组或包含未知权限。
- `timeoutMs` 超出允许范围。

**章节来源**
- [manifest.ts:28-109](file://packages/plugin-sdk/src/manifest.ts#L28-L109)

### Worker 运行时错误

Worker 运行时将错误分为以下几类：

| 错误场景 | 错误代码 |
| --- | --- |
| 无效请求 | `invalid_request` |
| 插件标识不匹配 | `plugin_mismatch` |
| 不支持的消息类型 | `unsupported` |
| 缺少权限 | `permission_denied` |
| 未注册方法 | `unknown_method` |
| 超时或取消 | `timeout` |
| 其他运行时异常 | `runtime_error` |

错误响应统一包含 `protocolVersion`、`type`、`requestId`、`pluginId`、`sessionId` 和结构化 `error`。

**章节来源**
- [worker-protocol.ts:28-53](file://packages/plugin-sdk/src/worker-protocol.ts#L28-L53)
- [worker-runtime.ts:33-108](file://packages/plugin-sdk/src/worker-runtime.ts#L33-L108)

### 插件安装错误

Rust 侧安装校验定义以下错误类型：

| 错误 | 含义 |
| --- | --- |
| `TooLarge` | 压缩包超过 5 MiB。 |
| `PathTraversal` | 路径尝试使用 `..` 逃逸安装目录。 |
| `AbsolutePath` | 使用绝对路径或根路径。 |
| `SymlinkDenied` | 符号链接被拒绝。 |
| `InvalidManifest` | Manifest JSON 或字段无效。 |
| `MissingManifest` | 缺少清单文件。 |

**章节来源**
- [plugin_install.rs:1-137](file://apps/desktop/src-tauri/src/plugin_install.rs#L1-L137)

## 版本兼容性与迁移指南

### Manifest 版本

当前仅支持 `schemaVersion: 1`。未来若引入新版本：

- Host 侧 TS 和 Rust 都应同步更新校验逻辑。
- 旧版 Manifest 应继续被接受，直到明确的弃用窗口结束。
- 升级时应避免破坏已有 `id`、`runtime`、`entry` 语义。

**章节来源**
- [manifest.ts:1-109](file://packages/plugin-sdk/src/manifest.ts#L1-L109)
- [plugin_install.rs:20-108](file://apps/desktop/src-tauri/src/plugin_install.rs#L20-L108)

### Worker 协议版本

协议版本为 `1`。未来升级建议：

- 保持 `protocolVersion` 字段向后兼容。
- 新增字段应为可选。
- 废弃字段应保留解析但忽略。
- 客户端应在收到未知 `type` 时安全忽略，而非崩溃。

**章节来源**
- [worker-protocol.ts:1-26](file://packages/plugin-sdk/src/worker-protocol.ts#L1-L26)
- [index.js:9-14](file://plugins/examples/base64-worker/index.js#L9-L14)

### 向后兼容策略

| 层面 | 兼容策略 |
| --- | --- |
| Manifest | 严格校验必填字段，但允许可选字段缺失并填充默认值。 |
| Worker 协议 | 使用显式协议版本和类型判别。 |
| 权限 | 未声明权限时默认为空集。 |
| 超时 | 未声明 `timeoutMs` 时使用 5000 毫秒。 |
| Web 工具 | `defineTool` 允许部分字段可选，并通过包装器补充默认行为。 |

### 迁移建议

| 从 | 到 | 建议 |
| --- | --- | --- |
| 直接操作 DOM 的 Worker | 使用权限门控或迁移到 iframe | 避免在未授权 Worker 中访问受限能力。 |
| 硬编码方法名 | 使用 `payload.method` | 保持可扩展的方法路由。 |
| 字符串错误 | 结构化 `error.code` 和 `error.message` | 便于前端和用户日志处理。 |
| 前端工具散乱定义 | 统一 `Tool` 类型 | 提升搜索、分类和导航一致性。 |

**章节来源**
- [worker-runtime.ts:1-108](file://packages/plugin-sdk/src/worker-runtime.ts#L1-L108)
- [tool.ts:1-13](file://apps/web/src/tools/tool.ts#L1-L13)

## 最佳实践

### 插件开发者

1. **始终声明正确的 `schemaVersion`**。
2. **使用稳定的 `id`**，不要频繁变更。
3. **使用语义化版本管理插件更新**。
4. **仅在必要时声明权限**。
5. **为长耗时任务设置合理的 `timeoutMs`**。
6. **在 Worker 中正确处理 `payload.method` 和 `payload.args`**。
7. **对所有异常返回结构化错误**。
8. **支持 `ping` 以便宿主进行健康检查**。
9. **支持 `cancel` 以便释放资源**。
10. **避免在 Worker 中直接假设拥有 FS、网络或 Shell 能力**。

### 系统集成开发者

1. **在 Host 侧校验 Manifest，不要信任插件提供的原始数据**。
2. **在 Rust 侧校验安装包大小和路径遍历**。
3. **对 Worker 执行增加超时和取消机制**。
4. **不要记录 `payload` 中的敏感数据**。
5. **将权限检查放在调用之前**。
6. **前端只暴露必要的工具元数据，不暴露用户输入**。
7. **利用 Tauri 事件解耦桌面外壳与 Web 前端**。

**章节来源**
- [manifest.ts:1-109](file://packages/plugin-sdk/src/manifest.ts#L1-L109)
- [worker-protocol.ts:1-53](file://packages/plugin-sdk/src/worker-protocol.ts#L1-L53)
- [worker-runtime.ts:1-108](file://packages/plugin-sdk/src/worker-runtime.ts#L1-L108)
- [plugin_install.rs:1-137](file://apps/desktop/src-tauri/src/plugin_install.rs#L1-L137)

## 故障排查

### 插件无法加载

| 现象 | 可能原因 | 排查步骤 |
| --- | --- | --- |
| 安装失败 | 压缩包过大 | 检查是否超过 5 MiB。 |
| 安装失败 | `entry` 路径不安全 | 检查是否包含 `..`、绝对路径或反斜杠。 |
| 清单无效 | `schemaVersion` 不是 `1` | 修正为 `1`。 |
| 清单无效 | `id`、`name`、`version` 缺失或格式错误 | 对照正则和语义化版本要求。 |
| 清单无效 | `runtime` 不是 `worker` 或 `iframe` | 选择支持的运行时。 |

**章节来源**
- [plugin_install.rs:1-137](file://apps/desktop/src-tauri/src/plugin_install.rs#L1-L137)
- [manifest.ts:28-109](file://packages/plugin-sdk/src/manifest.ts#L28-L109)

### Worker 调用失败

| 现象 | 可能原因 | 排查步骤 |
| --- | --- | --- |
| 收到 `invalid_request` | 消息缺少必要字段 | 检查 `protocolVersion`、`type`、`requestId`、`pluginId`、`sessionId`。 |
| 收到 `plugin_mismatch` | 插件标识不一致 | 检查 Host 配置和消息构造。 |
| 收到 `unknown_method` | 未注册方法 | 确保 Worker 处理 `payload.method` 或默认 `run`。 |
| 收到 `permission_denied` | 权限未授予 | 检查 `requiredPermission` 和 `assertPermission`。 |
| 收到 `timeout` | 任务执行过长 | 增加 `timeoutMs` 或优化 Worker 逻辑。 |
| 收到 `runtime_error` | Worker 抛出异常 | 检查 Worker 内部 try/catch 和错误消息。 |

**章节来源**
- [worker-runtime.ts:29-108](file://packages/plugin-sdk/src/worker-runtime.ts#L29-L108)
- [worker-protocol.ts:28-53](file://packages/plugin-sdk/src/worker-protocol.ts#L28-L53)

### 前端工具未显示

| 现象 | 可能原因 | 排查步骤 |
| --- | --- | --- |
| 工具未出现在列表 | `Tool` 缺少必填字段 | 检查 `name`、`path`、`description`、`component`、`icon`。 |
| 路由不一致 | 工具 path 与注册表不一致 | 对照 ADR 0005 的路由冻结策略。 |
| 新工具未标记 | 未正确设置 `createdAt` | 确认 `defineTool` 是否正确包装。 |

**章节来源**
- [tools.types.ts:1-20](file://apps/web/src/tools/tools.types.ts#L1-L20)
- [tool.ts:1-13](file://apps/web/src/tools/tool.ts#L1-L13)
- [ADR 0005：工具注册表:1-24](file://docs/adr/0005-tool-registry.md#L1-L24)

## 结论

oh-my-tools 的 API 体系以清晰的分层和明确的契约为基础：

- Manifest 是插件的身份与能力声明。
- Worker 协议是插件与宿主之间的稳定消息边界。
- 运行时提供超时、取消、权限和错误归一化。
- Tauri 层专注桌面外壳能力，不耦合业务逻辑。
- Web 前端使用统一 `Tool` 类型管理工具元数据。

对于插件开发者，最重要的是遵循 Manifest 字段规范、正确处理 Worker 协议消息，并为错误提供结构化信息。对于系统集成开发者，重点是保证安装包安全、权限最小化和前后端事件解耦。