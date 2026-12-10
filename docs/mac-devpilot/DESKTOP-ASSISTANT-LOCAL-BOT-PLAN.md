# MacDevPilot 桌面智能助手与 Local Bot 规划（v2.0 对抗审计定稿版）

> **文档状态**：经 Run `run_d18b4fa1a8b3` 两轮异构多智能体对抗评审与 Coordinator Referee 源码核验定稿（基线提交 `bingooyong/plan-desktop-assistant-local @ c6a3060`，定稿日期 `2026-12-06`）。
> - **跨轮裁决台账（含全部 55+ 条缺陷与 7 条二次补丁反例闭环）**：[adversarial-audit-ledger.md](./desktop-assistant-audit/adversarial-audit-ledger.md)
> - **原始审稿档案索引（不可变只读存证）**：[rounds/README.md](./desktop-assistant-audit/rounds/README.md)
>
> **证据口径三分法（全篇强制执行）**：
> - **`[实测基线]`**：由源码读取、Swift/Python 编译复现或既有验收日志直接验证的事实；
> - **`[统计推导/工程估算]`**：依据源码契约、官方文档或数学推演得出的工期、容量、边界或风险推论，落地前须经测试证实；
> - **`[待业务与合规签署]`**：涉及出云政策、暂存策略、明文落盘、对外签名分发、外部宿主配置写入及隐私暴露等业务/合规拍板项（集中于 `Q-01 .. Q-12`），未签署前严禁越权编码。

---

## §1 仓库现实核验、修订基线与威胁模型

### 1.1 现有工程基线核验 `[实测基线]`

- **代码体量**：MacDevPilot 非测试源码约 `23,724` 行（`DevPilotCore` `15,906` 行、`MacDevPilot App` `7,796` 行、`DevPilotRunner` `22` 行），核心围绕原生 SwiftUI + AppKit 菜单栏服务托管、端口审计与进程终止、本地加密剪贴板辅助记录及 Smart Break 健康提醒构建。
- **既有执行与受控边界**：
  - `ProcessExecutor`、`CommandPolicy`、`ToolLocator`、`DevPilotRunner`、`LaunchAuthorizationBroker`、`SafeProcessTerminator` 组成单路径受控启动与停机体系；
  - `LaunchAuthorizationBroker.swift:82, 89` 采用**随机一次性 nonce + pending 状态登记 + 字段/对端身份比对**（最长 `30 s`），**并非密码学签名或 MAC**（修正 v1 文档术语偏差 `BF-012`）；
  - `CommandPolicy.swift:6-9, 133-163` 拒绝 Shell 名称与非 Node shebang（包括 `#!/bin/bash` 与 `#!/usr/bin/python3`），而 `ToolLocator.swift:95` 解析符号链接并覆写 `argv[0]` 会破坏 Python `venv` 的 `pyvenv.cfg` 定位；
  - `ManagedRunnerTransport.swift:267` 当前已排除服务 `stdout` 进入诊断日志，且 `OperationJournal.swift:105-111` 的 `PortAuditEvent` 写入路径不经过 `DiagnosticRedactor`，但 `OperationDiagnosticEvent`（`:90-91`）会触发脱敏。
- **已有性能优化与未闭环缺口**：
  - **空闲 CPU 修复事实**：提交 `f1c771c`（2026-11-20，见 `ServiceCatalogModel.swift:369-370, 377-380` 与 `ServiceCatalogPreferences.swift:67-71`）已落地等值门控配置缓存，使 `watchConfiguration`（50 服务基线）降至 `0.043%` CPU（开发窗口 `0.05%`），两个 600s 空闲窗口均值分别降至 `1.080%` 与 `0.873%`（主要由 `ServiceCatalogModel.swift:112-115` 的 2 秒轮询驱动）；`.trellis/tasks/11-18-macdevpilot-idle-cpu-loop` 仍为 `in_progress`；
  - **未覆盖的功耗风险**：全闭窗/菜单关闭留驻状态、主线程每 5 秒新建 `AVCaptureDevice.DiscoverySession` 的真实尖峰、`Clipboard` 开启全图片负载时的内存/CPU 至今仍为 **`NOT_RUN`**。
- **内存基线口径修正（纠偏 `BF-010` / `ARCH-004` / `BF-R2-007`）**：
  - [RESOURCE-ACCEPTANCE.md](../oh-my-tools-v2/RESOURCE-ACCEPTANCE.md#L7) 记录的 `37.73 MiB` 是 `2026-11-14` 短观察窗口（约 6 分钟、70 次 5s 采样）的**历史末次 RSS**，既**不是平均值**，也**早于 2026-12 剪贴板图片采集功能合入**，更未按 `phys_footprint` 核算；
  - 现行 `ClipboardCapturePolicy.swift` 允许单条目最高 `64 MiB` PNG（`64,000,000` 像素）叠加 `8 MiB` 文本（共 `72 MiB` 压缩荷载）；若直接按全尺寸 `NSImage` RGBA 位图解码，**单张即可达 `~244.14 MiB`、仅保留 4 张缓存峰值也可达 `~976.56 MiB`**（`BF-R2-007`），导致 v1 规划 `37.73 + 15 = 52.73 MiB` 门禁完全失效。
- **诊断正则回溯缺陷（`SEC-006` / `ARCH-012`）**：
  - `DiagnosticRedactor.swift:56-77` 每次调用从字符串重新编译 5 条 `NSRegularExpression`，且第 3–5 条（`:59-61`）在特定多行连续字符输入下呈近二次回溯：经沙盒计时复现，`4 KiB` 输入耗 `6.56 s`，`8 KiB` 起超过 `25 s`。该缺陷在扩充为任何全量 DLP/日志引擎前属 **Phase 0 P0 阻塞修复**。
- **代码签名与构建脚本现实冲突（`SEC-001` / `ARCH-009` / `BF-R2-005`）**：
  - `build-app.sh` 强制把 App 与 Runner 重签为 `ad-hoc`（`--sign -`），而 `scripts/package-release.py:63-78` 硬校验 `"Signature=adhoc" in signature.stderr.splitlines()`，非 ad-hoc 将直接抛 `ValueError`；
  - `ad-hoc` 重编导致 designated requirement（`cdhash`）每次重编变化，真实打击的是 **Keychain `SecItem` ACL 反复授权弹窗与 macOS 15.4+ 剪贴板读取授权**（纠偏 v1 对辅助功能 TCC 的错误归因：`Carbon RegisterEventHotKey` 并不依赖辅助功能 TCC）。

### 1.2 修订后的核心架构目标与非目标 `[待业务与合规签署]`

- **定位**：保持 MacDevPilot 作为**极致轻盈的 macOS 菜单栏控制面板**，通过**统一低冲突热键 HUD** 融合本地服务/端口直控、剪贴板隐私防护、零出网微工具与**单端点受控 `@bot` 本地诊断助手**。
- **严格非目标（Track A 明确剔除，避免重造第二个 Orca 或 Hermes）**：
  - 不做多轮长聊天客户端与持久人设/画像记忆库（砍掉 `SOUL.md`/`USER.md`/`MEMORY.md` 与 SQLite `FTS5` 长期存储）；
  - 不自建全机 Hook 共存安装器、自定义 `SKILL.md` / MCP Client、Phase 1 入站 MCP Server、ACP/Stream-JSON 多 CLI 自主编程编排器（重度编码任务交由 Orca 编排，状态告警通过既有 Hermes/OpenClaw **只出不进**外发）；
  - 不建设 V2 多页独立主窗口（砍掉 `WP6` Workspace DAG、`WP7` Container、`WP11` TLS；`WP10` 降格为 `@bot` 的脱敏日志只读输入源）；不建设 ToolDock 参数化 Deep Link、App Intents / Vision OCR、IM 远程 L1 写操作、自定义 `Cron`/`Heartbeat`。

### 1.3 信任域与架构边界图（Mermaid）

```mermaid
flowchart LR
    User["用户桌面焦点 (全局热键 HUD)"] -->|"命令或检索输入"| Router["命令前缀与模式路由 (A prime 契约)"]
    Clipboard["系统剪贴板 NSPasteboard"] -->|"采集拦截检查"| L1["Secret Guard L1 与 PNG/QR 过滤"]
    L1 -->|"安全条目"| SQLite["本地 history.sqlite3 (0o600/0o700)"]
    L1 -->|"含密拦截"| Slot["OD-3 B-prime 内存单槽 (64KiB / 60s 不上屏)"]

    Router -->|"精确 /svc /port"| Arbiter["ConfirmationArbiter 全局模态仲裁槽"]
    Router -->|"显式 /tool"| Micro["4 个零出网本地微工具 (附 transienttype)"]
    Router -->|"精确 @bot"| Egress["EgressGate 完整请求审查 (SHA-256 <= 16KiB)"]

    InMem["进程内只读快照 (Services/Ports/WP10 脱敏日志)"] -->|"只读上下文组装"| Egress
    Egress -->|"Strict: 敏感数据仅限 onDevice"| LLM["单一 OpenAI 兼容 HTTP 后端 (AsyncBytes SSE)"]
    LLM -->|"只读回答 / 结构化提案"| Arbiter
    Arbiter -->|"30s Nonce + 快照绑定 (禁用 Return)"| Core["ProcessExecutor 与 SafeProcessTerminator"]

    Orca["Orca Level 0/1/2 (只读投影与重任务委托)"] -.->|"Phase 2 轻量雷达 / 外部委托"| Arbiter
    Hermes["Hermes / OpenClaw (只出不进外发通知)"] -.->|"单向脱敏摘要"| Outbound["外部 IM 提醒"]
```

### 1.4 威胁模型与安全合同 v2 `[待业务与合规签署]`

> 修复 `SEC-004` 指出的 v1 安全合同 Layer 6 语义反转缺陷与资产漏报：明确**严禁未经人工二次核验的静默自动修复、隐式凭据外传与未绑定快照的系统动作执行**。

| 保护资产 | 主要威胁面 | 强制防御防线 | 残余风险与免责边界（`[待业务与合规签署]`） |
| :--- | :--- | :--- | :--- |
| **剪贴板数据与图片**（`history.sqlite3` / `Slot`） | (1) 混合图文绕过文本 L1、`tEXt` 元数据与 `otpauth://` QR 夹带；(2) 明文落盘与同 UID 读库；(3) 密码管理器漏标隐身复制 | Re-encode PNG 剥离辅助文本块 + `CIDetector` QR 拦截；磁盘图片默认关（`Q-06`）；单槽仅内存 `B+′`（或严格 `B`）不上屏（`Q-03`）；L1+L2 扩容（≥300 样本 `EXP-03`） | 若 `Q-09` 保持明文 SQLite 而非全库加密，同 UID 高权限进程仍具读取可能；未发标准 `transienttype`/`concealedtype` 标记的第三方密码管理器属盲区 |
| **Keychain 凭据与本地账本**（`CredentialStore` / `service-trust.json`） | `ad-hoc` `cdhash` 重编漂移致 Keychain ACL 失信弹窗（诱导习惯性点始终允许）；同 UID 篡改偏好账本 | Phase 0 定义 Dev/Test 自签 Profile + `--options runtime`（`EXP-01` 验证），发行签名定界入 `Q-10`；信任账本变更需显式高感知提示 | 同 UID 恶意本地软件对用户目录 JSON/UserDefaults 具备基础文件写权限，高敏感开关不得仅靠静默 JSON 授权 |
| **出站模型通信链路**（`EgressGate` → LLM） | (1) 本地 `127.0.0.1` 代理或 Ollama `:cloud` 悄悄转发公网（`SEC-018`）；(2) 只审剪贴板不审完整 JSON 请求；(3) 折叠/ANSI/控制字符诱骗盲签（`SEC-007`） | 强制三态 `EndpointTrustClass`（Strict 拒非 `onDevice`）；审查完整序列化 HTTP body 并绑定 `SHA-256`（`<=16 KiB`）；单向每轮随机占位符替换；`Text(verbatim:)` + 控制字符过滤 | 仅担保 MacDevPilot 自管载体与 `@bot` 请求载荷；**外部 CLI/Agent 自管对话历史及终端日志不在零落盘控制域内（`Q-08`）** |
| **进程控制与 UI 确认面**（`ProcessExecutor` / `Arbiter`） | (1) Prompt 注入诱导模型提案卡发起“困惑副手”误杀（`SEC-014`）；(2) 8 类确认竞态或 `Return` 连击误批准（`SEC-015`/`ARCH-003`）；(3) PID 重用竞态 | `ActionOrigin` + 跨轮来源真值表；`ConfirmationArbiter` 全局单一槽位；一卡一动作绑定确定性本地快照；生态保护白名单禁止一键杀停（Orca/Hermes/OpenClaw/limactl/ollama）；停机每步核 `ProcessIdentityStamp` + `cleanupPending`；禁 `Return` 执行 | POSIX 最后信号发送微秒窗口的物理极限 TOCTOU 客观存在（`REQ-017`），须在运行日志中保留实名过程痕迹 |

---

## §2 双轨演进架构与系统范围收敛

经两轮对抗交叉收敛，采纳 **Track A 主线交付 + Track B 条件准入** 模型（对应 `U-1` / `SCOPE-001`）：先在 Track A 用最小可验证增量上线高频桌面入口、安全网关与 Orca 轻量只读协同；任何可能制造高风险协议面、全机宿主配置碰撞或复杂子进程生命周期的能力全部收归 Track B，按明确门槛后置触发。

### 2.1 双轨全景与外部生态分工拓扑（Mermaid）

```mermaid
flowchart TB
    subgraph TA["Track A 核心快刀主线 (默认交付范围)"]
        P0["Phase 0 安全合同与架构前置"] --> P1A["Phase 1a 15s 确定性效率面板"]
        P1A --> P1B["Phase 1b 单端点只读 @bot (AsyncBytes SSE)"]
        P1B --> P1C["Phase 1c 确定性快照绑定提案卡"]
        P1C --> P2["Phase 2 Orca 只读雷达与有界健康联动"]
    end

    subgraph Ext["外部成熟工具协作边界 (零重造)"]
        ORCA["Orca (承接多 CLI 编排与主机全量 Agent Hook)"]
        HERMES["Hermes / OpenClaw (只出不进代发 IM 告警)"]
        TOOLDOCK["ToolDock 离线工作台 (仅无参切页打开)"]
    end

    subgraph TB["Track B 条件准入扩展轨 (1b 稳定后按门控解锁)"]
        S1["S1 受控外部 SKILL 消费"]
        S2["S2 WP12 独立进程 MCP Helper"]
        S3["S3 定时 Precheck 与触发器"]
        S4["S4 Zero-Orca 独立 UDS Hook 接收器"]
        S5["S5 Subprocess Stream-JSON/ACP 委托"]
        S6["S6 IM 入站只读投影 (无远程 L1 写)"]
    end

    P1C -.->|"重度多步骤编码任务委托"| ORCA
    P2 -.->|"Level 0 只读投影"| ORCA
    P2 -.->|"单向脱敏通知外发"| HERMES
    P1A -.->|"Tier B 工具打开入口"| TOOLDOCK
    P2 ==>|"若确认无 Orca 或产生明确独立消费者且通过对应 EXP"| TB
```

### 2.2 Track A 保留模块与外部系统明确切割矩阵

| 能力域 | Track A 定稿做法 | 明确的外部边界 / 裁剪项 | 依据 |
| :--- | :--- | :--- | :--- |
| **热键与入口** | 合并为单一低冲突命令面板（`A′`，详见 §3.1），复用 AppKit/SwiftUI 面板壳层 | 放弃双套独立热键冲突实现，统一归口 `GlobalHotKeyRegistry` | `ARCH-003`、`ARCH-009` |
| **服务与端口控制** | `/svc`、`/port` 直查直控，保留 `LaunchAuthorizationBroker` 30s nonce 与 `SafeProcessTerminator` | 仅增设「脱离界面显隐取消」与「生态保护白名单」 | `REQ-009`、`REQ-017` |
| **@bot 本地助理** | **1b 单一 OpenAI 兼容 HTTP 适配器**（Ollama / MLX-LM / llama.cpp / LM Studio 兼容）+ 进程内只读 Services/Ports/`WP10` 脱敏日志 DTO + ≤20 轮一键清零内存历史 | 砍掉多后端协议抽象、Lane 串行队列、熔断器、SQLite FTS5、`SOUL/USER/MEMORY`、MCP Client、`SKILL.md` 加载 | `SCOPE-005/006/019` |
| **微工具集** | 首批默认 **4 个纯本地零出网工具**：JSON、Timestamp、Base64/URL、显式 `/tool jwt`（待 `Q-07` 签署） | 砍掉 Cron/命名风格/Chmod/字数等弱相关小工具与 ToolDock 参数级 Deep Link | `SCOPE-009`、`ARCH-012` |
| **注意力雷达与健康** | **Phase 2 (`OD-4 A−`)**：仅消费 Orca Level 0 只读状态 + 单击聚焦；Smart Break 用有界软延后 | 砍掉 V2 多页主窗口（`WP6/7/11`）、自建 Hook 安装器（`SEC-019`）；Zero-Orca 支持入 Track B S4 | `SCOPE-004/013/017` |
| **远程与重任务** | 重编程交 **Orca**；告警通知交 **Hermes/OpenClaw（`OD-5 B−` 只出不进）** | 砍掉自建 ACP/Stream-JSON 委托与 IM 入站 L1 写确认卡；禁用 Cron/Heartbeat | `SCOPE-007/008/018/020` |

### 2.3 Track B 条件准入触发门控（`S1 .. S6` — `[待业务与合规签署]`）

只有当 **Track A 1b 发布稳定、且用户明确提出对应独立需求** 时，才可按下述前置门槛立项进入 Track B（未达条件严禁提前写入代码）：

1. **`S1` 受控外部 `SKILL.md` 消费**：须独立新建代码内容 `SHA-256` 清单与执行前重算屏障（不得复用配置层 `ServiceExecutionDigest`，`BF-002`），并处理 Prompt 注入隔离。
2. **`S2` WP12 只读 MCP Server Helper**：须有明确本机消费者，拆分为独立进程 Helper（不强制多进程直读主 SQLite，`ARCH-005`/`ARCH-007`），且通过 Presence 隐私单独签署（`Q-12`）。
3. **`S3` 定时触发与 Precheck**：须定义时区/DST/租约/`fail-closed` 冲突状态；探针优先 `DevPilotCore` 编译期内置实现，禁止绕过 `CommandPolicy` 放开任意 Python/Bash 脚本（`BF-003`）。
4. **`S4` Zero-Orca 独立 UDS Hook 接收器**：仅在无 Orca 的运行环境触发；强制**每实例随机短路径（UTF-8 < 104 B）+ 独占 `flock` + `O_NONBLOCK` 1 s 单调总截止 + 16 并发上限 + 严禁调用进程级 `umask`**（修复 `ARCH-002`/`BF-004/005/006`/`BF-R2-002`），通过 `EXP-02` 与 `EXP-05`，且不得未授权改写 Orca 托管配置文件（`Q-11`）。
5. **`S5` 子进程委托传输（ACP / Stream-JSON）**：仅当需要脱离 Orca 执行局部长任务时触发；必须实现**独立不丢帧控制通道（上限 64 满则 fail-closed 停机）+ 有界字节反压数据暂停通道（`BF-R2-001`）**、结构化 `BackendCapability`（强制区分无事前批准的 JSONL 流，如 Codex `BF-008`）、`cancelTurn` 与 `terminateSession` 状态分离（`BF-007`）、以及 `EXP-04` 验证。
6. **`S6` 远程 IM 只读投影**：严禁远程 L1 写操作；入站查询须单独定义身份验证与数据暴露范围，远端意图与本地 `LaunchAuthorizationBroker` 30s nonce 证明隔离兑换（`REQ-016`）。

---

## §3 交互与并发架构重构

### 3.1 `OD-1` `A′` 统一入口面板契约（修复 `ARCH-003` / `SCOPE-014` / `BF-R2-006`）

针对 `ClipboardPanel` 与命令面板的冲突，作以下强制架构重构（完整签署见 `Q-01`）：
1. **单热键统筹**：由全局唯一 `GlobalHotKeyRegistry` 统一管理（解决两套 Carbon handler `kEventHotKeyExclusive`、同步派发与内存泄漏分歧 `ARCH-009`）。
2. **精确命令 + 空格触发 & 低冲突逃生**：
   - 输入框须与**精确命令词加紧随空格**（`/svc `、`/port `、`/tool `、`@bot `）完全匹配才切换命令/Bot 模式，任何未完整前缀（如 `/etc/hosts`、`@gmail`）均直接回落为普通剪贴板历史搜索；
   - **修正 `BF-R2-006`**：承认对于极少数以字面 `/svc ` 开头的剪贴板历史条目，自动匹配仍会发生切换，因此放弃“100% 零劫持”伪声明，改由用户通过 **`⌃Tab` / `⌘K` / 可点击 Mode Chip** 一键显式切回「纯剪贴板检索模式」，完成历史过滤。
3. **辅助功能按键保留与多行输入**：
   - **严禁劫持原生 `Tab` 键**：保留 `Tab` 完整服务于 AppKit Key-View Loop 键盘无障碍焦点切换，模式切换绑定至 **`⌃Tab` / `⌘K` / Mode Chip**（采纳 W1 Round 2 修正）；
   - 输入组件支持多行 `NSTextView` 动态增高与 IME 组合态标识（`hasMarkedText()` 时禁止快捷键截获）；
   - **零破坏误触契约**：剪贴板模式下 `Return` 为复制粘贴；`@bot` 下 `Return` 发送（`⇧Return` 换行）；**所有高危系统操作（停服务、杀端口、批准提案卡）严禁绑定 `Return`**，必须使用清晰按钮点击并受 `400 ms` 防连击冷却控制。

### 3.2 全局 `ConfirmationArbiter`、显隐解耦与四态生命周期（修复 `BF-R2-003` / `REQ-009`）

针对 `ClipboardPanel.swift:66-73`（失焦异步自毁）、`PortsView.swift:166-180`（收窗连带取消动作）及 `CombineLatest4` `willSet` 竞态：

- **`ConfirmationArbiter` 全局模态仲裁器**：管理原子单一状态 `{owner, proposal}`；任意时刻全局只允许至多一个活跃审批/提案确认槽位存在（全交互面收敛至 `<= 3` 类确认面，`SEC-015`）。面板切入流式 `@bot` 会话或存在待审 `{owner, proposal}` 时，Delegate 覆盖失焦自毁逻辑，保证用户切到 IDE 核对代码或终端日志时面板不被销毁；仅在显式按 `Esc`（二次确认取消）或明确关闭动作后释放。
- **执行与显隐解耦（`REQ-009` 四态状态机）**：
  1. `hidePanel()`：仅收起视觉层 `NSPanel`，不打断已提交的执行中确认动作；`@bot` 进行中允许挂起继续流式完成或手动取消；
  2. `cancelActiveTurn()`：用户在 `@bot` 流式期按 `Esc` 或点击停止，立即触发唯一请求 `Task.cancel()`，进入空闲可重新输入状态，不杀害外围无关托管服务；
  3. `terminateSession()`：显式清空本次对话内存上下文并重置 `ActionOrigin` 链（若未来扩展子进程 `Track B S5` 则等待 `Process.terminationHandler` 与 OS 存活确认）；
  4. `finalizeConfirmedAction()`：经 `ConfirmationArbiter` 审批通过后的 `/svc` 停机或 `/port` 终止动作转交由 `SafeProcessTerminator` 独占监督完成（保留 `cleanupPending` 生命周期与 `ProcessIdentityStamp` 校验），严禁在 `PortsView.setVisible(false)` 时腰斩已确认动作。

### 3.3 Pull 型 `URLSession.AsyncBytes` WHATWG SSE 状态机（Phase 1b）

采纳 `BF-009` 与 `BF-R2-001` 交叉证伪教训：
- **弃用 `AsyncThrowingStream` 缓冲中转**：Phase 1b 单一 OpenAI 兼容 HTTPS 后端直接使用 `URLSession.shared.bytes(for:)` 返回的 pull 型 `AsyncBytes`（系统网络层背压直接反压至消费循环，**不存在 `.bufferingNewest` 丢控制事件隐患**）；
- **状态机帧解析**：内置轻量 WHATWG SSE 行状态机解析 `event:` / 多行 `data:` 拼接 / `[DONE]` 终止符，严禁将其与 4 字节长度头 JSON（`ManagedRunnerTransport`）或 NDJSON 混用；
- **有界流控**：强制「单在途请求、正文上限 `16 KiB`、单轮响应字符/时长预算上限、`Esc` 立即 `Task.cancel()`、最多 1 次短暂网络退避重试」。

```mermaid
sequenceDiagram
    participant U as "用户 (HUD 多行框)"
    participant EG as "EgressGate (请求审查)"
    participant CA as "ConfirmationArbiter (单槽)"
    participant NET as "URLSession.AsyncBytes (SSE)"
    participant CORE as "DevPilotCore (受控执行器)"

    U->>EG: "输入 @bot 诊断请求 (绑定本地只读 DTO)"
    EG->>EG: "EndpointTrustClass 校验 + 单向随机占位符脱敏"
    EG->>EG: "计算完整序列化请求 SHA-256 (<= 16KiB)"
    EG->>CA: "提交结构化摘要预览 (Text verbatim)"
    CA-->>U: "展示目的地类型与脱敏对比，等待点击确认"
    U->>CA: "批准出站 (校验 SHA-256 一致)"
    CA->>NET: "发起单在途 POST + pull 读取 SSE 字节流"
    NET-->>U: "增量展示只读诊断文本与提案卡 (ActionOrigin)"
    U->>CA: "主动点击批准单动作提案卡 (400ms 冷却 / 无 Return)"
    CA->>CORE: "派发本地确定性快照参数 + 30s Nonce (脱离窗体显隐)"
    CORE-->>U: "单步校验出生戳执行并记录 OperationJournal"
```

### 3.4 剪贴板内存模型重构与 Phase 2 雷达边界

- **磁盘模式图片降采样与懒加载（解决 `ARCH-004` + `BF-R2-007`）**：
  - 废除列表预加载全尺寸 PNG 解码方案：写入磁盘仍受上限保护，但展示层强制采用 **ImageIO（`CGImageSourceCreateThumbnailAtIndex`）按卡片视口尺寸生成缩略图**，并设置基于解码字节成本的 **`NSCache.totalCostLimit`**（非仅依赖 `countLimit`），在关闭 HUD 时立即释放临时解码位图；
  - 默认建议**在磁盘持久化模式下关闭图片落盘**（待 `Q-06` 拍板）。
- **Phase 2 Attention Radar 与 Smart Break 有界软延后（解决 `ARCH-010` + `REQ-004`）**：
  - Radar v1 仅做 **Orca Level 0 状态只读消费 + 一键焦点跳转**，零自建监听端口、零侵入宿主配置；
  - 将「Agent 审批等待」作为**独立的单工作周期单调封顶软延后（`boundedDeferral`）**，绝不写入代表无限抑制的 `SmartPauseReason` 集合，亦不覆盖锁屏、会议摄像头/屏幕镜像、unknown 等既有硬抑制条件；当用户关闭 Smart Break 时，确保 0 后台传感器、0 轮询残留（`R-02` / `R-07`）。

---

## §4 安全防护体系与隐私合规设计

### 4.1 构建签名矩阵与 `Keychain` 身份安定方案（`SEC-001` + `BF-R2-005` + `Q-10`）

为解决当前开发重编 `ad-hoc` 导致 Keychain ACL `cdhash` 频繁弹窗与 `scripts/package-release.py:75` 硬校验互斥问题，Phase 0 必须显式落实三层签名与测试配置矩阵：

| 构建通道 | 签名方式与权限特性 | `CredentialStore` 与权限行为 | 门禁验收方式 |
| :--- | :--- | :--- | :--- |
| **Dev / Test 本地开发** | 自签代码签名证书（环境变量 `DEVPILOT_SIGN_IDENTITY`）+ `--options runtime`（Debug 保留 `get-task-allow`） | 固定稳定 Team/Cert Designated Requirement；验证消除重编 Keychain ACL 重复弹窗 | **`EXP-01`**：临时 Keychain 连续重编 2 次实测验证，0 次重复授信弹窗 |
| **Package / DMG 打包** | 重构 `build-app.sh` 与 `package-release.py` 增加 `--signing-profile`（`self-signed` / `adhoc` / `developer-id`） | 未配置公证前不阻断个人本地闭环；若对外团队分发则必须选 `developer-id` + 公证（`Q-10`） | 验证 `package-release.py` `--signing-profile` 显式模式开关校验 |
| **`swift test` / Native Harness** | 无宿主 Bundle 执行环境不共享真实 App `SecCode` 身份 | 强制注入临时/内存隔离版 `MockCredentialStore`，严禁测试读取或污染用户系统登录 Keychain | 全单测隔离跑通且零读写用户 `~/Library` 凭据 |

### 4.2 `SecretScanner` L1 入库防护、PNG/QR 过滤与 `OD-3 B+′`（修复 `BF-001` / `SEC-005/008/009/010`）

1. **规则扩充与线性检出改造（Phase 0 P0）**：
   - 撤除原始“100% 拦截”伪承诺；扩充规则至覆盖 Bearer/API Key/Private Key (PEM)/JWT/数据库 DSN/主流平台 Webhook（GitHub/Slack/飞书/AWS 等），并在 **≥300 条合成语料库上完成 `EXP-03` 基线标定**，据此由 `Q-08` 冻结可验证漏检与误报率上限；
   - **L1 禁用裸高熵直接拦截**（避免误伤 Git SHA、UUID、哈希值及 `SEC-010` 冲突），高熵字符串仅作为 UI 弱警示标签（若留存在普通条目中），不触发强制拒收。
2. **混合图文与图片元数据链路加固（修复 `BF-001`）**：
   - 保持 `.trellis/spec/mac-devpilot/native/clipboard.md:24` 单条目图片优先逻辑的同时，**在 `ClipboardPasteboard.swift:142-146` 废除 `rawData` PNG 直存快路径**，强制对落盘 PNG 执行两道过滤：(a) 经 `ImageIO` 重编码彻底剥离 `tEXt`、`iTXt`、`zTXt` 辅助文本元数据块；(b) 使用 `CIDetector` 本地扫描图像二维码，**检出 `otpauth://`（TOTP 种子）直接拒收**；
   - 明确书面约束：**L1 入库担保范围仅涵盖合法纯文本、PNG 辅助文本元数据块及检出范围内的 QR 载荷**，不承诺扫描任意复杂图片内置像素文字（OCR 已裁除）或第三方密码管理器刻意未发标准隐私标记的数据。
3. **`OD-3` 含密拦截交互收敛（推荐 `B+′`，见 `U-2` / `Q-03`）**：
   - 维持含密条目 **100% 拒收入 `history.sqlite3`** 底线不变；
   - 拦截触发时启用 **`B+′` 零屏幕暴露单槽模型**：进程内开辟至多 **1 个单槽内存缓冲（上限 `64 KiB`、单调时钟 `60 s` TTL、面板关闭立即字节清零）**，绑定触发时刻的 `rejectedChangeCount`（彻底解决用户紧接着复制新项 B 或权限切换引起的 `BF-R2-004` 竞态）；顶部仅展示无密元数据提示条（如 `已拦截疑似 API 凭据 · 脱敏并复制 · 脱敏后问 Bot`），**绝对禁止在界面任何控件渲染原密明文**；用户点击动作直接消费该内存槽执行强校验脱敏（复核 `L1+L2` 无残留才准放行），写回系统剪贴板强制附加 `org.nspasteboard.transienttype` 与自写来源 marker。
   - 若用户合规在 `Q-03` 选择“严格零容忍任意暂存”，则直接回退为**严格 `B`（命中即彻底丢弃、不留提示动作）**。

### 4.3 `DiagnosticRedactor` 线性重写与 `EgressGate` 出站全载荷门禁（修复 `SEC-006/007/018`）

- **`DiagnosticRedactor` 线性时间重构（Phase 0 阻塞）**：
  - 将 5 条正则改为 `static let` 进程启动一次预编译，并拆分 `DiagnosticRedactor.swift:59-61` 中产生指数/二次回溯的嵌套可选分支、前置通配符与贪婪结尾，转换为确定性线性扫描或按行拆分有界长度扫描（`100 ms` 内处理 `4 KiB / 8 KiB / 64 KiB`，见 `EXP-06`）；补全裸密钥覆盖并明确外部 Agent 日志免责边界（`Q-08`）。
- **`EgressGate` 完整请求绑定（Phase 1b 核心）**：
  - 审查对象不再局限于源剪贴板条目，而是**即将发送的完整序列化 HTTPS 请求 JSON Payload**（确保路径、环境变量、系统提示、用户输入拼装后全部经过检测）；
  - 替换策略从“可逆回填还原原密”改为**不可逆每轮随机占位符替换（如 `<REDACTED_SECRET_#1>`）**，断绝提示注入诱导回写外泄路径；
  - 使用 **`Text(verbatim:)` + Unicode 控制字符/BiDi 双向控制符/ANSI 转义序列清洗** 渲染脱敏后的结构化请求摘要预览，对整包字节计算 `SHA-256` 并绑定用户点击确认，若审批后负载有任何改动或超 `16 KiB` 立即失效拒发。
- **三态 `EndpointTrustClass`（`OD-2` 显式数据类别路由，`Q-02`）**：
  - 所有配置推理端点必须经用户显式分类为 **`onDevice`**（纯本地芯片执行模型，如已核验本地 GGUF/MLX 模型且无远程转发）、**`privateGateway`** 或 **`publicCloud`**；
  - `Info.plist` 允许 `NSAllowsLocalNetworking`，但严禁开启 `NSAllowsArbitraryLoads`；
  - 涉及**剪贴板、系统日志、截图**等潜在高敏上下文时，**默认仅允许送往显式声明 `onDevice` 的端点**（Strict 模式拒收带 `:cloud` 远程标签的本地 Ollama 或回环中继代理），若无可用本地端侧模型则明示阻塞报错引导配置，**绝不静默降级至云端**。

### 4.4 `ActionOrigin` 来源传播、提案卡护栏与微工具收敛（`SEC-011/014` / `Q-07`）

- **替代 `isTaintedSession` 的动作侧溯源真值表（`REQ-008`）**：
  - 废弃“单轮触及外源输入即永久整会话标污”的粗糙 `isTaintedSession`，转为**每条动作独立追踪 `ActionOrigin`（`userLiteral` / `localReadOnlyTool` / `clipboardFiltered` / `modelProposal`）** 与跨轮次传播规则：一旦某轮回答参考了未信任外部文本（如受管错误日志或剪贴板异常报文），其衍生出的所有 `modelProposal` 自动锁死**必须经由 `ConfirmationArbiter` 人工快照核验后方可执行**。
- **提案卡单步快照防篡改护栏（`SEC-014`）**：
  - 一张卡片严格对应一个固定可执行意图，动作参数（如 `serviceID`、`PID`、`birthTimestamp`）**由 MacDevPilot 依据当前确定性本地状态直接装订，模型输出无权覆写或注入自由命令行文本**；
  - 置入高危生态进程保护白名单（`Orca`、`Hermes`、`OpenClaw`、`limactl`、`ollama` 等）：提案卡禁止生成直接终止上述底座的动作；
  - 停机全过程严格遵循 `REQ-017`：每步向单个正 PID 发送 `SIGINT` → `SIGTERM` → `SIGKILL` 前实时核对 `ProcessIdentityStamp`（启动时间戳），禁止对未知后代调用负 PID 进程组杀停。
- **Phase 1a 微工具收敛（`U-3` / `Q-07`）**：
  - 默认交付 **4 个本地零出网高频微工具**：`JSON Formatter`、`Timestamp Converter`、`Base64 / URL Encoder-Decoder`、以及 **显式 `/tool jwt` 本地只读解析器**；
  - 为彻底解决 L1 #6 规则拒收纯 JWT 导致原剧本 3 不可达的问题（`ARCH-012` / `REQ-019`），`/tool jwt` 仅在用户主动触发命令时一次性瞬时读取系统剪贴板、在内存完成 Header/Payload（不含签名私钥）结构化展示，**不落盘、不进入普通剪贴板历史、不缓存**；全部微工具执行“回写剪贴板”操作均打上 `org.nspasteboard.transienttype` 与自写 marker。

---

## §5 分阶段路线图、工作量边界、攻击面预算与门禁矩阵

### 5.1 渐进实施阶段与攻击面预算 `[统计推导/工程估算]`

> 明确遵循 `SCOPE-011` 与 `BF-010` 审稿要求：以下工期均基于 Track A 裁撤重冗余后的工作量作工程估算（非历史实测数字），且所有阶段同步受限于**新增攻击面预算硬上限**。

| 阶段 | 核心交付与改造范围 | 预估工期 `[工程估算]` | 攻击面预算上限（每阶段增量） | 进入下一阶段硬门禁 |
| :--- | :--- | :---: | :--- | :--- |
| **Phase 0**<br>安全合同与底座前置 | 1. 签署 `Q-01..Q-12` 与冻结《§1.4 威胁模型与安全合同 v2》；<br>2. 代码签名矩阵 + `EXP-01` 验证通过；<br>3. `DiagnosticRedactor` 线性化重构（`EXP-06`）；<br>4. 扩充 L1/L2 `SecretScanner` 至 `>=300` 合成语料（`EXP-03`）+ PNG 重编码与 QR 过滤；<br>5. 剪贴板 ImageIO 缩略图懒加载与 `totalCostLimit`；<br>6. `GlobalHotKeyRegistry` + 目录级 `DispatchSource` + `ConfirmationArbiter`；<br>7. 重测全闭窗、5s `AVCaptureDevice` 与图载双配置基线（区分 `RSS` / `phys_footprint`） | **~2 周** | **0 新增信任面**（专注清理既有隐患与对齐基础设施） | `Q-01..Q-12` 全签署；`EXP-01/03/06` 全通过（`>=300` 样本达标、正则 `<100 ms`）；`R-01..R-07` 当前构建同负载新基线冻结 |
| **Phase 1a**<br>确定性桌面效率面板 | 1. `QuickCommandPanel` 统一壳层（多行 IME 输入、`⌃Tab`/`⌘K`/Mode Chip + 纯检索逃生开关、禁破坏动作走 `Return`）；<br>2. `/svc`、`/port` 确定性直控 + 四态分离显隐解耦；<br>3. 4 个本地微工具（含显式直读 `/tool jwt`）；<br>4. 拦截条 `OD-3 B+′`（或严格 `B`）闭环 | **~1.5 周** | Outbound = **0**<br>Inbound = **0**<br>Subprocess 种类增量 = **0**<br>确认面总计 **`<= 2`** | 面板开关 10 次后内存/CPU 严格回落同配置基线（`R-03`）；PNG `tEXt` 与 `otpauth://` 合成对抗样本全截获；`Tab` 焦点循环可用 |
| **Phase 1b**<br>单端点只读 `@bot` 助理 | 1. 单一 OpenAI 兼容 HTTPS 适配器 + `URLSession.AsyncBytes` WHATWG SSE 状态机；<br>2. 进程内只读 Services / Ports / `WP10` 脱敏日志 DTO；<br>3. 完整请求 `EgressGate`（`SHA-256 <= 16 KiB` + 不可逆占位符 + `Text(verbatim:)`）与 `EndpointTrustClass`；<br>4. 内存 ≤ 20 轮会话历史（一键清空、不落盘） | **~2 周** | Outbound = **1**（单 HTTPS）<br>Inbound = **0**<br>Subprocess 种类增量 = **0**<br>确认面总计 **`<= 3`** | Strict 模式对 `:cloud` / 无宣言本地转发拦截率 100%；`Esc` 立即取消网络读取；短/长对话不触发 `R-05` 内存漂移 |
| **Phase 1c**<br>安全动作提案闭环 | 1. `ActionOrigin` 溯源与跨轮传播真值表；<br>2. `@bot` 仅生成绑定本地确定性快照的单动作提案卡（复接既有 `/svc` 与 `/port` 控制面，受生态白名单与 400 ms 冷却约束） | **~1 周** | **0 新增**（全复用 1a 控制面与 `Arbiter`） | 模型注入篡改参数尝试 100% 被本地快照校验拒收；逐级 PID+出生戳停机通过合成测试 |
| **Phase 2**<br>Orca 雷达与有界健康联动 | 1. **Radar v1 (`OD-4 A−`)**：Orca Level 0 只读投影与一键切换；<br>2. **Smart Break**：`@pendingAgentApproval` 单周期有界 `boundedDeferral`；<br>3. Hermes/OpenClaw 单向脱敏通知外发（`OD-5 B−` 只出不进） | **~1–1.5 周** | Outbound = **复用外发桥 / 0 新入站**<br>Inbound = **0** | 关闭 Smart Break 30 分钟观测 `0` 传感器 `0` 轮询残留（`R-02`/`R-07`）；2h+8h 长稳 `R-06` 回归绿灯 |
| **Track B (`S1..S6`)**<br>条件扩展（按需单批评估） | 仅在 Zero-Orca 场景或出现明确第三方消费者时依次独立评审启动 `S1..S6` | **独立排期** | 每项开启须独立审 `BF-R2` 与 `EXP` 清单 | 满足 §2.3 各自硬前提及独立合规增量签署 |

### 5.2 阶段演进依赖图（Mermaid）

```mermaid
flowchart LR
    P0["Phase 0 前置签署/签名/线性正则/图懒加载"] -->|"EXP-01/03/06 与 Q-01..12 全绿"| P1A["Phase 1a 15s 本地控制与 4 微工具"]
    P1A -->|"R-03/BF-001 回归通过"| P1B["Phase 1b 单端点只读 @bot (AsyncBytes)"]
    P1B -->|"EgressGate SHA-256 与 Strict 测试通过"| P1C["Phase 1c 快照绑定单动作提案卡"]
    P1C -->|"ActionOrigin 与停机阶梯测试通过"| P2["Phase 2 Orca 只读雷达与有界 SmartBreak"]
    P2 -.->|"出现独立消费者或 Zero-Orca 需求"| TB["Track B 条件解锁 (S1..S6)"]
```

### 5.3 资源验收、真实设备验证与 Phase 0 最小实验矩阵（`EXP-01 .. EXP-06`）

所有资源数据必须按 [RESOURCE-ACCEPTANCE.md](../oh-my-tools-v2/RESOURCE-ACCEPTANCE.md#L13-L23) 的 `R-01..R-07` 执行：同配置同构建分组测量，严格区分 `RSS`（Resident Set Size）与 `phys_footprint`（Physical Footprint），分别记录**剪贴板关闭**、**剪贴板开启 + 50 张混合图片（含大图）**、**面板全闭后 5 分钟留驻**以及 **5s `AVCaptureDevice` 检查开启**下的均值、P95 与峰值。Phase 0 的实证闭合实验详见 [adversarial-audit-ledger.md §8](./desktop-assistant-audit/adversarial-audit-ledger.md#L194-L207)：
- **Track A 必跑（进 Phase 1 前阻断）**：`EXP-01`（签名与临时 Keychain ACL 弹窗实测）、`EXP-03`（≥300 条合成语料 `SecretScanner` 检出率/误报率基线）、`EXP-06`（`DiagnosticRedactor` `4/8/64 KiB < 100 ms` 回归测试）。
- **Track B 条件解锁时运行（Track A 阶段跳过）**：`EXP-02`（Hook shim 冷启与 1s 总截止）、`EXP-04`（受控目录委托 `claude -p --bare` 隔离试验）、`EXP-05`（宿主配置副本往返与 CAS 并发校验）。

---

## §6 用户拍板签署清单（`U-1 .. U-5` 与 `Q-01 .. Q-12`）

> **签署记录（2026-12-10）**：项目所有者确认 `Q-01 .. Q-12` **全部采纳下列各项的推荐方案**：Track A 主线；`A′` 单热键 + 4 个微工具（含显式 `/tool jwt`）；`OD-2` 按数据类别分层出云（敏感上下文仅 `onDevice`）；`OD-3` 采用 `B+′`；磁盘模式默认关闭图片落盘；`OD-4 A−`；`OD-5 B−`；免责外部 Agent 自管日志，并以 `EXP-03` 实测结果冻结 L1/L2 阈值；`0o700/0o600` 明文 `history.sqlite3`；Dev/Test 自签 Profile；Track A 零修改外部宿主配置；关闭 WP12 入站 MCP 与 Presence 导出。Phase 0 实施任务见 `.trellis/tasks/12-10-desktop-assistant-phase0/`。

以下为已签署的 12 项业务与合规决策原文（推荐项即签署结论）（完整多方立场推演详见 [adversarial-audit-ledger.md §7 & §9](./desktop-assistant-audit/adversarial-audit-ledger.md#L180-L226)）：

1. **`Q-01` (`OD-1` / `U-4`)**：确认采用 **`A′` 单热键融合**（精确命令空格 + `⌃Tab`/`⌘K`/Chip + 纯检索逃生开关），还是改为**双独立热键**彻底拆开剪贴板与命令。
2. **`Q-02` (`OD-2` / `REQ-013`)**：确认**按数据类别显式分层出云**（剪贴板/日志/截图默认只走声明 **`onDevice`** 端点，Strict 绝不静默云回退；普通自由问答可用已授权网关）及允许的外部云白名单范围。
3. **`Q-03` (`OD-3` / `REQ-001` / `U-2`)**：在 **`B+′`**（推荐：单槽 `64 KiB / 60 s` 内存、绑定 `changeCount`、原文不上屏、仅允许二次强脱敏复用）与 **严格 `B`**（命中即彻底丢弃无缓冲）之间二选一；**禁止恢复原始不受控 60s 多条明文隔离区 `A`**。
4. **`Q-04` (`OD-4`)**：确认 **`A−`**（Phase 2 仅用 Orca Level 0 只读投影，放弃 V2 多页主窗，将独立 UDS 留待 Track B S4）还是维持自建监听/多页窗。
5. **`Q-05` (`OD-5` / `REQ-016`)**：确认 **`B−`**（IM **只出不进**，通过 Hermes/OpenClaw 外发只读脱敏摘要，彻底移除入站 L1 写确认卡），或将远程只读投影明确划归远期 Track B S6。
6. **`Q-06` (`REQ-002` / `BF-001`)**：确认磁盘持久化模式下默认**关闭图片自动落盘**，还是保留开启并接受以 ImageIO 重编码剥离 PNG 辅助块 + `otpauth://` QR 过滤后的窄化文本保障域声明。
7. **`Q-07` (`REQ-003` / `REQ-019` / `U-3`)**：拍板 Phase 1a 微工具边界（推荐 **4 个**：JSON / Timestamp / Base64+URL / 显式瞬态直读剪贴板仅本地展示的 `/tool jwt`，或 3 / 5 个）及回写必须标 `transienttype` 不进历史。
8. **`Q-08` (`REQ-020` / `EXP-03`)**：签署零落盘/脱敏承诺仅覆盖 MacDevPilot 自管载体与出站包（**免责外部 Agent 自管日志**），并在 `EXP-03` 300 样本测试后冻结 L1/L2 可接受漏检率与漏放应急响应流程。
9. **`Q-09`（存储加密）**：确认个人本机使用是否接受 `0o700/0o600` 文件隔离的明文 `history.sqlite3`（`@bot` ≤20 轮纯内存不清盘），还是必须升级 SQLCipher 全库加密与明确 TTL 自动清理周期。
10. **`Q-10`（发布签名，`U-5`）**：确认本机自用期先按 Dev/Test 自签 Profile（`EXP-01` 验证）运行并改造 `package-release.py --signing-profile`，还是需立刻配齐 Apple Developer ID + Notarization 团队分发链路。
11. **`Q-11`（外部配置写权限）**：明确 Track A **零修改**任何 Orca / Hermes / Claude / Codex / Gemini 用户配置，以及若未来解锁 Track B S4 的书面修改授权范围。
12. **`Q-12`（本机 MCP 与 Presence）**：明确 Track A **完全关闭** WP12 入站暴露与 Presence 导出，仅作为未来 Track B S2 独立 Helper 的独立隐私审批条目保留。

---

## §7 外部参考文献核验与访问基准说明 `[统计推导/工程估算]`

依据 `SCOPE-022` 与 `BF-007/008/009` 审稿要求，所有引用外部协议、竞品及安全事件均剥离为具备原始来源的可比参考，严禁以静态估算值顶替实机指标：
- **Agent Client Protocol (ACP) 取消语义**：仅作用于当前 Prompt Turn，不能等价于进程存活清理；[Agent Client Protocol](https://agentclientprotocol.com/)（用于未来 Track B S5 状态机隔离设计，核验日期 `2026-12-06`）。
- **OpenAI Non-interactive / Streaming Responses & WHATWG SSE**：`codex exec --json` 为单向事件流无交互审批屏障，SSE 多行帧非 NDJSON；[OpenAI Non-interactive](https://developers.openai.com/codex/noninteractive)、[Streaming API Responses](https://developers.openai.com/api/docs/guides/streaming-responses)、[WHATWG Server-Sent Events](https://html.spec.whatwg.org/multipage/server-sent-events.html)（核验日期 `2026-12-06`）。
- **安全事件与基准数字纠偏（`SCOPE-022`）**：原 v1 引用的 Snyk ToxicSkills 数据经 Round 1 核验摘要存在统计口径差异（检索摘要显示为 `341` 个恶意技能与 `1,467` 个含漏洞或恶意技能，非原表笼统 `1,184+`），如在公开汇报引用须附原文 URL 与访问日期；外部软件冷启动与内存对比仅用于定位阶段预算量级，均不作为 MacDevPilot 实测断言。
