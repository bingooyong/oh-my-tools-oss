# Agent Center --- AI Agent 管理中心 PRD + SDD

## 1. 目标

统一发现和管理本机 AI Coding CLI 会话，支持 Codex、Claude Code、Gemini
CLI、Cursor Agent、OpenCode、dsh
和用户自定义命令。重点是会话可见性和操作入口，不重新实现 AI 对话或推理。

## 2. 用户需求

-   自动发现 Agent CLI 及版本。
-   查看运行中的 Agent 会话。
-   查看项目、Worktree、进程、启动时间。
-   快速打开对应 Terminal/tmux。
-   启动、停止用户已登记的 Agent。
-   收到需要人工处理的通知。
-   明确展示状态来源和置信度。

## 3. 范围

P0：Provider
Registry、可执行文件发现、用户配置启动模板、进程会话索引、tmux
关联（若已有）、starting/running/completed/failed/unknown、通知和打开终端。

P1：Provider
特定结构化状态、waiting/needsAttention、Token/费用统计（仅限可靠数据源）、历史会话索引。

不做：统一聊天 UI、修改 Agent CLI 私有状态文件、未经确认自动回答 Agent
问题、伪造精确 Token 成本。

## 4. 状态可信度规则

-   Process Alive 只能证明进程存在。
-   tmux session exists 只能证明会话存在。
-   Provider 结构化事件可作为高可信状态来源。
-   CPU 使用率不得单独判定 Agent 正在思考。
-   无可信证据显示 Unknown。

Codex CLI 的 resume/fork 等能力可作为 Adapter
参考，但具体版本参数必须运行 `codex --help`
验证：https://learn.chatgpt.com/docs/cli/reference

## 5. UI

列表字段：Provider、Session 摘要、Project/Worktree、State +
confidence、Duration、PID/Terminal、Last observed。

动作：Open Terminal、Reveal Worktree、Stop（确认）、Refresh、Copy
Diagnostic Context。

## 6. 接口

``` swift
protocol AgentProviderAdapter {
    var descriptor: AgentProviderDescriptor { get }
    func discover() async throws -> ProviderInstallation
    func listSessions(scope: SessionScope) async throws -> [AgentSessionSnapshot]
    func launch(_ request: AgentLaunchRequest) async throws -> AgentLaunchResult
    func stop(_ sessionID: AgentSessionID, policy: StopPolicy) async throws
}
```

Provider
capabilities：launch、resume、structuredStatus、sessionList、usageMetrics、requiresTTY。

## 7. 数据模型

AgentSession：id、providerID、pid?、processStartTime?、projectID?、worktreeID?、terminalReference?、state、confidence、evidenceSource、startedAt、lastObservedAt。

PID 必须与进程启动时间/可验证身份组合使用，避免 PID 复用。

## 8. 验收

-   未安装 Provider 显示 Not Installed，不影响其他 Provider。
-   CLI 路径变化后可重新发现。
-   同一会话不重复展示。
-   进程退出后状态在刷新周期内更新。
-   Unknown 不显示为绿色运行中。
-   Stop 只影响关联进程树。
-   输出不含 Secret。
-   大量历史会话不导致 UI 卡顿。
