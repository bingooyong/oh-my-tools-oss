> 来源：`docs/mac-devpilot/Mac-DevPilot-PRD-SDD-V1.0.md`
> SHA-256：`6dfd8fb1c843cc443e46254c49e0980d03d5d2c276233ca1735fd65b6cf24744`
> 2026-11-09 逐字分段引用，除本来源说明外未改写；源文件是权威。
> 用于避免 Trellis 32768-byte 单文件上下文截断；原文更新后须重新生成全部三段。

## 4. 技术架构 SDD

### 4.1 架构图

```mermaid
flowchart TB
  UI[SwiftUI MenuBarExtra / Settings / Confirmations]
  AC[AppCoordinator / ViewModels / MainActor]
  ER[ServiceRegistry / StateStore / PollScheduler]
  CO[ColimaAdapter]
  TM[TmuxProcessAdapter]
  PO[PortInspector]
  CFG[ConfigRepository / Schema / Migration]
  EX[ProcessExecutor / ToolLocator / CommandPolicy]
  PR[ProcessIdentity / SafetyPolicy]
  RUN[Bundled ServiceRunner]
  LOG[Local OperationJournal / LogTail]
  UI --> AC --> ER
  ER --> CO
  ER --> TM
  ER --> PO
  ER --> CFG
  CO --> EX
  TM --> EX
  TM --> RUN
  PO --> PR
  AC --> LOG
  EX --> LOG
  PR --> LOG
```

### 4.2 模块职责

| 模块 | 输入 | 输出 | 不得承担 |
|---|---|---|---|
| DevPilotApp | 事件与设置 | 菜单栏场景和设置窗口 | 执行 Shell / IO |
| AppCoordinator | 用户动作、状态流 | UI 可观察状态 | 直接信号 kill |
| ServiceRegistry | adapter、config | service 列表、快照 | 假定服务全都是进程 |
| OperationCoordinator(actor) | action + serviceID | operation 进度/结果 | 对同一 ID 并发执行 start/stop |
| ProbeScheduler(actor) | 可见性、间隔 | 有界探测任务 | 多处重复轮询、无限重试 |
| ProcessExecutor | CommandSpec | exitCode/stdout/stderr/duration | `sh -c` 注入执行任意拼接字符串 |
| ToolLocator | 可执行名、路径候选 | 绝对可执行路径 | 只依赖登录 shell `$PATH` |
| ColimaAdapter | profile、action | profile 状态 | 擅自删除 profile |
| TmuxProcessAdapter | service config | session/runner/status | 接管外来 tmux session |
| PortInspector | listen query | listeners/process fingerprints | 默认提权 |
| SafeTerminator | 目标 identity、确认结果 | terminate result | 根据端口名称盲杀 |
| ConfigRepository | YAML | 已校验 config | 写坏时覆盖最后可用配置 |
| OperationJournal | 结构化事件 | 用户可读的诊断记录 | 泄露环境中的密钥 |

### 4.3 目录结构建议

```text
MacDevPilot/
├── MacDevPilot.xcodeproj/ (可用 XcodeGen 生成)
├── Apps/MacDevPilot/
│   ├── MacDevPilotApp.swift
│   ├── Screens/{Dashboard,Colima,DSH,Ports,Settings,Confirmations}/
│   ├── Components/{StatusBadge,ServiceRow,ActionToolbar,LogViewer}/
│   └── Resources/Assets.xcassets
├── Packages/DevPilotCore/Sources/
│   ├── Domain/{ServiceDefinition,ServiceSnapshot,Operation,PortListener}/
│   ├── Contracts/{ServiceAdapter,ProcessExecuting,PortInspecting}/
│   ├── Application/{Registry,OperationCoordinator,ProbeScheduler}/
│   ├── Adapters/{ColimaAdapter,TmuxProcessAdapter}/
│   ├── Infrastructure/{ProcessExecutor,ToolLocator,PortInspector,ConfigRepository}/
│   └── Security/{ProcessIdentity,SafeTerminator,CommandPolicy}/
├── Tools/DevPilotRunner/   # 独立可执行文件，置于 app bundle helper 中
├── Tests/{CoreTests,AdapterTests,IntegrationTests,UITests,Fixtures}/
├── docs/{PRD.md,SDD.md,ADR/,DESIGN.md,TRACEABILITY.md,ACCEPTANCE.md}
├── config/devpilot.example.yaml
└── scripts/{verify.sh,build-app.sh,package.sh,doctor.sh}
```

### 4.4 领域模型

```swift
enum ServiceStatus: String, Codable, Sendable {
    case unknown, notInstalled, stopped, starting, running
    case unhealthy, stopping, failed, broken, external, portConflict
}
enum ServiceAction: String, Codable, Sendable {
    case start, stop, restart, refresh, openWeb, logs, details
}
struct ServiceDefinition: Identifiable, Codable, Sendable {
    let id: String
    var name: String
    let kind: ServiceKind
    var enabled: Bool
    var config: ServiceConfiguration  // associated enum, strongly typed
}
struct ProbeResult: Sendable {
    let status: ServiceStatus
    let evidence: [ProbeEvidence]
    let checkedAt: Date
    let error: DomainError?
}
struct OperationRecord: Codable, Identifiable, Sendable {
    let id: UUID
    let serviceID: String
    let action: ServiceAction
    let requestedAt: Date
    var finishedAt: Date?
    var outcome: OperationOutcome
    var diagnostics: [DiagnosticEvent]
}
```

`ServiceConfiguration` 用有区分字段的 enum（colima、tmuxProcess、command 等），不能用 `[String: Any]` 贯穿业务逻辑。`OperationResult` 与 `ProbeResult` 分离：**CLI 退出码为 0 不等于真实服务 Running**。

### 4.5 状态机与事件

```text
Stopped --Start--> Starting --health OK--> Running
                        |--probe/command error--> Failed
Running --Stop--> Stopping --verified released--> Stopped
                        |--remaining owner--> Unhealthy / Failed
Running --health fail--> Unhealthy --health pass--> Running
Any --tool missing--> NotInstalled
Any --conflict with external owner--> PortConflict / External
Any --probe failure / timeout--> Unknown (not Stopped)
```

每次变更包含 operationID、serviceID、前后状态、开始结束时间、命令摘要、退出码、红acted 输出；允许用户导出诊断（脱敏）。状态变更以实际复探为准。

### 4.6 受控命令执行规范

`ProcessExecutor` 使用 Foundation `Process` 的 `executableURL`、`arguments: [String]`、`currentDirectoryURL` 和 `environment`，**不经过 Shell 插值**。Shell 环境行为明确：

- 图形应用无完整 PATH：候选优先级为用户配置的绝对路径 -> 可用的受控发现结果 -> `/opt/homebrew/bin`、`/usr/local/bin`、`/usr/bin` 等常见路径；检测 `pnpm` 可能由 Corepack / nvm / Volta / asdf 管理，允许用户覆盖。
- 外部执行文件必须是可执行的常规文件；路径展开仅允许 `${HOME}`、`${workingDirectory}` 等已定义 token，不允许任意命令替换、`;`、`$()` 注入表达式执行。
- `ProcessExecutor` 将 stdout/stderr 持续消费到有界缓冲，避免 Pipe 写满导致死锁；用户日志优先通过滚动文件访问。stdout/stderr 字节总量上限默认 1 MB/操作，超限截断并标记。
- 超时分两种：进程命令超时/服务健康检查超时。只对应用实际创建和持有的子进程做取消终止；对 `colima start` 等长任务采用审慎超时状态与再探测，不强杀未知后代。
- 参数传递绝不拼接：`["run","dev:web","--skip-build","--","--patch",absolutePatchPath]`；是否符合业务脚本以 workspace 实测为准。
- 辅助 Runner 自身为受信 bundle helper，不接受任意 shell command；根据服务 ID 读取经校验的启动定义，校验当前用户授权、workdir、工具路径与操作记录。
- 使用零散的 `/bin/zsh -c` 只作为被明确授权的兼容后备方案，不作为默认可扩展命令执行器。

### 4.7 tmux 与服务所有权

- tmux 会话可为用户手工创建，不属于应用就不能仅凭 `dshweb` 名称认定所有权。
- 启动后记录：serviceID、sessionName、operationID、cwd realpath、runner path、uid、runner PID、PID start-time、port、timestamp；可存 `~/Library/Application Support/MacDevPilot/state.json`，原子写入。
- 会话查询为 `tmux has-session -t <exact>`，但 tmux 的目标名匹配存在歧义风险，应使用可靠的精确 session 名验证（例如列举 session 格式并做字符串全等）；为应用创建的 session 使用固定安全命名规则。停止前再次核对指纹。
- 应用重启后 `state.json` 只是辅助证据，必须实时重新验证 PID/路径/会话；不能仅凭陈旧 owner 文件自动接管。
- `tmux` 命令的 socket 默认用户服务，不动 `tmux kill-server`；测试使用独立 `tmux -L devpilot-it-<unique>`，仅操作测试 socket。
- UI 退出默认保留 tmux 服务；设置里可增加「退出时停止受管服务」，默认关闭且明确展示影响。

### 4.8 探测/轮询/性能

- 应用启动只读探测并渲染缓存/骨架态，不自动启动 Colima/dsh，不自动清理端口。
- 概览可见时 Colima/dsh 10 s 自动刷新（可调 5/10/30/60 s），服务 `Starting` 期间 1–2 s 加速探活；Port 列表仅用户打开时扫描并可手动刷新，后台低频或暂停。
- 每个 Adapter 合并探测 single-flight；ProbeScheduler actor 避免多个窗口重复发起同一命令；UI 不阻塞主线程。
- 效率指标目标（须在目标设备采样）：Popover 可见响应 p95 <250ms（缓存先显示），端口扫描 p95 <2s，闲置平均 CPU <2%，稳定驻留内存目标 <120MB（非平台通用承诺）。
- 慢命令、超时、错误必须有状态和重试，不允许无限自旋和无限流式日志堆积。

### 4.9 文件、安全、分发

- 默认只需普通用户权限；工具仅服务当前机器与 loopback，MVP 不提供远程命令执行、不调用外部云 API。
- 禁止任意 Config/日志中记录 API Key、Token、Cookie。诊断导出对 URI query、环境变量敏感键和日志字符串作脱敏；可能存在误判，应提供预览与人工确认。
- 配置文件目录按用户私有权限创建，避免组和其他用户写入；外来导入配置默认不启用危险 Command Service。
- 默认禁用高风险结束动作；对未知 PID、不同用户、系统保护服务和当前进程拒绝；风险操作有双确认与延迟复核。
- 首期个人本地开发可用 Debug/ad-hoc 包；分发给他人建议 Developer ID 签名 + notarization + hardened runtime。由于需要执行外部 CLI，目标是 Mac App Store 外分发；不要仅为 Sandbox 兼容性牺牲功能，正式上架路径需另行评估。
- `LSUIElement=true` 隐藏 Dock；`SMAppService` 登录项只在用户显式开启时注册，失败展示引导；不能默认开机自启。
- 故障恢复：崩溃重启先进入 ReadOnly Reconciling，不自动重试启动上次失败的服务，不盲信缓存。

## 5. 配置契约

配置示例见附件 `devpilot.example.yaml`，主要规则：

```yaml
schemaVersion: 1
settings:
  refreshSeconds: 10
  launchAtLogin: false
  retainManagedServicesOnQuit: true
  scanPortsOnlyWhenVisible: true
toolPaths:
  colima: auto
  tmux: auto
  pnpm: auto
services:
  - id: colima.default
    kind: colima
    name: Colima (default)
    enabled: true
    profile: default
  - id: dsh.web
    kind: tmuxProcess
    name: dsh Web
    enabled: true
    tmuxSession: dshweb
    workingDirectory: /Users/example/Code/01Code/github.com/bingooyong/deepseek-harness
    executable: pnpm
    arguments: [run, dev:web, --skip-build, --, --patch, '${workingDirectory}/tmp/fix-connection.patch.yml']
    unsetEnvironment: [PNPM_HOME]
    environment: {npm_config_verify_deps_before_run: 'false'}
    logFile: '${workingDirectory}/tmp/dev-web.log'
    expectedPorts: [3080]
    health:
      type: http
      url: http://127.0.0.1:3080/
      allowedStatusRanges: ['200-399']
      startupTimeoutSeconds: 90
```

- V1 采用 `Codable` + [Yams](https://github.com/jpsim/Yams) YAMLDecoder/YAMLEncoder（MIT，锁定经本机 CI 验证的版本，例如 6.2.2）；配置文件为 `config.yaml`。必须用真实 YAML parser 解析，不能自行解析缩进；保存时保留备份并提供 schema 校验，未知扩展字段的保留策略写入 ADR。
- 可移植模板应使用 `${HOME}` 或让用户通过文件选择器绑定工作区；该示例只代表当前用户环境。
- `health.url` 仅允许 loopback HTTP/HTTPS；`allowedStatusRanges` 的含义明确，初始可允许 200–399；能获取真实 dsh 专用 health endpoint 时应替换 `/`。
- 对 `schemaVersion` 未知更高版本，拒绝写入而不自动降级；升级迁移保持回滚副本；路径不存在则在 UI 提示并禁用 Start。

## 6. AI 编程实施计划（Trellis DAG）

| ID | 阶段 | 任务 | 依赖 | 核心产物 | 门禁 |
|---|---|---|---|---|---|
| DP-00 | WP0 | 本机环境只读审计：macOS/Xcode/Colima/tmux/pnpm、路径、package.json、3080 | - | `baseline.md`、证据索引 | 不启动/停止用户真实服务 |
| DP-01 | 基建 | Xcode 工程、Swift Packages、Info.plist、CI | DP-00 | 可编译空应用 | macOS 双架构构建 |
| DP-02 | 领域 | 配置 schema、状态机、错误域、Adapter Protocol、mock | DP-01 | Core 模块 + 单测 | state/config tests 绿 |
| DP-03 | 执行 | ProcessExecutor、ToolLocator、bounded log、timeout | DP-02 | 可注入执行器 | 注入/超时/IO 测试 |
| DP-04 | Colima | profile 发现、操作与重新验证 | DP-03 | ColimaAdapter | mock + 只读真实探测 |
| DP-05 | tmux/dsh | Runner、所有权管理、健康探测、日志 | DP-03 | TmuxProcessAdapter | 隔离 tmux IT 绿 |
| DP-06 | 端口 | 扫描、ProcessIdentity、SafeTerminator | DP-03 | PortInspector | 安全拒绝+模拟 PID race |
| DP-07 | UI | 原型到 SwiftUI、菜单栏、设置和确认 | DP-02,04,05,06 | App UI | UI 状态快照/可访问性 |
| DP-08 | 配置 | 热加载、备份、校验、路径管理 | DP-02,07 | ConfigRepository + UI | 坏配置不丢数据 |
| DP-09 | 集成 | E2E、资源泄漏、故障注入、诊断导出 | DP-04..08 | Test report | P0 阻断项全绿 |
| DP-10 | 发布 | 签名/公证/DMG/使用说明（可选个人包） | DP-09 | `.app` / `dmg` | 目标 Mac 安装验证 |

**执行策略**：先 WP0 只读审计、输出假设/证据；再构建最小增量；每个阶段先负向测试再实现；不允许「AI 说已完成」替代编译日志和实际复现证据。
