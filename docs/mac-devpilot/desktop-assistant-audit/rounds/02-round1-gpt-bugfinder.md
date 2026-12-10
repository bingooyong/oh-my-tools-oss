# Round 1：需求澄清与形式化反例审计

审计角色：Clarifier & Bug-Finder；日期：2026-12-06；目标提交：`c6a30604b2c00cf8206421751961a47696829faf`，分支 `bingooyong/plan-desktop-assistant-local`。

结论：规划尚不能作为冻结后的实施契约。主要阻断点是含密隔离与图片优先级的冲突、把服务执行摘要当作技能内容信任、Hook 文件系统与读期限边界、把单向事件流当作可审批 RPC，以及资源门禁的基线和负载口径不一致。以下共列 REQ-001～REQ-020；计分项 BF-001～BF-012，其中 High 2 项、Med 9 项、Low 1 项，总分 66。分值只用于本轮反例排序，不是漏洞发生概率或 CVSS。

## 证据口径、隔离与覆盖范围

- `[实测基线]`：本轮重新读取的源码/规范、实际命令结果和内存内合成验证；源码事实只证明静态行为，不代表 App 运行验收。历史性能数值明确写作“历史实测记录”，不充作本轮实测。
- `[统计推导/工程估算]`：由字节数、状态机、调用顺序与协议定义推导的反例；所有时延、容量目标和工期若未经当前隔离负载测量，均属于这一类。
- `[待业务与合规签署]`：数据保留、出云、远程授权及有意改变现有交互/隐私契约的产品决定。不能用工程默认值代替签署。
- 编号、版本号、日期、源码行号与评分是定位/分类元数据；不当作性能测量。本文源码路径均相对仓库根目录；`PLAN` 指 `docs/mac-devpilot/DESKTOP-ASSISTANT-LOCAL-BOT-PLAN.md`。
- 已先读基线快照和完整 PLAN，并对照题定 App/Core/Runner 文件；补读了 `ServiceCatalogMigration.swift`、`ManagedServiceModels.swift`、`RunnerRequest.swift`、`SmartBreakScheduler.swift`、工程构建设置及 Tauri capability。未读取禁止的运行期目录、密钥文件或真实会话。
- 本轮只写本报告。未运行 `xcodebuild`、App、服务启停、网络凭据探测、提交、推送或真实信号；没有为了验证 POSIX 时序去抢占实际 socket 或修改进程 umask。协议查证只访问公开的一手规范。

## 1. Requirements Ambiguity & Contract Boundary Audit

### REQ-001：L1 需要独立数据生命周期，不能给现有 Bool 放行器加一个超时注释

**锚点**：PLAN:138、152、448、462、490；`ClipboardCapturePolicy.swift:108`；`ClipboardController.swift:602`；`ClipboardHistoryRepository.swift:280`、296、374。

`[实测基线]` 当前策略只有 `permitsText -> Bool`，命中凭据即在采样器丢弃；Repository 再次校验后直接按 `mode == .disk` 设置持久化，`saveToDisk` 没有隔离来源限制。现有 `ClipboardEntry` 也没有 taint、隔离到期或禁止固定/保存标记。不能把混合含密文本暂存为普通 `.text`，再指望 UI 按钮默认不保存。

**需冻结**：独立 `EphemeralSecretItem` 与有界隔离存储；状态 `quarantined -> expired | discarded | sanitizedCandidate -> explicitSaved`；原始内容不得进入 Repository、搜索索引、预览缓存、审计、记忆或 MCP。`[统计推导/工程估算]` 60s 应从接收时的单调时钟开始，睡眠/恢复、面板一直打开、正在生成脱敏预览、取消任务和退出都要有定义；删除对象引用不等于 Swift String/Data 的物理安全擦除。`[待业务与合规签署]` 承诺应是“到期不可访问并释放受控引用”还是可证明的物理擦除；纯密钥/混合文本的判别域和隔离的 opt-in 同意范围也要签署。百分之百目标只能约束公开的合成样本集合。

### REQ-002：图片优先级是既有固定契约，L1 与零退化不能同时暗中改写它

**锚点**：PLAN:45、138、459、462、475；`ClipboardCapturePolicy.swift:73`；`ClipboardController.swift:586`、624；`.trellis/spec/mac-devpilot/native/clipboard.md:24`。

`[实测基线]` 单个 item 同时有 PNG 和文本时只走 `.image`，不会检查文本凭据；`captureImages == false` 时也不会回退为文本。BF-001 给出落盘反例。`[待业务与合规签署]` 应选择保持图片优先并收窄 L1 保证为合格纯文本，还是对混合表示增加敏感文本门禁并同步变更规范、Core 回归及用户解释；禁止工程侧悄悄改成双条采集。默认禁止图片自动出云只解决 L2，未解决 L1 历史入库。

### REQ-003：`/tool` 结果需要明确“写剪贴板”与“新增历史”是否同一动作

**锚点**：PLAN:159、460；`ClipboardPasteboard.swift:90`；`ClipboardController.swift:275`、300、575、681；clipboard 规范:25。

`[实测基线]` 当前 restore 要求精确 `changeCount + marker` 与 Controller 的 `recentRestore` 匹配；仅写一个同名类型并不足以跳过采集。现有 copy 仅接收已有历史 ID，没有任意工具结果写入 API。

`[待业务与合规签署]` 结果是否自动进入历史，JWT 解码结果是否允许保存，都要明确。工程默认应以独立 writer 返回写入证明，并由同一 owner 登记最近自写；若产品要求保存结果，执行一次显式 Repository 变更后再 restore。必须覆盖连续两次自写、两次间有外部复制、采样关闭及写失败，不能简单忽略所有带 marker 的复制。自采集一次不等于死循环；只有下游再次写回的闭环才构成循环。

### REQ-004：Agent 待审批只能是有界软延后，不应加入无限抑制原因集

**锚点**：PLAN:136、156、449；`SmartPauseEngine.swift:3`、42、87；`SmartBreakScheduler.swift:142`、158、164。

`[实测基线]` 现有 reason 非空就 `.suppressed`，清除后还有 resume grace；没有 `.pendingAgentApproval`。`[统计推导/工程估算]` 把 pending 直接追加成 reason 会无限延后，且不同 Agent 轮流 pending/clear 可反复重置缓冲。需另建单调 deadline，以本次工作周期为作用域，累积上限按 PLAN 的 3 分钟目标冻结；不能按 session 重置。摄像头/镜像/睡眠/信号不可用仍优先 fail-closed，软延后到期不能强行穿透这些原因。`[待业务与合规签署]` 到期后的提醒形式及手动屏保期间审批排队策略需要产品决定。

### REQ-005：RSS 门禁必须按同构建、同配置、同历史负载重建基线

**锚点**：PLAN:49、214、465、474；`RESOURCE-ACCEPTANCE.md:7`、15、23、28；`ClipboardHistoryRepository.swift:171`；BF-010。

`[实测基线：历史记录]` 原文 37.73 MiB 是末次 RSS，0.694% 才是 CPU 平均；记录没有证明当前图片历史满载时的驻留。`[统计推导/工程估算]` 新门槛算成总 RSS 52.73 MiB，与可达约 72 MiB 的内容容量不匹配，容量也不能直接当成 RSS 测量。需按功能关闭、纯文本、图片满载、首次解码、关闭 HUD、模型/CLI 活跃分别列稳定和峰值预算。Phase 0 的“评估懒加载”不能同时充当 Phase 1 通过的前提结论。`[待业务与合规签署]` 满载下是否降低保留容量或强制懒加载，须确定兼容与迁移政策。

### REQ-006：微工具时延指标冲突，输入规模、测量边界和取消能力未定义

**锚点**：PLAN:141、188、459、460；`ClipboardCapturePolicy.swift:10`；`ClipboardPanel.swift:76`、181。

`[统计推导/工程估算]` `<2ms` 与 `<=5ms` 是不同目标，150ms 首字符、50ms Fast Path 冷启及 0.3s 定位也不能互相替代。应分别冻结 UI 可输入、纯转换、模型启动和首 token 的测量边界、输入字节/深度、失败输入、P95 与硬截止；不把 API 建链算作模型冷启。JSON/YAML/Regex/Hash 都需输入预算；不能在 MainActor 按键回调同步处理无限输入。是否因性能门禁而降低可接收数据量属于 `[待业务与合规签署]`。

### REQ-007：Precheck 的受支持格式必须写清，不能笼统称脚本

**锚点**：PLAN:61、201、373、400；`CommandPolicy.swift:6`、133、156；BF-003。

`[实测基线]` Shell 名称被禁止，shebang 只接受规定的 Node 形式；但原生 Python 可执行文件本身不在 forbidden 名单，因此“Python 全部被策略阻止”也是错误结论。若白名单单独允许某原生 Python，`python script.py` 仍可能执行；这不是已存在的只读脚本能力。工程默认应将 Precheck 限为内置只读探针/审核后的固定原生参数模板。扩大解释器与脚本支持涉及 `[待业务与合规签署]`，需单独 ADR 和内容信任，不能为了绕错误改成 `/usr/bin/env`。

### REQ-008：Approval Mode、污点与实际效果之间缺少完整判定表

**锚点**：PLAN:202、203、349、356；`CommandPolicy.swift:25`；`ProcessExecutor.swift:29`。

需要定义 deny、askEveryTime、allowReadOnlyOnly、denyByDefault、工具 allowlist、server allowlist、taint 的合取优先级。`[实测基线]` CommandPolicy 检查可执行身份、格式和环境，不理解工具语义与参数副作用。信任 git/docker/orca 的二进制不等于允许任意参数；例如 git 的 shell alias 或允许的原生解释器会突破“从未显式启动 shell 就没有任意执行”的推断。只读 MCP 的 schema 描述也不是只读证明。

`[待业务与合规签署]` tainted 会话禁止自动外网 POST 与允许用户确认后的云推理应区分为不同能力；审批需绑定 session、turn、完整工具参数、目标身份、配置版本与有效期，改变任一项须重新审批。

### REQ-009：HUD 隐藏、取消 Turn、终止 Session、执行确认后的动作不是同一生命周期

**锚点**：PLAN:395、402、466；`ClipboardPanel.swift:135`、181；`MacDevPilotApp.swift:192`；`PortsView.swift:341`、350。

`[实测基线]` 当前 Esc 只 dismiss；抢占只调用 panel.close；已确认端口动作故意拥有独立生命周期，隐藏菜单不会取消。新增 Bot 后需要明确 Esc 取消哪一个 Task、断连是否让已确认的实际操作继续收尾，以及关窗是否只取消输出订阅。工程默认应保证已发送动作的审计/身份复核/结果收敛不会随 UI 一起消失，也不能因重开窗口重放。不得把 `Task.cancel()` 当成 FD、子进程或远端操作已经退出的证明。

### REQ-010：Hook 事件来源、顺序与可见状态必须可重建

**锚点**：PLAN:135、269、405、477；`ManagedRunnerTransport.swift:64`；`LaunchAuthorizationBroker.swift:118`。

`[实测基线]` 现有 Runner 除同 UID 还校验对端进程和可执行路径，不能删减成仅 getpeereid 后仍声称同等执行授权。环境 nonce 不是同 UID 恶意程序隔离，也会被不加控制的子进程继承。

需定义 version、session incarnation、turn ID、event ID、序号、来源、过期与重连快照。`[统计推导/工程估算]` 500ms 时间窗不能替代事件身份：不同 Agent 的完成与待审批不可互吞，延迟超过窗口的重复事件也不能改变终态。外部 Hook 只能展示提示，不能用“等待审批”事件生成可执行授权；该默认由工程冻结，读取何种事件文本与保留时长属 `[待业务与合规签署]`。

### REQ-011：UDS 地址上限应按展开后的 UTF-8 字节校验，不按字符或波浪号算

**锚点**：PLAN:405；`ManagedRunnerTransport.swift:27`、158；`RunnerRequest.swift:25`。

`[实测基线]` macOS SDK `sys/un.h:79` 为 `sun_path[104]`；当前代码要求路径 UTF-8 字节数严格小于该容量，且现有 Runner 使用短路径 `/private/tmp/dp-<uid>-<uuid>/s`。PLAN 本身没有规定 `~/Library/Application Support/MacDevPilot/run/agent-hooks.sock`，不能把该假设路径编成既有必现漏洞。

`[统计推导/工程估算]` 若未来选此路径，展开后为 `/Users/` 的 7 字节 + 用户名字节数 U + 后缀 61 字节，总计 `68 + U`，按现有带 NUL 构造要求 `U <=35`。当前示例用户名 10 字节，总计 78；40 字节合成用户名则为 108，不能写入。Unicode 必须算 UTF-8。工程应冻结短且随机的每实例地址与清理归属，不得截断路径；Hook 地址与现有 Runner parser 的固定路径也不能混用。

### REQ-012：结构化后端必须按能力和版本分流，不能只返回 availability Bool

**锚点**：PLAN:249、387、401、450；`ManagedRunnerTransport.swift:76`、111；BF-007～BF-009。

`[实测基线]` 现有 ManagedSocket 是长度前缀 JSON，而不是 NDJSON、SSE 或 MCP stdio。`probeAvailability() -> Bool` 不能表达是否能审批、能否取消、支持哪种内容帧、协议版本与工具种类。需返回结构化 capability；缺审批能力的只读流适配器拒绝写权限，会话取消/进程终止也需独立操作。对未来版本采取“已验证版本表 + 未知版本安全降级”，而非宽容解析后默认安全。协议官方来源见文末。

### REQ-013：本地地址不等于隐私目的地，Privacy Strict 与 fallback 要闭合

**锚点**：PLAN:138、204、312、406、489；`DiagnosticRedactor.swift:3`、15。

`[实测基线]` `DiagnosticPreview` 是可直接初始化的值，`requiresUserPreview` 只是 Bool；它不携带批准的正文哈希、端点或一次性能力，不能独自阻止网络。loopback 兼容网关仍可能转发云端，用户确认前后更改模型/端点/正文、重定向及重试也都需要门禁。

`[待业务与合规签署]` “仅本地”应按实际推理与转发链定义；Strict 打开时本地模型不可用必须停止或请求单次授权，不能无提示回退云端。工程默认把预览批准绑定请求摘要与规范化目的地；所有发出路径统一消费能力，正文变化即失效。

### REQ-014：MCP 注册、信任和只读输出应与服务配置分型

**锚点**：PLAN:190、202、311、312、448；`ConfigRepository.swift:246`；`ServiceCatalogMigration.swift:38`；BF-002。

`[实测基线]` ConfigRepository 解码的是 DevPilotConfiguration，不是通用 `mcpServers` registry；现有执行摘要也不是工具 schema pin。需要独立 schema/version、server 内容身份与 tool 名称命名空间，重启或 `tools/list_changed` 后重新校验。环境净化只管子进程输入，不能证明服务读文件或出网只读。对外 MCP stdio 必须专用 stdout，诊断走 stderr；该通道的日志与 Runner 的业务日志语义不能串接。`[待业务与合规签署]` Presence 字段的暴露范围、服务路径/用户名是否允许导出需签署。

### REQ-015：调度冲突只能有证据地降级，目录扫描不能证明全局无重复

**锚点**：PLAN:187、201、315、382、477。

`[统计推导/工程估算]` `source + job_id + time_bucket` 不能自动识别来自不同调度器的同一业务任务；单看 LaunchAgents 不覆盖其他调度器的运行态；同一 bucket 的重试和跨 bucket 的重复投递也需定义。需要规范化任务身份、时区/DST、错过触发、在途租约、重启恢复和消费结果。无法在不读禁止文件的前提下验证外部计划时，应标 unknown，默认不自动导入/启用；不能为了冲突检查读取私有 cron/会话库。跨工具授权与风险接受属于 `[待业务与合规签署]`。

### REQ-016：IM 确认卡与本地一次性授权的有效期不是一个数值

**锚点**：PLAN:133、161、492；`LaunchAuthorizationBroker.swift:80`、82、180；`SafeProcessTerminator.swift:86`。

`[实测基线]` 本地 Broker lifetime 上限 30s，端口 proof 同样封顶 30s；不能直接拿这些 proof 实现规划的 5 分钟远程卡。`[统计推导/工程估算]` 远程卡应只保存待确认意图，兑换时重新检查用户/设备、来源、配置、目标身份及卡期限，再生成短期本地 proof；一次消费，拒绝旧卡和跨实例重放。`[待业务与合规签署]` 哪个 IM 身份可启停哪些服务、手机与本机确认的关系以及离桌停机的影响必须签署。

### REQ-017：进程停机必须每一步都核验身份，且承认 POSIX 最后窗口

**锚点**：PLAN:27、402；`ProcessExecutor.swift:383`；`SafeProcessTerminator.swift:165`；`ProcessProtectionPolicy.swift:29`。

`[实测基线]` 现有代码只对正 PID 发 SIGTERM，先核验完整身份，并明确检查到 kill 仍非原子。PLAN 只在第三步文字写出生戳核验；第二步 SIGINT 也必须有相同验证，不能复用陈旧 PID。进程组 ID 不由组首进程出生戳担保；不能改成负 PGID 来“补清理”。需冻结各阶段 deadline、失败诊断、监督 owner 与 `.cleanupPending` 的可观测退出条件；任何容器销毁或扩大信号范围走独立 `[待业务与合规签署]` 决策。

### REQ-018：外部竞品与 ROI 数字必须降格为有来源的可比估算

**锚点**：PLAN:154、171～178、188、214、215、225～231、447～450。

`[实测基线]` 本轮只能从仓库验证 ToolDock 注册 88 个工具，以及项目的构建配置和已有静态能力；不能从这些文件验证竞品 RSS、冷启、LOC、安全层数、生态数量或用户机器当时的 installed/hook 覆盖。未收集同硬件、版本、参数、功能与含不含子进程的测量证据。相关竞品 RAM/启动数字、2 分钟压进 15 秒、零成本借力、1/3～4/4～6 周等均应标 `[统计推导/工程估算]` 并给测量方法/前提；不因没证据就断言数值为假。0 Token 只能指未发推理请求，不能暗示探针零 CPU/零 IO。隐私、安全等级与发布承诺由 `[待业务与合规签署]` 批准。

### REQ-019：JWT 本地瞬态工作流与纯密钥拒收仍有未解分叉

**锚点**：PLAN:141、159、462；`ClipboardCapturePolicy.swift:48`、108；`ClipboardController.swift:603`。

`[实测基线]` 符合模式的 JWT 是拒绝项，当前历史面板无法选中；普通历史入口不能直接实现剧本中的“复制 JWT 后在面板内瞬态选中”。`[待业务与合规签署]` 应决定 JWT 是否仍属纯密钥拒收，或仅在用户显式执行本地解码命令时读取一次且禁止保存/问 Bot；不能为微工具打开所有背景采集。解析 JWT 也不代表验签或证明 token 有效，需按真实能力呈现。

### REQ-020：日志脱敏与规则合并要覆盖裸密钥，并明确不覆盖的业务日志

**锚点**：PLAN:65、297、462；`DiagnosticRedactor.swift:15`、51；`OperationJournal.swift:210`；`ManagedRunnerTransport.swift:265`。

`[实测基线]` 本轮通过 Objective-C runtime 直接调用 Foundation NSRegularExpression，在内存中读取并测试两组源码规则：合成 Bearer 行双方都有匹配；独立的合成 `sk-proj-...` 与 `BEGIN PRIVATE KEY` 头被 CapturePolicy 拒绝，Redactor 没有任何匹配。未创建密钥或写测试文件。故“合并规则”还需要包含保留拒收类别的转换器、重扫和回归，不能拿已有 Redactor 直接作 L2。PLAN 已提出合并，因此本条不把尚未实施当作额外 BF 计分。

`[实测基线]` Runner 将 stdout/stderr 原样 dup 到用户配置的业务日志，并明确不属于 diagnostics/audit；OperationJournal 只净化其结构化事件。`[待业务与合规签署]` “口令零落盘”究竟只覆盖 DevPilot 的隔离/审计还是连外部 Agent 自己的日志/会话也覆盖，必须写清；无法控制的上游存储不能作绝对保证。

## 2. Formal Scored Bug & Falsification Report

下列 JSON 为合法数组。High=10、Med=5、Low=1；同一根因的 REQ 不重复加分。BF-001/002/003/010/012 是现有代码可证伪的规划表述；BF-004～009/011 是按规划文字实施即会产生的设计反例，未声称仓库已经存在对应的新 Bot/Hook 类。所有代码锚点都指本轮实际存在的文件。

```json
[
  {
    "id": "BF-001",
    "severity": "High",
    "score": 10,
    "plan_anchor": "PLAN:138,459,462,475",
    "code_anchor": "apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ClipboardCapturePolicy.swift:73",
    "counterexample_or_race": "[实测基线：源码] 单 item 具有 public.png 与含 Bearer 的文本时优先 .image，PNG 快路径保留 rawData；[实测基线] 内存合成 PNG 的 tEXt chunk 保留合成 Bearer 且能经 ImageIO 解码；[统计推导/工程估算] disk 模式下原字节进入 SQLite，反驳无条件零含密入库。",
    "minimal_fix": "明确 L1 适用表示；对混合表示定义敏感分类门禁并同步修改固定优先级规范及回归，或把保证收窄到 eligible text；图片自动出云禁令不得替代入库策略。"
  },
  {
    "id": "BF-002",
    "severity": "High",
    "score": 10,
    "plan_anchor": "PLAN:63,202,311",
    "code_anchor": "apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ServiceCatalogMigration.swift:38",
    "counterexample_or_race": "[实测基线：源码] 信任摘要只编码 serviceID/config/toolPaths；[统计推导/工程估算] 同一路径脚本内容在两次启动间被替换，配置摘要与持久信任保持，下一次 make 仅对替换后的文件重新采样 stamp，不能验证审批时内容。",
    "minimal_fix": "为 Skill/MCP 新增内容摘要与依赖清单信任；执行前重新计算并绑定一次性授权，配置语义摘要仅保留为配置层证据。"
  },
  {
    "id": "BF-003",
    "severity": "Med",
    "score": 5,
    "plan_anchor": "PLAN:61,373-377,400",
    "code_anchor": "apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/CommandPolicy.swift:133",
    "counterexample_or_race": "[实测基线：源码] /bin/bash 被名称拒绝，直接执行 #!/bin/bash 或 #!/usr/bin/python3 的 Precheck 文件被 shebang 白名单拒绝；直接复用并保持原策略不能承诺通用脚本支持。",
    "minimal_fix": "把 Precheck 限定为已审核的原生固定探针/既有 Node 形式；需其他脚本时另立受控解释器 ADR，不修改旧策略来静默放宽。"
  },
  {
    "id": "BF-004",
    "severity": "Med",
    "score": 5,
    "plan_anchor": "PLAN:405",
    "code_anchor": "apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ClipboardDiskStorage.swift:699",
    "counterexample_or_race": "[统计推导/工程估算] Hook bind 临界区把全进程 umask 设为 0177；其他 actor/线程此时 mkdir(...,0700)，实际权限成为 0600，随后私有目录身份校验拒绝；actor 隔离不能隔离进程 umask。",
    "minimal_fix": "避免在多线程宿主临时修改 umask；在预先验证的私有目录创建 socket 后设置并核验权限，或用隔离 helper 的受控 umask 完成创建。"
  },
  {
    "id": "BF-005",
    "severity": "Med",
    "score": 5,
    "plan_anchor": "PLAN:405",
    "code_anchor": "apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ManagedRunnerTransport.swift:173",
    "counterexample_or_race": "[统计推导/工程估算] open/fstat 验证目录 A 后，同 UID 并发者把路径改名并安装目录 B；bind 仍解析绝对路径，socket 落到 B，已验证 FD 并未约束路径型 bind；lstat 后 unlink 也存在对象替换窗。",
    "minimal_fix": "保留目录与实例锁，使用随机每实例短路径；绑定后交叉核验路径/FD/目录身份，清理只针对可证明归属的旧实例；声明同 UID 对抗与最后 TOCTOU 的残余边界。"
  },
  {
    "id": "BF-006",
    "severity": "Med",
    "score": 5,
    "plan_anchor": "PLAN:405",
    "code_anchor": "apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ManagedRunnerTransport.swift:120",
    "counterexample_or_race": "[统计推导/工程估算] 接收方每次阻塞 read 仅设 2s SO_RCVTIMEO，同 UID 客户端每 1.9s 发一字节，65536 字节一帧可占用约 34.59 小时；单次超时与帧大小均未违反，却没有总期限。",
    "minimal_fix": "增加单调的整帧/整连接期限、并发连接和总缓冲上限；用可取消的非阻塞 dispatch 读写，不把同步 accept/read 放在 actor 执行器上。"
  },
  {
    "id": "BF-007",
    "severity": "Med",
    "score": 5,
    "plan_anchor": "PLAN:395,402",
    "code_anchor": "apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ProcessExecutor.swift:270",
    "counterexample_or_race": "[统计推导/工程估算：ACP 规范] session/cancel 取消当前 prompt turn，不保证会话、Agent 进程及 MCP 子进程退出；把 cancelled 响应当作优雅停机成功会提前结束监督并留下进程/管道。",
    "minimal_fix": "区分 cancelTurn 与 terminateSession；取消时回复所有未决权限请求为 cancelled，等待 turn 终态；会话终止另外关闭协议、核验 OS 存活并走有界信号/cleanupPending 阶梯。"
  },
  {
    "id": "BF-008",
    "severity": "Med",
    "score": 5,
    "plan_anchor": "PLAN:249,267,393,450,476",
    "code_anchor": "apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ProcessExecutor.swift:45",
    "counterexample_or_race": "[统计推导/工程估算：Codex 官方文档] codex exec --json 输出 JSONL 运行事件；该 stdout 事件流没有供 MacDevPilot 通用回填审批的双向请求响应契约，收集 command_execution 事件不等于拿到执行前 request_permission。",
    "minimal_fix": "按具体版本/启动参数声明 supportsApproval；单向 exec 模式限只读能力，写操作使用有审批请求的 Codex App Server/ACP 或另一个经验证双向协议，缺能力时拒绝而非扩大 sandbox。"
  },
  {
    "id": "BF-009",
    "severity": "Med",
    "score": 5,
    "plan_anchor": "PLAN:24,250,401",
    "code_anchor": "apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ManagedRunnerTransport.swift:111",
    "counterexample_or_race": "[统计推导/工程估算：SSE 规范] 若给 Tier 1C SSE 复用第 401 行规定的逐行 NDJSON 解码器，首个 data: {...} 不是合法 JSON 行；多 data 行或事件边界也不能按单行 JSON 处理。",
    "minimal_fix": "传输与 framing codec 分离，分别实现 NDJSON、SSE、现有长度前缀 IPC；SSE 重组有界事件后再交给后端 JSON decoder。"
  },
  {
    "id": "BF-010",
    "severity": "Med",
    "score": 5,
    "plan_anchor": "PLAN:49,465,474",
    "code_anchor": "docs/oh-my-tools-v2/RESOURCE-ACCEPTANCE.md:7",
    "counterexample_or_race": "[实测基线：历史记录] 37.73 MiB 是旧窗口末次 RSS 而非平均；[统计推导/工程估算] 固定加 15 得 52.73 MiB，总预算与当前可达约 72 MiB 的驻留内容及解码开销不具可比性，关闭 HUD 也不会释放 Repository 原图。",
    "minimal_fix": "按当前构建与相同功能/历史负载重测，区分稳定 RSS/峰值/footprint；先冻结满载策略，再制定增量门禁并保留完整 R-01～R-07。"
  },
  {
    "id": "BF-011",
    "severity": "Med",
    "score": 5,
    "plan_anchor": "PLAN:391,401,465",
    "code_anchor": "apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ProcessExecutor.swift:406",
    "counterexample_or_race": "[统计推导/工程估算：Swift AsyncStream 定义] 单行不超过 4 MiB 只约束一帧，不约束 AsyncThrowingStream 队列；若按默认 unbounded 构造，生产比消费多 1000 个 64 KiB 事件便积累约 62.5 MiB，已超过全部新增内存预算。",
    "minimal_fix": "规定总字节预算、event 大小与背压；不得丢审批/终态事件；onTermination 绑定读任务、FD 和后端 owner，生产/消费取消、EOF 与错误均恰好一次收敛。"
  },
  {
    "id": "BF-012",
    "severity": "Low",
    "score": 1,
    "plan_anchor": "PLAN:80",
    "code_anchor": "apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/LaunchAuthorizationBroker.swift:89",
    "counterexample_or_race": "[实测基线：源码] 当前授权是随机 nonce、pending 登记及字段/对端身份比对，未见密码学签名或 MAC；因此一次性签名授权不是当前机制的准确描述。",
    "minimal_fix": "改成同用户且绑定进程身份的一次性 nonce 授权；如确需可离线验证的签名，另定密钥与验签信任模型，不混用签名和摘要/随机数。"
  }
]
```

### BF-001 证明：图片优先 + PNG 原字节快路径可把合成凭据带入历史

`[实测基线]` CapturePolicy:73～76 在存在图片表示时直接选择 `.image`；Controller:624～650 只调用 permitsImage 然后 record(image)，不会走 text 分支。`ClipboardPasteboard.swift:142` 的 PNG 快路径直接返回 rawData，不删除 PNG 文本元数据；Repository:333～342 设置 `isPersisted: mode == .disk` 并提交，SQLite:172～182 读取时也仅检查图片结构预算。

本轮在内存中构造含 `tEXt` chunk 的合成 PNG，内容只放测试标记 `Authorization: Bearer SYNTHETIC_TOKEN_1234567890`。`[实测基线]` ImageIO 成功产生 1 个图像，宽高均为 1，PNG 共 141 字节，原始字节中仍包含该合成 Bearer；同时通过 permitsImage 规定的签名/大小/尺寸条件。这是合法图片，不依赖伪造 PNG 头或 OCR。

`[统计推导/工程估算]` 若一个合格来源复制该 PNG，并可附带同样含密的 text flavour，在既有已同意 disk 模式下：metadata 接受 -> image 分支 -> PNG 快路径保持元数据 -> persisted image BLOB 包含凭据。即使没有 text flavour，PNG 元数据本身也不受检测。本轮没有操作系统通用剪贴板或真实数据库；完整落盘链由上述确定调用路径推导。

**适用边界**：这不证明 PLAN 故意隐瞒图片盲区；PLAN:50/475 已承认截图风险。缺陷在于同文档仍把无条件的凭据拒入历史库与保持现有图片契约同时作为 MVP 门禁。仅限制图片出云并不修复 BLOB 落盘。

**最小修复与验收**：明确保障域；若要求所有表示零含密，则 PNG metadata stripping 只能解决此元数据样本，还需定义图片像素风险处理和混合表示策略；若只保证纯文本，明确改写门禁范围并单列图片持久化同意。回归应覆盖带文本 chunk 的 PNG、图片+文本、captureImages 关闭、未知来源和 disk/session 模式，不能为了过测试只改一个 token 正则。

### BF-002 证明：配置执行摘要不是技能文件内容的 pin

`[实测基线]` `ServiceCatalogMigration.swift:38` 的 Payload 只有 serviceID、ServiceConfiguration、ToolPaths。`ConfigRepository.swift:188` 保存该摘要，:335～337 只保留摘要相同的 approvals。它不会打开 SKILL.md、脚本或 MCP 可执行文件来计算内容哈希。

`[统计推导/工程估算]` 时序：用户批准路径 S -> 第一次启动完成 -> S 内容被上游更新或替换而配置不变 -> `load()`/`trustedServiceIDs()` 仍得到同一摘要 -> `ManagedLaunchPlan.make` 在 :191～195 对“新文件”生成新 stamp -> :198～206 的 validate 只证明新文件自本次 make 后没变，不证明它等于审批时内容。该机制不能满足 PLAN:311 的“先过哈希 Trust”或 :202 的技能 SHA-256 pinning。

**反证约束**：普通 cosmetic 配置变化也不必撤销服务信任。ServiceExecutionDigest:32 明确表示 cosmetic edits 不算新命令，所以 PLAN:63 的“任何改写立刻撤销”也过强；且撤销由 load/reconcile 触发，不是文件变化的同步原子结果。这些属于同一摘要边界错误，不另计分。

**最小修复与验收**：保留服务语义摘要另设 content trust；审批记录绑定脚本正文、SKILL 正文、受支持解释器及需要保护的依赖集合。测试在不改配置路径情况下替换脚本，再次执行必须要求重审；改动纯显示名称则按产品约定处理。声明仍存在最后一次校验到 exec 的 POSIX TOCTOU，不能把内容 pin 吹成完整沙箱。

### BF-003 证明：Precheck 的普通 Shell/Python shebang 入口不可达

`[实测基线]` `CommandPolicy.init` 在 :19 即调用 rejectInterpreter。若执行文件是 `/bin/bash`，:134 名称判定拒绝；若是脚本 S，头为 `#!/bin/bash` 或 `#!/usr/bin/python3`，:147～161 的 Node 白名单不匹配；即使绕过首次构造，validate 与 validateRuntime 也会继续检查。故 PLAN 同时承诺“原策略不动”和“Precheck 脚本直接复用”时，至少缺少格式限定。

**最小修复与验收**：把文案、UI 与 schema 改为支持的固定 native probes/既有 Node shebang，unsupported 输入在保存阶段拒绝。若业务坚持 Python 脚本，单独设计原生解释器、固定参数、脚本内容摘要与副作用约束，不能把 python 二进制并未被名称禁用误当作现有通用能力。无需启动解释器即可通过现有判定条件证明上述入口被拒绝。

### BF-004 证明：umask 是进程共享状态，actor 不能隔离它

一手来源：[Apple umask(2)](https://developer.apple.com/library/archive/documentation/System/Conceptual/ManPages_iPhoneOS/man2/umask.2.html)。

`[统计推导/工程估算]` 规划要求宿主在 bind 前临时设 `umask(0o177)`。同时 `ClipboardDiskStorage.swift:699` 在首次持久化创建目录 `mkdir(path,0o700)`。跨线程时序：Hook 设置 mask -> Clipboard actor 创建目录 -> Hook 绑定并还原 mask -> Clipboard 重新 fstat。POSIX 创建权限公式得到 `0700 & ~0177 = 0600`；目录失去 search/execute 位，:707～711 的严格 `0700` 校验拒绝。即使 Hook 用 defer 恢复原 mask，也不能恢复竞态内已经创建的目录。

这是对拟议 Hook 的设计反例，不是声称当前 ManagedSocketListener 已调用 umask。当前 Listener:162/178 是在私有目录中 mkdir/bind/chmod。`[统计推导/工程估算]` 新设 mutex 只包 Hook 本身也不能阻止没有共享此 mutex 的其他创建者。

**最小修复与验收**：避免宿主临时改 mask；依靠经验证的私有父目录、绑定后权限设置和最终核验，或将此动作移入独立 helper。并发测试用合成隔离目录同时触发新 store 创建，断言不会残留不可用目录。本轮只做位运算，没有改本机 mask。

### BF-005 证明：拿到目录 FD 不等于 bind 绑定到该目录

一手来源：[Apple Race Conditions and Secure File Operations](https://developer.apple.com/library/archive/documentation/Security/Conceptual/SecureCodingGuide/Articles/RaceConditions.html)。

`[统计推导/工程估算]` 方案序列为 `open(P) -> fstat(fd) -> lstat(P/socket) -> bind(P/socket)`。保持 fd 指向目录 A，并不能阻止 P 的路径映射变为 B；现有 `ManagedRunnerTransport.swift:173` 所示 bind 接收 sockaddr 中的路径，没有目录 fd 参数。若同 UID 的并发旧实例/恶意进程在 fstat 后改名并替换 P，后续 bind 就不再落到被检查的 inode。对“lstat 后 unlink 旧 socket”，检查对象与删除对象同样可能不是同一 inode。

**严重性边界**：父目录私有且严格同 UID 时，本例不是跨 UID 提权，也不声称所有文件系统竞态都能完全消除。它否定的是把该顺序称为完整无竞态的安全绑定，实际影响为误清理、错误实例地址或服务拒绝。

**最小修复与验收**：实例锁、随机路径、目录身份前后交叉核验、已知旧实例的存活/归属检查；无法证明就拒绝启动或清理，不对未知路径 unlink。并发替换实验只能在独立合成目录开展；本轮依据 syscall 参数形式证明窗口，没有修改实际目录。

### BF-006 证明：SO_RCVTIMEO 不提供端到端帧期限

`[统计推导/工程估算]` 对按 read 累积帧的实现，客户端每隔 1.9s 提供一个字节，均早于 PLAN 的 2s 单次等待超时；在 64 KiB 帧预算内，`65536 * 1.9 / 3600 ≈34.59` 小时。每次有字节到达后再 read，仍可继续等待。若把这些阻塞调用直接放在 actor 上，同一 actor 的停止/取消消息也不能取得执行机会；仅写 async 不会让 Darwin.read 变为可挂起操作。

`[实测基线]` 当前 ManagedSocket 有 `.deadline`（:8、44），wait:136～147 检查 Task cancellation 与单调期限；managedIO:209～219 还明确把 polling 移出控制器执行器。说明不能声称只复用名字或 SO_RCVTIMEO 就保留了这些性质。

**最小修复与验收**：冻结握手/整帧期限和总连接预算；使用非阻塞读写或独立 DispatchIO 生命周期 owner，取消时关闭/停止读流。用慢速滴流、只连不发、截断帧、超长无换行、多个并发连接验证不会无限保留 FD。具体秒数属于 `[统计推导/工程估算]`，应经隔离负载确定。

### BF-007 证明：ACP 取消当前 Turn 不保证会话或进程退出

一手来源：[ACP Prompt Turn](https://agentclientprotocol.com/protocol/prompt-turn)，尤其 Cancellation 与 pending permission 的处理规则。

`[统计推导/工程估算：协议]` 客户端发 `session/cancel` 后，Agent 停止当前模型请求/工具，报告 cancelled turn；会话可以保留以接收后续 prompt。取消时客户端还须把未完成的 `session/request_permission` 回复为 cancelled，不能仅隐藏本地卡片。该语义没有规定杀死 Agent 进程或其所有 MCP 子进程。

若监督器将上述 turn 响应视为 PLAN:402 的“Bot 自行回收子进程/MCP，停机成功”，它会过早释放读流与监督 owner；或相反，误认为 cancel 失败而对本应可复用的会话升级信号。`[实测基线]` 现有 ProcessExecutor:270～303 即使有界返回 cleanupPending 也保留等待退出的监督；:502 注明 EOF 与 FD cleanup 亦不同。

**最小修复与验收**：独立实现 cancelTurn 与 terminateSession 的终态；测试“已取消 turn 但进程继续活着”“取消时有权限请求悬挂”“子进程继续持有 stdout”均如实反映状态，不以 cancelled 或 EOF 推断进程清理完成。

### BF-008 证明：Codex JSONL 事件不是执行前审批协议

一手来源：[OpenAI Non-interactive mode](https://developers.openai.com/codex/noninteractive)、[Codex CLI reference](https://developers.openai.com/codex/cli/reference)、[Codex App Server](https://developers.openai.com/codex/app-server)。

`[统计推导/工程估算：官方契约]` `codex exec --json` 是非交互运行的 JSONL 事件输出；其命令执行事件不能当作发给客户端等待答复的 request_permission。官方文档把 exec 定位为按预设 sandbox/approval 设置运行的非交互表面；是否使用自动 reviewer 也不等于 MacDevPilot 能从 stdout 发起用户审批。需要执行前用户审批的双向交互应选支持请求/响应的服务器或适配协议。

PLAN:249/267 把 Claude/Codex/Gemini/Pi/OpenCode 的 Stream-JSON/RPC 都接到 Policy，却没有区分只输出事件与真正请求审批。一个只看到执行结果的 GUI 无法让“用户点击 approve 后才执行”变为事实。`[实测基线]` 现有 ProcessExecutor:38～48 只有完成输出，没有这些新会话 RPC，不能从它获得缺失的审批能力。

**最小修复与验收**：针对锁定的 CLI 版本与模式列 capability matrix。写操作模式必须有可测试的执行前 barrier；在未批准、超时或断连情况下均不能观察到测试文件/消息副作用。只读 JSONL 模式明确不提供 resolveApproval，不能用放大权限或无 sandbox 当作 fallback。

### BF-009 证明：SSE framing 不等于 NDJSON

一手来源：[OpenAI Streaming API responses](https://developers.openai.com/api/docs/guides/streaming-responses) 与 [WHATWG Server-sent events](https://html.spec.whatwg.org/multipage/server-sent-events.html)。

`[统计推导/工程估算：协议]` 例如收到 `event: response.output_text.delta\ndata: {"delta":"ok"}\n\n`，逐行 JSON decoder 会在 event 或 data 前缀报错；SSE 还允许 comment、不同事件字段以及 data 多行拼接。这不是“给 JSON parser 多包一个 try/catch”能正确兼容的帧格式。

**适用边界**：若计划中的 StreamingAgentTransport 只服务 NDJSON，而 SSE 有独立 codec，本条即可关闭；当前文档却在同一 Tier 1 体系下只写逐行 NDJSON，应先冻结分流。`[实测基线]` ManagedSocket:111 用 4 字节长度头，再 decode JSON，既不是上述 SSE，也不是 MCP stdio，因此现有 IPC 解码同样不能直接共用。

**最小修复与验收**：transport 只管理 bytes/FD/背压，codec 管理各协议事件重组；SSE 按事件总字节预算限制，再解析 payload。测试跨任意 chunk 边界、UTF-8 拆分、多行 data 和 EOF，按锁定后端定义处理结束标记。

### BF-010 证明：历史末次 RSS 被改写为均值，再套到不同负载

`[实测基线：历史记录]` `RESOURCE-ACCEPTANCE.md:7` 写的是短观察窗口、App CPU 均值、区间峰值、末次 RSS，并声明短命子进程和采样间峰值不在内。PLAN:49 把 RSS 也并入“采样均值”，随后 :465 以此设当前门禁，证据类型错误。

`[实测基线：源码]` Repository:173/175 的内容预算分别为文本 8 MiB 和图片 64 MiB；entries:182 常驻，disk 模式 :222～244 全读，Controller:36/401 发布条目，Panel.dismiss:166 只清预览缓存，不清 Repository。`[统计推导/工程估算]` 在合成可达高熵图片负载下，约 72 MiB 内容再加框架/索引/预览的成本，不能用旧值加预算得到的 52.73 MiB 总目标一概接纳。

**反证边界**：预算容量不是实际 RSS；不能声称本机已实测 RSS 至少 72 MiB，也不能把 Data/Array 的值语义当作 PNG 必定复制两份。问题是固定旧基线无法判定同负载增量，而不是所有配置都必然失败。

**最小修复与验收**：恢复末次 RSS 正确表述；按当前二进制、设置和历史填充重测，使用同配置差分，并保留 R-01 冷启动多轮、R-05 大列表、R-06 长时与 R-07 退出。只做关窗后短采样不能代替完整资源验收。

### BF-011 证明：单行限制不是流总内存限制，也未定义取消资源 owner

一手来源：[Swift SE-0314 AsyncStream and AsyncThrowingStream](https://github.com/swiftlang/swift-evolution/blob/main/proposals/0314-async-stream.md)。

`[统计推导/工程估算：语言定义]` 常用 continuation 构造器默认 bufferingPolicy 为 unbounded；生产者 yield 不自动等消费者。PLAN:391 返回流而 :401 只限制单行，仍允许合法帧累计：生产比消费多 1000 个 64 KiB 事件即约 62.5 MiB；审批期间 UI 停止消费而 CLI 持续输出，是可构造的消费滞后。若改用 bufferingNewest 丢弃审批或终态事件，也会把内存问题转成权限/状态错误。

`[实测基线]` 现有 BoundedOutput:406～432 有总捕获预算并继续 drain；StreamDrainer:483～511 通过 DispatchIO 关闭回调报告完成。新的 stream 草图没有对应约束，不能由 actor/Sendable 自动获得。并且 continuation.onTermination 与受取消 Task 的传播必须显式连接，不能把消费者结束当作生产任务已取消。

**适用边界**：本条是契约未限定导致的反例，不声称尚不存在的新 transport 已内存泄漏；若未来实现选用真正 pull/backpressure 且有总预算，则不适用。

**最小修复与验收**：统一总字节上限与队列策略，区分可丢日志、可合并 delta 与不可丢控制事件；控制事件留专用有界通道或停止上游。取消、EOF、协议错误、失败启动、从未开始消费、break 抢占均验证 reader/FD/timer/producer 恰好一次结束，同时保留尚未退出进程的监督记录。

### BF-012 证明：一次性 nonce 不是密码学签名

`[实测基线]` Broker:89～95 创建随机 nonce，:137、155～171 进行登记值、对端及配置比对并消费，ManagedRunner:240～260 核验同一宿主和授权字段。该路径没有私钥签名、公钥验签或 MAC。nonce 的一次性与认证 UDS 是有用防线，但不能被命名成 PLAN:80 的“一次性签名授权”。

**最小修复与验收**：更正文案即可，不为了匹配术语而引入新密码系统。测试仍保留重放、配置变化、peer replacement 与超时拒绝；本条 Low 仅计安全机制描述不准确，不暗示已证明授权可被伪造。

## 3. 不计分项与反例边界

- **不报本机 sun_path 溢出**：REQ-011 的假设路径在当前示例用户名下可容纳；PLAN 没给 Hook 实际存储路径，不能凭“Application Support 很长”判漏洞。长用户名/Unicode 测试作为未来验收项。
- **不报现存进程组强杀**：ProcessExecutor:394 和 SafeProcessTerminator:61/177 都是正 PID 的 SIGTERM；PLAN:402 也明确禁止无差别组杀。出生戳不能证明整组归属这一点是实现红线，不能据此指控当前已调用 kill(-pgid)。
- **不报所有 actor 都会阻塞或泄漏**：新 Hook/stream 实现不存在；仅把同步 accept/read 放在 actor、默认无界 stream 或缺 onTermination 的具体分支作为设计反例。Swift 6 actor reentrancy 也不等于安全性自动成立；Broker:146～169 已在 await 后重检状态，应保留。
- **不报 Gemini 空 stdout 必然失败或必然兼容**：官方 Hook 文档要求 stdout 除最终 JSON 外不得有其他文本，并规定 exit 0 时解析 stdout 为 JSON；这不等于 PLAN 的“黄金法则要求零 stdout”。本轮未核验安装版本对空输出的具体处理，不能将空输出诊断为必然成功/失败；应按固定版本测试空输出与合法空 JSON 的行为，backend shim 可各有格式。观测 shim 也不能承担权限拦截；fail-open 的观测与 fail-closed 的执行授权须分离。
- **不报 50ms 与 2s 天生矛盾**：二者可分别约束 emit 客户端和接收服务端；真正需补的是 emit 的整个 connect/write 总 deadline、超时丢弃行为、成功率/丢包统计，以及不能把 exit 0 当作事件已经落到 Radar 的 ACK。具体数值属 `[统计推导/工程估算]`。
- **不报现有剪贴板焦点合约为未实现**：Panel:185 的 IME、:89 的无动画、:252 的同事件 copy/dismiss、:149 的 orderOut/yield 在源码确实存在；这是回归底座，不是 Bot 化零风险的证明。危险确认抢占目前只覆盖 CombineLatest4 列出的来源，新增 Bot/MCP 确认仍需进入同一仲裁。
- **不报现有 Ports 绕过确认**：SafeProcessTerminator:151～177 确实先写审计意图、再 fresh collect、最后无 await 校验身份；ProcessProtectionPolicy:29～63 拒绝系统/异用户/自进程与保护端口。提案卡复用不能只复制按钮，必须进入同一 prepare/confirm owner，且仍尊重默认禁用设置。
- **不报所有配置编辑必然吊销信任**：这是 PLAN 的过强断言；源码按执行语义设计保留 cosmetic 信任，见 BF-002，不重复计分。
- **不把已提出的新功能缺失直接计成漏洞**：Keychain、PrivateSQLiteStore、FTS5、EnvironmentSanitizer、Bot adapter 与 GlobalHotKeyRegistry 尚属提案。SQLite 抽象必须另定 schema 与迁移，不能把当前固定 clipboard schema 直接充作 FTS5 通用存储；但“还没有 FTS5 类”本身不计分。
- **不由签名状态推断 Carbon 需要 AX 权限**：现有 Carbon 注册路径未调用 AX；ad-hoc/TCC 讨论应限定实际用到的权限 API，不能拿它解释全部热键失败。Clipboard 热键替换失败保留旧注册，Smart Break 当前 register 先 unregister，合并 registry 时应明确迁移选择，不静默丢旧键。

## 4. 公开协议依据与验证结果

公开文档用于判定协议语义，未代表本机安装 CLI 已逐项运行验证。外部接口可能变化；实施时需固定版本重新执行 capability 测试。本文没有访问任何真实 Agent 会话。

| 一手来源 | 本轮采用的有限结论 |
| --- | --- |
| [ACP Prompt Turn](https://agentclientprotocol.com/protocol/prompt-turn) | cancel 面向当前 turn；处理取消中的权限请求不能只关闭 UI。 |
| [OpenAI Non-interactive mode](https://developers.openai.com/codex/noninteractive) / [CLI reference](https://developers.openai.com/codex/cli/reference) / [App Server](https://developers.openai.com/codex/app-server) | 区分 exec JSONL 事件输出与可双向请求审批的控制协议。 |
| [OpenAI Streaming responses](https://developers.openai.com/api/docs/guides/streaming-responses) / [WHATWG SSE](https://html.spec.whatwg.org/multipage/server-sent-events.html) | SSE 与 NDJSON 的 framing 不同。 |
| [MCP Transports](https://modelcontextprotocol.io/specification/2025-06-18/basic/transports) | stdio 的换行 JSON-RPC 与专用 stdout 规则，不能复用 Runner 长度前缀日志通道。 |
| [Gemini Hooks Reference](https://geminicli.com/docs/hooks/reference/) | 最终 JSON 之外不得污染 stdout；exit 0 仍不证明事件可靠投递，空输出兼容性需锁版本验证。 |
| [Apple umask(2)](https://developer.apple.com/library/archive/documentation/System/Conceptual/ManPages_iPhoneOS/man2/umask.2.html) / [安全文件操作](https://developer.apple.com/library/archive/documentation/Security/Conceptual/SecureCodingGuide/Articles/RaceConditions.html) | 进程级 mask 与路径/FD 身份检查的边界。 |
| [Swift SE-0314](https://github.com/swiftlang/swift-evolution/blob/main/proposals/0314-async-stream.md) | continuation 流的默认无界缓冲、生产/消费和取消关联必须由实现明确处理。 |

`[实测基线]` 本轮完成的可重复验证：读取实际提交/分支；从 SDK 核验 sockaddr_un 的数组容量；Python 内存字节计算；通过 Objective-C runtime 调用源码原样正则；通过 CoreFoundation/ImageIO 解码内存合成 PNG；报告 JSON 解析、枚举/评分/编号与代码锚点检查。未做 App UI、syscall 竞态实跑、Swift 构建或新 Bot 行为测试，所有这类 runtime 门禁保持 NOT_RUN。

`[待业务与合规签署]` 开工前至少冻结 REQ-001/002/005/008/013/016/019 的数据与授权边界；工程侧先把明确的受支持执行格式、分协议 codec、总内存/连接期限、实例地址/清理及取消状态机写成可测试契约。评分项的修复与证据补齐由协调者整合，本轮未改主方案或任何业务代码。

## 5. 内存合成验证的复现材料

以下代码只构造内存字节，打印尺寸与断言，不写图片/数据库或访问系统剪贴板。`[实测基线]` 本轮对生成字节另外通过 CoreFoundation CFDataCreate、ImageIO CGImageSourceCreateWithData/CGImageSourceCreateImageAtIndex 和 CoreGraphics 宽高校验，得到 BF-001 所记结果；无 App 启动。

```python
import binascii
import struct
import zlib

def chunk(kind, body):
    crc = binascii.crc32(kind + body) & 0xffffffff
    return struct.pack(">I", len(body)) + kind + body + struct.pack(">I", crc)

marker = b"Authorization: Bearer SYNTHETIC_TOKEN_1234567890"
png = (
    b"\x89PNG\r\n\x1a\n"
    + chunk(b"IHDR", struct.pack(">IIBBBBB", 1, 1, 8, 6, 0, 0, 0))
    + chunk(b"tEXt", b"Credential\0" + marker)
    + chunk(b"IDAT", zlib.compress(b"\0\0\0\0\xff"))
    + chunk(b"IEND", b"")
)
assert len(png) == 141 and marker in png
suffix = "/Library/Application Support/MacDevPilot/run/agent-hooks.sock"
assert len(suffix.encode()) == 61
assert len(("/Users/example" + suffix).encode()) == 78
assert (0o700 & ~0o177) == 0o600
```

`[实测基线]` 正则复现时将 ClipboardCapturePolicy.swift 与 DiagnosticRedactor.swift 的 raw-string pattern 原样送入 Foundation NSRegularExpression；前者按源码 caseInsensitive，后者使用 pattern 自带 inline options。样本只有 Bearer 合成行、独立合成 API 前缀 token、带明显假内容的私钥头；没有真实密钥。结果分别为 Capture 拒绝/Redactor 命中：true/true、true/false、true/false。它验证规则差异，不把 Redactor 未匹配当成新的网络运行证据。
