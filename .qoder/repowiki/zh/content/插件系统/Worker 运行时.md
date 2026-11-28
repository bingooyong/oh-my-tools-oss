# Worker 运行时

<cite>
**本文引用的文件**
- [worker-runtime.ts](file://packages/plugin-sdk/src/worker-runtime.ts)
- [worker-protocol.ts](file://packages/plugin-sdk/src/worker-protocol.ts)
- [index.ts](file://packages/plugin-sdk/src/index.ts)
- [worker-runtime.test.ts](file://packages/plugin-sdk/src/worker-runtime.test.ts)
- [index.js](file://plugins/examples/base64-worker/index.js)
- [tool.manifest.json](file://plugins/examples/base64-worker/tool.manifest.json)
- [0006-plugin-runtime.md](file://docs/adr/0006-plugin-runtime.md)
</cite>

## 目录
1. [引言](#引言)
2. [项目结构](#项目结构)
3. [核心组件](#核心组件)
4. [架构总览](#架构总览)
5. [详细组件分析](#详细组件分析)
6. [依赖关系分析](#依赖关系分析)
7. [性能与内存优化](#性能与内存优化)
8. [调试与故障排查](#调试与故障排查)
9. [结论](#结论)
10. [附录：插件开发示例](#附录插件开发示例)

## 引言
本文面向 oh-my-tools 的插件开发者，系统性说明 PluginWorkerRuntime 的设计、实现和使用方式。它负责在宿主侧对“Worker 风格”的工具调用进行路由、权限校验、超时控制与取消处理，并把统一的协议消息转发给具体的处理器函数。文档同时给出完整的 Worker 插件示例、错误处理策略、性能优化建议和调试方法。

## 项目结构
本主题涉及的代码位于 packages/plugin-sdk 和 plugins/examples/base64-worker 两个位置：

- packages/plugin-sdk/src
  - worker-protocol.ts：定义宿主与 Worker 之间的消息协议、类型与工具函数。
  - worker-runtime.ts：实现 PluginWorkerRuntime 类，负责请求分发、权限检查、超时与取消。
  - index.ts：统一导出 SDK 能力。
- plugins/examples/base64-worker
  - tool.manifest.json：插件清单，描述插件元数据、运行环境与超时配置。
  - index.js：示例 Worker 插件入口，使用原生 postMessage 协议响应 invoke/ping/cancel。

```mermaid
graph TB
  subgraph "SDK"
    A["worker-protocol.ts"]
    B["worker-runtime.ts"]
    C["index.ts"]
  end
  subgraph "示例插件"
    D["tool.manifest.json"]
    E["index.js"]
  end
  C --> A
  C --> B
  B --> A
  D --> E
```

**图表来源**
- [index.ts:1-3](file://packages/plugin-sdk/src/index.ts#L1-L3)
- [worker-protocol.ts:1-53](file://packages/plugin-sdk/src/worker-protocol.ts#L1-L53)
- [worker-runtime.ts:1-108](file://packages/plugin-sdk/src/worker-runtime.ts#L1-L108)
- [tool.manifest.json:1-13](file://plugins/examples/base64-worker/tool.manifest.json#L1-L13)
- [index.js:1-37](file://plugins/examples/base64-worker/index.js#L1-L37)

**章节来源**
- [index.ts:1-3](file://packages/plugin-sdk/src/index.ts#L1-L3)
- [worker-protocol.ts:1-53](file://packages/plugin-sdk/src/worker-protocol.ts#L1-L53)
- [worker-runtime.ts:1-108](file://packages/plugin-sdk/src/worker-runtime.ts#L1-L108)
- [tool.manifest.json:1-13](file://plugins/examples/base64-worker/tool.manifest.json#L1-L13)
- [index.js:1-37](file://plugins/examples/base64-worker/index.js#L1-L37)

## 核心组件
- PluginWorkerRuntime：运行时调度器。维护处理器注册表、活跃控制器映射，并对入站消息执行协议校验、权限检查、方法路由、超时控制与取消处理。
- Worker 协议：定义 WorkerRequest/WorkerResponse、类型枚举、校验与错误构造工具。
- 示例插件：展示一个基于 postMessage 的 Worker 端如何解析协议并返回结果。

**章节来源**
- [worker-runtime.ts:1-108](file://packages/plugin-sdk/src/worker-runtime.ts#L1-L108)
- [worker-protocol.ts:1-53](file://packages/plugin-sdk/src/worker-protocol.ts#L1-L53)
- [index.js:1-37](file://plugins/examples/base64-worker/index.js#L1-L37)

## 架构总览
PluginWorkerRuntime 是宿主侧的“轻量 Worker 运行时”，它不直接创建浏览器 Worker，而是复用同一套协议消息，以便测试与纯转换场景也能复用逻辑。典型调用路径如下：

```mermaid
sequenceDiagram
  participant Host as "宿主调用方"
  participant Runtime as "PluginWorkerRuntime"
  participant Handler as "已注册处理器"
  participant Protocol as "协议工具"

  Host->>Runtime: handle(WorkerRequest)
  Runtime->>Protocol: isWorkerRequest(message)
  alt 非有效请求
    Runtime-->>Host: error(无效请求)
  else 有效请求
    Runtime->>Runtime: 校验 pluginId
    alt ping
      Runtime-->>Host: pong
    else cancel
      Runtime->>Runtime: abort 对应 AbortController
      Runtime-->>Host: result(cancelled=true)
    else invoke
      Runtime->>Runtime: 权限检查 requiredPermission/assertPermission
      Runtime->>Runtime: 解析 payload.method / args
      Runtime->>Runtime: 查找 handlers[method]
      alt 未找到处理器
        Runtime-->>Host: error(unknown_method)
      else 找到处理器
        Runtime->>Runtime: 创建 AbortController + 超时计时器
        Runtime->>Handler: handler(args, signal)
        alt 成功
          Runtime-->>Host: result
        else 抛出错误或超时/取消
          Runtime-->>Host: error(timeout 或 runtime_error)
        end
      end
    end
  end
```

**图表来源**
- [worker-runtime.ts:19-107](file://packages/plugin-sdk/src/worker-runtime.ts#L19-L107)
- [worker-protocol.ts:1-53](file://packages/plugin-sdk/src/worker-protocol.ts#L1-L53)

## 详细组件分析

### PluginWorkerRuntime 设计与实现
该类封装了以下职责：
- 构造函数参数
  - pluginId：标识当前插件实例。
  - sessionId：绑定会话上下文。
  - timeoutMs：默认 5000 毫秒，用于控制单个方法调用的超时。
  - permissions：声明式权限列表（供上层管理）。
  - assertPermission：宿主侧权限回调；若为 false 则拒绝调用。
  - requiredPermission：本次调用所需的权限名称。
- 内部状态
  - handlers：Map<string, WorkerHandler>，维护 method → 处理器。
  - controllers：Map<string, AbortController>，以 requestId 为键维护活跃任务的取消控制器。
- 关键方法
  - register(method, handler)：注册处理器。
  - handle(message)：统一入口，完成协议校验、pluginId 校验、ping/cancel/invoke 分支、权限检查、方法路由、超时控制与资源清理。

```mermaid
classDiagram
  class PluginWorkerRuntime {
    -handlers Map~string, WorkerHandler~
    -controllers Map~string, AbortController~
    -options WorkerRuntimeOptions
    +register(method, handler) void
    +handle(message) Promise~WorkerResponse~
  }

  class WorkerRuntimeOptions {
    +string pluginId
    +string sessionId
    +number timeoutMs
    +string[] permissions
    +assertPermission(perm) boolean
    +string requiredPermission
  }

  class WorkerHandler {
    <<function>>
    +(payload, signal) any|Promise~any~
  }

  PluginWorkerRuntime --> WorkerRuntimeOptions : "持有"
  PluginWorkerRuntime --> WorkerHandler : "注册"
```

**图表来源**
- [worker-runtime.ts:1-108](file://packages/plugin-sdk/src/worker-runtime.ts#L1-L108)

**章节来源**
- [worker-runtime.ts:1-108](file://packages/plugin-sdk/src/worker-runtime.ts#L1-L108)

### 处理器注册机制与方法路由
- 注册：通过 register 将字符串方法名映射到处理器函数。
- 路由：handle 从 payload.method 取值；若未显式提供，则回退到 'run'。
- 未注册方法：返回 unknown_method 错误。
- 处理器签名：handler(payload.args, controller.signal)，其中 signal 可用于感知取消。

```mermaid
flowchart TD
  Start(["进入 handle"]) --> ParsePayload["解析 payload.method / args"]
  ParsePayload --> Lookup["查询 handlers[method]"]
  Lookup --> Found{"是否找到处理器?"}
  Found -->|否| UnknownMethod["返回 unknown_method"]
  Found -->|是| CreateController["创建 AbortController<br/>记录到 controllers"]
  CreateController --> SetTimeout["设置超时定时器"]
  SetTimeout --> Invoke["await handler(args, signal)"]
  Invoke --> Success["返回 result"]
  UnknownMethod --> End(["结束"])
  Success --> End
```

**图表来源**
- [worker-runtime.ts:62-92](file://packages/plugin-sdk/src/worker-runtime.ts#L62-L92)

**章节来源**
- [worker-runtime.ts:62-92](file://packages/plugin-sdk/src/worker-runtime.ts#L62-L92)

### 超时控制与取消机制
- 取消：当收到 type=cancel 时，根据 requestId 查找并中止对应的 AbortController，并从控制器映射中移除。
- 超时：每次 invoke 都会创建新的 AbortController，并通过 setTimeout 在 timeoutMs 后触发 abort。
- 竞态执行：使用 Promise.race 竞争“处理器完成”和“控制器取消信号”。一旦任一完成，即返回或抛出错误。
- 资源清理：无论成功或失败，finally 块会清除定时器并从 controllers 中删除该 requestId 对应的控制器，避免泄漏。

```mermaid
sequenceDiagram
  participant Runtime as "PluginWorkerRuntime"
  participant Controller as "AbortController"
  participant Timer as "setTimeout"
  participant Handler as "处理器"

  Runtime->>Controller: new AbortController()
  Runtime->>Timer: setTimeout(abort, timeoutMs)
  Runtime->>Handler: handler(args, Controller.signal)
  alt 处理器正常返回
    Timer-->>Runtime: 可能触发(但已被清理)
    Runtime-->>Caller: result
  else 被取消或超时
    Controller-->>Runtime: signal.abort()
    Timer-->>Runtime: 清理 clearTimeout
    Runtime-->>Caller: error(timeout)
  end
  Runtime->>Runtime: finally 清理 timer 与 controllers[requestId]
```

**图表来源**
- [worker-runtime.ts:79-107](file://packages/plugin-sdk/src/worker-runtime.ts#L79-L107)

**章节来源**
- [worker-runtime.ts:79-107](file://packages/plugin-sdk/src/worker-runtime.ts#L79-L107)

### 权限检查流程
- 条件：仅当 requiredPermission 与 assertPermission 同时存在时启用。
- 行为：若 assertPermission(requiredPermission) 返回 false，立即返回 permission_denied 错误。
- 测试覆盖：单元测试验证未授权时返回相应错误码。

```mermaid
flowchart TD
  Check["是否存在 requiredPermission 且 assertPermission?"] -->|否| Skip["跳过权限检查"]
  Check -->|是| CallAssert["调用 assertPermission(requiredPermission)"]
  CallAssert --> Allowed{"是否允许?"}
  Allowed -->|是| Proceed["继续方法路由"]
  Allowed -->|否| Deny["返回 permission_denied"]
  Skip --> Proceed
```

**图表来源**
- [worker-runtime.ts:54-61](file://packages/plugin-sdk/src/worker-runtime.ts#L54-L61)
- [worker-runtime.test.ts:27-41](file://packages/plugin-sdk/src/worker-runtime.test.ts#L27-L41)

**章节来源**
- [worker-runtime.ts:54-61](file://packages/plugin-sdk/src/worker-runtime.ts#L54-L61)
- [worker-runtime.test.ts:27-41](file://packages/plugin-sdk/src/worker-runtime.test.ts#L27-L41)

### 错误处理策略
- 无效请求：isWorkerRequest 失败时返回 invalid_request。
- pluginId 不匹配：返回 plugin_mismatch。
- 不支持的消息类型：返回 unsupported。
- 未注册方法：返回 unknown_method。
- 权限不足：返回 permission_denied。
- 运行时异常：catch 捕获处理器抛出的错误；若消息包含 "timeout" 或 "abort"，归类为 timeout，否则为 runtime_error。
- 协议版本与字段校验：由 isWorkerRequest 确保必要字段存在。

```mermaid
flowchart TD
  In["handle 入口"] --> Valid{"isWorkerRequest?"}
  Valid -->|否| Err1["invalid_request"]
  Valid -->|是| Pid{"pluginId 匹配?"}
  Pid -->|否| Err2["plugin_mismatch"]
  Pid -->|是| Type{"type 分支"}
  Type -->|invoke| Route["权限检查 -> 方法路由 -> 执行"]
  Route --> Exec{"执行成功?"}
  Exec -->|否| Err3["timeout 或 runtime_error"]
  Exec -->|是| Ok["result"]
  Type -->|其他| Err4["unsupported"]
```

**图表来源**
- [worker-runtime.ts:28-53](file://packages/plugin-sdk/src/worker-runtime.ts#L28-L53)
- [worker-runtime.ts:79-107](file://packages/plugin-sdk/src/worker-runtime.ts#L79-L107)

**章节来源**
- [worker-runtime.ts:28-53](file://packages/plugin-sdk/src/worker-runtime.ts#L28-L53)
- [worker-runtime.ts:79-107](file://packages/plugin-sdk/src/worker-runtime.ts#L79-L107)

## 依赖关系分析
- PluginWorkerRuntime 依赖 worker-protocol 中的 isWorkerRequest 与 createErrorResponse。
- SDK 通过 index.ts 统一暴露 manifest、worker-protocol、worker-runtime。
- 示例插件遵循相同协议，但不直接引用 SDK；它通过 self.onmessage 监听宿主发来的消息并按协议返回结果。

```mermaid
graph LR
  SDK_Index["index.ts"] --> Protocol["worker-protocol.ts"]
  SDK_Index --> Runtime["worker-runtime.ts"]
  Runtime --> Protocol
  Example["base64-worker/index.js"] -.协议消息.-> Runtime
```

**图表来源**
- [index.ts:1-3](file://packages/plugin-sdk/src/index.ts#L1-L3)
- [worker-protocol.ts:1-53](file://packages/plugin-sdk/src/worker-protocol.ts#L1-L53)
- [worker-runtime.ts:1-108](file://packages/plugin-sdk/src/worker-runtime.ts#L1-L108)
- [index.js:1-37](file://plugins/examples/base64-worker/index.js#L1-L37)

**章节来源**
- [index.ts:1-3](file://packages/plugin-sdk/src/index.ts#L1-L3)
- [worker-protocol.ts:1-53](file://packages/plugin-sdk/src/worker-protocol.ts#L1-L53)
- [worker-runtime.ts:1-108](file://packages/plugin-sdk/src/worker-runtime.ts#L1-L108)
- [index.js:1-37](file://plugins/examples/base64-worker/index.js#L1-L37)

## 性能与内存优化
- 避免重复创建控制器：每个 invoke 都新建 AbortController，并在 finally 中及时删除，防止控制器映射泄漏。
- 短生命周期任务优先：尽量保持处理器同步或快速返回，避免长时间阻塞事件循环。
- 合理设置超时：对于 I/O 密集型任务，应结合业务语义设置合适的 timeoutMs；默认 5000ms 适用于大多数轻量操作。
- 避免大对象拷贝：payload.args 应尽量小，必要时分片传输或使用结构化克隆友好的数据结构。
- 谨慎使用全局状态：处理器应避免依赖不可控的全局可变状态，以减少跨请求污染。
- 日志与诊断：可在宿主层统计 handle 耗时与错误码分布，定位慢处理器与频繁超时。

[本节为通用指导，不涉及具体源码行]

## 调试与故障排查
- 常见错误码
  - invalid_request：请求缺少协议字段或格式不正确。
  - plugin_mismatch：请求 pluginId 与运行时不一致。
  - unsupported：消息类型不是 invoke/ping/cancel。
  - unknown_method：未注册该方法名。
  - permission_denied：权限检查失败。
  - timeout：处理器未在限定时间内完成或被取消。
  - runtime_error：处理器抛出运行时异常。
- 排查建议
  - 打印 requestId 与 method，确认路由是否正确。
  - 在处理器中监听 AbortSignal 的 abort 事件，及时中断异步任务。
  - 使用单元测试复现问题，参考现有用例模式。
  - 核对插件清单中的 timeoutMs 是否与预期一致。
- 参考用例
  - 处理器调用成功、超时、权限拒绝等场景均有测试覆盖。

**章节来源**
- [worker-runtime.test.ts:1-53](file://packages/plugin-sdk/src/worker-runtime.test.ts#L1-L53)
- [worker-runtime.ts:28-107](file://packages/plugin-sdk/src/worker-runtime.ts#L28-L107)

## 结论
PluginWorkerRuntime 提供了简洁可靠的 Worker 风格运行时抽象：统一的协议、清晰的权限检查、健壮的错误分类、完善的超时与取消机制，以及良好的资源清理保证。配合示例插件，插件开发者可以专注于业务逻辑，而不必关心底层通信细节。建议在真实项目中结合业务需求细化权限模型与超时策略，并通过监控与测试保障稳定性。

[本节为总结性内容，不涉及具体源码行]

## 附录：插件开发示例

### Worker 插件示例概览
示例 base64-worker 展示了如何在 Worker 环境中接收协议消息并返回结果：
- 解析协议版本与类型。
- 支持 ping、invoke 两种消息。
- 在 invoke 分支中根据 payload.method 选择 encode/decode 逻辑。
- 返回 result 或 error 消息。

```mermaid
flowchart TD
  OnMsg["self.onmessage"] --> CheckVer["检查 protocolVersion"]
  CheckVer --> Ping{"type === 'ping'?"}
  Ping -->|是| Pong["返回 pong"]
  Ping -->|否| Invoke{"type === 'invoke'?"}
  Invoke -->|是| Dispatch["根据 method 选择 encode/decode"]
  Dispatch --> SendResult["返回 result"]
  Invoke -->|否| Ignore["忽略或报错"]
```

**图表来源**
- [index.js:1-37](file://plugins/examples/base64-worker/index.js#L1-L37)

**章节来源**
- [index.js:1-37](file://plugins/examples/base64-worker/index.js#L1-L37)

### 插件清单要点
- id：唯一插件标识。
- runtime：worker，表示使用 Worker 运行时。
- entry：Worker 入口脚本。
- permissions：声明所需权限。
- timeoutMs：插件级超时上限。
- 其他元数据如 name、version、description、keywords、license。

**章节来源**
- [tool.manifest.json:1-13](file://plugins/examples/base64-worker/tool.manifest.json#L1-L13)

### 使用 PluginWorkerRuntime 的步骤
- 创建运行时实例，传入 pluginId、sessionId、timeoutMs 及可选权限配置。
- 通过 register 注册处理器，指定 method 名称与处理函数。
- 调用 handle 处理来自宿主的 WorkerRequest。
- 在处理器中合理使用 AbortSignal 响应取消，避免资源泄漏。

```mermaid
sequenceDiagram
  participant Dev as "插件开发者"
  participant RT as "PluginWorkerRuntime"
  participant H as "处理器"

  Dev->>RT: 构造实例(插件配置)
  Dev->>RT: register("run", H)
  Dev->>RT: handle(request)
  RT->>H: 调用 H(args, signal)
  H-->>RT: 返回结果或抛出错误
  RT-->>Dev: 返回 WorkerResponse
```

**图表来源**
- [worker-runtime.ts:19-107](file://packages/plugin-sdk/src/worker-runtime.ts#L19-L107)
- [worker-runtime.test.ts:1-53](file://packages/plugin-sdk/src/worker-runtime.test.ts#L1-L53)

**章节来源**
- [worker-runtime.ts:19-107](file://packages/plugin-sdk/src/worker-runtime.ts#L19-L107)
- [worker-runtime.test.ts:1-53](file://packages/plugin-sdk/src/worker-runtime.test.ts#L1-L53)

### 设计决策背景
插件运行时采用 Worker-first 策略，默认第三方运行时无 DOM/Tauri/FS/net 访问权限，除非通过权限机制显式开放。安装路径与清单校验由 Rust 侧实现，Iframe 为后续阶段。

**章节来源**
- [0006-plugin-runtime.md:1-15](file://docs/adr/0006-plugin-runtime.md#L1-L15)