# Worker 通信协议

<cite>
**本文引用的文件**   
- [packages/plugin-sdk/src/worker-protocol.ts](file://packages/plugin-sdk/src/worker-protocol.ts)
- [packages/plugin-sdk/src/worker-runtime.ts](file://packages/plugin-sdk/src/worker-runtime.ts)
- [packages/plugin-sdk/src/index.ts](file://packages/plugin-sdk/src/index.ts)
- [packages/plugin-sdk/src/manifest.ts](file://packages/plugin-sdk/src/manifest.ts)
- [packages/plugin-sdk/src/worker-runtime.test.ts](file://packages/plugin-sdk/src/worker-runtime.test.ts)
- [apps/web/src/plugins/iframe/protocol.ts](file://apps/web/src/plugins/iframe/protocol.ts)
- [plugins/examples/base64-worker/index.js](file://plugins/examples/base64-worker/index.js)
</cite>

## 目录
1. [简介](#简介)
2. [项目结构](#项目结构)
3. [核心消息类型](#核心消息类型)
4. [协议版本与兼容性](#协议版本与兼容性)
5. [请求类型与处理流程](#请求类型与处理流程)
6. [序列化、反序列化和错误处理](#序列化反序列化和错误处理)
7. [会话管理与请求追踪](#会话管理与请求追踪)
8. [超时、取消与资源清理](#超时取消与资源清理)
9. [完整消息交换示例](#完整消息交换示例)
10. [错误代码参考](#错误代码参考)
11. [插件开发者实现指南](#插件开发者实现指南)
12. [调试技巧](#调试技巧)
13. [架构总览](#架构总览)
14. [依赖关系分析](#依赖关系分析)
15. [性能与扩展性](#性能与扩展性)
16. [故障排查](#故障排查)
17. [结论](#结论)

## 简介
本技术文档面向 oh-my-tools 的 Worker 通信协议，重点说明 `WorkerRequest` 和 `WorkerResponse` 两个核心接口的字段语义，以及 `invoke`、`cancel`、`ping` 三种请求类型的处理逻辑。文档还覆盖消息序列化、会话管理、请求追踪、错误处理、协议版本兼容性和插件实现指南，帮助宿主进程、浏览器 Worker、Iframe 插件和测试运行时保持一致的消息契约。

该协议目前定义为 v1，由 SDK 中的常量、类型和运行时共同约束；实际运行中，宿主通过统一的协议消息驱动工具执行，Worker 或 Iframe 插件根据 `type` 分支处理并返回结构化响应。

## 项目结构
Worker 通信协议主要位于插件 SDK 中，并通过索引模块统一导出；示例 Worker 提供了 JavaScript 端的最小实现；Web 端的 Iframe 协议与之保持类似但独立的信封格式。

```mermaid
graph TB
    subgraph "插件 SDK"
        A["worker-protocol.ts<br/>协议类型、常量、验证器"]
        B["worker-runtime.ts<br/>请求分发、超时、取消、权限校验"]
        C["index.ts<br/>SDK 统一导出"]
        D["manifest.ts<br/>插件清单、权限、超时上限"]
    end

    subgraph "Web 应用"
        E["apps/web/src/plugins/iframe/protocol.ts<br/>Iframe 信封协议"]
    end

    subgraph "示例插件"
        F["plugins/examples/base64-worker/index.js<br/>Base64 Worker 示例"]
    end

    A --> B
    C --> A
    C --> B
    D --> B
    E -. "类似信封结构" .-> A
    F -. "基于协议 v1 实现" .-> A
```

**图示来源**   
- [packages/plugin-sdk/src/worker-protocol.ts:1-53](file://packages/plugin-sdk/src/worker-protocol.ts#L1-L53)
- [packages/plugin-sdk/src/worker-runtime.ts:1-108](file://packages/plugin-sdk/src/worker-runtime.ts#L1-L108)
- [packages/plugin-sdk/src/index.ts:1-3](file://packages/plugin-sdk/src/index.ts#L1-L3)
- [packages/plugin-sdk/src/manifest.ts:1-109](file://packages/plugin-sdk/src/manifest.ts#L1-L109)
- [apps/web/src/plugins/iframe/protocol.ts:1-44](file://apps/web/src/plugins/iframe/protocol.ts#L1-L44)
- [plugins/examples/base64-worker/index.js:1-37](file://plugins/examples/base64-worker/index.js#L1-L37)

**章节来源**   
- [packages/plugin-sdk/src/worker-protocol.ts:1-53](file://packages/plugin-sdk/src/worker-protocol.ts#L1-L53)
- [packages/plugin-sdk/src/worker-runtime.ts:1-108](file://packages/plugin-sdk/src/worker-runtime.ts#L1-L108)
- [packages/plugin-sdk/src/index.ts:1-3](file://packages/plugin-sdk/src/index.ts#L1-L3)
- [packages/plugin-sdk/src/manifest.ts:1-109](file://packages/plugin-sdk/src/manifest.ts#L1-L109)
- [apps/web/src/plugins/iframe/protocol.ts:1-44](file://apps/web/src/plugins/iframe/protocol.ts#L1-L44)
- [plugins/examples/base64-worker/index.js:1-37](file://plugins/examples/base64-worker/index.js#L1-L37)

## 核心消息类型
Worker 协议定义了两类核心消息：从宿主发给 Worker 的请求，以及从 Worker 返回给宿主的响应。两者都携带协议元数据，用于版本控制、身份标识和追踪。

### WorkerRequest
| 字段 | 类型 | 是否必填 | 含义 |
|---|---|---|---|
| `protocolVersion` | 数字常量 | 是 | 协议版本号，当前为 1 |
| `type` | 字符串枚举 | 是 | 请求类型，取值为 `invoke`、`cancel`、`ping` |
| `requestId` | 字符串 | 是 | 本次请求的唯一标识，用于关联请求与响应 |
| `pluginId` | 字符串 | 是 | 目标插件标识，用于隔离不同插件 |
| `sessionId` | 字符串 | 是 | 会话标识，用于跨请求共享上下文 |
| `payload` | 任意值 | 否 | 调用载荷，通常包含 `method` 和 `args` |

### WorkerResponse
| 字段 | 类型 | 是否必填 | 含义 |
|---|---|---|---|
| `protocolVersion` | 数字常量 | 是 | 协议版本号，应与请求一致 |
| `type` | 字符串枚举 | 是 | 响应类型，取值为 `result`、`error`、`pong`、`log` |
| `requestId` | 字符串 | 是 | 与请求对应的唯一标识 |
| `pluginId` | 字符串 | 是 | 源插件标识 |
| `sessionId` | 字符串 | 是 | 源会话标识 |
| `result` | 任意值 | 条件必填 | 成功响应的业务结果 |
| `error` | 对象 | 条件必填 | 错误对象，包含 `code` 和 `message` |
| `level` | 字符串枚举 | 否 | 日志级别，取值为 `info`、`warn`、`error` |
| `message` | 字符串 | 否 | 日志或辅助信息 |

注意：`WorkerResponse` 中的 `type` 比 `WorkerRequest.type` 多一个 `log`，表示 Worker 可以向宿主发送非阻塞日志；而 `pong` 是心跳响应类型。

**章节来源**   
- [packages/plugin-sdk/src/worker-protocol.ts:1-53](file://packages/plugin-sdk/src/worker-protocol.ts#L1-L53)

## 协议版本与兼容性
协议版本由常量 `PROTOCOL_VERSION` 固定为 1。所有请求和响应都应使用该常量，而不是硬编码数字。示例 Worker 中对 `protocolVersion !== 1` 的情况会直接返回协议错误响应。

兼容性建议：
- 新版本宿主应向后兼容旧版 Worker，优先使用协议版本检查拒绝不兼容消息。
- 新版本 Worker 应明确拒绝未知或低于预期版本的请求。
- 若未来引入破坏性变更，应升级 `PROTOCOL_VERSION`，并在宿主侧进行版本协商或降级策略。

**章节来源**   
- [packages/plugin-sdk/src/worker-protocol.ts:1-10](file://packages/plugin-sdk/src/worker-protocol.ts#L1-L10)
- [plugins/examples/base64-worker/index.js:12-19](file://plugins/examples/base64-worker/index.js#L12-L19)

## 请求类型与处理流程
协议支持三种请求类型：

| 请求类型 | 典型用途 | 响应类型 | 行为 |
|---|---|---|---|
| `invoke` | 调用插件工具方法 | `result` 或 `error` | 解析 `payload.method` 和 `payload.args`，查找已注册处理器并执行 |
| `cancel` | 取消正在执行的请求 | `result` | 根据 `requestId` 取消对应控制器，返回 `{ cancelled: true }` |
| `ping` | 心跳检测 | `pong` | 原样回显 `requestId`、`pluginId`、`sessionId` |

### invoke 处理流程
```mermaid
flowchart TD
    Start(["收到 invoke 请求"]) --> Validate["校验请求结构"]
    Validate --> Valid{"校验通过？"}
    Valid -->|否| InvalidError["返回 invalid_request 错误"]
    Valid -->|是| CheckPlugin["校验 pluginId 是否匹配"]
    CheckPlugin --> PluginMatch{"pluginId 匹配？"}
    PluginMatch -->|否| PluginMismatch["返回 plugin_mismatch 错误"]
    PluginMatch -->|是| CheckPermission["校验所需权限"]
    CheckPermission --> PermissionOk{"权限通过？"}
    PermissionOk -->|否| PermissionDenied["返回 permission_denied 错误"]
    PermissionOk -->|是| ParsePayload["解析 payload.method 和 payload.args"]
    ParsePayload --> FindHandler["查找已注册处理器"]
    FindHandler --> HandlerFound{"找到处理器？"}
    HandlerFound -->|否| UnknownMethod["返回 unknown_method 错误"]
    HandlerFound -->|是| Execute["执行处理器并绑定超时"]
    Execute --> Success{"执行成功？"}
    Success -->|是| ReturnResult["返回 result 响应"]
    Success -->|否| ReturnError["返回 error 响应"]
```

**图示来源**   
- [packages/plugin-sdk/src/worker-runtime.ts:29-108](file://packages/plugin-sdk/src/worker-runtime.ts#L29-L108)

### cancel 处理流程
```mermaid
flowchart TD
    Start(["收到 cancel 请求"]) --> Lookup["根据 requestId 查找控制器"]
    Lookup --> Found{"找到控制器？"}
    Found -->|是| Abort["调用 abort()"]
    Abort --> Remove["删除控制器映射"]
    Remove --> CancelResult["返回 { cancelled: true }"]
    Found -->|否| Ignore["忽略或返回空结果"]
```

**图示来源**   
- [packages/plugin-sdk/src/worker-runtime.ts:52-66](file://packages/plugin-sdk/src/worker-runtime.ts#L52-L66)

### ping 处理流程
```mermaid
flowchart TD
    Start(["收到 ping 请求"]) --> Pong["返回 pong 响应"]
```

**图示来源**   
- [packages/plugin-sdk/src/worker-runtime.ts:46-51](file://packages/plugin-sdk/src/worker-runtime.ts#L46-L51)

**章节来源**   
- [packages/plugin-sdk/src/worker-runtime.ts:29-108](file://packages/plugin-sdk/src/worker-runtime.ts#L29-L108)

## 序列化、反序列化和错误处理
协议消息本质上是 JSON 可序列化的对象。宿主向 Worker 发送消息时通常使用 `postMessage`，Worker 接收后解析 `ev.data`；反之亦然。SDK 中的 `isWorkerRequest` 函数提供基础结构校验，包括字段存在性和基本类型检查。

关键行为：
- 如果传入消息不是合法 `WorkerRequest`，运行时直接返回 `invalid_request` 错误。
- `createErrorResponse` 复用请求中的 `requestId`、`pluginId`、`sessionId`，确保错误响应仍可被追踪。
- Worker 示例在 `self.onmessage` 中直接读取 `msg.protocolVersion`、`msg.type`、`msg.payload`，并对异常进行捕获后返回结构化错误。

推荐实践：
- 始终先校验 `protocolVersion` 和 `type`。
- 对 `payload` 做最小必要解析，避免把未经验证的大对象直接传给业务处理器。
- 所有错误响应都应包含 `error.code` 和 `error.message`，便于上层分类和展示。

**章节来源**   
- [packages/plugin-sdk/src/worker-protocol.ts:23-53](file://packages/plugin-sdk/src/worker-protocol.ts#L23-L53)
- [plugins/examples/base64-worker/index.js:12-37](file://plugins/examples/base64-worker/index.js#L12-L37)

## 会话管理与请求追踪
每个消息都携带 `sessionId` 和 `requestId`：
- `sessionId` 表示一次用户会话或任务上下文，适合跨多个工具调用共享状态。
- `requestId` 表示单次请求实例，适合一对一关联请求和响应。

运行时内部使用 `requestId` 作为控制器键，将 `AbortController` 与待取消的请求绑定。这意味着同一会话中可以并发多个请求，取消操作只会影响对应 `requestId` 的任务。

```mermaid
sequenceDiagram
    participant Host as "宿主"
    participant Runtime as "PluginWorkerRuntime"
    participant Controller as "AbortController"
    participant Handler as "工具处理器"

    Host->>Runtime: "invoke 请求"
    Runtime->>Controller: "创建控制器并记录 requestId"
    Runtime->>Handler: "执行 handler(args, signal)"
    Handler-->>Runtime: "返回结果或抛出异常"
    Runtime-->>Host: "result 或 error 响应"
    Note over Runtime,Controller: "finally 中清理定时器与控制器"
```

**图示来源**   
- [packages/plugin-sdk/src/worker-runtime.ts:73-108](file://packages/plugin-sdk/src/worker-runtime.ts#L73-L108)

**章节来源**   
- [packages/plugin-sdk/src/worker-runtime.ts:10-25](file://packages/plugin-sdk/src/worker-runtime.ts#L10-L25)
- [packages/plugin-sdk/src/worker-runtime.ts:73-108](file://packages/plugin-sdk/src/worker-runtime.ts#L73-L108)

## 超时、取消与资源清理
默认超时时间为 5000 毫秒，可通过 `timeoutMs` 配置；清单中也允许插件声明自己的最大执行时间，但需在有效范围 100 到 60000 毫秒之间。

超时机制：
- 每次 `invoke` 都会创建新的 `AbortController`。
- 启动定时器，到期后调用 `controller.abort()`。
- 处理器收到 `AbortSignal`，应在合适位置检查信号并尽早退出。
- 如果处理器因超时或取消抛出错误，运行时将其归类为 `timeout`。

取消机制：
- `cancel` 请求通过 `requestId` 定位控制器并触发中止。
- 运行时返回 `result`，其中 `cancelled` 为 `true`。
- 控制器映射在取消后删除，避免内存泄漏。

资源清理：
- 无论成功还是失败，`finally` 块都会清除定时器并删除控制器。
- 这保证了即使处理器挂起或抛出未捕获异常，运行时也能回收资源。

**章节来源**   
- [packages/plugin-sdk/src/worker-runtime.ts:67-108](file://packages/plugin-sdk/src/worker-runtime.ts#L67-L108)
- [packages/plugin-sdk/src/manifest.ts:12-18](file://packages/plugin-sdk/src/manifest.ts#L12-L18)
- [packages/plugin-sdk/src/manifest.ts:66-74](file://packages/plugin-sdk/src/manifest.ts#L66-L74)

## 完整消息交换示例
以下示例展示工具调用、取消操作和心跳检测的完整消息流。为避免泄露具体实现细节，这里只描述字段结构和流转顺序。

### 工具调用
1. 宿主构造 `WorkerRequest`，设置 `type` 为 `invoke`，`payload.method` 为工具名，`payload.args` 为输入参数。
2. Worker 或运行时解析 `payload.method`，查找对应处理器。
3. 处理器执行完成后返回业务结果。
4. 宿主收到 `WorkerResponse`，`type` 为 `result`，`result` 中包含业务数据。

### 取消操作
1. 宿主构造 `WorkerRequest`，`type` 为 `cancel`，`requestId` 与之前 `invoke` 相同。
2. 运行时查找对应控制器并调用 `abort()`。
3. 宿主收到 `WorkerResponse`，`type` 为 `result`，`result.cancelled` 为 `true`。

### 心跳检测
1. 宿主构造 `WorkerRequest`，`type` 为 `ping`。
2. Worker 或运行时返回 `pong` 响应，保留原始 `requestId`、`pluginId`、`sessionId`。
3. 宿主用 `pong` 判断 Worker 是否存活。

```mermaid
sequenceDiagram
    participant Host as "宿主"
    participant Runtime as "PluginWorkerRuntime"
    participant Worker as "示例 Base64 Worker"

    Host->>Runtime: "ping 请求"
    Runtime-->>Host: "pong 响应"

    Host->>Runtime: "invoke 请求<br/>payload.method=encode"
    Runtime->>Worker: "转发 invoke 消息"
    Worker-->>Runtime: "返回 result"
    Runtime-->>Host: "返回 result"

    Host->>Runtime: "cancel 请求"
    Runtime-->>Host: "返回 { cancelled: true }"
```

**图示来源**   
- [packages/plugin-sdk/src/worker-runtime.ts:29-108](file://packages/plugin-sdk/src/worker-runtime.ts#L29-L108)
- [plugins/examples/base64-worker/index.js:12-37](file://plugins/examples/base64-worker/index.js#L12-L37)

**章节来源**   
- [packages/plugin-sdk/src/worker-runtime.test.ts:1-53](file://packages/plugin-sdk/src/worker-runtime.test.ts#L1-L53)
- [plugins/examples/base64-worker/index.js:12-37](file://plugins/examples/base64-worker/index.js#L12-L37)

## 错误代码参考
运行时和示例插件共同定义了以下错误场景：

| 错误代码 | 来源 | 含义 | 常见原因 |
|---|---|---|---|
| `invalid_request` | 运行时 | 消息不符合 `WorkerRequest` 结构 | 缺少字段、类型错误、协议版本不一致 |
| `plugin_mismatch` | 运行时 | 请求中的 `pluginId` 与运行时配置不匹配 | 宿主把消息发给了错误的插件实例 |
| `unsupported` | 运行时 | 不支持的 `type` 值 | 使用了协议未定义的请求类型 |
| `permission_denied` | 运行时 | 权限校验失败 | 未满足 `requiredPermission` 或未通过 `assertPermission` |
| `unknown_method` | 运行时 | 未注册对应处理器 | `payload.method` 不存在 |
| `timeout` | 运行时 | 处理器执行超时或被取消 | 长时间阻塞、未监听 `AbortSignal` |
| `runtime_error` | 运行时、示例插件 | 业务层抛出异常 | 参数错误、业务逻辑异常 |
| `protocol` | 示例插件 | Worker 检测到协议版本错误 | 客户端使用了非 v1 协议 |

错误响应统一通过 `createErrorResponse` 构建，保证字段一致性。

**章节来源**   
- [packages/plugin-sdk/src/worker-runtime.ts:33-108](file://packages/plugin-sdk/src/worker-runtime.ts#L33-L108)
- [packages/plugin-sdk/src/worker-protocol.ts:35-53](file://packages/plugin-sdk/src/worker-protocol.ts#L35-L53)
- [plugins/examples/base64-worker/index.js:12-37](file://plugins/examples/base64-worker/index.js#L12-L37)

## 插件开发者实现指南
插件开发者需要同时理解两类接口：协议消息和运行时能力。

### 最小 Worker 实现要点
- 监听 `self.onmessage`。
- 校验 `protocolVersion`。
- 区分 `ping`、`invoke` 等类型。
- 对 `invoke` 解析 `payload.method` 和 `payload.args`。
- 成功时返回 `type=result`，失败时返回 `type=error`。
- 所有响应都应携带 `protocolVersion`、`requestId`、`pluginId`、`sessionId`。

### 运行时注册处理器要点
- 使用 `register(method, handler)` 注册工具方法。
- 处理器签名接收 `args` 和 `AbortSignal`。
- 在长时间操作中检查 `signal.aborted`，及时返回。
- 使用 `timeoutMs` 控制执行上限。
- 如需权限控制，配置 `requiredPermission` 并提供 `assertPermission`。

### 清单配置要点
- `id` 必须与协议消息中的 `pluginId` 一致。
- `runtime` 应为 `worker`。
- `entry` 指向 Worker 入口脚本。
- `permissions` 声明插件需要的权限。
- `timeoutMs` 可限制插件最大执行时间。

**章节来源**   
- [packages/plugin-sdk/src/worker-runtime.ts:10-25](file://packages/plugin-sdk/src/worker-runtime.ts#L10-L25)
- [packages/plugin-sdk/src/worker-runtime.ts:29-108](file://packages/plugin-sdk/src/worker-runtime.ts#L29-L108)
- [packages/plugin-sdk/src/manifest.ts:1-109](file://packages/plugin-sdk/src/manifest.ts#L1-L109)
- [plugins/examples/base64-worker/index.js:1-37](file://plugins/examples/base64-worker/index.js#L1-L37)

## 调试技巧
- 使用 `ping` 请求快速检测 Worker 是否存活。
- 在 `handle` 调用前后记录 `requestId`，便于追踪请求生命周期。
- 对 `error.code` 进行分类统计，快速定位常见问题。
- 在 Worker 中输出结构化日志，使用 `WorkerResponse.type='log'` 时携带 `level` 和 `message`。
- 使用单元测试验证处理器返回值、超时行为和权限拒绝路径。
- 对比示例 Worker 的实现，确认消息字段和错误格式是否符合协议。

**章节来源**   
- [packages/plugin-sdk/src/worker-runtime.test.ts:1-53](file://packages/plugin-sdk/src/worker-runtime.test.ts#L1-L53)
- [packages/plugin-sdk/src/worker-protocol.ts:11-21](file://packages/plugin-sdk/src/worker-protocol.ts#L11-L21)

## 架构总览
Worker 通信协议在 SDK 中被抽象为类型、常量和运行时，示例插件提供 JavaScript 端参考实现，Web 端的 Iframe 协议则采用相似信封结构但独立命名空间。

```mermaid
classDiagram
    class WorkerProtocol {
        +number protocolVersion
        +string type
        +string requestId
        +string pluginId
        +string sessionId
        +any payload
    }

    class WorkerResponse {
        +number protocolVersion
        +string type
        +string requestId
        +string pluginId
        +string sessionId
        +any result
        +object error
        +string level
        +string message
    }

    class PluginWorkerRuntime {
        -Map handlers
        -Map controllers
        +register(method, handler)
        +handle(message) Promise~WorkerResponse~
    }

    class ManifestV1 {
        +number schemaVersion
        +string id
        +string name
        +string version
        +string runtime
        +string entry
        +array permissions
        +number timeoutMs
    }

    WorkerProtocol <.. PluginWorkerRuntime : "输入"
    PluginWorkerRuntime ..> WorkerResponse : "输出"
    ManifestV1 --> PluginWorkerRuntime : "配置"
```

**图示来源**   
- [packages/plugin-sdk/src/worker-protocol.ts:1-53](file://packages/plugin-sdk/src/worker-protocol.ts#L1-L53)
- [packages/plugin-sdk/src/worker-runtime.ts:10-108](file://packages/plugin-sdk/src/worker-runtime.ts#L10-L108)
- [packages/plugin-sdk/src/manifest.ts:1-109](file://packages/plugin-sdk/src/manifest.ts#L1-L109)

## 依赖关系分析
SDK 内部模块职责清晰：
- `worker-protocol.ts` 定义协议类型、常量和辅助函数。
- `worker-runtime.ts` 依赖协议类型，实现请求分发、超时、取消和权限校验。
- `index.ts` 重新导出所有公共 API。
- `manifest.ts` 定义插件清单结构，运行时和宿主可据此校验插件能力。

外部相关组件：
- Web 端的 Iframe 协议具有类似信封结构，但与 Worker 协议分开维护。
- 示例 Base64 Worker 展示了最小可运行的协议实现。

```mermaid
graph LR
    Protocol["worker-protocol.ts"] --> Runtime["worker-runtime.ts"]
    Index["index.ts"] --> Protocol
    Index --> Runtime
    Manifest["manifest.ts"] --> Runtime
    WebIFrame["apps/web/src/plugins/iframe/protocol.ts"] -. "概念相似" .-> Protocol
    ExampleWorker["plugins/examples/base64-worker/index.js"] -. "协议实现" .-> Protocol
```

**图示来源**   
- [packages/plugin-sdk/src/index.ts:1-3](file://packages/plugin-sdk/src/index.ts#L1-L3)
- [packages/plugin-sdk/src/worker-protocol.ts:1-53](file://packages/plugin-sdk/src/worker-protocol.ts#L1-L53)
- [packages/plugin-sdk/src/worker-runtime.ts:1-108](file://packages/plugin-sdk/src/worker-runtime.ts#L1-L108)
- [packages/plugin-sdk/src/manifest.ts:1-109](file://packages/plugin-sdk/src/manifest.ts#L1-L109)
- [apps/web/src/plugins/iframe/protocol.ts:1-44](file://apps/web/src/plugins/iframe/protocol.ts#L1-L44)
- [plugins/examples/base64-worker/index.js:1-37](file://plugins/examples/base64-worker/index.js#L1-L37)

**章节来源**   
- [packages/plugin-sdk/src/index.ts:1-3](file://packages/plugin-sdk/src/index.ts#L1-L3)
- [packages/plugin-sdk/src/worker-protocol.ts:1-53](file://packages/plugin-sdk/src/worker-protocol.ts#L1-L53)
- [packages/plugin-sdk/src/worker-runtime.ts:1-108](file://packages/plugin-sdk/src/worker-runtime.ts#L1-L108)
- [packages/plugin-sdk/src/manifest.ts:1-109](file://packages/plugin-sdk/src/manifest.ts#L1-L109)
- [apps/web/src/plugins/iframe/protocol.ts:1-44](file://apps/web/src/plugins/iframe/protocol.ts#L1-L44)
- [plugins/examples/base64-worker/index.js:1-37](file://plugins/examples/base64-worker/index.js#L1-L37)

## 性能与扩展性
- 每个 `invoke` 都会创建 `AbortController` 和定时器，因此应避免频繁创建短生命周期且无意义的 Worker 连接。
- 处理器应尽量异步友好，避免阻塞事件循环。
- 大对象载荷会增加序列化开销，建议在 `payload.args` 中仅传递必要数据。
- 可扩展 `WorkerHandler` 的类型签名，增加更多上下文参数，但应保持与现有 `args` 和 `signal` 模式兼容。
- 可扩展日志通道，例如让 Worker 定期上报进度，宿主据此更新 UI。

[本节为通用指导，不直接分析具体源码]

## 故障排查
常见问题及定位方式：

| 现象 | 可能原因 | 排查步骤 |
|---|---|---|
| 收到 `invalid_request` | 消息结构不完整或类型错误 | 检查 `protocolVersion`、`type`、`requestId`、`pluginId`、`sessionId` |
| 收到 `plugin_mismatch` | 消息发给了错误插件 | 核对 `pluginId` 是否与运行时配置一致 |
| 收到 `unknown_method` | 未注册对应方法 | 检查 `payload.method` 是否与 `register` 调用一致 |
| 收到 `permission_denied` | 权限校验失败 | 检查 `requiredPermission` 和 `assertPermission` 实现 |
| 收到 `timeout` | 处理器执行过慢或未监听取消信号 | 缩短超时时间、添加 `signal.aborted` 检查 |
| Worker 无响应 | Worker 未启动或消息未到达 | 使用 `ping` 检测，检查 `self.onmessage` |
| 示例插件报 `protocol` 错误 | 客户端协议版本不是 1 | 升级客户端或使用协议常量 |

**章节来源**   
- [packages/plugin-sdk/src/worker-runtime.test.ts:1-53](file://packages/plugin-sdk/src/worker-runtime.test.ts#L1-L53)
- [plugins/examples/base64-worker/index.js:12-37](file://plugins/examples/base64-worker/index.js#L12-L37)

## 结论
oh-my-tools 的 Worker 通信协议以简洁的结构化消息为核心，通过 `protocolVersion`、`type`、`requestId`、`pluginId`、`sessionId` 和 `payload` 字段完成版本控制、路由、追踪和数据传递。运行时负责安全地分发请求、管理超时和取消、校验权限，并将业务结果或错误标准化返回。插件开发者只需遵循协议契约，即可在 Worker、Iframe 或测试环境中实现一致的工具调用体验。

对于后续演进，建议：
- 保持协议向后兼容，必要时通过版本号协商。
- 扩展日志和进度通道，提升可观测性。
- 完善权限模型，使 `payload` 的访问边界更清晰。
- 增加协议测试用例，覆盖所有错误分支和边界情况。

[本节为总结性内容，不直接分析具体源码]