# Worker 安全隔离模型

<cite>
**本文引用的文件**
- [worker-runtime.ts](file://packages/plugin-sdk/src/worker-runtime.ts)
- [worker-protocol.ts](file://packages/plugin-sdk/src/worker-protocol.ts)
- [manifest.ts](file://packages/plugin-sdk/src/manifest.ts)
- [worker-runtime.test.ts](file://packages/plugin-sdk/src/worker-runtime.test.ts)
- [tool.manifest.json](file://plugins/examples/base64-worker/tool.manifest.json)
- [index.js](file://plugins/examples/base64-worker/index.js)
- [0006-plugin-runtime.md](file://docs/adr/0006-plugin-runtime.md)
- [lib.rs](file://apps/desktop/src-tauri/src/lib.rs)
- [main.rs](file://apps/desktop/src-tauri/src/main.rs)
</cite>

## 目录
1. [引言](#引言)
2. [项目结构](#项目结构)
3. [核心组件](#核心组件)
4. [架构总览](#架构总览)
5. [详细组件分析](#详细组件分析)
6. [依赖关系分析](#依赖关系分析)
7. [性能与资源限制](#性能与资源限制)
8. [威胁模型与安全边界](#威胁模型与安全边界)
9. [安全策略配置指南](#安全策略配置指南)
10. [权限审计与事件处理](#权限审计与事件处理)
11. [故障排查](#故障排查)
12. [安全最佳实践与合规建议](#安全最佳实践与合规建议)
13. [结论](#结论)

## 引言
本文面向 oh-my-tools / ToolDock 的 Worker 插件执行环境，系统化说明其安全隔离模型。当前仓库采用“Worker 优先”的插件运行时策略：默认不暴露 DOM、文件系统、网络或 Tauri 能力；敏感操作必须通过显式权限声明和运行时检查。文档重点解释以下机制：
- `assertPermission` 回调机制与 `requiredPermission` 验证流程
- 权限拒绝的错误码与处理策略
- `pluginId` 隔离、`sessionId` 隔离以及内存隔离的安全边界
- 插件清单校验、超时控制、取消机制
- 如何配置安全策略、审计权限使用和处理安全事件
- 漏洞防护建议与合规性指导

## 项目结构
与 Worker 安全隔离直接相关的代码主要位于 `packages/plugin-sdk`，示例插件位于 `plugins/examples/base64-worker`，桌面壳入口位于 `apps/desktop/src-tauri`，运行时决策记录在 `docs/adr/0006-plugin-runtime.md`。

```mermaid
graph TB
    A["Tauri 桌面壳<br/>apps/desktop/src-tauri"] --> B["Web 前端运行环境"]
    B --> C["@tooldock/plugin-sdk<br/>packages/plugin-sdk"]
    C --> D["PluginWorkerRuntime<br/>worker-runtime.ts"]
    C --> E["Worker 协议<br/>worker-protocol.ts"]
    C --> F["插件清单校验<br/>manifest.ts"]
    G["示例插件<br/>plugins/examples/base64-worker"] --> D
    H["ADR 0006<br/>docs/adr/0006-plugin-runtime.md"] --> D
```

**图示来源**
- [worker-runtime.ts:1-108](file://packages/plugin-sdk/src/worker-runtime.ts#L1-L108)
- [worker-protocol.ts:1-53](file://packages/plugin-sdk/src/worker-protocol.ts#L1-L53)
- [manifest.ts:1-109](file://packages/plugin-sdk/src/manifest.ts#L1-L109)
- [0006-plugin-runtime.md:1-15](file://docs/adr/0006-plugin-runtime.md#L1-L15)
- [main.rs:1-5](file://apps/desktop/src-tauri/src/main.rs#L1-L5)
- [lib.rs:1-194](file://apps/desktop/src-tauri/src/lib.rs#L1-L194)

**章节来源**
- [worker-runtime.ts:1-108](file://packages/plugin-sdk/src/worker-runtime.ts#L1-L108)
- [worker-protocol.ts:1-53](file://packages/plugin-sdk/src/worker-protocol.ts#L1-L53)
- [manifest.ts:1-109](file://packages/plugin-sdk/src/manifest.ts#L1-L109)
- [0006-plugin-runtime.md:1-15](file://docs/adr/0006-plugin-runtime.md#L1-L15)
- [main.rs:1-5](file://apps/desktop/src-tauri/src/main.rs#L1-L5)
- [lib.rs:1-194](file://apps/desktop/src-tauri/src/lib.rs#L1-L194)

## 核心组件
- **Worker 协议层**：定义请求、响应、类型校验和错误响应构造。
- **插件运行时**：实现方法注册、参数路由、权限检查、超时与取消、控制器生命周期管理。
- **插件清单校验**：限定插件标识、版本、运行时类型、入口路径、权限集合和执行超时范围。
- **示例插件**：展示纯计算型 Worker 插件的消息处理模式。
- **桌面壳**：当前阶段以菜单栏应用为主，未直接暴露 Worker 安全逻辑，但提供宿主进程边界。

**章节来源**
- [worker-protocol.ts:1-53](file://packages/plugin-sdk/src/worker-protocol.ts#L1-L53)
- [worker-runtime.ts:1-108](file://packages/plugin-sdk/src/worker-runtime.ts#L1-L108)
- [manifest.ts:1-109](file://packages/plugin-sdk/src/manifest.ts#L1-L109)
- [index.js:1-37](file://plugins/examples/base64-worker/index.js#L1-L37)
- [lib.rs:1-194](file://apps/desktop/src-tauri/src/lib.rs#L1-L194)

## 架构总览
下图展示了从宿主到 Worker 的安全调用链。宿主负责加载插件、构建运行时上下文并转发消息；Worker 侧仅能访问协议约定内的数据和宿主显式授予的能力。

```mermaid
sequenceDiagram
    participant Host as "宿主进程"
    participant Runtime as "PluginWorkerRuntime"
    participant Protocol as "Worker 协议"
    participant Plugin as "Worker 插件"

    Host->>Protocol: "构造 WorkerRequest"
    Host->>Runtime: "handle(message)"
    Runtime->>Protocol: "isWorkerRequest() 校验"
    alt "协议无效"
        Runtime-->>Host: "error: invalid_request"
    else "协议有效"
        Runtime->>Runtime: "校验 pluginId"
        alt "pluginId 不匹配"
            Runtime-->>Host: "error: plugin_mismatch"
        else "type=ping/cancel/invoke"
            alt "invoke 且需要权限"
                Runtime->>Runtime: "assertPermission(requiredPermission)"
                alt "权限拒绝"
                    Runtime-->>Host: "error: permission_denied"
                else "权限通过"
                    Runtime->>Runtime: "注册 AbortController + 定时器"
                    Runtime->>Plugin: "调用已注册 handler"
                    alt "成功返回"
                        Plugin-->>Runtime: "result"
                        Runtime-->>Host: "result"
                    else "超时或取消"
                        Runtime-->>Host: "error: timeout"
                    end
                end
            end
        end
    end
```

**图示来源**
- [worker-runtime.ts:20-108](file://packages/plugin-sdk/src/worker-runtime.ts#L20-L108)
- [worker-protocol.ts:1-53](file://packages/plugin-sdk/src/worker-protocol.ts#L1-L53)

**章节来源**
- [worker-runtime.ts:20-108](file://packages/plugin-sdk/src/worker-runtime.ts#L20-L108)
- [worker-protocol.ts:1-53](file://packages/plugin-sdk/src/worker-protocol.ts#L1-L53)

## 详细组件分析

### Worker 协议层
Worker 协议定义了宿主与插件之间的最小通信契约：
- 请求包含协议版本、请求类型、请求标识、插件标识和会话标识。
- 响应包含协议版本、响应类型、结果或错误信息。
- 协议校验函数要求所有关键字段为字符串，避免空对象或非对象绕过。
- 错误响应统一携带请求上下文，便于审计和追踪。

```mermaid
classDiagram
    class WorkerRequest {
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
    class ProtocolFunctions {
        +isWorkerRequest(msg) bool
        +createErrorResponse(req, code, message) WorkerResponse
    }
    WorkerRequest <.. WorkerResponse : "由协议函数构造"
```

**图示来源**
- [worker-protocol.ts:1-53](file://packages/plugin-sdk/src/worker-protocol.ts#L1-L53)

**章节来源**
- [worker-protocol.ts:1-53](file://packages/plugin-sdk/src/worker-protocol.ts#L1-L53)

### 插件运行时
`PluginWorkerRuntime` 是 Worker 安全隔离的核心实现，职责包括：
- 维护方法处理器映射和取消控制器映射。
- 校验入站消息是否为合法 Worker 请求。
- 强制校验 `pluginId`，防止跨插件消息注入。
- 支持 `ping`、`cancel`、`invoke` 三种消息类型。
- 在 `invoke` 前执行可选的权限检查。
- 为每个调用创建独立的 `AbortController`，并通过定时器实现超时。
- 捕获异常并转换为统一错误响应，区分超时与运行时错误。
- 清理控制器和定时器，避免泄漏。

```mermaid
flowchart TD
    Start(["进入 handle"]) --> Validate["校验 Worker 请求"]
    Validate --> Valid{"是否有效?"}
    Valid -->|否| InvalidErr["返回 invalid_request"]
    Valid -->|是| CheckPlugin["校验 pluginId"]
    CheckPlugin --> Mismatch{"是否不匹配?"}
    Mismatch -->|是| PluginMismatch["返回 plugin_mismatch"]
    Mismatch -->|否| TypeCheck["判断消息类型"]
    TypeCheck --> Ping["ping -> pong"]
    TypeCheck --> Cancel["cancel -> 中止控制器"]
    TypeCheck --> Invoke["invoke -> 权限检查与方法分发"]
    Invoke --> PermCheck{"requiredPermission 且 assertPermission"}
    PermCheck -->|拒绝| PermDenied["返回 permission_denied"]
    PermCheck -->|通过| Register["注册控制器 + 设置超时"]
    Register --> Execute["调用 handler"]
    Execute --> Success{"是否成功?"}
    Success -->|是| ReturnResult["返回 result"]
    Success -->|否| HandleError["返回 timeout 或 runtime_error"]
    Register --> Cleanup["finally 清理控制器与定时器"]
```

**图示来源**
- [worker-runtime.ts:20-108](file://packages/plugin-sdk/src/worker-runtime.ts#L20-L108)

**章节来源**
- [worker-runtime.ts:20-108](file://packages/plugin-sdk/src/worker-runtime.ts#L20-L108)

### 插件清单校验
插件清单用于声明插件元数据、运行时类型、入口文件和权限。校验器确保：
- `schemaVersion` 固定为 1。
- `id` 符合小写字母、数字及有限标点规则。
- `name` 非空。
- `version` 遵循语义化版本格式。
- `runtime` 只能是 `worker` 或 `iframe`。
- `entry` 是相对路径，不允许绝对路径、父目录穿越和反斜杠。
- `permissions` 必须是白名单中的权限集合。
- `timeoutMs` 必须在 100 到 60000 毫秒之间，否则回退默认值。

```mermaid
flowchart TD
    Load["加载 tool.manifest.json"] --> ValidateSchema["校验 schemaVersion"]
    ValidateSchema --> ValidateId["校验 id 正则"]
    ValidateId --> ValidateName["校验 name 非空"]
    ValidateName --> ValidateVersion["校验 semver"]
    ValidateVersion --> ValidateRuntime["校验 runtime"]
    ValidateRuntime --> ValidateEntry["校验 entry 路径安全性"]
    ValidateEntry --> ValidatePermissions["校验 permissions 白名单"]
    ValidatePermissions --> ValidateTimeout["校验 timeoutMs 范围"]
    ValidateTimeout --> Result{"是否全部通过?"}
    Result -->|是| BuildManifest["构建标准化 manifest"]
    Result -->|否| CollectErrors["收集错误列表"]
```

**图示来源**
- [manifest.ts:1-109](file://packages/plugin-sdk/src/manifest.ts#L1-L109)

**章节来源**
- [manifest.ts:1-109](file://packages/plugin-sdk/src/manifest.ts#L1-L109)

### 示例插件
示例 Base64 Worker 插件展示了 Worker 侧如何处理协议消息：
- 校验协议版本。
- 处理 `ping` 和 `invoke`。
- 根据 `method` 分派到 encode 或 decode。
- 捕获异常并返回统一错误结构。

该插件是纯计算型实现，不包含文件、网络或系统调用，体现“默认无能力”的设计原则。

**章节来源**
- [index.js:1-37](file://plugins/examples/base64-worker/index.js#L1-L37)
- [tool.manifest.json:1-13](file://plugins/examples/base64-worker/tool.manifest.json#L1-L13)

## 依赖关系分析
Worker 安全模型的依赖关系如下：
- `PluginWorkerRuntime` 依赖 `worker-protocol` 进行消息校验和错误构造。
- 插件清单校验独立于运行时，但在安装阶段可决定运行时行为。
- 桌面壳当前主要负责 UI 与系统交互，未直接实现 Worker 权限逻辑。
- 示例插件依赖浏览器 Worker API（如 `self.onmessage`），但不依赖宿主能力。

```mermaid
graph LR
    Manifest["manifest.ts"] --> Runtime["worker-runtime.ts"]
    Protocol["worker-protocol.ts"] --> Runtime
    Runtime --> Example["base64-worker/index.js"]
    Desktop["desktop lib.rs / main.rs"] --> WebShell["Web 宿主环境"]
    WebShell --> Runtime
```

**图示来源**
- [manifest.ts:1-109](file://packages/plugin-sdk/src/manifest.ts#L1-L109)
- [worker-runtime.ts:1-108](file://packages/plugin-sdk/src/worker-runtime.ts#L1-L108)
- [worker-protocol.ts:1-53](file://packages/plugin-sdk/src/worker-protocol.ts#L1-L53)
- [index.js:1-37](file://plugins/examples/base64-worker/index.js#L1-L37)
- [lib.rs:1-194](file://apps/desktop/src-tauri/src/lib.rs#L1-L194)
- [main.rs:1-5](file://apps/desktop/src-tauri/src/main.rs#L1-L5)

**章节来源**
- [manifest.ts:1-109](file://packages/plugin-sdk/src/manifest.ts#L1-L109)
- [worker-runtime.ts:1-108](file://packages/plugin-sdk/src/worker-runtime.ts#L1-L108)
- [worker-protocol.ts:1-53](file://packages/plugin-sdk/src/worker-protocol.ts#L1-L53)
- [index.js:1-37](file://plugins/examples/base64-worker/index.js#L1-L37)
- [lib.rs:1-194](file://apps/desktop/src-tauri/src/lib.rs#L1-L194)
- [main.rs:1-5](file://apps/desktop/src-tauri/src/main.rs#L1-L5)

## 性能与资源限制
- **超时控制**：默认超时为 5000 毫秒，可通过选项或清单覆盖，上限为 60000 毫秒。
- **取消机制**：通过 `AbortController` 中断长时间运行的插件方法。
- **内存隔离**：每个请求创建新的控制器，并在 finally 中清理，降低控制器泄漏风险。
- **错误分类**：超时或取消统一映射为 `timeout`，其他异常映射为 `runtime_error`。
- **方法路由**：使用 Map 存储处理器，时间复杂度为 O(1)。
- **控制器映射**：按请求 ID 管理控制器，避免并发请求互相干扰。

这些特性共同构成轻量级、可审计、可控制的插件执行环境。

**章节来源**
- [worker-runtime.ts:20-108](file://packages/plugin-sdk/src/worker-runtime.ts#L20-L108)
- [manifest.ts:1-109](file://packages/plugin-sdk/src/manifest.ts#L1-L109)

## 威胁模型与安全边界

### 安全边界
- **插件标识隔离**：运行时强制比较请求中的 `pluginId` 与运行时配置的 `pluginId`，不匹配则拒绝。
- **会话隔离**：每次请求携带 `sessionId`，便于按会话审计和隔离日志。
- **能力隔离**：默认不暴露 DOM、文件系统、网络或 Tauri 能力；敏感能力需通过权限机制。
- **执行隔离**：Worker 侧代码在独立执行环境中运行，宿主通过协议进行受控通信。
- **资源隔离**：每个调用拥有独立控制器和定时器，避免共享状态污染。

### 攻击面
- **协议伪造**：恶意消息可能尝试伪装成 Worker 请求。
- **插件冒充**：恶意消息可能携带其他插件的 `pluginId`。
- **权限提升**：尝试绕过 `assertPermission` 或直接调用未授权方法。
- **资源耗尽**：长时间运行或无限循环导致 CPU 或内存占用过高。
- **路径注入**：通过 `entry` 字段引入危险路径。
- **能力滥用**：如果未来扩展能力暴露，需严格权限白名单。

### 缓解措施
- 协议校验函数拒绝非对象或缺少关键字段的请求。
- `pluginId` 严格匹配，失败即返回明确错误码。
- 权限检查放在方法分发之前，拒绝时不执行插件逻辑。
- 超时与取消保护阻止长期阻塞。
- 清单校验禁止绝对路径和父目录穿越。
- 权限白名单限制可用能力集合。

```mermaid
flowchart TD
    Threat["潜在威胁"] --> Mitigation["缓解措施"]
    Threat --> ProtocolAttack["协议伪造"]
    Threat --> PluginSpoof["插件冒充"]
    Threat --> PrivEsc["权限提升"]
    Threat --> ResourceExhaust["资源耗尽"]
    Threat --> PathInject["路径注入"]
    ProtocolAttack --> ProtoCheck["协议校验"]
    PluginSpoof --> PluginIdCheck["pluginId 匹配"]
    PrivEsc --> PermGate["权限门控"]
    ResourceExhaust --> TimeoutCancel["超时与取消"]
    PathInject --> EntryValidate["entry 路径校验"]
```

**图示来源**
- [worker-runtime.ts:20-108](file://packages/plugin-sdk/src/worker-runtime.ts#L20-L108)
- [manifest.ts:1-109](file://packages/plugin-sdk/src/manifest.ts#L1-L109)

**章节来源**
- [worker-runtime.ts:20-108](file://packages/plugin-sdk/src/worker-runtime.ts#L20-L108)
- [manifest.ts:1-109](file://packages/plugin-sdk/src/manifest.ts#L1-L109)
- [0006-plugin-runtime.md:1-15](file://docs/adr/0006-plugin-runtime.md#L1-L15)

## 安全策略配置指南

### 启用权限检查
- 在创建运行时实例时设置 `requiredPermission`。
- 同时提供 `assertPermission` 回调，根据宿主上下文决定是否允许。
- 若权限拒绝，请求将立即返回 `permission_denied`，不会执行插件方法。

```mermaid
flowchart TD
    CreateRuntime["创建 PluginWorkerRuntime"] --> SetRequired["设置 requiredPermission"]
    SetRequired --> ProvideCallback["提供 assertPermission 回调"]
    ProvideCallback --> OnInvoke["收到 invoke 请求"]
    OnInvoke --> CheckPerm["调用 assertPermission"]
    CheckPerm --> Allowed{"是否允许?"}
    Allowed -->|否| Deny["返回 permission_denied"]
    Allowed -->|是| Dispatch["继续方法分发"]
```

**图示来源**
- [worker-runtime.ts:20-108](file://packages/plugin-sdk/src/worker-runtime.ts#L20-L108)

**章节来源**
- [worker-runtime.ts:20-108](file://packages/plugin-sdk/src/worker-runtime.ts#L20-L108)

### 配置插件清单
- 将 `runtime` 设置为 `worker`，表示默认沙箱环境。
- 仅在必要时添加权限，例如 `clipboard-read`、`fs-read`、`network`、`shell`、`storage`。
- 设置合理的 `timeoutMs`，避免默认过长或过短。
- 保持 `entry` 为相对路径，避免路径遍历。

**章节来源**
- [manifest.ts:1-109](file://packages/plugin-sdk/src/manifest.ts#L1-L109)
- [tool.manifest.json:1-13](file://plugins/examples/base64-worker/tool.manifest.json#L1-L13)

### 主机端能力检查
- `assertPermission` 应结合用户授权、插件信任等级、会话上下文和设备策略进行判断。
- 对于高风险权限（如 `shell`、`fs-write`、`network`），建议增加二次确认或管理员审批。
- 不应将 `assertPermission` 实现为无条件放行。

**章节来源**
- [worker-runtime.ts:20-108](file://packages/plugin-sdk/src/worker-runtime.ts#L20-L108)

## 权限审计与事件处理

### 权限拒绝处理策略
- 当 `requiredPermission` 存在且 `assertPermission` 返回 false 时，返回 `permission_denied`。
- 该错误包含原始请求上下文，便于记录插件标识、会话标识和请求标识。
- 不建议向插件暴露具体拒绝原因细节，避免泄露宿主策略。

### 错误码体系
- `invalid_request`：协议校验失败。
- `plugin_mismatch`：插件标识不匹配。
- `unsupported`：不支持的消息类型。
- `unknown_method`：未注册的方法。
- `permission_denied`：权限检查失败。
- `timeout`：执行超时或被取消。
- `runtime_error`：插件内部异常。

### 审计字段
建议记录以下字段：
- `requestId`：请求唯一标识。
- `pluginId`：插件标识。
- `sessionId`：会话标识。
- `type`：消息类型。
- `error.code`：错误码。
- `error.message`：脱敏后的错误消息。

```mermaid
flowchart TD
    Error["插件错误或权限拒绝"] --> Classify["分类错误码"]
    Classify --> Audit["记录审计字段"]
    Audit --> Response["返回统一错误响应"]
    Response --> Monitor["监控告警"]
```

**图示来源**
- [worker-runtime.ts:20-108](file://packages/plugin-sdk/src/worker-runtime.ts#L20-L108)
- [worker-protocol.ts:1-53](file://packages/plugin-sdk/src/worker-protocol.ts#L1-L53)

**章节来源**
- [worker-runtime.ts:20-108](file://packages/plugin-sdk/src/worker-runtime.ts#L20-L108)
- [worker-protocol.ts:1-53](file://packages/plugin-sdk/src/worker-protocol.ts#L1-L53)

## 故障排查

### 常见问题
- **权限被拒绝**：检查是否设置了 `requiredPermission`，并确认 `assertPermission` 是否正确授权。
- **插件标识不匹配**：检查宿主传入的 `pluginId` 是否与运行时配置一致。
- **方法未找到**：检查插件是否注册了对应方法，或消息中的 `method` 字段是否正确。
- **执行超时**：调整 `timeoutMs`，或优化插件逻辑；检查是否发生死循环或阻塞操作。
- **协议错误**：确认插件侧遵守 Worker 协议，尤其是协议版本和字段类型。

### 测试用例参考
单元测试覆盖了正常调用、超时和权限拒绝场景，可作为集成测试的参考基线。

**章节来源**
- [worker-runtime.test.ts:1-53](file://packages/plugin-sdk/src/worker-runtime.test.ts#L1-L53)
- [worker-runtime.ts:20-108](file://packages/plugin-sdk/src/worker-runtime.ts#L20-L108)

## 安全最佳实践与合规建议

### 设计原则
- 默认拒绝：未显式授权的权限一律拒绝。
- 最小权限：插件只声明所需权限。
- 显式授权：敏感权限需用户或管理员确认。
- 可观测性：所有权限检查和错误都应可审计。
- 可恢复性：超时、取消和异常应可恢复，不影响宿主稳定性。

### 漏洞防护
- 始终校验协议字段类型和必填项。
- 永远比较 `pluginId`，不接受任意插件消息。
- 不在 `assertPermission` 中执行不可信插件提供的逻辑。
- 限制 `timeoutMs` 范围，避免过大资源消耗。
- 禁止 `entry` 路径使用绝对路径和父目录穿越。
- 对高权限操作进行日志审计和告警。

### 合规性指导
- 遵循最小必要原则，减少敏感能力暴露。
- 对用户数据进行本地化处理，避免不必要的网络传输。
- 对第三方插件进行安装前校验和风险评估。
- 保留权限变更和拒绝事件的审计记录。
- 定期审查插件清单和权限使用报告。

## 结论
oh-my-tools 的 Worker 安全隔离模型围绕“默认无能力、显式授权、严格协议、可观测可恢复”展开。`PluginWorkerRuntime` 通过 `pluginId` 校验、`requiredPermission` 与 `assertPermission` 组合、超时与取消控制，构建了清晰的插件执行边界。配合清单校验和白名单权限，系统能够在保证灵活性的同时，有效控制插件风险。未来如需扩展更多能力，应延续当前权限门控与审计机制，确保安全边界不被突破。