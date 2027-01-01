# Pattern 11 · Round 1 红方独立盲审

**建议修订后复审。** 共 52 项，303 分，其中 high 11 项、medium 38 项、low 3 项。建议先处理 Jev 的端到端传输、MVP 遗忘事务与默认人设预算，再拆分急停响应和后台资源回收的验收时钟。评分针对设计可实现性，不代表已发生的线上事故。

- **[实测基线]** 仓库 `68a5c79ec6ca929459f9740087ecec3096e54c43`，PRD 与 01–06 七份 SHA-256 均匹配冻结快照。仅核对公开接口、仓库代码和隔离的合成数据，未读取另一方报告。位置均相对仓库根目录。
- **[实测基线]** Python `sqlite3` 3.51.0 使用 `:memory:`，按 03 第 57–64、72–215 行建库，再单独执行 227–269 行。v1、FTS5、trigram、缓存及图表 DDL 可执行，外键开启，直接写入 email 提案会被 CHECK 拒绝。未安装 vec0，建表返回 `no such module: vec0`，不判定 TEXT PARTITION KEY 语法错误。内存库 journal_mode 为 memory，未实测磁盘 WAL、恢复或擦除。
- **[推导估算]** 轨道 A 六槽合计 7892 B，余 7980 B，01 的三组 30 天账单算术成立。05 的分段控件、批量勾选、18pt 卡片、字号令牌、侧栏 ID 与宿主边距方案未见直接冲突。按 05:29 的 muted 徽章、12% 填充与纯色 window 背景在 sRGB 合成，夜航、晴空、松林、暮紫约为 5.60、4.96、5.78、5.64 比 1，仅为该组颜色的计算值。
- **验证边界** 仅静态核对 Swift 接口和 harness 列表。只读沙箱禁止生成 SwiftShims 模块缓存，Swift 6 类型检查未完成。未构建应用、启动服务、请求云端推理或执行真机 UI、TCC、UDS、WebKit、AX 测试。并发时序为规格反例。未做漏洞挖掘或绕过验证。外部核对依据为 TypeSafe 官方 API 定义及 Microsoft 在 Hugging Face 的固定修订模型卡，具体位置见 BF-043、BF-046。

```json
{
  "findings": [
    {
      "bug_id": "BF-001",
      "severity": "high",
      "score": 10,
      "category": "architecture",
      "location": "docs/mac-devpilot/design/jarvis-cyber-companion/04-connectors-egress-spec.md:320-327 | docs/mac-devpilot/design/jarvis-cyber-companion/01-jev-decision-engine.md:42 | apps/mac-devpilot/Apps/MacDevPilot/AlfredCommandCoordinator.swift:3696 | apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/GatewayTransport.swift:153-163 | apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/GatewayTLSTransport.swift:108-129",
      "title": "Jev 通过新增 Gate 规则后仍无法复用现有 TLS 发送链",
      "description": "Delta 只扩展 acquire，真实传输还会独立验证两次资源路径。",
      "evidence": "两区任取一个合法 /v1 基址，POST 非空 JSON 到 /systemone。PeerBoundGatewayTransport 把 POST 映射成 /chat/completions，比较失败抛 endpointNotBound。GatewayTLSTarget 同样固定资源，且 POST 要求恰好三个头，01 表列出的两项还缺 Accept。",
      "suggested_fix": "把端点模式贯穿请求、peer transport 和 TLS target，共用精确资源表。用两区正例离线构造 wireBytes，验证 Accept、Content-Type、Authorization 和路径。"
    },
    {
      "bug_id": "BF-002",
      "severity": "medium",
      "score": 5,
      "category": "architecture",
      "location": "docs/mac-devpilot/design/jarvis-cyber-companion/01-jev-decision-engine.md:363 | docs/mac-devpilot/design/jarvis-cyber-companion/01-jev-decision-engine.md:989 | apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/GatewayTLSTransport.swift:53 | apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/GatewayHTTPReader.swift:47-59",
      "title": "真实 429 响应丢失熔断器所需的 Retry-After",
      "description": "直接注入带响应头的 Mock 会掩盖真实解析行为。",
      "evidence": "合成 429 带 Retry-After 为 120 秒。reader 的字段表没有该键，非 2xx 又只返回 statusCode。上层只能看见 429，按起步冷却 30 秒计算会提前 90 秒探测。",
      "suggested_fix": "在错误响应中单独保留并验证 Retry-After，保留丢弃正文的行为。用原始 HTTP 响应和虚拟时钟测冷却下界。"
    },
    {
      "bug_id": "BF-003",
      "severity": "medium",
      "score": 5,
      "category": "architecture",
      "location": "docs/mac-devpilot/design/jarvis-cyber-companion/01-jev-decision-engine.md:91 | docs/mac-devpilot/design/jarvis-cyber-companion/05-ui-and-task-architecture.md:207 | apps/mac-devpilot/Apps/MacDevPilot/AlfredCommandCoordinator.swift:123 | apps/mac-devpilot/Apps/MacDevPilot/AlfredCommandCoordinator.swift:3734-3743 | apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/GatewayContracts.swift:153-162 | apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/GatewayContracts.swift:179-203",
      "title": "Jev 客户端不能直接复用私有 SessionGatewayCredentials",
      "description": "SessionGatewayCredentials 为另一个文件的 private @MainActor 类，实例也为 private。",
      "evidence": "在 CompanionDecisionClient.swift 直接构造该类型超出可见域。另有 GatewayCredentialKey 按 baseURL 摘要区分区域，同一引用切换全球与美国节点得到不同键。",
      "suggested_fix": "注入公开 GatewayCredentialStoring，以独立 InMemoryGatewayCredentialStore 实现会话存储，明确切区重新录入及清除行为。"
    },
    {
      "bug_id": "BF-004",
      "severity": "high",
      "score": 10,
      "category": "architecture",
      "location": "docs/mac-devpilot/design/jarvis-cyber-companion/01-jev-decision-engine.md:377 | docs/mac-devpilot/design/jarvis-cyber-companion/01-jev-decision-engine.md:992 | docs/mac-devpilot/design/jarvis-cyber-companion/04-connectors-egress-spec.md:322 | apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/GatewayContracts.swift:475-476 | apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/GatewayContracts.swift:494-517 | apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/GatewayContracts.swift:541-566",
      "title": "独立实例只能隔离 LLM，无法单独实现 Jev 四路并发",
      "description": "01 要求第 5 个 Jev 请求才 busy，但 EgressGate 是具体 actor，内部仅一个 Flight。",
      "evidence": "J1 acquire 后 consume 只清 originalBody，未 release 时 J2 即得到 busy。另文件仿写协议实现也不能直接构造 fileprivate 的 EgressLease 与 GatewayRequestApproval。",
      "suggested_fix": "明确采用四个现有单槽 actor 组成的池并绑定槽与 lease，或在原文件内实现多槽状态。以屏障保持前四个请求同时在途，再断言第五个降级和逐槽归还。"
    },
    {
      "bug_id": "BF-005",
      "severity": "high",
      "score": 10,
      "category": "architecture",
      "location": "docs/mac-devpilot/design/jarvis-cyber-companion/04-connectors-egress-spec.md:183 | docs/mac-devpilot/design/jarvis-cyber-companion/04-connectors-egress-spec.md:189-202 | docs/mac-devpilot/design/jarvis-cyber-companion/04-connectors-egress-spec.md:320-325 | docs/mac-devpilot/design/jarvis-cyber-companion/PRD.md:197 | apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/GatewayContracts.swift:391-395 | apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/GatewayContracts.swift:526-534",
      "title": "Web Search 缺少可用的统一网关操作",
      "description": "04 强制所有目的地走 Gate，操作模式仅定义 OpenAI 和 Jev，V2 新增项也没有搜索操作。",
      "evidence": "用户在干净会话启用 /web 查询公开天气。现有 GET 只能是空体 /models，POST 只能是 /chat/completions 或 Jev /systemone，无法表达搜索请求。相同缺口也影响云端 TTS。",
      "suggested_fix": "为每个实际启用的服务定义独立的操作、地址、请求头及响应契约，未完成适配的选项保持关闭。增加每种服务一次正常调用的离线验收。"
    },
    {
      "bug_id": "BF-006",
      "severity": "medium",
      "score": 5,
      "category": "consistency",
      "location": "docs/mac-devpilot/design/jarvis-cyber-companion/04-connectors-egress-spec.md:309 | docs/mac-devpilot/design/jarvis-cyber-companion/04-connectors-egress-spec.md:327 | docs/mac-devpilot/design/jarvis-cyber-companion/04-connectors-egress-spec.md:337-340 | apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/GatewayContracts.swift:407-409 | apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/GatewayContracts.swift:522-524 | apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/OpenAICompatibleGateway.swift:249-258",
      "title": "搜索结果标注可云端汇总，但所有阶段的允许集合都不包含它",
      "description": "网关会合并每条消息的来源，L2 分类本身不能使结果具备云端资格。",
      "evidence": "公开问题加一条 .webSearchResult 后来源集合含两项，既不等于 [.userLiteral]，也不等于 V2 三个单元素集合中的任何一个。连接校验和 acquire 都将拒绝。",
      "suggested_fix": "把当前矩阵收敛为搜索结果仅本机综合，UI 明示限制。另列 V2 的组合来源决策，保留现行拒绝行为。"
    },
    {
      "bug_id": "BF-007",
      "severity": "medium",
      "score": 5,
      "category": "architecture",
      "location": "docs/mac-devpilot/design/jarvis-cyber-companion/PRD.md:158 | docs/mac-devpilot/design/jarvis-cyber-companion/04-connectors-egress-spec.md:307-310 | docs/mac-devpilot/design/jarvis-cyber-companion/04-connectors-egress-spec.md:337-340 | apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/WorkflowContracts.swift:136-160 | apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/GatewayContracts.swift:410-414 | apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/GatewayContracts.swift:522-524",
      "title": "V2 的来源类型和策略变更清单与现有 Swift 定义不兼容",
      "description": "ActionOrigin 在 WorkflowContracts.swift，带 String 原始值，SensitiveClass 只有 standard 和 strict。",
      "evidence": "追加带 sourceDigest 的关联值 case 无法保留该原始值声明，.redacted 也不存在。即便只调整 validate 的第一处分支，acquire 仍拒绝非字面值。WeCom 的 strict 校验也仍只接受本机。",
      "suggested_fix": "保留原始值枚举并将证明字段置于独立 DTO。明确 V2 各层共同使用的决策表及持久化迁移，暂时删除不可达的 WeCom 远端承诺。"
    },
    {
      "bug_id": "BF-008",
      "severity": "high",
      "score": 10,
      "category": "architecture",
      "location": "docs/mac-devpilot/design/jarvis-cyber-companion/03-memory-persona-spec.md:335-351 | docs/mac-devpilot/design/jarvis-cyber-companion/04-connectors-egress-spec.md:341 | apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/OpenAICompatibleGateway.swift:11-16 | apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/GatewayContracts.swift:525 | apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/LoopbackLocalGatewayTransport.swift:128-135 | .trellis/spec/mac-devpilot/native/local-llm-and-organizer.md:83-86",
      "title": "48 KiB 本机轨道在现有消息和传输链上不可达",
      "description": "独立 validateCompanionLocalInput 仅覆盖入口，后续仍有三处 16 KiB 限制。",
      "evidence": "单条 20 KiB 在 OpenAIChatMessage 初始化时报 requestTooLarge。改成两条 10 KiB 后序列化体仍大于 16 KiB，acquire 和 loopback 都有同一硬限。",
      "suggested_fix": "先保留 16 KiB 的端到端声明。确需扩容时为本机轨道单独设计消息、审批与传输预算，用 20 KiB 单条和多条分别回归。"
    },
    {
      "bug_id": "BF-009",
      "severity": "medium",
      "score": 5,
      "category": "privacy",
      "location": "docs/mac-devpilot/design/jarvis-cyber-companion/PRD.md:39 | docs/mac-devpilot/design/jarvis-cyber-companion/01-jev-decision-engine.md:355-358 | docs/mac-devpilot/design/jarvis-cyber-companion/03-memory-persona-spec.md:595-599 | docs/mac-devpilot/design/jarvis-cyber-companion/04-connectors-egress-spec.md:224-229 | docs/mac-devpilot/design/jarvis-cyber-companion/05-ui-and-task-architecture.md:296-300",
      "title": "将响应失败也计入零字节承诺，验收无法成立",
      "description": "请求之前可以拒绝发送，发送之后无法保证此前计数为零。",
      "evidence": "正常请求已写完，服务端 800 ms 后返回，而客户端 300 ms 超时。首个请求的字节数已大于零。收到 HTTP 429 或 5xx 同样不能证明零发送。",
      "suggested_fix": "分开记录发送前拒绝、已发送后降级和熔断期跳过。发送前拒绝与熔断期跳过断言零发送，已发送的失败断言零重试并回退。"
    },
    {
      "bug_id": "BF-010",
      "severity": "medium",
      "score": 5,
      "category": "privacy",
      "location": "docs/mac-devpilot/design/jarvis-cyber-companion/PRD.md:32 | docs/mac-devpilot/design/jarvis-cyber-companion/01-jev-decision-engine.md:399 | docs/mac-devpilot/design/jarvis-cyber-companion/01-jev-decision-engine.md:641-645 | docs/mac-devpilot/design/jarvis-cyber-companion/01-jev-decision-engine.md:914-923 | docs/mac-devpilot/design/jarvis-cyber-companion/03-memory-persona-spec.md:725-740 | docs/mac-devpilot/design/jarvis-cyber-companion/04-connectors-egress-spec.md:225-227",
      "title": "MVP/V1 的云端重排及心跳预算缺少合资格输入",
      "description": "所有个人记忆锁为 L0，决策要求精确的用户字面来源，主动心跳示例仅由派生状态组成。",
      "evidence": "一个非空个人记忆批次按 01 必须整体走本机，故每日 25 次合资格重排与 MVP/V1 的 0 次不符。无用户文本的心跳也没有可对应的 userLiteral 字段。",
      "suggested_fix": "MVP/V1 明定两类输入本地处理，费用按阶段拆分。后期仅在有明确来源定义与独立评审时启用对应云端功能。"
    },
    {
      "bug_id": "BF-011",
      "severity": "medium",
      "score": 5,
      "category": "consistency",
      "location": "docs/mac-devpilot/design/jarvis-cyber-companion/04-connectors-egress-spec.md:238-244 | docs/mac-devpilot/design/jarvis-cyber-companion/04-connectors-egress-spec.md:255-277 | docs/mac-devpilot/design/jarvis-cyber-companion/PRD.md:32",
      "title": "单次确认状态结束后把原本干净的会话改为污染状态",
      "description": "状态图同时允许 Clean 和 TaintedL0 进入 OneShotOverride，退出却只有 TaintedL0。",
      "evidence": "从 Clean 进入预览后用户取消，全程没有读取 L0。按图下一轮处于 TaintedL0，按 actor 未调用 markTainted 时仍为 false。",
      "suggested_fix": "将会话污点与一次性确认分别建模，结束或取消只销毁确认记录。覆盖两种初始状态，MVP/V1 不启用例外。"
    },
    {
      "bug_id": "BF-012",
      "severity": "high",
      "score": 10,
      "category": "sqlite",
      "location": "docs/mac-devpilot/design/jarvis-cyber-companion/03-memory-persona-spec.md:216-227 | docs/mac-devpilot/design/jarvis-cyber-companion/03-memory-persona-spec.md:237-249 | docs/mac-devpilot/design/jarvis-cyber-companion/03-memory-persona-spec.md:276-282 | docs/mac-devpilot/design/jarvis-cyber-companion/PRD.md:178",
      "title": "MVP 和纯 FTS5 降级模式无法执行指定的遗忘事务",
      "description": "遗忘清单无条件使用 v2、v3 才存在的表。",
      "evidence": "[实测基线] 内存库只执行 v1 后，首句 DELETE FROM memory_vec 返回 no such table: memory_vec。embedding_cache 与 relations 也不存在。仅安装 v2 仍缺 relations。",
      "suggested_fix": "按已安装的迁移和能力构建事务，必要表缺失报损坏，可选表未安装才跳过。分别测 v1、v2、缺扩展、完整 v3。"
    },
    {
      "bug_id": "BF-013",
      "severity": "high",
      "score": 10,
      "category": "privacy",
      "location": "docs/mac-devpilot/design/jarvis-cyber-companion/03-memory-persona-spec.md:144-159 | docs/mac-devpilot/design/jarvis-cyber-companion/03-memory-persona-spec.md:240-262 | docs/mac-devpilot/design/jarvis-cyber-companion/03-memory-persona-spec.md:282 | docs/mac-devpilot/design/jarvis-cyber-companion/03-memory-persona-spec.md:786",
      "title": "遗忘后仍保留可供夜间整理的对话原文和实体名称",
      "description": "删除 memory_items 会级联到引用它的 relations，不会反向触发 entities 删除。turn_events 与记忆主表也没有外键。",
      "evidence": "[实测基线] 合成一轮未整理对话、一个实体和一条关联，删除其唯一来源记忆后，relations 为 0 行，entities 和 turn_events 各剩 1 行。即使额外勾选清除磁盘残留，文档也未覆盖这两表。",
      "suggested_fix": "记录记忆到轮次和实体的来源关系。遗忘事务按范围删除或编辑原文、清除孤立实体并使旧整理结果失效，验收需覆盖下一次 Reflection。"
    },
    {
      "bug_id": "BF-014",
      "severity": "high",
      "score": 10,
      "category": "privacy",
      "location": "docs/mac-devpilot/design/jarvis-cyber-companion/03-memory-persona-spec.md:62 | docs/mac-devpilot/design/jarvis-cyber-companion/03-memory-persona-spec.md:130-142 | docs/mac-devpilot/design/jarvis-cyber-companion/03-memory-persona-spec.md:282 | docs/mac-devpilot/design/jarvis-cyber-companion/03-memory-persona-spec.md:786",
      "title": "FTS5 查询零命中不能证明已清除索引字节",
      "description": "PRAGMA secure_delete 和 FTS5 的 secure-delete 是不同设置，验收只检查可查询性。",
      "evidence": "[实测基线] SQLite 3.51.0 按 v1 在内存建库，提交单词 markerforsynthetictest 后另事务删行，再 VACUUM。MATCH 结果为 0，memory_fts_data 仍有 2 个 block 含该合成词。建表后启用 FTS5 secure-delete 的对照组为 0。",
      "suggested_fix": "探测版本兼容性后对两张 FTS 表启用表级 secure-delete，旧版定义重建策略。加入合成标记残留检查并单独验证 WAL，不承诺底层介质擦除。"
    },
    {
      "bug_id": "BF-015",
      "severity": "medium",
      "score": 5,
      "category": "privacy",
      "location": "docs/mac-devpilot/design/jarvis-cyber-companion/03-memory-persona-spec.md:35 | docs/mac-devpilot/design/jarvis-cyber-companion/03-memory-persona-spec.md:280-282 | docs/mac-devpilot/design/jarvis-cyber-companion/03-memory-persona-spec.md:786 | docs/mac-devpilot/design/jarvis-cyber-companion/05-ui-and-task-architecture.md:80-83",
      "title": "“彻底遗忘”跨文件操作缺少崩溃恢复步骤",
      "description": "数据库提交后才按可选项清理备份、Markdown 和 Working Memory，验收却要求后两者无条件清空。",
      "evidence": "[推导估算] 主库已提交并写审计，进程在移除 MEMORY.md 前退出。重启后 Slot 4 再读取同一条目，主库已没有原记录可用于定位。",
      "suggested_fix": "提交前持久化不含正文的清理清单及稳定标识，启动先完成未结清理再开放检索。全部步骤完成后才标记成功，分开定义备份选项。"
    },
    {
      "bug_id": "BF-016",
      "severity": "medium",
      "score": 5,
      "category": "sqlite",
      "location": "docs/mac-devpilot/design/jarvis-cyber-companion/03-memory-persona-spec.md:93-142 | docs/mac-devpilot/design/jarvis-cyber-companion/03-memory-persona-spec.md:202-215 | docs/mac-devpilot/design/jarvis-cyber-companion/03-memory-persona-spec.md:779",
      "title": "主表写入不会自动更新两张独立的 FTS5 表",
      "description": "两个虚表独立存储，DDL 没有同步触发器，也没有定义应用侧增改归档的同步事务。",
      "evidence": "[实测基线] v1 插入合法 memory_items，tokens_fts 为 syntheticmarker，memory_fts MATCH 同词返回 0 行。索引声明不会填充 FTS 表。",
      "suggested_fix": "规定同事务的双写或配套触发器，维护稳定 rowid 映射，提供存量重建及更新、归档、删除一致性测试。"
    },
    {
      "bug_id": "BF-017",
      "severity": "medium",
      "score": 5,
      "category": "sqlite",
      "location": "docs/mac-devpilot/design/jarvis-cyber-companion/03-memory-persona-spec.md:103-113 | docs/mac-devpilot/design/jarvis-cyber-companion/03-memory-persona-spec.md:178-189 | docs/mac-devpilot/design/jarvis-cyber-companion/03-memory-persona-spec.md:675 | docs/mac-devpilot/design/jarvis-cyber-companion/04-connectors-egress-spec.md:74-81 | docs/mac-devpilot/design/jarvis-cyber-companion/04-connectors-egress-spec.md:357",
      "title": "网页来源与 trust_level 在三个晋升判定中没有统一语义",
      "description": "04 对网页和不可信本地内容禁止自动晋升。03 的前置条件与 CHECK 只比较四个来源字符串，未表达两类不同字段。",
      "evidence": "[实测基线] 同一合成网页记录的 source_kind 为 web_search，trust_level 为 untrusted_external。04 计算 false，03 的来源前置条件不排除此项，SQLite 接受该行。直接使用 email 则 CHECK 正常拒绝。该差异不证明自动写入已发生。",
      "suggested_fix": "区分“允许待审提案”和“允许自动晋升”，共享来源与信任度判定表。需要数据库保证的约束用关联候选行的校验实现，覆盖不同 trust_level。"
    },
    {
      "bug_id": "BF-018",
      "severity": "medium",
      "score": 5,
      "category": "sqlite",
      "location": "docs/mac-devpilot/design/jarvis-cyber-companion/01-jev-decision-engine.md:229-233 | docs/mac-devpilot/design/jarvis-cyber-companion/03-memory-persona-spec.md:103-110 | docs/mac-devpilot/design/jarvis-cyber-companion/03-memory-persona-spec.md:183 | docs/mac-devpilot/design/jarvis-cyber-companion/03-memory-persona-spec.md:603 | docs/mac-devpilot/design/jarvis-cyber-companion/04-connectors-egress-spec.md:21-28 | docs/mac-devpilot/design/jarvis-cyber-companion/06-critic-review.md:77",
      "title": "Swift rawValue 与 SQLite CHECK 仍有多组不匹配",
      "description": "CR-011 修正了部分 SQL 拼写，未提供从现有枚举到列值的完整映射。",
      "evidence": "[实测基线] 用 localFiles 或 webSearch 写 source_kind 都被 CHECK 拒绝，改为 local_files 和 web_search 成功。localRule 写入 decision_engine 失败，local_rule 成功。",
      "suggested_fix": "保留 DTO 线格式，定义专用双向存储转换。遍历全部来源和引擎值执行实际 INSERT 与回读测试。"
    },
    {
      "bug_id": "BF-019",
      "severity": "medium",
      "score": 5,
      "category": "sqlite",
      "location": "docs/mac-devpilot/design/jarvis-cyber-companion/03-memory-persona-spec.md:88-89 | docs/mac-devpilot/design/jarvis-cyber-companion/03-memory-persona-spec.md:219-233 | docs/mac-devpilot/design/jarvis-cyber-companion/03-memory-persona-spec.md:284",
      "title": "同一 Embedding 模型改变维度后旧缓存仍能命中",
      "description": "索引会重建，embedding_cache 的主键却只有文本摘要和 model_id。",
      "evidence": "[推导估算] 相同文本和同一个支持 MRL 的模型从 768 切至 1024 维，键不变。Float32 旧向量为 3072 B，新表要求 4096 B。仅重建 memory_vec 不能使缓存失效。",
      "suggested_fix": "把维度、表示格式及模型修订纳入缓存键，变更配置时更新代际并在写入前核验 blob 长度。"
    },
    {
      "bug_id": "BF-020",
      "severity": "medium",
      "score": 5,
      "category": "sqlite",
      "location": "docs/mac-devpilot/design/jarvis-cyber-companion/03-memory-persona-spec.md:238-262 | docs/mac-devpilot/design/jarvis-cyber-companion/03-memory-persona-spec.md:278 | docs/mac-devpilot/design/jarvis-cyber-companion/PRD.md:198",
      "title": "标称双时间的关系模型只记录有效时间",
      "description": "relations 有 valid_from 和 valid_to，没有记录该版本何时入库、何时被修订的系统时间。",
      "evidence": "1 月 10 日补录从 1 月 1 日起生效的事实，与 1 月 1 日当日录入可形成完全相同的关系行。仅凭它无法回答“1 月 5 日系统已知什么”。",
      "suggested_fix": "若需要双时间查询，保留版本并新增 recorded_from 和 recorded_to。否则将范围明确为单一有效时间历史。"
    },
    {
      "bug_id": "BF-021",
      "severity": "medium",
      "score": 5,
      "category": "architecture",
      "location": "docs/mac-devpilot/design/jarvis-cyber-companion/03-memory-persona-spec.md:18-35 | docs/mac-devpilot/design/jarvis-cyber-companion/03-memory-persona-spec.md:43 | apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ClipboardMCPServer.swift:591-603",
      "title": "把普通文件的单链接条件用于目录会误拒绝合法目录树",
      "description": "MEM-INV-02 对目录和文件合列 st_nlink == 1，目录包含多级子目录。",
      "evidence": "[实测基线] 同机只读 stat 本设计目录得到 st_nlink=10，父目录为 4。目录不满足单链接假设。已有 preparePrivateDirectory 检查类型、属主与权限，没有要求单链接。",
      "suggested_fix": "分开定义目录、普通文件和 socket 的检查谓词。仅在普通文件上要求单链接，以带子目录的合成树为正常用例。"
    },
    {
      "bug_id": "BF-022",
      "severity": "high",
      "score": 10,
      "category": "architecture",
      "location": "docs/mac-devpilot/design/jarvis-cyber-companion/03-memory-persona-spec.md:320-324 | docs/mac-devpilot/design/jarvis-cyber-companion/03-memory-persona-spec.md:417-418 | docs/mac-devpilot/design/jarvis-cyber-companion/03-memory-persona-spec.md:444-486 | docs/mac-devpilot/design/jarvis-cyber-companion/03-memory-persona-spec.md:493-534 | docs/mac-devpilot/design/jarvis-cyber-companion/03-memory-persona-spec.md:541-582 | docs/mac-devpilot/design/jarvis-cyber-companion/PRD.md:179",
      "title": "三套内置人设按原文装配均超出 Slot 1",
      "description": "轨道 A 给 SOUL 与 IDENTITY 总计 1536 B，没有另列从完整模板生成短前缀的投影规则。",
      "evidence": "[实测基线] 保留块内末尾 LF、不计围栏，林夕 996+856=1852 B，星璃 1031+967=1998 B，曜光 981+866=1847 B。即使去掉每对末尾两个 LF 仍全超。按整文件硬限会在首次启用时失败。",
      "suggested_fix": "定义确定性投影，仅注入必要语气与身份段，视觉和音色元数据独立消费。为三套原始模板各加默认轨道的成功测试。"
    },
    {
      "bug_id": "BF-023",
      "severity": "high",
      "score": 10,
      "category": "architecture",
      "location": "docs/mac-devpilot/design/jarvis-cyber-companion/03-memory-persona-spec.md:294-296 | docs/mac-devpilot/design/jarvis-cyber-companion/03-memory-persona-spec.md:420-424 | apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/LocalInferenceGuard.swift:119-145 | apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/OpenAICompatibleGateway.swift:267-278 | apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/GatewayContracts.swift:525",
      "title": "固定 512 B 不能覆盖 JSON 转义和消息结构",
      "description": "LocalInferenceGuard 计文本，网关计 JSONEncoder 的最终 Data，两者不是固定差额。",
      "evidence": "[实测基线] 15272 个 小写字母 a和 600 个双引号合计 15872 B。仅 JSON 字符串本身已有 16474 B，超限 90 B，尚未加 model、role 和 messages。",
      "suggested_fix": "用实际发送编码器核算最终请求，按既定顺序回收历史和召回预算，仍超限则返回明确错误，复用同一份 Data。"
    },
    {
      "bug_id": "BF-024",
      "severity": "medium",
      "score": 5,
      "category": "architecture",
      "location": "docs/mac-devpilot/design/jarvis-cyber-companion/03-memory-persona-spec.md:374-399 | docs/mac-devpilot/design/jarvis-cyber-companion/03-memory-persona-spec.md:420 | docs/mac-devpilot/design/jarvis-cyber-companion/04-connectors-egress-spec.md:162-169",
      "title": "片段长度与包裹后长度使用了不同口径",
      "description": "03 限制整段且没有 hash 属性，04 先保留最多 1000 B 正文，再添加带 hash 的标签。",
      "evidence": "[推导估算] 04 示例的首尾标签和换行合计 87 B，正文 1000 B 后变为 1087 B。03 的 innerBudget 即使为 0 也仍返回完整标签，例如 maxBytes=1 时必定超预算。",
      "suggested_fix": "统一为序列化后整段最多 1000 B，先扣除包含 hash 的固定开销。放不下标签时跳过该条，并测试恰好等于和低于开销的边界。"
    },
    {
      "bug_id": "BF-025",
      "severity": "medium",
      "score": 5,
      "category": "architecture",
      "location": "docs/mac-devpilot/design/jarvis-cyber-companion/03-memory-persona-spec.md:384-399 | docs/mac-devpilot/design/jarvis-cyber-companion/03-memory-persona-spec.md:781",
      "title": "标签替换未保证普通文本可作为 XML 内容往返",
      "description": "代码按指定前缀替换后直接截取字符，未定义完整 XML 文本编码，也没有保证转义单元完整。",
      "evidence": "普通文本 A & B 或 2 < 3 直接拼接后不能作为合法 XML 文本解析。按 Character 截取已转义文本也可能只留下半个实体。此处仅判定格式正确性。",
      "suggested_fix": "若要求 XML，先逐字符计算转义后长度，再用标准编码器输出完整文本节点。若只是分隔标记，删除 XML 可解析承诺并定义往返测试。"
    },
    {
      "bug_id": "BF-026",
      "severity": "high",
      "score": 10,
      "category": "concurrency",
      "location": "docs/mac-devpilot/design/jarvis-cyber-companion/PRD.md:191 | docs/mac-devpilot/design/jarvis-cyber-companion/05-ui-and-task-architecture.md:349-355 | docs/mac-devpilot/design/jarvis-cyber-companion/05-ui-and-task-architecture.md:368 | apps/mac-devpilot/Apps/MacDevPilot/WindowLayoutAXEngine.swift:616-618 | apps/mac-devpilot/Apps/MacDevPilot/WindowLayoutAXEngine.swift:849-861 | .trellis/spec/mac-devpilot/native/window-management.md:37",
      "title": "急停同步顺序与 300 ms 验收上限不相容",
      "description": "主线程顺序清理把进程回收和 AX 归还排在停声之前，未区分停止接收新工作与回收完成。",
      "evidence": "[推导估算] 子进程需等待完整 3 秒宽限期时，仅此就达到 300 ms 的 10 倍。即使没有子进程，现有 releaseAllEUILeases 用 queue.sync，若队首 AX 调用尚余 350 ms，停声也可能晚于目标。",
      "suggested_fix": "首段同步锁存、撤销调度、停止输入和播放，不等待 AX 或进程。独立记录停止派发、停声、资源回收的截止时间并测试最慢分支。"
    },
    {
      "bug_id": "BF-027",
      "severity": "high",
      "score": 10,
      "category": "concurrency",
      "location": "docs/mac-devpilot/design/jarvis-cyber-companion/04-connectors-egress-spec.md:145-152 | docs/mac-devpilot/design/jarvis-cyber-companion/04-connectors-egress-spec.md:175 | docs/mac-devpilot/design/jarvis-cyber-companion/05-ui-and-task-architecture.md:355-356 | .trellis/spec/mac-devpilot/native/smart-break.md:159-174",
      "title": "同步退出要求与 DataConnector.shutdown 的 async 隔离冲突",
      "description": "actor 协议仅有异步 shutdown，宿主退出回调却要求同步完成且不能依赖另一个 Task。",
      "evidence": "在同步 applicationWillTerminate 中直接调用 actor 的 async 要求缺少 await，上下文也不能挂起。改成排队任务又无法保证进程返回前执行。",
      "suggested_fix": "将立即取消和关闭宿主持有的资源设计为同步操作，在退出前的可等待阶段收敛 actor 工作。终止回调只执行幂等同步兜底。"
    },
    {
      "bug_id": "BF-028",
      "severity": "medium",
      "score": 5,
      "category": "concurrency",
      "location": "docs/mac-devpilot/design/jarvis-cyber-companion/02-configurable-avatar-and-voice-spec.md:125-128 | docs/mac-devpilot/design/jarvis-cyber-companion/02-configurable-avatar-and-voice-spec.md:225-255 | docs/mac-devpilot/design/jarvis-cyber-companion/02-configurable-avatar-and-voice-spec.md:320 | .trellis/spec/mac-devpilot/native/desktop-pet.md:20",
      "title": "异步挂载结束与窗口关闭没有统一的状态转移",
      "description": "mount 可以挂起，只有 Active 画出了关闭路径，Mounting、Swapping、Suppressed 和崩溃重载缺少终止规则。",
      "evidence": "[推导估算] VRM 挂载预计需 1.2–2.5 秒。挂载期间用户关闭开关，稍后收到旧 ready，图仍只有挂载成功转 Active，无法据图证明面板数为 0。",
      "suggested_fix": "所有状态允许关闭，挂载和重载使用同一代际标识。卸载同步解除消息处理器、代理和任务引用，旧回调不再发布。用延迟 ready 和双终止通知验收释放。"
    },
    {
      "bug_id": "BF-029",
      "severity": "medium",
      "score": 5,
      "category": "architecture",
      "location": "docs/mac-devpilot/design/jarvis-cyber-companion/02-configurable-avatar-and-voice-spec.md:33 | docs/mac-devpilot/design/jarvis-cyber-companion/02-configurable-avatar-and-voice-spec.md:131-133 | docs/mac-devpilot/design/jarvis-cyber-companion/02-configurable-avatar-and-voice-spec.md:305",
      "title": "VRM 预检未给全部解码纹理设置合计预算",
      "description": "80 MiB 限制文件字节，4096×4096 限制单张尺寸，两者都没有定义解码后的总量。",
      "evidence": "[推导估算] 六张独立 4096² RGBA8 纹理单份为 6×4096²×4=384 MiB，已超过 340 MB 估算高端，未计 mipmap、几何或 WebContent。压缩源体积不是显存量。",
      "suggested_fix": "按像素格式累计所有纹理、mipmap 和同时存活的副本，挂载前预估并按档位拒绝或降采样。标明实测所用模型。"
    },
    {
      "bug_id": "BF-030",
      "severity": "medium",
      "score": 5,
      "category": "consistency",
      "location": "docs/mac-devpilot/design/jarvis-cyber-companion/02-configurable-avatar-and-voice-spec.md:22 | docs/mac-devpilot/design/jarvis-cyber-companion/02-configurable-avatar-and-voice-spec.md:103-121",
      "title": "同一 VRM 加载流程要求两份不同的 connect-src",
      "description": "不变量要求 none，实际 CSP 则允许 self、blob 和 devpilot-vrm。",
      "evidence": "按前者验收，GLTFLoader 主动请求本地模型也不满足策略。按后者验收，则不能断言 connect-src 为 none。",
      "suggested_fix": "固定离线加载方式及唯一 CSP 文本，单列本地模型加载成功和外部网络请求为零两条断言。"
    },
    {
      "bug_id": "BF-031",
      "severity": "medium",
      "score": 5,
      "category": "architecture",
      "location": "docs/mac-devpilot/design/jarvis-cyber-companion/03-memory-persona-spec.md:18-34 | docs/mac-devpilot/design/jarvis-cyber-companion/02-configurable-avatar-and-voice-spec.md:271-275 | apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ClipboardMCPServer.swift:574-582 | .trellis/spec/mac-devpilot/native/mcp-bridge.md:15",
      "title": "默认双 socket 路径对较长账户名没有可用布局",
      "description": "规格要求 UTF-8 长度小于 104，但没有给展开后超限的处理与成对初始化规则。",
      "evidence": "[实测基线] 按 /Users/<name>/Library/Application Support/MacDevPilot/companion/ipc/ 拼接，30 个 ASCII 字节的名称令 control.sock 长 104 B、data.sock 长 101 B。前者被 makeSockaddr 拒绝，后者能表示。",
      "suggested_fix": "创建任何通道前一起校验两条路径，超限时使用同等权限的短目录或明确报错，任一失败关闭并清理两者。"
    },
    {
      "bug_id": "BF-032",
      "severity": "medium",
      "score": 5,
      "category": "concurrency",
      "location": "docs/mac-devpilot/design/jarvis-cyber-companion/02-configurable-avatar-and-voice-spec.md:271-275 | docs/mac-devpilot/design/jarvis-cyber-companion/PRD.md:103 | docs/mac-devpilot/design/jarvis-cyber-companion/PRD.md:188 | apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ClipboardMCPServer.swift:673-683 | .trellis/spec/mac-devpilot/native/mcp-bridge.md:18",
      "title": "双通道握手缺少成对就绪和异常退出的验收判据",
      "description": "02 只在控制面描述 SidecarHandshake，现有 MCP helper 仅提供同用户和有效 PID 的基础判断，不能证明同一次启动的双通道均就绪。",
      "evidence": "合成生命周期测试中，启动 A 完成控制面后数据面超时，随后启动 B 成功。文档未规定何时判 A 失败、如何丢弃 A 的迟到完成或何时允许 B 开始播放。相同数字 PID 也不能用来区别这两个测试代际。",
      "suggested_fix": "把两路连接纳入同一个有截止时间的启动事务，以 supervisor 的启动代际标记回调，全部验证完成才进入 ready。覆盖半连接、重启及重复 stop。"
    },
    {
      "bug_id": "BF-033",
      "severity": "medium",
      "score": 5,
      "category": "concurrency",
      "location": "docs/mac-devpilot/design/jarvis-cyber-companion/05-ui-and-task-architecture.md:285-292 | docs/mac-devpilot/design/jarvis-cyber-companion/05-ui-and-task-architecture.md:305-326 | docs/mac-devpilot/design/jarvis-cyber-companion/05-ui-and-task-architecture.md:349-351 | .trellis/spec/mac-devpilot/native/smart-break.md:51 | .trellis/spec/mac-devpilot/native/smart-break.md:174",
      "title": "急停锁存与恢复没有覆盖正在等待决策的旧任务",
      "description": "只写明递增 automationGeneration，状态图未给 Classifying、RuleAndJev、Routing 提供急停出口或说明如何消费代际。",
      "evidence": "用延迟 Mock 发起普通只读任务，在 await 期间依次急停和手动恢复，然后旧结果完成。仅检查当前锁存布尔值无法判断旧结果是否属于新一代，即使全部操作都隔离在 MainActor。",
      "suggested_fix": "给所有非终态定义急停转移。在异步工作启动时保存代际，完成后只允许同代继续。用虚拟时钟断言恢复不重放旧任务。"
    },
    {
      "bug_id": "BF-034",
      "severity": "medium",
      "score": 5,
      "category": "consistency",
      "location": "docs/mac-devpilot/design/jarvis-cyber-companion/01-jev-decision-engine.md:788 | docs/mac-devpilot/design/jarvis-cyber-companion/01-jev-decision-engine.md:987 | docs/mac-devpilot/design/jarvis-cyber-companion/05-ui-and-task-architecture.md:274 | docs/mac-devpilot/design/jarvis-cyber-companion/05-ui-and-task-architecture.md:290-292 | docs/mac-devpilot/design/jarvis-cyber-companion/05-ui-and-task-architecture.md:308-311 | docs/mac-devpilot/design/jarvis-cyber-companion/05-ui-and-task-architecture.md:338-340",
      "title": "Cron 与交互式任务共用的状态图没有唯一的 R1 和 R3 结果",
      "description": "无人值守仅允许 R0，图中 R1 也直接转 Routing。01 对 R3 要求鼠标确认，05 矩阵则要求交给人工。",
      "evidence": "把 R1 定时待办和 R3 人工接管各作为一次纯状态机输入。前者按文字不能自动执行而图中无待处理分支，后者按 01 要建提案，按 05 直接 ManualTakeover。",
      "suggested_fix": "以触发来源和风险等级构建唯一转移表。Cron 的 R1 明确排队或拒绝，R3 仅人工接管。同步修改两组断言。"
    },
    {
      "bug_id": "BF-035",
      "severity": "medium",
      "score": 5,
      "category": "concurrency",
      "location": "docs/mac-devpilot/design/jarvis-cyber-companion/05-ui-and-task-architecture.md:130 | docs/mac-devpilot/design/jarvis-cyber-companion/05-ui-and-task-architecture.md:347-348 | apps/mac-devpilot/Apps/MacDevPilot/GlobalHotKeyRegistry.swift:295-307 | apps/mac-devpilot/Apps/MacDevPilot/GlobalHotKeyRegistry.swift:699-707 | .trellis/spec/mac-devpilot/native/window-management.md:23-26",
      "title": "快捷键录制期无法保证 Carbon 急停入口持续可用",
      "description": "现有录制租约将每个注册都移至 suspendedRegistrations 并注销后端，新增 owner 也在集合内。",
      "evidence": "录制任意快捷键时 active registrations 归零，事件处理器被移除。此时按默认组合键没有已注册的 Carbon 回调，直到恢复成功。",
      "suggested_fix": "在录制开始前暂停需要急停保障的运行任务，界面保留明确可用的停止按钮。验证租约结束及恢复冲突时显示真实状态。"
    },
    {
      "bug_id": "BF-036",
      "severity": "medium",
      "score": 5,
      "category": "concurrency",
      "location": "docs/mac-devpilot/design/jarvis-cyber-companion/03-memory-persona-spec.md:725 | docs/mac-devpilot/design/jarvis-cyber-companion/05-ui-and-task-architecture.md:120 | docs/mac-devpilot/design/jarvis-cyber-companion/05-ui-and-task-architecture.md:271-273 | apps/mac-devpilot/Apps/MacDevPilot/SmartBreakController.swift:484-502 | apps/mac-devpilot/Apps/MacDevPilot/SmartBreakController.swift:510-518 | .trellis/spec/mac-devpilot/native/smart-break.md:42-46",
      "title": "关怀门控需要的实时信号不等同于 SmartBreak 已发布值",
      "description": "SmartBreak 未监测时直接返回。观测开启时也会忽略只变更 observedAt 或 idleSeconds 的发布，规范明确不支持精确锁屏。",
      "evidence": "只开伴侣、关闭智能休息时，复用该控制器的最近发布值无法证明环境仍然适合播报。静态样本还不能证明当前 idleMinutes。",
      "suggested_fix": "共享按需采样接口并携带时间戳和 unknown，播报前复核。不可可靠获取的锁屏或会议状态按降级策略处理，补独立开关组合测试。"
    },
    {
      "bug_id": "BF-037",
      "severity": "medium",
      "score": 5,
      "category": "ui",
      "location": "docs/mac-devpilot/design/jarvis-cyber-companion/05-ui-and-task-architecture.md:21 | docs/mac-devpilot/design/jarvis-cyber-companion/05-ui-and-task-architecture.md:44 | docs/mac-devpilot/design/jarvis-cyber-companion/05-ui-and-task-architecture.md:364 | apps/mac-devpilot/Apps/MacDevPilot/SettingsWindowController.swift:301 | apps/mac-devpilot/Apps/MacDevPilot/SettingsWindowController.swift:601-609 | apps/mac-devpilot/Apps/MacDevPilot/SettingsWindowController.swift:682 | apps/mac-devpilot/Apps/MacDevPilot/SettingsWindowController.swift:820-826 | .trellis/spec/mac-devpilot/native/ui-design-system.md:151",
      "title": "760px 的验收没有覆盖实际 720pt 最小窗口",
      "description": "文档混用了整窗尺寸、子视图可用宽和像素宽度。",
      "evidence": "[推导估算] 720pt 整窗扣掉 69pt 侧栏、1pt 分隔及两侧 24pt，子页至多为 602pt。760pt 整窗对应 642pt。把 760 直接喂给子页会选 4 列，真实两者都应选 2 列。",
      "suggested_fix": "用完整 SettingsView，按点测 720×520、760、1159、1160，另围绕子页 660pt 测网格。记录缩放倍率和实际布局宽度。"
    },
    {
      "bug_id": "BF-038",
      "severity": "medium",
      "score": 5,
      "category": "ui",
      "location": "docs/mac-devpilot/design/jarvis-cyber-companion/PRD.md:161 | docs/mac-devpilot/design/jarvis-cyber-companion/05-ui-and-task-architecture.md:216 | apps/mac-devpilot/Apps/MacDevPilot/SettingsWindowController.swift:364-381 | apps/mac-devpilot/Apps/MacDevPilot/SettingsWindowController.swift:566-579 | apps/mac-devpilot/Apps/MacDevPilot/SettingsWindowController.swift:833-898 | apps/mac-devpilot/Apps/MacDevPilot/SettingsWindowController.swift:1084-1102 | apps/mac-devpilot/Tests/NativeSettingsHarness/NativeSettingsHarness.swift:317-325 | apps/mac-devpilot/scripts/verify-settings-window.py:52-74",
      "title": "可选 builder 加 hasPane 过滤不能单独保证独立 Settings harness 正常",
      "description": "新增枚举项需要覆盖多处无 default 的 switch。既有 harness 还会直接渲染所有枚举项。",
      "evidence": "仅按 PRD 列出的 init、navGroups、hasPane、windowWillClose 落地，symbol、detailContent 和 footerText 将不穷尽。即使修全，allCases 仍传入 .companion 和 nil builder，各渲染一次亮暗模式。",
      "suggested_fix": "把三个 switch 及无 builder 的直接导航占位加入 Delta，保持既有编译列表不变，单测 nil builder 时侧栏隐藏与直接路由两种路径。"
    },
    {
      "bug_id": "BF-039",
      "severity": "medium",
      "score": 5,
      "category": "architecture",
      "location": "docs/mac-devpilot/design/jarvis-cyber-companion/05-ui-and-task-architecture.md:208 | docs/mac-devpilot/design/jarvis-cyber-companion/05-ui-and-task-architecture.md:218 | docs/mac-devpilot/design/jarvis-cyber-companion/05-ui-and-task-architecture.md:347 | apps/mac-devpilot/Apps/MacDevPilot/GlobalHotKeyRegistry.swift:174-181 | apps/mac-devpilot/Apps/MacDevPilot/GlobalHotKeyRegistry.swift:371-383 | apps/mac-devpilot/Apps/MacDevPilot/GlobalHotKeyRegistry.swift:568-578 | apps/mac-devpilot/scripts/verify-window-layout.py:39-40",
      "title": "急停 owner 增量遗漏注册适配及穷尽匹配",
      "description": "Owner 与 registerCommand 为 fileprivate，外部组合根无法直接传新 owner。",
      "evidence": "只加 case 后 nonWindowLayoutConflict 中的 switch 无 default 且少一项。若在文件内引用新 Companion 专属类型，现有独立编译列表也没有对应文件。",
      "suggested_fix": "仿现有 adapter 在同一文件暴露不依赖 Companion 类型的工厂，补冲突文案及恢复状态，将零改动 harness 编译作为验收。"
    },
    {
      "bug_id": "BF-040",
      "severity": "medium",
      "score": 5,
      "category": "consistency",
      "location": "docs/mac-devpilot/design/jarvis-cyber-companion/01-jev-decision-engine.md:512-560 | docs/mac-devpilot/design/jarvis-cyber-companion/01-jev-decision-engine.md:571 | docs/mac-devpilot/design/jarvis-cyber-companion/02-configurable-avatar-and-voice-spec.md:169-181 | docs/mac-devpilot/design/jarvis-cyber-companion/02-configurable-avatar-and-voice-spec.md:283-285",
      "title": "语音消费者期望的字段与 Jev 问题包不同",
      "description": "包 2 只有 normal 和 whisper，7 种用户情绪，pacing_energy 四级。02 要求 muted、8 种助手情绪和 0–1 的 prosodyWarmth。",
      "evidence": "正常返回 tired_drained、soft_tilt_empathy、pacing_energy=3.0，均不能直接映射到所列 Swift rawValue 或 0–1 范围。包 3 同样没有名为 riskTighten 的问题。",
      "suggested_fix": "区分用户情绪与助手表达，给出穷尽映射、分值转换和未知值回退。静音作为本机状态，统一隐私结果的计算入口。"
    },
    {
      "bug_id": "BF-041",
      "severity": "medium",
      "score": 5,
      "category": "consistency",
      "location": "docs/mac-devpilot/design/jarvis-cyber-companion/01-jev-decision-engine.md:388 | docs/mac-devpilot/design/jarvis-cyber-companion/01-jev-decision-engine.md:775-779 | docs/mac-devpilot/design/jarvis-cyber-companion/03-memory-persona-spec.md:725 | docs/mac-devpilot/design/jarvis-cyber-companion/03-memory-persona-spec.md:750-764 | docs/mac-devpilot/design/jarvis-cyber-companion/05-ui-and-task-architecture.md:119",
      "title": "同一主动关怀输入在两套规则下得到不同结果",
      "description": "两处分别使用 0.72 和 0.70，03 的请求还缺少 01 播音必需的 value_urgency。",
      "evidence": "[推导估算] 当日次数为 0、无硬抑制、should_speak_now=0.71 且 voice 置信度 0.9，03 允许交付，01 要求抑制。已发 2 次时，05 默认上限为 2，03 固定检查 3。",
      "suggested_fix": "统一读取用户上限和同一阈值。明确缺少 urgency 时仅可静默，增加临界点与延期后重算的表驱动测试。"
    },
    {
      "bug_id": "BF-042",
      "severity": "medium",
      "score": 5,
      "category": "consistency",
      "location": "docs/mac-devpilot/design/jarvis-cyber-companion/01-jev-decision-engine.md:854 | docs/mac-devpilot/design/jarvis-cyber-companion/01-jev-decision-engine.md:900 | docs/mac-devpilot/design/jarvis-cyber-companion/01-jev-decision-engine.md:988",
      "title": "异步复核无法满足首句已播放后再丢弃整份草稿的要求",
      "description": "JEV-NEG-12 未区分实时播放与尚未交付的文本。",
      "evidence": "[推导估算] 语音开始后 200 ms 才收到需丢弃的判断，已播放的 200 ms 无法撤回，最多终止未播放部分。",
      "suggested_fix": "定义首句前必须完成的本地检查。对要求整稿拦截的模式先审核再播，流式模式验收改为停止后续交付。"
    },
    {
      "bug_id": "BF-043",
      "severity": "medium",
      "score": 5,
      "category": "architecture",
      "location": "docs/mac-devpilot/design/jarvis-cyber-companion/01-jev-decision-engine.md:129-157 | docs/mac-devpilot/design/jarvis-cyber-companion/01-jev-decision-engine.md:178-192 | docs/mac-devpilot/design/jarvis-cyber-companion/01-jev-decision-engine.md:221-225 | docs/mac-devpilot/design/jarvis-cyber-companion/01-jev-decision-engine.md:278-280 | docs/mac-devpilot/design/jarvis-cyber-companion/03-memory-persona-spec.md:594",
      "title": "严格编解码契约与所列 Codable 声明和 legend 示例未对齐",
      "description": "文档要求自定义问题和回答格式，示例枚举未实现编解码，DecisionJSONValue 也需要透明映射。",
      "evidence": "按 Swift 默认关联值编码，.string(\"ok\") 是带 string 与 _0 键的对象，非 JSON 标量。03 把 legend 写作数组，01 定义为字典。官方 docs.typesafe.ai/api.md:202-213,333-336 示例是键控对象，线上响应要求 usage，而 DTO 允许缺失。",
      "suggested_fix": "实现透明 JSON 值和按 type 分派的自定义 codec。将本地回退与线上必填字段分层，用文档 JSON 作双向金样。"
    },
    {
      "bug_id": "BF-044",
      "severity": "medium",
      "score": 5,
      "category": "architecture",
      "location": "docs/mac-devpilot/design/jarvis-cyber-companion/01-jev-decision-engine.md:263-274 | docs/mac-devpilot/design/jarvis-cyber-companion/01-jev-decision-engine.md:285-292 | docs/mac-devpilot/design/jarvis-cyber-companion/01-jev-decision-engine.md:932 | docs/mac-devpilot/design/jarvis-cyber-companion/05-ui-and-task-architecture.md:99-102 | docs/mac-devpilot/design/jarvis-cyber-companion/01-jev-decision-engine.md:919-921",
      "title": "合并请求的回执不能唯一还原按区计费和各包降级",
      "description": "Receipt 只有一个 bundle，缺少区域或计价快照。三个包共用一次 usage 的归属未定义。",
      "evidence": "[推导估算] 合并的 1250 tokens 若复制给三个包并直接求和变 3750。只保留一份则无法表示其中一个包置信度不足。换区后相同 tokens 和 modelID 也可对应两种金额。",
      "suggested_fix": "按 requestID 只记录一次用量和计价区域，另存每包结果及原因。混合两区、合并调用和部分回退一起测试。"
    },
    {
      "bug_id": "BF-045",
      "severity": "low",
      "score": 1,
      "category": "consistency",
      "location": "docs/mac-devpilot/design/jarvis-cyber-companion/01-jev-decision-engine.md:914-915 | docs/mac-devpilot/design/jarvis-cyber-companion/01-jev-decision-engine.md:926-932 | docs/mac-devpilot/design/jarvis-cyber-companion/PRD.md:125 | docs/mac-devpilot/design/jarvis-cyber-companion/05-ui-and-task-architecture.md:102",
      "title": "重度月费小于 0.50 美元只适用于表中的 30 天假设",
      "description": "表中 30 天算术正确，总结省略了天数限制。",
      "evidence": "[推导估算] 355500×30×0.0462/1000000=0.492723 美元。相同日用量在 31 天自然月为 0.5091471 美元。",
      "suggested_fix": "在 PRD 和总结合并注明 30 天估算，设置页按自然月累计。"
    },
    {
      "bug_id": "BF-046",
      "severity": "medium",
      "score": 5,
      "category": "license",
      "location": "docs/mac-devpilot/design/jarvis-cyber-companion/PRD.md:37 | docs/mac-devpilot/design/jarvis-cyber-companion/PRD.md:207 | LICENSE:552-561",
      "title": "OmniParser V2 需指定具体检测权重才能满足 D7",
      "description": "上游同一版本目录同时保留两种检测器，产品名无法唯一决定许可。",
      "evidence": "[实测基线] Microsoft 模型卡 microsoft/OmniParser-v2.0@f55d0750e5b94db2125ef0b45b0fa4a85ddc59b4/README.md:106-115 标注 icon_detect 为 AGPL-3.0，icon_detect_v3 与 icon_caption 为 MIT。前者不满足 D7。仓库 LICENSE §13 另述 GPLv3 与 AGPLv3 组合条件，不能据此笼统称两协议互斥。",
      "suggested_fix": "将 V3 清单限定为核准修订的 icon_detect_v3 和 icon_caption，逐文件记录许可证及哈希，发布核对实际打入的资产。"
    },
    {
      "bug_id": "BF-047",
      "severity": "medium",
      "score": 5,
      "category": "consistency",
      "location": "docs/mac-devpilot/design/jarvis-cyber-companion/PRD.md:200 | apps/mac-devpilot/scripts/build-app.sh:6-8 | apps/mac-devpilot/scripts/build-app.sh:38-45 | apps/mac-devpilot/scripts/build-app.sh:83 | apps/mac-devpilot/scripts/smoke.py:18-25",
      "title": "按 V2-04 所列命令无法验证正式签名 Release",
      "description": "build-app.sh 默认 Debug 和 adhoc。smoke.py 在移除 --bundle-only 后仍要求一个应用路径。",
      "evidence": "按原文不带其他参数调用时，首步产物为调试配置，次步因 arguments 为空按代码返回 64。即使补上路径，bundle 检查也不证明 EXP-01。",
      "suggested_fix": "在 scripts 目录注明 ./build-app.sh --configuration Release --signing-profile developer-id 和 python3 smoke.py --bundle-only ../build/MacDevPilot.app，另列 EXP-01 的独立验收。"
    },
    {
      "bug_id": "BF-048",
      "severity": "low",
      "score": 1,
      "category": "consistency",
      "location": "docs/mac-devpilot/design/jarvis-cyber-companion/PRD.md:3 | docs/mac-devpilot/design/jarvis-cyber-companion/PRD.md:23 | docs/mac-devpilot/design/jarvis-cyber-companion/PRD.md:219 | docs/mac-devpilot/design/jarvis-cyber-companion/06-critic-review.md:6 | docs/mac-devpilot/design/jarvis-cyber-companion/06-critic-review.md:73 | docs/mac-devpilot/design/jarvis-cyber-companion/06-critic-review.md:80 | docs/mac-devpilot/design/jarvis-cyber-companion/01-jev-decision-engine.md:91 | apps/mac-devpilot/Apps/MacDevPilot/SettingsWindowController.swift:728-744 | apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/GatewayContracts.swift:73-89 | apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/GatewayContracts.swift:383-391",
      "title": "PRD 审查状态与复核锚点过期",
      "description": "PRD 仍标待生成，06 已记录第二轮通过。部分引用位置也无法定位宣称的逻辑。",
      "evidence": "06 的侧栏 ID 锚点 728 是布局闭括号，实际在 744，ID 字符串本身正确。01 引用 72–77 实为 modelID 校验，baseURL 和 credentialReference 扫描在 86–89，publicCloud 校验在 383–389。",
      "suggested_fix": "区分上次审查结果与新轮次，更新导航和源码引用，保留 Settings 最小尺寸的正确锚点 301。"
    },
    {
      "bug_id": "BF-049",
      "severity": "low",
      "score": 1,
      "category": "consistency",
      "location": "docs/mac-devpilot/design/jarvis-cyber-companion/PRD.md:198 | docs/mac-devpilot/design/jarvis-cyber-companion/03-memory-persona-spec.md:217 | docs/mac-devpilot/design/jarvis-cyber-companion/03-memory-persona-spec.md:276-278 | docs/mac-devpilot/design/jarvis-cyber-companion/03-memory-persona-spec.md:777 | docs/mac-devpilot/design/jarvis-cyber-companion/03-memory-persona-spec.md:786 | docs/mac-devpilot/design/jarvis-cyber-companion/PRD.md:178",
      "title": "向量迁移交付阶段同时被写成 V1 与 V2",
      "description": "03 的迁移列表把 v2 对应到 V1，PRD 把 v2 和 v3 都放进 V2-02。",
      "evidence": "按 PRD 完成 V1 后没有 vec0，按 03 同期应启用向量缓存。若将 MEM-T01..T10 全作为 MVP 必过项，又会提前要求验证 v3 和 memory_vec。",
      "suggested_fix": "指定每个产品阶段支持的最高迁移版本，拆开纯 FTS5、可选扩展和完整图谱的验收集。"
    },
    {
      "bug_id": "BF-050",
      "severity": "medium",
      "score": 5,
      "category": "privacy",
      "location": "docs/mac-devpilot/design/jarvis-cyber-companion/03-memory-persona-spec.md:782 | docs/mac-devpilot/design/jarvis-cyber-companion/04-connectors-egress-spec.md:205-216 | docs/mac-devpilot/design/jarvis-cyber-companion/04-connectors-egress-spec.md:349-350 | docs/mac-devpilot/design/jarvis-cyber-companion/05-ui-and-task-architecture.md:253-264 | docs/mac-devpilot/design/jarvis-cyber-companion/05-ui-and-task-architecture.md:272-274 | docs/mac-devpilot/design/jarvis-cyber-companion/02-configurable-avatar-and-voice-spec.md:290",
      "title": "MEM-T06 的目标覆盖超过它实际观察的目的地",
      "description": "用例名包含云端 LLM 和 TTS，但断言列举的两个域名全是 Jev。跨回合用例未说明定时任务和子任务如何继承会话范围。",
      "evidence": "令 Mock 中 Jev 计数始终为零，其他目的地使用独立计数器。无论其他计数器取何值，MEM-T06 的域名比较都得到相同布尔结果。因此该断言不能提供所标覆盖。",
      "suggested_fix": "以 sessionID 和任务父子关系组织离线用例，交叉覆盖同轮、次轮、Cron、关怀及子任务。对每类目的地独立断言调用数与字节数，并用合法本地请求验证观测器工作。"
    },
    {
      "bug_id": "BF-051",
      "severity": "medium",
      "score": 5,
      "category": "consistency",
      "location": "docs/mac-devpilot/design/jarvis-cyber-companion/03-memory-persona-spec.md:417 | docs/mac-devpilot/design/jarvis-cyber-companion/03-memory-persona-spec.md:419 | docs/mac-devpilot/design/jarvis-cyber-companion/04-connectors-egress-spec.md:311 | docs/mac-devpilot/design/jarvis-cyber-companion/04-connectors-egress-spec.md:337-340 | docs/mac-devpilot/design/jarvis-cyber-companion/PRD.md:32",
      "title": "V2 对 USER.md 的可用来源给出了相斥定义",
      "description": "03 允许带 L1/L2 标记的 USER.md 行经过 personaContract，04 则明文排除该文件。",
      "evidence": "对同一条用户标记为 L2 的偏好，按 03 进入前缀构造候选，按 04 即使已审核也不能组成 personaContract。若还包含用户本轮文本，来源并集也不符合任何单元素例外。",
      "suggested_fix": "在两边统一按文件和目标列出前缀构造条件。USER.md 排除在 personaContract 外，未定义的组合回退本地。"
    },
    {
      "bug_id": "BF-052",
      "severity": "medium",
      "score": 5,
      "category": "architecture",
      "location": "docs/mac-devpilot/design/jarvis-cyber-companion/PRD.md:162 | docs/mac-devpilot/design/jarvis-cyber-companion/PRD.md:181 | docs/mac-devpilot/design/jarvis-cyber-companion/05-ui-and-task-architecture.md:208 | docs/mac-devpilot/design/jarvis-cyber-companion/05-ui-and-task-architecture.md:218 | apps/mac-devpilot/Apps/MacDevPilot/QuickCommandPanel.swift:53-62 | apps/mac-devpilot/Apps/MacDevPilot/QuickCommandPanel.swift:751 | apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/WorkflowContracts.swift:74-96 | apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/WorkflowContracts.swift:114-132",
      "title": "QuickCommand 的新前缀没有覆盖实际分派入口",
      "description": "组合根接线清单未说明在 PanelRouter 前拦截还是扩展 Core 路由。",
      "evidence": "走现有 QuickCommandRouter，/ask 后接空格和普通文本没有匹配项，会返回 clipboard 模式。单独输入 /cron 时 bareCommandPrefix 也得到 nil。仅保持默认 OFF 的回归无法发现开启后的问题。",
      "suggested_fix": "在 Core 注册带功能开关的成对前缀处理，或为两个入口注入同一解析器。分别覆盖开启、关闭、输入法组合和剪贴板搜索锁定。"
    }
  ],
  "summary": {
    "total": 52,
    "total_score": 303,
    "by_severity": {
      "high": 11,
      "medium": 38,
      "low": 3
    },
    "by_category": {
      "architecture": 18,
      "consistency": 12,
      "privacy": 6,
      "sqlite": 6,
      "concurrency": 7,
      "ui": 2,
      "license": 1
    }
  }
}
```
