# MacDevPilot 桌面智能助手 + Local Bot 规划：对抗性审计与终裁台账（`adversarial-audit-ledger.md`）

> **关联文档**：
> - **修订定稿主规划（v2.0）**：[DESKTOP-ASSISTANT-LOCAL-BOT-PLAN.md](../DESKTOP-ASSISTANT-LOCAL-BOT-PLAN.md)
> - **原始轮次封存索引（含 SHA-256 与行数）**：[rounds/README.md](./rounds/README.md)
> - **方法论参照**：`/Users/example/Documents/obsidian-vault/obsidian/00-vibecoding/orca/Orca 多Agent需求沟通与对抗评审指南.md`

---

## 1. 审计编排回执与轮次汇总（Run `run_d18b4fa1a8b3`）

- **审计基线**：分支 `bingooyong/plan-desktop-assistant-local @ c6a3060`（与 `main` 同步），见 [00-repo-baseline-snapshot.md](./rounds/00-repo-baseline-snapshot.md)。
- **隔离纪律**：只读快照 + 单轮单文件隔离写入 + 零实机运行态凭据/私有配置访问 + 口径三分法（`[实测基线]` / `[统计推导/工程估算]` / `[待业务与合规签署]`）。

| 轮次 | 角色与分工 | 运行模型 | Task ID | Dispatch ID | 最终状态 | 产出归档（[校验索引](./rounds/README.md)） | 核心量化统计 |
| :---: | :--- | :--- | :--- | :--- | :---: | :--- | :--- |
| Stage 0 | Coordinator 基线建档 | — | — | — | 封存 | [00-repo-baseline-snapshot.md](./rounds/00-repo-baseline-snapshot.md) | 23 行 / 3,505 B |
| Round 1 | W1 系统与 Swift 6 架构师 | `antigravity/gemini-4-neon` | `task_38cd7ccee141` | `ctx_be2f7d6cf41c` | `succeeded` | [01-round1-gemini-arch.md](./rounds/01-round1-gemini-arch.md) | `ARCH-001..012`（7H / 4M / 1L = 91 分） |
| Round 1 | W2 需求澄清与形式化反例 | `codex/gpt-6.1-sol` | `task_a22fea231e52` | `ctx_138ad674d971` | `succeeded` | [02-round1-gpt-bugfinder.md](./rounds/02-round1-gpt-bugfinder.md) | `REQ-001..020`；`BF-001..012`（2H / 9M / 1L = 66 分） |
| Round 1 | W3 红队安全 & 范围 Critic（初次尝试） | `antigravity/claude-opus-5-5` | `task_906c78947603` | `ctx_5910824c73b1` | `stopped` | 无写入 | 触发第三方 5 小时配额 429，零文件修改即干净终止 |
| Round 1 | W3 红队安全 & 范围 Critic（同任务切换模型重跑） | `claude/fable`（GLM-5.4） | `task_906c78947603` | `ctx_656c2cd445fd` | `succeeded` | [03-round1-claude-redteam.md](./rounds/03-round1-claude-redteam.md) | `SEC-001..021`（7H/12M/2L）；`SCOPE-001..022`（8H/13M/1L）；`EXP-01..06` |
| Round 2 | W1 架构师交叉质证与辩护 | `antigravity/gemini-4-neon` | `task_8eac6798d70f` | `ctx_8289eca50f74` | `succeeded` | [04-round2-gemini-rebuttal.md](./rounds/04-round2-gemini-rebuttal.md) | 38 条机读裁决（34 `confirmed` / 0 `false-positive` / 4 `disputed`）；五大交锋修订 |
| Round 2 | W2 交叉证伪与收敛矩阵 | `codex/gpt-6.1-sol` | `task_cfc036f5fbd9` | `ctx_47b29ac26e29` | `succeeded` | [05-round2-gpt-crossaudit.md](./rounds/05-round2-gpt-crossaudit.md) | 62 条裁决；7 条 Round 2 补丁反例 `BF-R2-001..007`（1H/6M = 40 分）；25 行收敛矩阵 |
| Round 2 | W3 红队复核与范围收口 | `claude/fable`（GLM-5.4） | `task_f6275fa23e36` | `ctx_d95741d71f1c` | `stopped`（完整落盘后周限额收口） | [06-round2-claude-rebuttal.md](./rounds/06-round2-claude-rebuttal.md) | `ARCH` 11 `confirmed` / 1 `disputed`；`BF` 12 `confirmed`；Track A/B、`B+′`、`C-01..19` |

---

## 2. Round 2 退出门禁裁决与 Referee 独立源码核验

### 2.1 退出门禁裁决：**在第 2 轮干净收口（不开启 Round 3）**

依据控制方法论（标准 2 轮、上限 3 轮；共识即可提前终止）：
1. **无事实层面 High 技术僵局**：三方仅存一条 `ARCH-001` 子论断争议，已由 W2 与 W3 各自在本机 Swift 6 工具链实测证伪，W1 亦已在 Clash A 认输并重写流控架构。
2. **补丁新增漏洞已全部捕获**：W2 在 Round 2 对 W1/W3 首轮修复建议揪出的 7 条新反例（`BF-R2-001..007`）均具备精确源码/协议推演，已全部转化为 Plan v2.0 的架构约束。
3. **剩余分歧均属产品边界与合规决策**：`U-1..U-5` 无法靠第 3 轮纯技术模型辩论自动决定，必须交给项目所有者签署（`Q-01..Q-12`）。

### 2.2 Referee 直接源码复核摘要

| 核验目标 | 直接观察到的源码与行号 | 终裁归属 |
| :--- | :--- | :--- |
| 发布脚本签名断言 | `apps/mac-devpilot/scripts/package-release.py:63-78` 强制断言 `"Signature=adhoc" in signature.stderr.splitlines()`，非 ad-hoc 将 `raise ValueError` | 确认 `BF-R2-005`（Med）：Phase 0 签名改造必须显式区分 Dev/Test/CI-Release 三套签名配置，禁止只改文档口头换自签。 |
| 诊断脱敏器正则与回溯 | `DiagnosticRedactor.swift:56-62, 76-77` 每次调用重新编译 5 条 `NSRegularExpression`；第 3 条含多层可选分支与贪婪结尾 | 确认 `SEC-006`（High，原 `ARCH-012` Low 升格为 High）正则缺陷，同时确认 **当前现存路径仅连到 `OperationJournal.append(_ event: OperationDiagnosticEvent)`（`:90-91`）**，收窄现存端口审计攻击链。 |
| 端口审计日志与服务标准输出 | `OperationJournal.swift:105-111` 写 `PortAuditEvent` 不经 `sanitize`；`ManagedRunnerTransport.swift:267` 不把服务 stdout 写入诊断事件 | 确认 `BF` / `05 §3.4` 收窄结论：`SEC-006` 现存可触发面未贯穿所有端口审计，但在 L2 或未来日志入口复用前属 P0 阻塞修复项。 |
| 剪贴板面板失焦即销毁 | `ClipboardPanel.swift:66-73, 89-90` `windowDidResignKey` 异步 `Task` 判断 `!panel.isKeyWindow && !NSApp.isActive` 即 `self.close()`，且设 `hidesOnDeactivate = true` | 确认 `ARCH-003` + `BF-R2-003`（Med）：仅改 `hidesOnDeactivate = false` 不足以在 `@bot` 切窗或审批弹窗时保活。 |
| 端口视图可见性绑定取消 | `PortsView.swift:166-180` 在 `setVisible(false)` 时调用 `pollingTask?.cancel()`、`cancelRefresh()`、`cancel()`、`closeDetails()` | 确认 `ARCH-003` + `BF-R2-003`（Med）+ `REQ-009`：确认后的动作及 `@bot` 请求必须与面板可见态完全解耦。 |
| 图片快路径绕过文本元数据检查 | `ClipboardPasteboard.swift:142-146` 在 `ClipboardCapturePolicy.permitsImage` 通过后直接以 `rawData` 返回 `ClipboardImage` | 确认 `BF-001`（High）：合并图文或 PNG `tEXt`/`iTXt`/`zTXt` chunk 可绕过文本 L1 策略直接入库。 |

### 2.3 两项被证伪 / 收窄的原声称（Referee 最终定性）

| 编号 | 原声称（Round 1） | 交叉证伪与源码核验 | 终裁结论 |
| :---: | :--- | :--- | :--- |
| **`ARCH-001` 子论断** | W1 声称：`AsyncThrowingStream` 非 `Sendable`，返回它无法通过 Swift 6 严格并发编译 | W2/W3 使用 `xcrun swiftc -swift-version 6 -strict-concurrency=complete -warnings-as-errors` 实测可通过；SDK `_Concurrency.swiftmodule:1460` 声明 `extension AsyncThrowingStream: @unchecked Sendable where Element: Sendable` | **Sub-claim `false-positive`**；`ARCH-001` 其余 3 项（无界缓冲、actor 阻塞 I/O、进程退出/SIGTERM 语义）**维持成立**，综合等级调为 `Med`（仅当未来启用 Track B S5 子进程流式协议时触发）。 |
| **`SEC-006` 现存攻击链** | W3 Round 1 声称：受管服务恶意 stdout 可经日志直接通过 `DiagnosticRedactor` 卡死现存全量端口审计链路 | 源码核验显示 `ManagedRunnerTransport.swift:267` 已屏蔽 stdout 进入诊断通道，且 `OperationJournal.swift:105-111` 的 `PortAuditEvent` 路径不经 `DiagnosticRedactor` | **`partially-valid`（现存攻击链收窄）**；但 `DiagnosticRedactor.swift:59-61` 的二次/近二次正则回溯在 4 KiB 耗时 6.56 s、8 KiB 超 25 s 完全真实，因此**升级 `ARCH-012` 为 `High`** 并在 Phase 0 强制线性化重构。 |

---

## 3. Round 2 新增补丁反例全吸收记录（`BF-R2-001 .. BF-R2-007`，总计 40 分）

| 编号 | 级别(分) | 被证伪的 Round 1 修复补丁 | 反例 / 竞态根因 | Plan v2.0 强制修正策略 |
| :--- | :---: | :--- | :--- | :--- |
| **`BF-R2-001`** | **High (10)** | W1 `ARCH-001` 补丁：`.bufferingNewest(256)` 防止内存无限增长 | 背压期间最新流式 delta 顶掉队列前端的 `approvalRequested` / `finished` 不可丢控制事件，导致批准卡片永久挂死 | **Track A 1b** 废弃缓冲队列模型，改用 pull 型 `URLSession.AsyncBytes` + WHATWG SSE 状态机；未来 **Track B S5** 强制采用「独立不丢帧控制通道（上限 64 满则 fail-closed 停机）+ 有界字节暂停数据通道」。 |
| **`BF-R2-002`** | **Med (5)** | W1 `ARCH-002` 补丁：固定 `/private/tmp/dp-<uid>-hooks/s` + 无条件 `unlinkat` | 第二实例/重启进程校验目录后直接 `unlinkat(s)`，切断存活主实例监听 | **Track A 完全移除自定义 Hook UDS**；未来 **Track B S4** 强制要求每实例随机短路径 + 独占实例锁 `flock` + 归属/inode 核验后清理。 |
| **`BF-R2-003`** | **Med (5)** | 仅通过 `ClipboardPanel.hidesOnDeactivate = false` 保活统一面板 | `ClipboardPanel.swift:66-73` 的 `windowDidResignKey` 仍会关闭窗口；`CombineLatest4` `willSet` 与 `PortsView.swift:166-179` 显隐联动会在操作中取消任务 | 启用 **Phase 0 `ConfirmationArbiter`** + 原子 `{owner, proposal}` 状态 + 模式感知 WindowDelegate + `Ports` 与 `@bot` 请求生命周期与 UI 显隐完全解耦。 |
| **`BF-R2-004`** | **Med (5)** | W3 `SCOPE-016` `OD-3 B+`（不留进程内副本、点击提示条重读 live `NSPasteboard`） | 用户拦截 A 后快速复制 B，或 macOS 15.4+ `.ask` 权限切为拒绝，点击脱敏或问 Bot 将读到 B 或弹窗失败 | 进化为 **`B+′`**：单槽位仅内存缓冲区（上限 `64 KiB` / 单调 `60 s` TTL / 关闭面板即零化），绑定 `rejectedChangeCount`，**原文绝不上屏**，点击直接使用内存槽脱敏并经 L1+L2 复检。 |
| **`BF-R2-005`** | **Med (5)** | Round 1 仅在 Phase 0 改用“自签证书签名”，忽略现有构建发布契约 | `build-app.sh` 重签 `-`（ad-hoc），而 `package-release.py:75` 硬拒绝非 `Signature=adhoc`；`swift test` 与真 App `SecCode` 路径不等价 | Phase 0 定义明确签名矩阵：Dev/Test（`DEVPILOT_SIGN_IDENTITY` 自签 + Hardened Runtime，Debug 保留 `get-task-allow`）、`package-release.py --signing-profile`（与团队分发策略联动）、`swift test` 使用内存/临时 mock `CredentialStore`。 |
| **`BF-R2-006`** | **Med (5)** | W1/W3 以「已知命令 + 空格」解决前缀路由冲突 | 以字面 `/svc restart failed` 或 `@bot notes` 开头的历史剪贴板记录输入同样触发命令抢占，与「100% 原始检索零退化」矛盾 | 下调宣称为**可验证低冲突**：保留精确命令+空格触发，提供 `⌃Tab` / `⌘K` / 可点击 Mode Chip（**保留 `Tab` 给 AppKit 焦点循环无障碍导航**）以及「纯剪贴板搜索」显式切换逃生通道；破坏性动作禁止绑定 `Return`。 |
| **`BF-R2-007`** | **Med (5)** | W1 将全尺寸 `NSImage` 缓存条数 `countLimit` 从 16 降至 4 | `ClipboardCapturePolicy` 允许单图 `64,000,000` 像素（RGBA 解码约 `244.14 MiB`），4 张仍可达 `~976.56 MiB`，远超 `80 MiB` 预算 | 强制改为 **ImageIO 视口缩略图降采样 + 像素/字节成本上限缓存（`totalCostLimit`）+ 全量 RSS / `phys_footprint` 双口径测试**，不得仅限制 `countLimit`。 |

---

## 4. 跨轮次全量问题追踪总表

### 4.1 架构与可行性缺陷（W1 `ARCH-001 .. ARCH-012`）

| 编号 | Round 1 | Round 2 W2 裁决 | Round 2 W3 裁决 | Referee 终裁级别 | 核心问题摘要 | Plan v2.0 处置落点 |
| :--- | :---: | :---: | :---: | :---: | :--- | :--- |
| `ARCH-001` | High (10) | `partially-valid`（Sendable 假阳性） | `disputed`（R2-EXP-01 证伪不可编译） | **Med** | `Sendable` 假阳性已证伪；无界流、阻塞 I/O、控制帧丢弃与退出语义成立 | **Track A 1b** 采用 `URLSession.AsyncBytes` SSE；Tier 1 子进程协议迁 **Track B S5**（带 `BF-R2-001` 双通道） |
| `ARCH-002` | High (10) | `partially-valid` | `confirmed`（建议降 Med） | **Med** | 多线程宿主调用进程级 `umask`、`SO_RCVTIMEO` 慢滴、104B `sun_path` 与实例覆盖（`BF-R2-002`） | **Track A 移出 UDS**；未来 **Track B S4** 采随机每实例路径 + `flock` + `O_NONBLOCK` 1s 总截止 |
| `ARCH-003` | High (10) | `partially-valid`（需修 `BF-R2-003/006`） | `confirmed` | **High** | 统一面板抢占总线、失焦销毁（`ClipboardPanel.swift:66`）、键位与多行输入冲突、`PortsView:166` 联动取消 | **Phase 0 硬前置**：`ConfirmationArbiter`、独立生命周期、多行输入框、`⌃Tab`/`⌘K`/Mode Chip |
| `ARCH-004` | High (10) | `partially-valid`（需修 `BF-R2-007`） | `confirmed` | **High** | `37.73 MiB` 历史基线误算 + 剪贴板图片全尺寸解码爆炸（可达 `244+ MiB/张`） | **Phase 0 硬前置**：磁盘模式图片懒加载 + ImageIO 降采样 + 双配置 `RSS`/`phys_footprint` 重测 |
| `ARCH-005` | High (10) | `partially-valid` | `confirmed` | **Med**（Track A 已减压） | `ClipboardDiskStorage` 排他锁、`DELETE` 模式、`STRICT` 校验与全表内存读取阻断 FTS5 与多读 | **Track A 砍掉 FTS5 与跨进程读**（仅保留内存 ≤20 轮 `@bot` 历史）；未来 **Track B** 建双配置存储 |
| `ARCH-006` | High (10) | `partially-valid` | `confirmed` | **Med**（Tier 1 迁 B） | `CommandPolicy` 禁 Python/Shell、`ToolLocator` 覆写 `argv[0]` 破坏 venv、`DevPilotRunner` 绑定 tmux | Track A **不放宽 `CommandPolicy`**，Precheck 脚本迁 Track B S3 或改为 Core 原生探针；记录 `venv` 硬限制 |
| `ARCH-007` | High (10) | `partially-valid` | `confirmed` | **已切出 MVP** | WP12 stdio MCP Server 独立子进程无法读取 GUI 内存态 Services/Ports/Presence | **Track A 移出 WP12 MCP Server**（保留进程内只读 DTO 给 1b `@bot`）；MCP 独立进程留待 **Track B S2** |
| `ARCH-008` | Med (5) | `partially-valid` | `confirmed` | **Med** | 漏引 `f1c771c` `0.043%` 配置缓存成果；`DispatchSource` 未防 `renameatx_np`；主线程 5s `AVCaptureDevice` 尖峰 | **Phase 0**：改目录级 `DispatchSource` 防原子替换，纳入 5s `AVCaptureDevice` 与全闭窗空闲功耗实测 |
| `ARCH-009` | Med (5) | `partially-valid` | `confirmed` | **Med** | 双 Carbon 热键语义分歧；ad-hoc 惩罚误归因（主要打击 Keychain ACL 与 15.4+ 剪贴板而非辅助功能 TCC） | **Phase 0**：统一 `GlobalHotKeyRegistry`，更正归因为 Keychain ACL 与 15.4+ 权限 |
| `ARCH-010` | Med (5) | `confirmed` | `confirmed` | **Med** | `.pendingAgentApproval` 错置 `SmartPauseEngine` 导致无限抑制休息，常驻 `UserPresenceProvider` 违 R-02/R-07 | **Track A Phase 2** 采用单工作周期单调封顶的 `boundedDeferral`；关闭 Smart Break 时零传感器/轮询残留 |
| `ARCH-011` | Med (5) | `disputed`（仅反对估算当真基线） | `confirmed` | **High**（已重整） | Phase 0（1 周）与 Phase 1（3–4 周）严重低估前置、4 组合 Universal 构建、5 套 Harness 与长稳闭环 | **按 Track A 切片重建**：砍半外部集成后拆为 `Phase 0 -> 1a -> 1b -> 1c -> Phase 2`，工期降格为 `[统计推导/工程估算]` |
| `ARCH-012` | Low (1) -> **High** | `partially-valid` | `confirmed`（并入 `SEC-006` 升 **High**） | **High** | `DiagnosticRedactor` 每次编译正则（4 KiB/6.56s）；L1 #6 禁纯 JWT 与剧本 3 矛盾 | **Phase 0 修 `DiagnosticRedactor` 预编译与线性正则**；`/tool jwt`（若保留 `Q-07`）改为显式直读剪贴板本地只读解码 |

### 4.2 形式化反例与漏洞（W2 `BF-001 .. BF-012` + `BF-R2-001 .. BF-R2-007`）

| 编号 | 级别(分) | Round 2 W1/W3 裁决 | 核心反例摘要 | Plan v2.0 处置落点 |
| :--- | :---: | :---: | :--- | :--- |
| `BF-001` | **High (10)** | W1 `confirmed` / W3 `confirmed` | 混合 item 图片优先跳过 `permitsText`，PNG `tEXt` 携合成凭据可经 ImageIO 解码并按 `rawData` 入库 | **强制修订**（§3.2 + `Q-06`）：ImageIO 重编码剥离辅助文本块（或降级处理）+ `CIDetector` 拒收 `otpauth://` QR；收窄 L1 文案保证域 |
| `BF-002` | **High (10)** | W1 `confirmed` / W3 `confirmed` | `ServiceExecutionDigest` 仅编排服务参数不校验外部脚本内容 SHA-256，无法 pin 审批后磁盘变更 | **砍除**：Track A 取消外部 Skill 脚本执行与 MCP Client（§4.2）；远期纳入需独立内容指纹清单 + 执行前强校验 |
| `BF-003` | Med (5) | W1 `confirmed` / W3 `confirmed` | `CommandPolicy:133` 拒绝 bash 与 Python shebang，Precheck 通用脚本入口不可达 | **砍除**：Track A 取消任意脚本 Precheck；仅允许 `DevPilotCore` 内置编译型原生探针，Cron 脚本留 **Track B S3** |
| `BF-004` | Med (5) | W1 `confirmed` / W3 `confirmed` | 多线程内设 `umask(0o177)` 破坏 `ClipboardDiskStorage:700` `0o700` 校验致 `.unsafeStorage` | 禁止在宿主 App 内修改 `umask`；Track A 移出 UDS（`Track B S4`） |
| `BF-005` | Med (5) | W1 `confirmed` / W3 `confirmed` | Darwin 无 `bindat`，路径型 `bind` 在同 UID 下受 TOCTOU 路径替换影响 | Track A 移出 UDS；`Track B S4` 强制随机短路径 + `flock` + `bind` 后 inode 复核并声明残余边界 |
| `BF-006` | Med (5) | W1 `confirmed` / W3 `confirmed` | `SO_RCVTIMEO=2s` 不防慢滴耗尽（`64 KiB` ≈ `34.59h`） | Track B S4 强制 `O_NONBLOCK` + `DispatchSource` + 单调端到端 1s 总截止 + 16 并发上限 |
| `BF-007` | Med (5) | W1 `confirmed` / W3 `confirmed` | ACP `session/cancel` 仅停单 turn，不保证进程或 MCP 子树退出 | Track A 取消自研 ACP Client；Track B S5 强制分离 `cancelTurn` 与 `terminateSession` 并以 OS 存活核验为终点 |
| `BF-008` | Med (5) | W1 `confirmed` / W3 `confirmed` | `codex exec --json` 无执行前双向审批 RPC 屏障 | 能力探测返回结构化 `BackendCapability`（含 `supportsPreExecutionApproval`），绝不以无 sandbox 回退 |
| `BF-009` | Med (5) | W1 `confirmed` / W3 `confirmed` | WHATWG SSE 多行 `event:/data:` 帧不是合法 NDJSON | Phase 1b 采用专用 `URLSession.AsyncBytes` WHATWG SSE 状态机解析器 |
| `BF-010` | Med (5) | W1 `confirmed` / W3 `confirmed` | `37.73 MiB` 为旧窗口末次值，固定 `+15 MiB = 52.73 MiB` 无效 | 修正基线引用，要求双配置同负载重测 RSS + `phys_footprint` |
| `BF-011` | Med (5) | W1 `confirmed`（自承补丁漏洞）/ W3 `confirmed` | 单行 4 MiB 不限制流总内存，且 `.bufferingNewest` 丢审批事件 | 参见 `BF-R2-001` 修复策略 |
| `BF-012` | Low (1) | W1 `confirmed` / W3 `confirmed` | `LaunchAuthorizationBroker:89` 属一次性 nonce + peer 比对，非密码学签名 | Plan v2.0 更正所有表述为「一次性 nonce 校验与对端身份比对」，禁止称“签名授权” |
| `BF-R2-001`..`007` | 1H / 6M (40) | 见 §3 详表 | Round 1 修复补丁引入的 7 项次生反例 | **全部在 §3 逐项闭环并落入 Plan v2.0 硬约束** |

### 4.3 对抗性安全攻击链（W3 `SEC-001 .. SEC-021`）与范围审计（`SCOPE-001 .. SCOPE-022`）

| 类别与编号 | 级别(分) | 交锋与裁决摘要 | Plan v2.0 最终处理 |
| :--- | :---: | :--- | :--- |
| **`SEC-001`** | **High (10)** | W1 在 Round 2 `disputed`“只因缺开发态签名即全否”，但承认开发身份不稳定会触发 Keychain 弹窗且需 `EXP-01` 验证 | Phase 0 建立自签证书 + Hardened Runtime，并执行 `EXP-01`（临时 Keychain 对照）；`package-release.py` 与分发边界入 `Q-10` |
| `SEC-002` | Med (5) | 同 UID Hook 通道非强认证，只读可伪造 | Track A **砍掉自定义 Hook UDS**；Radar v1 走 Orca 只读；Track B S4 仅限低权限状态信号并封顶防饿死 |
| `SEC-003` | Med (5) | 同 UID 明文账本/偏好/`history.sqlite3` 完整性与隐私边界 | 明文 `history.sqlite3` vs 加密入 `Q-09`；权限账本按低完整性设计，敏感变更二次弹窗 |
| `SEC-004` | Med (5) | Layer 6 语义反转（误把“无自动修复”写反）且缺少正式 Threat Model | **Phase 0 硬重写《§1.4 威胁模型与安全合同 v2》**，修复反转表述，标明新增信任边界 |
| **`SEC-005`** | **High (10)** | 合成 L1 漏收 `18/21`、L2 脱敏后残留 `11/20`（W2 验证属样本内部局部复验）；禁用虚高“100%”宣称 | Phase 0 强制扩张 L1/L2 规则集并跑通过 `>=300` 条合成语料基线（`EXP-03`），删除所有“100% 拦截”措辞，入 `Q-08` 门禁签署 |
| **`SEC-006`** | **High (10)** | `DiagnosticRedactor.swift:59-61` 4 KiB 6.56s / 8 KiB >25s；现存端口审计攻击链在 Round 2 被 W2 与 Referee 收窄（未进 stdout/PortAudit），但正则修复列 P0 | **Phase 0 阻塞修复**：拆除多分支重叠量词，转为线性扫描/有限状态或限定行长有界匹配 + 预编译 + 100 ms 单元测试（`EXP-06`） |
| **`SEC-007`** | **High (10)** | 原 L2 只扫描剪贴板条目而非完整出站序列化 JSON；Diff 易受折叠/不可见字符欺骗 | **Phase 1b 硬重写 `EgressGate`**：对完整 serialized HTTP body 计算 `SHA-256` 绑定批准卡，强制 ≤ `16 KiB`，单向不可逆每轮随机占位符替换，`Text(verbatim:)` 结构化摘要展示 |
| `SEC-008` | Med (5) | 原 60s 隔离区驻留与微工具回写污染 | 默认推荐 `OD-3 B+′`（单槽仅内存 `64 KiB/60s`、不上屏）或严格 `B`（`Q-03`）；微工具输出带 `transienttype` + 自写 marker 不落盘 |
| `SEC-009` | Med (5) -> 门禁按 High | 密码管理器隐身绕过 + 截图/PNG `tEXt` + QR `otpauth://` | 对接 `BF-001` 重编码剥离 PNG 辅助块 + `CIDetector` QR 检测；磁盘模式图片默认关（入 `Q-06`）；明确记录密码管理器来源识别盲区 |
| `SEC-010` | Med (5) | 高熵直拦误杀 SHA/UUID，Webhook/DSN 规则需细化 | **L1 禁用裸高熵直接拦截**（仅作人工标记），补齐 DSN/Webhook 特定前缀规则；UUID/Hash 工具不因熵误伤 |
| `SEC-011` | Med (5) | 粗糙布尔 `isTaintedSession` 无区分度且一轮后即全会话永久污点 | 替换为动作侧 `ActionOrigin` + 跨轮来源传播真值表，绑定真实参数快照与单次点击冷却（`400 ms`，禁用 `Return`） |
| **`SEC-012`** | **High (10)** | Tier 1 ACP/Stream-JSON 在 `DevPilotRunner` 之外重构「致命三件套」 | **Track A 完全砍掉 Tier 1**（交 Orca Level 1/2）；仅在未来 **Track B S5** 经 `EXP-04` 与全套协议隔离后再评估 |
| **`SEC-013`** | **High (10)** | IM Bridge 构成唯一远程入口与跨网写动作面 | **Track A 锁死 `OD-5 B−`（IM 只出不进，由 Hermes/OpenClaw 代发）**；远程只读留 **Track B S6**，L1 写操作移出已承诺路线图 |
| `SEC-014` | Med (5) | LLM 修复提案卡沦为困惑副手（Confused Deputy）攻击执行路径 | 提案卡强制**一卡一动作 + 本地快照参数绑定**（模型不可自填未展示参数），高危目标（Orca/Hermes/OpenClaw/limactl/ollama）保护名单禁止一键杀停 |
| `SEC-015` | Med (5) | 8 类确认弹窗竞态膨胀成疲劳与盲签（Phase 0 前置） | Phase 0 落地全局单模态 **`ConfirmationArbiter`**，全交互面严格上限 3 类确认卡 |
| `SEC-016` | Med (5) | WP12 MCP Server/Client 双向投毒与 Presence 越权 | Track A **全砍 MCP Client 与 Server**；未来重启须拆独立进程与 Presence 签署（`Q-12`） |
| `SEC-017` | Med (5) | `~/.agents/skills` 正文成最大 Prompt 注入池 | Track A **全砍外部 `SKILL.md` 加载** |
| `SEC-018` | Med (5) | 回环地址不等于本地无出云模型（`:cloud` / 本地代理转发） | 显式 **`EndpointTrustClass`**（`onDevice`/`privateGateway`/`publicCloud`）+ `NSAllowsLocalNetworking`（禁 `NSAllowsArbitraryLoads`）+ Strict 模式拒收 `:cloud` 与未宣言本地端点 |
| **`SEC-019`** | **High (10)** | Hook 安装器拟改写 5 份外部宿主配置，4 份与 Orca 重叠，触发全机爆炸半径 | **Track A 全砍自建 Hook 安装器**，Radar v1 改用 Orca Level 0 只读投影（`Q-04`/`Q-11`） |
| `SEC-020` / `021` | Low (1) x2 | ToolDock Deep Link 跨域注入；Markdown/ANSI 转义欺骗 | **取消 Deep Link**（仅允许不带参打开首页或完全跳过）；提案与告警渲染一律禁用裸 Markdown，使用 `Text(verbatim:)` + Unicode 控制字符清洗 |
| **`SCOPE-001`** | **High (10)** | 3–4 周交付 20 交付物、3 全新信任面伪装成 MVP | W2 反对直接裁减无冲突论证后与 W1 合流：**Plan v2.0 按 Track A `Phase 0 -> 1a -> 1b -> 1c -> Phase 2` 渐进交付** |
| **`SCOPE-002`** | **High (10)** | W1 在 Round 2 `disputed`，指出仍需覆盖 5s `AVCaptureDevice` 与全闭窗实测；W2 指出不能抹除 `f1c771c` 已降 `0.043%` 事实 | **折中闭环**：如实注明 `f1c771c` / `CPU-20261120` 成果及 `.trellis` 现状，把“83% CPU 排查”改为「全场景闭窗+摄像头尖峰+图载功耗回归门禁」，将签名/合同/Redactor/Arbiter 列入 Phase 0 |
| `SCOPE-003`..`006` | 1H / 3M | 砍 WP12 MCP、Hook 安装器、Skill/MCP Client、`SOUL/USER/MEMORY`+`FTS5` | **Track A 全部裁出**（1b 仅保留可清除的本地内存 ≤20 轮对话）；MCP Server/Hook 仅归可独立门控的 Track B S2/S4 |
| **`SCOPE-007/008`** | **High (10) x2** | 砍 IM Bridge 入站写、砍 Phase 3 自研 ACP/Stream-JSON 委托 | **Track A 裁出**：重度编码委托由 Orca 承接；IM 只出不进（通知外发给 Hermes/OpenClaw） |
| `SCOPE-009` | Med (5) | W1 Round 2 `disputed`：据 `SEC-010` 禁用熵阈值后 UUID/Hash 与显式 `/tool jwt`（仅 ~80 LOC）具备高价值 | **Plan v2.0 保留 3 基础工具 + 显式 `/tool jwt`（4 个微工具，0 Deep Link）为默认建议**，最终边界（3/4/5 个）纳入 `Q-07` 签署 |
| `SCOPE-010`..`013` | 4M | 取消绕过 `ProcessExecutor` 的自建传输；增设「攻击面预算」；砍 `/snippet`/`/note`/`/env` 与 `WP6/7/11` | **全数采纳**：新增每阶段攻击面预算门禁；`WP10` 收缩为 `@bot` 脱敏日志只读源而非独立窗口 |
| `SCOPE-014` | Med (5) | W1 Round 2 保留 `Tab` 给 AppKit 焦点循环，W2 `BF-R2-006` 证伪“已知命令+空格即无损” | **`A′` 收敛方案**：精确命令+空格触发，模式切换改 `⌃Tab`/`⌘K`/Mode Chip（护航 `Tab` 无障碍焦点），提供字面剪贴板搜索显式逃生；纳入 `Q-01` |
| **`SCOPE-015/016/018`** | **High (10) x3** | 三方全部否决原规划对 `OD-2`、`OD-3`、`OD-5` 的默认选项 A | Plan v2.0 默认建议切换为：`OD-2` 显式数据类别分层、`OD-3 B+′`、`OD-5 B−`，均标 `[待业务与合规签署]` 入 `Q-02/Q-03/Q-05` |
| `SCOPE-017/019/020/021/022` | 4M / 1L | 砍 V2 多页窗(`OD-4 A−`)、单在途请求+OpenAI 唯一适配器、砍 Cron/Heartbeat、砍 Shortcuts/OCR/FM、全面核实外部引用并建威胁模型 | **全数采纳**：Snyk ToxicSkills 口径同步修正并附访问日期约束；每项工期降格为 `[统计推导/工程估算]` |

---

## 5. `REQ-001 .. REQ-020` 与 `OD-1 .. OD-5` 收敛总览（严格互斥 25 行）

依据 [05-round2-gpt-crossaudit.md §4](./rounds/05-round2-gpt-crossaudit.md#L1) 互斥分类统计：**`(a)` 工程交集 6 项**、**`(b)` 技术裁决 7 项**、**`(c)` `[待业务与合规签署]` 12 项**。

- **`(a)` 工程交集（6 项 — 已全部转写为 Plan v2.0 可测工程硬约束）**：
  - `REQ-004` Smart Break 待审批软延后（单工作周期单调 deadline 封顶，不覆盖睡眠/镜像/unknown 硬抑制）
  - `REQ-005` 资源验收双口径基线（当前构建、同负载分组、`RSS` 与 `phys_footprint` 分列、纳入闭窗/图载/5s 探针）
  - `REQ-006` 微工具与交互时延预算（输入规模与边界分别测量、UI 禁无界正则/解码）
  - `REQ-009` 面板隐藏 / turn 取消 / session 终止 / 已确认动作收尾四态分离与唯一 owner 监管
  - `REQ-017` 安全停机阶梯（每步单个正 PID + `ProcessIdentityStamp` 出生戳复核、禁不明组杀、保留 `cleanupPending`）
  - `REQ-018` 证据口径三分法与历史 CPU 修复事实澄清（不混写旧 `37.73 MiB` 末次值与已合入的 `f1c771c` 修复）
- **`(b)` 技术争议（7 项 — Referee 在本台账与 Plan v2.0 中的终裁定案）**：
  - `REQ-007` Precheck 格式：Track A **移出外部脚本**，只保留 `DevPilotCore` 内置编译态原生探针；脚本探测进 Track B S3（需独立 ADR，不放宽 `CommandPolicy`）。
  - `REQ-008` 审批 / 污点真值表：采纳 `ActionOrigin` + 跨轮来源传播真值表替代粗糙布尔 `isTaintedSession`，每卡单动作且绑定本地不可篡改参数快照。
  - `REQ-010` & `REQ-011` Hook 证据与 UDS 边界：Track A **取消自建 Hook UDS 与宿主安装器**（Radar v1 走 Orca Level 0）；仅 Zero-Orca 下启动 Track B S4，强制每实例随机路径 + `flock` + `O_NONBLOCK` 1s 总截止。
  - `REQ-012` 后端能力分型：Track A 1b 仅接单一 OpenAI 兼容 HTTP 适配器（无外部执行审批面）；Track B S5 强制返回结构化 `BackendCapability` 并校验执行前双向 barrier。
  - `REQ-014` WP12 MCP 与信任分型：Track A **移出 WP12 独立 MCP**（保留进程内 DTO）；未来消费者落地则立独立 helper + schema 语义摘要分离 + Presence 独立审批。
  - `REQ-015` 调度冲突：Track A **全砍定时 BotTrigger 与宿主配置扫描**（交 Orca Automations）；若 S3 启动须定义时区/DST/租约/fail-closed 状态。
- **`(c)` 业务与合规签署（12 项）**：`REQ-001/002/003/013/016/019/020` 与 `OD-1..OD-5`，全部汇入 §8 `Q-01..Q-12` 签署清单。

---

## 6. 全轮次三大核心取舍（Top 3 Tradeoffs）

1. **产品边界与系统膨胀度：单轨道全能 Local Bot（~2 万行新增代码/8 个新信任面） vs 双轨隔离演进（Track A 极简快刀 + 条件触发 Track B）**
   - **冲突焦点**：原 v1 试图在 Phase 1–3 把 MacDevPilot 建成兼具 Hook 安装器、Skills/MCP 生态、长记忆 FTS5、ACP 编排、IM 遥控与多页主窗口的「小 Hermes」。这不仅在代码量上相当于现有应用（约 23,700 非测试行 `[实测基线]`）的 1.5–2 倍，更让 MacDevPilot 直接与本机已运行且成熟维护的 Orca、Hermes 与 OpenClaw 发生全面配置碰撞（4/5 Hook 宿主文件直接归 Orca 管理）。
   - **Referee 定案（`U-1`）**：Plan v2.0 以 **Track A（Phase 0 → 1a → 1b → 1c → Phase 2）** 作为主交付轨道，只做高频入口、零/极简新信任面与既有服务/端口控制增强；重度多步骤编码交 Orca，IM 通知外发交 Hermes/OpenClaw。需要 **Zero-Orca 纯独立底座** 时，再按 S1..S6 门槛解锁 **Track B**。
2. **安全隔离与交互便利性：`OD-3` 含密剪贴板拦截后的「60s 内存隔离区（A）」 vs 「单槽无原文回显辅助条（B+′）」 vs 「命中即丢弃（B）」**
   - **冲突焦点**：原方案推荐的 A（允许 8 条原始秘密停留在进程堆里长达 60s 且列表上屏可见），被证实存在 Swift CoW 物理擦除不可验证、`L2` 脱敏率不足导致“先拦截后洗白落盘”的重大漏洞；而严格 B 又会让用户在误拷“含一段 Token 的报错日志”想脱敏贴进 `@bot` 时只能束手无策。
   - **Referee 定案（`U-2` / `Q-03`）**：审计推荐 **`B+′`**（仅 `64 KiB` / 单调 `60 s` 单槽内存、绑定 `rejectedChangeCount` 解决双复制/权限漂移竞态 `BF-R2-004`、**原文绝不渲染上屏**、仅能触发二次强校验脱敏），与绝对零缓冲严格 **B** 一并提交用户最终拍板。
3. **默认出云与开发效率：`OD-2` 默认允许外部网关兼带本地回退（原 A） vs 显式数据类别与端点信任分型（按类拦截、Strict 不静默回云）**
   - **冲突焦点**：用“回环地址 `127.0.0.1`”当本地推理保障已失灵（Hermes 网关与 Ollama `:cloud` 标签均可透过回环端口转发外网）；若沿用默认走兼容网关，用户的剪贴板正文和报错日志在 `SecretScanner` 漏检下就会直接离开本机。
   - **Referee 定案（`U-5` 关联 `Q-02`）**：建立三态 `EndpointTrustClass`（`onDevice`/`privateGateway`/`publicCloud`），规定来自剪贴板、诊断日志与屏幕截图的敏感载荷在未经显式更改策略前默认只进 `onDevice` 端点，若本机无可用端侧推理模型则明确报错并引导配置，**绝不静默降级至云端**。

---

## 7. 未收敛争议（`U-1 .. U-5`）与各方立场对照

以下 5 项经两轮交叉辩论仍属产品、合规或分发架构取舍而非工程事实错误，已写入 Plan v2.0 等候用户签署生效：

| 争议 | 核心矛盾 | W1（Gemini）立场 | W2（GPT）立场 | W3（GLM-5.4）立场 | Referee 建议默认值 |
| :---: | :--- | :--- | :--- | :--- | :--- |
| **`U-1`** | **双轨拆分与边界（Phase 1–3 形态）** | 全范围保留，仅把 Phase 0 扩至 2 周、Phase 1 拆 `1A/1B` 顺延交付 | 保持中立，拒绝把压缩估算直接写成保证，拆出 7 项 `(b)` 待定架构边界 | 主张严砍为 **Track A（`1a/1b/1c` + Radar Orca 只读）**，Hook/MCP/IM/ACP 隔离为条件准入 **Track B（`S1..S6`）** | 采 **Track A 优先**，保留 Track B 条件准入门禁 |
| **`U-2`** | **`OD-3` 含密剪贴板暂存方案** | 接受收敛版 A（最多 8 条内存，原密上屏只留脱敏动作） | 要求选定生命周期及与图片混合契约后冻结回归（指出 `B+` 双复制竞态 `BF-R2-004`） | **推荐 `B+′`**（单槽 64 KiB / 60s、绑定 `changeCount`、原文不上屏、二次强脱敏） | 推荐 **`B+′`**；若合规零容忍一切暂存则退守严格 **`B`** |
| **`U-3`** | **Phase 1a 微工具集合与 `/tool jwt`** | 保留 5 个（含 UUID/Hash 见 L1 禁用熵后无冲突 + 显式 `/tool jwt`） | 指正 L1 #6 与剧本 3 矛盾（`REQ-019`），要求明确不自动写入普通历史 | Round 2 修正让步：恢复 `/tool jwt`（不落盘、显式直读剪贴板），保留 4 工具或最小 3 工具 | 推荐 **4 工具**（JSON / Timestamp / Base64+URL / 显式本地 `/tool jwt`），均加 `transienttype` 不入历史 |
| **`U-4`** | **`OD-1` 单热键融合与前缀检索抢占** | 支持有条件 `A`，保留 `Tab` 用于 AppKit Key-View Loop 无障碍聚焦 | `BF-R2-006` 反证「已知命令+空格」仍会劫持以 `/svc ` 开头的历史检索文本 | 支持 `A′`（完全匹配+空格触发、Mode Chip 染色、破坏键不走 `Return`） | 采 **`A′` + 显式模式切换（`⌃Tab`/`⌘K`/Chip）+ 纯检索模式逃生开关**，承认非绝对零劫持并留待 `Q-01` 确认（可选回退双热键） |
| **`U-5`** | **代码签名矩阵与发行链路（`SEC-001`/`BF-R2-005`）** | Round 2 对 `SEC-001` 持保留意见，同意 Phase 0 验证自签证书消除 Keychain ACL 重弹窗 | `BF-R2-005` 实测 `package-release.py:75` 硬拒绝非 `adhoc` 签名，`swift test` 与真 App 不等价 | 要求 Phase 0 落地自签 + Hardened Runtime，对外分发需 Developer ID + 公证 | Phase 0 定义 Dev/Test 自签 Profile 并在 **`EXP-01` 验证通过后**，按 `Q-10` 拍板是否重构 `package-release.py` 发布链路或外发公证 |

---

## 8. Phase 0 实证实验清单（`EXP-01 .. EXP-06`）

目前下列 6 项均**仅停留在方案设计或小样本局部验证阶段，正式进入 Phase 1 编码前必须在隔离临时环境逐一实测闭环**（均禁止读取或污染真实 `~/.hermes` / `~/.openclaw` / 用户登录 Keychain / `~/Library/Application Support/MacDevPilot/`）：

| 实验 ID | 核验目标 | 执行方案与隔离边界 | 过关定量门禁 | 关联条目 | 当前状态 |
| :---: | :--- | :--- | :--- | :--- | :---: |
| **`EXP-01`** | 签名 Profile 对 Keychain ACL / Data Protection 的重编弹窗影响 | 使用临时 Keychain 对照「ad-hoc 重编 2 次」vs「自签证书 + Hardened Runtime 重编 2 次」；验证 `package-release.py` profile 切换 | 自签重编授权弹窗 = **0 次**（或稳定不变 `cdhash` 漂移问题解决）并明确 `SecCode` 对等校验方案 | `SEC-001`、`SEC-003`、`BF-R2-005` | `NOT_RUN`（阻塞 Dev/Test 基线） |
| **`EXP-02`** | Hook Shim 冷启动、短连接超时与失败退避 | 仅当评估解锁 **Track B S4** 时运行：纯 C vs Swift 极简二进制冷启各 30 次；压测 App 未起、backlog 满、异常中断端到端总期限 | `p99 <= 50 ms`（拟定目标 `[待测量冻结]`），慢滴 `<= 1 s` 强断链 | `SEC-019`、`BF-004..006` | `NOT_RUN`（Track A 已跳过） |
| **`EXP-03`** | `SecretScanner` L1 / L2 检出率与误报率基线 | 扩充至 `>= 300` 条覆盖 JWT/Bearer/DSN/Webhook/PEM/混淆编码与正常哈希代码片段的纯合成语料测试 L1 与 L2 | 补齐 L1/L2 后发布实测漏检率与误报率基线，达成业务签署目标阈值（`Q-08`），**禁止宣称 100%** | `SEC-005`、`SEC-010`、`BF-001` | 局部 6 类复现；全量 `>=300` 语料 `NOT_RUN` |
| **`EXP-04`** | 外部 Agent CLI 委托边界（`--bare` / `--setting-sources` / ACP 审批） | 仅当评估解锁 **Track B S5** 时运行：在含合成 `.claude/settings.json` 钩子的临时目录测 `claude -p --bare` 等受控参数及无副作用拦截 | 确认零项目 hook 逃逸且未批准时无文件/系统副作用 | `SEC-012`、`BF-007/008` | `NOT_RUN`（Track A 已跳过） |
| **`EXP-05`** | 外部宿主配置解析及 YAML 注释保留性 | 仅当评估解锁 **Track B S4** 时运行：在宿主配置合成副本上测试 CAS 并发保护与未知字段/注释保留 | 0 条既有非托管字段丢失、并发修改安全退避 | `SEC-019` | `NOT_RUN`（Track A 已跳过） |
| **`EXP-06`** | `DiagnosticRedactor` 线性化重构性能回归 | 将 `SEC-006` 的多行连续前缀/密钥诱发样本固化为 DevPilotCore 单元测试 | `4 KiB` / `8 KiB` / `64 KiB` 脱敏执行时间均 **`< 100 ms`**（消灭 `6.56s / >25s` 现象） | `SEC-006`、`ARCH-012` | 小规模 256/512/1024B 已复现；修复门禁单元测试 `NOT_RUN` |

---

## 9. 业务与合规待签署清单（`Q-01 .. Q-12` `[待业务与合规签署]`）

> 注：本表全口径对齐 Round 2 收敛矩阵的 12 个 `(c)` 决策门（5 项 `OD-1..OD-5` + 7 项政策/边界类 `REQ`），并吸纳 Round 1 安全红队 §5 合规签署要求。**Phase 0 结束前以下 12 项未签署拍板，不得进入对应模块实现阶段**。

| 签署编号 | 映射来源 | 决策议题 | 待拍板选项 | 审计组默认推荐（须用户确认） |
| :---: | :--- | :--- | :--- | :--- |
| **`Q-01`** | `OD-1` / `U-4` | 单键复用主入口方案与检索劫持容忍边界 | 采 **`A′`**（单热键 + 精确命令空格 + `⌃Tab`/`⌘K`/Chip + 字面检索逃生开关） vs **双独立热键**（剪贴板与指令完全隔离） | 采 **`A′`** 复用稳态热键面板基座 |
| **`Q-02`** | `OD-2` / `REQ-013` | 数据类别出云允许范围与端点信任分型 | **按类分层**：剪贴板/日志/截图默认只走显式声明 **`onDevice`** 端点（Strict 无静默云回退）；纯文本通用问答可用选定外部网关 vs 全量禁止出云 vs 全允许 | **按数据类别强制分层 + 显式声明 `EndpointTrustClass`** |
| **`Q-03`** | `OD-3` / `REQ-001` / `U-2` | 含密剪贴板拦截后的生命周期策略 | **`B+′`**（仅内存单槽 `64 KiB / 60 s` + 绑定 `changeCount` + 原文不上屏） vs **严格 `B`**（命中直接丢弃无任何副本） vs **收窄版 `A`**（最多 8 条可复制） | **`B+′`**（合规零容忍任何副本则改 **严格 `B`**） |
| **`Q-04`** | `OD-4` | 注意力雷达范围与 V2 多页主窗口命运 | **`A−`**（Phase 2 仅用 Orca Level 0 只读投影 + Smart Break 单周期有界延后；永久放弃 V2 多页主窗） vs **在 Track B S4 自建 UDS 雷达** vs **恢复 V2 主窗** | **`A−`**（避免造第二个 Orca） |
| **`Q-05`** | `OD-5` / `REQ-016` | IM 通知外发与远程控制权限 | **`B−`**（只出不进，通过 Hermes/OpenClaw 外发脱敏状态摘要） vs **远期在 Track B S6 开入站只读** vs **支持 IM 确认卡写动作** | **`B−`**（零远程写风险） |
| **`Q-06`** | `REQ-002` / `BF-001` | 剪贴板图片落盘开关与混合条目策略 | 磁盘模式默认**关闭**图片落盘，还是默认开启并允许图片内含凭据（或修改「单 item 图片优先」契约强制先校验同剪贴板项文本并重编码去 PNG `tEXt` + 拒 `otpauth://` QR） | 磁盘模式默认**关闭图片自动持久化**；开启时必须实施 PNG 重编码剥离与 QR 过滤，并声明文本 L1 保障边界 |
| **`Q-07`** | `REQ-003` / `REQ-019` / `U-3` | Phase 1a 微工具列表边界与写回历史策略 | **4 工具**（JSON / Timestamp / Base64+URL / 显式直读剪贴板仅本地展现 `/tool jwt`） vs **3 工具**（去掉 `jwt`） vs **5 工具**（加上 UUID/Hash）；输出仅附 `transienttype` 不入普通历史 vs 显式可保存 | **4 工具** + 输出附 `transienttype` 与自写 marker，不入普通落盘历史 |
| **`Q-08`** | `REQ-020` / `EXP-03` | 零落盘承诺覆盖域、检出率目标值与漏放应急响应 | 确定 `SecretScanner` 只担保 MacDevPilot 自管载体与出站请求载荷（**明确免责外部 Agent 自管终端/对话日志**）；冻结 L1/L2 可接受漏检率与误报率上限及误传后的密钥吊销流程 | 明确窄口径自管保障域 + 基于 `EXP-03` 300 样本实测冻结目标阈值 |
| **`Q-09`** | 红队 §5 | `history.sqlite3` 明文落盘与保留期限 | 维持本机权限隔离明文 SQLite（`0o700/0o600` + 内存中仅保 ≤20 轮一键清零 `@bot` 记录） vs 引入 SQLCipher/文件级全盘加密并定义明确历史 TTL 清理期 | 个人单机场景维持 `0o700/0o600` + 不持久化 `@bot` 会话（或明确保留期后自动修剪） |
| **`Q-10`** | 红队 §5 / `U-5` | 构建签名配置、Team 分发与 `package-release.py` 兼容方案 | 仅个人本机用自签证书 + Hardened Runtime（须适配构建与 `package-release.py --signing-profile`） vs 团队分发开启 Apple Developer ID 签名与 Notarization | 本机开发阶段落定 Dev/Test 自签 Profile（过 `EXP-01`）；团队分发时启用 Developer ID 与公证 |
| **`Q-11`** | 红队 §5 / `SCOPE-004` | 是否授权 MacDevPilot 写入 Orca / Hermes / Claude 等外部宿主用户配置 | **严格禁止写任何外部宿主文件**（Track A 默认） vs 允许按 CAS + 备份修改用户级外部配置（Track B S4 解锁前提） | **禁止写入外部宿主配置** |
| **`Q-12`** | 红队 §5 / `REQ-014` | 本机跨进程暴露（MCP）及 Presence 状态共享政策 | **Track A 全面关闭跨进程接口** vs 未来按独立只读 helper 暴露 Services/Ports，并单独签署是否允许读取活跃度/摄像头占用/前台应用等 Presence 数据 | **Track A 关闭；Presence 独立隔离** |
