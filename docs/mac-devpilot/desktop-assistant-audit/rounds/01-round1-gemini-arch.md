# Round 1 — 系统与 Swift 6 架构审计报告（`ARCH-*`）

> **审计元数据**
> - **审计角色**：Systems & Swift 6 Architecture Auditor（Architect & Feasibility Critic）
> - **审计日期**：2026-12-06
> - **目标文档**：[DESKTOP-ASSISTANT-LOCAL-BOT-PLAN.md](file:///Users/example/orca/workspaces/oh-my-tools/langouste/docs/mac-devpilot/DESKTOP-ASSISTANT-LOCAL-BOT-PLAN.md)（基线提交 `c6a3060`）
> - **核心核验基准**：[00-repo-baseline-snapshot.md](file:///Users/example/orca/workspaces/oh-my-tools/langouste/docs/mac-devpilot/desktop-assistant-audit/rounds/00-repo-baseline-snapshot.md)、[RESOURCE-ACCEPTANCE.md](file:///Users/example/orca/workspaces/oh-my-tools/langouste/docs/oh-my-tools-v2/RESOURCE-ACCEPTANCE.md)、[CPU-20261120/README.md](file:///Users/example/orca/workspaces/oh-my-tools/langouste/apps/mac-devpilot/docs/evidence/CPU-20261120/README.md)、[clipboard.md](file:///Users/example/orca/workspaces/oh-my-tools/langouste/.trellis/spec/mac-devpilot/native/clipboard.md) 及 `apps/mac-devpilot` 全量源码。
> - **口径声明**：全文所有数值与前提严格标注 `[实测基线]`、`[统计推导/工程估算]` 或 `[待业务与合规签署]`；全程未触碰任何业务代码、本机密钥文件、运行时目录或 `/Applications/MacDevPilot.app`。
> - **审计汇总**：共识别 **12 项** 架构与可行性缺陷（`High: 7` / `Med: 4` / `Low: 1`），**总分：91 分**。

---

## 1. 架构与可行性缺陷报告（`ARCH-001` .. `ARCH-012`）

### 1.1 机读缺陷清单（JSON）

```json
[
  {
    "id": "ARCH-001",
    "severity": "High",
    "score": 10,
    "target_section": "§4.4 Core Swift 6 协议草图与 StreamingAgentTransport",
    "evidence_file_line": "docs/mac-devpilot/DESKTOP-ASSISTANT-LOCAL-BOT-PLAN.md:387-402; apps/mac-devpilot/MacDevPilot.xcodeproj/project.pbxproj:114-121; apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ProcessExecutor.swift:65-169,441-513",
    "summary": "BotBackendAdapter 返回非 Sendable 的 AsyncThrowingStream 无法通过 Swift 6 严格并发编译；默认 .unbounded 缓冲违反 R-05 背压门禁；在 actor 内封装 DispatchIO/FileHandle/Process 存在协作线程池阻塞与 NDJSON 分块乱序风险。",
    "impact": "在项目硬约束 SWIFT_VERSION=6.0 + SWIFT_STRICT_CONCURRENCY=complete + SWIFT_TREAT_WARNINGS_AS_ERRORS=YES 下无法编译；运行期高吞吐流式日志将引发无界内存增长（OOM）或跨 Task 帧乱序解析失败。",
    "patch_direction": "将流构造权反转给调用方或使用 sending + 有界 bufferingPolicy(.bufferingNewest(256))；参照 ProcessExecutor 的 StreamDrainer 模式，用 NSLock + 专用串行 DispatchQueue 在 GCD 层完成 NDJSON 切行与 4 MiB 限长，再向 Sendable Continuation 投递完整帧，绝不在 actor 中执行阻塞 POSIX/Process 调用。"
  },
  {
    "id": "ARCH-002",
    "severity": "High",
    "score": 10,
    "target_section": "§4.4 专题约束 2 — SameUserHookSocketServer",
    "evidence_file_line": "docs/mac-devpilot/DESKTOP-ASSISTANT-LOCAL-BOT-PLAN.md:405; apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ManagedRunnerTransport.swift:15,27-38,158-220; apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ClipboardDiskStorage.swift:700,777",
    "summary": "在多线程 App 进程内调用进程全局且非线程安全的 umask(0o177) 存在并发破坏同进程其他存储模块文件/目录权限的竞态；SO_RCVTIMEO=2s 阻塞读在 actor 上会饿死 Swift 协作线程池；未校验 macOS sockaddr_un.sun_path 104 字节硬上限。",
    "impact": "并发执行 ConfigRepository/ClipboardDiskStorage/OperationJournal 的 mkdir(0o700) 时会被 umask(0o177) 掩码成 0o600，导致目录不可遍历并触发 .unsafeStorage 全局故障；突发多 Agent Hook 将阻塞协作线程；长用户名路径下 bind() 失败。",
    "patch_direction": "完全移除 umask() 调用，复刻 ManagedSocketListener 的 0700 私有父目录 + O_DIRECTORY fd + unlinkat + bind + chmod(0o600) 模式；将 UDS 路径固定在短路径 /private/tmp/dp-<uid>-hooks/s（< 40B，远低于 104B）；改用 O_NONBLOCK + DispatchSource.makeReadSource 挂载专用串行 DispatchQueue 零轮询处理 accept/read。"
  },
  {
    "id": "ARCH-003",
    "severity": "High",
    "score": 10,
    "target_section": "§1.2(A6) / §2.1(域1) / §5.2-5.3 / OD-1 (QuickCommandPanel 复用 ClipboardHistoryPanel)",
    "evidence_file_line": "apps/mac-devpilot/Apps/MacDevPilot/MacDevPilotApp.swift:184-207; apps/mac-devpilot/Apps/MacDevPilot/ClipboardPanel.swift:66-127,161-219,263-279; apps/mac-devpilot/Apps/MacDevPilot/ServiceMenuView.swift:63-80,95-102",
    "summary": "ClipboardHistoryPanel 与 QuickCommandPanel 在抢占总线、失焦销毁、键位劫持与布局尺寸上存在四重直接冲突：CombineLatest4 会在面板内发起 /svc /port 停机或 @bot 提案卡确认时立即自毁关闭面板；hidesOnDeactivate+windowDidResignKey 会摧毁进行中的 @bot 流式会话；⌘C/↩/Tab 劫持与单行 NSTextField 阻断文本复制、多行提问及含 /svc 等前缀的剪贴板搜索。",
    "impact": "在统一面板中触发服务停机、端口终止或修复提案卡时，面板瞬间关闭且原确认遮罩宿主（MenuBarExtra）处于隐藏态，导致用户无法完成确认；切窗核对 PID 时 @bot 回答与 L2 脱敏预览全部丢失；剪贴板无前缀搜索出现功能退化。",
    "patch_direction": "将 CombineLatest4 改为按 confirmationOwner 隔离的抢占策略（外部遮罩与 Smart Break 仍强制关窗，但面板自有 owner 发起的确认由面板内嵌 Overlay 承接）；按 panelMode 切换 hidesOnDeactivate 与键位分发表；仅当首字符后键入空格或按显式模式 Chip 才切入指令模式，保留纯文本搜索与 ⌘C 选区复制。"
  },
  {
    "id": "ARCH-004",
    "severity": "High",
    "score": 10,
    "target_section": "§1.1 / §5.2-5.3 / §6.1 (Phase 1 ≤ +15 MiB RSS 门禁与剪贴板图片内存)",
    "evidence_file_line": "docs/mac-devpilot/DESKTOP-ASSISTANT-LOCAL-BOT-PLAN.md:22,50,447,465,474; docs/oh-my-tools-v2/RESOURCE-ACCEPTANCE.md:7,23; apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ClipboardHistoryRepository.swift:171-183; apps/mac-devpilot/Apps/MacDevPilot/ClipboardPanel.swift:14,297-343",
    "summary": "Phase 1 门禁以剪贴板未开启时的 37.73 MiB 旧基线要求关闭 HUD 后 RSS 增幅 ≤ +15 MiB，却将剪贴板全量图片内存常驻（最高 64 MiB PNG + 8 MiB 文本 = 72 MiB，开窗期叠加 16 张全尺寸解码 NSImage 可达 150–320+ MiB）仅列为“评估项”，且未按 RESOURCE-ACCEPTANCE.md 区分 RSS 与 physical footprint。",
    "impact": "用户开启剪贴板图片历史并截屏 20–50 张后，仅现有剪贴板模块即突破 +15 MiB 预算 2–4 倍，Phase 1 资源门禁在合入任何 Bot 代码前已在数学上不可能通过。",
    "patch_direction": "将“磁盘模式下原图按选中行从 SQLite 懒加载（内存仅驻留元数据 + ≤2 MiB 64px 缩略图）”由 Phase 0“评估”升级为 Phase 0 硬前置交付，并按 (clipboard=off) 与 (clipboard=on, 50张图) 双配置分别冻结 RSS 与 phys_footprint 预算。"
  },
  {
    "id": "ARCH-005",
    "severity": "High",
    "score": 10,
    "target_section": "§1.2(A4) / §3.2 / §5.1-5.2 (PrivateSQLiteStore 复用 ClipboardDiskStorage 支撑 FTS5)",
    "evidence_file_line": "docs/mac-devpilot/DESKTOP-ASSISTANT-LOCAL-BOT-PLAN.md:64,189,420; apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ClipboardDiskStorage.swift:20-45,93-122,214-273,560-598,739",
    "summary": "ClipboardDiskStorage 的五项硬设计（排他 flock(LOCK_EX|LOCK_NB)、DELETE 日志模式硬拒 -wal/-shm、STRICT 单表字符串精确校验 validateSchema()、trusted_schema=OFF 叠加默认 unicode61 无中文分词、全表 readEntries() 内存快照）与 Bot FTS5 长历史、分页检索及多进程读需求根本不兼容。",
    "impact": "强行将 FTS5 与多读/写塞入同一套 PrivateSQLiteStore 会直接触发 .unsupportedSchema / .unsafeStorage；外部 MCP/CLI 进程因 flock 排他锁无法打开库；中文检索召回率极低且大历史表破坏内存预算。",
    "patch_direction": "仅抽取底层安全文件/连接原语（PrivateDirectory + SQLiteConnection），上层显式拆分为双存储配置：Profile A（ClipboardSingleOwnerStore：维持 DELETE + flock + STRICT + 懒加载 BLOB）与 Profile B（BotMemoryFTSStore：WAL + busy_timeout + 显式 schema manifest 校验 + fts5(tokenize='trigram') + 游标分页 + 独立串行 IO 队列）。"
  },
  {
    "id": "ARCH-006",
    "severity": "High",
    "score": 10,
    "target_section": "§1.2(A1/A2) / §4.3 / §4.4 (ProcessExecutor / CommandPolicy / DevPilotRunner / ManagedTmuxController 集成)",
    "evidence_file_line": "apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/CommandPolicy.swift:12-23,46,81-164; apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ToolLocator.swift:93-101; apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ManagedRunnerTransport.swift:250-293; apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ManagedTmuxController.swift:158-174,256-276; apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ConfigurationValidation.swift:5,80-89,120-125; apps/mac-devpilot/Apps/MacDevPilot/Info.plist:25-35",
    "summary": "现有执行底座存在四重硬耦合：(1) CommandPolicy 仅允许原生二进制或 node shebang，硬拒一切 Python/Shell 脚本（阻断 Hermes、mlx_lm.server 与 Precheck/Skill）；(2) ToolLocator 解析符号链接并用真实路径覆写 execve argv[0]，破坏 Python venv pyvenv.cfg 识别；(3) DevPilotRunner/ManagedTmuxController 绑定 Schema v1 tmuxProcess 且强制 HTTP HEAD 健康检查与日志文件重定向，无法承载无端口 Daemon 或 stdio ACP；(4) ProcessExecutor 拒绝含 ${ 的 argv 且无 stdin 支持，Homebrew 升级二进制后静态 ExecutableIdentity 缓存失效。",
    "impact": "规划 §4.3 宣称的“用 Schema v1 tmuxProcess 直接托管 Hermes / MLX-LM”和“用 ProcessExecutor 跑 Precheck 脚本与 CLI”在当前代码上必然触发 .invalidExecutable / ModuleNotFoundError / .healthTimedOut / .executableNotAllowed。",
    "patch_direction": "在 WP1 ADR 中明确：(a) CommandPolicy 为显式信任的本地运行时引入可配置 interpreter 白名单（含 venv python3 且保留 requested argv[0]）；(b) Schema v1.1/v2 为 tmuxProcess 增加可选 livenessOnly 健康检查类型与 [::1] ATS 豁免；(c) Tier 1B/1A 独立使用 StreamingAgentTransport（支持 stdin pipe 与按需刷新 ExecutableIdentity），不复用 DevPilotRunner 的日志文件重定向路径。"
  },
  {
    "id": "ARCH-007",
    "severity": "High",
    "score": 10,
    "target_section": "§5.1-5.2 (WP12 最小只读 stdio MCP Server 前移至 Phase 1)",
    "evidence_file_line": "docs/mac-devpilot/DESKTOP-ASSISTANT-LOCAL-BOT-PLAN.md:421,448; apps/mac-devpilot/Apps/MacDevPilot/SmartBreakDetectors.swift:99-192; apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ServiceCatalogModel.swift:14; apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ManagedTmuxController.swift:8",
    "summary": "Phase 1 要求交付面向外部 Agent/Orca 的只读 stdio MCP Server（Services/Ports/Presence），但 stdio MCP 必为由外部客户端拉起的独立子进程，而 Presence 依赖 GUI 进程内的 AppKit 状态，Services/Ports 缓存与单飞扫描器均在 MacDevPilot.app 内存内，Phase 1 并未规划跨进程只读查询 UDS 服务。",
    "impact": "独立 stdio MCP 子进程既读不到 SmartBreak/Presence 状态，又会绕过 PortInventoryService 单飞去重引发重复 lsof/tmux 风暴，使 Phase 1 的 WP12 切片处于架构断层状态。",
    "patch_direction": "将 Phase 1 的 WP12 拆分为两步：Phase 1A 仅交付进程内 DevPilotCore 只读查询 DTO（服务/端口/在席状态统一投影，供 @bot 与 /svc /port 消费）；Phase 1B 补齐同用户 0600 ReadOnlyQuerySocketServer（内置于 MacDevPilot.app）+ 轻量 devpilot-mcp stdio 代理可执行文件（App 未运行时对 Services/Ports 降级为受限直读，Presence 诚实返回 unavailable）。"
  },
  {
    "id": "ARCH-008",
    "severity": "Med",
    "score": 5,
    "target_section": "§1.1 / §5.1-5.2 (Phase 0 watchConfiguration DispatchSource 改造与 83% CPU 遗留排查)",
    "evidence_file_line": "docs/mac-devpilot/DESKTOP-ASSISTANT-LOCAL-BOT-PLAN.md:49,447; apps/mac-devpilot/docs/evidence/CPU-20261120/README.md:7,23,48; apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ConfigRepository.swift:53-63,92-94; apps/mac-devpilot/Apps/MacDevPilot/SmartBreakDetectors.swift:39-48; apps/mac-devpilot/Apps/MacDevPilot/SmartBreakController.swift:398-406,490",
    "summary": "规划未引用 2026-11-20 已落地的配置字节缓存修复（50 服务 watchConfiguration 已降至 0.043% CPU）；改为 DispatchSource 时未指明原子重命名（renameatx_np）会导致单文件 vnode 监听一次性失效；且遗漏了当前仍在主线程每 5 秒新建 AVCaptureDevice.DiscoverySession 的真实 CPU/XPC 尖峰隐患。",
    "impact": "直接对 config.yaml 建文件级 DispatchSource 会在首次保存后彻底失去监听能力；忽略 SmartBreak 每 5 秒主线程重建 DiscoverySession 与 500ms 剪贴板固定轮询会错失真正的后台功耗优化点。",
    "patch_direction": "DispatchSource 必须监听父目录 O_EVTONLY vnode 并带 150ms 防抖与目录替换重挂载校验（同时兼容 service-trust.json）；将 CameraActivityDetector 的 DiscoverySession 提升为单例持久持有（依赖已注册的 wasConnected/wasDisconnected 通知刷新），并对剪贴板 500ms 轮询引入空闲自适应退避（活跃 500ms / 30s 无复制退避至 1500ms）。"
  },
  {
    "id": "ARCH-009",
    "severity": "Med",
    "score": 5,
    "target_section": "§1.1 / §1.2(A6) / §6.1 (GlobalHotKeyRegistry 合并与 ad-hoc 签名 TCC/Keychain 误判)",
    "evidence_file_line": "docs/mac-devpilot/DESKTOP-ASSISTANT-LOCAL-BOT-PLAN.md:51,66,478; apps/mac-devpilot/Apps/MacDevPilot/ClipboardHotKey.swift:120-177; apps/mac-devpilot/Apps/MacDevPilot/SmartBreakDetectors.swift:244-386; apps/mac-devpilot/Apps/MacDevPilot/ClipboardPasteboard.swift:57-65",
    "summary": "现有两套 Carbon 热键实现存在三处语义分歧（kEventHotKeyExclusive vs 0、异步 Task 派发 vs 同步 MainActor.assumeIsolated、passUnretained 无 deinit vs passRetained 有 deinit）；此外规划错误地将全局热键稳定性归因于“ad-hoc 签名导致 TCC 辅助功能权限失效”，而 Carbon RegisterEventHotKey 并不依赖辅助功能 TCC，真正受 ad-hoc 重编打击的是 Keychain SecItem ACL 弹窗与 macOS 15.4+ 剪贴板权限。",
    "impact": "粗暴合并热键会引入进程内热键自冲突或 Smart Break 屏保延迟/重入崩溃；忽视 ad-hoc 签名下传统 macOS 登录钥匙串按 CDHash 绑定 ACL 的特性，将导致开发者每次重编 App 触发成串系统密码弹窗，拖垮 Phase 0 CredentialStore 体验。",
    "patch_direction": "GlobalHotKeyRegistry 统一安装单一应用级 EventHandler，通过 (signature, id) 路由，在调用 Carbon 前先做进程内去重校验，显式暴露 exclusivity 与 dispatchMode 参数，并用 passRetained 生命周期管理；Keychain CredentialStore 需在 WP1 明确开发态策略（如统一本地自签名开发证书固定 Code Requirement，避免每次重编变化 CDHash）。"
  },
  {
    "id": "ARCH-010",
    "severity": "Med",
    "score": 5,
    "target_section": "§1.2(A7) / §2.1(域3) / §2.2(剧本2) (SmartPauseEngine 联动与 UserPresenceProvider 抽离)",
    "evidence_file_line": "docs/mac-devpilot/DESKTOP-ASSISTANT-LOCAL-BOT-PLAN.md:67,136,156,449; apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/SmartPauseEngine.swift:3-95; apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/SmartBreakScheduler.swift:141-165; apps/mac-devpilot/Apps/MacDevPilot/SmartBreakController.swift:109,458-508",
    "summary": "SmartPauseEngine 中所有 SmartPauseReason 均为无限期硬抑制（进入 .suppressed 并中断休息），将 .pendingAgentApproval 放入 SmartPauseEngine 会导致无人处理的 Agent 审批无限期瘫痪 Smart Break；同时若抽离 UserPresenceProvider 后常驻后台轮询，关闭 Smart Break 时将违反 R-02/R-07 零残留要求。",
    "impact": "破坏 Smart Break 的防久坐安全语义，或在用户关闭智能休息后引入隐形 1s/5s 后台唤醒循环。",
    "patch_direction": "不要修改 SmartPauseReason 语义；在 BreakScheduler 状态机中新增受单调时钟约束的 boundedDeferral（单工作周期最多触发一次、硬封顶 ≤ 180s、绝不打断已进入的 .breakActive）；UserPresenceProvider 采用引用计数按需启停（0 订阅者时零观察者、零计时器）。"
  },
  {
    "id": "ARCH-011",
    "severity": "Med",
    "score": 5,
    "target_section": "§5.2-5.3 (Phase 0 1 周与 Phase 1 3–4 周排期及依赖图)",
    "evidence_file_line": "docs/mac-devpilot/DESKTOP-ASSISTANT-LOCAL-BOT-PLAN.md:445-466; apps/mac-devpilot/scripts/verify.sh:19-59; docs/oh-my-tools-v2/RESOURCE-ACCEPTANCE.md:11-21",
    "summary": "Phase 0（1 周）与 Phase 1（3–4 周）严重低估了 Swift 6 warnings-as-errors、4 组合 Universal 构建、5 套独立 Native Harness、Q-016 长稳测试（含 2h+8h R-06）以及图片懒加载、只读查询 UDS 等隐性前置工作量。",
    "impact": "按原排期强推必然出现三种后果之一：跳过图片懒加载导致 RSS 门禁破产、牺牲 Swift 6 严格并发/测试夹具导致回归债务，或 Phase 1 半途延期失控。",
    "patch_direction": "将 Phase 0 调整为 2 周（纳入图片懒加载与真实双配置基线 R-01..R-07）；将 Phase 1 拆为 Phase 1A（3 周：统一面板 v1 + Secret Guard L1/L2 + 5 微工具 + 进程内只读 DTO）与 Phase 1B（2.5–3 周：Bot Fast Path SSE + 运维提案卡闭环 + 只读查询 UDS & devpilot-mcp）。"
  },
  {
    "id": "ARCH-012",
    "severity": "Low",
    "score": 1,
    "target_section": "§1.2(A5) / §2.2(剧本3) / §4.4 / OD-3 (DiagnosticRedactor 性能与 JWT 拒收策略冲突)",
    "evidence_file_line": "docs/mac-devpilot/DESKTOP-ASSISTANT-LOCAL-BOT-PLAN.md:138,159,490; apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/DiagnosticRedactor.swift:17,56-92; apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ClipboardCapturePolicy.swift:41-49",
    "summary": "DiagnosticRedactor.replace 每次调用从字符串重新编译 5 条 NSRegularExpression，直接复用于高频剪贴板与流式输出脱敏会产生显著主线程开销；同时 ClipboardCapturePolicy 正则 #6 硬拦截独立 JWT，与剧本 3（复制 JWT 进 60s 瞬态条目按 Tab 调 jwt-parser）及 OD-3“纯密钥继续拒收”存在直接逻辑冲突。",
    "impact": "高频脱敏出现卡顿与潜在回溯风险；剧本 3 按当前规则无法运行（复制纯 JWT 会被直接丢弃，根本不会进入 60s 隔离区）。",
    "patch_direction": "将 DiagnosticRedactor 正则预编译为 static let 并合并到统一 SecretScanner 引擎（限定单行与超时预算）；剧本 3 改为“/tool jwt 在用户显式触发时直接从系统 NSPasteboard 读取当前项并在本地瞬态解码（零后台采集、零历史入库）”，维持纯密钥 100% 拒收不变。"
  }
]
```

---

### 1.2 缺陷深度技术剖析

#### `ARCH-001`（High / 10 分）：Swift 6 严格并发下 `BotBackendAdapter` 与 `StreamingAgentTransport` 不可编译且存在流乱序/OOM 风险
- **证据锚点 `[实测基线]`**：
  - [project.pbxproj:114-121](file:///Users/example/orca/workspaces/oh-my-tools/langouste/apps/mac-devpilot/MacDevPilot.xcodeproj/project.pbxproj#L114-L121) 全 target 硬启用 `SWIFT_VERSION = 6.0`、`SWIFT_STRICT_CONCURRENCY = complete`、`SWIFT_TREAT_WARNINGS_AS_ERRORS = YES`；[verify.sh:20](file:///Users/example/orca/workspaces/oh-my-tools/langouste/apps/mac-devpilot/scripts/verify.sh#L20) 同步启用 `-Xswiftc -warnings-as-errors`。
  - [DESKTOP-ASSISTANT-LOCAL-BOT-PLAN.md:387-396](file:///Users/example/orca/workspaces/oh-my-tools/langouste/docs/mac-devpilot/DESKTOP-ASSISTANT-LOCAL-BOT-PLAN.md#L387-L396) 定义 `startSession(config:) async throws -> (handle: AgentSessionHandle, events: AsyncThrowingStream<AgentEvent, Error>)`。
  - [ProcessExecutor.swift:65-169, 441-513](file:///Users/example/orca/workspaces/oh-my-tools/langouste/apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ProcessExecutor.swift#L65-L169) 刻意将 `ProcessSession` 与 `StreamDrainer` 设计为 `NSLock` + `@unchecked Sendable` + 独立 `DispatchQueue` + `Task.detached`，而非 Swift `actor`。
- **根因推演**：
  1. **非 `Sendable` 返回值跨隔离域报错**：Swift 6.0 标准库中 `AsyncThrowingStream<Element, Failure>` 本身**不遵循 `Sendable`**（仅其 `Continuation` 在 `Element: Sendable` 时为 `Sendable`）。一旦任何适配器以 `actor` 实现 `BotBackendAdapter`（或由 `@MainActor` 调用非主线程 `actor` 的 `startSession`），返回一个包含 `AsyncThrowingStream` 的元组会触发编译硬错：`non-sendable type ... cannot cross actor boundary`。此外草图未定义 `AgentSessionConfig`、`AgentSessionHandle`、`AgentSessionID`、`AgentEvent` 的 `Sendable` 约束与取消联动。
  2. **无界缓冲违反 R-05**：`AsyncThrowingStream` 默认采用 `.unbounded` 缓冲策略。即使 `StreamingAgentTransport` 限制单行 NDJSON ≤ `4 MiB`，当外部 Coding CLI 高速输出构建日志或工具 diff 而 `@MainActor` UI 渲染较慢时，队列内存将无界膨胀，直接击穿 [RESOURCE-ACCEPTANCE.md:19](file:///Users/example/orca/workspaces/oh-my-tools/langouste/docs/oh-my-tools-v2/RESOURCE-ACCEPTANCE.md#L19) 的 R-05 背压门禁。
  3. **`actor` 内混用 `DispatchIO`/`FileHandle` 造成阻塞与乱序**：在 macOS Foundation 中 `FileHandle.readabilityHandler` 在管道关闭时易触发不可捕获的 ObjC 异常，而 `Process.run()` 属于阻塞系统调用，不可放在 `actor` 内占满 Swift 协作线程池。更隐蔽的是：若 `DispatchIO` 回调通过 `Task { await transport.appendChunk(chunk) }` 切回 `actor` 拼行，Swift `Task {}` 调度**不保证 FIFO 顺序**，两个紧邻块可能乱序到达 `actor`，直接撕裂跨块 NDJSON 帧。
  4. **停机阶梯缺少生辰戳前置校验**：规划 §4.4（402 行）的 Step 2 `SIGINT` 未声明发信号前必须校验 `ProcessIdentityStamp`，与 [ProcessExecutor.swift:383-395](file:///Users/example/orca/workspaces/oh-my-tools/langouste/apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ProcessExecutor.swift#L383-L395) 既有防 PID 复用准则不一致；且对非 PTY 子进程，应先关闭 `stdin`（EOF）配合协议 `session/cancel`，再依次走带生辰戳核验的 `SIGINT` → `SIGTERM` → `.cleanupPending`。

#### `ARCH-002`（High / 10 分）：`SameUserHookSocketServer` 的 `umask(0o177)` 进程级竞态与阻塞 UDS 陷阱
- **证据锚点 `[实测基线]`**：
  - [DESKTOP-ASSISTANT-LOCAL-BOT-PLAN.md:405](file:///Users/example/orca/workspaces/oh-my-tools/langouste/docs/mac-devpilot/DESKTOP-ASSISTANT-LOCAL-BOT-PLAN.md#L405) 要求：`lstat 清理旧 socket → umask(0o177) 原子绑定 0600 UDS → ... SO_RCVTIMEO = 2s`。
  - [ManagedRunnerTransport.swift:27-38, 158-220](file:///Users/example/orca/workspaces/oh-my-tools/langouste/apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ManagedRunnerTransport.swift#L27-L38) 刻意使用 `0700` 私有目录 + `chmod(path, 0o600)` + `O_NONBLOCK` + 短路径 `/private/tmp/dp-<uid>-<uuid>/s`。
  - [ClipboardDiskStorage.swift:700, 777](file:///Users/example/orca/workspaces/oh-my-tools/langouste/apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ClipboardDiskStorage.swift#L700) 与 [OperationJournal.swift:265](file:///Users/example/orca/workspaces/oh-my-tools/langouste/apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/OperationJournal.swift#L265) 在并发 actor 中创建 `0700` 目录与 `0600` 文件并严格检查 `st_mode & 0o7777 == 0o700`。
- **根因推演**：
  1. **`umask()` 是进程级全局可变状态**：在 `MacDevPilot` 这种多线程 App 中临时调用 `umask(0o177)` 会在切换窗口期内污染其他并发线程的 `mkdir(..., 0o700)`（被掩码为 `0o600`，丧失目录 `x` 搜索位！）以及 `ProcessExecutor` 派生子进程继承的掩码，轻则造成 `ConfigRepository`/`ClipboardDiskStorage` 报 `.unsafeStorage`，重则引发随机权限故障。安全做法是先用 `mkdir(..., 0o700)` + `open(..., O_RDONLY | O_DIRECTORY | O_NOFOLLOW)` 隔离父目录（外部用户根本无法遍历到 socket 节点），再在目录 fd 下 `unlinkat` → `bind` → `chmod(0o600)`，零 `umask` 副作用。
  2. **阻塞式 `SO_RCVTIMEO = 2s` 会钉死协作线程池**：若 8 个外部 Agent 同时通过 Hook 发送事件或某个恶意/挂死同用户进程连接后不发数据占满 2s，在 `actor` 内同步 `accept()`/`read()` 会瞬间耗尽 Swift Concurrency 协作线程池。必须改为 `O_NONBLOCK` + `DispatchSource.makeReadSource` 挂在专用串行 `DispatchQueue`，对慢连接按单连接状态机与独立 2s 计时器驱逐。
  3. **macOS `sun_path` 104 字节硬上限**：`sockaddr_un.sun_path` 仅 104 字节（含 `\0`）。若把 Hook socket 放在 `~/Library/Application Support/MacDevPilot/Hooks/events.sock`，当用户名超过 ~35 字节（企业 AD/邮箱前缀常见）时直接超限 `EINVAL`。必须采用短路径（如 `/private/tmp/dp-<uid>-hooks/s`，实测 ≤ 36 字节 `[实测基线]`）并保留目录 inode 身份校验。

#### `ARCH-003`（High / 10 分）：`QuickCommandPanel` 复用 `ClipboardHistoryPanel` 的四重 AppKit 硬冲突
- **证据锚点 `[实测基线]`**：
  - [MacDevPilotApp.swift:184-207](file:///Users/example/orca/workspaces/oh-my-tools/langouste/apps/mac-devpilot/Apps/MacDevPilot/MacDevPilotApp.swift#L184-L207)：`Publishers.CombineLatest4(breakIsShowing, serviceIsConfirming, portIsConfirming, settings.recoveryConfirmationPresented)` 监听 `catalog.$pendingStop != nil` 与 `ports?.$pendingConfirmation != nil`，任一为真立即执行 `self?.clipboardPanel.close()`。
  - [ServiceMenuView.swift:63-80, 95-102](file:///Users/example/orca/workspaces/oh-my-tools/langouste/apps/mac-devpilot/Apps/MacDevPilot/ServiceMenuView.swift#L63-L80)：`ServiceStopConfirmationOverlay` 与 `PortConfirmationOverlay` 仅渲染在 `MenuBarExtra` 弹出的 `ServiceMenuView` 上，且 `!isMenuVisible` 时会主动 `cancelOwnStop()`。
  - [ClipboardPanel.swift:66-74, 82-127, 161-219, 263-279](file:///Users/example/orca/workspaces/oh-my-tools/langouste/apps/mac-devpilot/Apps/MacDevPilot/ClipboardPanel.swift#L66-L74)：`780×520` 面板、`hidesOnDeactivate = true`、`windowDidResignKey` 直接销毁 `contentView`、单行 `NSTextField`、`handleKey` 在 `performKeyEquivalent` 层无条件截获 `⌘C` / `↩` / `⌘1–9` / `Esc`。
- **根因推演**：
  1. **致命自毁循环**：当用户在 `QuickCommandPanel` 内输入 `/svc` 点击停机、输入 `/port` 终止进程，或点击 `@bot` 生成的修复提案卡调用 `catalog.prepareStop` / `ports.prepare` 时，`pendingStop` 或 `pendingConfirmation` 瞬间变为非空 → `CombineLatest4` 立即关闭并销毁 `QuickCommandPanel` → 而原有确认遮罩宿主 `ServiceMenuView` 根本未打开！结果是点击提案卡后窗口直接消失、确认对象悬空 30 秒超时。
  2. **失焦销毁打断流式 `@bot`**：`hidesOnDeactivate = true` + `windowDidResignKey -> close()` 对 0.3s 剪贴板极优，但对持续 5–30s 的 `@bot` 流式输出和 L2 脱敏预览 Diff 是灾难——用户只需切到终端核对一眼 PID/路径，面板即销毁且流被中断。
  3. **键位与前缀路由破坏无退化承诺**：
     - 现有 `ClipboardPanel.swift:192` 劫持 `⌘C` 执行 `copySelected()`，会导致用户在 `@bot` 回答或文本预览中选中一段命令按 `⌘C` 时反而把整条剪贴板条目复制出来；
     - 规划 §2.2 剧本 1/3 依赖按 `Tab` 呼出动作菜单，但 AppKit 默认把 `Tab` 交给 Key-View Loop 焦点切换（涉及辅助功能/VoiceOver）；
     - 规划称“无前缀 100% 维持剪贴板，输入 `/svc` `/port` `/tool` `@bot` 秒切模式”，但若开发者在剪贴板中搜索 `/svc/health`、`@bot` 注解或 `/port/8080`，裸前缀路由会立刻劫持搜索并破坏“零退化”门禁。
  4. **单行输入与 780×520 分栏约束**：单行 `NSTextField` 难以编辑多行报错提问；而固定 `310px` 左侧列表 + `470px` 右侧预览区对 L2 脱敏前后对比 Diff 与 Markdown 代码块过于狭窄，需要按模式切换为全宽流式布局并保持剪贴板模式 `780×520` 原样不变。

#### `ARCH-004`（High / 10 分）：内存与 RSS 预算算术自相矛盾（`72 MiB` 剪贴板常驻 vs `+15 MiB` Phase 1 门禁）
- **证据锚点 `[实测基线]`**：
  - [RESOURCE-ACCEPTANCE.md:7](file:///Users/example/orca/workspaces/oh-my-tools/langouste/docs/oh-my-tools-v2/RESOURCE-ACCEPTANCE.md#L7)：`37.73 MiB RSS` 测于 2026-11-14（早于 2026-12 剪贴板 v2 图片功能合入，且当时无剪贴板采集）。
  - [ClipboardHistoryRepository.swift:171-183](file:///Users/example/orca/workspaces/oh-my-tools/langouste/apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ClipboardHistoryRepository.swift#L171-L183)：actor 内存数组 `entries: [ClipboardEntry]` 允许常驻最高 **`64 MiB` PNG + `8 MiB` 文本 = `72 MiB`** 原始载荷，并全量同步到 `@MainActor` 的 `ClipboardController.entries`（[ClipboardController.swift:36, 397-401](file:///Users/example/orca/workspaces/oh-my-tools/langouste/apps/mac-devpilot/Apps/MacDevPilot/ClipboardController.swift#L36)）。
  - [ClipboardPanel.swift:14, 297-343](file:///Users/example/orca/workspaces/oh-my-tools/langouste/apps/mac-devpilot/Apps/MacDevPilot/ClipboardPanel.swift#L14)：`thumbnails`（120 张 64px）常驻不清理；`previews`（16 张全尺寸解码 `NSImage`）开窗期缓存。
  - [RESOURCE-ACCEPTANCE.md:23](file:///Users/example/orca/workspaces/oh-my-tools/langouste/docs/oh-my-tools-v2/RESOURCE-ACCEPTANCE.md#L23) 明确规定：“内存区分 RSS 与 physical footprint，不混用工具口径”。
- **定量证伪**：
  - 即使暂不写入一行新 Bot 代码，开启剪贴板图片历史并截屏 50 张（单张 Retina PNG 约 1.0–1.5 MiB `[统计推导/工程估算]`），仅 `ClipboardHistoryRepository.entries` 常驻原始 PNG 字节即占 **`50–64 MiB`**；若计入 `8 MiB` 文本上限，现有剪贴板自身空闲增量最高可达 **`+72 MiB`** `[实测基线上限]`。
  - 开窗期若连续浏览 16 张 2880×1800 Retina 截图（每张解压 RGBA 约 `2880 × 1800 × 4B ≈ 19.8 MiB`），`previews` 瞬时峰值可达 **`~316 MiB`** `[统计推导/工程估算]`（虽然关窗会 `clearPreviews()`，但 `entries` 中的 `64 MiB` PNG 永不释放）。
  - 规划 [DESKTOP-ASSISTANT-LOCAL-BOT-PLAN.md:447, 465, 474](file:///Users/example/orca/workspaces/oh-my-tools/langouste/docs/mac-devpilot/DESKTOP-ASSISTANT-LOCAL-BOT-PLAN.md#L465) 既要求“关闭 HUD 后 5 分钟采样 RSS 相对 37.73 MiB 增幅 `≤ +15 MiB`”，又把图片懒加载仅放成“评估项 / 若冲高再迁移”，且未规定测量基线是否开启剪贴板与 `phys_footprint` 指标——**在剪贴板开启场景下，该门禁数学上必败**。

#### `ARCH-005`（High / 10 分）：`ClipboardDiskStorage` 抽离为 `PrivateSQLiteStore` 支撑 `FTS5` 与多读写的五重底层冲突
- **证据锚点 `[实测基线]`**：
  - [ClipboardDiskStorage.swift:739](file:///Users/example/orca/workspaces/oh-my-tools/langouste/apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ClipboardDiskStorage.swift#L739)：`flock(lock, LOCK_EX | LOCK_NB) == 0`（单进程排他目录锁）。
  - [ClipboardDiskStorage.swift:103-107, 562-564](file:///Users/example/orca/workspaces/oh-my-tools/langouste/apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ClipboardDiskStorage.swift#L103-L107)：强制 `journal_mode = DELETE`、`synchronous = FULL`、`secure_delete = ON`，且若存在 `-wal` 或 `-shm` 直接抛 `.unsafeStorage`。
  - [ClipboardDiskStorage.swift:27, 40, 93, 581-596](file:///Users/example/orca/workspaces/oh-my-tools/langouste/apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ClipboardDiskStorage.swift#L581-L596)：表声明 `STRICT`；`PRAGMA trusted_schema = OFF`；`validateSchema()` 使用 `SELECT sql FROM sqlite_master WHERE name NOT GLOB 'sqlite_*' LIMIT 2` 强制要求库内**有且仅有一张表**且 DDL 字符串逐字匹配。
  - [ClipboardDiskStorage.swift:121-273](file:///Users/example/orca/workspaces/oh-my-tools/langouste/apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ClipboardDiskStorage.swift#L121-L273)：`readEntries()` 全表读入内存、`apply(from:to:)` 全量内存 diff 落盘。
- **根因推演**：
  1. `CREATE VIRTUAL TABLE ... USING fts5(...)` 不支持 `STRICT`，且会自动创建 5 张影子表（`*_data`/`*_idx`/`*_content`/`*_docsize`/`*_config`），直接击碎 `validateSchema()` 单表断言。
  2. `DELETE` + `flock(LOCK_EX | LOCK_NB)` 彻底封死了任何跨进程读（如独立 `stdio` MCP 或 CLI 诊断读取）与并发读写。
  3. macOS 系统 `libsqlite3.dylib` 默认 FTS5 `unicode61` 分词器按空白/标点分词，**对中文连续文本几乎无法切词检索**；必须显式启用 `tokenize = 'trigram'`（并接受约 3–5× 索引体积放大与 ≥3 字符查询限制 `[统计推导/工程估算]`），且需在 macOS 14 `arm64`/`x86_64` 双架构实测 `trusted_schema = OFF` 下 FTS5 影子表与外置内容触发器兼容性。
  4. `ClipboardDiskStorage` 的全量内存数组模型完全不适用于 Bot 数千轮会话历史和 `PendingMemoryStore`，强行共用同一抽象只会导致两头受损。

#### `ARCH-006`（High / 10 分）：`ProcessExecutor` / `CommandPolicy` / `DevPilotRunner` / `ManagedTmuxController` 四重硬耦合阻断托管与执行路径
- **证据锚点 `[实测基线]`**：
  - [CommandPolicy.swift:133-163](file:///Users/example/orca/workspaces/oh-my-tools/langouste/apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/CommandPolicy.swift#L133-L163)：`rejectInterpreter` 对所有带 `#!` 的可执行文件**仅允许 `#!/usr/bin/env node` 或 `#!/.../node`**，其余解释器（含 `python3`、`sh`、`zsh`、`uv`）全部拒绝并抛 `.invalidExecutable`。
  - [ToolLocator.swift:93-101](file:///Users/example/orca/workspaces/oh-my-tools/langouste/apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ToolLocator.swift#L93-L101) + [ManagedRunnerTransport.swift:278, 290](file:///Users/example/orca/workspaces/oh-my-tools/langouste/apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ManagedRunnerTransport.swift#L278)：`ToolLocator.executable(at:)` 解析符号链接，`ManagedRunner.execute` 将解析后的真实路径作为 `argv[0]` 传入 `execve`。
  - [ManagedRunnerTransport.swift:250-277](file:///Users/example/orca/workspaces/oh-my-tools/langouste/apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ManagedRunnerTransport.swift#L250-L277) + [DevPilotRunner/main.swift:11-18](file:///Users/example/orca/workspaces/oh-my-tools/langouste/apps/mac-devpilot/Tools/DevPilotRunner/main.swift#L11-L18)：Runner 强绑定 `service.config == .tmuxProcess` 且无条件将 `stdout`/`stderr` `dup2` 到 `plan.logFile`。
  - [ConfigurationValidation.swift:80-89, 124](file:///Users/example/orca/workspaces/oh-my-tools/langouste/apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ConfigurationValidation.swift#L80-L89) + [ManagedTmuxController.swift:256-276](file:///Users/example/orca/workspaces/oh-my-tools/langouste/apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ManagedTmuxController.swift#L256-L276) + [Info.plist:25-35](file:///Users/example/orca/workspaces/oh-my-tools/langouste/apps/mac-devpilot/Apps/MacDevPilot/Info.plist#L25-L35)：`executable` 禁用 `${HOME}/`；每个 `tmuxProcess` 强制配置 `health.type == "http"` 并发送 `HEAD`；ATS 例外仅配置 `127.0.0.1`（`LoopbackHTTPProbe.swift:38` 只重写 `localhost` 不处理 `[::1]`）。
  - [CommandPolicy.swift:46, 168-188](file:///Users/example/orca/workspaces/oh-my-tools/langouste/apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/CommandPolicy.swift#L46) + [ProcessExecutor.swift:69-74](file:///Users/example/orca/workspaces/oh-my-tools/langouste/apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ProcessExecutor.swift#L69-L74)：禁止任何含 `"${"` 的参数、单参数 ≤ `4 KiB`、无 `standardInput`、初始化时锁定二进制 inode/mtime。
- **根因推演**：
  1. **Hermes / `mlx_lm.server` 无法按规划用现有 Schema v1 `tmuxProcess` 启动**：Python CLI 入口含 `#!/.../venv/bin/python3` shebang 直接被 `CommandPolicy` 拒收；即便用户改填 `executable: /abs/path/venv/bin/python3`，`ToolLocator` 符号链接解析 + `argv[0]` 覆写为系统/Homebrew `Python.framework` 主二进制会直接破坏 Python PEP 405 `pyvenv.cfg` 虚拟环境定位，导致 `ModuleNotFoundError`。
  2. **无端口 Bot Daemon 无法通过健康检查**：纯 IM 轮询型 Hermes/OpenClaw Daemon 无监听端口或不支持 `HEAD`（返回 `405`），会卡死在 `ManagedTmuxController` 的 `.starting`/`.unhealthy`。
  3. **代码片段传参和升级即失效**：Bot/Precheck 若经 `ProcessExecutor` 传含 `${VAR}` 的文本到 CLI argv 会直接抛 `.invalidCommand`，且无 `stdin` 通道；Homebrew 升级 `orca`/`git`/`colima` 后缓存的 `ExecutableIdentity` 会令调用持续失败。

#### `ARCH-007`（High / 10 分）：Phase 1 的 WP12 只读 `stdio` MCP Server 缺失跨进程 IPC 拓扑
- **证据锚点 `[实测基线]`**：
  - [DESKTOP-ASSISTANT-LOCAL-BOT-PLAN.md:421, 448](file:///Users/example/orca/workspaces/oh-my-tools/langouste/docs/mac-devpilot/DESKTOP-ASSISTANT-LOCAL-BOT-PLAN.md#L448) 将“最小只读 `stdio` MCP Server（Services/Ports/Presence）”放入 Phase 1，而同用户 UDS 服务端直至 Phase 2 才引入（且为单向 Hook 接收）。
  - [SmartBreakDetectors.swift:156-173](file:///Users/example/orca/workspaces/oh-my-tools/langouste/apps/mac-devpilot/Apps/MacDevPilot/SmartBreakDetectors.swift#L156-L173) 依赖主 App 进程的 `NSApplication.shared.currentSystemPresentationOptions` 与 `NSWorkspace` 通知监听。
- **根因推演**：标准 `stdio` MCP Server 是外部客户端（Claude/Codex/Orca）以子进程方式拉起的独立进程，无法直接访问 `MacDevPilot.app` 进程内存中的 `SmartBreakController`、`ServiceCatalogModel` 与 `PortInventoryService` 单飞队列。不在 `MacDevPilot.app` 内建同用户 `0600` 只读查询 UDS 服务端，WP12 `stdio` MCP 在 Phase 1 要么拿不到 Presence，要么退化为多进程并行狂刷 `lsof`/`tmux` 破坏 CPU 门禁。

#### `ARCH-008`（Med / 5 分）：`watchConfiguration` `DispatchSource` 原子替换盲区与漏报的 `AVCaptureDevice` 5 秒主线程尖峰
- **证据锚点 `[实测基线]`**：
  - [CPU-20261120/README.md:7, 23, 48](file:///Users/example/orca/workspaces/oh-my-tools/langouste/apps/mac-devpilot/docs/evidence/CPU-20261120/README.md#L7) 已证实字节级缓存落地后 50 服务 `watchConfiguration` 平均 CPU 降至 **`0.043%`**，Release 未开菜单 10 分钟平均 CPU 为 **`0.05%`**。
  - [SmartBreakDetectors.swift:42-48](file:///Users/example/orca/workspaces/oh-my-tools/langouste/apps/mac-devpilot/Apps/MacDevPilot/SmartBreakDetectors.swift#L42-L48) 与 [SmartBreakController.swift:490, 505](file:///Users/example/orca/workspaces/oh-my-tools/langouste/apps/mac-devpilot/Apps/MacDevPilot/SmartBreakController.swift#L490)：开启 Smart Break 后每 5 秒在 `@MainActor` 新建一个 `AVCaptureDevice.DiscoverySession`（触发 CoreMediaIO XPC 查询），而 [SmartBreakDetectors.swift:143-144](file:///Users/example/orca/workspaces/oh-my-tools/langouste/apps/mac-devpilot/Apps/MacDevPilot/SmartBreakDetectors.swift#L143-L144) 本就已监听设备插拔通知！
- **根因推演**：规划不仅低估了既有配置缓存优化成效，而且对 `config.yaml` 改 `DispatchSource` 未说明原子保存（`renameatx_np`）会令单文件 vnode 失效，必须改为监听目录 `O_EVTONLY` + 防抖 + 目录身份校验；同时未识别 `CameraActivityDetector` 每 5 秒在主线程重复创建 `DiscoverySession` 的真实后台开销。

#### `ARCH-009`（Med / 5 分）：两套 Carbon 热键语义分歧与 ad-hoc 签名 TCC/Keychain 归因偏差
- **证据锚点 `[实测基线]`**：
  - [ClipboardHotKey.swift:120-176](file:///Users/example/orca/workspaces/oh-my-tools/langouste/apps/mac-devpilot/Apps/MacDevPilot/ClipboardHotKey.swift#L120-L176)（`kEventHotKeyExclusive`、异步 `Task`、`passUnretained` 无 `deinit`）vs [SmartBreakDetectors.swift:244-386](file:///Users/example/orca/workspaces/oh-my-tools/langouste/apps/mac-devpilot/Apps/MacDevPilot/SmartBreakDetectors.swift#L244-L386)（`0` 非独占、同步 `MainActor.assumeIsolated`、`passRetained` + `deinit`）。
  - [ClipboardPasteboard.swift:57-65](file:///Users/example/orca/workspaces/oh-my-tools/langouste/apps/mac-devpilot/Apps/MacDevPilot/ClipboardPasteboard.swift#L57-L65)：剪贴板仅写 `NSPasteboard`（不合成 `Cmd+V`），故完全不申请辅助功能 TCC；受 ad-hoc 重编重置影响的是 macOS 15.4+ `NSPasteboard.accessBehavior`、`SMAppService` 与 **传统 macOS Keychain `SecItem` ACL（按二进制 CDHash 鉴权）**。
- **根因推演**：合并为 `GlobalHotKeyRegistry` 需显式保留上述差异并增加进程内热键自冲突检测；同时 Phase 0 引入 Keychain `CredentialStore` 时，若仍采用无固定身份的 ad-hoc 签名，开发者每次重编后读取 API Key 都会被系统弹窗拦截，必须在 Phase 0 约定本地开发稳定自签名证书（或固定 Keychain 访问策略）。

#### `ARCH-010`（Med / 5 分）：`.pendingAgentApproval` 错置 `SmartPauseEngine` 与 `UserPresenceProvider` 残留轮询风险
- **证据锚点 `[实测基线]`**：
  - [SmartBreakScheduler.swift:158-160](file:///Users/example/orca/workspaces/oh-my-tools/langouste/apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/SmartBreakScheduler.swift#L158-L160)：`SmartPauseEngine.reasons(...)` 非空即无上限进入 `.suppressed`。
  - [SmartBreakController.swift:109-117](file:///Users/example/orca/workspaces/oh-my-tools/langouste/apps/mac-devpilot/Apps/MacDevPilot/SmartBreakController.swift#L109-L117)：当前 Smart Break 关闭时 `SystemSmartBreakMonitor` 零订阅、零计时。
- **根因推演**：`.pendingAgentApproval` 必须作为 `BreakScheduler` 内的有界软延后字段（单周期限 1 次、单调时钟封顶 180s），绝不能作为 `SmartPauseReason`；`UserPresenceProvider` 必须通过显式 lease/token 引用计数按需启停，避免无订阅者时常驻消耗。

#### `ARCH-011`（Med / 5 分）：Phase 0（1 周）与 Phase 1（3–4 周）工期与依赖图低估验证闭环与前置债务
- **证据锚点 `[实测基线]`**：[verify.sh:19-59](file:///Users/example/orca/workspaces/oh-my-tools/langouste/apps/mac-devpilot/scripts/verify.sh#L19-L59) 强制要求 `DevPilotCore` 全量单测（527+ 用例 `-warnings-as-errors`）、`Debug/Release × arm64/x86_64` 四矩阵构建、5 套独立 Native Harness 与 UITests；[RESOURCE-ACCEPTANCE.md:11-21](file:///Users/example/orca/workspaces/oh-my-tools/langouste/docs/oh-my-tools-v2/RESOURCE-ACCEPTANCE.md#L11-L21) 要求 `R-01..R-07`（仅长稳 `R-06` 即需 2h+8h 采样）。
- **工程估算 `[统计推导/工程估算]`**：单人开发者按现有质量门禁交付 Phase 0（含必需的图片懒加载改造 + 双配置基线实测 + Keychain + 热键合并 + 3 份 ADR）实际需 **2 周**；交付原 Phase 1 全部 5 条纵切（含只读查询 UDS + `devpilot-mcp`）实际需 **5.5–6.5 周**，应拆分为 **Phase 1A（3 周）+ Phase 1B（2.5–3 周）**。

#### `ARCH-012`（Low / 1 分）：`DiagnosticRedactor` 正则反复编译与 JWT 剧本 3 规则自相矛盾
- **证据锚点 `[实测基线]`**：
  - [DiagnosticRedactor.swift:56-77](file:///Users/example/orca/workspaces/oh-my-tools/langouste/apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/DiagnosticRedactor.swift#L56-L77)：`replace(pattern:in:)` 每次调用执行 `try? NSRegularExpression(pattern: pattern)`，且正则 #3（59 行）存在贪婪回溯特征。
  - [ClipboardCapturePolicy.swift:48](file:///Users/example/orca/workspaces/oh-my-tools/langouste/apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ClipboardCapturePolicy.swift#L48) 硬拦截独立 JWT（`eyJ...`），而 [DESKTOP-ASSISTANT-LOCAL-BOT-PLAN.md:159, 490](file:///Users/example/orca/workspaces/oh-my-tools/langouste/docs/mac-devpilot/DESKTOP-ASSISTANT-LOCAL-BOT-PLAN.md#L159) 一边要求“纯密钥继续直接拒收”，一边在剧本 3 设想“复制 JWT 进 60s 瞬态条目按 Tab 调 `jwt-parser`”，两者直接矛盾。

---

## 2. 架构修正方案与定量预算核算

### 2.1 修正后的 Swift 6 并发与传输接口模式（解决 `ARCH-001` / `ARCH-002`）

#### (A) `BotBackendAdapter` 与 `StreamingAgentTransport`（通过 Swift 6.0 `complete` + `-warnings-as-errors`）

```swift
import Darwin
import Dispatch
import Foundation

public struct AgentSessionID: Hashable, Codable, Sendable {
  public let rawValue: UUID
  public init(rawValue: UUID = UUID()) { self.rawValue = rawValue }
}

public struct AgentSessionConfig: Codable, Equatable, Sendable {
  public let sessionID: AgentSessionID
  public let workingDirectory: URL
  public let idleTimeoutSeconds: Int
  public let maxFrameBytes: Int // 硬上限 4_194_304 (4 MiB)
  public let maxSteps: Int
}

public struct AgentSessionHandle: Equatable, Sendable {
  public let sessionID: AgentSessionID
  public let adapterID: String
  public let pid: Int32?
}

public enum AgentEvent: Sendable, Equatable {
  case stateChanged(AttentionState)
  case deltaText(String)
  case approvalRequested(approvalID: String, toolName: String, summary: String)
  case droppedFrames(count: Int) // 有界背压下显式告知调用方发生丢帧，严禁无界堆积
  case finished(exitCode: Int32?, cleanupPending: Bool)
}

/// 协议层使用 `sending` 转移所有权或由调用方持有有界 AsyncThrowingStream，
/// 彻底消除 Swift 6 非 Sendable 流跨 actor 边界编译报错。
public protocol BotBackendAdapter: Sendable {
  var adapterID: String { get }
  func probeAvailability() async -> Bool

  /// 推荐模式：由实现方在非隔离工厂创建有界流，仅把 Sendable Continuation 交予传输层，
  /// 并通过 `sending` 返回单消费者流，避免 actor 持有非 Sendable 流对象。
  func startSession(
    config: AgentSessionConfig
  ) async throws -> sending (handle: AgentSessionHandle, events: AsyncThrowingStream<AgentEvent, any Error>)

  func sendTurn(sessionID: AgentSessionID, prompt: String) async throws
  func resolveApproval(sessionID: AgentSessionID, decision: ApprovalDecision) async throws
  func cancelTurn(sessionID: AgentSessionID) async throws
  func terminateSession(sessionID: AgentSessionID) async throws
}
```

**`StreamingAgentTransport` 实现约束（对齐 [ProcessExecutor.swift:441-513](file:///Users/example/orca/workspaces/oh-my-tools/langouste/apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ProcessExecutor.swift#L441-L513)）**：
1. **绝不在 `actor` 中执行阻塞 syscall**：外层 `StreamingAgentRegistry` 可为 `actor`（仅维护 `[AgentSessionID: StreamingProcessHandle]` 映射与 Lane 序列化），单个子进程会话 `StreamingProcessHandle` 采用 `final class: @unchecked Sendable` + `NSLock` + 专用串行 `DispatchQueue("DevPilotCore.StreamingAgent.<id>")`。
2. **严格有序的 NDJSON 帧切分 + 有界背压**：在 `DispatchIO`（`F_DUPFD_CLOEXEC` 复制描述符）的串行队列回调内**同步**维护 `Data` 行缓冲与 `4 MiB` 截断上限，切出完整帧后直接调用 `continuation.yield(...)`（`AsyncThrowingStream.Continuation` 为 `Sendable` 且线程安全，缓冲策略设为 `.bufferingNewest(256)`，溢出时计数并发出 `.droppedFrames`）。严禁在 `DispatchIO` 回调里 `Task { await actor... }`。
3. **四步协调停机阶梯（每步发信号前必检生辰戳）**：
   - Step 1：写协议 `session/cancel`（或 UDS 优雅停机帧）并关闭 `stdin`（EOF），等待 `grace1`（如 2s）；
   - Step 2：复核 `ProcessIdentityStamp.read(for: pid) == expected` → 发单 PID `Darwin.kill(pid, SIGINT)`，等待 `grace2`（如 2s）；
   - Step 3：再次复核 `ProcessIdentityStamp` → 发单 PID `Darwin.kill(pid, SIGTERM)`，等待 `grace3`（如 3s）；
   - Step 4：通过 `Process.terminationHandler` 零轮询观察退出；超时仍存活则不发 `SIGKILL`，直接向 `continuation` 发送 `.finished(exitCode: nil, cleanupPending: true)` 并留给 UI 人工确认。

#### (B) `SameUserHookSocketServer` 无 `umask` 非阻塞架构（解决 `ARCH-002`）
- **路径**：固定短路径 `/private/tmp/dp-\(getuid())-hooks/s`（`≤ 36B`，绝对满足 macOS `sun_path < 104B`）。
- **原子安全初始化**：`mkdir(dir, 0o700)` → `open(dir, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)` + `fstat` 核验 `uid == geteuid()` 与 `0o700` → `unlinkat(dirFD, "s", 0)` → `bind` → `fchmodat`/路径 `chmod(0o600)`（父目录 `0700` 已在 `bind` 前阻断其他 UID 访问，**绝不调用 `umask()`**）。
- **零协作线程阻塞**：监听 fd 设 `O_NONBLOCK | FD_CLOEXEC`，用 `DispatchSource.makeReadSource` 挂到专用串行 `DispatchQueue`。对每个 `accept` 的客户端 fd 立即执行 `getpeereid`（同 UID）+ `LOCAL_PEERPID` + `O_NONBLOCK` + 独立 2s `DispatchWorkItem` 超时与 `64 KiB` 读取上限；解析完 NDJSON 后直接关闭 fd 并将归一化事件推入 `500ms` 去重缓冲。

#### (C) `PrivateSQLiteStore` 双配置拆分（解决 `ARCH-005`）
- 仅抽离共享底层 `PrivateDirectory`（`O_NOFOLLOW` + inode 守卫）与 `SQLiteConnection`（`sqlite3_open_v2` + `SQLITE_OPEN_NOFOLLOW` + `SQLITE_LIMIT_LENGTH`）。
- **Profile A — `ClipboardSingleOwnerStore`**（剪贴板专用）：保留 `flock(LOCK_EX | LOCK_NB)`、`DELETE` 模式、`synchronous = FULL`、`secure_delete = ON`、`STRICT` 表；但在 Phase 0 改造 `readEntries()` 为 `readMetadata()`（仅查 `id, kind, content_hash, pixel_width, pixel_height, byte_size, copied_at, source, pinned, substr(body,1,512)`，**不加载图片 `body` BLOB**），原图 `body` 仅在预览/复制时按 `id` 主键单行读取。
- **Profile B — `BotMemoryFTSStore`**（Phase 2 Bot 历史/记忆专用）：使用 `PRAGMA journal_mode = WAL`、`PRAGMA busy_timeout = 3000`、`PRAGMA wal_autocheckpoint = 200`、白名单表集合校验（允许主表 + `fts5` 5 张影子表）、`CREATE VIRTUAL TABLE memory_fts USING fts5(content, tokenize='trigram')`，所有 SQL 操作通过独立串行 `DispatchQueue` 桥接异步方法，不阻塞 Swift 协作线程池。

#### (D) `QuickCommandPanel` 抢占与生命周期解耦（解决 `ARCH-003`）
- 在 `ServiceCatalogModel` / `PortsViewModel` 的确认状态中统一携带 `confirmationOwner: UUID?`（注：[ServiceCatalogModel.swift:18](file:///Users/example/orca/workspaces/oh-my-tools/langouste/apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ServiceCatalogModel.swift#L18) 已有 `stopConfirmationOwner: UUID?`，`PortsViewModel` 需补齐同等 `confirmationOwner`）。
- `MacDevPilotApp.swift` 的 `CombineLatest4` 改为：`serviceIsConfirmingFromElsewhere = catalog.$pendingStop != nil && catalog.stopConfirmationOwner != quickPanel.ownerID`，`portIsConfirmingFromElsewhere` 同理；而 `breakIsShowing` 与 `recoveryConfirmationPresented` 仍无条件抢占关闭面板。
- `QuickCommandPanel` 内部维护 `PanelMode`（`.clipboard` / `.command(kind)` / `.botSession`）：
  - `.clipboard` 模式：`hidesOnDeactivate = true`、780×520、同步关窗零延迟（100% 保持既有契约）；
  - `.botSession` / 面板内确认态：`hidesOnDeactivate = false`（仅 `Esc` 或外部安全遮罩关闭，允许用户切窗核对 PID 后回面板确认）、高度自适应扩展至 `640px`、`⌘C` 优先透传给有选区的 `NSTextView`/SwiftUI 文本选择；
  - 前缀触发要求显式分隔符（输入 `/svc `、`/port `、`/tool `、`@bot ` 含空格才切模式，按 `Backspace` 退回无前缀），保留以 `/svc` 等字符开头的纯文本剪贴板搜索能力。

---

### 2.2 内存（RSS / `phys_footprint`）与 CPU 预算算术核算

| 内存 / 资源分量 | 数值估算 | 口径标注 | 来源与约束说明 |
| :--- | :---: | :---: | :--- |
| **0.1.1 历史空闲基线（剪贴板关闭、Smart Break 开启）** | `~37.73 MiB RSS` / `0.05%–0.694% CPU` | `[实测基线]` | [RESOURCE-ACCEPTANCE.md:7](file:///Users/example/orca/workspaces/oh-my-tools/langouste/docs/oh-my-tools-v2/RESOURCE-ACCEPTANCE.md#L7)（2026-11-14）与 [CPU-20261120/README.md:23](file:///Users/example/orca/workspaces/oh-my-tools/langouste/apps/mac-devpilot/docs/evidence/CPU-20261120/README.md#L23)（2026-11-20 修复后 10 分钟 Release 采样）。 |
| **现状剪贴板（改造前：开启图片历史、50–100 张图 + 文本）** | `+50 ~ +72 MiB` 常驻；开窗峰值 `+150 ~ +320 MiB` | `[实测基线上限]` + `[统计推导/工程估算]` | [ClipboardHistoryRepository.swift:173-175](file:///Users/example/orca/workspaces/oh-my-tools/langouste/apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ClipboardHistoryRepository.swift#L173-L175) 上限 `64 MiB PNG + 8 MiB 文本` 全量驻留内存；`ClipboardImageCache` 16 张解码预览瞬时放大 3–5×。**直接击穿 `+15 MiB` 门禁。** |
| **Phase 0 改造后剪贴板（磁盘模式元数据+缩略图常驻、原图按需懒加载）** | `+2.5 ~ +4.5 MiB` 常驻（`550` 条元数据 + 文本摘要 + `120` 张 64px 缩略图 `~1.9 MiB`） | `[统计推导/工程估算]` | 会话纯内存模式可单独设定更紧的默认图片内存上限（如 `16 MiB`），磁盘模式关窗后仅保留元数据与 64px 缩略图；预览 `previews.countLimit` 下调至 `4`（开窗峰值压至 `< 80 MiB`）。 |
| **Phase 1A 新增常驻（`QuickCommandPanel` 关窗释放 + Secret Guard 预编译正则 + 60s 隔离缓冲上限 2 MiB + 5 纯 Swift 工具 + 进程内 DTO）** | `+2.0 ~ +4.5 MiB`（关窗 5 分钟后） | `[统计推导/工程估算]` | 60s 隔离区硬封顶 8 条 / 总计 `≤ 2 MiB` 且到期清零；关窗即销毁 `NSHostingView`；纯 Swift 工具无常驻状态。 |
| **Phase 1B 新增常驻（Fast Path `URLSession` SSE 客户端 + Lane Actor + 只读查询 UDS Server；外部 `devpilot-mcp` 独立进程另算）** | `+3.0 ~ +5.0 MiB`（关窗空闲，无活跃流） | `[统计推导/工程估算]` | `URLSession` 使用 `.ephemeral` 并在空闲 60s 后回收连接池；`devpilot-mcp` 属于外部按需子进程，与主 App 内存分开归因（对齐 [RESOURCE-ACCEPTANCE.md:30](file:///Users/example/orca/workspaces/oh-my-tools/langouste/docs/oh-my-tools-v2/RESOURCE-ACCEPTANCE.md#L30)）。 |
| **Phase 1 合并空闲总增量（需完成 Phase 0 图片懒加载！）** | **`+7.5 ~ +14.0 MiB` `phys_footprint` / RSS**（对比同配置基线） | `[统计推导/工程估算]` | **仅在 Phase 0 强制落地图片懒加载后，Phase 1 总增量才能稳妥落在 `≤ +15 MiB` 门禁以内**；同时须按 `RESOURCE-ACCEPTANCE.md:23` 同时采集 `RSS` 与 `phys_footprint`（`footprint` / `proc_pid_rusage ri_phys_footprint`）。 |
| **后台空闲 CPU（关窗 5 分钟，Smart Break 开 + 剪贴板开）** | 目标 `≤ 0.8%` 均值（硬门禁 `≤ 1.0%`） | `[统计推导/工程估算]` | 前提：落地目录级 `DispatchSource` 配置监听 + `AVCaptureDevice.DiscoverySession` 单例化 + 剪贴板 500ms→1500ms 空闲自适应退避。 |

---

### 2.3 收紧后的 Phase 0 / Phase 1 依赖图与里程碑重排（解决 `ARCH-007` / `ARCH-011`）

```mermaid
flowchart LR
    P0["Phase 0 前置地基 (2 周)<br/>1. 剪贴板磁盘模式原图懒加载<br/>2. R-01..R-07 双配置基线实测 (RSS+phys_footprint)<br/>3. DiscoverySession 单例 + 目录级 DispatchSource<br/>4. GlobalHotKeyRegistry + Keychain(稳定开发签名策略)<br/>5. WP1 增量 ADR (含 CommandPolicy/Runner/DLP/IPC)"]
    P1A["Phase 1A 桌面助理内核 (3 周)<br/>1. QuickCommandPanel v1 (模式隔离 + Owner 感知抢占)<br/>2. 统一 SecretScanner (预编译正则) + L1/L2 门禁<br/>3. 5 个纯 Swift 微工具 (/tool jwt 显式直读剪贴板)<br/>4. 进程内只读查询 DTO (/svc /port 闭环)"]
    P1B["Phase 1B Local Bot Fast Path + MCP (2.5-3 周)<br/>1. Fast Path SSE 客户端 (含 127.0.0.1/[::1] 本地路由)<br/>2. Lane 串行队列 + 预算熔断 + 本地报错分类<br/>3. 运维修复提案卡 (对接面板自有确认遮罩)<br/>4. ReadOnlyQuerySocketServer (0600 UDS) + devpilot-mcp"]
    P2["Phase 2 协同壁垒 (5-6 周)<br/>Attention Radar + BreakScheduler 有界延后 + Profile B FTS5(trigram) + WP8 Doctor"]

    P0 -->|"双配置基线确立 + 图片懒加载达标"| P1A
    P1A -->|"面板回归 + L1/L2 安全门禁全过"| P1B
    P1B -->|"R-01..R-07 复测 ≤+15 MiB / ≤1% CPU"| P2
```

---

## 3. 对 `OD-1` .. `OD-5` 的工程裁决立场

以下裁决严格基于现有源码可行性、Swift 6 并发安全与资源门禁给出可证伪的工程结论：

| 决策编号 | 工程裁决 | 可证伪工程依据与附加前置条件 |
| :---: | :---: | :--- |
| **OD-1**<br>统一面板与快捷键 | **有条件支持 A（单键融合，但必须加装模式隔离层）** | 直接在 `ClipboardHistoryPanel` 上裸加前缀路由会触发 `ARCH-003` 的四重硬冲突（自毁抢占、失焦杀流、键位劫持、搜索退化）。**前置条件**：(1) `CombineLatest4` 改为 owner-aware 抢占并在面板内嵌确认 Overlay；(2) `.botSession` 模式关闭 `hidesOnDeactivate` 并释放 `⌘C` 给文本选区；(3) 仅在输入 `/svc ` `/port ` `/tool ` `@bot `（含尾部空格）或点击模式 Chip 时切模式，保障无前缀剪贴板搜索 100% 零退化；(4) 可选额外绑定 `@bot` 直达热键（通过 `GlobalHotKeyRegistry` 防冲突）。 |
| **OD-2**<br>Bot 默认推理优先顺序 | **反提案：采用“本地优先自动探测 + 云端显式 Opt-in”（修正版 A/B 折中）** | 规划推荐 A 虽附带“Privacy Strict 开关”，但若默认启用外部云端端点，极易违背 MacDevPilot 既有“默认关闭高敏/外联能力、显式开启后生效”的工程哲学（参见 `captureEnabled = false`、`enableTermination = false` `[实测基线]`）。**工程方案**：默认先探测本机回环 Ollama（`:11434`）/ MLX-LM（`:8080`，注意 `Info.plist` 需补 `[::1]` 例外与 `LoopbackHTTPProbe` 适配）；若本机无可用本地模型，引导用户在设置中显式配置并启用云端兼容 API（Key 存 Keychain，且必须先解决 `ARCH-009` 的 ad-hoc 重编 Keychain ACL 问题），外发云端端点永久强制经过不可跳过的 L2 脱敏 Diff 预览。 |
| **OD-3**<br>L1 混合含密文本处理 | **有条件支持 A，但须收窄边界并修正剧本 3 JWT 路径** | 60s 纯内存隔离区可显著缓解复制带 DSN/Token 报错堆栈的痛点，但必须施加三道硬约束：(1) **纯凭据**（私钥块、独立 API Key、独立 `Bearer`、独立 JWT、密码管理器来源）保持 100% 直接拒收，绝不进隔离区；(2) 隔离区严格独立于 `ClipboardHistoryRepository`（不进 `history.sqlite3`、不进 `entries` 主数组、硬上限 8 条 / 总计 `2 MiB`、到期单调时钟清零、系统休眠/锁屏立即清空）；(3) 修正 `ARCH-012` 剧本 3：`/tool jwt` 改为用户显式触发时直接从系统 `NSPasteboard` 读取当前项做本地瞬态解码（零后台采集、零落盘），不为了 JWT 放松纯密钥拒收红线。 |
| **OD-4**<br>Phase 2 雷达 vs V2 大主窗口顺序 | **强烈支持 A（轻量雷达前置，重型主窗口延至 Phase 3 懒加载）** | `[实测基线]` + `[统计推导/工程估算]`：现有 `SettingsWindowController` 为单窗口常驻，增加常驻多页大主窗口会叠加 SwiftUI 视图树、轮询订阅与额外内存占用（预计 `+15 ~ +25 MiB`），且与已安装的 Orca IDE 高度重叠；而轻量菜单栏 Attention Radar 走 `SameUserHookSocketServer`（零轮询 `DispatchSource`）+ 按需 `BreakScheduler` 有界延后，内存增量可控制在 `< 3 MiB`，投资回报与资源风险比远优于先做大主窗口。 |
| **OD-5**<br>可选 IM 远程桥接写操作边界 | **反提案：Phase 2 强制锁死 B（严格只读）；L1 确认卡延至 Phase 3 并需前置安全条件** | `[待业务与合规签署]` + 工程风险裁决：当前 `MacDevPilot` 尚无 Developer ID 签名与公证、无稳定 Keychain 信任链、无外部身份绑定与抗重放挑战应答协议；而 `ManagedTmuxController`（[ManagedTmuxController.swift:368-375](file:///Users/example/orca/workspaces/oh-my-tools/langouste/apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ManagedTmuxController.swift#L368-L375)）的 `prepareStop` 确认窗口当前硬编码为 **30 秒**（与规划设想的 IM **5 分钟**确认卡语义冲突，5 分钟窗口会大幅放大 TOCTOU 与状态漂移概率）。因此建议 Phase 2 仅交付 **B（严格只读简报与 `/status` 查询）**；只有在 Phase 3 补齐签名公证、单调 nonce 抗重放、配置摘要二次核验与独立短 TTL（≤ 60s）确认流后，再评估显式开关式的 L1 受信任服务启停。 |
