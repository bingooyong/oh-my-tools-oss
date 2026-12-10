# Round 2：交叉审计与形式化收敛矩阵

日期：2026-12-06。审计提交：`c6a30604b2c00cf8206421751961a47696829faf`。输入为 Gemini 的 `01-round1-gemini-arch.md`、调度称为 GLM 的 `03-round1-claude-redteam.md`，以及 GPT 的 `02-round1-gpt-bugfinder.md`。本文不根据文件名推断实际模型身份。

**结论**：不能直接合并两份首轮修复清单。Gemini 的 `sending` 元组语法有效，原方案在类型补齐且事件 Sendable 后也能通过本机 Swift 6 检查；它提出的 `.bufferingNewest(256)` 却会丢失审批事件。GLM 的正则二次增长可复现，但“任意受管服务 stdout 可卡死所有端口审计”的现存调用链不成立。OD-3 B+ 的“无副本、同体验”也不成立，必须绑定采样版本并复用权限/元数据门禁。

本轮新增修复反例 **BF-R2-001～007：High 1、Med 6、Low 0，总分 40**。三方收敛矩阵严格覆盖 REQ-001～020 与 OD-1～5，共 25 行：**(a) 工程交集 6、(b) Referee 技术争议 7、(c) 业务与合规签署 12**。其中工程交集是三方提出的最小共同约束，不代表三方同意保留相关模块或同意其完整实现方案。

## 0. 口径、隔离与验证范围

- `[实测基线]` 表示本轮读取的源码、Git 历史、只读 SDK 定义、内存合成实验与 compiler/interpreter 输出。历史 CPU 数值写成“历史实测记录”，不视为本轮运行验收。
- `[统计推导/工程估算]` 表示时序、权限、容量和协议推导；表内未来预算、阈值和工期全部属于这一类，不能由源码上限升级为 RSS 实测。
- `[待业务与合规签署]` 表示数据保留、出云、远程授权、默认行为和是否建设某产品能力的取舍。编号、评分和源码行号是分类/定位元数据。
- 仓库路径约定：`Core/` = `apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/`，`App/` = `apps/mac-devpilot/Apps/MacDevPilot/`，`PLAN` = 主方案，`G`/`R`/`B` = rounds 下 Gemini/GLM/GPT 首轮报告。JSON 中使用完整真实路径。
- 仅写本文件；没有业务代码变更、提交、推送、xcodebuild、App 启动、Keychain 创建/读取、证书安装、配置读取或实际信号/UDS 竞争测试。没有调用任何子代理。
- Swift 验证用标准输入送入 `xcrun swiftc -swift-version 6 -strict-concurrency=complete -warnings-as-errors -typecheck -`；未生成业务文件。工具链实际为 Apple Swift 6.4.2，目标 arm64-apple-macosx27.3.0；这是 Swift 6 语言模式检查，不冒充独立 Swift 6.0 编译器验收。

## 1. 两份首轮报告与补丁的机器可读裁决

`confirmed` = 本轮验证了该条核心断言；`false-positive` = 该指定子断言被反例推翻；`partially-valid` = 风险存在但措辞、适用范围、严重性或修复部分过强；`disputed` = 缺少证据或属于待裁决的架构取舍。范围裁决不能仅因有人建议删掉功能就标 confirmed。

```json
[
  {
    "id": "ARCH-001",
    "verdict": "partially-valid",
    "evidence": [
      "apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ProcessExecutor.swift:406",
      "docs/mac-devpilot/desktop-assistant-audit/rounds/01-round1-gemini-arch.md:299"
    ],
    "reason": "[实测基线] 两份接口 typecheck 均通过，流在事件 Sendable 时可 Sendable；[统计推导/工程估算] 无界缓冲、阻塞 syscall 与无序 Task 转发仍需约束，不能笼统说 actor 包含 DispatchIO 就有缺陷。"
  },
  {
    "id": "ARCH-002",
    "verdict": "partially-valid",
    "evidence": [
      "apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ManagedRunnerTransport.swift:27",
      "apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ClipboardDiskStorage.swift:699",
      "docs/mac-devpilot/desktop-assistant-audit/rounds/01-round1-gemini-arch.md:319"
    ],
    "reason": "[统计推导/工程估算] 进程 umask 竞态与阻塞读风险成立；未给实际 Hook 路径不能判本机溢出，固定路径无锁 unlink 补丁又引入实例冲突。"
  },
  {
    "id": "ARCH-003",
    "verdict": "partially-valid",
    "evidence": [
      "apps/mac-devpilot/Apps/MacDevPilot/MacDevPilotApp.swift:199",
      "apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ServiceCatalogModel.swift:18",
      "apps/mac-devpilot/Apps/MacDevPilot/ClipboardPanel.swift:66"
    ],
    "reason": "[实测基线] 当前 pendingStop 无条件关面板，服务已有 owner、Ports 无；[统计推导/工程估算] 复用若不改确会自关，但关视图不等于已证实杀掉不存在的 Bot 会话。"
  },
  {
    "id": "ARCH-004",
    "verdict": "partially-valid",
    "evidence": [
      "apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ClipboardHistoryRepository.swift:173",
      "apps/mac-devpilot/Apps/MacDevPilot/ClipboardPanel.swift:306",
      "docs/oh-my-tools-v2/RESOURCE-ACCEPTANCE.md:7"
    ],
    "reason": "[实测基线] 原图驻留和旧基线失配成立；[统计推导/工程估算] 容量不是 RSS，20～50 张图必破预算、16 张必解码和150～320 MiB均非实测或通用上界。"
  },
  {
    "id": "ARCH-005",
    "verdict": "partially-valid",
    "evidence": [
      "apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ClipboardDiskStorage.swift:102",
      "apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ClipboardDiskStorage.swift:574"
    ],
    "reason": "[实测基线] 直接插 FTS schema 会被严格校验拒绝；[统计推导/工程估算] 抽安全原语后分库合理，MCP 必须多进程直读、必须 WAL/trigram 是新增假设，中文短词召回需测试。"
  },
  {
    "id": "ARCH-006",
    "verdict": "partially-valid",
    "evidence": [
      "apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ToolLocator.swift:93",
      "apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/CommandPolicy.swift:133",
      "apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ManagedRunnerTransport.swift:278",
      "apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ConfigurationValidation.swift:80"
    ],
    "reason": "[实测基线] Python shebang 拒绝、realpath 重写、HTTP health/stdout 耦合成立；原生 Python 名称并未一概被禁，venv 故障需按 CPython 配置模式限定。"
  },
  {
    "id": "ARCH-007",
    "verdict": "partially-valid",
    "evidence": [
      "apps/mac-devpilot/Apps/MacDevPilot/SmartBreakDetectors.swift:156",
      "apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ServiceCatalogModel.swift:14",
      "docs/mac-devpilot/DESKTOP-ASSISTANT-LOCAL-BOT-PLAN.md:448"
    ],
    "reason": "[统计推导/工程估算] 独立 MCP helper 无法直接共享 App 内存，必须定义 IPC/独立查询/降级之一；不是必然 lsof 风暴，也不证明唯一可行实现就是常驻新 UDS。"
  },
  {
    "id": "ARCH-008",
    "verdict": "partially-valid",
    "evidence": [
      "apps/mac-devpilot/docs/evidence/CPU-20261120/README.md:7",
      "apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ConfigRepository.swift:92",
      "apps/mac-devpilot/Apps/MacDevPilot/SmartBreakDetectors.swift:42"
    ],
    "reason": "[实测基线] 缓存修复已存在，单文件 vnode 随原子替换需重挂；[统计推导/工程估算] 每次 DiscoverySession 可优化但未实测是当前 CPU 尖峰根因，退避采样改变捕获机会需业务口径。"
  },
  {
    "id": "ARCH-009",
    "verdict": "partially-valid",
    "evidence": [
      "apps/mac-devpilot/Apps/MacDevPilot/ClipboardHotKey.swift:120",
      "apps/mac-devpilot/Apps/MacDevPilot/SmartBreakDetectors.swift:344",
      "apps/mac-devpilot/Apps/MacDevPilot/ClipboardPasteboard.swift:57"
    ],
    "reason": "[实测基线] Carbon 两实现语义有差，不能把它依赖归因为 AX；[统计推导/工程估算] Keychain 身份稳定性需按存储 API/ACL 测试，不是任何 ad-hoc 重编都必弹固定次数。"
  },
  {
    "id": "ARCH-010",
    "verdict": "confirmed",
    "evidence": [
      "apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/SmartPauseEngine.swift:42",
      "apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/SmartBreakScheduler.swift:158"
    ],
    "reason": "[实测基线] reason 非空进入 suppressed；[统计推导/工程估算] 若采用联动，软延后必须独立 deadline、不覆盖硬抑制，按订阅生命周期启停可作为工程交集；是否采纳 Hook 来源仍有争议。"
  },
  {
    "id": "ARCH-011",
    "verdict": "disputed",
    "evidence": [
      "apps/mac-devpilot/scripts/verify.sh:19",
      "docs/oh-my-tools-v2/RESOURCE-ACCEPTANCE.md:15",
      "docs/mac-devpilot/desktop-assistant-audit/rounds/01-round1-gemini-arch.md:351"
    ],
    "reason": "[实测基线] 多门禁与长时验证存在；[统计推导/工程估算] 没有人员/吞吐/依赖证据就不能证明原工期必失败，更不能宣布新2/3/2.5～3周为已验证排期。"
  },
  {
    "id": "ARCH-012",
    "verdict": "partially-valid",
    "evidence": [
      "apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/DiagnosticRedactor.swift:76",
      "apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ClipboardCapturePolicy.swift:48",
      "apps/mac-devpilot/Apps/MacDevPilot/ClipboardController.swift:603"
    ],
    "reason": "[实测基线] 每次编译正则与 JWT 拒收冲突存在；预编译不能修 ReDoS，显式直读仍须版本、权限和 metadata 门禁。"
  },
  {
    "id": "SEC-001",
    "verdict": "partially-valid",
    "evidence": [
      "apps/mac-devpilot/scripts/build-app.sh:35",
      "apps/mac-devpilot/scripts/package-release.py:75",
      "apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ManagedRunnerTransport.swift:236"
    ],
    "reason": "[实测基线] ad-hoc 与未启用 runtime 成立；[统计推导/工程估算] 自签稳定性有益，但非 SecCode peer 校验、非所有 Keychain/TCC/Swift test 自动通过，签名修改还会撞现有发布校验。"
  },
  {
    "id": "SEC-002",
    "verdict": "partially-valid",
    "evidence": [
      "apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ManagedRunnerTransport.swift:64",
      "docs/mac-devpilot/DESKTOP-ASSISTANT-LOCAL-BOT-PLAN.md:405",
      "apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/SmartPauseEngine.swift:42"
    ],
    "reason": "[统计推导/工程估算] 继承环境 nonce 不能对抗同会话子进程，Hook 不可授权写；彻底禁止所有只读状态/聚焦/软延后的取舍不是已证明唯一修复，需独立可信目标和固定期限。"
  },
  {
    "id": "SEC-003",
    "verdict": "partially-valid",
    "evidence": [
      "apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ConfigRepository.swift:328",
      "apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ServiceCatalogMigration.swift:38",
      "apps/mac-devpilot/Apps/MacDevPilot/ClipboardPreferences.swift:61"
    ],
    "reason": "[实测基线] 明文摘要/0600 不能隔离同 UID；[统计推导/工程估算] 改0600文件仍不隔离同UID，HMAC 需可信密钥访问与防回滚边界，不能承诺完全防伪。"
  },
  {
    "id": "SEC-004",
    "verdict": "confirmed",
    "evidence": [
      "docs/mac-devpilot/planning/SECURITY.md:7",
      "docs/mac-devpilot/DESKTOP-ASSISTANT-LOCAL-BOT-PLAN.md:191",
      "docs/mac-devpilot/DESKTOP-ASSISTANT-LOCAL-BOT-PLAN.md:216"
    ],
    "reason": "[实测基线] 原安全合同与新增秘密/外部写面不同，Layer6 内外措辞冲突确实存在，应改写资产与执行边界。"
  },
  {
    "id": "SEC-005",
    "verdict": "confirmed",
    "evidence": [
      "apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ClipboardCapturePolicy.swift:41",
      "apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/DiagnosticRedactor.swift:59"
    ],
    "reason": "[实测基线] 本轮复现 DB_PASSWORD/JSON password 的L1漏收、JSON Authorization 的L2漏匹配、Bearer/sk英文误报与monkey过匹配；原18/21、11/20只属于首轮自选语料，不能外推总体率。"
  },
  {
    "id": "SEC-006",
    "verdict": "partially-valid",
    "evidence": [
      "apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/DiagnosticRedactor.swift:59",
      "apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ManagedTmuxController.swift:660",
      "apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ServiceDashboardModel.swift:548",
      "apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/OperationJournal.swift:105"
    ],
    "reason": "[实测基线] NSRegularExpression规则3近二次增长已重现；受管业务 stdout 不入此账本，Ports 用另一journal及不经sanitize的PortAuditEvent，原现存全局阻塞链不成立。"
  },
  {
    "id": "SEC-007",
    "verdict": "partially-valid",
    "evidence": [
      "apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/DiagnosticRedactor.swift:3",
      "docs/mac-devpilot/DESKTOP-ASSISTANT-LOCAL-BOT-PLAN.md:290",
      "docs/mac-devpilot/DESKTOP-ASSISTANT-LOCAL-BOT-PLAN.md:462"
    ],
    "reason": "[实测基线] preview 无请求摘要绑定；[统计推导/工程估算] 完整请求门禁必要，15秒必盲签和现存可逆占位符属于未验证假设，16KiB也是新估算。"
  },
  {
    "id": "SEC-008",
    "verdict": "partially-valid",
    "evidence": [
      "apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ClipboardHistoryRepository.swift:68",
      "apps/mac-devpilot/Apps/MacDevPilot/ClipboardController.swift:602",
      "docs/mac-devpilot/desktop-assistant-audit/rounds/03-round1-claude-redteam.md:941"
    ],
    "reason": "[统计推导/工程估算] 引用释放非物理擦除；B+处理同样产生Data/String且可能读错新版本，mlock也不防进程内复制或特权读取，不能声称无需生命周期。"
  },
  {
    "id": "SEC-009",
    "verdict": "partially-valid",
    "evidence": [
      "apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ClipboardCapturePolicy.swift:59",
      "apps/mac-devpilot/Apps/MacDevPilot/ClipboardController.swift:552",
      "apps/mac-devpilot/Apps/MacDevPilot/ClipboardPasteboard.swift:142"
    ],
    "reason": "[实测基线] 来源是候选集合非准确源身份，图片无语义检测；QR detector只能覆盖识别出的码，不解决PNG tEXt或非二维码像素文本，默认拒存未知来源须业务同意。"
  },
  {
    "id": "SEC-010",
    "verdict": "partially-valid",
    "evidence": [
      "apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ClipboardCapturePolicy.swift:41",
      "docs/mac-devpilot/DESKTOP-ASSISTANT-LOCAL-BOT-PLAN.md:138",
      "docs/mac-devpilot/desktop-assistant-audit/rounds/03-round1-claude-redteam.md:965"
    ],
    "reason": "[统计推导/工程估算] 熵无法单独证明秘密，不能据少数自选样本得总体误报率；是否仅提示还是参与拒收属于数据类别政策，工具结果不应无条件全加transient。"
  },
  {
    "id": "SEC-011",
    "verdict": "partially-valid",
    "evidence": [
      "docs/mac-devpilot/DESKTOP-ASSISTANT-LOCAL-BOT-PLAN.md:202",
      "docs/mac-devpilot/DESKTOP-ASSISTANT-LOCAL-BOT-PLAN.md:361",
      "apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/CommandPolicy.swift:25"
    ],
    "reason": "[统计推导/工程估算] 大多数会话tainted不说明该位无安全价值；可用逐动作origin与不可伪造能力替代，但必须保留跨turn来源/能力约束，不以字段删除作安全验收。"
  },
  {
    "id": "SEC-012",
    "verdict": "partially-valid",
    "evidence": [
      "docs/mac-devpilot/DESKTOP-ASSISTANT-LOCAL-BOT-PLAN.md:450",
      "apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ManagedRunnerTransport.swift:250",
      "apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ProcessExecutor.swift:29"
    ],
    "reason": "[统计推导/工程估算] CLI内置执行不自动受Runner控制成立；所有后端一律用Claude专属bare/permission参数、退出App就证明子进程结束均不成立，具体版本参数需另验。"
  },
  {
    "id": "SEC-013",
    "verdict": "partially-valid",
    "evidence": [
      "docs/mac-devpilot/DESKTOP-ASSISTANT-LOCAL-BOT-PLAN.md:133",
      "apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/LaunchAuthorizationBroker.swift:82",
      "apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/SafeProcessTerminator.swift:86"
    ],
    "reason": "[实测基线] 5分钟外部意图不能直接复用30秒proof；[统计推导/工程估算] 消息时间戳/ID不是独立认证与执行身份，彻底取消IM是业务取舍，出站通知也有隐私面。"
  },
  {
    "id": "SEC-014",
    "verdict": "confirmed",
    "evidence": [
      "apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/SafeProcessTerminator.swift:94",
      "apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ProcessProtectionPolicy.swift:53",
      "apps/mac-devpilot/Apps/MacDevPilot/ServiceMenuView.swift:427"
    ],
    "reason": "[实测基线] 当前proof只核验目标与确认流程，没有模型来源字段；[统计推导/工程估算] 提案必须绑定确定性快照、一卡一动作，新增生态拒绝名单和400ms阈值需另验不视已冻结。"
  },
  {
    "id": "SEC-015",
    "verdict": "confirmed",
    "evidence": [
      "apps/mac-devpilot/Apps/MacDevPilot/MacDevPilotApp.swift:199",
      "apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ServiceCatalogModel.swift:18",
      "apps/mac-devpilot/Apps/MacDevPilot/PortsView.swift:41"
    ],
    "reason": "[实测基线] 当前仲裁只看四路且服务/端口owner不对称；[统计推导/工程估算] 新确认需明确唯一活跃owner/等级，单队列也要定义过期与跨owner取消，不能仅增加全局Boolean。"
  },
  {
    "id": "SEC-016",
    "verdict": "partially-valid",
    "evidence": [
      "docs/mac-devpilot/DESKTOP-ASSISTANT-LOCAL-BOT-PLAN.md:448",
      "apps/mac-devpilot/Apps/MacDevPilot/SmartBreakDetectors.swift:163",
      "apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ManagedRunnerTransport.swift:111"
    ],
    "reason": "[统计推导/工程估算] Presence暴露和协议扩展需明确；不等于实际已向所有Agent暴露。独立helper、最小字段、默认禁用和只读证明是可行方向，是否前移MCP未收敛。"
  },
  {
    "id": "SEC-017",
    "verdict": "partially-valid",
    "evidence": [
      "docs/mac-devpilot/DESKTOP-ASSISTANT-LOCAL-BOT-PLAN.md:311",
      "apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ServiceCatalogMigration.swift:38"
    ],
    "reason": "[统计推导/工程估算] 单文件pin不覆盖依赖闭包正确；本机技能数不在本轮重测。目录hash/只读挂载也不阻止已信任代码出网/读其他目录，取消全部技能是产品裁决。"
  },
  {
    "id": "SEC-018",
    "verdict": "confirmed",
    "evidence": [
      "docs/mac-devpilot/DESKTOP-ASSISTANT-LOCAL-BOT-PLAN.md:489",
      "apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/DiagnosticRedactor.swift:3"
    ],
    "reason": "[统计推导/工程估算] loopback不能证明on-device，严格模式必须端点分类、显式授权且无静默云回退；代理/重定向/API端点行为需独立实现验收。"
  },
  {
    "id": "SEC-019",
    "verdict": "partially-valid",
    "evidence": [
      "docs/mac-devpilot/DESKTOP-ASSISTANT-LOCAL-BOT-PLAN.md:316",
      "apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ManagedRunnerTransport.swift:136",
      "docs/mac-devpilot/desktop-assistant-audit/rounds/03-round1-claude-redteam.md:857"
    ],
    "reason": "[统计推导/工程估算] 共存写配置/零stdout/超时有风险；本轮未重读宿主配置或验证CLI覆盖数，30ms纯C与3秒宿主超时只是估算，命令注释标记也须按宿主shell语义检查。"
  },
  {
    "id": "SEC-020",
    "verdict": "partially-valid",
    "evidence": [
      "apps/desktop/src-tauri/capabilities/default.json:9",
      "docs/mac-devpilot/DESKTOP-ASSISTANT-LOCAL-BOT-PLAN.md:143"
    ],
    "reason": "[实测基线] 当前无已证明的路由协议；[统计推导/工程估算] 仅打开不带输入的工具页不等于数据导入，不能把所有DeepLink一概当高敏输入通道。"
  },
  {
    "id": "SEC-021",
    "verdict": "partially-valid",
    "evidence": [
      "apps/mac-devpilot/Apps/MacDevPilot/ServiceMenuView.swift:186",
      "docs/mac-devpilot/DESKTOP-ASSISTANT-LOCAL-BOT-PLAN.md:341"
    ],
    "reason": "[统计推导/工程估算] 显式Markdown/LocalizedStringKey需控制；SwiftUI Text(String变量)不天然解析为Markdown，verbatim也不阻止双向控制字符/伪系统措辞，需配合来源标识与字符规则。"
  },
  {
    "id": "SCOPE-001",
    "verdict": "disputed",
    "evidence": [
      "docs/mac-devpilot/DESKTOP-ASSISTANT-LOCAL-BOT-PLAN.md:448"
    ],
    "reason": "[实测基线] + [统计推导/工程估算] MVP跨度可证，三个切片/工具取舍可供Referee；无消费者研究不能证明删到三个就是唯一合理范围。"
  },
  {
    "id": "SCOPE-002",
    "verdict": "partially-valid",
    "evidence": [
      "apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ServiceCatalogModel.swift:369",
      ".trellis/tasks/11-18-macdevpilot-idle-cpu-loop/task.json:7",
      "apps/mac-devpilot/docs/evidence/CPU-20261120/README.md:13"
    ],
    "reason": "[实测基线] + [统计推导/工程估算] 已有发布与解析缓存修复成立；只剩2秒轮询和可以取消排查过强，任务仍in_progress且最终构建 retained窗口验收有缺口。"
  },
  {
    "id": "SCOPE-003",
    "verdict": "disputed",
    "evidence": [
      "docs/mac-devpilot/DESKTOP-ASSISTANT-LOCAL-BOT-PLAN.md:448",
      "apps/mac-devpilot/Apps/MacDevPilot/SmartBreakDetectors.swift:163"
    ],
    "reason": "[实测基线] + [统计推导/工程估算] MCP消费者未指定是需求缺口；不存在消费者、必须取消或已有泄露均未被运行证据证明。"
  },
  {
    "id": "SCOPE-004",
    "verdict": "disputed",
    "evidence": [
      "docs/mac-devpilot/DESKTOP-ASSISTANT-LOCAL-BOT-PLAN.md:306",
      "docs/mac-devpilot/DESKTOP-ASSISTANT-LOCAL-BOT-PLAN.md:316"
    ],
    "reason": "[实测基线] + [统计推导/工程估算] 两套Hook维护风险成立；仅依赖Orca将改变Zero-Orca产品边界，不是无损简化。"
  },
  {
    "id": "SCOPE-005",
    "verdict": "disputed",
    "evidence": [
      "docs/mac-devpilot/DESKTOP-ASSISTANT-LOCAL-BOT-PLAN.md:190",
      "docs/mac-devpilot/DESKTOP-ASSISTANT-LOCAL-BOT-PLAN.md:311"
    ],
    "reason": "[实测基线] + [统计推导/工程估算] 技能/MCP增加协议面成立；短问答不必然用不到技能，取消是路线取舍，不能从时长推出无价值。"
  },
  {
    "id": "SCOPE-006",
    "verdict": "disputed",
    "evidence": [
      "docs/mac-devpilot/DESKTOP-ASSISTANT-LOCAL-BOT-PLAN.md:189",
      "docs/mac-devpilot/DESKTOP-ASSISTANT-LOCAL-BOT-PLAN.md:134"
    ],
    "reason": "[实测基线] + [统计推导/工程估算] 短会话同样可能需要历史召回；FTS5非必需但并不逻辑等同长聊天，最近20条也新增数据保留政策。"
  },
  {
    "id": "SCOPE-007",
    "verdict": "disputed",
    "evidence": [
      "docs/mac-devpilot/DESKTOP-ASSISTANT-LOCAL-BOT-PLAN.md:133",
      "docs/mac-devpilot/DESKTOP-ASSISTANT-LOCAL-BOT-PLAN.md:160"
    ],
    "reason": "[实测基线] + [统计推导/工程估算] IM扩展认证面成立，手机SSH可用性/频度无业务证据；只出不进也需数据与桥接授权。"
  },
  {
    "id": "SCOPE-008",
    "verdict": "disputed",
    "evidence": [
      "docs/mac-devpilot/DESKTOP-ASSISTANT-LOCAL-BOT-PLAN.md:306",
      "docs/mac-devpilot/DESKTOP-ASSISTANT-LOCAL-BOT-PLAN.md:450"
    ],
    "reason": "[实测基线] + [统计推导/工程估算] 多CLI维护成本成立，改由Orca可收缩；是否牺牲无Orca基线需用户选择，非工程必然。"
  },
  {
    "id": "SCOPE-009",
    "verdict": "partially-valid",
    "evidence": [
      "docs/mac-devpilot/DESKTOP-ASSISTANT-LOCAL-BOT-PLAN.md:142",
      "docs/mac-devpilot/DESKTOP-ASSISTANT-LOCAL-BOT-PLAN.md:143",
      "apps/desktop/src-tauri/capabilities/default.json:9"
    ],
    "reason": "[实测基线] + [统计推导/工程估算] 工具数/DeepLink扩展面可核，三工具代替五/十二是产品选择；打开工具页可不引入载荷入口。"
  },
  {
    "id": "SCOPE-010",
    "verdict": "partially-valid",
    "evidence": [
      "apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ProcessExecutor.swift:25",
      "apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ManagedRunnerTransport.swift:265"
    ],
    "reason": "[实测基线] + [统计推导/工程估算] 新流传输确需独立身份/取消/环境边界；现有ProcessExecutor与Runner本来就是两种执行方式，不能称现有只有一条完全同构启动路径。"
  },
  {
    "id": "SCOPE-011",
    "verdict": "partially-valid",
    "evidence": [
      "docs/oh-my-tools-v2/RESOURCE-ACCEPTANCE.md:15",
      "docs/mac-devpilot/DESKTOP-ASSISTANT-LOCAL-BOT-PLAN.md:445"
    ],
    "reason": "[实测基线] + [统计推导/工程估算] 攻击面预算有意义；9000～10000除23700约38%～42%，加等量测试才约76%～84%，75%混合测试与非测试口径且LOC未复测；每Phase入站0等阈值是新产品边界，会直接禁止计划中的MCP与Hook，不能称已达共识。"
  },
  {
    "id": "SCOPE-012",
    "verdict": "disputed",
    "evidence": [
      "apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ClipboardHistoryRepository.swift:345",
      "docs/mac-devpilot/DESKTOP-ASSISTANT-LOCAL-BOT-PLAN.md:139"
    ],
    "reason": "[实测基线] + [统计推导/工程估算] 固定条目不具动态变量语义；砍Snippet/note/env可简化但非功能等价替代，需业务选择。"
  },
  {
    "id": "SCOPE-013",
    "verdict": "disputed",
    "evidence": [
      "docs/mac-devpilot/DESKTOP-ASSISTANT-LOCAL-BOT-PLAN.md:426"
    ],
    "reason": "[实测基线] + [统计推导/工程估算] 重叠与成本可讨论；必须主窗口或与菜单栏定位必然矛盾均不是源码不变量。"
  },
  {
    "id": "SCOPE-014",
    "verdict": "partially-valid",
    "evidence": [
      "apps/mac-devpilot/Apps/MacDevPilot/ClipboardPanel.swift:174",
      "docs/mac-devpilot/desktop-assistant-audit/rounds/01-round1-gemini-arch.md:335"
    ],
    "reason": "[实测基线] + [统计推导/工程估算] 前缀/按键冲突成立；命令+空格仍夺走同名文本搜索，需显式模式或escape，不能承诺完整零退化。"
  },
  {
    "id": "SCOPE-015",
    "verdict": "partially-valid",
    "evidence": [
      "docs/mac-devpilot/DESKTOP-ASSISTANT-LOCAL-BOT-PLAN.md:138",
      "docs/mac-devpilot/DESKTOP-ASSISTANT-LOCAL-BOT-PLAN.md:489"
    ],
    "reason": "[实测基线] + [统计推导/工程估算] loopback非本地推理成立；原方案仍要求选条目与预览，不能把外部优先等同自动上传，默认路由需要业务签署。"
  },
  {
    "id": "SCOPE-016",
    "verdict": "partially-valid",
    "evidence": [
      "apps/mac-devpilot/Apps/MacDevPilot/ClipboardController.swift:535",
      "apps/mac-devpilot/Apps/MacDevPilot/ClipboardPasteboard.swift:57",
      "docs/mac-devpilot/desktop-assistant-audit/rounds/03-round1-claude-redteam.md:1339"
    ],
    "reason": "[实测基线] + [统计推导/工程估算] 不建隔离区减少背景驻留；B+点击时读取可能是另一次复制且仍创建内存副本，同体验/无抹除状态结论错误。"
  },
  {
    "id": "SCOPE-017",
    "verdict": "disputed",
    "evidence": [
      "docs/mac-devpilot/DESKTOP-ASSISTANT-LOCAL-BOT-PLAN.md:306",
      "docs/mac-devpilot/DESKTOP-ASSISTANT-LOCAL-BOT-PLAN.md:491"
    ],
    "reason": "[实测基线] + [统计推导/工程估算] 轻雷达先于重主窗是共同方向；永久取消主窗与Hook是额外产品裁决。"
  },
  {
    "id": "SCOPE-018",
    "verdict": "disputed",
    "evidence": [
      "docs/mac-devpilot/DESKTOP-ASSISTANT-LOCAL-BOT-PLAN.md:492",
      "apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/LaunchAuthorizationBroker.swift:82"
    ],
    "reason": "[实测基线] + [统计推导/工程估算] 缩小远程写面合理；有开关就必被打开是推测，完全取消与分期门禁取舍需业务签署。"
  },
  {
    "id": "SCOPE-019",
    "verdict": "partially-valid",
    "evidence": [
      "apps/mac-devpilot/Apps/MacDevPilot/ClipboardPanel.swift:135",
      "apps/mac-devpilot/Apps/MacDevPilot/PortsView.swift:350",
      "docs/mac-devpilot/DESKTOP-ASSISTANT-LOCAL-BOT-PLAN.md:187"
    ],
    "reason": "[实测基线] + [统计推导/工程估算] 一个在途请求可简化MVP，但模态窗口不保证取消后producer已结束，也不限制后台动作；仍须用状态机/互斥防重入，Token预算不因单请求而无用。"
  },
  {
    "id": "SCOPE-020",
    "verdict": "disputed",
    "evidence": [
      "docs/mac-devpilot/DESKTOP-ASSISTANT-LOCAL-BOT-PLAN.md:132",
      "docs/mac-devpilot/DESKTOP-ASSISTANT-LOCAL-BOT-PLAN.md:160",
      "docs/mac-devpilot/DESKTOP-ASSISTANT-LOCAL-BOT-PLAN.md:382"
    ],
    "reason": "[实测基线] + [统计推导/工程估算] 触发器有维护成本；原方案明确包含Heartbeat和离桌巡检，因此没有任何定时需求不成立，删掉是改需求。"
  },
  {
    "id": "SCOPE-021",
    "verdict": "disputed",
    "evidence": [
      "docs/mac-devpilot/DESKTOP-ASSISTANT-LOCAL-BOT-PLAN.md:145",
      "docs/mac-devpilot/DESKTOP-ASSISTANT-LOCAL-BOT-PLAN.md:406"
    ],
    "reason": "[实测基线] + [统计推导/工程估算] OCR须统一门禁成立；App Intents不必然另起扩展进程，FoundationModels Triple-Gate可分期，取消全部是业务优先级。"
  },
  {
    "id": "SCOPE-022",
    "verdict": "partially-valid",
    "evidence": [
      "docs/mac-devpilot/DESKTOP-ASSISTANT-LOCAL-BOT-PLAN.md:171",
      "docs/mac-devpilot/DESKTOP-ASSISTANT-LOCAL-BOT-PLAN.md:191",
      "docs/mac-devpilot/desktop-assistant-audit/rounds/03-round1-claude-redteam.md:1228"
    ],
    "reason": "[实测基线] + [统计推导/工程估算] 缺测量版本/威胁模型成立；搜索摘要里的恶意技能数不能取代限定日期的一手原文，本轮不重判CVE/数量真假。"
  },
  {
    "id": "G-PATCH-SENDING",
    "verdict": "confirmed",
    "evidence": [
      "docs/mac-devpilot/desktop-assistant-audit/rounds/01-round1-gemini-arch.md:299",
      "apps/mac-devpilot/MacDevPilot.xcodeproj/project.pbxproj:114"
    ],
    "reason": "[实测基线] 该sending元组语法exit0；不是BF，不需为了编译把合法元组改成新包装层。"
  },
  {
    "id": "ARCH-001-NONSENDABLE",
    "verdict": "false-positive",
    "evidence": [
      "docs/mac-devpilot/desktop-assistant-audit/rounds/01-round1-gemini-arch.md:153"
    ],
    "reason": "[实测基线] SDK conditional @unchecked Sendable where Element: Sendable，requireSendable与跨actor消费均exit0；不能断言stream本身必non-Sendable。"
  },
  {
    "id": "G-PATCH-BUFFER",
    "verdict": "false-positive",
    "evidence": [
      "docs/mac-devpilot/desktop-assistant-audit/rounds/01-round1-gemini-arch.md:310",
      "apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ProcessExecutor.swift:406"
    ],
    "reason": "[实测基线] bufferingNewest溢出实际丢approvalRequested；[统计推导/工程估算] 256乘4MiB可达1024MiB，非字节背压。见BF-R2-001。"
  },
  {
    "id": "G-PATCH-OWNER",
    "verdict": "partially-valid",
    "evidence": [
      "docs/mac-devpilot/desktop-assistant-audit/rounds/01-round1-gemini-arch.md:329",
      "apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ServiceCatalogModel.swift:228",
      "apps/mac-devpilot/Apps/MacDevPilot/PortsView.swift:166"
    ],
    "reason": "[实测基线] owner方向正确；Combine发布为willSet，必须使用发布payload/原子状态，Ports还受菜单setVisible(false)取消，单增owner字段未完成迁移。"
  },
  {
    "id": "G-PATCH-FOCUS",
    "verdict": "partially-valid",
    "evidence": [
      "docs/mac-devpilot/desktop-assistant-audit/rounds/01-round1-gemini-arch.md:333",
      "apps/mac-devpilot/Apps/MacDevPilot/ClipboardPanel.swift:66"
    ],
    "reason": "[实测基线] 仅hidesOnDeactivate=false仍会被windowDidResignKey任务关闭，见BF-R2-003。"
  },
  {
    "id": "G-PATCH-FTS",
    "verdict": "partially-valid",
    "evidence": [
      "docs/mac-devpilot/desktop-assistant-audit/rounds/01-round1-gemini-arch.md:322",
      "apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ClipboardDiskStorage.swift:574"
    ],
    "reason": "[统计推导/工程估算] 拆存储profile合理；WAL/多读不是必需，trigram对不足三个Unicode字符的MATCH有召回限制，须指定查询策略，不能只称适合中文。"
  },
  {
    "id": "R-PATCH-TAINT-DELETION",
    "verdict": "partially-valid",
    "evidence": [
      "docs/mac-devpilot/desktop-assistant-audit/rounds/03-round1-claude-redteam.md:991",
      "docs/mac-devpilot/DESKTOP-ASSISTANT-LOCAL-BOT-PLAN.md:361"
    ],
    "reason": "[统计推导/工程估算] 允许替代粗taint字段，不接受删除字段即完成安全；动作origin只能收紧不能由模型自报，跨turn/读取结果组合仍需依赖级策略。"
  }
]
```

## 2. 首轮修复建议引入的新反例

以下是补丁设计反例，不宣称这些新类/修复已合入业务代码；只对清楚写出的修改及可达分支计分。

```json
[
  {
    "id": "BF-R2-001",
    "severity": "High",
    "score": 10,
    "fix_anchor": "docs/mac-devpilot/desktop-assistant-audit/rounds/01-round1-gemini-arch.md:310",
    "code_anchor": "apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ProcessExecutor.swift:406",
    "counterexample_or_race": "[实测基线] .bufferingNewest(2)在approvalRequested、delta1、delta2的yield顺序下返回dropped(approvalRequested)；[统计推导/工程估算] 同理256条满时会丢审批/状态，且256乘单行4MiB仍可占1024MiB，droppedFrames也可能继续挤掉控制事件。",
    "minimal_fix": "按总字节预算背压，控制事件走不可丢有界通道；日志/文本delta可合并，审批/终态必须按序且可靠，不能用计数通知补回已丢权限请求。"
  },
  {
    "id": "BF-R2-002",
    "severity": "Med",
    "score": 5,
    "fix_anchor": "docs/mac-devpilot/desktop-assistant-audit/rounds/01-round1-gemini-arch.md:320",
    "code_anchor": "apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ManagedRunnerTransport.swift:158",
    "counterexample_or_race": "[统计推导/工程估算] 固定dp-uid-hooks/s无实例锁，重启/第二个实例验证目录后直接unlinkat(s)，可删仍由第一个实例监听的socket名；已有fd不受影响但新连接导向第二实例或失败。",
    "minimal_fix": "先取得专属实例锁；对未知/活跃socket禁止unlink；采用随机实例地址与受验证发现机制，清理需已知归属和目录/节点身份守卫。"
  },
  {
    "id": "BF-R2-003",
    "severity": "Med",
    "score": 5,
    "fix_anchor": "docs/mac-devpilot/desktop-assistant-audit/rounds/01-round1-gemini-arch.md:333",
    "code_anchor": "apps/mac-devpilot/Apps/MacDevPilot/ClipboardPanel.swift:66",
    "counterexample_or_race": "[实测基线] windowDidResignKey排Task，在失去key且NSApp非活跃时无条件close；[统计推导/工程估算] 仅设bot模式hidesOnDeactivate=false，切另一App核对PID仍关闭面板并拆contentView，无法实现补丁许诺的保持确认/流式视图。",
    "minimal_fix": "将模式与有效owner同时纳入delegate回调、hidesOnDeactivate和任务sessionID防陈旧检查；面板隐藏不释放后端监督，危险外部遮罩仍统一抢占。"
  },
  {
    "id": "BF-R2-004",
    "severity": "Med",
    "score": 5,
    "fix_anchor": "docs/mac-devpilot/desktop-assistant-audit/rounds/03-round1-claude-redteam.md:1339",
    "code_anchor": "apps/mac-devpilot/Apps/MacDevPilot/ClipboardController.swift:535",
    "counterexample_or_race": "[统计推导/工程估算] A被拒后提示条未绑定changeCount；用户复制B或读取权限转ask/denied后点问Bot，B+会重读B或触发新权限，A不再可得；读Data/String也已经产生副本，因此无副本且同体验承诺失败，若旧预览授权复用还会外发错误版本。",
    "minimal_fix": "提示只保留版本/原因元数据；点击重新验证count/permission/metadata及原item，读前后检查，变化则失效提示；完整新请求重新预览授权，明确无隔离区不能稍后找回旧复制。"
  },
  {
    "id": "BF-R2-005",
    "severity": "Med",
    "score": 5,
    "fix_anchor": "docs/mac-devpilot/desktop-assistant-audit/rounds/03-round1-claude-redteam.md:587",
    "code_anchor": "apps/mac-devpilot/scripts/package-release.py:75",
    "counterexample_or_race": "[实测基线] build-app.sh强制把App和Runner重签为ad-hoc，package-release.py反向拒绝任何非ad-hoc签名，Swift test/native harness另有签名路径；[统计推导/工程估算] 只在Phase0引入自签和--options runtime会被重签覆盖或在打包阶段直接失败，也不会给path-only UDS peer校验增加证书认证。",
    "minimal_fix": "先冻结开发/测试/发布签名profile和最小entitlements，配套更新构建/嵌套helper/打包验签策略并用临时Keychain验证；普通单元测试注入CredentialStore mock，不直接改变用户证书/权限。"
  },
  {
    "id": "BF-R2-006",
    "severity": "Med",
    "score": 5,
    "fix_anchor": "docs/mac-devpilot/desktop-assistant-audit/rounds/01-round1-gemini-arch.md:335",
    "code_anchor": "apps/mac-devpilot/Apps/MacDevPilot/ClipboardPanel.swift:174",
    "counterexample_or_race": "[统计推导/工程估算] 两报告都以已知命令+空格修搜索冲突，但历史文本可以恰好是 /svc restart failed 或 @bot notes；输入相同前缀加空格仍被夺走，和所有原始文本可搜索的零退化目标冲突。",
    "minimal_fix": "保留显式clipboard模式或可见命令chip/escape规则，确保每个字符串都有可达的原样搜索路径；command+空格可作捷径但不能作唯一无歧义模式判定。"
  },
  {
    "id": "BF-R2-007",
    "severity": "Med",
    "score": 5,
    "fix_anchor": "docs/mac-devpilot/desktop-assistant-audit/rounds/01-round1-gemini-arch.md:344",
    "code_anchor": "apps/mac-devpilot/Apps/MacDevPilot/ClipboardPanel.swift:306",
    "counterexample_or_race": "[统计推导/工程估算] 把全尺寸preview countLimit由16降到4并不能推出开窗峰值<80MiB；现允许64000000像素，单RGBA位图就约244.14MiB，4张约976.56MiB，压缩PNG<=10MiB不限制解码字节。",
    "minimal_fix": "按显示需求ImageIO下采样，给解码像素/总cost/并发任务硬上限，原图只在明确操作时短期取出；RSS和phys_footprint分别实测，不能用countLimit换算固定峰值。"
  }
]
```

## 3. 关键裁决的形式化证明与最小复核

### 3.1 Swift 6：语法有效，Sendable 判断被反证，缓冲补丁仍不安全

`[实测基线]` 本轮把 G:257～305 的接口代码原样提取，仅补上引用而未定义的 AttentionState/ApprovalDecision 空值类型，标准输入 typecheck 返回 exit 0、无 stderr。对 PLAN:324～397 的原接口也只补 AgentSessionID/Config/Handle/Event 为 Sendable stub，返回 exit 0。说明两份草图都没有“stream 类型必然不可跨 actor”的固有编译错误；真实实现仍须验证具体字段是否 Sendable。

`[实测基线]` 当前 SDK 的 `_Concurrency.swiftmodule/arm64e-apple-macos.swiftinterface:1460` 明确包含 `extension AsyncThrowingStream: @unchecked Sendable where Element: Sendable`；对 `requireSendable(AsyncThrowingStream<E, Error>.self)` 与 actor 返回流后消费的 typecheck 也为 exit 0。G:153 的断言不应再进入 Referee 的确认缺陷。SE-0430 将 `sending` 结果列为 Swift 6.0 实现；此语法不是方法参数的标签，也无需把元组拆为包装类型来“修语法”。

需要保留的边界是：Sendable 不代表并发遍历多个 iterator 是业务合法用法；`sending` 也不把一个可复制的 Sendable 值变成语言层不可复制的线性资源。协议应明确单一消费 owner，onTermination、FD、timer 和生产任务的生命周期仍须证明。

**BF-R2-001 复现** `[实测基线]`：以下标准输入经 Swift interpreter、同样的 Swift 6 严格参数执行，输出 `dropped approvalRequested`，exit 0。缓冲容量改成 G 的 256，只需在审批后再 yield 足够多 delta，即有相同反例。

```swift
let p = AsyncThrowingStream<String, Error>.makeStream(bufferingPolicy: .bufferingNewest(2))
_ = p.continuation.yield("approvalRequested")
_ = p.continuation.yield("delta1")
switch p.continuation.yield("delta2") {
case .dropped(let event): print("dropped", event)
case .enqueued: print("enqueued")
case .terminated: print("terminated")
@unknown default: break
}
p.continuation.finish()
```

`[统计推导/工程估算]` 若事件允许携带一帧正文，`256 * 4 MiB = 1024 MiB`，还未加 String/队列开销。条数有界不等于新增 RSS 可控；`.droppedFrames` 作为同队列事件也不能补回缺失的 approvalID/工具参数，更可能再次淘汰控制帧。用纯日志流丢弃策略处理协议控制帧是本轮唯一 High 新缺陷。真正修复应给总字节预算和不可丢控制通道，溢出按协议错误/背压收敛，而非让UI失去唯一审批消息。

### 3.2 统一面板：已有服务 owner 不能直接推广为完整安全仲裁

`[实测基线]` `Core/ServiceCatalogModel.swift:18` 已有 owner；prepareStop:228 先发布 owner，:242 再发布 pendingStop；confirmStop(owner:proposalID:):286 双条件校验。当前 `App/MacDevPilotApp.swift:195` 只把 pendingStop 投影为 Bool，所以未来同面板申请停止仍会触发 :205 的 close。这证明 ARCH-003 的条件式自关风险成立，而不是现有用户已经遇到新面板 bug。

`[实测基线]` `App/PortsView.swift:41` 没有 owner；prepare:283/311 还要求 `isVisible`，setVisible(false):173～179 会取消确认。`ServiceMenuView.swift:95` 会在菜单隐藏时 setVisible(false)。所以只加 confirmationOwner 并改 CombineLatest4 仍不够：HUD 与菜单谁拥有 Ports visibility、准备任务、取消与overlay宿主，需要同一迁移解决。不得让隐藏菜单取消 HUD 刚准备的 proof。

Combine 补丁还必须遵守 `@Published` 的 willSet 语义。`[实测基线]` 内存最小复现中订阅 `m.$pending.sink`，赋值 proposal 时输出 `next=proposal, stored=nil`，exit 0。G:329 的伪码若只观察 pending 的新值但在 map 内回读组合对象属性，可能混用新旧状态；应该用发布的 payload 与稳定 owner，或者发布一个原子 PendingConfirmation{owner,proposal}，不是机械增加多个 Bool。这个风险不另计分，因为 G 写的是设计表达式而非已执行代码，不能按字面伪码计编译缺陷。

**BF-R2-003**：即使设置 `hidesOnDeactivate=false`，ClipboardPanel:66～73 的 delegate Task 依旧在 `!panel.isKeyWindow && !NSApp.isActive` 时 self.close。:161～166 清 window、contentView、selection 和 previews。若要切窗核对 PID 后回确认，模式必须同时影响 delegate 条件和会话状态 owner；隐藏窗口也不应成为实际后台动作已取消的证据。

**BF-R2-006**：`/svc ` 作为命令分隔符只能减少歧义，不能消除。旧 `results` 在 ClipboardPanel:174～176 将任意 query 直接用于历史搜索；历史可以包含恰以 `/svc ` 开头的诊断文本。应提供独立 clipboard 模式/原样搜索 escape，使所有旧搜索字符串仍有可达路径。是否改默认路由属于 `[待业务与合规签署]`；不能对“永远无歧义、100%零退化”作工程保证。

### 3.3 Python venv：路径损失成立，不能表述成一切 Python 都被禁止

`[实测基线]` ToolLocator:95 解析符号链接并返回真实路径，CommandPolicy:56 把它写入标准化命令，ProcessExecutor:129 用该路径启动；Runner:278 更明确以 plan.runtime.url.path 作为 argv[0]。`Core/ManagedServiceModels.swift:191` 的 requested stamp 也在 .read 中解析真实路径，当前协议没有独立保存虚拟环境的 launch spelling。

`[统计推导/工程估算]` PEP 405 规定 venv 查找先看启动 Python 可执行附近的 pyvenv.cfg，且此步不解引用启动符号链接。CPython 3.14 的 Modules/getpath.py 在 venv 定位前仍区分 executable path。若输入是 `/synthetic/venv/bin/python3` 指向基础 Python，先被 ToolLocator 化为 base realpath 后再 exec，普通 `-m package` 路径可失去 venv site-packages。这个机制支持 ARCH-006 的 venv 子断言；本轮没创建/调用真实用户 venv，因此不声称已实跑 Hermes/MLX ModuleNotFoundError。

原生 Python 文件本身不在 CommandPolicy:6 的禁止 basename 集中；拒绝的是 Python shebang，不是所有 Python 调用。若运行时有显式 PyConfig、PYTHONHOME、wrapper 或其他环境引导，结果也需分版本验证。修复不能仅泛泛说保留 argv[0]：要区分可信 realpath/stamp、用户批准的 launch path、解释器上下文与参数；同时校验启动符号链接链，并承认校验到 exec 的残余 TOCTOU。保留 venv 能力不自动授权任意 Python 脚本。

### 3.4 SEC-006：正则二次增长成立，原现存服务攻击链被收窄

`[实测基线]` 通过 Objective-C runtime 在内存中把 `DiagnosticRedactor.swift:59～61` 原样 NSRegularExpression 预编译，只计匹配时间，对纯 a 字符串获得：

| 字节数 | 规则3 秒 | 规则4 秒 | 规则5 秒 |
| ---: | ---: | ---: | ---: |
| 256 | 0.016444 | 0.001252 | 0.001113 |
| 512 | 0.062477 | 0.004471 | 0.004295 |
| 1024 | 0.256606 | 0.016612 | 0.037349 |

这些是本轮小样本实测，不复用 GLM 的 4KiB/25s 数值。规则3输入翻倍约4倍，支持近二次增长；规则4/5也增长，单次噪声不能精确拟合所有长度。预编译后仍慢，因此 G 的 static let 优化不是 ReDoS 修复。当前 .matches 调用没有连接 Task.cancel；有进度回调的 enumerate API 可提供合作停止点，但不能据此承诺 ICU 任意匹配都有严格墙钟截止。应优先结构化、锚定、线性扫描与可测预算。

**必须撤回的现存链**：

1. `Core/ManagedRunnerTransport.swift:267` 明说业务输出不入 IPC/diagnostics/audit，:276 将 stdout/stderr dup 到业务日志。
2. 全 Core 对 OperationDiagnosticEvent 的生产调用只有 `ManagedTmuxController.swift:675`；:660 注释且 :668 内容证明它来自 typed PID/出生/端口/hash，而非服务输出。
3. 端口动作共享的是 `ServiceDashboardModel.swift:548` 创建的 PortsAudit，受管服务是 `ManagedTmuxController.swift:47` 创建的独立 audit；并不是一个全局 actor。
4. `OperationJournal.append(PortAuditEvent)` :105～115 直接编码事件，不走 :210 的 sanitize；`ServiceDashboardModel.swift:570` 正是该 overload。

所以“恶意业务 stdout 一行即可堵所有服务/端口意图”在当前仓库没有路径证明。慢正则 API 本身是真缺陷，未来日志尾/L2调用还会暴露风险，应修；但应把现存可达输入限制在 typed诊断与serviceID，不把未来日志入口写成既有攻击成功。该范围修正也适用于首轮 GPT 对裸密钥规则差异的解读：规则缺口不是已经发生出云的证据。

**补丁剩余风险，不另计分**：GLM 的 identifier token 上限128与单行2KiB截止只能作为明确的拒绝/丢弃策略，不能将超长 token 直接跳过后宣称已脱敏。正则若仍对截断的2KiB连续串运行也不满足其100ms目标。短语白名单不能覆盖包含同一句话但另附真实token的输入；需要按匹配跨度处理，而非整行放行。

### 3.5 SEC-005：漏匹配/误报真实，百分比只属于对应样本

`[实测基线]` 本轮使用与源码同选项的 Foundation regex 复核：

| 合成输入 | L1拒绝 | L2至少匹配一条规则 |
| --- | --- | --- |
| DB_PASSWORD=人工占位值 | false | true |
| 单行JSON password字段 | false | true |
| JSON Authorization为Bearer合成token | true | false |
| 英文说明 Bearer authentication | true | false |
| 英文说明含sk-notification-service-consumer-v2 | true | false |
| JSON monkey字段及其余诊断内容 | false | true |

这确认两引擎覆盖不同、误报与键名后缀过匹配；L2匹配不等于恰当的脱敏，因为 DiagnosticRedactor:59 的行尾通配可毁掉后续JSON字段。GLM 的18/21、11/20、2/2是其特定人工样本，不是总体漏报率/误报率；本轮没有完整原样语料与产物，不宣称独立复现相同百分比。合成回归集应保留每条输入、期望秘密跨度/语法完整性、实际输出；“300条”也只是 `[统计推导/工程估算]` 的初始规模，不保证覆盖充分。

需保留既有已知凭据零漏放的回归断言，同时把开放世界未知秘密的保障降为明确检测域；不能因为否定绝对零漏放就整体放松现有已知私钥/Token测试。`[待业务与合规签署]` 接受何种残余漏检、误报、人工预览与数据类别策略须签署。

### 3.6 CPU证据：已有修复不等于问题整体关闭

`[实测基线]` `git show -s f1c771c`：2026-11-20T12:09:26+08:00，主题 silence unchanged catalog publications；merge-base确认它是当前HEAD祖先。其差异新增 ServiceCatalogModel/Preferences 等值发布门禁与回归。当前 Model:369～380 正是相同error/trust不重复赋值；ConfigRepository:53～63、92～94已缓存已验证字节的解码结果。

`[实测基线：历史记录]` `.trellis/tasks/11-18-macdevpilot-idle-cpu-loop/task.json` 的状态仍 in_progress，说明根因与部分修复完成不能升级成整体AC完成；其notes有两个600s窗口1.08%/0.87%和当时AC7缺口。后来的 `CPU-20261120/README.md:7` 又记录配置监视器成本由2.07～2.21%降至0.043%；:13 明确0.05%候选窗口先于最后修复，最终构建菜单关闭窗口缺有效CSV；:58 又说明受管生命周期问题后续修复，真实平台/长时可见窗口还没验完。

因此不能机械信最旧 RESOURCE-ACCEPTANCE:9 的“未知根因”，也不能只信任务旧notes从而遗漏后续缓存/生命周期修复。正确收敛是“发布与重复解析根因已有修复，历史证据保留；刷新当前二进制、同配置、retained菜单与剪贴板负载的回归验收仍必要”。GLM 所称“剩下只是2秒轮询”没有覆盖摄像头/图片/可见性/最后构建等残余面，不足以取消WP0验证。

### 3.7 OD-3 B+：可选的更小功能，但不是无竞态等价替代

**BF-R2-004 时序** `[统计推导/工程估算]`：采样count=n的A被拒 -> UI提示A已拦截 -> 外部复制B使count=n+1 -> 用户点原提示 -> 此刻重读得到B。即使点击前最新count与读后count一致，也只证明读到B稳定，不能证明它是提示所指的A。B若是新的密码管理器条目，不能绕过其metadata/source限制。提示必须绑定原n并在n变化后失效，而不是默默处理当前内容。

`[实测基线]` Controller:535、556～569、592～608分别绑定count、所检查item与读后权限；SystemClipboardPasteboard:57～64在macOS15.4+区分ask/denied/allowed。点击是显式手势，不会使读取权限自然变为allowed。B+仍须重新检查accessBehavior、处理ask与denied、限制实际payload，且不能为某个拒收提示调用repository.record来暂存原文。

“不留副本”应改成“不额外背景保留旧内容”。读取NSString/Data、解码/脱敏结果、UI预览和网络序列化都构成进程内引用与副本；它仍需要确定保留与释放边界。系统剪贴板保留原文也不受DevPilot到期策略控制。`[待业务与合规签署]` 不支持稍后找回旧拒收条目是B+的真实功能缩减，不能由审计员代替用户宣布可以接受。

**与BF-001的关系**：纯文本B+不会修图片路径。CapturePolicy:73在混合表示上仍优先.image；SystemClipboardPasteboard:142直接保留可接收PNG原字节。首轮内存141B PNG tEXt合成Bearer反例仍成立，QR识别与点击重读均不检查该元数据。若方案保证所有历史无密，需对图像表示/PNG metadata单独定义策略，不能用“不再建60s隔离区”宣称已解决。

### 3.8 SEC-001签名：适合做实验的方向，不能替代完整身份与测试设计

`[实测基线]` build-app.sh:31禁止Xcode签名，:35～36再对Runner和App显式sign -；package-release.py:75～78要求Signature=adhoc。若只在工程增加identity/runtime设置，打包脚本仍覆盖它；若只手工重签最终bundle，发布检查拒绝。现有原生测试harness也分别ad-hoc签名，SwiftPM测试可执行文件不经该build-app脚本。因此BF-R2-005是可复核的交付链不兼容，而不是要求本轮去安装证书。

Apple官方说明自签可用于内部开发识别稳定requirement，但不应作为通用分发信任。`[统计推导/工程估算]` 稳定bundle identifier、证书/requirement、钥匙串API/ACL、nested helper身份、证书续期/迁移均须明确；自签不自动带Team ID，不自动获得所有keychain-access-groups/data-protection能力，也不证明所有TCC/API都沿同一身份路径。`--options runtime`开启的库验证/注入限制应对实际App/helper运行与调试分别验收，不能临时加宽entitlements求通过。

`[实测基线]` ManagedRunnerTransport:69～73只从内核取得UID/PID再读process stamp，:236对host.executable做路径相等，Runner:245/259重检stamp；Core没有SecCode/SecStaticCode/SecRequirement校验。签名影响内核执行验证，但不会把这些path比较自动变成指定证书验证。可写bundle路径的同UID威胁仍需重述，不可因自签就声称UDS只有正版App能连接。

`swift test`的纯单元测试应注入CredentialStore假实现，默认零真实Keychain读取；需要钥匙串API验收时再用独立明确签名、临时keychain的隔离集成夹具。SEC-001声称任何触碰Keychain用例必弹、重建两次零弹即可保证生产安全，都超过本轮证据。EXP-01应保留为待执行实验，不作为已通过前置；本轮未访问用户钥匙串。

### 3.9 SEC-011：origin可替代粗taint，但删除字段不是安全证明

`[统计推导/工程估算]` 即使所有剪贴板会话tainted，位的含义仍可为“禁止自动写/调用非白名单出网”，它可以是故意恒为真的安全模式；信息区分度低不等于保护无效。反过来，如果所有模型提案无论来源都一律受同样严格动作策略，确实不必保留粗taint Bool。

采用GLM替代方案时至少要成立：origin由控制器而非模型赋值；模型文字里含PID/路径不是deterministic-ui；只有从确定性快照取参数并不代表动作意图已被授权；跨turn历史、MCP检索、Snippet展开与模型输出参与的动作不能因最后一步是UI点击就丢来源。会话级能力、逐动作审批、真实请求外发门禁各自独立。例：turn1混入恶意日志，turn2从真实lsof快照选择恶意指定目标；快照真实也不代表用户授权关闭该进程。

该替代可以安全实现，也可以不安全实现，故只给partially-valid，不额外计BF-R2。Referee应验证替代后的权限真值表与跨turn来源，而不是把验收写成字段列表里“不再有isTaintedSession”。

### 3.10 固定UDS与内存预算补丁的新增反例

**BF-R2-002** `[统计推导/工程估算]`：G:319～320由随机实例目录改为固定`dp-uid-hooks/s`，且在目录验证后无条件unlinkat。若mkdir严格只接受新建成功，则同目录重启直接失败；若接受EEXIST继续则第二实例可unlink第一实例活跃监听名字。open/fstat只证明目录属性，不能证明socket是已死旧实例。需要实例锁、已知归属检查与失败保留；unlinkat避免按错误目录清理，但不能证明节点可以删除。本轮未触碰任何实际UDS路径。

**BF-R2-007** `[统计推导/工程估算]`：合法上限64M像素的一张RGBA bitmap约`64,000,000*4/2^20=244.140625 MiB`；四张约976.5625MiB。压缩纯色/高重复PNG可以很小，不能用10MiB压缩上限推导解码上限。NSImage可能懒解码、NSCache可提前驱逐，故不称实际必占这些数值；但这些事实同样否定G“countLimit=4就保证峰值<80MiB”的推导。正确修复是显示用下采样、cost预算与并发控制，并单独测RSS和phys_footprint。

`[统计推导/工程估算]` G:343的120张64px RGBA thumbnail裸像素约1.875MiB，只能解释其约1.9MiB像素估算；不含NSImage/缓存/元数据/文本/框架开销。把三行估算加成7.5～14MiB并同时写phys_footprint/RSS，是两个口径混写，不能成为门禁保证；session模式若仍有大量图片，还要独立保留策略。工期和量化预算均须重新冻结，不接受“懒加载落地后数学上稳过”结论。

## 4. REQ-001～020 与 OD-1～5 三方收敛矩阵

分类严格互斥：**(a)** 有三份报告可支持的最小工程交集，可交Referee转成可测补丁；**(b)** 存在实现分歧/替代架构，或尚无足够三方明确证据，交Coordinator Referee核验；**(c)** `[待业务与合规签署]`，不可由技术审计员代选默认/保留/出云/远程权限。

(a)不表示某份报告的全部补丁都通过，也不表示删除模块与保留模块的争议消失。存在已知缺陷的完整补丁不会被打包成“已三方同意”。若需求同时涉及工程和政策，按决定其最终交付行为的未决项归入(c)，共识工程限制仅列在同一行供参考；没有重复分类。

| 原编号 | 唯一分类 | 三方交叉依据与实际收敛点 | 给Referee或签署方的结论 |
| --- | --- | --- | --- |
| REQ-001 隔离生命周期 | (c) | B:18；G的OD-3赞成有界A；R的SEC-008/SCOPE-016主张B+。三方均不认可物理擦除保证。 | `[待业务与合规签署]` 选择A或放弃保留旧复制的B+；任一路线不得把原始含密条目放入普通Repository。B+须修BF-R2-004。 |
| REQ-002 图片优先与L1 | (c) | B的BF-001；G ARCH-004/OD-3未处理tEXt；R SEC-009建议磁盘图片默认关闭。Core/CapturePolicy:73与规范:24冲突不可暗改。 | `[待业务与合规签署]` 决定保障域、图片持久化默认与混合表示优先级；维持旧优先级就不能承诺所有表示零秘密入库。 |
| REQ-003 工具写回与历史 | (c) | B:32；G ARCH-012保留本地解码；R SEC-008/010建议工具全加transient。当前Controller:300仅登记精确自写证明。 | `[待业务与合规签署]` 决定输出是否自动保存、JWT是否允许保存；工程层共用writer登记count/token，不能把所有工具输出一律丢弃后声称行为不变。 |
| REQ-004 pending软延后 | (a) | B:40；G ARCH-010；R SEC-002均指出Hook可反复推迟休息。Scheduler:158遇reason即suppressed。 | `[统计推导/工程估算]` 没有新的无限抑制reason；若保留联动，以单工作周期单调deadline封顶，不覆盖睡眠/镜像/unknown硬抑制；Hook是否允许触发仍在REQ-010。 |
| REQ-005 资源基线 | (a) | B:46；G ARCH-004/008；R SCOPE-002/011均要求修订旧基线。Core/Repository:173与CPU证据README:13限制明确。 | `[统计推导/工程估算]` 以当前构建、同负载分组，RSS与footprint分开，retained窗口/图片满载必纳入；保留已有修复和未验缺口，不接受G的算术保证。 |
| REQ-006 时延/输入预算 | (a) | B:52；G ARCH-011/012；R SEC-006/SCOPE-001均反对无测量保证。Redactor:59与Panel:181证明同步重活风险。 | `[统计推导/工程估算]` 输入规模、纯转换/可输入/首token分别测量，UI不跑无界解析；最终阈值须冻结且记录设备/样本，任何工期不标实测。 |
| REQ-007 Precheck格式 | (b) | B:58限既有支持；G ARCH-006希望解释器白名单；R SCOPE-020直接删除Precheck。CommandPolicy:133及venv证据不能忽略。 | Referee先裁保留与格式；保留时固定native/Node是否足够，或新增解释器及内容信任ADR；不可用广泛运行时白名单绕过旧限制。 |
| REQ-008 权限/taint真值表 | (b) | B:64要求合取策略；G接口保留taint；R SEC-011要求删字段改origin。PLAN:202/361。 | Referee按跨turn、MCP/剪贴板、真实参数、模型提案和单次审批建立真值表；可替换字段，不以字段删除作为安全完成。 |
| REQ-009 隐藏与取消生命周期 | (a) | B:72；G ARCH-001/003明确传输与UI解耦；R SCOPE-019单请求取消、SEC-014原proposal约束。Ports:350保留确认后动作独立生命。 | `[统计推导/工程估算]` 统一四种状态：隐藏UI、取消turn、终止session、已确认动作收尾；FD/producer/监督有owner，取消不重放或谎报退出；具体transport待REQ-012。 |
| REQ-010 Hook证据与状态 | (b) | B:78限定只读与身份；G ARCH-002/010保留Hook联动；R SEC-002/SCOPE-004禁止并改用Orca。 | Referee确认Hook威胁级别、事件序号/TTL/去重与可信聚焦目标；Orca-only会改变Zero-Orca，不可当工程无损修复。 |
| REQ-011 UDS路径与清理 | (b) | B:86要求展开字节与随机实例；G固定短地址+unlink；R SEC-019倾向删除Hook。Core/RunnerTransport:158已用随机地址。 | 需要Referee修BF-R2-002并确定实例发现/锁与清理协议；字节<104是可复核不变量，但不能因此宣布三方对固定路径达成共识。 |
| REQ-012 后端协议能力 | (b) | B:94按capability；G ARCH-001/006保留原生transport；R SEC-012/SCOPE-008取消自研改Orca。 | Referee裁是否建设Tier1；保留时按具体CLI/版本分codec与审批能力，不以所有后端都有JSON输出推导可审批。 |
| REQ-013 本地/出云目的地 | (c) | B:100；G OD-2本地探测优先；R SEC-018/SCOPE-015按类别/on-device声明。 | `[待业务与合规签署]` 默认端点与允许数据类别；共同工程底线为loopback非本地证明、Strict无静默云回退、完整请求摘要绑定。 |
| REQ-014 MCP与信任分型 | (b) | B:108；G ARCH-005/007推只读UDS代理；R SEC-016/SCOPE-003主张Phase1移除。 | Referee确定消费者与IPC拓扑/不运行App时降级；不得强制MCP多进程直读库，也不可套现有服务摘要当schema/content信任。 |
| REQ-015 调度冲突 | (b) | B:114主张unknown/fail-closed；G方案保留lane/调度底座；R SCOPE-020全删并交Orca。 | Referee裁是否保留触发器；保留时定义时区/DST/租约/恢复，目录扫描不能证明全局无重复，禁止为“查冲突”读取敏感库。 |
| REQ-016 IM确认卡有效期 | (c) | B:120；G OD-5延后短TTL；R SEC-013/OD-5只出不进。Broker:82上限30秒。 | `[待业务与合规签署]` 是否接受远程输入/写与授权身份；若接受，远程意图与本地短proof分开，兑换时重新核验，不将5分钟卡直接设为本地proof。 |
| REQ-017 安全停止阶梯 | (a) | B:126；G §2.1逐步出生戳；R SCOPE-010/§2.4保留非暴力停机约束。Executor:383与Terminator:165。 | `[统计推导/工程估算]` SIGINT/SIGTERM每步单正PID新身份；未知后代不组杀；保留cleanupPending监督与残余TOCTOU，不把协议取消当进程退出。 |
| REQ-018 数字与外部证据 | (a) | B:132；G §2.2虽有估算仍混口径；R SCOPE-022要求来源版本。RESOURCE:23。 | `[统计推导/工程估算]` 竞品/工期/LOC/收益/容量均标来源和前提，不用搜索摘要或源码上限作运行结论；历史CPU根因和新窗口不得混写。 |
| REQ-019 JWT显式瞬态读取 | (c) | B:138；G ARCH-012赞成显式读取；R SCOPE-009倾向只留三个工具。CapturePolicy:48。 | `[待业务与合规签署]` 决定是否保留JWT工具及读取/保存范围；显式读须count/permission门禁，纯JWT不会被普通历史路径接收。 |
| REQ-020 脱敏与业务日志保证域 | (c) | B:144；G ARCH-012只谈预编译；R SEC-005/006提升DLP但现存链过强。RunnerTransport:267与Journal:210。 | `[待业务与合规签署]` 明确零落盘是否覆盖外部Agent自己的日志/会话；共同工程行动是修慢正则与裸密钥覆盖，但不能保证控制范围外的日志。 |
| OD-1 单键融合/拆分 | (c) | G支持有条件A，R支持A-prime，B原REQ要求原搜索可达。Panel:174及BF-R2-006。 | `[待业务与合规签署]` 两面板还是单面板由产品决定；若A须owner/焦点/IME/原样搜索/破坏性键位合约，不接受空格分隔即完整零退化。 |
| OD-2 推理默认顺序 | (c) | G本地优先+云opt-in；R敏感数据只on-device；B要求完整请求与端点绑定。 | `[待业务与合规签署]` 决定默认数据类别与端点信任；没有本地模型时不静默把敏感上下文转云。 |
| OD-3 A隔离还是B拒收/B+ | (c) | G支持有界A；R强推B+；B要求生命周期与混合表示定义。 | `[待业务与合规签署]` A与B+功能不同，B+也有副本与竞态；选择后再冻结测试，审计不代用户接受失去旧内容。 |
| OD-4 雷达与主窗 | (c) | G保留Hook与后续主窗；R取消Hook/主窗改Orca；B尊重Zero-Orca。 | `[待业务与合规签署]` 可共识先轻后重，但“永久取消”与“延后”不是同一范围；按Orca是否必需裁产品边界。 |
| OD-5 IM写边界 | (c) | G Phase2只读、Phase3再评估写；R只出不进；B要求远程意图安全兑换。 | `[待业务与合规签署]` 远程只读也需暴露字段范围，写功能需独立授权/身份/幂等ADR；不能把两份不同建议平均成已通过L1。 |

统计：REQ共20项，(a)6、(b)7、(c)7；OD共5项，全部(c)；合计(a)6、(b)7、(c)12。表中为工程交集的(a)条目不接受新增BF-R2缺陷补丁照搬；Referee应按其最小约束重写可测方案。

## 5. EXP-01～06的交叉裁决与未执行项

| 实验 | 本轮结论 | 适用限制 |
| --- | --- | --- |
| EXP-01 签名/Keychain | 保留，NOT_RUN | `[统计推导/工程估算]` 应增加构建/打包/harness签名profile、storage API与helper路径；临时Keychain试验成功不等于SecCode peer身份已落实。未安装证书或访问用户钥匙串。 |
| EXP-02 shim冷启 | 保留，NOT_RUN | `[统计推导/工程估算]` 严格测整程connect/write deadline、backlog/失联/冷缓存；纯C或Swift不是30/50ms保证。 |
| EXP-03 检测语料 | 小样本局部重验 | `[实测基线]` 本轮复现6类样本关系；完整18/21与11/20没有原始逐条输入，因此不重报整体率，300条不是充分性证明。 |
| EXP-04 CLI委托 | 保留，NOT_RUN | `[统计推导/工程估算]` 不执行项目hooks或真实Agent；需固定后端版本、工作区/环境、stdin控制协议与审批barrier，不能统一套Claude参数。 |
| EXP-05 配置往返 | 保留，NOT_RUN | `[统计推导/工程估算]` 仅在合成副本测试未知键、YAML注释、CAS/并发修改与回滚；本轮未读实际宿主配置。 |
| EXP-06 回溯 | 本轮小规模复现 | `[实测基线]` 256/512/1024字节的Foundation计时如§3.4；64KiB/100ms是待冻结目标，未运行大输入长阻塞，也未通过最终修复门禁。 |

当前明确通过的是静态源码核验、Swift6类型检查、Combine willSet及缓冲丢控制事件的内存复现、Foundation小规模正则检查和Git祖先/提交事实。App UI、Keychain身份稳定性、实际venv运行、UDS并发、实际RSS/footprint、网络门禁与新Bot协议验收均仍为NOT_RUN。

## 6. 一手语义依据

以下公开来源仅用于语义核对；本轮没有用它们代替本机运行验收。Swift SE-0430、CPython getpath/PEP405、Apple代码签名指南正文已通过只读HTTP取得；Swift SE-0314正文及SQLite官方trigram实现也已取得；Hardened Runtime动态文档抓取失败，未将该页面当作本轮已读证据，相关配置仍须Referee按官方页面及隔离构建复核。

- [Swift SE-0430 sending参数与结果](https://github.com/swiftlang/swift-evolution/blob/main/proposals/0430-transferring-parameters-and-results.md)：sending结果属于Swift6语法。
- [Swift SE-0314 AsyncStream](https://github.com/swiftlang/swift-evolution/blob/main/proposals/0314-async-stream.md)：buffering策略与continuation生命周期；本轮也用真实yield返回值复现。
- [Python PEP405](https://peps.python.org/pep-0405/) 与 [CPython3.14 getpath.py](https://github.com/python/cpython/blob/3.14/Modules/getpath.py)：venv定位与启动路径，不解引用符号链接的步骤不能被ToolLocator提前realpath替代。
- [Apple Code Signing Guide](https://developer.apple.com/library/archive/documentation/Security/Conceptual/CodeSigningGuide/Procedures/Procedures.html)：自签开发身份和跨版本requirement验证；不是对外分发信任或所有Keychain能力的通行证。
- [Apple Hardened Runtime](https://developer.apple.com/documentation/security/hardened-runtime)：runtime限制与entitlements需要适配实际执行面。
- [SQLite FTS5](https://www.sqlite.org/fts5.html)与[SQLite官方fts5_tokenize.c](https://github.com/sqlite/sqlite/blob/master/ext/fts5/fts5_tokenize.c)：本轮取得源码，fts5TriTokenize在:1364～1367先读取三个字符，不足则返回而不发token。该证据支持短词MATCH不能仅靠trigram；页面抓取超时，未假称已读取该页面全文。

## 7. 交付与只读完整性

唯一输出：`docs/mac-devpilot/desktop-assistant-audit/rounds/05-round2-gpt-crossaudit.md`。没有修改Round1、主方案或业务代码。报告中的首轮裁决JSON和BF-R2 JSON分别可解析，评分与编号应由本轮末次检查复核；运行验证未完成的部分不标PASS。

只读输入SHA-256（用于末次比对）：

| 文件 | SHA-256 |
| --- | --- |
| 主方案 | 0e1b62327797fe9bb6e531d185b3a68c11f188ec11b26eb3cb97141cefcbcbd5 |
| 00基线 | 4e97f3d184be2509bc8cf601b5c53c9945300fb1405fc3aa70533bc2d74424d9 |
| 01 Gemini | 619271caab6cacead1695cba38148593d1684f249e442b49db32cbc8dfda51f2 |
| 02 GPT | 58f89c448e8224ab996880ffa11d3004357d86c004a05057b03a176b10723558 |
| 03 GLM | 4525b4aa27fb3299b0e86dacd9b3cd9475e6027fc8291b1786094c082343b6d4 |

终检 `[实测基线]`：两个JSON数组解析PASS；62条裁决覆盖ARCH12、SEC21、SCOPE22及7条补丁子裁决，计confirmed7、partially-valid39、disputed14、false-positive2；BF-R2共7条、40分（High1/Med6/Low0）；25行矩阵唯一分类完整；全部JSON源码/报告锚点存在且行号有效；5份只读输入SHA-256均未变；报告无行尾空白，git diff --check通过。未将任何NOT_RUN运行门禁提升为完成。
