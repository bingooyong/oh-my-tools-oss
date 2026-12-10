# Round 2 — 红队复核与范围收敛（`06-round2-claude-rebuttal.md`）

- **角色**：Worker 3，Red-Team Rebuttal & Scope Convergence Critic
- **日期**：2026-12-06
- **基线**：`bingooyong/plan-desktop-assistant-local` @ `c6a3060`，工作树 `langouste`
- **输入**
  - W1：[01-round1-gemini-arch.md](01-round1-gemini-arch.md)（`ARCH-001..012`、§2.1–§2.3、§3 OD 裁决）
  - W2：[02-round1-gpt-bugfinder.md](02-round1-gpt-bugfinder.md)（`REQ-001..020`、`BF-001..012`）
  - W3：[03-round1-claude-redteam.md](03-round1-claude-redteam.md)（我自己的 Round 1，`SEC-*`、`SCOPE-*`）
- **输出**：仅本文件

## 0. 阅读须知

**路径缩写**与 Round 1 相同：`Plan:L` 指计划文档第 L 行，`Core/X.swift:L` 与 `App/X.swift:L` 分别指 `apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/` 与 `apps/mac-devpilot/Apps/MacDevPilot/` 下的文件。

**证据口径**

- `[实测基线]`：源码 `file:line`；本轮本机只读实验（表 0-1）；当天抓取的官方文档，标注「文档核实」。
- `[统计推导/工程估算]`：由已知事实推导，未在本机实测。
- `[待业务与合规签署]`：需要产品、法务或合规拍板。
- 裁决 JSON 里的 `justification` 逐条遵循同一口径：引用 `file:line` 或 `R2-EXP-0x` 的陈述是 `[实测基线]`；写明「推导」「未实测」「建议」的是 `[统计推导/工程估算]`；标「签署」的是 `[待业务与合规签署]`。正文对每一类数字和假设在出现处单独标注。

**只读声明**：未修改业务代码、计划文档、Round 1 文件或其他 worker 的文件；未运行 `xcodebuild`、`git commit`、`git push`；未读取任何密钥文件或运行期目录。实验在 `mktemp -d` 临时目录进行，样本全部是合成值，结束即删除。

### 表 0-1：本轮新增的实测

| 编号 | 验证什么 | 方法 | 结果 | 用于 |
| :--- | :--- | :--- | :--- | :--- |
| R2-EXP-01 | 计划 §4.4 的 `BotBackendAdapter` 在 Swift 6 严格并发下能否编译 | 把 `Plan:387-396` 的协议与一个 actor 实现原样写成最小文件，用本机 Apple Swift 6.4.2 加 `-swift-version 6 -strict-concurrency=complete -warnings-as-errors` 编译并运行；另用返回非 `Sendable` 类型的对照组确认检查有效 | `[实测基线]` 计划形态编译通过并运行；对照组报 `non-Sendable … result can not be returned from actor-isolated instance method` | ARCH-001 |
| R2-EXP-02 | `umask(0o177)` 对并发 `mkdir(0o700)` 的影响 | Python 在隔离临时目录里设掩码、建目录与文件、读回权限 | `[实测基线]` 目录得到 `0o600`；`creat(0o600)` 不变 | ARCH-002、BF-004 |
| R2-EXP-03 | 以解析后的真实路径执行 venv 里的 Python 是否还能识别 venv | 建临时 venv，分别经 venv 路径与解析后的真实路径执行 `sys.prefix` | `[实测基线]` 经真实路径执行后 `prefix` 变为 base 安装，venv 依赖不可见 | ARCH-006 |
| R2-EXP-04 | 含 `tEXt` 凭据的 PNG 能否绕过 L1 | 用真实的 `ClipboardCapturePolicy.swift` 编译探针，喂一张带合成 `Bearer` 标记的 144 字节 PNG | `[实测基线]` `captureKind` 返回 `.image`，`permitsImage` 为 true；同样的字节当作文本送检被拒 | BF-001 |
| R2-EXP-05 | Codex 与 ACP 的协议语义 | 抓取 Codex 非交互模式官方文档；检索 ACP 官方协议页 | `[文档核实]` 见 §1.3 | BF-007、BF-008 |

**结论速览**

| 裁决对象 | confirmed | disputed | false-positive |
| :--- | :---: | :---: | :---: |
| `ARCH-001..012` | 11 | 1（ARCH-001） | 0 |
| `BF-001..012` | 12 | 0 | 0 |

**总结论**

- 两位专家的 24 条发现里，23 条成立，1 条（ARCH-001）的核心论断「无法通过 Swift 6 编译」在本机工具链上不成立，但它的另外两个子结论成立。
- 三方之间没有剩下事实层面的 High 分歧。仍需裁决的是 4 个**范围与产品取舍**（§3.3 的 D1–D4），不是安全问题。
- 我在 Round 1 有 8 处需要修正（§2.5），其中两处改变了我的结论：恢复 `/tool jwt`，把 OD-3 的 B+ 改成带单槽暂存的 B+′。
- **Round 2 足够**，不需要为查证事实再开 Round 3；前提是协调者对 D1–D4 给出裁决（§3.4）。

---

## 1. 机读裁决

### 1.1 `verdicts_on_gemini_arch`

```json
[
  {
    "id": "ARCH-001",
    "verdict": "disputed",
    "evidence": [
      "Plan:387-396",
      "Plan:399-402",
      "Core/ProcessExecutor.swift:385-395",
      "apps/mac-devpilot/Packages/DevPilotCore/Package.swift:1",
      "apps/mac-devpilot/MacDevPilot.xcodeproj/project.pbxproj:114-115",
      "R2-EXP-01"
    ],
    "justification": "子结论 1（不可编译）不成立。R2-EXP-01 用本机 Apple Swift 6.4.2，按工程同款语言模式（swift-tools-version 6.0、SWIFT_STRICT_CONCURRENCY=complete、warnings-as-errors）原样编译 Plan:387-396 的协议与 actor 实现并通过运行；对照组返回非 Sendable 类型时按预期报错，说明检查有效，AsyncThrowingStream 可以跨 actor 边界返回。子结论 2（默认 unbounded 缓冲）与子结论 4（SIGINT 一步未写出生戳核验）成立。子结论 3（FileHandle 异常、Task 乱序）未实测。另：补丁里的 bufferingNewest(256) 会丢弃最旧事件，与 GPT 的 BF-011（审批与终态事件不可丢）冲突，控制事件需要专用通道。",
    "severity_after_verification": "Med，且只在实现 Tier 1 时生效",
    "round2_action": "随 Tier 1 移入 Track B 的 S5。届时采纳『不在 actor 内做阻塞 IO』『总字节预算』『每一步发信号前核验出生戳』；不采纳 bufferingNewest 作为控制事件的策略。"
  },
  {
    "id": "ARCH-002",
    "verdict": "confirmed",
    "evidence": [
      "Plan:405",
      "Core/ManagedRunnerTransport.swift:44",
      "Core/ManagedRunnerTransport.swift:136-147",
      "Core/ManagedRunnerTransport.swift:158-178",
      "Core/ManagedRunnerTransport.swift:198-220",
      "Core/ClipboardDiskStorage.swift:700-710",
      "Core/ConfigRepositoryStorage.swift:21-28",
      "R2-EXP-02"
    ],
    "justification": "Plan:405 原文确实写了 umask(0o177) 原子绑定。R2-EXP-02 实测该掩码下 mkdir(0o700) 得到 0o600，随后 isPrivateDirectory 的 0700 断言会失败；同一窗口派生的子进程还会继承这个掩码。阻塞 read 放在 actor 上会占用协作线程池，现有实现用 managedIO 把轮询移出了控制器执行器。sun_path 上限一条成立，但属于约束而不是计划缺陷：计划没有规定路径，ManagedSocket.address 已校验长度。竞态窗口很窄，修复也平凡（照搬 ManagedSocketListener 的 mkdir 0700 加 chmod 0600），建议降为 Med。",
    "severity_after_verification": "Med",
    "round2_action": "Track B 的 S4 硬前置；Track A 不含 Hook 接收器，不受影响。"
  },
  {
    "id": "ARCH-003",
    "verdict": "confirmed",
    "evidence": [
      "App/MacDevPilotApp.swift:184-207",
      "App/ServiceMenuView.swift:59-60",
      "App/ServiceMenuView.swift:62-80",
      "App/ServiceMenuView.swift:95-109",
      "App/ClipboardPanel.swift:66-74",
      "App/ClipboardPanel.swift:90",
      "App/ClipboardPanel.swift:187-212",
      "App/PortsView.swift:41",
      "App/PortsView.swift:566-572"
    ],
    "justification": "四重冲突都能在源码对上。CombineLatest4 任一路为真就关闭面板；两个确认遮罩只挂在 ServiceMenuView 上；PortsViewModel 没有 owner 概念（PortsView.swift:41 只有 pendingConfirmation），面板自己发起的确认在面板关闭后无处渲染，只能等 30 秒过期；hidesOnDeactivate 加 windowDidResignKey 会销毁 contentView；⌘C 与回车被 handleKey 截获。我在 Round 1 的 1a 里写『/port 复用既有遮罩』，漏掉了这一层。",
    "severity_after_verification": "High",
    "round2_action": "升格为 Phase 0 的设计项与 1a、1b 的硬前置：带 owner 的 ConfirmationArbiter、PanelMode、流式会话归属模型对象而不是视图。"
  },
  {
    "id": "ARCH-004",
    "verdict": "confirmed",
    "evidence": [
      "Core/ClipboardHistoryRepository.swift:171-175",
      "Core/ClipboardHistoryRepository.swift:222-244",
      "App/ClipboardController.swift:36",
      "App/ClipboardController.swift:401",
      "App/ClipboardPanel.swift:14",
      "App/ClipboardPanel.swift:297-343",
      "docs/oh-my-tools-v2/RESOURCE-ACCEPTANCE.md:7",
      "docs/oh-my-tools-v2/RESOURCE-ACCEPTANCE.md:23"
    ],
    "justification": "容量上限属实：entries 常驻最高 64 MiB PNG 加 8 MiB 文本，并全量发布到主线程，关窗只清预览缓存。按 W2 的口径修正两点：容量不是实测 RSS；『数学上必败』只对『剪贴板开启且图片满载』这一配置成立。问题的实质是门禁没有规定测量配置。我在 Round 1 漏掉了这一项，本轮采纳。",
    "severity_after_verification": "High（作为门禁定义缺陷）",
    "round2_action": "Phase 0 硬前置：按『剪贴板关闭』与『剪贴板开启并放入 50 张图』两种配置分别测 RSS 与 phys_footprint；磁盘模式原图懒加载，会话模式下调图片内存上限。"
  },
  {
    "id": "ARCH-005",
    "verdict": "confirmed",
    "evidence": [
      "Plan:64",
      "Core/ClipboardDiskStorage.swift:27-40",
      "Core/ClipboardDiskStorage.swift:93-107",
      "Core/ClipboardDiskStorage.swift:562-564",
      "Core/ClipboardDiskStorage.swift:573-598",
      "Core/ClipboardDiskStorage.swift:739"
    ],
    "justification": "五项设计属实：排他 flock（:739）、拒绝 -wal 与 -shm（:562-564）、DELETE 日志模式（:103）、validateSchema 要求库内只有一张表且 DDL 逐字匹配（:573-598）、全表读入内存。FTS5 虚表及其影子表必然击穿单表断言。这个结论支持不在 Core Track 里做长期记忆。",
    "severity_after_verification": "High（若坚持复用）；对 Core Track 不适用",
    "round2_action": "Track A 不做长期记忆。Track B 的 S2 若需要，按独立 Profile 另建存储，并另出 schema 与迁移 ADR。"
  },
  {
    "id": "ARCH-006",
    "verdict": "confirmed",
    "evidence": [
      "Plan:313-314",
      "Core/CommandPolicy.swift:6-9",
      "Core/CommandPolicy.swift:19",
      "Core/CommandPolicy.swift:133-163",
      "Core/CommandPolicy.swift:168-188",
      "Core/ToolLocator.swift:93-101",
      "Core/ManagedServiceModels.swift:105-115",
      "Core/ManagedServiceModels.swift:165-196",
      "Core/ManagedRunnerTransport.swift:278-290",
      "Core/ConfigurationValidation.swift:77-89",
      "Core/LoopbackHTTPProbe.swift:38",
      "R2-EXP-03"
    ],
    "justification": "四点基本成立。(2) 已实测：ManagedExecutableStamp.read 经 ToolLocator 解析符号链接，ManagedRunner.execute 用解析后的真实路径作为 argv[0] 与 execve 路径，临时 venv 的 Python 经真实路径执行后 prefix 变为 base 安装。(3) 成立：health.type 必须是 http，Runner 把 stdout 与 stderr 重定向到日志文件，承载不了 stdio 协议。(4) 成立。需要更正 (1) 的表述：被禁的是带非 Node shebang 的脚本，Python 解释器二进制本身不在禁用名单，这一点 W2 的 REQ-007 是对的。实际结论不变：venv 的入口脚本是 shebang 形式，直接指定解释器又会踩 (2)。",
    "severity_after_verification": "High（对 Plan:313-314 的托管设想）；对 Core Track 无影响",
    "round2_action": "Track A 不纳管 Python 系服务。Track B 的 S1 只纳管原生二进制（ollama、llama-server）；MLX-LM 要先出《受控解释器 ADR》。"
  },
  {
    "id": "ARCH-007",
    "verdict": "confirmed",
    "evidence": [
      "Plan:421",
      "Plan:448",
      "Plan:253-257",
      "App/SmartBreakDetectors.swift:156-173",
      "Core/ServiceCatalogModel.swift:14"
    ],
    "justification": "stdio MCP 是由外部客户端拉起的独立进程，读不到 App 进程里的工作区状态与单飞扫描器；只读查询的 UDS 要到 Phase 2 才出现。Phase 1 的 WP12 切片缺少跨进程的只读通路。这与我在 Round 1 SEC-016 的判断一致，而且我当时的缓解措施同样漏写了这层 IPC。",
    "severity_after_verification": "High（按计划原样实施）；移出 Phase 1 即化解",
    "round2_action": "Track A 不交付 MCP Server。将来若交付，先有进程内只读 DTO，再有只读查询 UDS 与独立的 devpilot-mcp。"
  },
  {
    "id": "ARCH-008",
    "verdict": "confirmed",
    "evidence": [
      "apps/mac-devpilot/docs/evidence/CPU-20261120/README.md:7",
      "apps/mac-devpilot/docs/evidence/CPU-20261120/README.md:13",
      "apps/mac-devpilot/docs/evidence/CPU-20261120/README.md:23",
      "apps/mac-devpilot/docs/evidence/CPU-20261120/README.md:26",
      "Core/ConfigRepositoryStorage.swift:117",
      "Core/ConfigRepositoryStorage.swift:122",
      "Core/ServiceCatalogModel.swift:112-115",
      "App/SmartBreakDetectors.swift:42-48",
      "App/SmartBreakController.swift:398-405",
      "App/SmartBreakController.swift:489-494"
    ],
    "justification": "README 的数字属实：50 条服务配置的监视器平均 CPU 降到 0.043%，未开菜单的 10 分钟平均为 0.05%；同一份 README 第 13 行也写明关窗后的最后一次 10 分钟采样没有形成有效数据。保存走 renameat 原子替换（ConfigRepositoryStorage.swift:122），对单个文件建 vnode 监听会在首次保存后失效，应当监听父目录。每 5 秒采样一次时都会新建 DiscoverySession（SmartBreakDetectors.swift:43-45），开销没有实测。",
    "severity_after_verification": "Med",
    "round2_action": "纳入 Phase 0：目录级监听加防抖。DiscoverySession 单例列为可选优化，先测后改。"
  },
  {
    "id": "ARCH-009",
    "verdict": "confirmed",
    "evidence": [
      "App/ClipboardHotKey.swift:120-123",
      "App/ClipboardHotKey.swift:163-176",
      "App/SmartBreakDetectors.swift:290",
      "App/SmartBreakDetectors.swift:307",
      "App/SmartBreakDetectors.swift:330-346",
      "App/ClipboardPasteboard.swift:57-65",
      "apps/mac-devpilot/docs/SMART-BREAK.md:19",
      "apps/mac-devpilot/docs/SMART-BREAK.md:32"
    ],
    "justification": "两套 Carbon 实现的三处分歧属实：独占标志 kEventHotKeyExclusive 对 0；异步 Task 对同步 MainActor.assumeIsolated；passUnretained 无 deinit 对 passRetained 有 deinit。归因更正也成立：仓库文档 SMART-BREAK.md:19 写明热键基于 RegisterEventHotKey、不使用全局事件监听、无需额外权限。受 ad-hoc 重编影响的是 Keychain ACL、macOS 15.4+ 的剪贴板读取授权与登录项注册。我在 Round 1 的 SEC-001 里引用了计划『辅助功能权限可能失效』的说法而没有纠正，本轮更正；SEC-001 的结论不变。",
    "severity_after_verification": "Med；其中 Keychain 部分按我的 SEC-001 为 High",
    "round2_action": "GlobalHotKeyRegistry 合并时显式保留 exclusivity、dispatchMode 与 retain 语义；先解决签名再合并。"
  },
  {
    "id": "ARCH-010",
    "verdict": "confirmed",
    "evidence": [
      "Plan:136",
      "Plan:156",
      "Core/SmartPauseEngine.swift:3-5",
      "Core/SmartPauseEngine.swift:41-94",
      "Core/SmartBreakScheduler.swift:142-163"
    ],
    "justification": "SmartPauseReason 里没有 pendingAgentApproval；reasons 非空即进入 .suppressed，且没有上限（SmartBreakScheduler.swift:158-163）。计划在 Plan:156 写『SmartPauseEngine 收到 .pendingAgentApproval』，照此实现会无限抑制。它与我在 SEC-002 指出的伪造事件风险同源：一个可以被伪造的信号如果还能无限推迟休息，就会被利用。",
    "severity_after_verification": "Med",
    "round2_action": "有界延后放在 BreakScheduler：单调时钟、每个工作周期最多一次、累计不超过 180 秒，不打断已进入的休息。"
  },
  {
    "id": "ARCH-011",
    "verdict": "confirmed",
    "evidence": [
      "Plan:445-466",
      "apps/mac-devpilot/scripts/verify.sh:19-39",
      "docs/oh-my-tools-v2/RESOURCE-ACCEPTANCE.md:11-21"
    ],
    "justification": "低估属实：verify.sh 强制全量单测加 warnings-as-errors 与 Debug、Release 乘 arm64、x86_64 四组构建，资源验收另有 R-01 到 R-07。补救方向与我的不同：W1 在保留全部范围的前提下拉长工期，我主张先砍范围。双方都承认原排期不成立，分歧归入 D4。",
    "severity_after_verification": "Med",
    "round2_action": "由协调者裁决 D4（§3.3）。"
  },
  {
    "id": "ARCH-012",
    "verdict": "confirmed",
    "evidence": [
      "Plan:159",
      "Plan:490",
      "Core/DiagnosticRedactor.swift:56-92",
      "Core/ClipboardCapturePolicy.swift:48",
      "03-round1-claude-redteam.md §1.2 SEC-006"
    ],
    "justification": "两点都成立，而且都被低估了。正则每次调用重新编译属实（DiagnosticRedactor.swift:76-78）。我在 Round 1 实测规则 3、4、5 存在二次回溯：4 KiB 连续串单条规则 4.987 秒、完整 redact 6.56 秒，8 KiB 起超过 25 秒，应当从 Low 升为 High。JWT 规则与剧本 3 的矛盾成立，W1 的修法（用户显式触发时直读 NSPasteboard 一次）我采纳，见 §2.3。",
    "severity_after_verification": "High",
    "round2_action": "并入 SEC-006：Phase 0 先修回溯，并把计时样本固化为测试。"
  }
]
```

### 1.2 `verdicts_on_gpt_bf`

```json
[
  {
    "id": "BF-001",
    "verdict": "confirmed",
    "evidence": [
      "Core/ClipboardCapturePolicy.swift:73-83",
      "Core/ClipboardCapturePolicy.swift:98-112",
      "App/ClipboardPasteboard.swift:142-146",
      "Core/ClipboardHistoryRepository.swift:333-342",
      "R2-EXP-04"
    ],
    "justification": "R2-EXP-04 用真实的 ClipboardCapturePolicy 复现：单个 item 同时带 public.png 与 public.utf8-plain-text 时 captureKind 返回 .image；带 tEXt 凭据的 144 字节合成 PNG 能被 ImageIO 解码，permitsImage 返回 true；同样的字节当作文本送检则被拒。图片分支从不应用文本规则，PNG 快路径保留原字节。作为『零含密入库』门禁的反例成立。作为窃取用户自身密钥的攻击链偏弱，因为它要求一张带凭据元数据的图片进入剪贴板。",
    "severity_after_verification": "High（门禁口径）；Med（攻击链）",
    "round2_action": "见 §2.2：图片分支增加原字节规则扫描与二维码检测；门禁措辞收窄。"
  },
  {
    "id": "BF-002",
    "verdict": "confirmed",
    "evidence": [
      "Plan:63",
      "Plan:311",
      "Core/ServiceCatalogMigration.swift:32-48",
      "Core/ConfigRepository.swift:181-200",
      "Core/ConfigRepository.swift:328-338",
      "Core/CommandPolicy.swift:168-188"
    ],
    "justification": "ServiceExecutionDigest 的载荷只有 serviceID、ServiceConfiguration 与 toolPaths，注释写明只覆盖可执行语义、外观改动不算新命令。脚本内容被替换而配置不变时信任保持。它与我 SEC-003 指出的『同 UID 可以同时改写配置与账本』互补：即使不碰账本，内容 pin 也不成立。",
    "severity_after_verification": "High（若复用该摘要做 Skill 或 MCP 信任）；对 Core Track 不适用",
    "round2_action": "内容摘要与配置摘要分离，执行前重算并绑定一次性授权；Track A 不执行脚本。"
  },
  {
    "id": "BF-003",
    "verdict": "confirmed",
    "evidence": [
      "Plan:373-377",
      "Plan:400",
      "Core/CommandPolicy.swift:6-9",
      "Core/CommandPolicy.swift:19",
      "Core/CommandPolicy.swift:133-163"
    ],
    "justification": "bash 按名称被拒；带 bash 或 python3 shebang 的脚本被 Node 白名单拒绝。计划的 Precheck『脚本』需要限定为原生探针或既有的 Node 形式。它同时纠正了 ARCH-006 子结论 1 的措辞：解释器二进制没有被禁，被禁的是脚本。",
    "severity_after_verification": "Med",
    "round2_action": "Track B 的 S3 约束；Track A 没有 Precheck。"
  },
  {
    "id": "BF-004",
    "verdict": "confirmed",
    "evidence": [
      "Plan:405",
      "Core/ClipboardDiskStorage.swift:700-710",
      "Core/ConfigRepositoryStorage.swift:21-28",
      "R2-EXP-02"
    ],
    "justification": "R2-EXP-02 隔离实测：umask 0o177 下 mkdir(0o700) 得到 0o600，creat(0o600) 不变。与 ARCH-002 是同一根因；两份报告独立得出相同结论。",
    "severity_after_verification": "Med",
    "round2_action": "同 ARCH-002。"
  },
  {
    "id": "BF-005",
    "verdict": "confirmed",
    "evidence": [
      "Core/ManagedRunnerTransport.swift:158-196",
      "Core/ManagedRunnerTransport.swift:27-38"
    ],
    "justification": "源码锚点已核对，竞态本身是推导、未实跑。bind 接收的是 sockaddr 里的路径而不是目录 fd，校验与绑定之间有窗口；现有 deinit 已经做 inode 复核，说明原作者意识到这个窗口。属于同 UID 残余竞态，不是跨 UID 提权，与 ADR-002 的声明一致。",
    "severity_after_verification": "Med",
    "round2_action": "Track B 的 S4 采用随机的每实例路径，并在绑定后交叉核验路径、fd 与目录身份。"
  },
  {
    "id": "BF-006",
    "verdict": "confirmed",
    "evidence": [
      "Plan:405",
      "Core/ManagedRunnerTransport.swift:8-44",
      "Core/ManagedRunnerTransport.swift:136-147",
      "Core/ManagedRunnerTransport.swift:209-220"
    ],
    "justification": "算术成立：65536 字节乘以 1.9 秒约 34.59 小时，单次超时与帧上限都没有违反。现有 ManagedSocket 用单调 deadline，并经 managedIO 把轮询移出执行器；计划里的 SO_RCVTIMEO 不具备这两点。与我在 SEC-002 写的慢连接结论一致。",
    "severity_after_verification": "Med",
    "round2_action": "Track B 的 S4：整帧与整连接期限。"
  },
  {
    "id": "BF-007",
    "verdict": "confirmed",
    "evidence": [
      "Plan:395",
      "Plan:402",
      "Core/ProcessExecutor.swift:270-303",
      "R2-EXP-05"
    ],
    "justification": "公开文档（搜索摘要核实）：session/cancel 取消会话当前的前台工作，session/close 是另一件事；取消时挂起的 session/request_permission 需要回复 cancelled。取消不等于 Agent 进程或其 MCP 子进程退出。把 cancelled 响应当成停机成功会过早结束监督。",
    "severity_after_verification": "Med",
    "round2_action": "Track B 的 S5：cancelTurn 与 terminateSession 分离。"
  },
  {
    "id": "BF-008",
    "verdict": "confirmed",
    "evidence": [
      "Plan:249",
      "Plan:267",
      "Plan:450",
      "R2-EXP-05"
    ],
    "justification": "官方非交互模式文档（本轮抓取）：codex exec --json 输出 JSON Lines 事件流，供消费而不是应答；默认是只读沙盒，写能力靠 --sandbox workspace-write 或 danger-full-access，另有 --approve-for-me 走自动审查。从 stdout 拿不到执行前的审批请求，这与我在 SEC-012 写的『无头 CLI 有自己的权限模式』一致，并把它具体化了。",
    "severity_after_verification": "Med",
    "round2_action": "Track B 的 S5：按 CLI 版本与模式列出能力矩阵；没有审批能力的模式只给只读权限，不得用放宽沙盒作为回退。"
  },
  {
    "id": "BF-009",
    "verdict": "confirmed",
    "evidence": [
      "Plan:250",
      "Plan:399-402",
      "Core/ManagedRunnerTransport.swift:111-118"
    ],
    "justification": "SSE 与 NDJSON 的帧格式不同；现有 ManagedSocket 是 4 字节长度前缀 JSON；三者不能共用一个解码器。这是一条澄清项：计划没有写明 Fast Path 复用 NDJSON 解码器，但也没有分流。它对 Track A 直接相关，因为 1b 的 OpenAI 兼容适配器就是 SSE。",
    "severity_after_verification": "Med",
    "round2_action": "1b 前置：传输与帧解码分离；SSE 按规范实现，并测试跨块边界与 UTF-8 拆分。"
  },
  {
    "id": "BF-010",
    "verdict": "confirmed",
    "evidence": [
      "Plan:49",
      "Plan:465",
      "docs/oh-my-tools-v2/RESOURCE-ACCEPTANCE.md:7",
      "Core/ClipboardHistoryRepository.swift:173-175",
      "Core/ClipboardHistoryRepository.swift:222-244"
    ],
    "justification": "原文是『末次 RSS 37.73』而不是均值；『容量不等于 RSS』的提醒是对的，我在 ARCH-004 的裁决里采用了这个口径。",
    "severity_after_verification": "Med",
    "round2_action": "并入 Phase 0 的双配置基线。"
  },
  {
    "id": "BF-011",
    "verdict": "confirmed",
    "evidence": [
      "Plan:391",
      "Plan:401",
      "Core/ProcessExecutor.swift:406-432",
      "Core/ProcessExecutor.swift:483-511"
    ],
    "justification": "单行上限不约束队列总量；1000 个 64 KiB 事件约 62.5 MiB，算术成立。它还指出了 W1 补丁里 bufferingNewest 的问题：会把内存问题转成丢审批事件。",
    "severity_after_verification": "Med",
    "round2_action": "Track B 的 S5：总字节预算，控制事件走专用通道。"
  },
  {
    "id": "BF-012",
    "verdict": "confirmed",
    "evidence": [
      "Plan:80",
      "Core/LaunchAuthorizationBroker.swift:89-95",
      "Core/LaunchAuthorizationBroker.swift:137-171"
    ],
    "justification": "现有机制是随机 nonce 加登记与身份比对，没有签名或 MAC。Plan:80 的『一次性签名授权』是措辞错误。",
    "severity_after_verification": "Low",
    "round2_action": "更正文案。"
  }
]
```

### 1.3 裁决说明

**ARCH-001 为什么是 disputed** `[实测基线]`

W1 的头条结论是「`BotBackendAdapter` 返回非 `Sendable` 的 `AsyncThrowingStream`，在 Swift 6 严格并发下无法编译」。R2-EXP-01 没有复现：

- 工程用的是 `swift-tools-version: 6.0`（`apps/mac-devpilot/Packages/DevPilotCore/Package.swift:1`），`project.pbxproj:114-115` 设了 `SWIFT_STRICT_CONCURRENCY = complete` 与 `SWIFT_TREAT_WARNINGS_AS_ERRORS = YES`。
- 我用同一组语言设置编译计划里的协议与一个 actor 实现，编译通过，运行正常。
- 对照组让 actor 返回一个非 `Sendable` 的类实例，编译器立刻报 `non-Sendable … result can not be returned from actor-isolated instance method`。说明检查是有效的，是 `AsyncThrowingStream` 本身可以跨 actor 边界返回。

W1 的这条结论可能在别的工具链版本上成立，但对本工程不成立。它的另外两条子结论（默认无界缓冲、SIGINT 一步缺出生戳核验）是真的，所以整条记为 disputed，严重度降为 Med，并随 Tier 1 移出 Core Track。

**两份 Round 1 互相矛盾的地方**

| 议题 | W1 的说法 | W2 的说法 | 本轮核验 |
| :--- | :--- | :--- | :--- |
| Python 是否被 `CommandPolicy` 全面禁用 | 「硬拒一切 Python/Shell 脚本」 | 「Python 全部被策略阻止也是错误结论」 | W2 正确。解释器二进制不在禁用名单（`Core/CommandPolicy.swift:6-9`），被拒的是带非 Node shebang 的脚本（`:133-163`）。实际后果仍然成立，原因换成了 venv 的 argv[0]（R2-EXP-03）。 |
| `bufferingNewest(256)` 是否是合适的修补 | 建议用它给流加上界 | 丢弃审批或终态事件会把内存问题转成权限错误 | W2 正确。控制事件不能用丢旧策略，要走专用通道。 |
| 「+72 MiB」的证据类型 | 标为实测基线上限 | 预算容量不是实际 RSS | W2 正确。容量是源码事实，RSS 没有实测过；结论（门禁必须分配置重测）不受影响。 |

**没有发现的 false-positive**

BF 的 12 条都成立。其中 BF-005、BF-006、BF-007、BF-011 属于按计划文字实施会出现的反例，仓库里现在没有对应代码，W2 自己也这样标注了；我核对的是它们的源码锚点与推理。

---

## 2. 对 Round 1 裁剪的压力测试，以及 W1/W2 前置事项的整合

### 2.1 「本地机器人」挑战：裁剪后的 MacDevPilot 还算不算 Local Bot

**问题**

用户要的是「实现一个本地的机器人」。计划把它展开成一个 6 层的 Agent 运行时（`Plan:184-191`）。我在 Round 1 砍掉了其中 6 块：Hook 接收器、FTS5 与记忆、ACP 与 Stream-JSON 客户端、Skills 与 MCP 客户端、Cron、IM Bridge。砍完之后剩下的还是不是一个「本地机器人」，需要正面回答。

**先把「本地机器人」拆成可检验的属性**

| # | 属性 | 含义 | 砍完后是否还在 |
| :---: | :--- | :--- | :--- |
| 1 | 在本机运行，常驻开销小 | 菜单栏里的原生进程 | 在 |
| 2 | 能对话 | 能输入问题，流式看到回答 | 在（1b） |
| 3 | 能连续对话 | 同一次会话里记得上一轮 | 在（会话内多轮，Round 1 没有写清楚，本轮补上） |
| 4 | 懂本机 | 知道服务、端口、剪贴板里是什么 | 在（只读原生工具） |
| 5 | 默认不出机 | 敏感上下文只去本地模型 | 在（OD-2 裁决） |
| 6 | 能动手，但先问 | 把诊断变成一键动作 | 在（1c 提案卡） |

被砍的 6 块对应的不是这 6 条，而是另外三件事：无人值守地长期运行（Cron、Hook、IM）、跨会话积累（FTS5、人格）、替用户写代码（ACP）。这三件事是 Agent 运行时的特征，不是本地机器人的必要条件。

**一处我说得不够**

Round 1 把「FTS5 记忆」整体砍掉时，没有区分跨会话记忆与会话内多轮。没有会话内多轮，`@bot` 只是一个带模型调用的搜索框，用户的追问（「那第二条具体怎么做」）会落空。这是机器人的最低体验，必须放进 1b。代价很小：一个内存里的消息数组，按轮数或 token 上限截断，关窗即清。

**逐项压力测试**

| 被砍的能力 | 它在「本地机器人」里的角色 | Track A 用什么顶上 | 什么时候必须补回来 |
| :--- | :--- | :--- | :--- |
| Hook 接收器 | 注意力雷达的数据源 | Orca Level 0 的只读命令 | 这台机器上没有 Orca |
| FTS5 与记忆 | 跨会话积累 | 会话内多轮，不保存 | 用户明确要「记住我的偏好」，并且接受独立的存储与审批流程 |
| ACP 与 Stream-JSON | 让机器人自己写代码 | 转交 Orca | 没有 Orca，或者用户要在面板里完成编码 |
| Skills 与 MCP 客户端 | 让机器人会用外部工具 | 不超过 5 个只读原生工具 | 用户要接入已有的 MCP 服务器或技能库 |
| Cron | 主动巡检 | 不做 | 没有 Orca Automations，也没有 Hermes Cron |
| IM Bridge | 从手机使用机器人 | 不做，只出通知 | 没有 OpenClaw 或 Hermes 网关 |

最后一列说明这些能力不是永远不需要，而是取决于用户机器上有没有 Orca、Hermes、OpenClaw。计划 §1.3（`Plan:73`）写的是用户本机三样都有，所以对当前用户它们不是必需；换一台机器就未必。这就是双轨的依据。

**双轨路线图**

- **Track A，Core Desktop Assistant**：默认轨道。在任何机器上成立，不依赖 Orca、Hermes、OpenClaw。
- **Track B，Standalone Local Bot**：可选轨道。给没有这些工具的机器或用户，逐项补回被砍的能力。它不进 Phase 1。

| 轨道 | 阶段 | 交付 | 新增信任面 | 硬前置 |
| :---: | :--- | :--- | :--- | :--- |
| A | Phase 0 | 自签证书签名与 Hardened Runtime；安全合同 v2；`DiagnosticRedactor` 回溯修复；检测语料与门禁口径；带 owner 的 ConfirmationArbiter 与 PanelMode；剪贴板图片内存与双配置基线；目录级配置监听；GlobalHotKeyRegistry | 0 | SEC-001、004、005、006、015；ARCH-003、004、008、009；BF-010 |
| A | 1a 确定性面板 | 面板模式；带显式分隔符的前缀路由；`/port`、`/svc` 跳转到既有界面；`/tool` 四个工具；拦截横幅（B+′） | 0 | ARCH-003；REQ-001、002、003、019 |
| A | 1b 本地机器人 | `@bot`：多行输入、SSE 流式、会话内多轮、不超过 5 个只读原生工具、完整载荷门禁、单一 OpenAI 兼容适配器 | 1 条出站 HTTPS | SEC-007、018；REQ-013；BF-009 |
| A | 1c 提案卡 | 既有 proposal 的包装，一卡一动作，面板内确认 | 0 | SEC-014、015；ARCH-003 |
| B | S1 | 纳管本地推理服务，只限原生二进制 | 0 | ARCH-006；REQ-007；BF-003 |
| B | S2 | 可选的会话历史持久化 | 1 个本地存储 | ARCH-005；REQ-001 |
| B | S3 | 定时触发与确定性 Precheck，只读通知 | 0 | BF-003；REQ-015 |
| B | S4 | 注意力雷达：先 Tier 3，再 Tier 2 Hook | 1 个常驻 UDS；写入宿主配置文件 | ARCH-002、010；SEC-002、019；REQ-004、010；BF-004、005、006 |
| B | S5 | 委托式 Agent 会话（ACP、Stream-JSON） | 子进程与完整环境 | ARCH-001；SEC-012；REQ-012、017；BF-007、008、009、011 |
| B | S6 | 远程：先只出通知，再评估入站只读 | 1 条入站通道 | REQ-016；OD-5 的裁决 |

**Track B 的准入闸门** `[待业务与合规签署]`

两条同时满足才启动：

1. Track A 的 1b 已经发布并通过门禁。
2. 至少出现一个具体触发：要在一台没有 Orca 或 Hermes 的机器上使用；要分发给其他人；或者 1b 的使用数据显示，超过三成的请求因为缺少被砍的能力而无法完成。

**两轨都不做的清单**（除非用户另行决定）：Skills 加载器、MCP 客户端、人格文件、V2 主窗口、ToolDock Deep Link、IM 写操作。

**规模对比** `[统计推导/工程估算]`

| | 计划原案 | W1 方案 | 本轮 Track A |
| :--- | :--- | :--- | :--- |
| Phase 0 | 1 周 | 2 周 | 约 2 周 |
| 首个可用切片 | Phase 1 共 3–4 周 | 1A 3 周加 1B 2.5–3 周 | 1a 约 1.5–2 周加 1b 约 2–3 周 |
| 首个切片的出站端点、入站接口、子进程种类 | 1–4、1、1–2 | 1、1（只读 UDS 加 devpilot-mcp）、1–2 | 1、0、0 |

Track A 的总工期与 W1 接近，差别在于同一时间段里交付的范围更窄，新增的信任面更少。

### 2.2 OD-3：B+ 经受三个压力点之后改成 B+′

**压力点 1：BF-001，图片分支完全不经过 L1** `[实测基线]`

R2-EXP-04 的结果：一张带 `tEXt` 凭据的合成 PNG，连同文本类型一起出现在同一个剪贴板 item 上时，`captureKind` 返回 `.image`，`permitsImage` 放行；而文本内容本身如果单独送检是会被拒的。图片分支从不应用文本规则，PNG 快路径原样保留字节（`App/ClipboardPasteboard.swift:142-146`）。

B+ 只处理文本，所以对这个路径没有任何作用。门禁写的是「零含密入库」（`Plan:462`），这个路径不在保证之内。

处理办法：

- 图片原字节先过一遍 L1 规则。实测同一份字节当作文本送检会被拒，所以这一步能拦住 tEXt、iTXt、zTXt、EXIF 这类文本块里的凭据，代价是对不超过 10 MiB 的数据跑一遍有界正则。
- 做二维码检测，`otpauth://` 与 `WIFI:` 载荷直接拒收，守住 Tier C 红线。
- 门禁措辞收窄为「合格文本、图片元数据、二维码载荷」。像素里的密钥不在保证范围内；磁盘模式下持久化图片改为显式同意 `[待业务与合规签署]`。
- 图片优先于文本的既有分类顺序不变，只给图片路径增加准入条件；规范需要同步更新（W2 的 REQ-002）。

**压力点 2：macOS 15.4+ 的剪贴板读取授权**

现有代码把 `.ask` 当成「每次显式的用户操作最多触发一次读取」来处理（`App/ClipboardController.swift:467-472`、`:530-534`、`:585`）：读取一次之后 `mayAttemptPrompt` 被置回 false，之后的轮询直接停下。也就是说，在这个设置下，每一次读取系统剪贴板都可能带来一次系统询问 `[统计推导/工程估算]`，询问的确切频次没有在本机实测。

B+ 写的是「点击横幅时重新读取此刻的剪贴板」。这会产生第二次读取，也就可能有第二次系统询问，正好落在 15 秒闭环的中间。

**压力点 3：连续两次复制**

```
T+0.0s  复制含密钥的报错 → 被拦截，横幅出现（不保留内容）
T+0.6s  想先粘一条命令，于是复制了一条 curl
T+3.0s  回头点横幅上的「脱敏并复制」
        → 此刻剪贴板里是那条 curl，不是报错
        → 脱敏了一条无关内容，报错已经找不回来
```

这正是 OD-3 想解决的痛点（「找不到内容去脱敏」）。B+ 在这个时序下把它又带了回来。

**结论**：完全不驻留的 B+ 不成立，需要一个暂存；但不需要计划里那个 60 秒的隔离区列表。

**B+′：单槽瞬态缓冲**

```
采样读到文本 ── L1 无命中 ──▶ 正常入库
             └─ L1 命中 ──▶ 纯凭据？── 是 ──▶ 丢弃，不占槽
                            └ 否（混合）─▶ 槽位 = {原始字节, 命中类别, 截止时刻 = 现在 + 60 秒}，显示横幅

槽位 ── 下一次拦截 ─────────────────▶ 替换
     ── 60 秒、睡眠、锁屏、忽略、退出 ──▶ 清除
     ── 脱敏并复制 ─▶ 全量检测 ─ 通过 ─▶ 写入剪贴板（带 transient 标记）─ 可选：显式保存 ─▶ 再过一次 L1 ─▶ 入库
                                └ 未通过 ─▶ 拒绝，并说明还有哪一类命中
     ── 问 Bot ────▶ 走完整载荷门禁
```

**不变量**

1. 槽位里的原始字节不进入 `entries`、`history.sqlite3`、搜索、预览缓存、审计、日志、记忆或任何对外接口。
2. 槽位最多 1 条，不超过 64 KiB，不超过 60 秒，按单调时钟计。
3. 界面只渲染摘要（命中类别、字节数、剩余时间），从不渲染原文。
4. 系统剪贴板只在采样那一刻被读取；横幅上的动作都从槽位取数据，不再读剪贴板。这同时消除了压力点 2 的二次询问。
5. 清除之后不可访问：释放引用并重置字节，尽力而为，不承诺物理擦除。
6. 「脱敏并复制」的结果不会自动进入历史。要保留只能走显式保存，而显式保存之前必须再过一遍完整检测。

**与两份 Round 1 的对照**

| | 计划的 A | W1 的约束版 A | W2 的 REQ-001 | B+′ |
| :--- | :--- | :--- | :--- | :--- |
| 纯凭据继续拒收 | 是 | 是 | 判别域需签署 | 是 |
| 独立于 Repository | 否（瞬态条目） | 是 | 是 | 是 |
| 容量上限 | 未定 | 8 条，2 MiB | 有界 | 1 条，64 KiB |
| 原文是否上屏 | 是，列表里可选 | 是 | 未规定 | 否 |
| 转存到历史 | 一键 | 未禁止 | 必须是显式状态 | 只能显式保存，且先复检 |
| 到期承诺 | 内存抹除 | 清零 | 措辞需签署 | 不可访问，不承诺物理擦除 |
| 再读一次剪贴板 | 不需要 | 不需要 | 未规定 | 不需要 |

B+′ 接受了 W1 的三道硬约束，也满足 W2 要求的独立生命周期。它比两者都更严的地方是原文不上屏，也没有一键转存。

**仍然留给用户决定的** `[待业务与合规签署]`

- 进程里短暂保留一份密钥文本是否可以接受。完全不接受的话，只能回到「拦截即丢弃」。
- 「纯凭据」与「混合文本」的判别规则。我的建议是一条确定性规则：去掉首尾空白后，整个文本就是一次命中的内容，算纯凭据。规则连同样本集一起签署。
- 槽位容量。开发者通常一次只处理一段报错，1 条够用；如果使用数据显示经常连续拦截多条，再放宽到最多 8 条。

**验收**

- 槽位内容不出现在 `entries` 与任何落盘文件里（测试断言）。
- 睡眠、锁屏、退出之后槽位为空。
- 横幅动作不调用剪贴板读取 API（用假 pasteboard 计数）。
- R2-EXP-04 那张 PNG，以及带 `otpauth://` 二维码的图片，都被拒收。

### 2.3 SCOPE-009 复核：恢复 `/tool jwt`

Round 1 我把 jwt-parser 从首批工具里砍掉了，理由是它以 token 为输入，离密钥太近。W1 的 ARCH-012 与 W2 的 REQ-019 指出了同一个事实：L1 的第 6 条规则会拒收独立的 JWT（`Core/ClipboardCapturePolicy.swift:48`），所以剧本 3（`Plan:159`）里「复制 JWT，在面板里选中它」根本走不通。两份报告的修法一致：用户显式触发 `/tool jwt` 时直接读一次系统剪贴板，本地解码，只在面板里显示。

**我改变结论**，理由有三条：

- 契约不变。L1 继续拒收 JWT，不放宽纯密钥红线。
- 路径是瞬态的。读取一次，解码，显示；不进历史，不落盘，不出网。
- 需求是真的。「这个 token 过期了没有、里面是什么 scope」是调试鉴权时的高频动作。

**`/tool jwt` 的规格**

- 只在用户显式输入 `/tool jwt` 并回车时读取系统剪贴板一次。
- 内容必须匹配 JWT 形态，否则提示「剪贴板里不是 JWT」，不做任何处理。
- 显示 header 与 claims：算法、签发与过期时间、剩余有效期、scope，并标注「未验签」。
- 只显示。要带走 claims 需要再按一次「复制」，而且这个结果不带「问 Bot」入口，因为 claims 里可能有邮箱之类的个人信息。
- 读到的原始 token 不写日志，不进 `entries`，不进任何工具输出。
- 在 `.ask` 设置下，这一次读取可能带来一次系统询问；它是用户亲手触发的，可以接受。`.denied` 时直接提示去系统设置。

**推广成 Tier A 工具的通用规则**

| 规则 | 说明 |
| :--- | :--- |
| 只能显式触发 | 没有后台或自动执行 |
| 读取系统剪贴板至多一次 | 只对白名单里的工具开放，目前只有 `jwt` |
| 结果先显示 | 写回剪贴板是另一次显式动作 |
| 写回必须经过控制器 | 现有的自写识别要求 `changeCount` 与 marker 都对上（W2 的 REQ-003），所以需要一个由控制器登记的写入入口，不能直接写 `NSPasteboard` |
| 不隐式产生历史条目 | 要保存就显式保存 |
| 不记录内容 | 审计里只有工具名与时间 |

首批工具据此定为四个：JSON 格式化、时间戳、Base64 与 URL、`jwt`。UUID 与 Hash 生成器继续不进首批：价值低，输出还会和熵规则打架（SEC-010）。

### 2.4 W1/W2 工程前置事项的整合

| 来源 | 前置事项 | 落到哪里 | 处理 |
| :--- | :--- | :--- | :--- |
| ARCH-003 | 带 owner 的抢占；面板内确认层；按模式切换 `hidesOnDeactivate` 与键位；流式会话归属模型对象；前缀需要显式分隔符 | Phase 0 设计，1a 与 1b 实现 | 采纳。1a 先做成跳转：`/port 3080` 打开菜单的端口页并选中占用行（既有入口见 `App/ServiceMenuView.swift:276-282`），面板内确认放到 1c，这样 1a 不新增确认面 |
| ARCH-004、BF-010 | 图片内存与双配置资源基线 | Phase 0 | 采纳，Round 1 的漏项 |
| ARCH-006、BF-003 | 解释器、venv 的 argv[0]、健康检查、stdin、`${` 的限制 | Track B 的 S1 与 S3 | 采纳为 Track B 的约束；Track A 不受影响 |
| BF-002 | 内容摘要与配置摘要分离 | Track B 的 S3 与 S5 | 采纳；Track A 不执行脚本 |
| BF-008 | `codex exec --json` 没有执行前审批 | Track B 的 S5 | 采纳；同时佐证把编码任务交给 Orca |
| BF-009 | SSE 与 NDJSON 分流 | 1b | 采纳。1b 只需要 SSE 一种帧格式 |
| ARCH-001 | 不在 actor 内做阻塞 IO；流的总字节预算；每一步发信号前核验出生戳 | Track B 的 S5 | 采纳这三条；不采纳 `bufferingNewest` 作为控制事件的策略 |
| ARCH-002、BF-004、BF-005、BF-006 | 不用 umask；非阻塞读写；整帧与整连接期限；随机的每实例路径 | Track B 的 S4 | 采纳 |
| ARCH-007 | MCP 需要跨进程的只读通路 | Track A 不做 | 我在 SEC-016 的缓解措施补上「先有进程内 DTO，再有只读 UDS」 |
| ARCH-008 | 目录级配置监听；DiscoverySession 单例 | Phase 0 | 监听方式采纳；单例先测后改 |
| ARCH-009 | 热键合并时保留三处语义差异；签名先于 Keychain | Phase 0 | 采纳 |
| ARCH-010、REQ-004 | 有界延后放在 BreakScheduler，不进 SmartPauseEngine | Track B 的 S4 | 采纳；Track A 的雷达只读 Orca 状态，不触发延后 |
| REQ-001 | 隔离内容的独立生命周期 | 1a | 采纳，体现在 B+′ 的状态机与不变量里 |
| REQ-002 | 图片优先是既有契约，改保证范围要同步改规范 | 1a | 采纳：不改分类顺序，只增加图片准入条件并更新规范 |
| REQ-003 | 工具写回剪贴板与新增历史是两件事 | 1a | 采纳，写进 §2.3 的通用规则 |
| REQ-013 | 预览批准绑定请求摘要与目的地 | 1b | 采纳，与我 SEC-007 的摘要绑定一致 |
| REQ-016 | 远程确认卡不能直接用 30 秒的本地 proof | Track B 的 S6 | 采纳 |

### 2.5 我在 Round 1 需要修正的地方

| # | Round 1 的说法 | 问题 | 修正 |
| :---: | :--- | :--- | :--- |
| 1 | SCOPE-009：jwt-parser 不进首批 | 与剧本 3 冲突；W1、W2 给出了不放宽 L1 的实现方式 | 恢复为显式触发、只显示的 `/tool jwt`（§2.3） |
| 2 | SCOPE-016：OD-3 选 B+，完全不驻留 | 连续两次复制会丢内容；再读一次剪贴板可能多一次系统询问 | 改为单槽瞬态的 B+′（§2.2） |
| 3 | SCOPE-002：Phase 0 是四件事 | 漏了图片内存与双配置基线、目录级配置监听、热键合并语义 | Phase 0 扩为八项（§2.1 表） |
| 4 | §2.3：1a 的 `/port` 直接复用既有确认遮罩 | 面板会在确认出现时被 CombineLatest4 关闭，遮罩无处渲染（ARCH-003） | 1a 改为跳转；面板内确认需要带 owner 的仲裁，放到 1c |
| 5 | SEC-001：引用计划「辅助功能权限可能失效」 | Carbon 热键不依赖辅助功能权限（ARCH-009） | 受影响的是 Keychain ACL、macOS 15.4+ 的剪贴板读取授权与登录项注册；结论不变 |
| 6 | §2.5 OD-4：Smart Break 联动只读雷达状态 | 没有说明延后必须有界（ARCH-010、REQ-004） | 联动只读 Orca 状态且不触发延后；有界延后归 Track B 的 S4 |
| 7 | SEC-016：MCP Server 作为独立 helper，与主 App 之间只有只读 DTO | 没有说明这层跨进程通路从哪里来（ARCH-007） | Track A 不做；做的话先有进程内 DTO，再有只读 UDS |
| 8 | SCOPE-006：砍掉记忆与 FTS5 | 没有区分跨会话记忆与会话内多轮 | 会话内多轮进 1b；跨会话记忆继续不做 |

---

## 3. 最终收敛清单

### 3.1 High 问题三方对照

只列至少一方评为 High、或经 Round 2 核验后应为 High 的问题。

| 编号 | 问题 | W1 | W2 | W3（Round 2 后） | 状态 |
| :--- | :--- | :--- | :--- | :--- | :--- |
| C-01 | ad-hoc 签名使 Keychain ACL 等随每次重建失效 | ARCH-009（Med） | §3 注记，未计分 | SEC-001（High） | 三方共识，严重度取 High |
| C-02 | Secret Guard 检出率不足，「零漏放 100%」不成立 | 未测 | REQ-020 与 §5 的复测 | SEC-005（High） | 共识；W2 独立复现了规则差异 |
| C-03 | `DiagnosticRedactor` 二次回溯 | ARCH-012（Low，未测） | 未涉及 | SEC-006（High，实测） | 事实无争议，严重度按实测取 High |
| C-04 | 图片分支绕过 L1（PNG `tEXt`） | 未涉及 | BF-001（High） | SEC-009（Med），本轮实测确认 | 共识；门禁口径取 W2，攻击链定级取 W3 |
| C-05 | L2 门禁作用在剪贴板条目而不是完整请求 | 未涉及 | REQ-013 | SEC-007（High） | 共识 |
| C-06 | OD-3 隔离区的设计 | 约束版 A | REQ-001 要求独立生命周期 | B+ 改为 B+′ | 见 D1 |
| C-07 | OD-2 默认出云 | 本地优先，云端显式开启 | REQ-013 | 按数据类别，敏感上下文默认本地 | 三方都反对计划的 A |
| C-08 | OD-5 IM 写操作 | Phase 2 锁定 B，L1 延后 | REQ-016 | 只出 | 共识：Phase 2 不做 L1 |
| C-09 | 委托式 Agent 会话的致命三件套 | ARCH-001（传输设计） | BF-007、008、009、011，REQ-012、017 | SEC-012 | 共识：前置条件多，不进 Core |
| C-10 | Hook 通道与安装器 | ARCH-002；把 Hook 服务器放进 Phase 2 | REQ-010，BF-004、005、006 | SEC-002、019；Hook 接收器移出 Core | 安全属性共识；范围见 D2 |
| C-11 | WP12 MCP Server 进 Phase 1 | ARCH-007：拆成 1A 与 1B | REQ-014 | SCOPE-003：移出 Phase 1 | 共识：Phase 1 前半不做；位置见 D3 |
| C-12 | 面板复用的四重冲突 | ARCH-003 | §3 注记 | SEC-015、SCOPE-014，本轮升格 | 三方共识 |
| C-13 | RSS 门禁与图片内存 | ARCH-004 | REQ-005、BF-010 | Round 1 漏项，本轮采纳 | 三方共识 |
| C-14 | 配置摘要不是内容 pin | 未涉及 | BF-002 | SEC-003、017 | 共识 |
| C-15 | 执行底座与 Python 服务、Precheck 脚本不兼容 | ARCH-006 | REQ-007、BF-003 | Round 1 未覆盖，本轮实测确认 | 共识；ARCH-006 子结论 1 的措辞已更正 |
| C-16 | 用现有 SQLite 存储承载 FTS5 | ARCH-005 | §3 注记 | SCOPE-006 | 共识；Track A 不做 |
| C-17 | Phase 0 与 Phase 1 的排期 | ARCH-011：拉长并拆分 | REQ-018：数字降为估算 | SCOPE-001、011：先砍范围 | 见 D4 |
| C-18 | 待审批信号对 Smart Break 的影响 | ARCH-010 | REQ-004 | SEC-002 的一部分 | 三方共识 |
| C-19 | Hook 安装器的多写入者冲突 | 未评估 | 未评估 | SEC-019（High） | W3 独有；无人反驳，也无人独立复核；证据是 Round 1 的本机只读输出 |

关于 C-19：`orca agent hooks status` 显示计划要写的 5 个文件里 4 个由 Orca 托管，`~/.claude/settings.json` 有 59 KB。两位专家没有评估安装器这一面。这条 High 没有争议，但只有一方出具了证据，建议协调者直接采信，或者让任一 worker 用同一条只读命令复核一次。

### 3.2 已达成的三方共识

1. 签名先于 Keychain。ad-hoc 的 designated requirement 是 cdhash，Phase 0 先换成本机自签证书。
2. Secret Guard 的「零漏放 100%」不成立，改成带样本集的漏收率与误报率门禁；纯凭据继续拒收。
3. `DiagnosticRedactor` 有二次回溯，修好之前不能当 L2 的基础。
4. L2 门禁的对象是完整出站请求，确认要绑定请求摘要与目的地。
5. 回环地址不等于本地推理；端点的数据类别由用户确认，敏感上下文默认只去 on-device 端点。
6. Phase 2 不做 IM 写操作。
7. Hook 通道是不可信输入，只用于展示；环境变量 nonce 不是隔离边界。
8. 委托式 Agent 会话的前置条件很多，不进 Core Track。
9. WP12 MCP Server 不进 Phase 1 的前半；Presence 的暴露范围需要签署。
10. 面板复用必须先解决带 owner 的抢占、按模式区分的生命周期与键位。
11. 资源门禁必须分配置重测，同时采 RSS 与 phys_footprint；图片内存的处理是 Phase 0 的硬前置。
12. 配置摘要不是内容 pin。
13. 待审批信号对 Smart Break 的影响必须是有界延后。
14. 剪贴板的图片路径需要准入条件，门禁措辞要收窄。

### 3.3 仍需协调者裁决的分歧

这四条都是范围与产品取舍，没有一条是安全问题上的事实分歧。

| 编号 | 分歧 | 各方立场 | 我的推荐 |
| :--- | :--- | :--- | :--- |
| **D1** | OD-3 用哪种暂存 | W1：约束版 A，最多 8 条，原文可在列表里选中。W2：要求独立生命周期与签署，不选边。W3：B+′，1 条，原文不上屏。 | B+′。它满足 W1 的三道硬约束与 W2 的生命周期要求。容量先取 1，按使用数据再放宽。需要用户签署 §2.2 列出的三项。 |
| **D2** | 注意力雷达的数据源 | W1：Phase 2 自建 Hook 接收器（`SameUserHookSocketServer`）。W2：只给出安全约束。W3：Core 只用 Orca Level 0，自建接收器归 Track B 的 S4。 | W3。对已有 Orca 的当前用户，自建接收器的收益只是一个角标，代价是全机爆炸半径（C-10、C-19）。如果用户确认要在没有 Orca 的机器上使用，再启动 S4，并带齐 ARCH-002、ARCH-010、SEC-002、SEC-019、REQ-010、BF-004 到 BF-006 的前置。 |
| **D3** | WP12 MCP Server 放在哪里 | W1：Phase 1B，包含只读查询 UDS 与 devpilot-mcp。W2：需要独立的 schema、信任分型与 Presence 签署。W3：移出 Phase 1，等出现消费者再评估。 | W3。进程内的只读查询 DTO 保留，作为 1b 原生工具的数据来源；这一点 W1 的 1A 与 W3 的 1b 是一致的。跨进程的 UDS 与 MCP 代理不做。 |
| **D4** | Phase 1 的补救方式 | W1：保留全部范围，Phase 0 拉到 2 周，Phase 1 拆成 1A 3 周加 1B 2.5–3 周。W2：把数字降为估算，不选边。W3：先砍范围，按 Track A 的 1a、1b、1c 交付。 | W3 的 Track A。W1 的 1A 与 1B 边界和 Track A 的 1a 与 1b 大体对应，阶段命名可以直接沿用 W1 的。 |

**不需要裁决、但记录在案的小差异**

- OD-2：W1 主张自动探测本地端点，W3 主张由用户显式声明类别。合并方式是探测只用来给出候选提示，类别必须由用户确认，因为回环端点也可能转发到云端。
- OD-5：W1 允许 Phase 2 做入站只读，W3 主张只出。Core Track 只出；入站只读留给 Track B 的 S6。

### 3.4 Round 2 是否足够

**判定：足够。** 理由有三条：

1. 三方之间没有剩下事实层面的 High 分歧。唯一一条被我判为 disputed 的 ARCH-001，其核心论断已由 R2-EXP-01 在本机工具链上证伪，并给出了复现方法。
2. 四个待裁决项都是范围取舍，§3.3 给出了推荐默认值。协调者采纳默认值即可关闭。
3. 我自己的 8 处修正已经并入，W1 与 W2 指出的漏项已落进路线图。

**只有下面三种情况才需要再开一轮**

- 用户否决双轨拆分，要求在一条轨道里交付完整的 Local Bot。那是一次重新规划，不是再审。
- 用户对 D1 选择「完全不接受进程内暂存」。那样 OD-3 直接回到「拦截即丢弃」，同样不需要再审。
- 协调者对 ARCH-001 的工具链结论有疑问。按 R2-EXP-01 的步骤复现即可，约一分钟。

**仍然没有实测、保留为未运行的项目**

- Round 1 §3 列出的 EXP-01 到 EXP-06：Keychain 弹窗次数、shim 冷启动、检出语料基线、委托模式、宿主配置写入与 YAML 往返、回溯计时固化。
- 图片满载时的 RSS 与 phys_footprint。
- 每 5 秒新建 `AVCaptureDevice.DiscoverySession` 的实际开销。
- macOS 15.4+ 在 `.ask` 设置下系统询问的确切频次。

### 3.5 Round 2 之后的严重度变化

| 条目 | 原评级 | 现在 | 依据 |
| :--- | :--- | :--- | :--- |
| ARCH-001 | High | Med | 「不可编译」不成立（R2-EXP-01）；另两条子结论成立，且只在实现 Tier 1 时生效 |
| ARCH-002 | High | Med（建议） | 竞态真实但窗口极窄，修复平凡 |
| ARCH-012 | Low | High | 实测二次回溯（并入 SEC-006） |
| SEC-009 | Med | Med（攻击链）；门禁口径按 High 处理 | BF-001 经 R2-EXP-04 确认 |
| SEC-015 | Med | Phase 0 的硬前置 | ARCH-003 给出了四重冲突的源码证据 |

---

## 4. 本轮引用的外部来源

以下来源在 2026-12-06 核对，只用于确认协议语义。

- [Agent Client Protocol — v1 Overview](https://agentclientprotocol.com/protocol/v1/overview)
- [Agent Client Protocol — v2 Schema](https://agentclientprotocol.com/protocol/v2/schema)
- [OpenAI Codex — Non-interactive mode](https://learn.chatgpt.com/docs/non-interactive-mode)（`https://developers.openai.com/codex/noninteractive` 的跳转目标）

