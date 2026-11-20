# Agent Center --- 详细软件设计说明（SDD）

## 1. 组件划分

-   `AgentProviderRegistry`：注册 Provider Adapter。
-   `ExecutableLocator`：从用户 PATH、常见安装目录和用户配置路径发现
    CLI。
-   `AgentSessionRepository`：保存会话索引，不保存完整对话。
-   `AgentProcessObserver`：观察本应用启动的进程及进程身份。
-   `AgentSessionScanner`：扫描 Provider 可提供的会话元数据。
-   `AgentStateResolver`：根据证据和置信度计算展示状态。
-   `AgentLaunchCoordinator`：按启动模板创建会话。
-   `AgentNotificationService`：推送 needsAttention 等事件。

## 2. Provider 描述

``` swift
struct AgentProviderDescriptor: Codable, Identifiable {
    let id: String
    let displayName: String
    let executableCandidates: [String]
    let supportedCapabilities: Set<AgentCapability>
    let minimumVersion: String?
    let documentationURL: URL?
}
```

Capability：launch、resume、listSessions、structuredStatus、usageMetrics、requiresTTY。

## 3. 会话数据

``` swift
struct AgentSessionSnapshot: Identifiable, Codable {
    let id: UUID
    let providerID: String
    let processID: Int32?
    let processStartTime: Date?
    let workingDirectory: URL?
    let projectID: UUID?
    let worktreeID: UUID?
    let terminalSessionID: String?
    let state: AgentSessionState
    let confidence: StateConfidence
    let evidence: [StateEvidence]
    let startedAt: Date?
    let lastObservedAt: Date
}
```

进程身份必须使用 PID + start time + executable
path（能取得时）组合，不以 PID 单字段做身份。

## 4. 状态解析规则

证据优先级： 1. Provider 明确结构化状态。 2. 本应用启动时保存的 Process
lifecycle 事件。 3. tmux session 存在和关联 pane 信息。 4. OS process
list。 5. 文件时间戳等弱信号。

弱信号不得生成 `waiting` 或 `needsAttention`。只确认进程存在时使用
`running / inferred` 或 `unknown`，并在 UI 显示依据。

## 5. 启动流程

``` text
User Request
  -> Validate Provider Installed
  -> Validate Project/Worktree
  -> Resolve Executable
  -> Build argv[] + cwd + minimal env
  -> Create Process / tmux session
  -> Capture PID + start time
  -> Persist session metadata
  -> Publish AgentSessionChanged
```

启动模板只允许 executable、arguments、cwd、envRefs、terminalMode
等字段。默认不允许任意 shell 字符串。

## 6. 停止流程

-   优先使用 Provider 官方 stop 机制（若存在且已验证）。
-   否则向本应用托管的进程发送 terminate。
-   等待退出并复核 PID/start time。
-   进程组终止必须确认进程归属，不能按进程名全局 kill。
-   超时后显示残留进程及手动处理建议；强制终止需额外确认。

## 7. 存储

表 `agent_sessions` 保存元数据；`agent_evidence`
保存来源、时间和置信度；索引
providerID、projectID、worktreeID、state、lastObservedAt。默认不存会话正文。

## 8. 错误码

providerNotInstalled、providerVersionUnsupported、sessionNotFound、processIdentityMismatch、launchFailed、stopTimedOut、stateUnavailable、terminalUnavailable。

## 9. 测试

-   多版本 CLI 探测。
-   CLI 不存在。
-   同名多个 executable。
-   PID 复用。
-   tmux 会话已消失。
-   Provider 状态文件格式变化。
-   Provider 无法提供状态时显示 Unknown。
-   退出 App 后无孤儿进程。
-   启动命令参数包含空格和特殊字符时不发生注入。
