# Worker 错误处理机制

<cite>
**本文引用的文件**   
- [worker-runtime.ts](file://packages/plugin-sdk/src/worker-runtime.ts)
- [worker-protocol.ts](file://packages/plugin-sdk/src/worker-protocol.ts)
- [index.ts](file://packages/plugin-sdk/src/index.ts)
- [worker-runtime.test.ts](file://packages/plugin-sdk/src/worker-runtime.test.ts)
- [protocol.ts](file://apps/web/src/plugins/iframe/protocol.ts)
- [protocol.test.ts](file://apps/web/src/plugins/iframe/protocol.test.ts)
- [index.js](file://plugins/examples/base64-worker/index.js)
- [tool.manifest.json](file://plugins/examples/base64-worker/tool.manifest.json)
</cite>

## 目录
1. [引言](#引言)
2. [项目结构与定位](#项目结构与定位)
3. [核心组件](#核心组件)
4. [架构总览](#架构总览)
5. [详细组件分析](#详细组件分析)
6. [依赖关系分析](#依赖关系分析)
7. [性能与资源管理](#性能与资源管理)
8. [故障诊断与恢复](#故障诊断与恢复)
9. [监控、日志与告警建议](#监控日志与告警建议)
10. [最佳实践](#最佳实践)
11. [结论](#结论)

## 引言
本文聚焦 oh-my-tools 插件系统中 Worker 相关的错误处理机制，重点覆盖以下方面：
- 运行时错误的分类与错误码定义。
- `timeout`、`permission_denied`、`unknown_method`、`runtime_error` 等错误类型的触发条件和处理策略。
- `AbortController` 取消机制、`Promise.race` 超时控制以及 `finally` 清理逻辑。
- 错误传播路径、重试策略和异常边界。
- 如何捕获、记录、上报错误信息，以及如何开展故障诊断与恢复。
- 错误处理最佳实践、日志记录规范和监控告警配置建议。

本说明同时适用于“进程内模拟 Worker 的运行时”和实际浏览器 Worker 或 iframe 插件场景，因为宿主端统一使用相同的协议消息结构。

## 项目结构与定位
Worker 错误处理相关代码主要位于以下位置：
- 插件 SDK 层：提供统一的 Worker 请求/响应协议、错误构造方法和进程内 Worker 运行时。
- Web 前端层：提供 iframe 插件的消息信封校验与会话绑定。
- 示例插件：展示 Worker 侧对协议版本、方法分派和错误回传的处理方式。

```mermaid
graph TB
    Host["宿主调用方"] --> Runtime["PluginWorkerRuntime<br/>进程内 Worker 运行时"]
    Runtime --> Protocol["Worker 协议<br/>消息校验与错误构造"]
    Runtime --> Handler["用户注册的业务处理器"]
    Runtime --> Timeout["定时器 + AbortController"]
    Runtime --> ControllerMap["请求级控制器映射表"]
    Runtime --> Result["成功结果"]
    Runtime --> ErrorResp["错误响应"]
```

**图表来源**
- [worker-runtime.ts:1-108](file://packages/plugin-sdk/src/worker-runtime.ts#L1-L108)
- [worker-protocol.ts:1-53](file://packages/plugin-sdk/src/worker-protocol.ts#L1-L53)

**章节来源**
- [worker-runtime.ts:1-108](file://packages/plugin-sdk/src/worker-runtime.ts#L1-L108)
- [worker-protocol.ts:1-53](file://packages/plugin-sdk/src/worker-protocol.ts#L1-L53)
- [index.ts:1-3](file://packages/plugin-sdk/src/index.ts#L1-L3)

## 核心组件
### PluginWorkerRuntime
这是 Worker 错误处理的核心类，负责：
- 校验并分发 Worker 请求。
- 检查插件标识与会话上下文。
- 执行权限断言。
- 为每个请求创建独立的 `AbortController`。
- 通过 `Promise.race` 实现超时或取消竞争。
- 在 `try/catch/finally` 中统一处理成功、异常和资源清理。
- 返回标准化的成功或错误响应。

关键行为包括：
- 当请求类型不是 `invoke`、`ping`、`cancel` 时，返回不支持的类型错误。
- 当插件标识不匹配时，返回插件不匹配错误。
- 当启用 `requiredPermission` 且权限断言失败时，返回权限拒绝错误。
- 当未注册对应方法时，返回未知方法错误。
- 当处理器抛出包含 timeout 或 abort 语义的错误时，归类为 `timeout`；其他错误归类为 `runtime_error`。
- 无论成功还是失败，都会在 `finally` 中清除定时器并从控制器映射表中删除该请求的控制器。

**章节来源**
- [worker-runtime.ts:1-108](file://packages/plugin-sdk/src/worker-runtime.ts#L1-L108)

### Worker 协议
协议模块定义了宿主与 Worker 之间的消息格式，包括：
- 协议版本号常量。
- 请求类型集合：`invoke`、`cancel`、`ping`。
- 响应类型集合：`result`、`error`、`pong`、`log`。
- 请求对象字段：协议版本、类型、请求 ID、插件 ID、会话 ID、可选负载。
- 响应对象字段：协议版本、类型、请求 ID、插件 ID、会话 ID、可选结果、可选错误对象、可选日志级别与消息。
- 请求校验函数：检查协议版本、类型、请求 ID、插件 ID、会话 ID。
- 错误构造函数：将错误封装为标准错误响应。

**章节来源**
- [worker-protocol.ts:1-53](file://packages/plugin-sdk/src/worker-protocol.ts#L1-L53)

### iframe 协议
Web 端的 iframe 插件使用独立但结构相似的消息信封：
- 支持 `ready`、`invoke`、`result`、`error`、`permission-request`、`permission-result`、`log` 类型。
- 提供信封校验与会话一致性检查。
- 默认沙箱仅允许脚本执行，不共享同源。

虽然 iframe 协议不是 Worker 运行时本身，但它展示了宿主端对插件消息的通用安全约束，便于理解错误消息在不同通道中的传播方式。

**章节来源**
- [protocol.ts:1-44](file://apps/web/src/plugins/iframe/protocol.ts#L1-L44)
- [protocol.test.ts:1-31](file://apps/web/src/plugins/iframe/protocol.test.ts#L1-L31)

### 示例插件
Base64 Worker 示例展示了 Worker 侧如何处理：
- 协议版本检查。
- `ping` 响应。
- `invoke` 方法分发。
- 业务异常包装为 `runtime_error`。
- 向宿主回传结构化错误。

这有助于理解宿主端错误分类与 Worker 侧错误上报之间的契约关系。

**章节来源**
- [index.js:1-37](file://plugins/examples/base64-worker/index.js#L1-L37)
- [tool.manifest.json:1-13](file://plugins/examples/base64-worker/tool.manifest.json#L1-L13)

## 架构总览
下面的时序图展示了宿主端调用 Worker 处理器时的完整流程，包括权限检查、超时控制、取消机制、异常处理和最终清理。

```mermaid
sequenceDiagram
    participant Host as "宿主调用方"
    participant Runtime as "PluginWorkerRuntime"
    participant Handler as "业务处理器"
    participant Timer as "超时定时器"
    participant Ctrl as "AbortController"

    Host->>Runtime: "发送 invoke 请求"
    Runtime->>Runtime: "校验协议、插件标识、会话"
    alt "需要权限检查"
        Runtime->>Runtime: "执行权限断言"
        alt "权限不足"
            Runtime-->>Host: "返回 permission_denied 错误"
        end
    end
    Runtime->>Runtime: "查找方法处理器"
    alt "未找到处理器"
        Runtime-->>Host: "返回 unknown_method 错误"
    end
    Runtime->>Ctrl: "创建控制器"
    Runtime->>Timer: "启动超时计时器"
    Runtime->>Handler: "调用处理器并传入信号"
    alt "处理器正常返回"
        Handler-->>Runtime: "返回结果"
        Runtime-->>Host: "返回 result 响应"
    else "处理器抛出异常"
        Handler--xRuntime: "抛出异常"
        Runtime->>Runtime: "判断是否为超时或取消"
        alt "超时或取消"
            Runtime-->>Host: "返回 timeout 错误"
        else "其他运行时错误"
            Runtime-->>Host: "返回 runtime_error 错误"
        end
    end
    Runtime->>Timer: "finally 中清除定时器"
    Runtime->>Runtime: "finally 中删除控制器映射"
```

**图表来源**
- [worker-runtime.ts:24-108](file://packages/plugin-sdk/src/worker-runtime.ts#L24-L108)

## 详细组件分析

### 错误分类与错误码
运行时错误主要分为以下几类：

| 错误码 | 触发条件 | 含义 | 处理建议 |
|---|---|---|---|
| `invalid_request` | 请求对象不符合协议校验规则 | 请求格式非法 | 检查协议版本、类型、请求 ID、插件 ID、会话 ID |
| `plugin_mismatch` | 请求中的插件 ID 与运行时配置的插件 ID 不一致 | 插件身份不匹配 | 确认插件加载配置是否正确 |
| `unsupported` | 请求类型不是 `invoke`、`cancel`、`ping` | 不支持的消息类型 | 检查宿主端发出的消息类型 |
| `permission_denied` | 启用了 `requiredPermission` 且权限断言返回 false | 缺少必要权限 | 调整权限策略或授权流程 |
| `unknown_method` | 未注册对应的方法名 | 处理器不存在 | 检查方法名注册与调用参数 |
| `timeout` | 处理器执行时间超过 `timeoutMs`，或收到 `cancel` 后触发取消 | 任务超时或被主动取消 | 优化处理器性能、增加可中断逻辑 |
| `runtime_error` | 处理器抛出非超时、非取消的异常 | 业务逻辑或外部依赖出错 | 查看异常消息、日志和堆栈 |

这些错误码均通过协议层的错误构造函数生成，确保响应中包含协议版本、类型、请求 ID、插件 ID、会话 ID 和错误对象。

**章节来源**
- [worker-runtime.ts:24-108](file://packages/plugin-sdk/src/worker-runtime.ts#L24-L108)
- [worker-protocol.ts:1-53](file://packages/plugin-sdk/src/worker-protocol.ts#L1-L53)

### 超时与取消机制
超时与取消由以下机制共同实现：

- 每次 `invoke` 请求都会创建一个 `AbortController`，并保存到请求 ID 到控制器的映射表中。
- 同时启动一个定时器，在 `timeoutMs` 毫秒后调用控制器的 `abort`。
- 使用 `Promise.race` 竞争两个 Promise：
  - 业务处理器的 Promise。
  - 监听 `abort` 事件后拒绝的 Promise。
- 当 `cancel` 消息到达时，宿主端会查找对应请求 ID 的控制器并调用 `abort`，然后从映射表中删除。
- 如果处理器因超时或取消被拒绝，catch 分支会根据异常消息是否包含 `timeout` 或 `abort` 来决定返回 `timeout` 还是 `runtime_error`。
- `finally` 块确保定时器被清除，并且控制器映射表中的条目被删除，避免内存泄漏。

```mermaid
flowchart TD
    Start["开始处理 invoke 请求"] --> CreateCtrl["创建 AbortController"]
    CreateCtrl --> SetTimeout["设置超时定时器"]
    SetTimeout --> RaceStart["Promise.race 开始竞争"]
    RaceStart --> HandlerDone{"处理器完成?"}
    HandlerDone -->|是| ReturnResult["返回成功结果"]
    HandlerDone -->|否| CheckAbort{"是否被取消或超时?"}
    CheckAbort -->|是| ReturnTimeout["返回 timeout 错误"]
    CheckAbort -->|否| CatchError["捕获异常"]
    CatchError --> ClassifyError{"是否超时或取消语义?"}
    ClassifyError -->|是| ReturnTimeout
    ClassifyError -->|否| ReturnRuntimeError["返回 runtime_error 错误"]
    ReturnResult --> Cleanup["finally 清理"]
    ReturnTimeout --> Cleanup
    ReturnRuntimeError --> Cleanup
    Cleanup --> End["结束"]
```

**图表来源**
- [worker-runtime.ts:56-108](file://packages/plugin-sdk/src/worker-runtime.ts#L56-L108)

**章节来源**
- [worker-runtime.ts:56-108](file://packages/plugin-sdk/src/worker-runtime.ts#L56-L108)

### 权限检查机制
权限检查发生在方法处理器查找之前。只有当 `requiredPermission` 和 `assertPermission` 同时存在时，才会执行权限断言。若断言返回 false，则直接返回 `permission_denied` 错误。

这种设计适合将权限策略与具体业务解耦：
- 宿主端决定是否需要权限。
- 宿主端提供权限断言函数。
- 运行时只负责执行断言并返回统一错误。

**章节来源**
- [worker-runtime.ts:40-55](file://packages/plugin-sdk/src/worker-runtime.ts#L40-L55)

### 方法分派与未知方法错误
请求负载中的 `method` 字段用于选择已注册的处理器。如果未注册该方法，则返回 `unknown_method` 错误。示例插件中也有类似的行为：当方法名不在支持的列表中时抛出业务异常，并由 Worker 侧包装为 `runtime_error`。

这表明：
- 宿主侧的未知方法错误属于“协议/路由层”错误。
- Worker 侧的未知方法异常属于“业务层”错误，通常会被归类为 `runtime_error`。

**章节来源**
- [worker-runtime.ts:46-55](file://packages/plugin-sdk/src/worker-runtime.ts#L46-L55)
- [index.js:18-37](file://plugins/examples/base64-worker/index.js#L18-L37)

### 异常传播与错误响应
所有处理器抛出的异常都会被 catch 捕获，并转换为标准化的错误响应。错误响应包含：
- 协议版本。
- 类型为 `error`。
- 原始请求的 ID、插件 ID、会话 ID。
- 错误对象，包含错误码和错误消息。

对于超时或取消导致的拒绝，错误码为 `timeout`；其他异常为 `runtime_error`。

```mermaid
flowchart TD
    Invoke["调用处理器"] --> TryBlock["try 块"]
    TryBlock --> Success["返回结果"]
    TryBlock --> Throw["抛出异常"]
    Throw --> CatchBlock["catch 块"]
    CatchBlock --> ExtractMsg["提取错误消息"]
    ExtractMsg --> Classify["分类为 timeout 或 runtime_error"]
    Classify --> BuildError["构造标准错误响应"]
    Success --> FinallyBlock["finally 清理"]
    BuildError --> FinallyBlock
    FinallyBlock --> Response["返回响应"]
```

**图表来源**
- [worker-runtime.ts:66-108](file://packages/plugin-sdk/src/worker-runtime.ts#L66-L108)

**章节来源**
- [worker-runtime.ts:66-108](file://packages/plugin-sdk/src/worker-runtime.ts#L66-L108)

## 依赖关系分析
插件 SDK 的导出入口统一暴露协议和运行时类型，便于宿主端和测试使用。

```mermaid
graph LR
    Index["index.ts"] --> Protocol["worker-protocol.ts"]
    Index --> Runtime["worker-runtime.ts"]
    Runtime --> Protocol
    Tests["worker-runtime.test.ts"] --> Runtime
    IframeProtocol["apps/web iframe protocol.ts"] -. 概念参考 .-> Runtime
    ExampleWorker["plugins/examples/base64-worker/index.js"] -. 契约参考 .-> Protocol
```

**图表来源**
- [index.ts:1-3](file://packages/plugin-sdk/src/index.ts#L1-L3)
- [worker-runtime.ts:1-108](file://packages/plugin-sdk/src/worker-runtime.ts#L1-L108)
- [worker-protocol.ts:1-53](file://packages/plugin-sdk/src/worker-protocol.ts#L1-L53)
- [worker-runtime.test.ts:1-53](file://packages/plugin-sdk/src/worker-runtime.test.ts#L1-L53)
- [protocol.ts:1-44](file://apps/web/src/plugins/iframe/protocol.ts#L1-L44)
- [index.js:1-37](file://plugins/examples/base64-worker/index.js#L1-L37)

**章节来源**
- [index.ts:1-3](file://packages/plugin-sdk/src/index.ts#L1-L3)
- [worker-runtime.ts:1-108](file://packages/plugin-sdk/src/worker-runtime.ts#L1-L108)
- [worker-protocol.ts:1-53](file://packages/plugin-sdk/src/worker-protocol.ts#L1-L53)
- [worker-runtime.test.ts:1-53](file://packages/plugin-sdk/src/worker-runtime.test.ts#L1-L53)
- [protocol.ts:1-44](file://apps/web/src/plugins/iframe/protocol.ts#L1-L44)
- [index.js:1-37](file://plugins/examples/base64-worker/index.js#L1-L37)

## 性能与资源管理
- 每个请求都有独立的 `AbortController`，避免多个并发请求互相干扰。
- 定时器会在 `finally` 中清理，防止长时间运行的请求泄漏定时器。
- 控制器映射表在请求完成后删除，防止内存泄漏。
- `Promise.race` 避免了在主线程上阻塞等待，但需要注意：当前实现无法保证异步处理器内部能立即响应取消信号。若处理器执行长时间同步计算，仍可能延迟释放资源。
- 默认超时时间为 5000 毫秒，示例插件清单中声明了 3000 毫秒超时，表明宿主端应结合插件元数据动态配置超时。

建议：
- 在长耗时处理器中定期检查 `signal.aborted`。
- 对 I/O 操作使用可取消 API。
- 对循环和同步计算设置中间检查点。
- 根据插件能力动态调整超时时间。

**章节来源**
- [worker-runtime.ts:28-108](file://packages/plugin-sdk/src/worker-runtime.ts#L28-L108)
- [tool.manifest.json:1-13](file://plugins/examples/base64-worker/tool.manifest.json#L1-L13)

## 故障诊断与恢复

### 常见错误及排查步骤

| 现象 | 可能原因 | 排查步骤 | 恢复建议 |
|---|---|---|---|
| 返回 `invalid_request` | 请求缺少协议字段或类型非法 | 检查协议版本、类型、请求 ID、插件 ID、会话 ID | 修正宿主端消息构造逻辑 |
| 返回 `plugin_mismatch` | 插件 ID 与运行时配置不一致 | 核对插件加载配置和请求中的插件 ID | 统一插件标识 |
| 返回 `unsupported` | 使用了不支持的消息类型 | 检查消息类型是否为 `invoke`、`cancel`、`ping` | 改为支持的类型 |
| 返回 `permission_denied` | 权限断言失败 | 检查 `requiredPermission` 和 `assertPermission` | 授予权限或移除权限要求 |
| 返回 `unknown_method` | 未注册方法处理器 | 检查 `register` 调用的方法名 | 注册正确的方法名 |
| 返回 `timeout` | 处理器执行超时或被取消 | 检查 `timeoutMs`、处理器耗时、取消逻辑 | 优化处理器、增加可中断逻辑、合理调整超时 |
| 返回 `runtime_error` | 处理器抛出业务异常 | 查看错误消息、日志和堆栈 | 修复业务逻辑或外部依赖问题 |

### 重试策略
当前运行时没有内置重试逻辑。重试应由宿主端根据错误类型决策：

- 不建议重试的错误：
  - `invalid_request`
  - `plugin_mismatch`
  - `unsupported`
  - `permission_denied`
  - `unknown_method`
- 可考虑重试的错误：
  - `timeout`：仅在短时网络抖动或临时负载过高时重试。
  - `runtime_error`：仅当错误可判定为瞬态时才重试。

重试建议：
- 使用指数退避。
- 限制最大重试次数。
- 区分幂等操作与非幂等操作。
- 记录重试上下文，包括请求 ID、插件 ID、会话 ID、错误码、重试次数。

### 取消与中断
- 宿主端可通过 `cancel` 消息取消正在执行的请求。
- Worker 侧应在可中断处检查 `signal.aborted`。
- 示例插件尚未实现信号检查，因此它不能立即响应取消；这是需要在扩展 Worker 实现时补充的能力。

**章节来源**
- [worker-runtime.ts:24-108](file://packages/plugin-sdk/src/worker-runtime.ts#L24-L108)
- [index.js:1-37](file://plugins/examples/base64-worker/index.js#L1-L37)

## 监控、日志与告警建议

### 错误指标
建议收集以下指标：
- 每种错误码的发生次数。
- 每秒错误率。
- 各插件的错误分布。
- 超时比例。
- 权限拒绝比例。
- 未知方法调用频率。
- 平均处理时长与 P95/P99 延迟。

### 日志规范
建议每条 Worker 相关日志包含：
- 请求 ID。
- 插件 ID。
- 会话 ID。
- 请求类型。
- 方法名。
- 错误码。
- 错误消息。
- 时间戳。
- 平台或运行环境信息。

注意：
- 不要默认记录完整的请求负载，尤其是敏感业务数据。
- 对错误消息进行脱敏，避免泄露密钥或用户隐私。
- 对高频错误进行采样，避免日志风暴。

### 告警规则
建议配置以下告警：
- 整体错误率突然上升。
- `timeout` 错误比例超过阈值。
- `permission_denied` 错误持续出现。
- `unknown_method` 错误频繁出现，提示插件升级或调用方适配问题。
- 单插件错误占比异常升高。
- 长时间无响应的请求数量异常。

### 可观测性增强
- 为每个请求分配唯一追踪 ID。
- 将错误事件发送到集中式日志系统。
- 将关键指标接入监控系统。
- 为高频错误建立知识库和自动修复建议。

[本节为通用运维建议，不直接分析具体源码]

## 最佳实践

### 编写可取消的处理器
- 接收 `AbortSignal`。
- 定期检查 `signal.aborted`。
- 在 I/O、网络请求、循环中使用可取消 API。
- 在取消发生时尽快返回，避免无效计算。

### 明确错误边界
- 在处理器外层捕获异常。
- 将业务异常转换为有意义的错误消息。
- 不要向上抛出未经处理的 Promise rejection。
- 对不可恢复错误直接返回错误响应。

### 合理设置超时
- 根据插件能力动态配置 `timeoutMs`。
- 对短操作设置较小超时。
- 对长操作设置较大超时，并提供进度或心跳。
- 对第三方依赖设置独立超时。

### 权限最小化
- 只在必要时启用 `requiredPermission`。
- 使用精确的权限名称。
- 在权限拒绝时给出清晰提示。
- 将权限策略与业务逻辑解耦。

### 日志与上报
- 记录结构化错误信息。
- 保留请求上下文但不记录敏感数据。
- 对错误进行分类统计。
- 将关键错误上报到监控平台。

### 测试覆盖
- 测试成功路径。
- 测试超时路径。
- 测试取消路径。
- 测试权限拒绝路径。
- 测试未知方法路径。
- 测试协议校验失败路径。

**章节来源**
- [worker-runtime.test.ts:1-53](file://packages/plugin-sdk/src/worker-runtime.test.ts#L1-L53)

## 结论
oh-my-tools 的 Worker 错误处理机制以协议为中心，通过 `PluginWorkerRuntime` 统一管理请求校验、权限检查、方法分派、超时控制、取消处理和资源清理。错误被标准化为统一的错误响应结构，使宿主端可以可靠地识别 `timeout`、`permission_denied`、`unknown_method`、`runtime_error` 等错误类型。

要构建健壮的系统，开发者应：
- 在处理器中实现可取消逻辑。
- 合理配置超时和权限。
- 严格遵循协议消息格式。
- 完善错误日志、监控和告警。
- 基于错误类型制定谨慎的重试策略。
- 通过单元测试覆盖主要错误路径。

这样可以在保证用户体验的同时，提升插件系统的稳定性、可观测性和可维护性。