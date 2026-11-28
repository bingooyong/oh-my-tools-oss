# TypeScript 类型定义

<cite>
**本文引用的文件**
- [apps/web/src/tools/tools.types.ts](file://apps/web/src/tools/tools.types.ts)
- [apps/web/src/tools/tool.ts](file://apps/web/src/tools/tool.ts)
- [packages/plugin-sdk/src/index.ts](file://packages/plugin-sdk/src/index.ts)
- [packages/plugin-sdk/src/manifest.ts](file://packages/plugin-sdk/src/manifest.ts)
- [packages/plugin-sdk/src/worker-protocol.ts](file://packages/plugin-sdk/src/worker-protocol.ts)
- [packages/plugin-sdk/src/worker-runtime.ts](file://packages/plugin-sdk/src/worker-runtime.ts)
</cite>

## 目录
1. [引言](#引言)
2. [项目结构中的类型分布](#项目结构中的类型分布)
3. [核心类型总览](#核心类型总览)
4. [工具类型：Tool、ToolCategory、ToolWithCategory](#工具类型tooltooltcategorystoolwithcategory)
5. [插件清单与权限类型：PluginManifestV1、PluginRuntime、PluginPermission](#插件清单与权限类型pluginmanifestv1pluginruntimepluginpermission)
6. [Worker 通信协议：WorkerRequest、WorkerResponse、isWorkerRequest](#worker-通信协议workerrequestworkerresponseisworkerrequest)
7. [运行时扩展类型：WorkerHandler、WorkerRuntimeOptions、PluginWorkerRuntime](#运行时扩展类型workerhandlerworkerruntimeoptionspluginworkerruntime)
8. [类型使用示例与最佳实践](#类型使用示例与最佳实践)
9. [依赖关系分析](#依赖关系分析)
10. [性能与健壮性说明](#性能与健壮性说明)
11. [故障排查指南](#故障排查指南)
12. [结论](#结论)

## 引言
oh-my-tools 是一个面向开发者的工具集合平台，前端基于 Vue 和 TypeScript 构建，并通过 `packages/plugin-sdk` 提供插件能力。本文聚焦 TypeScript 类型定义，系统梳理以下三类类型契约：
- 工具元数据与 UI 组件绑定类型：用于注册、展示、搜索和路由跳转。
- 插件清单与权限类型：用于声明插件运行方式、入口、权限和版本约束。
- Worker 通信协议与运行时类型：用于宿主进程与插件 Worker 之间的消息交互、超时控制和权限校验。

本文不直接粘贴源码，而是通过类型字段、行为说明、流程图和来源引用帮助开发者建立完整认知。

## 项目结构中的类型分布
类型定义主要分布在两个位置：
- 前端工具域类型位于 `apps/web/src/tools/tools.types.ts`，描述 `Tool`、`ToolCategory`、`ToolWithCategory`。
- 插件 SDK 类型位于 `packages/plugin-sdk/src`，包括清单验证、Worker 协议和 Worker 运行时。

```mermaid
graph TB
    subgraph "Web 前端"
        ToolsTypes["tools.types.ts<br/>Tool / ToolCategory / ToolWithCategory"]
        ToolDefine["tool.ts<br/>defineTool 默认值与 isNew 推导"]
    end

    subgraph "插件 SDK"
        PluginIndex["index.ts<br/>统一导出"]
        Manifest["manifest.ts<br/>PluginManifestV1 / PluginRuntime / PluginPermission"]
        Protocol["worker-protocol.ts<br/>WorkerRequest / WorkerResponse / isWorkerRequest"]
        Runtime["worker-runtime.ts<br/>PluginWorkerRuntime / WorkerHandler / Options"]
    end

    ToolsTypes --> ToolDefine
    PluginIndex --> Manifest
    PluginIndex --> Protocol
    PluginIndex --> Runtime
```

**图表来源**
- [apps/web/src/tools/tools.types.ts:1-20](file://apps/web/src/tools/tools.types.ts#L1-L20)
- [apps/web/src/tools/tool.ts:1-13](file://apps/web/src/tools/tool.ts#L1-L13)
- [packages/plugin-sdk/src/index.ts:1-3](file://packages/plugin-sdk/src/index.ts#L1-L3)
- [packages/plugin-sdk/src/manifest.ts:1-109](file://packages/plugin-sdk/src/manifest.ts#L1-L109)
- [packages/plugin-sdk/src/worker-protocol.ts:1-53](file://packages/plugin-sdk/src/worker-protocol.ts#L1-L53)
- [packages/plugin-sdk/src/worker-runtime.ts:1-108](file://packages/plugin-sdk/src/worker-runtime.ts#L1-L108)

**章节来源**
- [apps/web/src/tools/tools.types.ts:1-20](file://apps/web/src/tools/tools.types.ts#L1-L20)
- [packages/plugin-sdk/src/index.ts:1-3](file://packages/plugin-sdk/src/index.ts#L1-L3)

## 核心类型总览
| 类型或实体 | 所在文件 | 作用 |
|---|---|---|
| `Tool` | `apps/web/src/tools/tools.types.ts` | 工具元数据接口，包含名称、路径、描述、关键词、动态组件、图标、重定向别名、新工具标记和创建时间。 |
| `ToolCategory` | `apps/web/src/tools/tools.types.ts` | 工具分类，包含分类名称和工具列表。 |
| `ToolWithCategory` | `apps/web/src/tools/tools.types.ts` | 在 `Tool` 基础上增加 `category` 字符串，便于渲染时携带分类信息。 |
| `PluginRuntime` | `packages/plugin-sdk/src/manifest.ts` | 插件运行环境联合类型：`worker` 或 `iframe`。 |
| `PluginPermission` | `packages/plugin-sdk/src/manifest.ts` | 插件权限联合类型，如剪贴板、文件系统、网络、Shell、存储等。 |
| `PluginManifestV1` | `packages/plugin-sdk/src/manifest.ts` | 插件清单 v1 结构体，声明插件 ID、名称、版本、运行时、入口、权限、超时等。 |
| `WorkerRequest` | `packages/plugin-sdk/src/worker-protocol.ts` | Worker 请求消息类型。 |
| `WorkerResponse` | `packages/plugin-sdk/src/worker-protocol.ts` | Worker 响应消息类型。 |
| `isWorkerRequest` | `packages/plugin-sdk/src/worker-protocol.ts` | 类型守卫函数，将未知消息收窄为 `WorkerRequest`。 |
| `WorkerHandler` | `packages/plugin-sdk/src/worker-runtime.ts` | Worker 中实际业务处理函数的签名。 |
| `WorkerRuntimeOptions` | `packages/plugin-sdk/src/worker-runtime.ts` | Worker 运行时配置选项。 |
| `PluginWorkerRuntime` | `packages/plugin-sdk/src/worker-runtime.ts` | Worker 运行时类，负责消息分发、权限检查、超时和取消。 |

**章节来源**
- [apps/web/src/tools/tools.types.ts:1-20](file://apps/web/src/tools/tools.types.ts#L1-L20)
- [packages/plugin-sdk/src/manifest.ts:1-109](file://packages/plugin-sdk/src/manifest.ts#L1-L109)
- [packages/plugin-sdk/src/worker-protocol.ts:1-53](file://packages/plugin-sdk/src/worker-protocol.ts#L1-L53)
- [packages/plugin-sdk/src/worker-runtime.ts:1-108](file://packages/plugin-sdk/src/worker-runtime.ts#L1-L108)

## 工具类型：Tool、ToolCategory、ToolWithCategory

### Tool 接口字段说明
`Tool` 是 oh-my-tools 前端工具注册的核心类型。每个工具都必须提供稳定的标识、路由、描述和可渲染组件；同时支持搜索、重定向、新工具标记和创建时间。

| 字段 | 类型 | 是否可选 | 说明 |
|---|---|---:|---|
| `name` | `string` | 否 | 工具显示名称。 |
| `path` | `string` | 否 | 工具路由路径。 |
| `description` | `string` | 否 | 工具描述文本。 |
| `keywords` | `string[]` | 否 | 关键词数组，用于模糊搜索和筛选。 |
| `component` | `() => Promise<Component>` | 否 | 动态加载的 Vue 组件工厂函数，支持懒加载。 |
| `icon` | `Component` | 否 | 工具图标组件。 |
| `redirectFrom` | `string[]` | 是 | 重定向别名数组，旧路径可跳转到当前工具。 |
| `isNew` | `boolean` | 否 | 是否为新工具；通常由 `defineTool` 自动计算。 |
| `createdAt` | `Date` | 是 | 工具创建时间戳；若存在且较近，`defineTool` 可将 `isNew` 设为真。 |

注意：
- `component` 返回 Promise，适合配合前端框架的动态导入机制，降低首屏体积。
- `redirectFrom` 是可选数组，常用于历史兼容或 SEO 友好路径。
- `isNew` 虽然出现在 `Tool` 中，但典型用法是通过 `defineTool` 自动填充，避免手动维护。

**章节来源**
- [apps/web/src/tools/tools.types.ts:3-16](file://apps/web/src/tools/tools.types.ts#L3-L16)

### ToolCategory 分类结构
`ToolCategory` 表示一个工具分类及其包含的工具列表。它本身不包含排序权重或其他复杂属性，保持简单可扩展。

| 字段 | 类型 | 说明 |
|---|---|---|
| `name` | `string` | 分类名称。 |
| `components` | `Tool[]` | 该分类下的工具列表。 |

这种结构便于前端按分类渲染工具菜单或卡片网格。

**章节来源**
- [apps/web/src/tools/tools.types.ts:18-20](file://apps/web/src/tools/tools.types.ts#L18-L20)

### ToolWithCategory 复合类型
`ToolWithCategory` 是在 `Tool` 基础上添加 `category: string` 的交叉类型。它的用途是把分类标签附加到单个工具对象上，方便在渲染、排序或过滤时直接读取分类，而不必再反向查找分类容器。

| 字段 | 类型 | 来源 |
|---|---|---|
| 所有 `Tool` 字段 | `Tool` 定义 | 继承自 `Tool` |
| `category` | `string` | 新增字段 |

**章节来源**
- [apps/web/src/tools/tools.types.ts:22-22](file://apps/web/src/tools/tools.types.ts#L22-L22)

### defineTool 默认逻辑
`defineTool` 不是类型定义，但它与 `Tool` 紧密相关。它接收一个允许 `isNew` 可选的工具定义，并根据 `createdAt` 判断是否为新工具：如果 `createdAt` 距离当前时间不超过两周，则 `isNew` 为真；否则为假。

```mermaid
flowchart TD
    Start(["调用 defineTool"]) --> CheckCreatedAt["检查是否存在 createdAt"]
    CheckCreatedAt --> HasTime{"存在 createdAt ?"}
    HasTime -->|否| SetIsNewFalse["isNew = false"]
    HasTime -->|是| CompareTime["比较 createdAt 与当前时间减去两周"]
    CompareTime --> IsRecent{"是否在近两周内？"}
    IsRecent -->|是| SetIsNewTrue["isNew = true"]
    IsRecent -->|否| SetIsNewFalse
    SetIsNewTrue --> ReturnTool["返回合并后的工具对象"]
    SetIsNewFalse --> ReturnTool
```

**图表来源**
- [apps/web/src/tools/tool.ts:1-13](file://apps/web/src/tools/tool.ts#L1-L13)

**章节来源**
- [apps/web/src/tools/tool.ts:1-13](file://apps/web/src/tools/tool.ts#L1-L13)

## 插件清单与权限类型：PluginManifestV1、PluginRuntime、PluginPermission

### PluginRuntime
`PluginRuntime` 是联合类型，表示插件运行环境：
- `worker`：插件以 Web Worker 形式执行，适合计算密集型任务。
- `iframe`：插件以 iframe 形式嵌入页面，适合需要隔离 DOM 或第三方脚本的场景。

这个类型会参与清单校验，非法值会被拒绝。

**章节来源**
- [packages/plugin-sdk/src/manifest.ts:5-5](file://packages/plugin-sdk/src/manifest.ts#L5-L5)

### PluginPermission
`PluginPermission` 是插件权限联合类型，当前支持的权限包括：
- `clipboard-read`：读取剪贴板。
- `clipboard-write`：写入剪贴板。
- `fs-read`：读取文件系统。
- `fs-write`：写入文件系统。
- `network`：发起网络请求。
- `shell`：执行 Shell 命令。
- `storage`：读写本地存储。

这些权限会在清单验证阶段被白名单检查，未列出的权限会被报告为未知权限。

**章节来源**
- [packages/plugin-sdk/src/manifest.ts:7-13](file://packages/plugin-sdk/src/manifest.ts#L7-L13)

### PluginManifestV1
`PluginManifestV1` 是插件清单 v1 的结构定义，关键字段如下：

| 字段 | 类型 | 是否可选 | 说明 |
|---|---|---:|---|
| `schemaVersion` | `1` | 否 | 固定字面量类型，强制使用 v1 清单格式。 |
| `id` | `string` | 否 | 插件唯一标识，需符合小写字母、数字及有限标点规则。 |
| `name` | `string` | 否 | 插件名称，不能为空。 |
| `version` | `string` | 否 | 语义化版本号，必须符合 X.Y.Z 规范。 |
| `description` | `string` | 是 | 插件描述。 |
| `author` | `string` | 是 | 插件作者。 |
| `runtime` | `PluginRuntime` | 否 | 插件运行环境，必须为 `worker` 或 `iframe`。 |
| `entry` | `string` | 否 | 插件入口路径，必须是相对路径，不允许 `..`、绝对路径或反斜杠根路径。 |
| `keywords` | `string[]` | 是 | 插件关键词数组。 |
| `permissions` | `PluginPermission[]` | 是 | 插件权限数组。 |
| `timeoutMs` | `number` | 是 | Worker 工具最大执行毫秒数，范围 100 到 60000；默认值为 5000。 |
| `homepage` | `string` | 是 | 插件主页地址。 |
| `license` | `string` | 是 | 插件许可证。 |

此外，`validateManifest` 会对清单进行强校验，并返回 `ManifestValidationResult`：
- `ok`：是否通过校验。
- `errors`：错误信息数组。
- `manifest`：校验成功时的规范化清单对象。

```mermaid
flowchart TD
    Input["输入 unknown 清单"] --> CheckObject{"是否为对象？"}
    CheckObject -->|否| InvalidObject["返回无效对象错误"]
    CheckObject -->|是| ValidateFields["逐项校验 schemaVersion、id、name、version、runtime、entry、permissions、timeoutMs"]
    ValidateFields --> AnyError{"存在错误？"}
    AnyError -->|是| ReturnErrors["返回 ok=false 与错误数组"]
    AnyError -->|否| Normalize["规范化字段并返回 ok=true 与 manifest"]
```

**图表来源**
- [packages/plugin-sdk/src/manifest.ts:19-109](file://packages/plugin-sdk/src/manifest.ts#L19-L109)

**章节来源**
- [packages/plugin-sdk/src/manifest.ts:1-109](file://packages/plugin-sdk/src/manifest.ts#L1-L109)

## Worker 通信协议：WorkerRequest、WorkerResponse、isWorkerRequest

### WorkerRequest
`WorkerRequest` 表示从宿主端发送到插件 Worker 的消息。

| 字段 | 类型 | 说明 |
|---|---|---|
| `protocolVersion` | `typeof PROTOCOL_VERSION` | 协议版本号，固定为 `1`。 |
| `type` | `WorkerRequestType` | 请求类型，取值为 `invoke`、`cancel`、`ping`。 |
| `requestId` | `string` | 请求唯一标识，用于关联请求与响应。 |
| `pluginId` | `string` | 插件标识。 |
| `sessionId` | `string` | 会话标识。 |
| `payload` | `unknown` | 可选负载，通常包含 `method` 和 `args`。 |

### WorkerResponseType 与 WorkerResponse
`WorkerResponseType` 是响应类型联合：`result`、`error`、`pong`、`log`。

`WorkerResponse` 包含：
- `protocolVersion`：协议版本。
- `type`：响应类型。
- `requestId`、`pluginId`、`sessionId`：与请求对齐的上下文字段。
- `result`：成功结果。
- `error`：错误对象，包含 `code` 和 `message`。
- `level`、`message`：日志级别与消息，主要用于 `log` 响应。

### isWorkerRequest 类型守卫
`isWorkerRequest` 是 TypeScript 类型守卫函数，用于把未知消息收窄为 `WorkerRequest`。其判断条件包括：
- 消息非空且为对象。
- `protocolVersion` 等于 `PROTOCOL_VERSION`。
- `type`、`requestId`、`pluginId`、`sessionId` 均为字符串。

```mermaid
flowchart TD
    Start["传入未知消息 msg"] --> TypeCheck{"msg 是否为对象？"}
    TypeCheck -->|否| False["返回 false"]
    TypeCheck -->|是| Fields["检查 protocolVersion、type、requestId、pluginId、sessionId"]
    Fields --> AllValid{"全部有效？"}
    AllValid -->|否| False
    AllValid -->|是| True["返回 true，并在分支内将 msg 视为 WorkerRequest"]
```

**图表来源**
- [packages/plugin-sdk/src/worker-protocol.ts:1-53](file://packages/plugin-sdk/src/worker-protocol.ts#L1-L53)

**章节来源**
- [packages/plugin-sdk/src/worker-protocol.ts:1-53](file://packages/plugin-sdk/src/worker-protocol.ts#L1-L53)

## 运行时扩展类型：WorkerHandler、WorkerRuntimeOptions、PluginWorkerRuntime

### WorkerHandler
`WorkerHandler` 是插件侧业务处理函数类型：
- 参数 `payload`：来自 Worker 请求的负载，类型为 `unknown`。
- 参数 `signal`：`AbortSignal`，用于取消操作。
- 返回值：可以是普通值或 Promise，支持异步处理。

### WorkerRuntimeOptions
`WorkerRuntimeOptions` 是插件 Worker 运行时配置：
- `pluginId`：插件标识。
- `sessionId`：会话标识。
- `timeoutMs`：可选超时时间。
- `permissions`：可选权限数组。
- `assertPermission`：可选权限断言函数，由宿主侧实现，决定是否允许某项权限。
- `requiredPermission`：可选必需权限，若配置了该权限但未通过 `assertPermission`，则返回权限拒绝错误。

### PluginWorkerRuntime
`PluginWorkerRuntime` 是 Worker 运行时类，核心职责包括：
- 注册和处理方法：通过 `register(method, handler)` 注册 Worker 方法。
- 消息分发：根据 `WorkerRequest.type` 处理 `ping`、`cancel`、`invoke`。
- 权限校验：若配置了 `requiredPermission` 和 `assertPermission`，则在调用前检查权限。
- 超时控制：使用 `AbortController` 和定时器实现超时。
- 取消支持：收到 `cancel` 请求后中止对应控制器。
- 错误封装：将异常转换为统一的 `WorkerResponse.error`。

```mermaid
sequenceDiagram
    participant Host as "宿主端"
    participant Runtime as "PluginWorkerRuntime"
    participant Handler as "WorkerHandler"

    Host->>Runtime: "handle(WorkerRequest)"
    Runtime->>Runtime: "isWorkerRequest 校验"
    alt "ping"
        Runtime-->>Host: "pong"
    else "cancel"
        Runtime->>Runtime: "abort(requestId)"
        Runtime-->>Host: "result{cancelled:true}"
    else "invoke"
        Runtime->>Runtime: "权限校验"
        Runtime->>Runtime: "查找 handler"
        Runtime->>Handler: "调用(payload.args, signal)"
        Handler-->>Runtime: "结果或抛出异常"
        Runtime-->>Host: "result 或 error"
    end
```

**图表来源**
- [packages/plugin-sdk/src/worker-runtime.ts:1-108](file://packages/plugin-sdk/src/worker-runtime.ts#L1-L108)
- [packages/plugin-sdk/src/worker-protocol.ts:1-53](file://packages/plugin-sdk/src/worker-protocol.ts#L1-L53)

**章节来源**
- [packages/plugin-sdk/src/worker-runtime.ts:1-108](file://packages/plugin-sdk/src/worker-runtime.ts#L1-L108)

## 类型使用示例与最佳实践

### 使用 Tool 定义工具
开发者应使用 `Tool` 类型定义工具元数据，并提供：
- 稳定可读的 `name` 和 `path`。
- 明确的 `description` 和 `keywords`，提升搜索体验。
- 动态加载的 `component`，减少包体大小。
- 合适的 `icon` 组件。
- 可选的 `redirectFrom`，用于兼容旧路径。
- 通过 `defineTool` 自动计算 `isNew`，而不是手动维护。

推荐模式：
- 对可选字段（如 `createdAt`）明确赋值，使 `defineTool` 能正确推断 `isNew`。
- 对 `keywords` 使用简洁、准确的关键词数组。
- 对 `component` 使用懒加载，避免不必要的组件初始化成本。

### 使用 ToolCategory 组织工具
- 使用 `ToolCategory.name` 作为用户可见的分类标题。
- 使用 `ToolCategory.components` 列出该分类下的工具。
- 若需要在渲染时直接获取分类名，可将 `Tool` 映射为 `ToolWithCategory`。

### 使用 ToolWithCategory 传递分类上下文
- 在列表渲染、排序或过滤时，直接使用 `category` 字段，无需二次查询。
- 当工具被移动到不同分类时，更新 `category` 即可。

### 使用 PluginManifestV1 声明插件
- 使用 `schemaVersion: 1` 固定清单版本。
- 使用合法的 `id` 和语义化 `version`。
- 选择正确的 `runtime`：计算型任务优先 `worker`，需要隔离环境的任务可使用 `iframe`。
- 使用 `entry` 指向相对入口文件，不要包含不安全的路径片段。
- 按需声明 `permissions`，最小权限原则。
- 合理设置 `timeoutMs`，避免长时间阻塞。

### 使用 Worker 协议类型安全通信
- 发送端构造 `WorkerRequest`，确保 `protocolVersion`、`type`、`requestId`、`pluginId`、`sessionId` 齐全。
- 接收端使用 `isWorkerRequest` 做类型收窄后再处理 payload。
- 对于 `invoke` 请求，约定 `payload.method` 和 `payload.args` 的语义。
- 对于 `cancel` 请求，使用 `requestId` 定位待取消的任务。

### 使用 PluginWorkerRuntime 管理 Worker 生命周期
- 调用 `register` 注册方法处理器。
- 通过 `handle` 处理消息，获得统一的 `WorkerResponse`。
- 使用 `assertPermission` 实现宿主侧权限策略。
- 利用 `timeoutMs` 防止长任务阻塞。
- 在业务 handler 中使用 `AbortSignal` 响应取消信号。

**章节来源**
- [apps/web/src/tools/tools.types.ts:1-20](file://apps/web/src/tools/tools.types.ts#L1-L20)
- [apps/web/src/tools/tool.ts:1-13](file://apps/web/src/tools/tool.ts#L1-L13)
- [packages/plugin-sdk/src/manifest.ts:1-109](file://packages/plugin-sdk/src/manifest.ts#L1-L109)
- [packages/plugin-sdk/src/worker-protocol.ts:1-53](file://packages/plugin-sdk/src/worker-protocol.ts#L1-L53)
- [packages/plugin-sdk/src/worker-runtime.ts:1-108](file://packages/plugin-sdk/src/worker-runtime.ts#L1-L108)

## 依赖关系分析

```mermaid
graph LR
    ToolTypes["tools.types.ts<br/>Tool / ToolCategory / ToolWithCategory"] --> ToolDefine["tool.ts<br/>defineTool"]

    Manifest["manifest.ts<br/>PluginManifestV1 / PluginRuntime / PluginPermission"] --> Validator["validateManifest"]

    Protocol["worker-protocol.ts<br/>WorkerRequest / WorkerResponse / isWorkerRequest"] --> Runtime["worker-runtime.ts<br/>PluginWorkerRuntime"]

    Index["index.ts<br/>统一导出"] --> Manifest
    Index --> Protocol
    Index --> Runtime
```

**图表来源**
- [apps/web/src/tools/tools.types.ts:1-20](file://apps/web/src/tools/tools.types.ts#L1-L20)
- [apps/web/src/tools/tool.ts:1-13](file://apps/web/src/tools/tool.ts#L1-L13)
- [packages/plugin-sdk/src/manifest.ts:1-109](file://packages/plugin-sdk/src/manifest.ts#L1-L109)
- [packages/plugin-sdk/src/worker-protocol.ts:1-53](file://packages/plugin-sdk/src/worker-protocol.ts#L1-L53)
- [packages/plugin-sdk/src/worker-runtime.ts:1-108](file://packages/plugin-sdk/src/worker-runtime.ts#L1-L108)
- [packages/plugin-sdk/src/index.ts:1-3](file://packages/plugin-sdk/src/index.ts#L1-L3)

**章节来源**
- [apps/web/src/tools/tools.types.ts:1-20](file://apps/web/src/tools/tools.types.ts#L1-L20)
- [packages/plugin-sdk/src/index.ts:1-3](file://packages/plugin-sdk/src/index.ts#L1-L3)

## 性能与健壮性说明

### 前端工具加载性能
- `Tool.component` 是异步组件工厂，适合延迟加载，有助于减小初始包体。
- `Tool.keywords` 可用于客户端模糊搜索，建议控制关键词数量，避免过长影响检索性能。
- `Tool.redirectFrom` 是纯路由层优化，不影响组件加载性能。

### 插件清单校验性能
- `validateManifest` 是一次性同步校验，适合在插件安装或加载前执行。
- 使用白名单校验权限，避免未知权限造成运行时风险。
- `timeoutMs` 限制在 100 到 60000 毫秒之间，防止极端值导致资源耗尽。

### Worker 运行时健壮性
- `isWorkerRequest` 在入口处做严格类型收窄，避免后续代码访问不存在的字段。
- `PluginWorkerRuntime.handle` 区分 `ping`、`cancel`、`invoke`，并对不支持的类型返回错误。
- 超时和取消共享 `AbortController`，保证任务可中断。
- 异常被捕获并转为结构化错误响应，便于宿主端统一处理。

**章节来源**
- [packages/plugin-sdk/src/manifest.ts:19-109](file://packages/plugin-sdk/src/manifest.ts#L19-L109)
- [packages/plugin-sdk/src/worker-protocol.ts:1-53](file://packages/plugin-sdk/src/worker-protocol.ts#L1-L53)
- [packages/plugin-sdk/src/worker-runtime.ts:1-108](file://packages/plugin-sdk/src/worker-runtime.ts#L1-L108)

## 故障排查指南

### 工具类型相关问题
- 如果 `isNew` 不符合预期，检查是否提供了 `createdAt`，以及日期是否正确。
- 如果搜索不到工具，检查 `keywords` 是否包含用户可能输入的关键词。
- 如果路由无法访问，确认 `path` 是否与前端路由配置一致。

**章节来源**
- [apps/web/src/tools/tool.ts:1-13](file://apps/web/src/tools/tool.ts#L1-L13)
- [apps/web/src/tools/tools.types.ts:3-16](file://apps/web/src/tools/tools.types.ts#L3-L16)

### 插件清单校验失败
常见错误包括：
- `schemaVersion` 不是 `1`。
- `id` 不符合正则表达式。
- `name` 为空。
- `version` 不符合语义化版本。
- `runtime` 不是 `worker` 或 `iframe`。
- `entry` 是绝对路径、包含 `..` 或反斜杠根路径。
- `permissions` 中包含未知权限。
- `timeoutMs` 超出 100 到 60000 的范围。

排查步骤：
1. 查看 `validateManifest` 返回的错误数组。
2. 逐个对照字段约束修正清单。
3. 使用最小权限原则重新声明 `permissions`。

**章节来源**
- [packages/plugin-sdk/src/manifest.ts:19-109](file://packages/plugin-sdk/src/manifest.ts#L19-L109)

### Worker 通信问题
常见问题：
- 消息未通过 `isWorkerRequest` 校验，可能是缺少必填字段或类型错误。
- `pluginId` 不匹配，返回插件不匹配错误。
- 请求类型不支持，返回 `unsupported`。
- 方法未注册，返回 `unknown_method`。
- 权限缺失，返回 `permission_denied`。
- 任务超时或被取消，返回 `timeout` 或取消结果。

排查步骤：
1. 打印并检查 `WorkerRequest` 的必填字段。
2. 确认 `PluginWorkerRuntime` 已注册对应方法。
3. 检查 `assertPermission` 和 `requiredPermission` 的配置。
4. 在 handler 中监听 `AbortSignal`，正确处理取消。

**章节来源**
- [packages/plugin-sdk/src/worker-protocol.ts:1-53](file://packages/plugin-sdk/src/worker-protocol.ts#L1-L53)
- [packages/plugin-sdk/src/worker-runtime.ts:1-108](file://packages/plugin-sdk/src/worker-runtime.ts#L1-L108)

## 结论
oh-my-tools 的类型体系围绕三个层次展开：
- 前端工具模型：`Tool`、`ToolCategory`、`ToolWithCategory` 定义了工具元数据、分类和组织方式。
- 插件清单模型：`PluginManifestV1`、`PluginRuntime`、`PluginPermission` 通过严格校验保障插件声明的安全性和一致性。
- Worker 通信模型：`WorkerRequest`、`WorkerResponse`、`isWorkerRequest` 与 `PluginWorkerRuntime` 共同构成类型安全的插件执行通道。

开发者在使用这些类型时，应遵循最小权限、延迟加载、结构化错误和类型收窄等原则，从而获得更稳定、更易维护、更可扩展的工具与插件生态。