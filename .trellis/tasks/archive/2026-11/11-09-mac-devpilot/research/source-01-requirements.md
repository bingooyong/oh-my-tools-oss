> 来源：`docs/mac-devpilot/Mac-DevPilot-PRD-SDD-V1.0.md`
> SHA-256：`6dfd8fb1c843cc443e46254c49e0980d03d5d2c276233ca1735fd65b6cf24744`
> 2026-11-09 逐字分段引用，除本来源说明外未改写；源文件是权威。
> 用于避免 Trellis 32768-byte 单文件上下文截断；原文更新后须重新生成全部三段。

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
