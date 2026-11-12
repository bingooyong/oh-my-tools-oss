# Oh My Tools / DevPilot — 本地监听端口管理模块 PRD + SDD V1.0

> 日期：2026-11-10  
> 项目：https://github.com/bingooyong/oh-my-tools  
> 状态：规划草案；仓库远程访问返回 404，**未完成源码审计**。实现前须在本地仓库核验实际架构，禁止根据本文假设直接覆盖现有模块。

## 1. 背景和目标

当前菜单栏 DevPilot 已展示 Colima 与 dsh 服务，dshweb 监听 localhost:3080，且区分 tmux 会话、端口监听、HTTP 探测（截图显示 HTTP 401，代表应用有响应但未通过认证，不等同于服务不可用）。下一阶段引入 Ports 模块，集中发现、检索、定位和安全停止 macOS 本地监听端口对应进程；与已有服务卡片共享状态，不创建第二套状态真相。

**一期范围**：TCP LISTEN 端口清单、搜索过滤、进程详情、归属识别、受控终止、手动刷新/自动刷新、配置持久化、事件日志、服务联动、测试门禁。**非一期**：UDP 全量监控、抓包、网络防火墙、跨主机端口扫描、root 常驻守护进程、自动关闭未知端口、对 Docker 容器直接操作。Docker/Colima 端口映射作为二期适配器。

## 2. 用户故事与验收标准

| ID | 用户故事 | 优先级 | 验收条件 |
|---|---|---|---|
| PORT-01 | 查看本机所有可见 TCP 监听端口 | P0 | 显示地址、端口、PID、进程名、协议族；不将 ESTABLISHED 当监听 |
| PORT-02 | 快速查找 3080 等端口 | P0 | 搜索端口、PID、进程名；300ms 内完成本地结果过滤 |
| PORT-03 | 识别端口属于哪个工程 | P0 | 按需读取进程命令行、cwd；权限不足显示未知而非猜测 |
| PORT-04 | 停止自己启动的开发进程 | P0 | 先复核身份、弹出确认、SIGTERM、等待、再次确认监听消失 |
| PORT-05 | 识别 dsh 等已管理服务 | P0 | 标记“DevPilot 管理”；点击停止调用已有 ServiceAdapter.stop，不直接杀监听 PID |
| PORT-06 | 避免误杀系统/他人进程 | P0 | 默认只读；受保护进程不可终止；非当前用户进程不可终止 |
| PORT-07 | 发现端口冲突 | P0 | 启动 dsh 前检查目标端口；外部占用时给出进程详情和明确操作选择 |
| PORT-08 | 自动刷新 | P1 | 默认菜单打开刷新；展开期间每 10 秒刷新，可配置；防重入 |
| PORT-09 | 收藏常用端口 | P1 | 支持收藏、排序及状态变化提示；不把未监听误报为故障 |
| PORT-10 | 审计终止操作 | P0 | 记录时间、端口、PID、进程身份摘要、执行动作、结果、失败原因；敏感命令行脱敏 |
| PORT-11 | 端口多监听者场景 | P0 | IPv4/IPv6 同 PID 去重展示但保留 socket 明细；不同 PID 不合并 |
| PORT-12 | 权限不足/扫描失败 | P0 | 明确标识扫描不完整、权限受限、命令超时；不能显示“无端口” |

## 3. 信息架构与 UI

### 3.1 菜单栏弹窗

保留当前顶部 `DevPilot` 标题、设置入口和服务卡片。增加顶部或服务卡片下方分段入口：`服务 | 端口`。建议初期采用**双 Tab**，避免在小尺寸菜单栏窗口中堆积长列表。

端口页：

```text
┌──────────────────────────────────────┐
│ DevPilot                         ⚙  │
│ [ 服务 ] [ 端口 ]                    │
│ 🔍 搜索端口 / 进程 / PID             │
│ 监听 18   已管理 2   外部 16    ↻    │
│ [全部] [我的进程] [已管理] [收藏]    │
│──────────────────────────────────────│
│ ● 3080  dshweb             已管理    │
│   node · PID 12345 · 127.0.0.1      │
│   [详情]                 [停止服务]  │
│──────────────────────────────────────│
│ ● 5432  postgres           外部服务  │
│   postgres · PID 23456 · localhost   │
│   [详情]                  [结束…]    │
│──────────────────────────────────────│
│ ● 5000  ControlCenter      系统保护  │
│   [详情]                    [不可结束]│
│──────────────────────────────────────│
│ 上次扫描 18:08 · 部分进程不可见       │
└──────────────────────────────────────┘
```

每行必须区分：端口号、监听地址（loopback / all interfaces / specific address）、进程名、PID、归属徽标和操作。列表采用懒加载，详情按需取进程元数据，避免每次刷新逐 PID 调用 `ps`/`lsof`。

### 3.2 详情弹层

字段：端口、TCP、IPv4/IPv6、监听地址、PID、PPID、用户、可执行文件路径、工作目录、启动参数（默认折叠并脱敏）、进程启动时间/身份指纹、所属服务、当前状态、最近扫描时间、风险提示。操作：复制端口、复制 PID、打开项目目录（可访问时）、打开本机 URL（仅适合 HTTP 服务并明确协议）、停止服务/结束进程。绝不把 HTTP 401 显示为“未监听”。

### 3.3 停止确认

显示精确目标：`PID 12345 / node / 127.0.0.1:3080`，所属项目和影响范围；提示“该 PID 可能同时监听多个端口”。按钮 `取消`、`正常结束`。正常结束失败后才展示单独的 `强制结束` 二次确认。停止管理服务时展示 `停止 dsh 服务`，优先调用服务适配器。

### 3.4 Google Stitch 设计约束

输入现有截图作为唯一视觉参考：保持浅灰背景、轻量卡片、紧凑行高、圆角、克制的绿色状态点和灰色操作按钮。输出菜单栏 360–420pt 宽的端口页、详情页、确认弹窗、空状态、扫描失败状态、深色模式。**Stitch 只负责原型和设计令牌，不以生成的 HTML 作为最终 macOS UI**。输出 `DESIGN.md`，SwiftUI 逐项映射。

## 4. 领域模型

```swift
enum PortProtocol: String, Codable { case tcp }
enum AddressFamily: String, Codable { case ipv4, ipv6 }
enum OwnershipKind: String, Codable {
    case managedService, currentUser, otherUser, systemProtected, unknown
}
struct ListenerID: Hashable {
    let pid: Int32
    let localAddress: String
    let port: UInt16
    let family: AddressFamily
    let proto: PortProtocol
}
struct ProcessIdentity: Hashable {
    let pid: Int32
    let startTime: Date?
    let executablePath: String?
    let ownerUID: UInt32?
}
struct ListeningSocket: Identifiable {
    let id: ListenerID
    let process: ProcessIdentity
    let processName: String
    let owner: OwnershipKind
    let managedServiceID: String?
}
enum ScanStatus { case idle, loading, ready, partial(String), failed(String) }
enum TerminationOutcome { case stopped, alreadyExited, identityChanged, permissionDenied, timedOut, stillListening, failed(String) }
```

`ProcessIdentity` 不是仅靠 PID 的安全令牌。实施时须选用 macOS 可可靠取得的进程启动时间与可执行文件/UID 等组合，并在信号发送前复核。若身份信息不可可靠取得，默认禁止破坏性操作。跨扫描批次不能仅以 PID 判断为同一进程。

## 5. SDD：模块边界

```text
SwiftUI PortsView / PortDetailsView / TerminationDialog
                  ↓
PortsViewModel (MainActor, immutable snapshot)
                  ↓
PortInventoryService ── ManagedServiceResolver
      │                       │
      ├─ ListenerScanner      └─ existing ServiceRegistry/Adapters
      ├─ ProcessInspector
      ├─ ProcessTerminator
      ├─ PortConflictChecker
      └─ PortEventLogger
                  ↓
RestrictedProcessExecutor (absolute path + argv + timeout + output cap)
                  ↓
/usr/sbin/lsof, /bin/ps, macOS process APIs, signal APIs
```

必须优先复用仓库已有 ProcessExecutor、ServiceRegistry、定时轮询和配置层。若已有等效接口，只新增实现和扩展，不重复造轮子。模块用 protocol 注入，便于使用 fixture 与 fake process scanner 做无破坏测试。

### 5.1 扫描器

首选 macOS 自带 `lsof`，执行：

```bash
/usr/sbin/lsof -nP +c 0 -iTCP -sTCP:LISTEN -FpcLn
```

`-F` 机器可读字段，解析 `p` PID、`c` 命令、`L` 用户、`n` socket 名称；注意 `-F` 记录层级、重复 PID、IPv6 方括号、通配符地址、进程名中的特殊字符、缺失字段。针对所有进程可见性不作保证。实现必须基于 macOS 实机输出 fixture 验证字段含义，不能仅靠正则切分文本表格。若需更准确 socket family/UID 信息，补充使用 `lsof` 的其他字段或系统 API。进程 cwd 可用 `lsof -a -p PID -d cwd -Fn` 按需读取，命令行用 `ps -p PID -o ...` 按需读取。所有命令采用 `Process` + `executableURL` + `arguments`，禁用 `sh -c`、`eval`、拼接 shell 命令。

扫描超时建议 3 秒（可配置），输出大小上限 2 MB；菜单打开立即扫描，窗口可见时默认 10 秒一次，隐藏时停止高频扫描；单飞控制，旧请求结果不能覆盖新请求。退出/窗口关闭取消子任务。

### 5.2 归属与联动

优先匹配现有服务适配器暴露的服务 ID、受控进程身份、tmux session、配置端口。**端口号相同不等于服务归属相同**：dsh 配置 3080 但由其他 node 进程占用时必须标记“端口冲突”，不能显示“dsh 运行”。tmux 存在、端口监听、HTTP 401 是不同维度。HTTP 401 表示目标 HTTP 端点返回认证挑战/拒绝，不等于网络或进程故障；健康语义按服务配置判定。

Docker/Colima 发布端口在宿主机上可能由代理进程持有；一期标记“可能是容器代理”，不能直接将该 PID 当成容器服务并 kill。二期接入 Docker CLI/Colima Adapter 做 `host port → container → service` 关联，优先通过容器管理器停止。

### 5.3 安全终止状态机

`selected → revalidate → policyCheck → userConfirm → SIGTERM → wait/re-scan → stopped | stillRunning → optionalSecondConfirm → SIGKILL → verify`

- `revalidate`：重新读取 socket 和进程身份，验证 PID、UID、启动时间、可执行文件等，失败则拒绝。
- `policyCheck`：不允许终止 PID 1、本应用、自身祖先进程、系统关键进程、其他用户进程、身份不完整或未知归属进程；保护策略默认拒绝，允许扩展不可变保护名单。
- 管理服务：只走现有 ServiceAdapter.stop，除非适配器显式声明 fallback 策略。
- 普通进程：明确确认后发送 SIGTERM，默认最多等待 5 秒；未退出且身份未变化才允许二次确认 SIGKILL。
- 不允许 `kill -9 $(lsof ...)`、`pkill -f`、按端口直接批量杀所有 PID。
- 一个 PID 监听多个端口时提示所有受影响端口。多个 PID 监听同一端口时，必须明确选择目标 PID，不能默认全杀。
- `kill` 成功不代表端口释放，必须重新扫描。若守护进程自动重启，应提示“已重启/仍被占用”，不能报告成功释放。
- TOCTOU：PID 复用在检查与发信号之间仍可能发生；优先使用平台提供的更强进程身份/句柄机制。若无法证明目标身份连续性，默认不执行强制结束；测试必须覆盖竞态。

### 5.4 配置

优先扩展仓库现有配置格式与 schema，不擅自迁移。建议逻辑结构：

```yaml
ports:
  enabled: true
  refreshOnOpen: true
  refreshIntervalSeconds: 10
  scanTimeoutSeconds: 3
  showSystemProcesses: true
  showIPv6: true
  showLoopback: true
  enableTermination: true
  allowForceKill: false
  favorites: [3080, 3000, 5432]
  protectedPorts: [] # 仅提示策略，不能替代按进程身份保护
  filters:
    default: all
    showManagedFirst: true
```

配置迁移应有版本号、默认值、无效配置回退及原配置备份。UI 中收藏端口不等于自动托管对应进程。

### 5.5 审计和隐私

本地结构化日志：`timestamp, action, port, pid, identityDigest, managedServiceID, outcome, reason, durationMs`。不存储完整环境变量、令牌、API Key、未经脱敏的命令行；日志保留期和最大体积可配置。默认不上传任何遥测。

## 6. 接口契约

```swift
protocol ListenerScanning {
    func scan() async throws -> [ListeningSocket]
}
protocol ProcessInspecting {
    func inspect(pid: Int32) async throws -> ProcessDetails
}
protocol ManagedServiceResolving {
    func resolve(_ socket: ListeningSocket) async -> ManagedServiceMatch?
}
protocol PortConflictChecking {
    func check(port: UInt16, address: String?) async -> PortConflictResult
}
protocol SafeProcessTerminating {
    func requestTermination(_ target: ProcessIdentity, socket: ListenerID) async -> TerminationPlan
    func terminate(_ plan: TerminationPlan, confirmation: UserConfirmation) async -> TerminationOutcome
}
```

`TerminationPlan` 应包含重新校验时的身份指纹、受影响端口列表、风险等级、是否托管及用户可理解的操作说明。UI 不直接调用 `kill`。

## 7. 测试策略与 P0 门禁

| 门禁 | 验证场景 | 通过条件 |
|---|---|---|
| G01 | TCP LISTEN 与 ESTABLISHED 混合 | 仅列出监听者 |
| G02 | IPv4/IPv6 双栈、同 PID 多 FD | 正确归并展示并保留 socket 明细 |
| G03 | 同端口多 PID | 分别展示，不能误合并/批量终止 |
| G04 | 端口 3080 被外部进程占用 | dsh 标记冲突，不误判为已运行 |
| G05 | lsof 无权限、超时、输出损坏 | 显示 partial/failed，不显示空闲 |
| G06 | PID 退出后被复用 | 拒绝终止身份变化进程 |
| G07 | 受保护进程/其他用户 | 无法终止、无提权路径 |
| G08 | 终止受控 dsh | 通过 ServiceAdapter.stop，检查 tmux 与端口状态 |
| G09 | SIGTERM 无效 | 不自动 SIGKILL，二次确认才执行 |
| G10 | 进程被 launchd/pm2 重启 | 显示仍占用，不误报成功 |
| G11 | 退出菜单/快速切 Tab | 无悬挂刷新、旧结果覆盖、UI 阻塞 |
| G12 | 配置损坏/旧版配置 | 兼容迁移或安全回退 |
| G13 | 命令注入/路径特殊字符 | 全部参数数组传递，零 shell 拼接 |
| G14 | 进程命令行含敏感 token | UI/日志默认脱敏 |
| G15 | 真实 Mac 集成测试 | 使用自己启动的临时 localhost 监听进程，测试后完全清理 |
| G16 | UI 验收 | 浅色/深色、键盘、VoiceOver、空状态、长列表、长进程名可用 |

自动化单测不得终止真实系统进程。集成测试只能管理测试自身创建的子进程，记录 PID 和启动时间并在 teardown 清理。性能目标：缓存列表过滤 <300ms；菜单交互主线程不阻塞；扫描超时后恢复；测试环境扫描 95 分位耗时目标 <2s（仅为验收目标，需实测，不作平台承诺）。

## 8. Trellis / SDD 实施任务 DAG

- **PORT-00 现状审计（必须先完成）**：检查项目语言/目标版本、目录、已有 ServiceRegistry/Adapter、ProcessExecutor、配置、轮询、测试、CI；输出证据和复用决策，不修改代码。
- **PORT-01 需求基线与 ADR**：确认 Ports Tab、状态定义、终止边界、扫描方案、服务联动。
- **PORT-02 数据模型与解析器**：ListenerID、ProcessIdentity、lsof parser、fixture 单测。
- **PORT-03 扫描与缓存**：async scanner、超时、取消、错误态、刷新协调器。
- **PORT-04 进程详情**：按需查询 ps/cwd、脱敏、权限受限展示。
- **PORT-05 服务归属**：dsh/Colima 与 Ports 共享 ServiceRegistry；冲突检测。
- **PORT-06 安全终止**：策略引擎、确认流程、信号、重新验证、日志。
- **PORT-07 SwiftUI 页面**：Stitch 设计对齐，列表、搜索、详情、确认、空状态。
- **PORT-08 配置与迁移**：刷新间隔、收藏、保护策略、持久化。
- **PORT-09 测试与对抗验收**：16 项门禁、真实 Mac 临时服务、无破坏回归。
- **PORT-10 发布**：打包、签名/公证策略按现有工程、版本说明、操作手册。

依赖：PORT-00 → PORT-01 → PORT-02 → PORT-03；PORT-03 后 PORT-04/05/07 可并行；PORT-05 → PORT-06；PORT-06/07/08 → PORT-09 → PORT-10。

## 9. 可直接交给 Codex / Trellis 的执行提示词

```text
你是资深 macOS Swift/SwiftUI 工程架构师与安全审计工程师。
仓库：当前本地工作区 oh-my-tools。任务：在现有 DevPilot 菜单栏应用中增量开发本地监听端口管理模块。

第一步只读审计仓库：输出真实目录、构建方式、macOS deployment target、已有服务管理、进程执行、配置、测试、UI 结构与复用建议。不要假设仓库已经采用某个具体类名。
第二步以《Oh My Tools / DevPilot — 本地监听端口管理模块 PRD + SDD V1.0》为需求基线，建立 Trellis 任务 DAG、ADR、接口契约、测试矩阵。
第三步按 PORT-02 至 PORT-10 分阶段实现。优先复用既有代码，不重写 Colima/dsh；保持现有菜单栏外观和交互。

硬约束：禁止 shell 拼接；禁止自动提权；禁止按端口批量 kill；系统进程默认保护；PID 身份变化拒绝终止；终止后必须复核监听；服务归属不能仅凭端口号；错误/权限受限不能伪装成空结果；单测禁止杀真实进程；真实集成测试只能操作自己创建的临时服务。

每阶段提交：代码变更清单、单元测试、负向测试、执行命令、真实输出摘要、未解决风险。不得凭口头声称 PASS。最终执行构建、测试、静态检查、16 项 P0 门禁；任何阻断项未通过则结论 FAIL，并列出可复现证据。
```

## 10. 迭代路线

**MVP（第一阶段）**：监听列表、搜索、详情、已管理服务联动、SIGTERM 安全结束、扫描错误态、核心门禁。  
**V1.1**：收藏、筛选、风险提示、可配置刷新、日志和体验优化。  
**V1.2**：Docker/Colima 发布端口映射与容器归属、项目视图、启动前端口冲突诊断。  
**V2**：可选 UDP、历史变化趋势、端口占用通知、可插拔发现后端。所有自动化破坏操作仍须显式授权。

## 11. 参考资料

- 仓库：https://github.com/bingooyong/oh-my-tools （访问时返回 404，待本地核验）
- macOS lsof 使用说明：https://www.macpeekapp.com/blog/lsof-mac-find-process-by-port/
- macOS 端口和进程：https://www.port-monitor.app/guides/kill-process-on-port-mac
