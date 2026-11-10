# DP-02 接口冻结与状态表

2026-11-09。实施依据 ADR-005：DP-01 技术基线已通过，原生交互独立补验。

## 所有权

- Core source root：`Packages/DevPilotCore/Sources/DevPilotCore/`；tests 为 package 内 `Tests/DevPilotCoreTests/`。
- 主实施者：DomainModels.swift、ServiceContracts.swift、StateReducer.swift、OperationCoordinator.swift、对应领域测试、Package.swift 和证据。
- 配置切片：ConfigurationModels.swift、ConfigurationValidation.swift、ConfigurationCodec.swift、ConfigSchemaTests.swift。不得改动主实施者文件。
- 原生 UI 验证负责人独占 Xcode project、UITests、最小 App identifiers、verify-native-ui.sh。

## 配置共享接口

均为 public、Codable、Equatable、Sendable，字段不可变，提供 public initializer。

- `ServiceKind: String`：colima / tmuxProcess。
- `ServiceDefinition`（主实施者）：id/name/enabled/config；kind 从 config 推导，不允许 kind 与 payload 不一致；自定义 Codable 映射示例 YAML 的扁平 service 对象。
- `ServiceConfiguration`（配置切片）：`.colima(ColimaConfiguration)` / `.tmuxProcess(TmuxProcessConfiguration)`；computed kind。
- `ColimaConfiguration`：profile String。
- `TmuxProcessConfiguration`：tmuxSession、workingDirectory、executable、logFile 为 String；arguments/unsetEnvironment 为 [String]；environment [String:String]；expectedPorts [Int]；health HTTPHealthConfiguration；safety ServiceSafety。
- `HTTPHealthConfiguration`：type 固定 http；url String；allowedStatusRanges [String]；startupTimeoutSeconds/probeIntervalSeconds Int。
- `ServiceSafety`：requireManagedOwnershipForStop/rejectExternalPortOccupant Bool，默认 true。
- `DevPilotConfiguration`：schemaVersion Int、settings GlobalSettings、toolPaths ToolPaths、services [ServiceDefinition]。
- `ConfigurationValidator.validate(_:) throws`；`ConfigurationCodec.decode(_ data: Data) throws -> DevPilotConfiguration` 和 encode；`ConfigurationDigest` 是原始字符串 SHA256 包装，摘要算法使用规范编码并覆盖完整配置及工具路径，不打印内容。
- `ConfigSnapshot` 保存已校验 configuration/digest；导入必须再次信任，快照本身不授权执行。
- `LoopbackURLPolicy.validate(_ raw: String) throws -> URL`：只接收标准 loopback literal/localhost、http(s)、无 userinfo；实际 DNS/redirect 每跳检查由 transport 执行。拒绝歧义主机、fragment、无效端口。
- 配置错误使用独立 `ConfigurationError`；消息不得携带 env 值、URL query 或原始 YAML。
- `ServiceDefinition` 的扁平 Codable 由配置切片在 extension 实现，主实施者只定义 stored fields、kind 和 init。

02.3 中提前交付严格 YAML 解码（原 08.1 的 parser 部分），使 schema 验证不依赖不安全的临时入口；DP-08 继续负责文件保存、恢复、冲突、迁移和导入导出。

## 状态归约（按顺序）

| 输入 | 结果 |
| --- | --- |
| 初次载入、尚未探测 | Reconciling；只允许 probe，不执行动作 |
| 所需工具缺失 | NotInstalled |
| 所需查询失败、解析失败、超时、矛盾证据 | Unknown，完整保留输入证据 |
| Colima 有效状态 | 使用解析后的 running/stopped/starting/stopping/broken；不读取操作退出码 |
| tmux 外部 session | External；受管 session 遇到外部 listener 时 PortConflict |
| listener 归属未知或失效 Runner 后仍监听 | External；不能由 HTTP 200 改为 Running |
| session 不存在、listener 不存在、HTTP 非健康 | Stopped |
| session 不存在，但声称受管 listener/HTTP 健康 | Unknown（矛盾） |
| managed session/Runner + managed listener + healthy HTTP | Running |
| managed session/Runner + managed listener + unhealthy HTTP | Unhealthy |
| managed session/Runner，无 listener，启动期限内 | Starting |
| managed session/Runner，无 listener，启动期限后 | Failed |
| managed session/Runner，停止进行中且尚未释放 | Stopping |
| 任意 CLI 退出 0 | 不构成状态证据；需复探 |

OwnershipVerdict 是按动作评估的 managed/stale/external/insufficient/conflicting；Running 的证据要求不得套用到停止受管 Starting Runner。

## 操作与验证

OperationCoordinator actor 以 serviceID 为键。相同 action 和 configDigest 复用同一 operation/task；其他 action 或新配置返回 busy，不排队。不同 service 可并发。完成清除 entry 前核对 operationID。时间由 DomainClock 注入；等待者取消不代替对子进程的明确取消。

测试先落状态表、十次相同请求、冲突、新配置、跨服务、完成后重试和只读 Reconciling；再实现。LaunchAuthorization 只冻结 DTO/broker 协议，DP-05 实现一次性原子消费；持久信任不能代替授权。
