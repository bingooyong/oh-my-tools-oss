# Worker 通信协议

<cite>
**本文引用的文件**   
- [worker-protocol.ts](file://packages/plugin-sdk/src/worker-protocol.ts)
- [worker-runtime.ts](file://packages/plugin-sdk/src/worker-runtime.ts)
- [index.ts](file://packages/plugin-sdk/src/index.ts)
- [base64-worker/index.js](file://plugins/examples/base64-worker/index.js)
- [0006-plugin-runtime.md](file://docs/adr/0006-plugin-runtime.md)
</cite>

## 目录
1. [简介](#简介)
2. [项目结构](#项目结构)
3. [核心组件](#核心组件)
4. [架构总览](#架构总览)
5. [详细组件分析](#详细组件分析)
6. [依赖关系分析](#依赖关系分析)
7. [性能考虑](#性能考虑)
8. [故障排查指南](#故障排查指南)
9. [结论](#结论)

## 简介
本文档面向 oh-my-tools 的插件系统，聚焦于 Host（宿主）与 Worker（工作进程或类 Worker 运行时）之间的 postMessage 通信协议 v1。文档基于仓库中的 TypeScript SDK 和示例 Worker，完整定义请求、响应、语义、关联机制、隔离策略、会话管理、错误传播、验证规则与兼容性设计，并给出序列图、数据流图和调试建议，帮助读者在实现或扩展 Worker 时具备一致的理解。

## 项目结构
Worker 通信协议的核心位于 `packages/plugin-sdk`，对外通过统一入口导出；示例 Worker 位于 `plugins/examples/base64-worker`；运行模式决策记录在 ADR 文档中。

```mermaid
graph TB
  subgraph "SDK"
    P["packages/plugin-sdk/src/worker-protocol.ts"]
    R["packages/plugin-sdk/src/worker-runtime.ts"]
    I["packages/plugin-sdk/src/index.ts"]
  end

  subgraph "示例"
    E["plugins/examples/base64-worker/index.js"]
  end

  subgraph "文档"
    A["docs/adr/0006-plugin-runtime.md"]
  end

  I --> P
  I --> R
  R --> P
  E -.->|"postMessage v1"| R
  A -->|"决策: Worker-first"| R
```

图表来源
- [worker-protocol.ts:1-53](file://packages/plugin-sdk/src/worker-protocol.ts#L1-L53)
- [worker-runtime.ts:1-108](file://packages/plugin-sdk/src/worker-runtime.ts#L1-L108)
- [index.ts:1-3](file://packages/plugin-sdk/src/index.ts#L1-L3)
- [base64-worker/index.js:1-37](file://plugins/examples/base64-worker/index.js#L1-L37)
- [0006-plugin-runtime.md:1-15](file://docs/adr/0006-plugin-runtime.md#L1-L15)

章节来源
- [worker-protocol.ts:1-53](file://packages/plugin-sdk/src/worker-protocol.ts#L1-L53)
- [worker-runtime.ts:1-108](file://packages/plugin-sdk/src/worker-runtime.ts#L1-L108)
- [index.ts:1-3](file://packages/plugin-sdk/src/index.ts#L1-L3)
- [base64-worker/index.js:1-37](file://plugins/examples/base64-worker/index.js#L1-L37)
- [0006-plugin-runtime.md:1-15](file://docs/adr/0006-plugin-runtime.md#L1-L15)

## 核心组件
- 协议定义：包含版本常量、请求类型、响应类型、数据结构、消息校验器和错误构造器。
- 运行时：提供注册处理器、处理请求、权限检查、取消、超时控制、错误归一化等能力。
- 示例 Worker：演示如何消费 v1 协议进行 Base64 编解码。

章节来源
- [worker-protocol.ts:1-53](file://packages/plugin-sdk/src/worker-protocol.ts#L1-L53)
- [worker-runtime.ts:1-108](file://packages/plugin-sdk/src/worker-runtime.ts#L1-L108)
- [base64-worker/index.js:1-37](file://plugins/examples/base64-worker/index.js#L1-L37)

## 架构总览
Host 与 Worker 之间通过 postMessage 交换结构化消息。Host 侧可使用 SDK 提供的 `PluginWorkerRuntime` 做本地测试或纯转换任务；浏览器端则使用真实 Worker，但遵循同一协议。

```mermaid
sequenceDiagram
  participant Host as "宿主进程"
  participant Runtime as "PluginWorkerRuntime"
  participant Handler as "业务处理器"
  participant W as "Worker(示例)"

  Host->>Runtime: "发送 invoke/cancel/ping"
  alt ping
    Runtime-->>Host: "pong"
  else cancel
    Runtime-->>Host: "result{cancelled:true}"
  else invoke
    Runtime->>Handler: "执行 payload.method(args, signal)"
    alt 成功
      Handler-->>Runtime: "返回结果"
      Runtime-->>Host: "result"
    else 异常或取消
      Handler-->>Runtime: "抛出错误或被 AbortSignal 触发"
      Runtime-->>Host: "error{code,message}"
    end
  end

  Note over W: "示例 Worker 直接实现 v1 协议"
```

图表来源
- [worker-runtime.ts:23-107](file://packages/plugin-sdk/src/worker-runtime.ts#L23-L107)
- [base64-worker/index.js:12-37](file://plugins/examples/base64-worker/index.js#L12-L37)

## 详细组件分析

### 协议 v1 规范

#### 版本与类型
- 协议版本固定为 1。
- 请求类型：`invoke`、`cancel`、`ping`。
- 响应类型：`result`、`error`、`pong`、`log`。

#### 请求结构 WorkerRequest
- protocolVersion：固定为 1。
- type：请求类型。
- requestId：本次调用的唯一标识，用于关联请求与响应、以及 cancel。
- pluginId：插件标识，用于隔离不同插件的消息空间。
- sessionId：会话标识，用于将多次调用归入同一会话。
- payload：可选负载，默认由宿主侧不记录日志。

#### 响应结构 WorkerResponse
- protocolVersion：固定为 1。
- type：响应类型。
- requestId：与请求一一对应。
- pluginId：与请求保持一致。
- sessionId：与请求保持一致。
- result：成功时的业务结果。
- error：失败时的结构化错误，包含 code 与 message。
- level/message：用于日志类型响应。

#### 消息校验
- 校验函数要求对象存在且包含 protocolVersion、type、requestId、pluginId、sessionId，其中后四者必须为字符串。
- 未通过校验的消息会被视为无效请求。

章节来源
- [worker-protocol.ts:1-53](file://packages/plugin-sdk/src/worker-protocol.ts#L1-L53)

### 请求语义与使用场景

#### invoke
- 用途：调用具体业务方法。
- 负载约定：payload 通常包含 method 和 args，默认 method 为 run。
- 行为：根据 method 查找已注册的处理器；若不存在则返回 unknown_method；若处理器抛错或被取消，则返回 runtime_error 或 timeout。

#### cancel
- 用途：取消指定 requestId 的异步任务。
- 行为：找到对应控制器并中止，随后清理映射；向宿主返回 result{cancelled:true}。

#### ping
- 用途：心跳检测或通道连通性检查。
- 行为：立即返回 pong，携带相同元字段。

章节来源
- [worker-runtime.ts:23-107](file://packages/plugin-sdk/src/worker-runtime.ts#L23-L107)

### 关联机制、隔离策略与会话管理

- requestId 关联：Host 在发起 invoke 时生成唯一 requestId，Worker 在 result/error/pong 中回传同一 requestId，便于匹配。
- pluginId 隔离：Worker 运行时拒绝与自身配置不一致的 pluginId，避免跨插件消息误用。
- sessionId 管理：所有响应保留原始 sessionId，可用于会话级限流、审计或资源清理。

章节来源
- [worker-runtime.ts:34-52](file://packages/plugin-sdk/src/worker-runtime.ts#L34-L52)
- [worker-runtime.ts:64-72](file://packages/plugin-sdk/src/worker-runtime.ts#L64-L72)

### 数据流图

```mermaid
flowchart TD
  Start(["收到消息"]) --> Validate{"是否满足 v1 校验?"}
  Validate -->|否| Invalid["返回 invalid_request"]
  Validate -->|是| CheckType{"type 是什么?"}
  CheckType -->|ping| Ping["返回 pong"]
  CheckType -->|cancel| Cancel["按 requestId 中止并返回 cancelled"]
  CheckType -->|invoke| Invoke["解析 method/args<br/>注册 AbortController"]
  Invoke --> Permission{"是否需要权限检查?"}
  Permission -->|需要且失败| PermErr["返回 permission_denied"]
  Permission -->|通过| Lookup{"是否存在处理器?"}
  Lookup -->|否| Unknown["返回 unknown_method"]
  Lookup -->|是| Exec["执行处理器"]
  Exec --> Result{"是否成功?"}
  Result -->|是| Ok["返回 result"]
  Result -->|否| Err["返回 error"]
  Ok --> End(["结束"])
  Err --> End
  Cancel --> End
  Ping --> End
  PermErr --> End
  Unknown --> End
  Invalid --> End
```

图表来源
- [worker-runtime.ts:34-107](file://packages/plugin-sdk/src/worker-runtime.ts#L34-L107)

### 错误传播机制
- 无效请求：返回 invalid_request。
- 插件标识不匹配：返回 plugin_mismatch。
- 未知方法：返回 unknown_method。
- 权限不足：返回 permission_denied。
- 运行时异常：返回 runtime_error。
- 超时或取消：返回 timeout。
- 协议错误（示例 Worker）：返回 bad protocol。

错误统一封装为 error.code + error.message，便于宿主侧分类展示。

章节来源
- [worker-runtime.ts:34-107](file://packages/plugin-sdk/src/worker-runtime.ts#L34-L107)
- [base64-worker/index.js:12-37](file://plugins/examples/base64-worker/index.js#L12-L37)

### 类型安全保证
- 协议层通过显式类型声明约束请求/响应的字段与取值范围。
- isWorkerRequest 在运行期提供类型守卫，确保后续逻辑只处理合法结构。
- createErrorResponse 集中构造错误响应，保证字段一致性。

章节来源
- [worker-protocol.ts:1-53](file://packages/plugin-sdk/src/worker-protocol.ts#L1-L53)
- [worker-runtime.ts:1-21](file://packages/plugin-sdk/src/worker-runtime.ts#L1-L21)

### 向后兼容性设计
- 协议版本常量 PROTOCOL_VERSION 作为单一事实源，Host 与 Worker 共同依赖，降低版本漂移风险。
- 示例 Worker 对 protocolVersion 做前置判断，遇到非 v1 消息仍返回结构化错误，避免静默失败。
- 新增字段采用可选字段策略，旧实现仍可忽略未知字段。

章节来源
- [worker-protocol.ts:1-10](file://packages/plugin-sdk/src/worker-protocol.ts#L1-L10)
- [base64-worker/index.js:12-17](file://plugins/examples/base64-worker/index.js#L12-L17)

### 协议实现示例
示例 Worker 展示了完整的 v1 处理流程：
- 读取 self.onmessage 事件的数据。
- 校验 protocolVersion。
- 分别处理 ping、invoke。
- 在 invoke 分支内根据 method 路由到 encode/decode。
- 统一以 v1 协议格式 postMessage 返回 result 或 error。

章节来源
- [base64-worker/index.js:1-37](file://plugins/examples/base64-worker/index.js#L1-L37)

### 运行时处理流程
SDK 的 PluginWorkerRuntime.handle 实现了以下关键步骤：
- 校验消息是否为合法 WorkerRequest。
- 校验 pluginId 是否与运行时配置一致。
- 特殊处理 ping、cancel。
- 对于 invoke，解析 method/args，查找处理器。
- 创建 AbortController，设置超时，执行 Promise.race。
- 捕获异常，归类为 timeout 或 runtime_error。
- 清理定时器与控制器映射。

章节来源
- [worker-runtime.ts:23-107](file://packages/plugin-sdk/src/worker-runtime.ts#L23-L107)

## 依赖关系分析

```mermaid
classDiagram
  class WorkerProtocol {
    +PROTOCOL_VERSION : 1
    +isWorkerRequest(msg) bool
    +createErrorResponse(req, code, message) WorkerResponse
  }

  class WorkerRuntime {
    -handlers : Map
    -controllers : Map
    +register(method, handler) void
    +handle(message) Promise~WorkerResponse~
  }

  class ExampleWorker {
    +onmessage(event) void
  }

  WorkerRuntime --> WorkerProtocol : "使用"
  ExampleWorker --> WorkerProtocol : "遵循"
```

图表来源
- [worker-protocol.ts:1-53](file://packages/plugin-sdk/src/worker-protocol.ts#L1-L53)
- [worker-runtime.ts:1-108](file://packages/plugin-sdk/src/worker-runtime.ts#L1-L108)
- [base64-worker/index.js:1-37](file://plugins/examples/base64-worker/index.js#L1-L37)

章节来源
- [index.ts:1-3](file://packages/plugin-sdk/src/index.ts#L1-L3)
- [worker-protocol.ts:1-53](file://packages/plugin-sdk/src/worker-protocol.ts#L1-L53)
- [worker-runtime.ts:1-108](file://packages/plugin-sdk/src/worker-runtime.ts#L1-L108)
- [base64-worker/index.js:1-37](file://plugins/examples/base64-worker/index.js#L1-L37)

## 性能考虑
- 取消优先：cancel 会立即中止控制器并从映射中删除，避免长时间运行的处理器继续占用资源。
- 超时保护：默认超时时间为 5000ms，可通过选项调整；超时与取消均走统一的 abort 路径。
- 最小化日志：payload 默认不被宿主记录，减少序列化与 I/O 开销。
- 处理器注册一次复用：handlers 映射在实例生命周期内复用，避免重复创建。
- 控制器及时清理：finally 中清除定时器与控制器，防止内存泄漏。

[本节为通用优化建议，不直接分析具体代码行]

## 故障排查指南
- 无效请求：检查是否缺少 protocolVersion、type、requestId、pluginId、sessionId，或其类型不是字符串。
- 插件不匹配：确认请求中的 pluginId 与运行时配置的 pluginId 一致。
- 未知方法：确认 payload.method 是否在运行时已 register。
- 权限不足：当启用 requiredPermission 且 assertPermission 返回 false 时，会返回 permission_denied。
- 超时：确认处理器是否监听 AbortSignal 并及时退出；必要时增大 timeoutMs。
- 协议错误：示例 Worker 在非 v1 版本时返回 bad protocol，升级双方协议版本可解决。

章节来源
- [worker-runtime.ts:34-107](file://packages/plugin-sdk/src/worker-runtime.ts#L34-L107)
- [base64-worker/index.js:12-37](file://plugins/examples/base64-worker/index.js#L12-L37)

## 结论
oh-my-tools 的 Worker 通信协议 v1 通过明确的类型定义、严格的校验规则和清晰的语义划分，提供了稳定可扩展的 Host-Worker 通信基础。结合 PluginWorkerRuntime 的运行时能力，开发者可以方便地实现带权限、可取消、超时可观测的插件任务。示例 Worker 进一步示范了如何在真实 Worker 环境中遵循该协议。建议在扩展时保持对 protocolVersion 的兼容处理，充分利用 requestId/pluginId/sessionId 实现可追踪、可隔离、可审计的插件体系。