# Pattern 11 · Round 2 红方交叉复核

**建议按交付阶段修订后复审。** 蓝方 36 条中，15 条有独立补充价值，13 条并入已有 BF，3 条主要结论不成立，5 条需决策。新增 10 条共 42 分，其中 medium 8 条、low 2 条。优先统一 MVP 存储归属、Jev 请求链和并发槽，并把遗忘及预设装配作为独立验收项。可选口型和 48 KiB 轨道不阻断不含这些能力的 MVP。

## 收敛矩阵

同一问题按根因合并。下表采用复核后的严重度，括号中保留原意见差异。正文 01–06 指设计文档，蓝一、蓝二分别指 `02-round1-blue.md`、`04-round2-rebuttal.md`。JSON 的位置以仓库根目录为起点。

| 范围 | 编号与严重度 | 处置及通过标准 |
| --- | --- | --- |
| 双方均报 high · MVP-02 | BF-001 / BL-001 | 统一 Gate、PeerBound、GatewayTLSTarget 的资源映射。两区正例均验证实际请求行及头字段，保留原网关回归。 |
| 双方均报 high · V2-02 | BF-008 / BL-004 | 仅在交付轨道 B 时重做本机全链路字节预算。普通调用与既有受限来源维持 16 KiB。 |
| 共同根因 · MVP-02 | BF-004 / BL-024 · high（蓝方 medium） | 用四个同时存活的请求和第五个溢出请求验证租约。分离 LLM 单槽不等于实现四槽。 |
| 共同根因 · V2-01 | BF-005 / 蓝一:261、385 · high（蓝方未单列） | 搜索、TTS、Realtime 分别定义可用操作及验收，未支持的能力不在 UI 标为可用。 |
| 蓝方新增 · MVP-04 | BL-025 · high | 将 SQLite 唯一所有者落实到 Swift 宿主。无 V1 Sidecar、无 UDS 时也可执行 MVP 存储测试。 |
| 蓝方新增 · MVP-02/03 | BL-005、012、023 · medium | 按字段说明来源和发送条件，显式传会话快照。在开关处说明原文去向和首次发送时点。 |
| 蓝方新增 · MVP-03 | BL-006 · medium | 分开测冷连接与后台探测，记录网络阶段和超时回退。不把地区不可用当作实测结论。 |
| 蓝方新增 · V1-03 | BL-013、022 · medium | 用公开接口验收透明合成，给慢速崩溃重载设总预算。 |
| 蓝方新增 · 主动关怀 | BL-018 · medium | 五种 delivery_channel 逐一回放，suppress 必须零展示、零播报。 |
| 蓝方新增 · MVP-04 / V2-02 | BL-028、030 · medium | 限制库内 UTF-8 字节数。对固定版本的 sqlite-vec 做发布构建加载及缺失回退测试。 |
| 蓝方新增 · 依赖清单 | BL-026 · medium | 区分候选、用户自行取得和随包分发的权重。按 D7 逐修订核验，EmbeddingGemma 暂不列为已核准随包项。 |
| 待决策 · 执行架构 | BL-002、008 · needs-decision | 确定 Embedding 在何处执行，以及四档口型属于哪一期。建议 MVP 只映射现有 PetPhase。 |
| 待决策 · 会话与交互 | BL-007、036 · needs-decision | 确定重启后会话、双 Esc 作用域、R1 的排队或拒绝规则。保留 D2 与显式新建会话，禁止把闲置超时视作用户确认。 |
| 待决策 · 邮件 | BL-027 · needs-decision | 按本机直连或第三方服务器参与分别核定 Gmail 上线要求，不能直接套用年度评估或 100 人的二选一。 |

其余四条有效补充为 BL-016、029、033、034，均为 low。BL-010、021、035 的主要推论不成立。BL-005、018、028、029 的重叠部分不再计分，只保留其独有增量。D-A 至 D-I 的备选方案仍需产品决定，尤其是哪些字段可交给 Jev、是否要求企业零留存、是否保留轨道 B 和可见空闲动画。

### 红方首轮裁决校准

- 蓝二的 JSON 确认 52 项，其中 45 项高置信、7 项中置信。20 条非空映射指向 **16 个不同 BL**，不等于 17 个。带独立复现标记的有 **7 条**，与蓝二:17 的 8 条不符。蓝二:23–25 同时把 BF-014 归入重叠和独有。这里区分共同目标与独立根因，BL-029 的擦除范围不覆盖 FTS5 内部字节实验。
- 其余红方 high 分阶段保留。MVP 处理 BF-012、013、014、022、023，分别覆盖迁移、派生数据、FTS 清理、默认模板和最终编码大小。V1 处理 BF-026 的急停时限，V2 实现连接器前处理 BF-027 的同步退出。BF-002 应修复，维持 medium。BL-008 未证明 MVP 依赖四档口型。
- 同意 BF-025 从 medium 调为 low。BF-045 原本就是 low。BF-016 为写入路径未规定，BF-020 在 PRD:198 仍承诺双时间时保留 medium。首轮文件及 303 分不变，校准建议为 299 分，新增分数单列。蓝二对 BF-038、039 各多报了一处必须修改的 switch，详见 JSON。
- [实测基线] 03 全部六段模板以开始围栏后的首字节至结束围栏前的 LF 计数，三组为 1852、1998、1847 B。蓝二:209 每组高 24 B。BL-020 的 720pt 指窗口内容，独立 Settings harness 实际只渲染 800×680pt（`NativeSettingsHarness.swift:317-325`）。四分区自定义 Tab、210pt 菜单及批量勾选与 `ui-design-system.md:107-115` 相符。

### 盲区与证据边界

| 蓝一盲区 | 复核后结论 |
| --- | --- |
| B-1 至 B-5 | 对应 BL-005、006、007、012。首次调用的告知独立于下游收紧。区域、数据留存和训练条款分开核定。 |
| B-6 | TypeSafe 官方 `models.md:25-29,41,101-102` 列有 jev-1.14.0，1.16 才是首个 LTSafe。`api/regional-endpoints.md:23-34` 证实美国端点、相同请求路径及 1.1 倍费率。`api.md:333-336` 指定 usage 必填。01:34 所需联调仍应纳入 MVP-03。 |
| B-7、B-8 | PRD:188-190 未单列运行时、权重安装、离线启动与签名分发验收。PRD:180 已给 Bridge 分配 MVP-06，蓝一:301 所称完全无归属不成立。其余音频权重未逐个核验。 |
| B-9、B-10 | 见 BF-005、007。GatewayContracts.swift:452-455 确实要求授权主机与地址，04:182 未规定必须直连某 CDN，无法据此断言企业网关不可运维。 |
| B-11 至 B-15 | 对应 BL-029、027、020、036。人日估算缺少工程师数量和基准吞吐，不能用工期直觉计分。 |

[实测基线] HEAD 为 `68a5c79ec6ca929459f9740087ecec3096e54c43`，冻结快照八个 SHA-256 全部吻合。全文读取蓝一 441 行及蓝二 470 行，提取蓝方编号并解析红方首轮与蓝方裁决 JSON。SQLite 3.51.0 使用合成数据与 `:memory:`。未执行磁盘 WAL、Swift 编译、真机 UI、WebKit、TCC、云端推理、签名公证或 vec0 加载。时序、磁盘及跨模块反例按契约推导。核验范围为接口正确性、数据完整性、设计一致性与公开分发条件，未进行攻击或绕过测试。

外部证据采用公开原始文本，行号对应本次读取的 Markdown、源码或 HTML，后续版本可能漂移。

- TypeSafe 官方 `docs.typesafe.ai/{models.md,api.md,api/regional-endpoints.md,legal.md}`。留存说明见 `legal.md:17-26`。
- Google 官方 `developers.google.com/workspace/gmail/api/auth/scopes` 的 Restricted scopes 表及 `identity/protocols/oauth2/production-readiness/restricted-scope-verification:3292-3293`。Google 模型仓库元数据见 BL-026，条款见 `ai.google.dev/gemma/terms` 第 3 节。
- 本机 macOS SDK 的 `WebKit.framework/Headers/WKWebView.h:627-639` 及 WebKit 上游 `Source/WebKit/UIProcess/API/Cocoa/WKWebViewPrivate.h:977`。Swift 官方 `swiftlang/swift-book/TSPL.docc/LanguageGuide/AccessControl.md:1018-1029`。
- SQLite 官方 `sqlite.org/wal.html:460-470,731-732`、`sqlite.org/pragma.html:2370-2378` 和 `sqlite.org/lang_vacuum.html` 的 ROWID 说明。上游 `asg017/sqlite-vec` 对比 v0.1.5 与 v0.1.6 的 `sqlite-vec.c`。

## 逐项裁决与新增发现

```json
{
  "blue_checks": [
    {
      "blue_id": "BL-001",
      "blue_severity": "high",
      "verdict": "duplicate-of-BF-001",
      "severity": "high",
      "location": "docs/mac-devpilot/design/jarvis-cyber-companion/04-connectors-egress-spec.md:323-325 | docs/mac-devpilot/design/jarvis-cyber-companion/04-connectors-egress-spec.md:351 | docs/mac-devpilot/design/jarvis-cyber-companion/01-jev-decision-engine.md:991 | apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/GatewayContracts.swift:527-534 | apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/GatewayTransport.swift:153-163 | apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/GatewayTLSTransport.swift:84-89 | apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/GatewayTLSTransport.swift:108-139",
      "evidence": "同一 POST 要通过 Gate、PeerBound 和 GatewayTLSTarget。蓝方写的 GatewayTLSRequest 名称有误。NEG-EGR-03 已含美区放行，缺两区直达 wireBytes 的正例。三项是输入字典头，线上另加 Host 等字段。"
    },
    {
      "blue_id": "BL-002",
      "blue_severity": "high",
      "verdict": "needs-decision",
      "severity": null,
      "location": "docs/mac-devpilot/design/jarvis-cyber-companion/PRD.md:198 | docs/mac-devpilot/design/jarvis-cyber-companion/03-memory-persona-spec.md:221-225 | apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/LoopbackLocalGatewayTransport.swift:123-135 | apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/GatewayTransport.swift:153-163",
      "evidence": "Loopback 确实不支持 /embeddings，但当前任务只要求本机向量索引，未指定 HTTP embeddings。先选进程内、Sidecar 或现有网关。仅末种涉及此资源表，不属于 Jev 公网发送链。"
    },
    {
      "blue_id": "BL-003",
      "blue_severity": "high",
      "verdict": "duplicate-of-BF-007",
      "severity": "medium",
      "location": "docs/mac-devpilot/design/jarvis-cyber-companion/PRD.md:158 | docs/mac-devpilot/design/jarvis-cyber-companion/PRD.md:176 | docs/mac-devpilot/design/jarvis-cyber-companion/04-connectors-egress-spec.md:304-313 | apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/WorkflowContracts.swift:142-161",
      "evidence": "ActionOrigin 属于 WorkflowContracts，敏感度 switch 必须补全。localOnly 现为与 fileSearch 比较，新增项默认 false 恰与表一致，显式断言是回归保护。"
    },
    {
      "blue_id": "BL-004",
      "blue_severity": "high",
      "verdict": "duplicate-of-BF-008",
      "severity": "high",
      "location": "docs/mac-devpilot/design/jarvis-cyber-companion/03-memory-persona-spec.md:351 | docs/mac-devpilot/design/jarvis-cyber-companion/04-connectors-egress-spec.md:341 | apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/OpenAICompatibleGateway.swift:11-16 | apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/GatewayContracts.swift:525 | apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/LoopbackLocalGatewayTransport.swift:133 | apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/LocalInferenceGuard.swift:127-132 | .trellis/spec/mac-devpilot/native/local-llm-and-organizer.md:84",
      "evidence": "20 KiB 单消息已经失败。拆分后总 body 仍过不了 16 KiB。本机无需经过公网 TLS，Alfred 限制仅适用于复用其入口的调用。BF-023 的 JSON 转义属于独立问题。"
    },
    {
      "blue_id": "BL-005",
      "blue_severity": "high",
      "verdict": "valid",
      "severity": "medium",
      "location": "docs/mac-devpilot/design/jarvis-cyber-companion/01-jev-decision-engine.md:86 | docs/mac-devpilot/design/jarvis-cyber-companion/01-jev-decision-engine.md:345 | docs/mac-devpilot/design/jarvis-cyber-companion/01-jev-decision-engine.md:587-595 | docs/mac-devpilot/design/jarvis-cyber-companion/01-jev-decision-engine.md:722-728 | docs/mac-devpilot/design/jarvis-cyber-companion/01-jev-decision-engine.md:796-802 | docs/mac-devpilot/design/jarvis-cyber-companion/01-jev-decision-engine.md:854-870 | apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/WorkflowContracts.swift:142-155 | docs/mac-devpilot/design/jarvis-cyber-companion/01-jev-decision-engine.md:411-423 | docs/mac-devpilot/design/jarvis-cyber-companion/01-jev-decision-engine.md:496-502",
      "evidence": "BF-010 只覆盖记忆与心跳的合资格预算。包 6 的操作摘要和包 7 的 draftReply 另需字段级来源表。包 3 可以接收已初筛的用户原话，不能直接断定恰好五包全废。未定义来源的字段留在本地。包 1 的 recentTopics 与包 2 的 asrEmotionTag 也须先定来源。"
    },
    {
      "blue_id": "BL-006",
      "blue_severity": "high",
      "verdict": "valid",
      "severity": "medium",
      "location": "apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/GatewayTLSTransport.swift:6-25 | apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/GatewayTLSTransport.swift:131-139 | docs/mac-devpilot/design/jarvis-cyber-companion/01-jev-decision-engine.md:49 | docs/mac-devpilot/design/jarvis-cyber-companion/01-jev-decision-engine.md:363 | docs/mac-devpilot/design/jarvis-cyber-companion/01-jev-decision-engine.md:938-939 | docs/mac-devpilot/design/jarvis-cyber-companion/01-jev-decision-engine.md:965-967",
      "evidence": "每次新建连接。假设 TCP、完整 TLS 1.3、首字节各 1 RTT，R=150 ms、处理=40 ms 时约 490 ms，超过 450 而低于后台 600。236–276 ms 是 API 评测 p50，不能直接当净处理时长。halfOpen 已限非语音探测，无法推出永久熔断或每轮白等。分阶段计时后再定地域策略。"
    },
    {
      "blue_id": "BL-007",
      "blue_severity": "high",
      "verdict": "needs-decision",
      "severity": null,
      "location": "docs/mac-devpilot/design/jarvis-cyber-companion/PRD.md:32 | docs/mac-devpilot/design/jarvis-cyber-companion/03-memory-persona-spec.md:100-101 | docs/mac-devpilot/design/jarvis-cyber-companion/04-connectors-egress-spec.md:238-244 | docs/mac-devpilot/design/jarvis-cyber-companion/04-connectors-egress-spec.md:255-277",
      "evidence": "已有显式新建或清空并确认的恢复动作。30 分钟自动清理改变既定语义，不能作为缺陷修复直接采纳。D2 已决定 MVP/V1 记忆全 L0。需定跨重启会话边界，保留 BF-010 与 BF-050 的资格及继承测试。"
    },
    {
      "blue_id": "BL-008",
      "blue_severity": "high",
      "verdict": "needs-decision",
      "severity": null,
      "location": "docs/mac-devpilot/design/jarvis-cyber-companion/PRD.md:103 | docs/mac-devpilot/design/jarvis-cyber-companion/PRD.md:180 | docs/mac-devpilot/design/jarvis-cyber-companion/02-configurable-avatar-and-voice-spec.md:60-64 | docs/mac-devpilot/design/jarvis-cyber-companion/05-ui-and-task-architecture.md:191-192 | docs/mac-devpilot/design/jarvis-cyber-companion/05-ui-and-task-architecture.md:209 | apps/mac-devpilot/Apps/MacDevPilot/PetCompanionBridge.swift:81-83 | apps/mac-devpilot/Packages/DevPilotPetKit/Sources/DevPilotPetCore/PetSignal.swift:114-125 | apps/mac-devpilot/Packages/DevPilotPetKit/Sources/DevPilotPetCore/PetPack.swift:26-31 | apps/mac-devpilot/Packages/DevPilotPetKit/Sources/DevPilotPetUI/PetSpriteLayer.swift:115-120 | apps/mac-devpilot/Packages/DevPilotPetKit/Sources/DevPilotPetUI/PetStageCoordinator.swift:91-99",
      "evidence": "现有 signal 不携带 RMS，Bridge 仅有活动布尔值，离散 setFrame 也不会自动接收振幅。但四档明确写作后续可选，MVP-06 只要求内存联动。先定已有相位与优先级，独立验收 speaking 回退。不能据此认定 MVP 必改 PetKit 或必须升级包格式。"
    },
    {
      "blue_id": "BL-009",
      "blue_severity": "high",
      "verdict": "duplicate-of-BF-006",
      "severity": "medium",
      "location": "docs/mac-devpilot/design/jarvis-cyber-companion/04-connectors-egress-spec.md:309 | docs/mac-devpilot/design/jarvis-cyber-companion/04-connectors-egress-spec.md:327 | docs/mac-devpilot/design/jarvis-cyber-companion/04-connectors-egress-spec.md:337-340 | apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/OpenAICompatibleGateway.swift:248-258 | apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/GatewayContracts.swift:407-409 | docs/mac-devpilot/design/jarvis-cyber-companion/PRD.md:197",
      "evidence": "来源并集包含 webSearchResult 后不匹配任一云端条件。接口落地在 V2，不能按 MVP 已部署推理。明确本机摘要能力及不可用状态，16 GB 本身不证明无法运行本机模型。"
    },
    {
      "blue_id": "BL-010",
      "blue_severity": "high",
      "verdict": "invalid",
      "severity": null,
      "location": "docs/mac-devpilot/design/jarvis-cyber-companion/04-connectors-egress-spec.md:310 | docs/mac-devpilot/design/jarvis-cyber-companion/04-connectors-egress-spec.md:337-340 | apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/WorkflowContracts.swift:136-155 | apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/LocalInferenceGuard.swift:74-83 | apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/GatewayContracts.swift:407-414 | apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/GatewayContracts.swift:522-524",
      "evidence": "否决新增 redacted 就自动放行到云的结论。即便类型已补齐，两个独立的来源集合判断仍拒绝。反过来直接并入 strict 又要求 onDevice，与拟议有条件例外冲突。保留 BF-007 的类型与策略不兼容问题。"
    },
    {
      "blue_id": "BL-011",
      "blue_severity": "high",
      "verdict": "duplicate-of-BF-018",
      "severity": "medium",
      "location": "docs/mac-devpilot/design/jarvis-cyber-companion/01-jev-decision-engine.md:229-233 | docs/mac-devpilot/design/jarvis-cyber-companion/03-memory-persona-spec.md:183 | docs/mac-devpilot/design/jarvis-cyber-companion/03-memory-persona-spec.md:603 | docs/mac-devpilot/design/jarvis-cyber-companion/04-connectors-egress-spec.md:21-28",
      "evidence": "jevCloud 直接落库与 jev_cloud 不等，另有 localFiles、webSearch。集中双向映射并逐值回读即可。"
    },
    {
      "blue_id": "BL-012",
      "blue_severity": "medium",
      "verdict": "valid",
      "severity": "medium",
      "location": "docs/mac-devpilot/design/jarvis-cyber-companion/01-jev-decision-engine.md:578-589 | docs/mac-devpilot/design/jarvis-cyber-companion/01-jev-decision-engine.md:952-961 | docs/mac-devpilot/design/jarvis-cyber-companion/05-ui-and-task-architecture.md:96 | docs/mac-devpilot/design/jarvis-cyber-companion/audit-glm-gpt/rounds/02-round1-blue.md:381",
      "evidence": "Jev 参与初筛之后的再次判断，返回收紧结论时请求文本已送达 TypeSafe。开关列出用途却未说明转写原文和接收方。先明确发送范围、收紧仅影响后续交付及留存条件。官方 legal.md 第 17–26 行有不训练承诺，企业 ZDR 不能推及个人默认账户。"
    },
    {
      "blue_id": "BL-013",
      "blue_severity": "medium",
      "verdict": "valid",
      "severity": "medium",
      "location": "docs/mac-devpilot/design/jarvis-cyber-companion/02-configurable-avatar-and-voice-spec.md:82 | docs/mac-devpilot/design/jarvis-cyber-companion/02-configurable-avatar-and-voice-spec.md:102 | docs/mac-devpilot/design/jarvis-cyber-companion/02-configurable-avatar-and-voice-spec.md:326-329",
      "evidence": "本机公开 WKWebView.h:627-639 只承诺 underPageBackgroundColor 绘制页面背后颜色，未声明 drawsBackground。WebKit 的 WKWebViewPrivate.h:977 有 _drawsBackground。删除对非公开 KVC 行为的依赖，验透明网页、画布及窗口合成。不能保证单改颜色等效，也未证明必被公证拒绝。"
    },
    {
      "blue_id": "BL-014",
      "blue_severity": "medium",
      "verdict": "duplicate-of-BF-003",
      "severity": "medium",
      "location": "docs/mac-devpilot/design/jarvis-cyber-companion/01-jev-decision-engine.md:91 | apps/mac-devpilot/Apps/MacDevPilot/AlfredCommandCoordinator.swift:3734-3743 | apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/GatewayContracts.swift:153-162 | apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/GatewayContracts.swift:179-203",
      "evidence": "私有类型不能跨文件直接命名。注入 GatewayCredentialStoring，按 endpointDigest 独立取值，测试切区和退出清空。"
    },
    {
      "blue_id": "BL-015",
      "blue_severity": "medium",
      "verdict": "duplicate-of-BF-041",
      "severity": "medium",
      "location": "docs/mac-devpilot/design/jarvis-cyber-companion/01-jev-decision-engine.md:388 | docs/mac-devpilot/design/jarvis-cyber-companion/01-jev-decision-engine.md:775-779 | docs/mac-devpilot/design/jarvis-cyber-companion/03-memory-persona-spec.md:725 | docs/mac-devpilot/design/jarvis-cyber-companion/03-memory-persona-spec.md:764 | docs/mac-devpilot/design/jarvis-cyber-companion/05-ui-and-task-architecture.md:119",
      "evidence": "0.71 可通过 0.70 而过不了 0.72。20 min 是前置硬抑制，120 min 是本地回退窗口，允许分层，二者无需强制取同值。阈值、每日上限及缺 urgency 的处理应统一。"
    },
    {
      "blue_id": "BL-016",
      "blue_severity": "medium",
      "verdict": "valid",
      "severity": "low",
      "location": "docs/mac-devpilot/design/jarvis-cyber-companion/03-memory-persona-spec.md:145-154 | docs/mac-devpilot/design/jarvis-cyber-companion/02-configurable-avatar-and-voice-spec.md:178-182",
      "evidence": "两集合交集是 normal、whisper。内存 INSERT muted 被 CHECK 拒绝，仍不能假设渲染状态必直接持久化。定义静音播放与纯文字回合的映射，必要时分列输入模式与播放状态。"
    },
    {
      "blue_id": "BL-017",
      "blue_severity": "medium",
      "verdict": "duplicate-of-BF-040",
      "severity": "medium",
      "location": "docs/mac-devpilot/design/jarvis-cyber-companion/01-jev-decision-engine.md:539-549 | docs/mac-devpilot/design/jarvis-cyber-companion/02-configurable-avatar-and-voice-spec.md:97 | docs/mac-devpilot/design/jarvis-cyber-companion/02-configurable-avatar-and-voice-spec.md:169-176 | docs/mac-devpilot/design/jarvis-cyber-companion/03-memory-persona-spec.md:461-467 | docs/mac-devpilot/design/jarvis-cyber-companion/03-memory-persona-spec.md:509-515",
      "evidence": "gentle_nod 不等于 nodListen。区分用户情绪、助手表情、手势与资产动作 ID，增加穷尽映射和缺资源回退即可，无需让四套词表同名。"
    },
    {
      "blue_id": "BL-018",
      "blue_severity": "medium",
      "verdict": "valid",
      "severity": "medium",
      "location": "docs/mac-devpilot/design/jarvis-cyber-companion/01-jev-decision-engine.md:749-760 | docs/mac-devpilot/design/jarvis-cyber-companion/01-jev-decision-engine.md:776-777 | docs/mac-devpilot/design/jarvis-cyber-companion/02-configurable-avatar-and-voice-spec.md:284 | docs/mac-devpilot/design/jarvis-cyber-companion/03-memory-persona-spec.md:750-764",
      "evidence": "包 5 中 suppress 是合法结果。03 仅排除 defer，0.9 搭配 suppress 仍进入展示条件，02 也无此枚举。显式消费 suppress 为不展示且不播报，并映射 badge_only 等别名。包 2 部分并入 BF-040。"
    },
    {
      "blue_id": "BL-019",
      "blue_severity": "medium",
      "verdict": "duplicate-of-BF-017",
      "severity": "medium",
      "location": "docs/mac-devpilot/design/jarvis-cyber-companion/01-jev-decision-engine.md:642 | docs/mac-devpilot/design/jarvis-cyber-companion/03-memory-persona-spec.md:181-189 | docs/mac-devpilot/design/jarvis-cyber-companion/03-memory-persona-spec.md:675 | docs/mac-devpilot/design/jarvis-cyber-companion/04-connectors-egress-spec.md:74-81",
      "evidence": "web_search 可以建立 pending 提案，04 禁止自动晋升。建提案与自动写入须分别定义。SQLite CHECK 不能子查询候选行，跨表限制用事务关联校验或触发器。"
    },
    {
      "blue_id": "BL-020",
      "blue_severity": "medium",
      "verdict": "duplicate-of-BF-037",
      "severity": "medium",
      "location": "docs/mac-devpilot/design/jarvis-cyber-companion/05-ui-and-task-architecture.md:21 | docs/mac-devpilot/design/jarvis-cyber-companion/05-ui-and-task-architecture.md:44 | docs/mac-devpilot/design/jarvis-cyber-companion/05-ui-and-task-architecture.md:364 | apps/mac-devpilot/Apps/MacDevPilot/SettingsWindowController.swift:301 | apps/mac-devpilot/Apps/MacDevPilot/SettingsWindowController.swift:601-609 | apps/mac-devpilot/Apps/MacDevPilot/SettingsWindowController.swift:682 | apps/mac-devpilot/Apps/MacDevPilot/SettingsWindowController.swift:819-826 | .trellis/spec/mac-devpilot/native/ui-design-system.md:151",
      "evidence": "720−69−1−48=602pt，760 时也只有 642pt。应按完整窗口测 720×520、760、1159、1160pt 及 660pt 子页边界。密度与增强对比度是额外覆盖，不能从方案推断实测通过。"
    },
    {
      "blue_id": "BL-021",
      "blue_severity": "medium",
      "verdict": "invalid",
      "severity": null,
      "location": "docs/mac-devpilot/design/jarvis-cyber-companion/05-ui-and-task-architecture.md:289-292 | docs/mac-devpilot/design/jarvis-cyber-companion/05-ui-and-task-architecture.md:308-311 | docs/mac-devpilot/design/jarvis-cyber-companion/05-ui-and-task-architecture.md:339-340 | docs/mac-devpilot/design/jarvis-cyber-companion/01-jev-decision-engine.md:987",
      "evidence": "R3 需要人工接管。把 == 改成 >= 会令 R3 同时满足可点击和禁止提交两项。用穷尽 switch 表示互斥结果，跨文档冲突归 BF-034。"
    },
    {
      "blue_id": "BL-022",
      "blue_severity": "medium",
      "verdict": "valid",
      "severity": "medium",
      "location": "docs/mac-devpilot/design/jarvis-cyber-companion/02-configurable-avatar-and-voice-spec.md:125 | docs/mac-devpilot/design/jarvis-cyber-companion/02-configurable-avatar-and-voice-spec.md:260 | docs/mac-devpilot/design/jarvis-cyber-companion/02-configurable-avatar-and-voice-spec.md:329 | docs/mac-devpilot/design/jarvis-cyber-companion/PRD.md:190",
      "evidence": "崩溃发生在第 0、61、122 秒，每个滚动 60 秒窗口仅一次，规则允许无限重载。增加一次挂载周期的总重试预算、退避和稳定期重置。具体次数待定，与 BF-028 关闭期间迟到回调不同。"
    },
    {
      "blue_id": "BL-023",
      "blue_severity": "medium",
      "verdict": "valid",
      "severity": "medium",
      "location": "docs/mac-devpilot/design/jarvis-cyber-companion/04-connectors-egress-spec.md:205-216 | docs/mac-devpilot/design/jarvis-cyber-companion/04-connectors-egress-spec.md:323-327 | docs/mac-devpilot/design/jarvis-cyber-companion/01-jev-decision-engine.md:285-310 | apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/GatewayContracts.swift:399-409",
      "evidence": "Jev 的 envelope 为 nil 时可选比较不成立，已有拒绝语义。问题在 companion 其他路径可省略上下文，缺失与明确 clean 表达相同。为伴侣入口定义必填快照并测试缺失拒绝，保留旧客户端签名。无实际外发结论。"
    },
    {
      "blue_id": "BL-024",
      "blue_severity": "medium",
      "verdict": "duplicate-of-BF-004",
      "severity": "high",
      "location": "docs/mac-devpilot/design/jarvis-cyber-companion/01-jev-decision-engine.md:377 | docs/mac-devpilot/design/jarvis-cyber-companion/01-jev-decision-engine.md:992 | docs/mac-devpilot/design/jarvis-cyber-companion/04-connectors-egress-spec.md:322 | apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/GatewayContracts.swift:475-476 | apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/GatewayContracts.swift:494-517 | apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/GatewayContracts.swift:545-566",
      "evidence": "实例只有一个 flight，consume 后到 release 前仍忙。另一个实例只能隔离 LLM。四槽需同文件受控工厂、专用租约或有界实例池，沿用相同策略验证和逐槽释放。"
    },
    {
      "blue_id": "BL-025",
      "blue_severity": "medium",
      "verdict": "valid",
      "severity": "high",
      "location": "docs/mac-devpilot/design/jarvis-cyber-companion/PRD.md:69-72 | docs/mac-devpilot/design/jarvis-cyber-companion/PRD.md:84-85 | docs/mac-devpilot/design/jarvis-cyber-companion/PRD.md:178 | docs/mac-devpilot/design/jarvis-cyber-companion/PRD.md:188 | docs/mac-devpilot/design/jarvis-cyber-companion/03-memory-persona-spec.md:44 | docs/mac-devpilot/design/jarvis-cyber-companion/03-memory-persona-spec.md:99 | docs/mac-devpilot/design/jarvis-cyber-companion/05-ui-and-task-architecture.md:206-207",
      "evidence": "MVP-04 要交付 Swift 存储并执行 MEM-T01..10，图中唯一 Mem 却依赖 V1-01 才有的 Sidecar 与 UDS，无法按图独立验收 MVP。确定宿主 actor 为唯一连接所有者，给子进程传值。无需断言 Python 绝对不能桥接分词。"
    },
    {
      "blue_id": "BL-026",
      "blue_severity": "medium",
      "verdict": "valid",
      "severity": "medium",
      "location": "docs/mac-devpilot/design/jarvis-cyber-companion/PRD.md:37 | docs/mac-devpilot/design/jarvis-cyber-companion/02-configurable-avatar-and-voice-spec.md:299 | docs/mac-devpilot/design/jarvis-cyber-companion/03-memory-persona-spec.md:88 | docs/mac-devpilot/design/jarvis-cyber-companion/03-memory-persona-spec.md:284",
      "evidence": "官方 google/embeddinggemma-300m 修订 57c266a740f537b4dc058e1b0cda161fd15afa75 元数据 license=gemma，Gemma Terms §3.1–3.2 有分发及使用条件。按 D7 不能作为已核准随包权重。候选文字不构成已分发，外置模型另定准入。其余音频权重逐件核实。"
    },
    {
      "blue_id": "BL-027",
      "blue_severity": "medium",
      "verdict": "needs-decision",
      "severity": null,
      "location": "docs/mac-devpilot/design/jarvis-cyber-companion/04-connectors-egress-spec.md:180 | docs/mac-devpilot/design/jarvis-cyber-companion/PRD.md:197 | docs/mac-devpilot/design/jarvis-cyber-companion/audit-glm-gpt/rounds/02-round1-blue.md:353",
      "evidence": "gmail.readonly 为 restricted scope，公开客户端须评估验证要求。Google 的年度评估条件与第三方服务器是否可接触数据有关。纯本机同步不能直接推出每年 CASA 或限 100 人。先列数据流、发布对象和适用例外，再定是否启用 Gmail。"
    },
    {
      "blue_id": "BL-028",
      "blue_severity": "medium",
      "verdict": "valid",
      "severity": "medium",
      "location": "docs/mac-devpilot/design/jarvis-cyber-companion/03-memory-persona-spec.md:95-103 | docs/mac-devpilot/design/jarvis-cyber-companion/03-memory-persona-spec.md:131-142 | docs/mac-devpilot/design/jarvis-cyber-companion/03-memory-persona-spec.md:181-189 | docs/mac-devpilot/design/jarvis-cyber-companion/03-memory-persona-spec.md:282",
      "evidence": "内存库接受 4097 B 正文、81 个汉字共 243 B 摘要及未声明 origin。补字节限制和来源映射。200 chars 是可选 trigram 选材限制，可与 240 B 并存。FTS 同步归 BF-016，避免把隐式 rowid 当持久关联键。"
    },
    {
      "blue_id": "BL-029",
      "blue_severity": "medium",
      "verdict": "valid",
      "severity": "low",
      "location": "docs/mac-devpilot/design/jarvis-cyber-companion/03-memory-persona-spec.md:62 | docs/mac-devpilot/design/jarvis-cyber-companion/03-memory-persona-spec.md:282 | docs/mac-devpilot/design/jarvis-cyber-companion/03-memory-persona-spec.md:786 | docs/mac-devpilot/design/jarvis-cyber-companion/05-ui-and-task-architecture.md:80-83",
      "evidence": "补充介质与备份的承诺边界。查询清空、应用可控文件清理、系统快照分别验收。默认 VACUUM 也不能解决 BF-014 的 FTS 内部残留，应用备份与恢复归 BF-015。"
    },
    {
      "blue_id": "BL-030",
      "blue_severity": "medium",
      "verdict": "valid",
      "severity": "medium",
      "location": "docs/mac-devpilot/design/jarvis-cyber-companion/03-memory-persona-spec.md:221-225 | docs/mac-devpilot/design/jarvis-cyber-companion/03-memory-persona-spec.md:277 | docs/mac-devpilot/design/jarvis-cyber-companion/PRD.md:198",
      "evidence": "sqlite-vec v0.1.6 的 sqlite-vec.c:1946-1952,4705 明列分区列解析，v0.1.5 未见该语法。锁定验证过的具体版本并用原 DDL 做发布构建测试。03 已规定缺扩展时回退，缺的是门禁。分区不能代替查询过滤。"
    },
    {
      "blue_id": "BL-031",
      "blue_severity": "low",
      "verdict": "duplicate-of-BF-043",
      "severity": "medium",
      "location": "docs/mac-devpilot/design/jarvis-cyber-companion/01-jev-decision-engine.md:129-157 | docs/mac-devpilot/design/jarvis-cyber-companion/01-jev-decision-engine.md:178-193 | docs/mac-devpilot/design/jarvis-cyber-companion/01-jev-decision-engine.md:278-280 | docs/mac-devpilot/design/jarvis-cyber-companion/03-memory-persona-spec.md:594",
      "evidence": "01 已规定线格式，仍需自定义转换或独立 wire DTO。有关联标签的 case 合成键未必是 _0，外层 case 包裹本身已与 type 判别式不符。"
    },
    {
      "blue_id": "BL-032",
      "blue_severity": "low",
      "verdict": "duplicate-of-BF-048",
      "severity": "low",
      "location": "docs/mac-devpilot/design/jarvis-cyber-companion/PRD.md:3 | docs/mac-devpilot/design/jarvis-cyber-companion/PRD.md:23 | docs/mac-devpilot/design/jarvis-cyber-companion/PRD.md:219 | docs/mac-devpilot/design/jarvis-cyber-companion/06-critic-review.md:73 | docs/mac-devpilot/design/jarvis-cyber-companion/01-jev-decision-engine.md:91 | apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/GatewayContracts.swift:514-534 | apps/mac-devpilot/Apps/MacDevPilot/SettingsWindowController.swift:728-744",
      "evidence": "acquire 签名在 514，517 是 busy 检查。侧栏 ID 在 744，728 为闭括号，729 才是 padding。同步修订状态与引用。"
    },
    {
      "blue_id": "BL-033",
      "blue_severity": "low",
      "verdict": "valid",
      "severity": "low",
      "location": "docs/mac-devpilot/design/jarvis-cyber-companion/05-ui-and-task-architecture.md:90 | docs/mac-devpilot/design/jarvis-cyber-companion/05-ui-and-task-architecture.md:115 | docs/mac-devpilot/design/jarvis-cyber-companion/PRD.md:34 | docs/mac-devpilot/design/jarvis-cyber-companion/PRD.md:189 | docs/mac-devpilot/design/jarvis-cyber-companion/PRD.md:197 | docs/mac-devpilot/design/jarvis-cyber-companion/02-configurable-avatar-and-voice-spec.md:273 | docs/mac-devpilot/design/jarvis-cyber-companion/04-connectors-egress-spec.md:183",
      "evidence": "界面暴露 Qwen3-ASR、WhisperKit、Tavily，交付表未安排对应实现。按已安装提供方生成选项，补任务前不展示可用态。D4 规定默认后端，未禁止其他候选。"
    },
    {
      "blue_id": "BL-034",
      "blue_severity": "low",
      "verdict": "valid",
      "severity": "low",
      "location": "docs/mac-devpilot/design/jarvis-cyber-companion/02-configurable-avatar-and-voice-spec.md:18 | .trellis/spec/mac-devpilot/native/desktop-pet.md:29-30 | apps/mac-devpilot/Tests/NativePetHarness/NativePetHarness.swift:367-379 | apps/mac-devpilot/Tests/NativePetHarness/NativePetHarness.swift:391-405",
      "evidence": "规范列七项。harness 的六项少 AXIsProcessTrusted，且 PetMarketController 有 URLSession 特例。02 还列 WKWebView、AVCaptureDevice、宽泛 CGEvent。分别列规范、额外限制和实际检测集合。"
    },
    {
      "blue_id": "BL-035",
      "blue_severity": "low",
      "verdict": "invalid",
      "severity": null,
      "location": "docs/mac-devpilot/design/jarvis-cyber-companion/audit-glm-gpt/rounds/02-round1-blue.md:171 | docs/mac-devpilot/design/jarvis-cyber-companion/audit-glm-gpt/rounds/02-round1-blue.md:286 | apps/mac-devpilot/scripts/verify-pet-companion.py:79-105 | apps/mac-devpilot/Tests/NativePetHarness/NativePetHarness.swift:284-291 | apps/mac-devpilot/Tests/NativePetHarness/NativePetHarness.swift:377-405 | docs/mac-devpilot/design/jarvis-cyber-companion/05-ui-and-task-architecture.md:215",
      "evidence": "Python 把 root 交给 Swift。staticScan 递归扫包并枚举 App 顶层 Pet 前缀 Swift 文件，发现违规即失败。文件名决定扫描范围，脚本没有要求所有新文件必须叫 Companion。无需再加同一个 glob。"
    },
    {
      "blue_id": "BL-036",
      "blue_severity": "low",
      "verdict": "needs-decision",
      "severity": null,
      "location": "docs/mac-devpilot/design/jarvis-cyber-companion/05-ui-and-task-architecture.md:98 | docs/mac-devpilot/design/jarvis-cyber-companion/05-ui-and-task-architecture.md:274 | docs/mac-devpilot/design/jarvis-cyber-companion/05-ui-and-task-architecture.md:348 | docs/mac-devpilot/design/jarvis-cyber-companion/01-jev-decision-engine.md:922-923 | docs/mac-devpilot/design/jarvis-cyber-companion/03-memory-persona-spec.md:98 | docs/mac-devpilot/design/jarvis-cyber-companion/03-memory-persona-spec.md:137 | docs/mac-devpilot/design/jarvis-cyber-companion/03-memory-persona-spec.md:768",
      "evidence": "保存旁已有仅本次会话说明。Esc 默认值与作用域待决。无人值守上限 R0 已明确，R1 的排队或拒绝归 BF-034。Top-8 每次 1600 对 400–600、心跳 500 对 220 的样本口径需统一。两个摘要限制见 BL-028。"
    }
  ],
  "new_findings": [
    {
      "bug_id": "BF-R2-001",
      "severity": "medium",
      "score": 5,
      "category": "sqlite",
      "location": "docs/mac-devpilot/design/jarvis-cyber-companion/01-jev-decision-engine.md:688-691 | docs/mac-devpilot/design/jarvis-cyber-companion/01-jev-decision-engine.md:705-706 | docs/mac-devpilot/design/jarvis-cyber-companion/03-memory-persona-spec.md:93-97 | docs/mac-devpilot/design/jarvis-cyber-companion/03-memory-persona-spec.md:216-225 | docs/mac-devpilot/design/jarvis-cyber-companion/03-memory-persona-spec.md:238-249",
      "title": "包 4 的情景记忆落点 episodes 在迁移集中不存在",
      "description": "01 在通过阈值后指定写入 episodes，03 采用统一的 memory_items.layer 存储。",
      "evidence": "[实测基线] SQLite 3.51.0 内存执行 03:57–64、72–215、227–269。给 is_episodic_worthy=0.80，按目标执行 INSERT INTO episodes(id) VALUES ('synthetic') 得 no such table: episodes。跳过的 221–225 只建 memory_vec。",
      "suggested_fix": "改为通过 CompanionMemoryStore 新增 layer=episodic 的 memory_items，验证情景事件写入、FTS 同步及按日归档。"
    },
    {
      "bug_id": "BF-R2-002",
      "severity": "medium",
      "score": 5,
      "category": "consistency",
      "location": "docs/mac-devpilot/design/jarvis-cyber-companion/01-jev-decision-engine.md:704-709 | docs/mac-devpilot/design/jarvis-cyber-companion/03-memory-persona-spec.md:644-669",
      "title": "包 4 的淘汰与低置信回退没有确定先后顺序",
      "description": "01 指定低于 1.0 剔除，03 在置信度不足时保留本地排名。",
      "evidence": "[推导估算] 仅有一条候选，score=0.9、confidence=0.54、本地排名第一。先执行 01 得空集，先按 03 回退得到原候选。两者都满足各自文档，支持的候选集合却不同。",
      "suggested_fix": "固定次序为先验证置信度，低置信保留本地结果，高置信再应用剔除与融合。加 0.54/0.55 与 0.99/1.00 交叉样例并声明 RRF 的归一化范围。"
    },
    {
      "bug_id": "BF-R2-003",
      "severity": "medium",
      "score": 5,
      "category": "sqlite",
      "location": "docs/mac-devpilot/design/jarvis-cyber-companion/03-memory-persona-spec.md:48 | docs/mac-devpilot/design/jarvis-cyber-companion/03-memory-persona-spec.md:54-64 | docs/mac-devpilot/design/jarvis-cyber-companion/03-memory-persona-spec.md:275-281 | docs/mac-devpilot/design/jarvis-cyber-companion/03-memory-persona-spec.md:777",
      "title": "每次连接先切换 WAL 可能先于未来版本只读判定改写文件",
      "description": "每次打开强制设置 journal_mode，MEM-T01 又要求 version=99 时原库字节不变。",
      "evidence": "[推导估算] 未来库在 DELETE 日志模式关闭，头部偏移 18、19 为 1、1。旧版若按初始化顺序以读写连接成功切到 WAL，两字节变为 2、2。再发现 MAX(version)=99 时拒写已经太晚。依据 SQLite wal.html §3.3 及第 731 行附近。",
      "suggested_fix": "先只读预检版本和库身份，再在受控写连接上复核并初始化。为 DELETE 与 WAL 两种未来库分别断言未进入迁移且原字节不变。"
    },
    {
      "bug_id": "BF-R2-004",
      "severity": "medium",
      "score": 5,
      "category": "sqlite",
      "location": "docs/mac-devpilot/design/jarvis-cyber-companion/03-memory-persona-spec.md:61-63 | docs/mac-devpilot/design/jarvis-cyber-companion/03-memory-persona-spec.md:282 | docs/mac-devpilot/design/jarvis-cyber-companion/03-memory-persona-spec.md:786 | docs/mac-devpilot/design/jarvis-cyber-companion/audit-glm-gpt/rounds/02-round1-blue.md:112",
      "title": "执行 TRUNCATE 语句不等于已完成 WAL 截断",
      "description": "遗忘验收要求 WAL 已截断，流程既未检查返回行，也允许在最后一次 checkpoint 后再写库。",
      "evidence": "[推导估算] 读连接保留旧快照，写连接提交删除，TRUNCATE 等待超时可返回首列 1。即使先成功，随后 VACUUM 也可能再产生 WAL 帧。[实测基线] 内存对照 journal_mode=memory 返回 (0,-1,-1)，首列为 0 也不能用于证明磁盘清理。SQLite pragma.html:2370-2378。",
      "suggested_fix": "将最后一次 checkpoint 排在所有写入后，核对实际日志模式、busy 与帧计数。繁忙时返回清理待完成并重试，磁盘测试保留并释放长读快照验证两种结果。"
    },
    {
      "bug_id": "BF-R2-005",
      "severity": "medium",
      "score": 5,
      "category": "concurrency",
      "location": "docs/mac-devpilot/design/jarvis-cyber-companion/05-ui-and-task-architecture.md:121 | docs/mac-devpilot/design/jarvis-cyber-companion/05-ui-and-task-architecture.md:227-251 | docs/mac-devpilot/design/jarvis-cyber-companion/05-ui-and-task-architecture.md:253-266 | docs/mac-devpilot/design/jarvis-cyber-companion/05-ui-and-task-architecture.md:368 | docs/mac-devpilot/design/jarvis-cyber-companion/03-memory-persona-spec.md:25 | docs/mac-devpilot/design/jarvis-cyber-companion/03-memory-persona-spec.md:31-33",
      "title": "错失一次补跑缺少跨重启的计划实例记录",
      "description": "schedules.json 定义规则和冷却时间，未规定如何表示已消费的计划时刻与执行结果。",
      "evidence": "[推导估算] 周一 09:00 计划，09:05 唤醒补跑后退出，09:40 再启动。距原时间 40 分钟仍在 60 分钟窗口内，距执行已 35 分钟也超过 30 分钟冷却。若只读示例配置，两次启动无法判别该时刻是否已投递。",
      "suggested_fix": "按 jobID、规则修订与计划时间 UTC 持久记录领取和结果，定义中断恢复、夏令时重复时刻与投递去重规则。用虚拟时钟验证该例只投递一次。"
    },
    {
      "bug_id": "BF-R2-006",
      "severity": "medium",
      "score": 5,
      "category": "ui",
      "location": "docs/mac-devpilot/design/jarvis-cyber-companion/05-ui-and-task-architecture.md:58-62 | docs/mac-devpilot/design/jarvis-cyber-companion/05-ui-and-task-architecture.md:162 | docs/mac-devpilot/design/jarvis-cyber-companion/02-configurable-avatar-and-voice-spec.md:185-209 | apps/mac-devpilot/Packages/DevPilotPetKit/Sources/DevPilotPetCore/PetPreferences.swift:23-25 | apps/mac-devpilot/Packages/DevPilotPetKit/Sources/DevPilotPetCore/PetPreferences.swift:85-88",
      "title": "边缘自动隐藏开关在严格外观配置中没有存储字段",
      "description": "02 只有 snapToScreenEdge，05 却要求独立的 autoHideEdge。既有桌宠另存 autoHideAtEdge。",
      "evidence": "[推导估算] 用户希望保留吸附并关闭隐藏。仅写 snapToScreenEdge 无法表达这两个状态，直接向 v1 JSON 添加 autoHideEdge 又会被第 206 行的未知键规则拒绝。切到光团也不能假设桌宠偏好就是全局设置。",
      "suggested_fix": "指定全局与桌宠偏好的所有者。若全局生效则加入有默认值的独立字段及迁移，若仅限桌宠就限定 UI 范围。覆盖吸附开、隐藏关的重启往返。"
    },
    {
      "bug_id": "BF-R2-007",
      "severity": "low",
      "score": 1,
      "category": "consistency",
      "location": "docs/mac-devpilot/design/jarvis-cyber-companion/PRD.md:40 | docs/mac-devpilot/design/jarvis-cyber-companion/PRD.md:137 | docs/mac-devpilot/design/jarvis-cyber-companion/02-configurable-avatar-and-voice-spec.md:16 | docs/mac-devpilot/design/jarvis-cyber-companion/02-configurable-avatar-and-voice-spec.md:258 | docs/mac-devpilot/design/jarvis-cyber-companion/02-configurable-avatar-and-voice-spec.md:318 | docs/mac-devpilot/design/jarvis-cyber-companion/02-configurable-avatar-and-voice-spec.md:326 | docs/mac-devpilot/design/jarvis-cyber-companion/02-configurable-avatar-and-voice-spec.md:334",
      "title": "VRM 轻呼吸档与全形态空闲零帧验收不能同时通过",
      "description": "02 允许可见空闲时持续 15 FPS，但验收未限定档位。",
      "evidence": "[推导估算] 插电、窗口可见且未启用 Reduce Motion，选轻呼吸并静默超过 10 秒。随后一分钟目标约 15×60=900 帧，第 326 行却要求 rAF 停止。",
      "suggested_fix": "将可见空闲分节能和轻呼吸两行验收，隐藏、遮挡、Reduce Motion 一律 0 FPS。轻呼吸未决定前默认节能。"
    },
    {
      "bug_id": "BF-R2-008",
      "severity": "medium",
      "score": 5,
      "category": "architecture",
      "location": "docs/mac-devpilot/design/jarvis-cyber-companion/01-jev-decision-engine.md:263-275 | docs/mac-devpilot/design/jarvis-cyber-companion/01-jev-decision-engine.md:315-325 | docs/mac-devpilot/design/jarvis-cyber-companion/04-connectors-egress-spec.md:205-216 | docs/mac-devpilot/design/jarvis-cyber-companion/05-ui-and-task-architecture.md:206-207 | apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/GatewayContracts.swift:207-218",
      "title": "Core 暴露的结果与信封缺少 App 可用的直接构造入口",
      "description": "按 05 分层，App 负责客户端与本地回退，Core 定义 DTO。仅声明 public struct 和 public let 不导出逐成员初始化器。",
      "evidence": "[推导估算] 在 App 模块实现 decide，拿到 response 和 receipt 后调用 DecisionExecutionResult(response:receipt:)。按 01 所列声明只有 internal 逐成员初始化器。EgressEnvelope 同理。对照 GatewayEndpointEvidence 的显式 public init 和 Swift Book AccessControl.md:1018-1029。",
      "suggested_fix": "在 Core 提供校验后的 public 工厂或显式初始化器，亦可将构造方移入 Core。用不带 @testable 的独立客户端编译验证。"
    },
    {
      "bug_id": "BF-R2-009",
      "severity": "medium",
      "score": 5,
      "category": "architecture",
      "location": "docs/mac-devpilot/design/jarvis-cyber-companion/01-jev-decision-engine.md:939 | docs/mac-devpilot/design/jarvis-cyber-companion/01-jev-decision-engine.md:949-961 | docs/mac-devpilot/design/jarvis-cyber-companion/01-jev-decision-engine.md:965-966 | docs/mac-devpilot/design/jarvis-cyber-companion/02-configurable-avatar-and-voice-spec.md:287",
      "title": "并行准备本地规则仍让 System-2 启动等待 Jev",
      "description": "时序图的并行分支只有 Jev 和本地判断，LLM 生成排在 alt 结束后。仅规定超时并不能保证不增加首包等待。",
      "evidence": "[推导估算] 令 ASR 最终稿在 t=0 就绪，本地判断在 t=2 ms 完成，Jev 在 t=300 ms 超时。按图最早 t=300 才启动同一 LLM，相比 t=2 启动多等 298 ms。即使忽略连接建立该差值也存在。",
      "suggested_fix": "分别定义 ASR 预判提前量和最终稿之后允许的净等待，规定超预算时直接采用本地路径。保持云端下游等待完整授权，按虚拟时钟验证启动与首音两个时间点。"
    },
    {
      "bug_id": "BF-R2-010",
      "severity": "low",
      "score": 1,
      "category": "consistency",
      "location": "docs/mac-devpilot/design/jarvis-cyber-companion/05-ui-and-task-architecture.md:190 | docs/mac-devpilot/design/jarvis-cyber-companion/05-ui-and-task-architecture.md:206 | apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/GatewayTLSTransport.swift:3 | apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/GatewayTLSTransport.swift:23-26 | apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/LoopbackLocalGatewayTransport.swift:3",
      "title": "架构图将整个 DevPilotCore 描述为无网络",
      "description": "新增领域模型不直接联网与整个现有包完全没有网络实现是两种不同的验收范围。",
      "evidence": "[实测基线] 沿 05 的 SPM 节点对现有包检查 import Network，两个 transport 已有导入，GatewayTLSSender 还直接构造 NWConnection。即使不新增任何伴侣代码，整包无网络检查也无法通过。",
      "suggested_fix": "把图中限制标到新增纯领域文件，并把已有 transport 和宿主调用路径单列。"
    }
  ],
  "rebuttal_checks": [
    {
      "bug_id": "BF-001",
      "blue_verdict": "confirmed",
      "blue_confidence": "high",
      "original_severity": "high",
      "severity": "high",
      "assessment": "保留三层资源绑定，三项头只指调用方字典，TLS 序列化另补四项。"
    },
    {
      "bug_id": "BF-002",
      "blue_verdict": "confirmed",
      "blue_confidence": "high",
      "original_severity": "medium",
      "severity": "medium",
      "assessment": "保留 medium。丢头影响 429 冷却，不能据此判定所有成功请求不可用。GatewayHTTPReader.swift:47-59。"
    },
    {
      "bug_id": "BF-003",
      "blue_verdict": "confirmed",
      "blue_confidence": "high",
      "original_severity": "medium",
      "severity": "medium",
      "assessment": "切区会更换索引键。可用受控重新录入或分别配置，不推定凭据本身失效。"
    },
    {
      "bug_id": "BF-004",
      "blue_verdict": "confirmed",
      "blue_confidence": "high",
      "original_severity": "high",
      "severity": "high",
      "assessment": "独立实例不等于四槽。蓝方所列方案并非穷尽，有界池也能保留既有单槽语义。"
    },
    {
      "bug_id": "BF-005",
      "blue_verdict": "confirmed",
      "blue_confidence": "high",
      "original_severity": "high",
      "severity": "high",
      "assessment": "蓝方 Round 1 第 261 行已独立指出此点。04 裁决第 73 行的 Connection: close 来自 GatewayTLSTransport.swift:133。按 V2 功能验收。"
    },
    {
      "bug_id": "BF-006",
      "blue_verdict": "confirmed",
      "blue_confidence": "high",
      "original_severity": "medium",
      "severity": "medium",
      "assessment": "保留本机摘要限制。现行来源合并规则与阶段能力表不合。"
    },
    {
      "bug_id": "BF-007",
      "blue_verdict": "confirmed",
      "blue_confidence": "high",
      "original_severity": "medium",
      "severity": "medium",
      "assessment": "确认 raw-value 类型及 strict 与企业网关的冲突，剔除 BL-010 自动放行推断。"
    },
    {
      "bug_id": "BF-008",
      "blue_verdict": "confirmed",
      "blue_confidence": "high",
      "original_severity": "high",
      "severity": "high",
      "assessment": "48 KiB 仅阻断可选轨道 B，不需改动所有使用同一常量的凭据长度校验。"
    },
    {
      "bug_id": "BF-009",
      "blue_verdict": "confirmed",
      "blue_confidence": "high",
      "original_severity": "medium",
      "severity": "medium",
      "assessment": "限定为已经写出请求的失败。连接建立前超时也可能零发送，按阶段分别计数。"
    },
    {
      "bug_id": "BF-010",
      "blue_verdict": "confirmed",
      "blue_confidence": "high",
      "original_severity": "medium",
      "severity": "medium",
      "assessment": "全 L0 阶段重排不具备上云条件。心跳缺少合资格来源定义，单列字段准入。"
    },
    {
      "bug_id": "BF-011",
      "blue_verdict": "confirmed",
      "blue_confidence": "high",
      "original_severity": "medium",
      "severity": "medium",
      "assessment": "一次性确认与会话状态独立建模，取消后维持原状态。"
    },
    {
      "bug_id": "BF-012",
      "blue_verdict": "confirmed",
      "blue_confidence": "high",
      "original_severity": "high",
      "severity": "high",
      "assessment": "原文列出的操作次序在 v1 缺表。定义已安装迁移集合后再执行。"
    },
    {
      "bug_id": "BF-013",
      "blue_verdict": "confirmed",
      "blue_confidence": "high",
      "original_severity": "high",
      "severity": "high",
      "assessment": "按遗忘范围关联轮次与实体，仅清孤立实体，保留其他来源仍需引用的记录。"
    },
    {
      "bug_id": "BF-014",
      "blue_verdict": "confirmed",
      "blue_confidence": "high",
      "original_severity": "high",
      "severity": "high",
      "assessment": "保留表级 FTS5 验证。两块残留是夹具结果，门禁断言应为目标标记不可检出。"
    },
    {
      "bug_id": "BF-015",
      "blue_verdict": "confirmed",
      "blue_confidence": "medium",
      "original_severity": "medium",
      "severity": "medium",
      "assessment": "保留 medium。跨文件恢复是提交后异常中断的推演，未实测磁盘掉电。"
    },
    {
      "bug_id": "BF-016",
      "blue_verdict": "confirmed",
      "blue_confidence": "high",
      "original_severity": "medium",
      "severity": "medium",
      "assessment": "接受写入规格缺失的限定，维持 medium。无触发器本身无错，缺少同事务双写或等价路径会影响 MEM-T03。"
    },
    {
      "bug_id": "BF-017",
      "blue_verdict": "confirmed",
      "blue_confidence": "high",
      "original_severity": "medium",
      "severity": "medium",
      "assessment": "蓝方提出以关联行 CHECK 落实 trust_level 不可直接执行。内存 SQLite 对含子查询的 CHECK 返回 subqueries prohibited in CHECK constraints。"
    },
    {
      "bug_id": "BF-018",
      "blue_verdict": "confirmed",
      "blue_confidence": "high",
      "original_severity": "medium",
      "severity": "medium",
      "assessment": "保留双向 DB 编码。第 06 篇关闭记录不能替代数据库回读。"
    },
    {
      "bug_id": "BF-019",
      "blue_verdict": "confirmed",
      "blue_confidence": "high",
      "original_severity": "medium",
      "severity": "medium",
      "assessment": "维度与修订入键。3072 和 4096 B 的反例以 Float32 为前提。"
    },
    {
      "bug_id": "BF-020",
      "blue_verdict": "confirmed",
      "blue_confidence": "high",
      "original_severity": "medium",
      "severity": "medium",
      "assessment": "保留 medium。PRD:198 要求双时间，只有在明确缩减需求为有效时间历史后才按改名处理。"
    },
    {
      "bug_id": "BF-021",
      "blue_verdict": "confirmed",
      "blue_confidence": "high",
      "original_severity": "medium",
      "severity": "medium",
      "assessment": "磁盘目录观测只证实单链接条件不能普遍套给目录，不能推断所有文件系统都固定为子目录数加二。"
    },
    {
      "bug_id": "BF-022",
      "blue_verdict": "confirmed",
      "blue_confidence": "high",
      "original_severity": "high",
      "severity": "high",
      "assessment": "重算三对正文为 996+856、1031+967、981+866 B，均保留末尾 LF。蓝方每份多 12 B，恰等于开始围栏加 LF，单个 LF 解释不了 12 B。超限成立，整文件必抛错取决于投影规则。"
    },
    {
      "bug_id": "BF-023",
      "blue_verdict": "confirmed",
      "blue_confidence": "high",
      "original_severity": "high",
      "severity": "high",
      "assessment": "独立于 BF-008。单个字符串编码已达 16474 B，最终请求还要加字段。"
    },
    {
      "bug_id": "BF-024",
      "blue_verdict": "confirmed",
      "blue_confidence": "high",
      "original_severity": "medium",
      "severity": "medium",
      "assessment": "按整段计标签与 hash，若开销已超限则跳过。具体标签开销以实际值测量。"
    },
    {
      "bug_id": "BF-025",
      "blue_verdict": "confirmed",
      "blue_confidence": "medium",
      "original_severity": "medium",
      "severity": "low",
      "assessment": "接受 medium 下调为 low。没有 XML 解析消费方的证据，保留格式与往返检查。"
    },
    {
      "bug_id": "BF-026",
      "blue_verdict": "confirmed",
      "blue_confidence": "high",
      "original_severity": "high",
      "severity": "high",
      "assessment": "300 ms 约束即时停止，3 秒宽限属于异步回收。不要假定所有外部资源能同步完成清理。"
    },
    {
      "bug_id": "BF-027",
      "blue_verdict": "confirmed",
      "blue_confidence": "high",
      "original_severity": "high",
      "severity": "high",
      "assessment": "04:175 直接要求同步 shutdown，05:356 规定的是协调器。保留宿主同步取消和 actor 异步排空分层。"
    },
    {
      "bug_id": "BF-028",
      "blue_verdict": "confirmed",
      "blue_confidence": "medium",
      "original_severity": "medium",
      "severity": "medium",
      "assessment": "保留所有非终态关闭及代际验证，还应包括 IdleZeroFPS。"
    },
    {
      "bug_id": "BF-029",
      "blue_verdict": "confirmed",
      "blue_confidence": "medium",
      "original_severity": "medium",
      "severity": "medium",
      "assessment": "384 MiB 是六张 RGBA8 同驻的解码量，未证明每个模型必常驻这些纹理。"
    },
    {
      "bug_id": "BF-030",
      "blue_verdict": "confirmed",
      "blue_confidence": "high",
      "original_severity": "medium",
      "severity": "medium",
      "assessment": "两份 CSP 文本冲突成立，具体采用哪份取决于本地加载方式，需同时验证加载成功与外网计数。"
    },
    {
      "bug_id": "BF-031",
      "blue_verdict": "confirmed",
      "blue_confidence": "high",
      "original_severity": "medium",
      "severity": "medium",
      "assessment": "104 B 只对给定目录模板及 ASCII 字节长度成立，不能泛化为账户字符上限。"
    },
    {
      "bug_id": "BF-032",
      "blue_verdict": "confirmed",
      "blue_confidence": "medium",
      "original_severity": "medium",
      "severity": "medium",
      "assessment": "02:274 已有控制面 proc_pidinfo 代际检查。缺的是双通道共享启动结果与失败回收。"
    },
    {
      "bug_id": "BF-033",
      "blue_verdict": "confirmed",
      "blue_confidence": "high",
      "original_severity": "medium",
      "severity": "medium",
      "assessment": "保留代际消费缺口。蓝方第 297 行引错，await 在 05:287，01:287 仅为 bundle 字段，协议见 01:320-325。"
    },
    {
      "bug_id": "BF-034",
      "blue_verdict": "confirmed",
      "blue_confidence": "high",
      "original_severity": "medium",
      "severity": "medium",
      "assessment": "R1 无人值守不得自动执行，待定为排队或拒绝。R3 只人工接管。"
    },
    {
      "bug_id": "BF-035",
      "blue_verdict": "confirmed",
      "blue_confidence": "high",
      "original_severity": "medium",
      "severity": "medium",
      "assessment": "录制会暂停注册，影响 Carbon 入口，其他停止按钮仍可用。"
    },
    {
      "bug_id": "BF-036",
      "blue_verdict": "confirmed",
      "blue_confidence": "high",
      "original_severity": "medium",
      "severity": "medium",
      "assessment": "公开发布信号无法保证实时性，05:120 已披露精确锁屏限制，需落实 unknown 行为。"
    },
    {
      "bug_id": "BF-037",
      "blue_verdict": "confirmed",
      "blue_confidence": "high",
      "original_severity": "medium",
      "severity": "medium",
      "assessment": "720pt 是窗口内容下限。602pt 是扣减之后的上界，未做像素级 UI 验收。"
    },
    {
      "bug_id": "BF-038",
      "blue_verdict": "confirmed",
      "blue_confidence": "high",
      "original_severity": "medium",
      "severity": "medium",
      "assessment": "纠正四处无 default 的说法。SettingsWindowController.swift:781 的 switch 在 819 有 default。无 default 的是 364、833、1085，另验 nil builder。"
    },
    {
      "bug_id": "BF-039",
      "blue_verdict": "confirmed",
      "blue_confidence": "high",
      "original_severity": "medium",
      "severity": "medium",
      "assessment": "GlobalHotKeyRegistry.swift:184-186 有 default: false，不要求补分支。570-577 才是穷尽 switch，外部仍不能直接构造 fileprivate Owner。"
    },
    {
      "bug_id": "BF-040",
      "blue_verdict": "confirmed",
      "blue_confidence": "high",
      "original_severity": "medium",
      "severity": "medium",
      "assessment": "用户情绪与助手表达分开映射，无需改成同一枚举。包 5 suppress 单列 BL-018。"
    },
    {
      "bug_id": "BF-041",
      "blue_verdict": "confirmed",
      "blue_confidence": "high",
      "original_severity": "medium",
      "severity": "medium",
      "assessment": "0.70 与 0.72 需统一。前置抑制与本地回退可以采用不同时间窗。"
    },
    {
      "bug_id": "BF-042",
      "blue_verdict": "confirmed",
      "blue_confidence": "medium",
      "original_severity": "medium",
      "severity": "medium",
      "assessment": "流式复核只能限制尚未交付的部分，整稿模式另验。"
    },
    {
      "bug_id": "BF-043",
      "blue_verdict": "confirmed",
      "blue_confidence": "high",
      "original_severity": "medium",
      "severity": "medium",
      "assessment": "官方 api.md:333-336 的 usage 必填。Swift 合成与线格式差异成立，自定义 codec 可以满足设计。"
    },
    {
      "bug_id": "BF-044",
      "blue_verdict": "confirmed",
      "blue_confidence": "medium",
      "original_severity": "medium",
      "severity": "medium",
      "assessment": "复用 requestID 能去重，仍需计价区域、合并包和各包降级归属。"
    },
    {
      "bug_id": "BF-045",
      "blue_verdict": "confirmed",
      "blue_confidence": "high",
      "original_severity": "low",
      "severity": "low",
      "assessment": "原评分已经是 low，保持。按原单价 30 天 0.492723，31 天 0.5091471 美元。"
    },
    {
      "bug_id": "BF-046",
      "blue_verdict": "confirmed",
      "blue_confidence": "high",
      "original_severity": "medium",
      "severity": "medium",
      "assessment": "按权重逐件记录许可。D7 是项目准入策略，LICENSE:552-561 不能解读为全面禁止 AGPL。"
    },
    {
      "bug_id": "BF-047",
      "blue_verdict": "confirmed",
      "blue_confidence": "high",
      "original_severity": "medium",
      "severity": "medium",
      "assessment": "build-app.sh:23-32 支持 developer-id，但仅做本地验证。保留 smoke 的路径参数及 EXP-01 单独验收。"
    },
    {
      "bug_id": "BF-048",
      "blue_verdict": "confirmed",
      "blue_confidence": "high",
      "original_severity": "low",
      "severity": "low",
      "assessment": "SettingsWindowController.swift:728 是闭括号，729 才是 padding，744 是真实 ID。"
    },
    {
      "bug_id": "BF-049",
      "blue_verdict": "confirmed",
      "blue_confidence": "high",
      "original_severity": "low",
      "severity": "low",
      "assessment": "维持 low。按产品阶段拆出迁移与验收矩阵。"
    },
    {
      "bug_id": "BF-050",
      "blue_verdict": "confirmed",
      "blue_confidence": "high",
      "original_severity": "medium",
      "severity": "medium",
      "assessment": "04:350 已有跨回合多目的地场景。缺口集中在 MEM-T06 的观察点与派生任务会话继承。"
    },
    {
      "bug_id": "BF-051",
      "blue_verdict": "confirmed",
      "blue_confidence": "high",
      "original_severity": "medium",
      "severity": "medium",
      "assessment": "USER.md 不属于 personaContract。单独签发摘要与混合前缀应分开列规则。"
    },
    {
      "bug_id": "BF-052",
      "blue_verdict": "confirmed",
      "blue_confidence": "high",
      "original_severity": "medium",
      "severity": "medium",
      "assessment": "保留 PanelRouter.route 与 bareCommandPrefix 双入口，关闭功能时回归既有剪贴板分派。"
    }
  ],
  "convergence_summary": {
    "blue_total": 36,
    "blue_by_verdict": {
      "duplicate": 13,
      "needs-decision": 5,
      "valid": 15,
      "invalid": 3
    },
    "blue_valid_by_severity": {
      "medium": 10,
      "low": 4,
      "high": 1
    },
    "shared_high": [
      {
        "red": "BF-001",
        "blue": "BL-001"
      },
      {
        "red": "BF-004",
        "blue": "BL-024"
      },
      {
        "red": "BF-005",
        "blue": "02-round1-blue.md:261"
      },
      {
        "red": "BF-008",
        "blue": "BL-004"
      }
    ],
    "both_originally_high": [
      "BF-001",
      "BF-008"
    ],
    "blue_additions": [
      "BL-005",
      "BL-006",
      "BL-012",
      "BL-013",
      "BL-018",
      "BL-022",
      "BL-023",
      "BL-025",
      "BL-026",
      "BL-028",
      "BL-030"
    ],
    "needs_decision": [
      "BL-002",
      "BL-007",
      "BL-008",
      "BL-027",
      "BL-036"
    ],
    "rebuttals_checked": 52,
    "red_severity_changes": [
      {
        "bug_id": "BF-025",
        "from": "medium",
        "to": "low"
      }
    ],
    "red_recommended_by_severity": {
      "high": 11,
      "medium": 37,
      "low": 4
    },
    "red_recommended_score": 299,
    "new_total": 10,
    "new_score": 42,
    "new_by_severity": {
      "high": 0,
      "medium": 8,
      "low": 2
    },
    "new_by_category": {
      "sqlite": 3,
      "consistency": 3,
      "concurrency": 1,
      "ui": 1,
      "architecture": 2
    }
  }
}
```
