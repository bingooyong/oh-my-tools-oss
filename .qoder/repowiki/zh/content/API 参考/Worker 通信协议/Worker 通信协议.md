# Worker 通信协议

<cite>
**本文引用的文件**
- [worker-protocol.ts](file://packages/plugin-sdk/src/worker-protocol.ts)
- [worker-runtime.ts](file://packages/plugin-sdk/src/worker-runtime.ts)
- [index.ts](file://packages/plugin-sdk/src/index.ts)
- [index.js](file://plugins/examples/base64-worker/index.js)
- [tool.manifest.json](file://plugins/examples/base64-worker/tool.manifest.json)
- [plugins.md](file://docs/01-architecture/plugins.md)
</cite>

## 目录
1. [引言](#引言)
2. [项目结构](#项目结构)
3. [核心组件](#核心组件)
4. [架构总览](#架构总览)
5. [详细组件分析](#详细组件分析)
6. [依赖关系分析](#依赖关系分析)
7. [性能与超时控制](#性能与超时控制)
8. [错误码规范](#错误码规范)
9. [日志级别定义](#日志级别定义)
10. [消息交换示例](#消息交换示例)
11. [版本管理与向后兼容](#版本管理与向后兼容)
12. [插件开发者调试指南](#插件开发者调试指南)
13. [故障排除清单](#故障排除清单)
14. [结论](#结论)

## 引言
本文件为 oh-my-tools 的 Worker 通信协议提供完整的 API 参考。它面向主机侧运行时、Worker 插件以及需要理解工具调用生命周期的开发者，系统说明请求与响应数据结构、类型守卫、工厂函数、权限检查、超时机制、错误码和日志字段，并通过 Base64 Worker 示例展示从 invoke 到 result/error 的完整流程。

## 项目结构
Worker 协议及相关实现集中在 plugin-sdk 包中，并在示例插件中给出最小可用 Worker 实现。

```mermaid
graph TB
  A["@tooldock/plugin-sdk<br/>worker-protocol.ts"] --> B["@tooldock/plugin-sdk<br/>worker-runtime.ts"]
  B --> C["Host 或测试环境<br/>PluginWorkerRuntime.handle()"]
  D["示例插件<br/>plugins/examples/base64-worker/index.js"] --> E["浏览器 Worker / 进程内 Worker 通道"]
  C <--> E
  F["文档<br/>docs/01-architecture/plugins.md"] --> C
```

**图表来源**
- [worker-protocol.ts:1-53](file://packages/plugin-sdk/src/worker-protocol.ts#L1-L53)
- [worker-runtime.ts:1-108](file://packages/plugin-sdk/src/worker-runtime.ts#L1-L108)
- [index.js:1-37](file://plugins/examples/base64-worker/index.js#L1-L37)
- [plugins.md:1-15](file://docs/01-architecture/plugins.md#L1-L15)

**章节来源**
- [worker-protocol.ts:1-53](file://packages/plugin-sdk/src/worker-protocol.ts#L1-L53)
- [worker-runtime.ts:1-108](file://packages/plugin-sdk/src/worker-runtime.ts#L1-L108)
- [index.ts:1-3](file://packages/plugin-sdk/src/index.ts#L1-L3)
- [plugins.md:1-15](file://docs/01-architecture/plugins.md#L1-L15)

## 核心组件
本节列出协议层与运行时层的核心接口、类型和工厂函数，并解释其职责。

### WorkerRequest
- protocolVersion：固定为协议常量，用于协议版本匹配。
- type：请求类型，可选值为 invoke、cancel、ping。
- requestId：请求唯一标识，用于关联请求与响应。
- pluginId：目标插件标识，用于隔离不同插件。
- sessionId：会话标识，用于跨多个请求追踪同一用户会话。
- payload：工具调用参数，默认不会被主机记录日志。

### WorkerResponse
- protocolVersion：与请求保持一致的版本号。
- type：响应类型，可选值为 result、error、pong、log。
- requestId：回显对应请求的 requestId。
- pluginId：回显对应请求的 pluginId。
- sessionId：回显对应请求的 sessionId。
- result：成功结果数据，仅在 type 为 result 时存在。
- error：错误对象，包含 code 和 message；仅在 type 为 error 时存在。
- level：日志级别，可选 info、warn、error；主要用于 log 响应。
- message：人类可读消息，可与 error.message 或 level/message 共同使用。

### WorkerRequestType 与 WorkerResponseType
- 请求类型：
  - invoke：调用插件方法。
  - cancel：取消正在执行的请求。
  - ping：健康检查。
- 响应类型：
  - result：执行成功返回的数据。
  - error：执行失败返回的错误。
  - pong：对 ping 的响应。
  - log：日志输出（当前协议已定义字段，但运行时未主动发送）。

### isWorkerRequest 类型守卫
- 输入：任意值。
- 行为：
  - 非对象或 null 直接拒绝。
  - 校验 protocolVersion 是否等于协议常量。
  - 校验 type、requestId、pluginId、sessionId 均为字符串。
- 输出：TypeScript 类型收窄后的 WorkerRequest 或布尔 false。
- 作用：在运行时入口快速过滤非法消息，避免后续分支误判。

### createErrorResponse 工厂函数
- 输入：
  - req：只需 requestId、pluginId、sessionId 三个字段。
  - code：错误码字符串。
  - message：错误描述字符串。
- 输出：构造一个 type 为 error 的 WorkerResponse，携带协议版本、上下文字段和 error.code/message。
- 优势：统一错误响应结构，避免重复拼装字段。

**章节来源**
- [worker-protocol.ts:1-53](file://packages/plugin-sdk/src/worker-protocol.ts#L1-L53)

## 架构总览
下图展示了 Host 与 Worker 之间的典型交互路径，包括协议验证、权限检查、方法分发、超时控制和取消处理。

```mermaid
sequenceDiagram
  participant Host as "主机"
  participant Runtime as "PluginWorkerRuntime"
  participant Handler as "插件处理器"
  participant Worker as "Worker 插件"

  Host->>Runtime: "发送 WorkerRequest(type=invoke)"
  Runtime->>Runtime: "isWorkerRequest 校验"
  Runtime->>Runtime: "pluginId 校验"
  Runtime->>Runtime: "权限检查(可选)"
  Runtime->>Handler: "查找并调用 method 处理器"
  Handler-->>Runtime: "Promise 结果或抛出异常"
  Runtime-->>Host: "WorkerResponse(type=result|error)"

  Note over Host,Worker: "ping/pong 用于连通性检测"
  Host->>Runtime: "发送 WorkerRequest(type=cancel)"
  Runtime->>Runtime: "中止 AbortController"
  Runtime-->>Host: "WorkerResponse(type=result,cancelled)"
```

**图表来源**
- [worker-runtime.ts:1-108](file://packages/plugin-sdk/src/worker-runtime.ts#L1-L108)
- [worker-protocol.ts:1-53](file://packages/plugin-sdk/src/worker-protocol.ts#L1-L53)

## 详细组件分析

### 协议定义与导出
- 协议版本号以常量形式暴露，便于 Host 与 Worker 对齐。
- WorkerRequestType 与 WorkerResponseType 为联合字符串字面量类型，确保请求和响应类型安全。
- index.ts 将 manifest、worker-protocol、worker-runtime 统一导出，作为 SDK 对外契约。

```mermaid
classDiagram
  class WorkerRequest {
    +number protocolVersion
    +string type
    +string requestId
    +string pluginId
    +string sessionId
    +unknown payload
  }

  class WorkerResponse {
    +number protocolVersion
    +string type
    +string requestId
    +string pluginId
    +string sessionId
    +unknown result
    +object error
    +string level
    +string message
  }

  class Protocol {
    +number PROTOCOL_VERSION
    +function isWorkerRequest(msg)
    +function createErrorResponse(req,code,message)
  }

  Protocol --> WorkerRequest : "类型约束"
  Protocol --> WorkerResponse : "构造响应"
```

**图表来源**
- [worker-protocol.ts:1-53](file://packages/plugin-sdk/src/worker-protocol.ts#L1-L53)
- [index.ts:1-3](file://packages/plugin-sdk/src/index.ts#L1-L3)

**章节来源**
- [worker-protocol.ts:1-53](file://packages/plugin-sdk/src/worker-protocol.ts#L1-L53)
- [index.ts:1-3](file://packages/plugin-sdk/src/index.ts#L1-L3)

### 运行时处理流程
PluginWorkerRuntime.handle 是 Host 侧接收消息的核心入口，关键逻辑如下：

```mermaid
flowchart TD
  Start(["收到消息"]) --> CheckMsg["isWorkerRequest 校验"]
  CheckMsg -->|失败| InvalidResp["返回 invalid_request 错误"]
  CheckMsg -->|成功| PluginIdCheck{"pluginId 匹配?"}
  PluginIdCheck -->|否| MismatchResp["返回 plugin_mismatch 错误"]
  PluginIdCheck -->|是| TypeCheck{"type 是什么?"}
  TypeCheck -->|ping| PongResp["返回 pong"]
  TypeCheck -->|cancel| CancelStep["中止控制器并返回 cancelled"]
  TypeCheck -->|invoke| PermissionCheck{"需要权限?"}
  PermissionCheck -->|需要且缺失| PermDenied["返回 permission_denied"]
  PermissionCheck -->|不需要或满足| ResolveMethod["解析 method 并查找处理器"]
  ResolveMethod -->|不存在| UnknownMethod["返回 unknown_method"]
  ResolveMethod -->|存在| Execute["执行 handler 并设置超时"]
  Execute --> Success["返回 result"]
  Execute --> Error["捕获异常并返回 runtime_error 或 timeout"]
  CancelStep --> End(["结束"])
  PermDenied --> End
  UnknownMethod --> End
  Success --> End
  Error --> End
  InvalidResp --> End
  MismatchResp --> End
  PongResp --> End
```

**图表来源**
- [worker-runtime.ts:1-108](file://packages/plugin-sdk/src/worker-runtime.ts#L1-L108)

**章节来源**
- [worker-runtime.ts:1-108](file://packages/plugin-sdk/src/worker-runtime.ts#L1-L108)

### 示例 Worker 插件
Base64 Worker 展示了最小 Worker 实现：
- 通过 self.onmessage 接收消息。
- 校验 protocolVersion。
- 支持 ping、invoke，并在 invoke 中根据 method 选择 encode 或 decode。
- 成功返回 result，失败返回 error。

```mermaid
sequenceDiagram
  participant Host as "主机"
  participant Worker as "base64-worker/index.js"

  Host->>Worker: "ping"
  Worker-->>Host: "pong"

  Host->>Worker: "invoke{method:'encode',args:{text}}"
  Worker-->>Host: "result{encodedText}"

  Host->>Worker: "invoke{method:'decode',args:{text}}"
  Worker-->>Host: "result{decodedText}"

  Host->>Worker: "invoke{method:'unknown'}"
  Worker-->>Host: "error{code:'runtime_error',message:...}"
```

**图表来源**
- [index.js:1-37](file://plugins/examples/base64-worker/index.js#L1-L37)

**章节来源**
- [index.js:1-37](file://plugins/examples/base64-worker/index.js#L1-L37)

## 依赖关系分析
- worker-runtime.ts 依赖 worker-protocol.ts 提供的类型、类型守卫和错误工厂函数。
- index.ts 作为 SDK 出口，聚合 manifest、worker-protocol、worker-runtime。
- 示例插件不直接依赖 SDK，而是按协议自行实现 onmessage 分支。

```mermaid
graph LR
  A["worker-protocol.ts"] --> B["worker-runtime.ts"]
  A --> C["index.ts"]
  B --> C
  D["base64-worker/index.js"] -. 遵循协议 .-> A
```

**图表来源**
- [worker-protocol.ts:1-53](file://packages/plugin-sdk/src/worker-protocol.ts#L1-L53)
- [worker-runtime.ts:1-108](file://packages/plugin-sdk/src/worker-runtime.ts#L1-L108)
- [index.ts:1-3](file://packages/plugin-sdk/src/index.ts#L1-L3)
- [index.js:1-37](file://plugins/examples/base64-worker/index.js#L1-L37)

**章节来源**
- [worker-protocol.ts:1-53](file://packages/plugin-sdk/src/worker-protocol.ts#L1-L53)
- [worker-runtime.ts:1-108](file://packages/plugin-sdk/src/worker-runtime.ts#L1-L108)
- [index.ts:1-3](file://packages/plugin-sdk/src/index.ts#L1-L3)

## 性能与超时控制
- 默认超时时间为 5000 毫秒，可通过 WorkerRuntimeOptions.timeoutMs 调整。
- 每次 invoke 会创建 AbortController，并与 Promise.race 结合，实现可取消与超时中断。
- 控制器以 requestId 为键保存，cancel 请求会查找并中止对应控制器。
- 建议：
  - 长时间任务应监听 AbortSignal 并尽早退出。
  - 合理设置 timeoutMs，避免 UI 假死。
  - 避免在 handler 中进行阻塞同步计算，优先使用异步 I/O。
  - 大 payload 应在调用前进行大小限制和校验。

**章节来源**
- [worker-runtime.ts:1-108](file://packages/plugin-sdk/src/worker-runtime.ts#L1-L108)

## 错误码规范
以下错误码由运行时在不同阶段生成：

| 错误码 | 触发条件 | 含义与建议 |
| --- | --- | --- |
| invalid_request | 消息不是合法 WorkerRequest | 检查 protocolVersion、type、requestId、pluginId、sessionId 字段 |
| plugin_mismatch | 请求中的 pluginId 与运行时配置不一致 | 确认插件 ID 与注册插件一致 |
| unsupported | type 不是 invoke/cancel/ping | 仅支持这三种请求类型 |
| permission_denied | requiredPermission 存在且 assertPermission 返回 false | 检查权限配置与宿主权限策略 |
| unknown_method | payload.method 没有对应处理器 | 在插件中注册该方法，或在 host 侧使用默认 run |
| timeout_or_cancel | 超时或取消导致 reject | 通常转换为 timeout 错误码 |
| runtime_error | 其他异常 | 插件内部错误，需查看 message |

此外，示例 Worker 在 protocolVersion 不匹配时返回自定义 protocol 错误，体现插件侧也可进行版本判断。

**章节来源**
- [worker-runtime.ts:1-108](file://packages/plugin-sdk/src/worker-runtime.ts#L1-L108)
- [index.js:1-37](file://plugins/examples/base64-worker/index.js#L1-L37)

## 日志级别定义
WorkerResponse 支持 level 字段，取值为 info、warn、error。该字段适合配合 message 输出结构化日志，例如：
- info：正常业务信息。
- warn：可恢复问题或降级提示。
- error：严重错误或不可恢复状态。

注意：当前 PluginWorkerRuntime.handle 主要返回 result 和 error 响应，未主动发送 type=log 的消息；但协议已预留该能力，插件可按需扩展。

**章节来源**
- [worker-protocol.ts:1-53](file://packages/plugin-sdk/src/worker-protocol.ts#L1-L53)

## 消息交换示例
下面给出一个工具调用的完整生命周期，涵盖成功与失败两种情况。

### 成功调用
1. 主机构造 invoke 请求，包含 protocolVersion、type=invoke、requestId、pluginId、sessionId、payload={method:"encode",args:{text}}。
2. 运行时校验消息、插件 ID、权限和方法。
3. 处理器执行 encode 并返回结果。
4. 主机收到 type=result 的响应，包含 result 数据。

### 失败调用
1. 主机发起 invoke，但插件未注册对应 method。
2. 运行时返回 type=error，error.code=unknown_method。
3. 或者插件抛出异常，运行时捕获后返回 type=error，error.code=runtime_error。

### 取消调用
1. 主机先发起 invoke。
2. 随后发送 cancel 请求，携带相同 requestId。
3. 运行时中止控制器，返回 type=result，result.cancelled=true。
4. 原 invoke 若仍在执行，会因 abort 而转为 timeout 错误或直接被取消。

**章节来源**
- [worker-runtime.ts:1-108](file://packages/plugin-sdk/src/worker-runtime.ts#L1-L108)
- [index.js:1-37](file://plugins/examples/base64-worker/index.js#L1-L37)

## 版本管理与向后兼容
- 协议版本以常量 PROTOCOL_VERSION 暴露，当前为 1。
- isWorkerRequest 要求 protocolVersion 严格等于该常量，因此旧协议消息会被拒绝。
- 示例 Worker 也显式检查 protocolVersion 是否为 1，否则返回 protocol 错误。
- 向后兼容建议：
  - 新增字段时应保持必填字段不变。
  - 升级协议版本时需同时更新 Host、SDK 和所有插件。
  - 在升级期可保留多版本协商逻辑，但目前 SDK 采用单版本严格匹配。

**章节来源**
- [worker-protocol.ts:1-53](file://packages/plugin-sdk/src/worker-protocol.ts#L1-L53)
- [index.js:1-37](file://plugins/examples/base64-worker/index.js#L1-L37)

## 插件开发者调试指南
- 确认 pluginId 与 tool.manifest.json 中的 id 一致。
- 在 Worker 中打印收到的消息结构，重点检查 protocolVersion、type、requestId、payload。
- 对于 invoke：
  - 明确 payload.method 与 payload.args 的约定。
  - 对未知 method 返回明确的 runtime_error。
- 对于 cancel：
  - 监听 AbortSignal 并及时释放资源。
- 对于超时：
  - 将耗时操作拆分为可中断步骤。
  - 合理设置 timeoutMs，避免默认 5000ms 过短或过长。
- 使用 ping 探测 Worker 是否存活。

**章节来源**
- [worker-runtime.ts:1-108](file://packages/plugin-sdk/src/worker-runtime.ts#L1-L108)
- [index.js:1-37](file://plugins/examples/base64-worker/index.js#L1-L37)
- [tool.manifest.json:1-13](file://plugins/examples/base64-worker/tool.manifest.json#L1-L13)

## 故障排除清单
- 收到 invalid_request：
  - 检查是否遗漏 protocolVersion、type、requestId、pluginId、sessionId。
  - 检查这些字段是否为字符串。
- 收到 plugin_mismatch：
  - 检查 Host 配置的 pluginId 是否与插件一致。
- 收到 unsupported：
  - 检查 type 是否为 invoke、cancel 或 ping。
- 收到 permission_denied：
  - 检查 WorkerRuntimeOptions.requiredPermission 和 assertPermission。
- 收到 unknown_method：
  - 检查 payload.method 是否在插件中注册。
- 收到 timeout：
  - 增加 timeoutMs 或优化 handler 执行时间。
- 收到 runtime_error：
  - 查看 error.message，定位插件内部异常。

**章节来源**
- [worker-runtime.ts:1-108](file://packages/plugin-sdk/src/worker-runtime.ts#L1-L108)

## 结论
oh-my-tools 的 Worker 通信协议通过简洁的请求/响应结构和严格的类型守卫，实现了插件调用、取消与健康检查的统一契约。ProtocolWorkerRuntime 提供了健壮的生命周期管理，包括权限检查、方法分发、超时与取消。插件开发者只需遵循协议格式，即可在浏览器 Worker 或进程内环境中可靠运行。未来扩展可在保持现有字段兼容的前提下，逐步引入更多元化的响应类型和日志机制。