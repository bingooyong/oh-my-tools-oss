# Worker 运行时架构

<cite>
**本文引用的文件**   
- [worker-runtime.ts](file://packages/plugin-sdk/src/worker-runtime.ts)
- [worker-protocol.ts](file://packages/plugin-sdk/src/worker-protocol.ts)
- [index.ts](file://packages/plugin-sdk/src/index.ts)
- [worker-runtime.test.ts](file://packages/plugin-sdk/src/worker-runtime.test.ts)
- [plugin_install.rs](file://apps/desktop/src-tauri/src/plugin_install.rs)
- [base64-worker/index.js](file://plugins/examples/base64-worker/index.js)
- [base64-worker/tool.manifest.json](file://plugins/examples/base64-worker/tool.manifest.json)
- [markdown-preview/index.html](file://plugins/examples/markdown-preview/index.html)
- [markdown-preview/tool.manifest.json](file://plugins/examples/markdown-preview/tool.manifest.json)
</cite>

## 目录
1. [简介](#简介)
2. [项目结构与定位](#项目结构与定位)
3. [核心组件](#核心组件)
4. [架构总览](#架构总览)
5. [详细组件分析](#详细组件分析)
6. [依赖关系分析](#依赖关系分析)
7. [性能与资源管理](#性能与资源管理)
8. [调试、监控与排错指南](#调试监控与排错指南)
9. [Worker API 使用示例与最佳实践](#worker-api-使用示例与最佳实践)
10. [结论](#结论)

## 简介
本技术文档聚焦 oh-my-tools 仓库中的 Worker 插件运行时子系统，目标是解释以下关键点：
- Worker 隔离执行环境的设计原理与运行机制。
- Worker 生命周期：创建、初始化、消息路由、错误处理与销毁。
- postMessage 通信协议的结构、校验与扩展点。
- 运行时安全模型、权限控制、超时与取消机制。
- 状态机、时序图与错误流程图。
- 如何基于示例插件开发、调试和排查问题。
- Worker API 的使用方式与最佳实践。

当前仓库中，Worker 运行时的核心实现位于 `packages/plugin-sdk`，提供协议定义与宿主侧的 `PluginWorkerRuntime`；示例插件位于 `plugins/examples`；Tauri 桌面端通过 Rust 层对插件包进行安装期校验，限制运行时类型与入口路径。

**章节来源**
- [worker-runtime.ts:1-108](file://packages/plugin-sdk/src/worker-runtime.ts#L1-L108)
- [worker-protocol.ts:1-53](file://packages/plugin-sdk/src/worker-protocol.ts#L1-L53)
- [plugin_install.rs:1-137](file://apps/desktop/src-tauri/src/plugin_install.rs#L1-L137)

## 项目结构与定位
该仓库是一个多应用工具集 monorepo，Worker 运行时属于插件 SDK 层，面向两类目标：
1. **宿主侧运行时**：解析协议、注册方法处理器、校验请求、调度执行、超时与取消、返回统一响应。
2. **插件侧实现**：以 JS Worker 或 iframe 形式暴露 `self.onmessage` / `window.parent.postMessage` 能力，遵循同一协议。

```mermaid
graph TB
    subgraph "宿主进程"
        Host["宿主调用方<br/>例如 UI 或业务模块"]
        Runtime["PluginWorkerRuntime<br/>协议校验、路由、超时、取消"]
        Protocol["worker-protocol.ts<br/>协议类型与校验函数"]
    end

    subgraph "插件沙箱"
        Base64Worker["base64-worker/index.js<br/>self.onmessage"]
        MarkdownIframe["markdown-preview/index.html<br/>postMessage + iframe"]
    end

    Host --> Runtime
    Runtime --> Protocol
    Runtime --> Base64Worker
    Runtime --> MarkdownIframe
```

**图表来源**
- [worker-runtime.ts:1-108](file://packages/plugin-sdk/src/worker-runtime.ts#L1-L108)
- [worker-protocol.ts:1-53](file://packages/plugin-sdk/src/worker-protocol.ts#L1-L53)
- [base64-worker/index.js:1-37](file://plugins/examples/base64-worker/index.js#L1-L37)
- [markdown-preview/index.html:1-27](file://plugins/examples/markdown-preview/index.html#L1-L27)

**章节来源**
- [index.ts:1-3](file://packages/plugin-sdk/src/index.ts#L1-L3)
- [plugin_install.rs:1-137](file://apps/desktop/src-tauri/src/plugin_install.rs#L1-L137)

## 核心组件
### 1. Worker 协议
协议位于 `worker-protocol.ts`，定义了两类核心数据结构：
- `WorkerRequest`：宿主发送给 Worker 的请求，包含协议版本、消息类型、请求标识、插件标识、会话标识及可选负载。
- `WorkerResponse`：Worker 返回给宿主的响应，包含结果或结构化错误，以及日志级别字段。

协议还暴露：
- `PROTOCOL_VERSION`：当前为常量 1。
- `isWorkerRequest`：对任意消息做最小必要字段校验。
- `createErrorResponse`：构造统一的错误响应对象。

该设计使宿主与插件可以解耦：只要双方遵循同一协议结构，就不需要共享运行时实现。

**章节来源**
- [worker-protocol.ts:1-53](file://packages/plugin-sdk/src/worker-protocol.ts#L1-L53)

### 2. Worker 运行时
`PluginWorkerRuntime` 是宿主侧的执行控制器，负责：
- 维护方法处理器映射表。
- 维护每个请求的 `AbortController`，用于取消与超时。
- 校验请求是否匹配自身 `pluginId`。
- 支持 `ping`、`cancel`、`invoke` 三种请求类型。
- 在 `invoke` 前执行可选权限检查。
- 将 handler 返回值封装为成功响应，或将异常封装为错误响应。
- 清理定时器与控制器，避免泄漏。

构造函数接收 `WorkerRuntimeOptions`，包括插件标识、会话标识、超时时间、权限列表以及权限断言回调。

**章节来源**
- [worker-runtime.ts:1-108](file://packages/plugin-sdk/src/worker-runtime.ts#L1-L108)

### 3. 示例插件
#### base64-worker
这是一个纯 Worker 示例：
- 使用 `TextEncoder` / `TextDecoder` 与 `btoa` / `atob` 实现 Base64 编解码。
- 监听 `self.onmessage`。
- 校验协议版本。
- 支持 `ping`、`invoke`。
- 根据 `payload.method` 分发到 `encode` 或 `decode`。
- 返回 `result` 或 `error` 响应。

#### markdown-preview
这是一个 iframe 示例：
- 从 URL 参数读取 `sessionId`。
- 向父窗口发送 `ready` 消息。
- 监听 `window.parent.postMessage`。
- 过滤协议版本、会话标识与插件标识。
- 对输入文本进行 HTML 转义后渲染。
- 返回 `result`。

**章节来源**
- [base64-worker/index.js:1-37](file://plugins/examples/base64-worker/index.js#L1-L37)
- [base64-worker/tool.manifest.json:1-13](file://plugins/examples/base64-worker/tool.manifest.json#L1-L13)
- [markdown-preview/index.html:1-27](file://plugins/examples/markdown-preview/index.html#L1-L27)
- [markdown-preview/tool.manifest.json:1-17](file://plugins/examples/markdown-preview/tool.manifest.json#L1-L17)

### 4. 插件清单与安装期约束
Rust 层 `plugin_install.rs` 定义了 Tauri 端插件包的验证逻辑：
- 最大包大小：5 MiB。
- 最大单个条目大小：2 MiB。
- 拒绝绝对路径、目录遍历、符号链接、空路径、NUL 字符。
- 清单必须满足 schemaVersion 为 1，并包含 id、name、version、runtime、entry。
- runtime 仅允许 `worker` 或 `iframe`。
- entry 路径必须相对且安全。

这构成了插件安装期的安全边界，防止恶意清单把危险路径作为插件入口。

**章节来源**
- [plugin_install.rs:1-137](file://apps/desktop/src-tauri/src/plugin_install.rs#L1-L137)

## 架构总览
Worker 运行时采用“协议驱动 + 宿主调度”的模式：
- 协议层定义最小契约。
- 宿主侧运行时负责安全校验、权限控制、超时与取消。
- 插件侧按协议实现消息处理。
- 示例插件分别演示了 Worker 与 iframe 两种隔离形态。

```mermaid
sequenceDiagram
    participant Caller as "宿主调用方"
    participant Runtime as "PluginWorkerRuntime"
    participant Handler as "已注册方法处理器"
    participant Plugin as "插件 Worker 或 iframe"

    Caller->>Runtime: "handle(WorkerRequest)"
    Runtime->>Runtime: "校验协议与 pluginId"
    alt ping
        Runtime-->>Caller: "pong 响应"
    else cancel
        Runtime->>Runtime: "中止对应 AbortController"
        Runtime-->>Caller: "cancelled 结果"
    else invoke
        Runtime->>Runtime: "权限检查（可选）"
        Runtime->>Handler: "调用 handler(args, signal)"
        alt 正常完成
            Handler-->>Runtime: "返回值"
            Runtime-->>Caller: "result 响应"
        else 超时或取消
            Handler--xRuntime: "抛出 timeout_or_cancel"
            Runtime-->>Caller: "error: timeout"
        else 其他异常
            Handler--xRuntime: "抛出异常"
            Runtime-->>Caller: "error: runtime_error"
        end
    end
```

**图表来源**
- [worker-runtime.ts:1-108](file://packages/plugin-sdk/src/worker-runtime.ts#L1-L108)
- [worker-protocol.ts:1-53](file://packages/plugin-sdk/src/worker-protocol.ts#L1-L53)

## 详细组件分析

### Worker 运行时状态机
`PluginWorkerRuntime` 可抽象为一个请求级状态机，主要状态如下：
- **空闲**：等待下一个请求。
- **路由校验**：校验协议字段、pluginId、消息类型。
- **权限检查**：若配置了必需权限且断言失败，直接拒绝。
- **调度执行**：创建 `AbortController`，启动超时计时器，调用处理器。
- **完成**：返回成功结果。
- **超时或取消**：返回超时错误。
- **运行时错误**：捕获异常并返回错误响应。
- **清理**：清除定时器与控制器。

```mermaid
stateDiagram-v2
    [*] --> 空闲
    空闲 --> 路由校验 : "收到请求"
    路由校验 --> 权限检查 : "请求有效"
    路由校验 --> 空闲 : "无效请求"
    权限检查 --> 调度执行 : "权限通过或未配置"
    权限检查 --> 空闲 : "权限被拒绝"
    调度执行 --> 完成 : "处理器返回"
    调度执行 --> 超时或取消 : "超时或取消"
    调度执行 --> 运行时错误 : "抛出异常"
    完成 --> 清理 : "封装响应"
    超时或取消 --> 清理 : "封装错误"
    运行时错误 --> 清理 : "封装错误"
    清理 --> 空闲 : "释放控制器"
```

**图表来源**
- [worker-runtime.ts:1-108](file://packages/plugin-sdk/src/worker-runtime.ts#L1-L108)

**章节来源**
- [worker-runtime.ts:1-108](file://packages/plugin-sdk/src/worker-runtime.ts#L1-L108)

### 消息传递时序
以 base64-worker 为例，典型流程如下：

```mermaid
sequenceDiagram
    participant Host as "宿主"
    participant Runtime as "PluginWorkerRuntime"
    participant Worker as "base64-worker/index.js"

    Host->>Runtime: "发送 invoke 请求"
    Runtime->>Runtime: "校验 protocolVersion、type、requestId、pluginId、sessionId"
    Runtime->>Runtime: "查找 method 对应的处理器"
    Runtime->>Worker: "转发 invoke 消息"
    Worker->>Worker: "校验协议版本"
    Worker->>Worker: "根据 payload.method 执行 encode 或 decode"
    Worker-->>Host: "postMessage result"
    Host-->>Runtime: "包装为 WorkerResponse"
```

注意：示例 Worker 直接通过 `self.onmessage` 与 `postMessage` 实现协议；宿主侧运行时则通过 `handle` 方法模拟同一行为，便于测试与复用协议语义。

**图表来源**
- [base64-worker/index.js:1-37](file://plugins/examples/base64-worker/index.js#L1-L37)
- [worker-runtime.ts:1-108](file://packages/plugin-sdk/src/worker-runtime.ts#L1-L108)

**章节来源**
- [base64-worker/index.js:1-37](file://plugins/examples/base64-worker/index.js#L1-L37)
- [worker-runtime.ts:1-108](file://packages/plugin-sdk/src/worker-runtime.ts#L1-L108)

### 错误处理流程
运行时对错误进行分类处理：
- **无效请求**：不符合 `isWorkerRequest` 或协议版本不匹配。
- **插件不匹配**：请求中的 `pluginId` 与运行时实例不一致。
- **不支持的消息类型**：非 `invoke`、`ping`、`cancel`。
- **未知方法**：未注册对应 method。
- **权限不足**：配置了必需权限但断言返回 false。
- **超时**：超过 `timeoutMs` 或收到取消信号。
- **运行时错误**：处理器抛出非超时类异常。

```mermaid
flowchart TD
    Start["收到消息"] --> Validate["校验是否为 WorkerRequest"]
    Validate -->|否| Invalid["返回 invalid_request"]
    Validate -->|是| CheckPlugin["校验 pluginId"]
    CheckPlugin -->|不匹配| Mismatch["返回 plugin_mismatch"]
    CheckPlugin -->|匹配| CheckType{"消息类型"}
    CheckType -->|ping| Pong["返回 pong"]
    CheckType -->|cancel| Cancel["中止控制器并返回 cancelled"]
    CheckType -->|invoke| Permission["检查 requiredPermission"]
    Permission -->|拒绝| Denied["返回 permission_denied"]
    Permission -->|通过| Lookup["查找方法处理器"]
    Lookup -->|不存在| Unknown["返回 unknown_method"]
    Lookup -->|存在| Execute["执行处理器"]
    Execute --> Success["返回 result"]
    Execute --> Timeout{"是否超时或取消"}
    Timeout -->|是| TimeoutErr["返回 timeout"]
    Timeout -->|否| RuntimeErr["返回 runtime_error"]
```

**图表来源**
- [worker-runtime.ts:1-108](file://packages/plugin-sdk/src/worker-runtime.ts#L1-L108)
- [worker-protocol.ts:1-53](file://packages/plugin-sdk/src/worker-protocol.ts#L1-L53)

**章节来源**
- [worker-runtime.ts:1-108](file://packages/plugin-sdk/src/worker-runtime.ts#L1-L108)

### 插件清单与运行时类型
插件清单决定插件的运行模式：
- `runtime: "worker"`：表示使用 Worker 隔离执行。
- `runtime: "iframe"`：表示使用 iframe 沙箱。
- `entry`：插件入口文件路径。
- `timeoutMs`：插件级超时配置。
- `permissions`：声明所需权限。

Rust 层在安装阶段强制 runtime 只能为 `worker` 或 `iframe`，从而避免非法运行时类型进入系统。

**章节来源**
- [base64-worker/tool.manifest.json:1-13](file://plugins/examples/base64-worker/tool.manifest.json#L1-L13)
- [markdown-preview/tool.manifest.json:1-17](file://plugins/examples/markdown-preview/tool.manifest.json#L1-L17)
- [plugin_install.rs:1-137](file://apps/desktop/src-tauri/src/plugin_install.rs#L1-L137)

## 依赖关系分析
SDK 层的导出集中在 `index.ts`，重新导出 manifest、worker-protocol 与 worker-runtime。这使得上层只需依赖一个入口即可获取协议类型、运行时类和清单类型。

```mermaid
graph LR
    Index["index.ts"] --> Manifest["manifest.ts"]
    Index --> Protocol["worker-protocol.ts"]
    Index --> Runtime["worker-runtime.ts"]
    Runtime --> Protocol
    Test["worker-runtime.test.ts"] --> Runtime
```

**图表来源**
- [index.ts:1-3](file://packages/plugin-sdk/src/index.ts#L1-L3)
- [worker-runtime.ts:1-108](file://packages/plugin-sdk/src/worker-runtime.ts#L1-L108)
- [worker-runtime.test.ts:1-53](file://packages/plugin-sdk/src/worker-runtime.test.ts#L1-L53)

**章节来源**
- [index.ts:1-3](file://packages/plugin-sdk/src/index.ts#L1-L3)
- [worker-runtime.test.ts:1-53](file://packages/plugin-sdk/src/worker-runtime.test.ts#L1-L53)

## 性能与资源管理
### 超时与取消
- 每次 `invoke` 都会创建新的 `AbortController`。
- 使用 `setTimeout` 触发超时。
- 使用 `Promise.race` 同时等待处理器完成与取消信号。
- 无论成功、失败或超时，都会在 finally 中清理定时器与控制器。

这意味着：
- 单次请求不会因处理器未结束而长期持有控制器。
- 宿主可通过 `cancel` 主动中断长时间运行的任务。
- 默认超时时间为 5000 毫秒，可由选项覆盖。

### 内存管理
- 处理器映射表按方法名存储，适合少量稳定方法。
- 控制器映射表按 requestId 存储，生命周期绑定单次请求。
- 示例插件没有全局状态缓存，避免跨请求数据泄漏。

### 资源限制
- 插件包大小上限由 Rust 层设定，防止超大插件注入。
- 单个条目大小上限防止单个恶意文件过大。
- 入口路径不允许绝对路径、目录遍历、符号链接。
- 这些限制在部署和安装阶段生效，降低运行时攻击面。

**章节来源**
- [worker-runtime.ts:1-108](file://packages/plugin-sdk/src/worker-runtime.ts#L1-L108)
- [plugin_install.rs:1-137](file://apps/desktop/src-tauri/src/plugin_install.rs#L1-L137)

## 调试、监控与排错指南

### 如何调试 Worker 插件
1. **确认协议版本一致**  
   插件与宿主都应使用协议版本 1。如果插件返回协议错误或宿主拒绝请求，首先检查 `protocolVersion`。
2. **检查 sessionId 与 pluginId**  
   iframe 示例从 URL 参数读取 sessionId，并在 postMessage 时携带。如果会话不匹配，消息会被忽略。
3. **观察消息类型**  
   常见类型为 `ping`、`invoke`、`result`、`error`。调试时可先发送 ping 判断插件是否存活。
4. **查看错误码**  
   - `invalid_request`：请求结构不完整。
   - `plugin_mismatch`：插件标识不一致。
   - `unsupported`：消息类型不被支持。
   - `unknown_method`：未注册方法。
   - `permission_denied`：权限断言失败。
   - `timeout`：超时或取消。
   - `runtime_error`：插件内部异常。
5. **使用单元测试辅助验证**  
   `worker-runtime.test.ts` 覆盖了成功、超时、权限拒绝等场景，可作为运行时行为的参考。

### 性能监控技巧
- 记录每次 `invoke` 的开始时间与结束时间，计算延迟分布。
- 统计超时率，识别慢处理器。
- 统计错误码分布，定位高频问题。
- 在插件内避免频繁 DOM 操作或大型序列化操作。
- 对大文件或复杂计算，考虑分块处理或异步任务队列。

### 常见问题排查
| 现象 | 可能原因 | 建议排查步骤 |
|---|---|---|
| 插件无响应 | 插件未加载或 postMessage 未触发 | 检查入口文件是否加载，确认 `self.onmessage` 或 `window.addEventListener('message')` 是否存在 |
| 返回 protocol 错误 | 插件或宿主协议版本不一致 | 比较 `protocolVersion` |
| 返回 plugin_mismatch | 请求中的 pluginId 与运行时配置不一致 | 检查宿主创建运行时时的 pluginId |
| 返回 unknown_method | 插件未实现对应 method | 检查 payload.method 与插件分支逻辑 |
| 返回 permission_denied | 宿主配置了 requiredPermission 但断言失败 | 检查 assertPermission 实现 |
| 返回 timeout | 处理器耗时过长或被取消 | 增加超时时间或优化处理器；检查 cancel 调用 |
| 返回 runtime_error | 插件内部抛错 | 检查插件 try/catch 与错误信息 |
| 插件可访问敏感内容 | iframe 未正确隔离或脚本注入 | 检查 sandbox、同源策略、HTML 转义与白名单 |

**章节来源**
- [worker-runtime.test.ts:1-53](file://packages/plugin-sdk/src/worker-runtime.test.ts#L1-L53)
- [base64-worker/index.js:1-37](file://plugins/examples/base64-worker/index.js#L1-L37)
- [markdown-preview/index.html:1-27](file://plugins/examples/markdown-preview/index.html#L1-L27)

## Worker API 使用示例与最佳实践

### 宿主侧使用方式
宿主应：
1. 创建 `PluginWorkerRuntime` 实例，传入 pluginId、sessionId、timeoutMs 与权限断言。
2. 使用 `register(method, handler)` 注册插件方法。
3. 调用 `handle(request)` 处理来自协议层或桥接层的消息。
4. 在需要取消时，发送 cancel 请求并传入 requestId。

推荐：
- 为每个插件实例设置唯一 pluginId。
- 为每次用户会话设置 sessionId。
- 根据插件能力设置 timeoutMs。
- 使用权限断言限制网络、文件系统、外部 API 等能力。

**章节来源**
- [worker-runtime.ts:1-108](file://packages/plugin-sdk/src/worker-runtime.ts#L1-L108)
- [worker-runtime.test.ts:1-53](file://packages/plugin-sdk/src/worker-runtime.test.ts#L1-L53)

### 插件侧使用方式
#### Worker 插件
- 监听 `self.onmessage`。
- 校验 `protocolVersion`。
- 支持 `ping` 心跳。
- 处理 `invoke`，根据 `payload.method` 分发逻辑。
- 返回 `result` 或 `error`。
- 如需长任务，关注宿主 cancel 信号（宿主侧运行时会在 cancel 时 abort 控制器）。

#### iframe 插件
- 从 URL 参数获取 sessionId。
- 向父窗口发送 `ready` 通知。
- 监听 `window.parent.postMessage`。
- 校验协议版本、sessionId、pluginId。
- 对用户输入做转义，避免 XSS。
- 返回 `result`。

**章节来源**
- [base64-worker/index.js:1-37](file://plugins/examples/base64-worker/index.js#L1-L37)
- [markdown-preview/index.html:1-27](file://plugins/examples/markdown-preview/index.html#L1-L27)

### 最佳实践
1. **始终校验协议版本**  
   不要假设所有消息都合法。
2. **严格校验 pluginId 与 sessionId**  
   避免跨插件或跨会话消息污染。
3. **限制方法数量**  
   只暴露必要方法，减少攻击面。
4. **显式处理超时与取消**  
   避免无限循环和阻塞主线程。
5. **谨慎处理用户输入**  
   iframe 插件应避免直接插入 HTML；示例已对特殊字符转义。
6. **声明权限并最小化授权**  
   只在必要时声明权限，并由宿主断言控制。
7. **保持插件轻量**  
   插件不应承担重型持久化或全局状态管理职责。
8. **使用清单明确运行时类型**  
   通过 `runtime` 字段区分 worker 与 iframe，并由安装期校验保障安全。

## 结论
oh-my-tools 的 Worker 运行时采用清晰的协议驱动架构：协议层定义最小契约，宿主侧运行时负责安全、调度与资源管理，插件侧按协议实现具体功能。该设计既保证了 Worker 与 iframe 两种隔离模式的兼容性，又通过安装期校验、权限断言、超时取消和错误分类提升了整体安全性与可观测性。

对于开发者而言，建议优先从示例插件入手，理解协议结构与生命周期，再逐步扩展方法、权限和资源管理能力。对于运维与排错，应重点关注协议一致性、会话隔离、超时率与错误码分布，并结合单元测试与插件日志快速定位问题。