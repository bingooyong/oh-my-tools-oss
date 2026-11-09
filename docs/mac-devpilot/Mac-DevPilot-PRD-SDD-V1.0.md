# Mac DevPilot：macOS 菜单栏开发环境控制中心

> PRD + 技术选型 + 架构 + 软件详细设计（SDD）+ 测试验收门禁
>
> 版本：V1.0｜日期：2026-11-09｜状态：可交付 AI 编码代理实施的基线，未执行本机依赖和真实业务命令验证

## 0. 执行摘要与技术决策

**产品定位**：Mac 右上角菜单栏原生常驻工具（不是 Dock 应用，也不是网页），集中显示与管理开发者本地的 Colima 虚拟机、dsh Web 服务、tmux 会话、TCP 监听端口和可扩展的其他开发服务。界面参考用户提供的 CC Switch 截图：小型原生 Popover、分组卡片、状态点、可展开详情、明确的操作按钮。

**首期 P0 范围**：

1. Colima：自动发现 profiles，展示状态及架构/CPU/内存/运行时；start、stop、status、refresh；支持多 profile，操作互不干扰。
2. dsh：配置工作目录、`pnpm`、参数、环境变量、tmux 会话 `dshweb`、3080 端口、健康检查、日志；启动、停止、重启、打开网页、查看日志；明确区分「tmux 存在」「端口监听」「HTTP 健康」「是否由本应用接管」。
3. 端口：列出本机 TCP LISTEN 监听端口、PID/进程名/路径/用户/地址；查询、过滤、复制、跳转详情；经二次核验后安全结束可操作的单个进程；对进程变更、权限不足、系统进程、多人进程做保护。
4. 设置与扩展：持久配置、工具自动发现与覆盖、启动时登录项（默认关闭）、刷新频率、配置校验、导入/导出、插件式 Service Adapter、错误和历史记录。

**推荐技术**：Swift 6 + SwiftUI + AppKit + Foundation `Process` + Structured Concurrency + Swift Package Manager；macOS 14+、Apple Silicon 与 Intel 两种架构。单进程本地应用，无后台 Web 服务、无数据库和云端依赖。菜单栏使用 `MenuBarExtra(.window)` 起步，复杂焦点/层级要求不满足时改 `NSStatusItem` + `NSPopover`，保留 SwiftUI 内容视图。

**开源策略**：参考 [ColimaBar](https://github.com/tdi/colimabar) 的 Colima 功能与状态设计、[SwiftBar](https://github.com/swiftbar/SwiftBar) 的插件可扩展理念、[xbar](https://github.com/matryer/xbar) 的脚本菜单机制；不直接 Fork 成多服务管理平台。后续可评估 [macbar](https://github.com/iannuttall/macbar) 的发布与 AI 编码脚手架，但不要因新框架增加首期依赖。Fork/复用代码前核实版本、LICENSE、版权说明及维护状态。

**Go / Tauri / Electron 的取舍**：Go 适合作为独立 CLI/后台守护能力，但不能显著减少原生菜单栏 UI 复杂性；Tauri 便于复用 Stitch 导出的 HTML/CSS，但引入 Rust 与 WebView、IPC 以及权限桥接；Electron 常驻开销和进程管理复杂性不适合轻量工具。首期不采用。Google Stitch 只负责视觉原型和 DESIGN.md，输出应由 AI 按设计系统重建为 SwiftUI，**不可把 Stitch 输出的 HTML 当作可直接运行的 SwiftUI**。

## 1. 背景、问题、目标

### 1.1 当前痛点

- 多个开发环境需反复开终端执行 `colima start/status/stop`、`tmux`、`pnpm` 和端口扫描命令。
- 3080 被占用时，难以直观看到是 dsh、自建服务还是别的进程；直接 `kill -9` 容易误杀。
- dsh 的 tmux 会话可能存在而 Web 服务未成功启动；进程存在不等于端口监听，端口监听也不等于健康。
- 图形应用的 PATH 不等于终端 PATH；Homebrew、pnpm、nvm 等工具可能在终端可用、在 GUI 内找不到。
- 后续还有 Redis、PostgreSQL、Node.js、Go API、Docker Compose、代理、AI coding agent 等管理需求，不应把每个命令硬编码到 UI。

### 1.2 目标 / 非目标

| 类别 | 定义 |
|---|---|
| G1 | 2 次点击内查看 Colima、dsh 与高频端口状态 |
| G2 | 开始/停止操作全程非阻塞 UI，有明确阶段、失败原因和操作日志 |
| G3 | 配置增加服务，不必重新编译；增加新的执行类型时通过 Adapter 扩展 |
| G4 | 默认无需管理员权限、不连接远程机器、不执行未经同意的危险操作 |
| G5 | 可在本机重复跑单测、集成测试、UI 测试和证据化验收 |
| 非目标 | 替代 Docker Desktop、全功能 tmux 终端、自动以 root 清理端口、远程服务器管理、多租户、AI 自主执行任意 Shell |

### 1.3 用户故事（关键路径）

- US-01：点菜单栏图标，立即看到 Colima default 与其他 profile 的真实状态、dsh 状态、3080 是否被占用。
- US-02：当 Colima 停止时点击 Start，看到 Starting、进行中的日志、最终 Running 或明确失败；连续点击不会重复创建操作。
- US-03：dsh 停止时点击启动，检查目录、pnpm、package.json 脚本、补丁路径、3080 空闲；建立受管 tmux 会话；健康检查通过才显示 Running。
- US-04：dsh 启动后点击 Open Web 打开 `http://127.0.0.1:3080`，可看日志尾部与重启。
- US-05：3080 被别的服务占用时，提示冲突应用、PID、启动命令、端口；不得误标成 dsh Running，更不得自动杀掉它。
- US-06：在端口页发现 8080 已监听，点击 End Process 显示精确对象和风险提示；SIGTERM 后再次探测；若仍在，再提示是否 SIGKILL。
- US-07：配置新服务（命令/目录/端口/健康检查）后立即出现，但首期只支持受控的通用 Command Service 能力；对自定义命令先预览、确认和信任，默认不自动运行。
- US-08：退出菜单栏应用后，已启动的 tmux 服务如何处理遵循用户设置；默认**不停止** dsh，也不误关 Colima。

## 2. 功能需求 PRD

### 2.1 功能矩阵与优先级

| 编号 | 需求 | 优先级 | 验收要点 |
|---|---|---|---|
| F-001 | 菜单栏图标/Popover/状态概览 | P0 | 点击显隐、暗亮主题、Popover 稳定、不抢焦点 |
| F-002 | Colima CLI 工具发现与多 profile 列表 | P0 | `colima list --json` 解析；失败兜底；配置覆盖路径 |
| F-003 | Colima start/stop/status | P0 | 单实例互斥；成功需实际重新查询，不以退出码代替状态 |
| F-004 | dsh tmux 启动/停止/重启 | P0 | 会话与工作目录身份校验；业务进程受控；超时/日志 |
| F-005 | dsh 3080 监听及 HTTP 探活 | P0 | 区分运行、无响应、端口冲突、外部托管 |
| F-006 | TCP 监听端口清单、搜索、过滤 | P0 | IPv4/IPv6、同 PID 多端口、root 不可见情况 |
| F-007 | 结束端口进程 | P0 | 二次核验 PID/启动时间/路径/用户，优先 SIGTERM |
| F-008 | 配置管理、校验、迁移、备份 | P0 | 改配置热生效；非法配置不丢旧版本 |
| F-009 | 最近操作、错误详情、日志尾部 | P0 | 有界日志、脱敏、复制诊断 |
| F-010 | 登录启动、自动刷新、工具路径设置 | P1 | 用户显式开启；无需 root |
| F-011 | 通用受控 CLI Service 与导入模板 | P1 | 参数数组、变量白名单、最小权限 |
| F-012 | 启动依赖图、批量启动场景 | P2 | 依赖失败阻断后续启动 |
| F-013 | Docker Compose、Redis、PostgreSQL 适配器 | P2 | 独立 package + 契约测试 |
| F-014 | 自定义快捷键、状态通知、CLI 接口 | P2 | 不降低安全边界 |

### 2.2 菜单栏概览

- 顶部：`Mac DevPilot`、当前总览图标（green / amber / gray / red）、刷新按钮、设置按钮。
- Tab：`服务` / `端口`；Popover 首期建议宽度 360–400pt，高度自动，最大 620pt，内部滚动。
- Colima 组：Profile 名称、状态、运行时/架构摘要、Start / Stop / Details；异常时保留输出片段。
- dsh 组：`dsh Web · 3080`，状态（Running / Starting / Unhealthy / Port Conflict / External / Stopped / Failed / Unknown），tmux 会话标记，Open / Start / Stop / Logs。
- 底部：最近一次操作结果、`Refresh all`、`Settings`、`Quit`。
- 图标色彩不是唯一信息来源，必须配文字和可访问性标签；允许紧凑模式。

### 2.3 Colima 状态与操作

以 `colima list --json` 为主读取 profile 列表；`colima status --profile <name>` 验证详情；CLI 返回结构版本不兼容时标记 `Unknown`，不可把解析失败当 Stopped。CLI 操作：

```text
colima list --json
colima status --profile default
colima start --profile default
colima stop --profile default
```

- CLI 不存在：`Not Installed` + 安装说明，不自动安装。
- 状态域：`Running / Stopped / Starting / Stopping / Broken / Unknown / Error`。
- 每个 profile 独立锁；可同时读取，不允许对同一 profile 重入 start/stop。
- `start` 可能耗时很长，默认操作最大 120 s，可配置；超时后标记 `Unknown` 并触发新状态探测，不默认强杀虚拟化主进程。
- `Broken` 不自动 force stop，提供诊断和单独的高风险手动恢复流程（P1）。
- 不在 MVP 提供 `colima delete`、磁盘重建、数据清空等破坏性功能。

### 2.4 dsh Web 服务生命周期（关键）

**基准信息（来自用户输入，未本机核验）**：

```text
工作目录：/Users/example/Code/01Code/github.com/bingooyong/deepseek-harness
会话名：dshweb
Web 端口：3080（需从实际启动输出/监听核实）
命令：pnpm run dev:web --skip-build -- --patch ...
环境：unset PNPM_HOME；npm_config_verify_deps_before_run=false
日志：<工作目录>/tmp/dev-web.log
补丁：<工作目录>/tmp/fix-connection.patch.yml
```

**重要修正**：原始整条 `tmux new-session ... "cd ... && ... --patch '$PWD/tmp/fix-connection.patch.yml' > '$PWD/tmp/dev-web.log' ..."` 使用**外层双引号**：在通常的 Shell 中，内层单引号只是双引号内的字面字符，并不能阻止外层 Shell 提前展开 `$PWD`。因此两个路径往往取自**调用 tmux 的原始当前目录**，而不是 tmux 内部稍后 `cd` 的 dsh 工作目录；若换成另一种引用方式又可能被原样保留。不能笼统说这里的 `$PWD` 必然是字面量。新方案不沿用多层引号拼接，统一以 `${workingDirectory}` 显式求得补丁与日志的绝对路径；`--skip-build`、`--`、`--patch` 必须经过当前仓库实际脚本核验。

**状态判定**：

| tmux | 端口监听 | HTTP 健康 | 端口进程身份 | UI 状态 |
|---|---|---|---|---|
| 无 | 无 | 无 | 无 | Stopped |
| 有 | 无 | 否 | 本应用创建的会话 | Starting（宽限期内），否则 Failed/Unhealthy |
| 有 | 有 | 是 | 已验证同一启动任务 | Running |
| 有 | 有 | 否 | 已验证同一启动任务 | Unhealthy |
| 无/有 | 有 | 任意 | 非本应用所有或归属不明 | External / Port Conflict |
| 任意 | 任意 | 任意 | 信号互相矛盾或查询失败 | Unknown（保留证据） |

**启动流程**：

1. 校验目录存在、用户可访问、`package.json`、`dev:web` script，补丁是否存在，以及 `pnpm` 与 `tmux` 可执行；可选记录 CLI 版本。
2. 占用检查：3080 端口如被其他进程占用，拒绝启动，返回 PID、监听地址、进程信息、可跳转端口页。
3. 检查同名 tmux session 是否存在。若存在但非本应用创建，默认**不接管、不覆盖、不 kill**；提示「现有会话」并可人工诊断。
4. 产生唯一 operationID，保存启动所有权记录（本应用实例、会话名、工作目录、执行路径、启动时间、runner PID/进程启动时间指纹、预期端口）。
5. 使用 `tmux new-session -d -s dshweb -c <工作目录> <Runner路径> --service-id dsh.web ...`。tmux 客户端命令由 `Process(executableURL, arguments[])` 执行，Runner 为应用内随包提供的受控小型辅助可执行文件；**不要通过 `sh -c` 拼接用户输入**。
6. Runner 在工作目录执行 `pnpm`，移除 `PNPM_HOME`，设置 `npm_config_verify_deps_before_run=false`，将 stdout/stderr 以有界日志文件方式写入；使用 `exec` 或受控子进程托管，确保 PID、退出码和信号行为可追踪。将补丁路径展开成真实绝对路径。
7. 进入 `Starting` 并依次检查 session、端口所有权和 HTTP loopback 健康；默认每 1–2s 探活，最多 90s 可配置；通过才转 `Running`。
8. 若失败，保留失败日志尾部、退出码和验证阶段，不自动删除未确认归属的会话；允许重试。

**停止流程**：

1. 仅操作本应用能证明所有权的 session/runner；若属于外部操作，停止按钮禁用或进入单独的确认流程。
2. 对受管进程发送 SIGTERM 或具备语义的优雅停止，等待 5s 可配置；需要时关闭**精确会话** `tmux kill-session -t dshweb`（不得 `tmux kill-server`），随后重新检查 tmux、端口、HTTP。
3. 因子进程可能脱离 tmux，若 3080 仍存在，则显示「残留进程/身份待确认」，按端口结束策略处理，**不得假称停止成功**。
4. 强制停止需要单独的危险操作确认；软件退出默认不停止已启动的 dsh。

**启动重复触发**：同一 service 的 start/stop/restart 使用 actor single-flight；重复点击返回当前 operation，不重复创建 tmux session。

### 2.5 端口清单与安全结束

- 默认只显示 **TCP LISTEN**，包括 `127.0.0.1`、`0.0.0.0`、`::1`、`::`；不是所有 TCP 连接，也不是 UDP。可筛选端口、PID、进程名、用户。
- 以 `lsof -nP -iTCP -sTCP:LISTEN -Fpcun` 为基础做结构化解析；具体字段兼容性需在目标 macOS 测试，失败可回退较保守方式。禁止解析对齐列作为唯一数据源。
- 尽可能用系统 API/`proc_pidpath`/`ps` 辅助显示进程路径、启动时间与用户；权限不足时显示 Unknown/部分可见，不宣称列表完整。
- IPv4 和 IPv6 同端口有多个 listener 时按 PID/FD 区分；同 PID 多个监听端口只结束一次；停止整进程前清楚展示所有受影响端口。
- 端口页中，PID 若属于已管理服务，首选 `Stop Service`，不直接发信号。
- 结束流程：**查询 -> 用户选定进程 -> 确认对话框展示 pid/path/owner/启动时间/ports -> 再次查询验证目标未变 -> SIGTERM -> 3~5s 等待 -> 再查询 -> 必要时独立确认 SIGKILL**。
- 当前用户无权终止的进程、系统关键进程、当前 DevPilot 进程、无可信身份指纹者，禁止直接 Kill；不自动 `sudo`、`osascript` 提权、关闭陌生端口或按端口批量杀进程。
- PID reuse 风险：信号发送前重新比对 PID + 进程启动时间 + 可执行路径 + UID + 端口归属；即使如此仍存在极小的检查与发送竞态，UI 需提示局限。
- 杀掉进程后端口仍可能被 launchd/父进程重启，明确显示 `Respawned`/`Still Listening`。

### 2.6 配置能力与扩展性

配置存放在 `~/Library/Application Support/MacDevPilot/config.yaml`；有 `schemaVersion`、全局设置、工具路径覆写、服务列表和 UI 布局。首期不从任意未知来源自动执行导入脚本。可导入/导出 YAML，但写入采用临时文件、验证、备份、原子替换；配置在文件系统外部被修改时可触发重新加载和冲突提示。

**配置作用域**：V1 单用户单机；所有本机绝对路径需可编辑，示例中的 `/Users/example/...` 不得作为编译常量或所有用户默认路径。

**服务适配抽象**：

```swift
protocol ServiceAdapter: Sendable {
    var kind: ServiceKind { get }
    func discover(context: ServiceContext) async throws -> [ServiceDefinition]
    func probe(service: ServiceDefinition, context: ServiceContext) async -> ProbeResult
    func supportedActions(for service: ServiceDefinition) -> Set<ServiceAction>
    func perform(_ action: ServiceAction,
                 on service: ServiceDefinition,
                 context: ServiceContext) async throws -> OperationResult
}
```

实现：`ColimaAdapter`、`TmuxProcessAdapter`，端口独立用 `PortInspector`；P1 加 `CommandServiceAdapter`。适配器只接受接口定义好的 `CommandSpec { executable, arguments, workingDirectory, environmentDelta, timeout, outputLimit }`，使用白名单变量解析；不接受 `eval`、任意字符串命令模板和任意本地代码自动执行。以后开放第三方扩展时需要额外的签名/信任机制（见安全模型）。

## 3. 用户体验与 Google Stitch 原型规范

### 3.1 信息架构

```text
macOS Menu Bar [DevPilot status icon]
  └── Compact Popover (360–400 × <=620pt)
      ├── Header: Logo / overall status / refresh / settings
      ├── Segmented: Services | Ports
      ├── Services
      │   ├── Colima group -> per-profile row -> actions/detail
      │   ├── dsh.web row -> actions/log/health/details
      │   └── Custom services (P1)
      ├── Ports: search/filter -> listener row -> detail -> confirmation
      └── Footer: last activity / Open Settings / Quit
Settings Window (680–820pt)
  ├── General: launch at login, refresh, theme
  ├── Services: edit, duplicate, disable, import/export
  ├── Tool Paths: auto-detect / explicit override / Test
  ├── Security: confirmation levels, trusted configs
  ├── Activity: operation history / recent errors
  └── About: version / diagnostics / licenses
```

### 3.2 页面设计列表

| 屏幕 | 主要元素 | 状态覆盖 |
|---|---|---|
| S01 Dashboard/Services | 服务分组、摘要、按钮 | all stopped / mixed / all running / refreshing |
| S02 Colima detail | profile、CPU、RAM、arch、runtime、操作记录 | stopped / running / starting / broken |
| S03 dsh detail | cwd、3080、tmux、HTTP、log tail、open browser | stopped / starting / healthy / unhealthy / conflict / external |
| S04 Ports | 搜索、列表、进程侧栏、复制、结束 | empty / loaded / permission-limited / multi-listener |
| S05 Kill confirmation | PID、owner、exe、所有监听端口、动作、危险等级 | SIGTERM / SIGKILL / stale-PID |
| S06 Settings | general、services、paths、safety、diagnostics | invalid config / tool missing |
| S07 Add/Edit Service | 类型、工作目录、执行文件、参数、变量、健康检查、验证 | valid/invalid/imported |

**Stitch 可交付**：所有状态的静态稿、交互点击流、颜色/字体/空间 token、组件尺寸及 `DESIGN.md`。若 Stitch 输出 Web HTML/CSS，仅作为视觉/行为参考；SwiftUI 使用相同语义组件重建。设计稿须包含至少一个 320–360pt 宽度的紧凑变体，以及白天/暗色各一套。

### 3.3 视觉 Token（初始建议）

- 风格：Mac 系统原生、柔和中性背景、磨砂感、11–14pt 文本、紧凑层次；与截图相似但不复制第三方品牌标识。
- Light：surface `#FAFAFC`, panel `#FFFFFF`, text `#1C2430`, muted `#697586`, border `#E6E8ED`, accent `#4F46E5`。
- Dark：surface `#11131A`, panel `#1B1E27`, text `#F2F4F8`, muted `#9DA6B5`, border `#303544`, accent `#818CF8`。
- Status：running `#16A34A`, warning `#D97706`, failure `#DC2626`, stopped `#94A3B8`, unknown `#64748B`；颜色旁必须有文案/SF Symbol。
- Radius：主卡 12pt、小按钮 8pt；Spacing：4/8/12/16/24pt；遵循系统 Dynamic Type/VoiceOver，目标按钮可用区建议 >=28pt，危险操作更大。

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

## 7. 验收测试矩阵及安全门禁

### 7.1 P0 阻断门禁

| Gate | 类别 | 必须通过的验证 | 失败处理 |
|---|---|---|---|
| G-01 | 编译 | Xcode build Debug/Release、Swift 6 strict concurrency，无阻断警告 | BLOCK |
| G-02 | 领域 | 状态机从 CLI/HTTP/port 独立证据决定状态；解析错误不是 Stopped | BLOCK |
| G-03 | 注入 | 工作路径空格/引号/Unicode/`; $(...)` 不会造成未授权命令执行 | BLOCK |
| G-04 | dsh | 3080 外部占用时不能启动、不能接管、不能 Kill | BLOCK |
| G-05 | tmux | 重复点击只一实例；外部同名 session 保留；绝不 `kill-server` | BLOCK |
| G-06 | 端口 | PID/UID/启动时间/路径变化时终止失败封闭；先 TERM 后强制确认 | BLOCK |
| G-07 | 权限 | 无权限进程不可结束；不提权、不使用 sudo | BLOCK |
| G-08 | 配置 | schema invalid、版本过新、配置丢失与热更新均有安全处理 | BLOCK |
| G-09 | 可靠性 | colima/tmux/pnpm 未安装；工作目录丢失；health 404/500/timeout；命令退出码非0 | BLOCK |
| G-10 | 生命周期 | Quit 默认不杀真实受管 dsh/Colima；重启不自动启动 | BLOCK |
| G-11 | UI | 主线程无同步外部进程，操作进行中状态正确、VoiceOver 标签存在 | BLOCK |
| G-12 | 证据 | 每个 Gate 含执行命令、时间、OS、版本、退出码、可复现证据 | BLOCK |

### 7.2 核心用例

| Case | 前提/动作 | 期望 |
|---|---|---|
| T-COL-01 | colima 未安装 | NotInstalled，不 crash |
| T-COL-02 | `colima list --json` 多 profiles | 各 profile 独立显示和操作 |
| T-COL-03 | 假冒返回不合法 JSON | Unknown + parse error，不显示 Stopped |
| T-COL-04 | start 返回 0，但实际 status 未运行 | 不显示 Running |
| T-DSH-01 | dsh directory / patch 不存在 | Start 被阻断并指明项目/补丁 |
| T-DSH-02 | tmux 存在，无端口 | Starting 在宽限期内；随后 Failed |
| T-DSH-03 | 3080 为陌生 PID 占用 | PortConflict，不自动释放 |
| T-DSH-04 | 会话名冲突但所有权未知 | 不覆盖，不停止 |
| T-DSH-05 | 同时点击 Start 10 次 | 最多 1 个受管 session 和 1 个 operation |
| T-DSH-06 | 端口可连，HTTP 500 | Unhealthy，不 Running |
| T-DSH-07 | Quit App | 原有 tmux 与 Colima 不受影响 |
| T-PORT-01 | IPv4 + IPv6 同端口 | 分别显示监听记录，按 PID 影响汇总 |
| T-PORT-02 | PID 被系统重复利用（模拟） | 复核身份失败 -> 不发送信号 |
| T-PORT-03 | kill TERM 后立即重启 | 展示 respawn，不假称端口释放 |
| T-PORT-04 | 进程是其他 UID / 系统关键对象 | 禁用 End，解释原因 |
| T-CONF-01 | 输入配置含恶意命令替换字符串 | 仅作参数文本，拒绝非法模板 |
| T-CONF-02 | 写入中断/无效 YAML | 最后可用配置完整保留 |
| T-UX-01 | 多屏+菜单栏右边缘/暗亮模式 | 不越界，按钮可达 |

### 7.3 测试分层与环境隔离

- Unit（大量，必须自动化）：domain status、config schema、tool discovery、path resolver、lsof parser、CommandPolicy、ProcessIdentity comparator、operation locking；全部通过注入 fake executor / fake clock / fake port inspector，无真实 side effects。
- Contract：每个 ServiceAdapter 的动作与状态契约；Colima 模拟 fixture；tmux session 格式 fixture；错码、超时、半有效结果。
- Integration：临时目录 + 测试专用 tmux socket（`tmux -L devpilot-it-<unique>`），可控测试 HTTP server 绑定动态端口；测试进程必须由测试创建并记录所有权；清理仅测试资源，不触碰生产/用户 dsh、Colima。
- UI：SwiftUI snapshot、重要路径 UI test、VoiceOver/键盘操作、Popover 显隐/焦点/暗色模式，包含错误/空数据和操作中状态。
- Manual on target Mac：Colima `list/status` 只读检查后取得授权才执行 start/stop；dsh 实际启动前保存已有服务状态，需显式确认用户允许；不能用用户真实 3080 进行破坏性自动测试。

### 7.4 性能与工程目标

| KPI | 基线目标 | 测量方法 |
|---|---:|---|
| Popover 首屏显示缓存 | p95 <250ms | XCUITest + os_signpost |
| 端口扫描（100 监听项） | p95 <2s | 性能 fixture / 实机 |
| 空闲平均 CPU | <2% | Instruments/Activity Monitor，记录硬件 |
| 稳态驻留内存 | <120MB | 10min 空闲样本 |
| 端口终止误杀 | 0 | 所有负向用例 |
| 日志占用 | 单操作有界 1MB UI 片段；磁盘日志轮转配置 | 压力测试 |
| 重启配置恢复 | 100% 通过 | 恢复测试 |

指标是**设计验收目标**，非未实测的事实承诺。不得以没有 Mac 实机的 Linux 模拟结果宣称 macOS 终局验收通过。

## 8. 审计与追溯交付物

`baseline.md` 环境快照；`PRD.md`；`SDD.md`；`DESIGN.md`；`ADR-001-native-swift.md` / `ADR-002-process-ownership.md`；`devpilot.example.yaml`；`TRACEABILITY.md`（需求→代码→测试→证据）；`SECURITY.md`；`ACCEPTANCE.md`（逐项 PASS/FAIL/BLOCKED）；CI 日志、最小操作演示 GIF/录屏和构建产物。

所有未知事实必须写「待确认」：3080 是否始终为 dsh 端口、`pnpm dev:web` CLI 参数是否正确、补丁是否真实存在、系统当前 Colima profile、是否允许停止现有 dsh、macOS/Xcode 版本、Sandbox/签名许可等。禁止凭空编造“已验证”。

## 9. 关键风险与优先缓解

| 风险 | 严重度 | 防线 |
|---|---|---|
| 误杀其他用户/其他服务进程 | P0 | ProcessIdentity 二次核验、只当前 UID、危险二次确认 |
| tmux 被外部手工使用 | P0 | 所有权记录 + 实时指纹、同名冲突阻断 |
| Shell 引号/变量展开错误 | P0 | argv 数组、绝对路径、Runner；测试包含空格/特殊字符 |
| 端口监听 ≠ dsh 健康 | P0 | session + PID + port + HTTP 四证据 |
| GUI PATH 缺少 Homebrew/pnpm | P0 | ToolLocator + 用户覆写 + 开始前 doctor |
| 异步 stop/start 竞态 | P0 | actor 单飞、操作 ID、主动复探 |
| 配置可被植入恶意命令 | P0 | 禁止静默自动执行、受控模板、显式授权与可见日志 |
| 代码签名/分发 | P1 | 内部本机先验证，外部分发签名公证 |
| 资源过度轮询 | P1 | 按可见性暂停/自适应调度 |

## 10. 后续路线

- **MVP 1**：原生菜单栏 + Colima profiles + dsh + port inspection + 安全终止 + 配置/UI + P0 门禁。
- **MVP 1.1**：通用命令服务模板、可编辑多服务、保存常用端口、启动依赖与个人场景编排。
- **MVP 2**：Docker Compose、Redis/Postgres、本地 API、代理服务、AI coding sessions（Cursor/Claude Code/Codex 等）适配；不向 AI 直接暴露无限制 `exec`。
- **MVP 3**：可选本地受控 CLI / JSON-RPC 接口，为 Codex/Trellis 提供**带审计与显式授权**的查询/动作能力；默认只读、动作白名单和风险分级。

## 11. 可核验资料

- Apple MenuBarExtra: https://developer.apple.com/documentation/swiftui/menubarextra
- Apple NSPopover: https://developer.apple.com/documentation/appkit/nspopover
- Apple Process arguments: https://developer.apple.com/documentation/foundation/process/arguments
- Apple SMAppService: https://developer.apple.com/documentation/servicemanagement/smappservice
- Apple Distribution: https://help.apple.com/xcode/mac/current/en.lproj/dev033e997ca.html
- Colima profiles: https://colima.run/docs/profiles/
- Colima commands: https://colima.run/docs/commands/
- tmux manual: https://libtmux.org/en/tmux/latest/manual/
- ColimaBar (MIT): https://github.com/tdi/colimabar
- SwiftBar: https://swiftbar.github.io/SwiftBar/
- xbar (MIT): https://github.com/matryer/xbar
- Google Stitch 2026 DESIGN.md: https://blog.google/innovation-and-ai/models-and-research/google-labs/stitch-design-md/
