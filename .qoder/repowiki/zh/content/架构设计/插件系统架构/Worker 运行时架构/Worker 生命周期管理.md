# Worker 生命周期管理

<cite>
**本文引用的文件**   
- [worker-runtime.ts](file://packages/plugin-sdk/src/worker-runtime.ts)
- [worker-protocol.ts](file://packages/plugin-sdk/src/worker-protocol.ts)
- [index.ts](file://packages/plugin-sdk/src/index.ts)
- [base64-worker/index.js](file://plugins/examples/base64-worker/index.js)
- [0006-plugin-runtime.md](file://docs/adr/0006-plugin-runtime.md)
</cite>

## 目录
1. [引言](#引言)
2. [项目结构](#项目结构)
3. [核心组件](#核心组件)
4. [架构总览](#架构总览)
5. [详细组件分析](#详细组件分析)
6. [依赖关系分析](#依赖关系分析)
7. [性能与并发特性](#性能与并发特性)
8. [故障排查指南](#故障排查指南)
9. [结论](#结论)

## 引言
本文围绕 `PluginWorkerRuntime` 类，系统说明 oh-my-tools 插件 SDK 中的 Worker 生命周期管理。重点包括：运行时初始化、处理器注册、消息分发、超时控制、取消机制、权限校验、资源清理和错误恢复策略。同时结合协议定义和示例 Worker，给出状态图、时序图和流程图，并总结并发请求处理、内存管理和调试最佳实践。

该设计采用“进程内模拟 Worker”的运行时，复用与真实浏览器 Worker 相同的消息协议，便于测试、纯函数转换以及后续在真实 Worker 中集成。

## 项目结构
与 Worker 生命周期直接相关的代码集中在插件 SDK 包中，示例 Worker 则位于 plugins 目录。

```mermaid
graph TB
  subgraph "插件 SDK"
    A["worker-protocol.ts<br/>协议类型与校验"]
    B["worker-runtime.ts<br/>PluginWorkerRuntime 实现"]
    C["index.ts<br/>统一导出"]
  end

  subgraph "示例插件"
    D["plugins/examples/base64-worker/index.js<br/>示例 Worker 入口"]
  end

  E["ADR 0006<br/>插件运行时决策"]

  A --> B
  B --> D
  C --> A
  C --> B
  E -.-> B
```

**图表来源**
- [worker-protocol.ts:1-53](file://packages/plugin-sdk/src/worker-protocol.ts#L1-L53)
- [worker-runtime.ts:1-108](file://packages/plugin-sdk/src/worker-runtime.ts#L1-L108)
- [index.ts:1-3](file://packages/plugin-sdk/src/index.ts#L1-L3)
- [base64-worker/index.js:1-37](file://plugins/examples/base64-worker/index.js#L1-L37)
- [0006-plugin-runtime.md:1-15](file://docs/adr/0006-plugin-runtime.md#L1-L15)

**章节来源**
- [worker-protocol.ts:1-53](file://packages/plugin-sdk/src/worker-protocol.ts#L1-L53)
- [worker-runtime.ts:1-108](file://packages/plugin-sdk/src/worker-runtime.ts#L1-L108)
- [index.ts:1-3](file://packages/plugin-sdk/src/index.ts#L1-L3)
- [base64-worker/index.js:1-37](file://plugins/examples/base64-worker/index.js#L1-L37)
- [0006-plugin-runtime.md:1-15](file://docs/adr/0006-plugin-runtime.md#L1-L15)

## 核心组件
- `PluginWorkerRuntime`：进程内 Worker 运行时，负责处理器注册、请求校验、方法分发、超时与取消控制、权限检查、结果封装和资源释放。
- `WorkerRequest` / `WorkerResponse`：Host 与 Worker 之间的消息契约，包含协议版本、请求标识、插件标识、会话标识及负载或错误体。
- `isWorkerRequest` / `createErrorResponse`：协议校验与错误响应构造工具。
- 示例 Worker：演示基于相同协议的 Worker 端最小实现。

关键职责划分：
- 协议层：定义数据结构、校验函数与错误构造器。
- 运行时层：维护处理器映射表、活跃控制器映射表，协调请求生命周期。
- 插件侧：通过 `register` 注册业务处理器，并通过标准协议响应。

**章节来源**
- [worker-runtime.ts:1-108](file://packages/plugin-sdk/src/worker-runtime.ts#L1-L108)
- [worker-protocol.ts:1-53](file://packages/plugin-sdk/src/worker-protocol.ts#L1-L53)
- [base64-worker/index.js:1-37](file://plugins/examples/base64-worker/index.js#L1-L37)

## 架构总览
下图展示 Host 调用 PluginWorkerRuntime 的典型流程：从消息到达、校验、权限检查、处理器分发，到超时/取消控制与最终结果返回。

```mermaid
sequenceDiagram
  participant Host as "调用方"
  participant Runtime as "PluginWorkerRuntime"
  participant Handlers as "处理器映射表"
  participant Ctrl as "AbortController 集合"

  Host->>Runtime: "handle(message)"
  Runtime->>Runtime: "校验协议字段"
  alt "ping"
    Runtime-->>Host: "pong"
  else "cancel"
    Runtime->>Ctrl: "abort(requestId)"
    Runtime->>Ctrl: "删除控制器"
    Runtime-->>Host: "result(cancelled)"
  else "invoke"
    Runtime->>Runtime: "权限检查(可选)"
    Runtime->>Handlers: "查找 method 处理器"
    alt "未找到处理器"
      Runtime-->>Host: "error(unknown_method)"
    else "找到处理器"
      Runtime->>Ctrl: "创建 AbortController"
      Runtime->>Ctrl: "设置定时超时"
      Runtime->>Handlers: "handler(args, signal)"
      Handlers-->>Runtime: "成功结果 或 抛出异常"
      Runtime->>Ctrl: "清除定时器"
      Runtime->>Ctrl: "删除控制器"
      Runtime-->>Host: "result 或 error"
    end
  end
```

**图表来源**
- [worker-runtime.ts:1-108](file://packages/plugin-sdk/src/worker-runtime.ts#L1-L108)
- [worker-protocol.ts:1-53](file://packages/plugin-sdk/src/worker-protocol.ts#L1-L53)

## 详细组件分析

### PluginWorkerRuntime 生命周期状态
`PluginWorkerRuntime` 的生命周期可抽象为如下状态机：

```mermaid
stateDiagram-v2
  [*] --> 已创建
  已创建 --> 已注册 : "register(method, handler)"
  已注册 --> 空闲 : "等待消息"
  空闲 --> 处理中 : "handle(invoke)"
  处理中 --> 已完成 : "成功返回"
  处理中 --> 已取消 : "收到 cancel 或超时"
  已完成 --> 空闲 : "清理控制器"
  已取消 --> 空闲 : "清理控制器"
  空闲 --> 已关闭 : "宿主销毁实例"
```

- **已创建**：构造函数完成，持有配置选项。
- **已注册**：通过 `register` 向内部映射表注册处理器。
- **空闲**：等待 `handle` 调用。
- **处理中**：执行处理器逻辑，期间可能触发超时或取消。
- **已完成**：处理器正常返回。
- **已取消**：由外部 `cancel` 或超时触发。
- **已关闭**：实例不再使用，等待垃圾回收。

**图表来源**
- [worker-runtime.ts:1-108](file://packages/plugin-sdk/src/worker-runtime.ts#L1-L108)

### 处理器注册机制
- `register(method, handler)` 将方法名映射到处理器函数。
- 处理器签名接收两个参数：负载对象与 `AbortSignal`。
- 重复注册同一方法会覆盖之前的处理器。
- 未注册的 `method` 会在 `handle` 阶段返回 `unknown_method` 错误。

建议：
- 在应用启动时集中注册所有处理器。
- 对每个处理器进行命名规范化，避免大小写不一致导致的未知方法错误。
- 若需动态卸载能力，应在宿主侧建立处理器可见性控制，而非仅依赖运行时映射表。

**章节来源**
- [worker-runtime.ts:1-108](file://packages/plugin-sdk/src/worker-runtime.ts#L1-L108)

### 消息处理与方法分发
`handle` 是核心入口，处理三种请求类型：

1. **ping**：快速健康检查，返回 `pong`。
2. **cancel**：根据 `requestId` 中止对应任务并返回取消结果。
3. **invoke**：常规方法调用，执行以下步骤：
   - 校验是否为合法 `WorkerRequest`。
   - 校验 `pluginId` 是否匹配当前运行时实例。
   - 可选权限校验：当配置了 `requiredPermission` 且存在 `assertPermission` 时，必须返回真值。
   - 解析 `payload.method`，默认值为 `run`。
   - 查找处理器；不存在则返回 `unknown_method`。
   - 创建 `AbortController` 并记录到控制器映射表。
   - 设置超时定时器。
   - 使用 `Promise.race` 竞争处理器结果与取消信号。
   - 在 `finally` 中清理定时器和控制器。

```mermaid
flowchart TD
  Start(["进入 handle"]) --> Validate["校验协议字段"]
  Validate --> Valid{"是否有效请求?"}
  Valid -->|否| InvalidResp["返回 invalid_request"]
  Valid -->|是| CheckPlugin["校验 pluginId"]
  CheckPlugin --> Type{"请求类型"}
  Type -->|ping| Pong["返回 pong"]
  Type -->|cancel| Cancel["中止控制器并返回 cancelled"]
  Type -->|invoke| Invoke["解析 payload 与 method"]
  Invoke --> HasHandler{"是否存在处理器?"}
  HasHandler -->|否| UnknownMethod["返回 unknown_method"]
  HasHandler -->|是| Permission["执行权限检查(可选)"]
  Permission --> Permitted{"是否允许?"}
  Permitted -->|否| Denied["返回 permission_denied"]
  Permitted -->|是| CreateCtrl["创建 AbortController"]
  CreateCtrl --> SetTimeout["设置超时定时器"]
  SetTimeout --> Race["Promise.race 处理器与取消信号"]
  Race --> Success{"是否成功?"}
  Success -->|是| ReturnResult["返回 result"]
  Success -->|否| HandleError["捕获异常并分类错误"]
  HandleError --> ReturnError["返回 error"]
  ReturnResult --> Finally["清理定时器与控制器"]
  ReturnError --> Finally
  Cancel --> Finally
  Pong --> End(["结束"])
  InvalidResp --> End
  UnknownMethod --> End
  Denied --> End
```

**图表来源**
- [worker-runtime.ts:1-108](file://packages/plugin-sdk/src/worker-runtime.ts#L1-L108)

**章节来源**
- [worker-runtime.ts:1-108](file://packages/plugin-sdk/src/worker-runtime.ts#L1-L108)

### 超时控制与取消机制
- 每次 `invoke` 都会创建新的 `AbortController`，并以 `requestId` 作为键保存在控制器映射表中。
- 默认超时时间为 5000 毫秒，可通过 `timeoutMs` 配置。
- 超时发生时，控制器被中止，处理器收到的 `AbortSignal` 应主动检测并提前退出。
- 外部 `cancel` 请求会通过 `requestId` 精准定位并中止对应任务。
- 无论成功、失败还是取消，`finally` 块都会清除定时器并从控制器映射表删除条目，避免泄漏。

注意：
- 当前实现以字符串比较判断“超时或取消”，属于简单启发式。若未来扩展更多错误语义，建议显式区分错误码。
- 处理器自身不应忽略 `AbortSignal`，否则可能继续执行无效工作，增加 CPU 与内存压力。

**章节来源**
- [worker-runtime.ts:1-108](file://packages/plugin-sdk/src/worker-runtime.ts#L1-L108)

### 权限检查机制
- 当配置项同时提供 `requiredPermission` 与 `assertPermission` 时，运行时在调用处理器前执行权限断言。
- 断言失败返回 `permission_denied`，不进入处理器执行路径。
- 这是一种轻量级宿主能力门控，适合限制文件系统、网络、原生能力等敏感操作。

建议：
- 将权限模型与插件清单绑定，由安装阶段验证基础权限。
- 运行时权限检查用于细粒度控制，例如按会话、按上下文决定是否允许某类操作。

**章节来源**
- [worker-runtime.ts:1-108](file://packages/plugin-sdk/src/worker-runtime.ts#L1-L108)

### 资源清理与内存安全
关键清理点：
- `finally` 块确保定时器被清除。
- `finally` 块确保控制器映射表中对应 `requestId` 被删除。
- `cancel` 分支也会立即中止并删除控制器。
- 处理器抛出的异常会被捕获并转为错误响应。

潜在风险与建议：
- 如果处理器捕获异常但不终止执行，仍可能在超时后被调度唤醒，造成额外开销。建议在处理器内部也监听 `AbortSignal`。
- 控制器映射表容量受并发请求数限制，应避免无限增长；合理设置最大并发与超时时间。
- 对于长时间运行的异步任务，应主动拆分任务并定期检查取消信号。

**章节来源**
- [worker-runtime.ts:1-108](file://packages/plugin-sdk/src/worker-runtime.ts#L1-L108)

### 协议与示例 Worker
协议定义了请求与响应的通用字段，包括协议版本、类型、请求标识、插件标识、会话标识以及负载或错误体。示例 Worker 展示了如何在真实 Worker 环境中处理 `ping`、`invoke` 等消息，并返回结构化结果。

```mermaid
sequenceDiagram
  participant Host as "调用方"
  participant Runtime as "PluginWorkerRuntime"
  participant Protocol as "协议工具"
  participant ExampleWorker as "示例 base64 Worker"

  Host->>Protocol: "构造 WorkerRequest"
  Host->>Runtime: "handle(request)"
  Runtime->>Runtime: "isWorkerRequest 校验"
  Runtime->>Runtime: "pluginId 校验"
  Runtime->>Runtime: "权限检查(可选)"
  Runtime->>ExampleWorker: "通过协议转发 invoke"
  ExampleWorker-->>Runtime: "result 或 error"
  Runtime-->>Host: "标准化 WorkerResponse"
```

**图表来源**
- [worker-protocol.ts:1-53](file://packages/plugin-sdk/src/worker-protocol.ts#L1-L53)
- [base64-worker/index.js:1-37](file://plugins/examples/base64-worker/index.js#L1-L37)

**章节来源**
- [worker-protocol.ts:1-53](file://packages/plugin-sdk/src/worker-protocol.ts#L1-L53)
- [base64-worker/index.js:1-37](file://plugins/examples/base64-worker/index.js#L1-L37)

## 依赖关系分析
`PluginWorkerRuntime` 依赖协议模块提供的类型、校验与错误构造函数；示例 Worker 独立实现协议端逻辑；SDK 统一导出简化上层引用。

```mermaid
graph LR
  Index["index.ts"] --> Protocol["worker-protocol.ts"]
  Index --> Runtime["worker-runtime.ts"]
  Runtime --> Protocol
  Example["base64-worker/index.js"] --> Protocol
```

**图表来源**
- [index.ts:1-3](file://packages/plugin-sdk/src/index.ts#L1-L3)
- [worker-protocol.ts:1-53](file://packages/plugin-sdk/src/worker-protocol.ts#L1-L53)
- [worker-runtime.ts:1-108](file://packages/plugin-sdk/src/worker-runtime.ts#L1-L108)
- [base64-worker/index.js:1-37](file://plugins/examples/base64-worker/index.js#L1-L37)

**章节来源**
- [index.ts:1-3](file://packages/plugin-sdk/src/index.ts#L1-L3)
- [worker-protocol.ts:1-53](file://packages/plugin-sdk/src/worker-protocol.ts#L1-L53)
- [worker-runtime.ts:1-108](file://packages/plugin-sdk/src/worker-runtime.ts#L1-L108)
- [base64-worker/index.js:1-37](file://plugins/examples/base64-worker/index.js#L1-L37)

## 性能与并发特性
- **并发模型**：Node.js 单线程事件循环下，`PluginWorkerRuntime` 的 `handle` 是异步串行处理的。每个 `invoke` 通过 `Promise.race` 竞争结果与取消信号，但不会创建新线程。
- **超时策略**：默认 5 秒超时适合短时工具调用；长耗时任务应降低超时阈值并配合进度回调或分段处理。
- **控制器映射表**：以 `requestId` 为键存储 `AbortController`，空间复杂度为 O(n)，n 为并发请求数。
- **处理器查找**：基于 `Map` 的方法分发时间复杂度接近 O(1)。
- **错误分类**：当前通过消息文本判断超时或取消，简单高效但不够健壮；建议引入明确错误码。
- **优化建议**：
  - 对热点处理器进行缓存或预编译。
  - 对大数据传输使用零拷贝或流式处理。
  - 为高并发场景设置队列限流，避免大量超时导致频繁 GC。
  - 使用结构化日志记录 `requestId`，便于追踪请求链路。

[本节为通用性能指导，不直接分析具体源码文件]

## 故障排查指南
常见问题与处理建议：

1. **invalid_request**
   - 原因：消息缺少必要协议字段或字段类型不正确。
   - 排查：检查 `protocolVersion`、`type`、`requestId`、`pluginId`、`sessionId`。
   - 参考：协议校验函数。

2. **plugin_mismatch**
   - 原因：消息中的 `pluginId` 与运行时实例不匹配。
   - 排查：确认宿主侧路由是否正确选择对应 `PluginWorkerRuntime`。

3. **unsupported**
   - 原因：消息类型为不支持的类型。
   - 排查：仅支持 `invoke`、`cancel`、`ping`。

4. **permission_denied**
   - 原因：权限断言返回假值。
   - 排查：检查 `requiredPermission` 与 `assertPermission` 的实现。

5. **unknown_method**
   - 原因：未注册对应处理器。
   - 排查：确认 `register` 调用与方法名一致。

6. **timeout**
   - 原因：处理器未在超时时间内完成。
   - 排查：检查处理器耗时、数据库或网络延迟；考虑增加超时或拆分任务。

7. **runtime_error**
   - 原因：处理器抛出非超时异常。
   - 排查：查看错误消息，修复处理器逻辑。

8. **取消后仍继续执行**
   - 原因：处理器未检查 `AbortSignal`。
   - 排查：在处理器中监听信号并提前返回。

**章节来源**
- [worker-runtime.ts:1-108](file://packages/plugin-sdk/src/worker-runtime.ts#L1-L108)
- [worker-protocol.ts:1-53](file://packages/plugin-sdk/src/worker-protocol.ts#L1-L53)

## 结论
`PluginWorkerRuntime` 提供了一个简洁可靠的进程内 Worker 运行时实现。它以协议为中心，将处理器注册、请求校验、权限检查、方法分发、超时控制、取消机制和资源清理整合到一个清晰的生命周期中。配合示例 Worker，可以快速构建可扩展、可测试、可监控的插件体系。

在生产环境中，建议：
- 严格遵循协议规范，保持请求与响应结构一致。
- 在处理器中主动监听取消信号，避免无用计算。
- 设置合理的超时与并发上限，防止资源耗尽。
- 使用结构化日志与指标采集，监控请求成功率、延迟与取消率。
- 将权限模型与插件清单、运行时检查分层设计，提升安全性与可维护性。

[本节为总结性内容，不直接分析具体源码文件]