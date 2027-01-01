# Round 2 · 蓝方交叉质询报告（Blue Team · Rebuttal）

> **Pattern 11 · GLM vs GPT 对抗审计 · Round 2**  
> **质询方**：蓝方（Orca agent `zcode`，模型 `account:zai-individual-coding-plan/GLM-5.4`）  
> **被质询对象**：`rounds/03-round1-red.md`（红方 Round 1 盲审，`BF-001`–`BF-052`）  
> **基线**：`main` @ `68a5c79ec6ca929459f9740087ecec3096e54c43`；7 份冻结设计文档 SHA-256 与 `00-baseline-snapshot.md` 一致。  
> **边界**：仅写入本文件；未修改 `PRD.md`、`01`–`06`、任何源码、`rounds/00..03`；未 `commit` / `push`；未读取 `.env` / `auth.json` / Keychain / 凭据目录。

---

## 0. 总述

**裁决结果：52 / 52 `confirmed`，0 `false-positive`，0 `disputed`。**

这一结果不是附和。复核方法分三层，并在每条的 `confidence` 中体现：

1. **独立复现（`high`，8 项）**：用与红方同版本的 SQLite `3.51.0` 按 03 `:56–65, :72–270` 原文建库，复跑 BF-012 / 014 / 016 / 017 / 018 / 021 / 022 的实验，**数字与红方完全一致**（`memory_fts_data` 残留 block = 2、目录 `nlink` = 10、三套预设均超 1536 B、`web_search` 通过 CHECK 等）。
2. **源码逐行对照（`high`，约 30 项）**：对红方引用的每个 `file:line` 直读核验，包括我在 Round 1 未覆盖的 `GatewayTransport.swift`、`GatewayHTTPReader.swift`、`GlobalHotKeyRegistry.swift`、`SmartBreakController.swift`、`ClipboardMCPServer.swift`、`WindowLayoutAXEngine.swift:849–853`、`NativeSettingsHarness.swift`、`PanelRouter`、`build-app.sh`、`smoke.py`。BF-046 的 OmniParser 模型卡另经 HuggingFace 指定修订 `f55d075` 外部核实。
3. **冻结文档内直接文本矛盾或可重算算术（约 14 项，其中 7 项 `medium`）**：证据为两份文档的互斥表述或本人重算的算术（如 BF-023 的 `15272 + 600×2 + 2 = 16474`、BF-045 的 31 天 `$0.5091`、BF-031 的 `104 B`）。`medium` 集中在证据为规格缺口或崩溃窗口推演的条目（BF-015/025/028/029/032/042/044）。最终分布：`high` 45 / `medium` 7 / `low` 0。

**与蓝方 Round 1（`BL-001..036`）的关系**：

- **重合并被红方扩展（20 项，映射 17 个 BL）**：BF-001 ≈ BL-001（红方多发现 `GatewayTransport.swift:153–162` 第三处白名单）；BF-004 ≈ BL-024（红方补 `fileprivate init` 限制）；BF-007 ≈ BL-003+010（红方补 raw-value 枚举不可带关联值）；BF-008/023 ≈ BL-004；BF-018 ≈ BL-011（红方补 `source_kind` 亦撞 CHECK）；BF-013/014/015 ≈ BL-029（红方补 FTS5 独立 secure-delete 与跨表残留）；BF-016 ≈ BL-028；BF-006 ≈ BL-009；BF-010 ≈ BL-005；BF-003 ≈ BL-014；BF-017 ≈ BL-019；BF-040 ≈ BL-017/018；BF-041 ≈ BL-015；BF-043 ≈ BL-031；BF-048 ≈ BL-032；BF-034 ≈ BL-036；BF-037 ≈ BL-020（红方给出精确 69pt）。
- **红方独有、蓝方 Round 1 未覆盖（32 项）**：其中 **MVP 阻断级** 4 项——BF-012（遗忘事务对 v1 schema 不可执行）、BF-014（FTS5 残留明文）、BF-022（出厂预设超 Slot 1 预算首回合即失败）、BF-002（真实 429 丢失 `Retry-After`）。
- **蓝方独有、红方未覆盖（19 项）**：BL-006（`Connection: close` 导致 3×RTT，大陆用户永久熔断）、BL-008（`pixelPet` 口型需改 PetKit）、BL-012（包 3 云端判 PII 悖论）、BL-013（`drawsBackground` 私有 KVC）、BL-021（`==` → `>=`）、BL-022（崩溃慢循环）、BL-025（SQLite 所有权 Sidecar vs Swift actor）、BL-026（`EmbeddingGemma` Gemma Terms）、BL-027（`gmail.readonly` CASA）、BL-030（sqlite-vec 版本锁定）、BL-033/034/035/036 等。**两份报告取并集方为完整缺陷面。**

**对红方严重度评级的校准意见（不改变 `confirmed` 裁决）**：BF-025（XML 往返）与 BF-045（30 天假设）实际影响为 `low`；BF-016（FTS 未自动填充）本质是**写入路径未规定**而非错误规定；BF-020（双时间）为命名与 DDL 不符。红方对此已有克制表述，此处仅作记录。

---

## 1. 裁决 JSON

```json
{
  "rebuttals": [
    {
      "bug_id": "BF-001",
      "verdict": "confirmed",
      "confidence": "high",
      "mapped_blue_id": "BL-001",
      "evidence": "GatewayTransport.swift:153-162 PeerBoundGatewayTransport.send 固定 GET→/models、POST→/chat/completions 并要求 url == baseURL + path；GatewayTLSTransport.swift:108-118 GatewayTLSTarget.init 同样固定资源；:127 要求 POST 恰好 3 个 header；01 :42 仅列 Authorization 与 Content-Type 两项",
      "rebuttal": "红方比蓝方 Round 1 多发现一处：publicCloud 路径实为 EgressGate.acquire(:527-531) → PeerBoundGatewayTransport(:154-162) → GatewayTLSTarget(:108-118) 三道白名单，蓝方原 BL-001 只计两道。Delta Spec 须把 endpointMode 贯穿三处并共用精确资源表；正向离线测试应断言 wireBytes 中路径、method 与 3 header。"
    },
    {
      "bug_id": "BF-002",
      "verdict": "confirmed",
      "confidence": "high",
      "mapped_blue_id": null,
      "evidence": "GatewayHTTPReader.swift:48-50 header 白名单仅 content-length/transfer-encoding/content-encoding/content-type/trailer；:52 对其余键 continue；:56-59 非 2xx 直接 return GatewayHTTPResponse(statusCode:) 不带 headers；GatewayTLSTransport.swift:53 走该 reader；01 :363 与 :989 依赖 retry-after",
      "rebuttal": "蓝方 Round 1 未覆盖。现有传输层在非 2xx 时丢弃全部响应头，01 熔断器“遵循 retry-after 冷却”在真实链路上不可得，只有直接注入带 headers 的 Mock 才能通过 JEV-NEG-13。最小修复：白名单增 retry-after，非 2xx 返回时保留该单一 header 并校验为整数秒或 HTTP-date。"
    },
    {
      "bug_id": "BF-003",
      "verdict": "confirmed",
      "confidence": "high",
      "mapped_blue_id": "BL-014",
      "evidence": "AlfredCommandCoordinator.swift:3735 private final class SessionGatewayCredentials；:123 private let credentials；GatewayContracts.swift:158-162 GatewayCredentialKey.init(profile:) 以 endpointDigest = gatewayDigest(baseURL) 入键",
      "rebuttal": "与 BL-014 一致，红方额外指出切区（全球 ↔ 美区）会改变 baseURL 摘要从而换键：同一 credentialReference 在美区节点查不到凭据。建议注入公开 GatewayCredentialStoring，用独立 InMemoryGatewayCredentialStore（GatewayContracts.swift:183-203 已有）并在 UI 明示切区需重新录入。"
    },
    {
      "bug_id": "BF-004",
      "verdict": "confirmed",
      "confidence": "high",
      "mapped_blue_id": "BL-024",
      "evidence": "GatewayContracts.swift:510 单个 flight: Flight?；:517 guard flight == nil else busy；:549-552 consume 仅置 originalBody = nil 不清 flight；:475-476 与 :496 两个 init 为 fileprivate",
      "rebuttal": "与 BL-024 一致，红方的 fileprivate 观察修正了蓝方方案：新文件中的 JevEgressGate 无法构造 EgressLease / GatewayRequestApproval。可行路径只有三条——多槽实现放进 GatewayContracts.swift 本文件；或把两个 fileprivate init 放宽为 internal；或定义独立 JevEgressLease 类型。建议第一条并抽取共享 EgressPolicyValidator。"
    },
    {
      "bug_id": "BF-005",
      "verdict": "confirmed",
      "confidence": "high",
      "mapped_blue_id": null,
      "evidence": "04 :189-203 EgressDestinationKind 含 webSearch/cloudTTS/cloudRealtime；:320-325 EgressEndpointMode 仅 openAICompatible 与 jevSystemOne；GatewayContracts.swift:527-531 现行 GET/POST 仅两路径；GatewayTransport.swift:131-139 手写 HTTP/1.1 Connection: close 不支持 WebSocket Upgrade",
      "rebuttal": "蓝方 Round 1 §2.4(b) 已指出但未编号。04 :191 要求所有目的地经 EgressGate，而 EgressGate.acquire 签名与白名单是 OpenAI 兼容 LLM 专用；webSearch、cloudTTS、cloudRealtime 三类均无可表达的操作。建议为每个实际启用的服务定义独立操作契约，未适配的选项保持关闭并在 PRD 明示。"
    },
    {
      "bug_id": "BF-006",
      "verdict": "confirmed",
      "confidence": "high",
      "mapped_blue_id": "BL-009",
      "evidence": "OpenAICompatibleGateway.swift:248-250 origins = [origin] 后对每条 message.origins 做 formUnion；GatewayContracts.swift:407-409 与 :522-524 要求 origins == [.userLiteral]；04 :309 声称可达 cloudLLM、:327 称 :407 不放宽、:337-340 V2 白名单不含 .webSearchResult",
      "rebuttal": "与 BL-009 一致，红方补了精确机制（跨消息 formUnion 使来源集为 {userLiteral, webSearchResult}）。该来源在所有阶段都到不了 publicCloud；/web 结果只能本机摘要。建议 MVP/V1 收敛为仅本机并在 UI 明示，V2 再议组合来源。"
    },
    {
      "bug_id": "BF-007",
      "verdict": "confirmed",
      "confidence": "high",
      "mapped_blue_id": "BL-010",
      "evidence": "WorkflowContracts.swift:142 ActionOrigin: String（raw-value 枚举，Swift 禁止带关联值）；:136-139 SensitiveClass 仅 standard/strict；04 :310 .redactedSummary(sourceDigest: String) 与 .redacted 均不可编译；:307 WeCom V2 允许 privateGateway 但 GatewayContracts.swift:410-414 对 .strict 仅接受 .onDevice",
      "rebuttal": "扩展 BL-003 与 BL-010：红方指出 .redactedSummary(sourceDigest:) 作为 raw-value 枚举 case 根本无法声明，比蓝方“新增 .redacted 会绕过 == .strict”更前置。建议保留 String 枚举、把证明字段放入独立 DTO；WeCom 的 privateGateway 承诺在 :410-414 下不可达，应删除。"
    },
    {
      "bug_id": "BF-008",
      "verdict": "confirmed",
      "confidence": "high",
      "mapped_blue_id": "BL-004",
      "evidence": "OpenAICompatibleGateway.swift:11-16 单消息 content.utf8.count <= maxRequestBytes；GatewayContracts.swift:525 body.count <= maxRequestBytes；LoopbackLocalGatewayTransport.swift:133 同一检查；local-llm-and-organizer.md:84 规范自述 <= 16 KiB combined prompt limit",
      "rebuttal": "与 BL-004 一致。蓝方计 7 处引用点，红方指出即便绕过入口校验，单条 20 KiB 消息在 OpenAIChatMessage.init 即失败、拆成两条后序列化体仍超限——完整封死了 validateCompanionLocalInput 独立函数方案。建议轨道 B 移出 V2 或立项全链路分档重构。"
    },
    {
      "bug_id": "BF-009",
      "verdict": "confirmed",
      "confidence": "high",
      "mapped_blue_id": null,
      "evidence": "PRD :39 NEW-1 将“超时”列入“零字节外发”；04 :229 将 429/5xx/超时列入“零字节阻断条件”；01 :355-358 流程图 HTTP 节点之后的 429/5xx/timeout 才进入降级",
      "rebuttal": "蓝方 Round 1 未覆盖的语义缺陷：超时、429、5xx 都发生在请求已写出之后，“请求数 == 0”断言对这些分支不可能成立。隐私实质影响为零（数据已被判定可发），但验收契约错误。建议三分：发送前拒绝与熔断期跳过断言零发送；已发送失败断言零重试并回退。"
    },
    {
      "bug_id": "BF-010",
      "verdict": "confirmed",
      "confidence": "high",
      "mapped_blue_id": "BL-005",
      "evidence": "PRD :32 D2 记忆全锁 L0；03 :100 privacy_tier DEFAULT 'L0'；01 :641 含任一 L0 候选整批走本地；01 :722-727 HEARTBEAT state 仅由派生状态组成、无 userText；01 :914 假设每日 25 次合资格重排",
      "rebuttal": "与 BL-005 / BL-007 一致：MVP/V1 云端重排与心跳的合资格输入为零，成本模型按阶段拆分后应为 0。红方“无用户文本的心跳没有可对应的 userLiteral 字段”是对 BL-005 字段级分类缺失的精确补充。"
    },
    {
      "bug_id": "BF-011",
      "verdict": "confirmed",
      "confidence": "high",
      "mapped_blue_id": null,
      "evidence": "04 :238-244 状态图 Clean → OneShotOverride 与 TaintedL0 → OneShotOverride 均存在，OneShotOverride 唯一出口为 TaintedL0；:255-277 SessionTaintState actor 无 override 状态，markTainted 未调用时 isTaintedByL0 保持 false",
      "rebuttal": "蓝方 Round 1 未覆盖。状态图与 actor 代码对同一场景给出相反结果（干净会话预览后取消：图为污染、代码为干净）。建议污点与一次性确认分别建模，结束/取消仅销毁确认记录；MVP/V1 不启用例外路径。"
    },
    {
      "bug_id": "BF-012",
      "verdict": "confirmed",
      "confidence": "high",
      "mapped_blue_id": null,
      "evidence": "[蓝方独立复现] SQLite 3.51.0 按 03 :72-215 建 v1，表集为 schema_migrations/meta_kv/memory_items/memory_fts(+shadow)/memory_fts_trigram(+shadow)/turn_events/mood_timeline/reflection_proposals/forget_audit；执行 03 :282 首句 DELETE FROM memory_vec → no such table: memory_vec；embedding_cache 与 relations 同样缺失；v1+v2 → no such module: vec0",
      "rebuttal": "蓝方 Round 1 漏掉的 MVP 阻断级缺陷。PRD :178 MVP-04 交付 DDL v1，而 03 :282 遗忘事务无条件引用 v2/v3 表，MVP 下一键遗忘在首句即失败。建议按已安装迁移构建事务：必要表缺失报损坏、可选表未安装才跳过；分别测 v1、v2、缺扩展、完整 v3。"
    },
    {
      "bug_id": "BF-013",
      "verdict": "confirmed",
      "confidence": "high",
      "mapped_blue_id": "BL-029",
      "evidence": "03 :257 relations.source_item_id REFERENCES memory_items ON DELETE CASCADE；:240-247 entities 无 FK；:145-159 turn_events 无 FK；:282 遗忘事务未提及 turn_events 与 entities；:786 MEM-T10 未覆盖",
      "rebuttal": "扩展 BL-029：级联只到 relations，实体名与对话原文（含 user_text/assistant_text）在遗忘后仍可被夜间 Reflection 重新读取。建议记录记忆→轮次/实体的来源关系，遗忘按范围删除或编辑原文、清孤立实体、使旧整理结果失效，验收覆盖下一次 Reflection。"
    },
    {
      "bug_id": "BF-014",
      "verdict": "confirmed",
      "confidence": "high",
      "mapped_blue_id": "BL-029",
      "evidence": "[蓝方独立复现] PRAGMA secure_delete=ON 后 INSERT memory_fts → DELETE → VACUUM：MATCH 由 1 变 0，memory_fts_data 非空 block 4 个、其中含合成标记字节的 2 个（与红方数字一致）；对照组先执行 INSERT INTO memory_fts(memory_fts, rank) VALUES('secure-delete', 1) 则为 0",
      "rebuttal": "蓝方 Round 1 漏掉。DB 级 PRAGMA secure_delete 不作用于 FTS5 内部 *_data B-tree；03 :62 注释“防止残留明文”对两张 FTS 虚表不成立，MEM-T10 只查可查询性。建议对 memory_fts 与 memory_fts_trigram 启用 FTS5 表级 secure-delete（需版本探测），加入合成标记字节残留断言，不承诺介质级擦除。"
    },
    {
      "bug_id": "BF-015",
      "verdict": "confirmed",
      "confidence": "medium",
      "mapped_blue_id": "BL-029",
      "evidence": "03 :282 事务提交后才按可选项清理 backups/、memory/*.md、MEMORY.md/USER.md 与 Working Memory，无持久化清理清单；:35 backups 最多 14 份；:786 MEM-T10 要求 MEMORY.md 与 Working Memory 命中数为 0",
      "rebuttal": "扩展 BL-029：主库提交与文件清理之间存在崩溃窗口，重启后 Slot 4 仍可读到 MEMORY.md 中已“遗忘”的条目，而主库已无记录可用于定位。建议提交前持久化不含正文的清理清单，启动先完成未结清理再开放检索。"
    },
    {
      "bug_id": "BF-016",
      "verdict": "confirmed",
      "confidence": "high",
      "mapped_blue_id": "BL-028",
      "evidence": "[蓝方独立复现] v1 仅 INSERT memory_items 后 memory_fts rows=0、MATCH hits=0；sqlite_master 中 trigger=0；03 :93-142 与 :202-215 无同步触发器亦未定义应用侧双写事务",
      "rebuttal": "扩展 BL-028。本质是写入路径未规定：memory_items.tokens_fts 与 memory_fts.tokens_fts 是两份独立存储，文档只写了删除时的双删（:282），没写插入/更新/归档时的同步。建议规定同事务双写或 external-content 触发器，维护 rowid 映射，补存量重建与一致性测试。"
    },
    {
      "bug_id": "BF-017",
      "verdict": "confirmed",
      "confidence": "high",
      "mapped_blue_id": "BL-019",
      "evidence": "[蓝方独立复现] reflection_proposals CHECK 对 source_kind=email/wechat/wecom/untrusted_external 拒绝，对 web_search、clipboard 接受；04 :77 allowsNightlyAutoPromotion 对 .webSearch 返回 false；03 :675 前置条件只比较四个 source_kind 字符串、未表达 trust_level",
      "rebuttal": "与 BL-019 一致：03 用 source_kind、04 对本地来源用 trust_level，两套语义在 DB 层只落实了前者的四项。建议定义单一 NonPromotableSourceKind 集合并以关联候选行的 CHECK 在 DB 层落实 trust_level 维度。"
    },
    {
      "bug_id": "BF-018",
      "verdict": "confirmed",
      "confidence": "high",
      "mapped_blue_id": "BL-011",
      "evidence": "[蓝方独立复现] source_kind=localFiles/webSearch 被 CHECK 拒绝、local_files/web_search 接受；decision_engine=jevCloud/localRule/localSmallLLM 被拒、snake_case 接受；01 :229-233 与 04 :21-28 Swift rawValue 为 camelCase；06 :77 声称 CR-011 已关闭",
      "rebuttal": "扩展 BL-011：蓝方 Round 1 只发现 decision_engine 一组，红方补了 source_kind 与 DataSourceKind.rawValue 同样撞 CHECK。CR-011 关闭不完整。建议定义专用双向存储转换并遍历全部枚举值执行实际 INSERT/回读测试。"
    },
    {
      "bug_id": "BF-019",
      "verdict": "confirmed",
      "confidence": "high",
      "mapped_blue_id": null,
      "evidence": "03 :227-233 embedding_cache PRIMARY KEY (text_sha256, model_id) 无维度列；:219-220 维度切换时仅 DROP/CREATE memory_vec；:284 重算向量期间降级 FTS5",
      "rebuttal": "蓝方 Round 1 未覆盖。同一 MRL 模型 768 → 1024 维时缓存键不变，旧 3072 B 向量会被新表（要求 4096 B）命中。建议缓存键纳入维度与模型修订，写入前核验 blob 长度。"
    },
    {
      "bug_id": "BF-020",
      "verdict": "confirmed",
      "confidence": "high",
      "mapped_blue_id": null,
      "evidence": "03 :238 标题“轻量双时间 Entity-Relation 知识图谱”；:249-262 relations 仅 valid_from/valid_to/superseded_by，无 recorded_from/recorded_to；:120-124 memory_items 同样仅有效时间",
      "rebuttal": "蓝方 Round 1 未覆盖。双时间（bitemporal）要求有效时间与事务时间并存，当前 DDL 只能回答“何时有效”不能回答“系统何时知道”。建议二选一：补 recorded_* 列并保留版本；或把范围明确为单一有效时间历史并改名。"
    },
    {
      "bug_id": "BF-021",
      "verdict": "confirmed",
      "confidence": "high",
      "mapped_blue_id": null,
      "evidence": "[蓝方独立复现] 设计目录 st_nlink=10、audit-glm-gpt=3、PRD.md=1；03 :43 MEM-INV-02 对“逐级目录与文件”合列 S_IFDIR/S_IFREG 与 st_nlink == 1；ClipboardMCPServer.swift:591-603 preparePrivateDirectory 仅查 S_IFDIR/uid/0o700 不查 nlink",
      "rebuttal": "蓝方 Round 1 未覆盖。companion/ 含 presets/memory/state/ipc/backups 五个子目录，nlink ≥ 7，按 :43 字面必被拒。02 :130 对 .vrm 文件的 st_nlink == 1 用法正确，03 只是混淆了目录与文件谓词。建议分列：目录查 S_IFDIR+uid+0o700；普通文件查 S_IFREG+uid+nlink==1；socket 查 S_IFSOCK。"
    },
    {
      "bug_id": "BF-022",
      "verdict": "confirmed",
      "confidence": "high",
      "mapped_blue_id": null,
      "evidence": "[蓝方独立复现] 03 围栏内原文：cyber_girlfriend IDENTITY 1008 + SOUL 868 = 1876 B；maid_butler_3d 1043 + 979 = 2022 B；jarvis_orb 993 + 878 = 1871 B（红方 1852/1998/1847，差异为围栏边界 LF 取法）；03 :323 slot1SoulIdentityBytes = 1_536；:418 Slot 1 超限即抛 corePolicyOversized 且无投影规则",
      "rebuttal": "蓝方 Round 1 漏掉的 MVP 阻断级缺陷。PRD :179 MVP-05 出厂即带三套预设，首次启用按整文件硬限必然失败。IDENTITY frontmatter 中 voiceProfile/dualModeWeights/expressionMap 是视觉与音色元数据，无需进入 LLM 提示词。建议定义确定性投影：仅注入 name/role/语气段，元数据由渲染器独立消费；为三套模板各加默认轨道成功测试。"
    },
    {
      "bug_id": "BF-023",
      "verdict": "confirmed",
      "confidence": "high",
      "mapped_blue_id": "BL-004",
      "evidence": "LocalInferenceGuard.swift:127-131 以 utf8.count 计原始文本；OpenAICompatibleGateway.swift:268 JSONEncoder().encode(request) 后由 GatewayContracts.swift:525 计 body.count；03 :295 注释“预留 512 B JSON 消息信封开销”；算术 15272 + 600×2 + 2 = 16474 B",
      "rebuttal": "与 BL-004 相关但独立：即便在轨道 A 内，512 B 也只是固定信封假设，600 个双引号经 JSON 转义即吞尽余量。建议装配完成后用实际编码器产出最终 Data 并校验 count <= 16_384，超限按既定顺序回收 Slot 7 → Slot 6，仍超则返回明确错误；复用同一份 Data 发送。"
    },
    {
      "bug_id": "BF-024",
      "verdict": "confirmed",
      "confidence": "high",
      "mapped_blue_id": null,
      "evidence": "03 :375-400 wrapUntrustedData 无 hash 参数，innerBudget = max(0, maxBytes - header - footer)，maxBytes=1 时仍返回完整标签；04 :163-169 示例含 hash 属性，首尾标签约 87 B；04 :162 先截 1000 B 正文再包裹",
      "rebuttal": "蓝方 Round 1 未覆盖。03 限整段、04 限正文，口径不同；标签开销未入预算。建议统一为序列化后整段 <= 1000 B，先扣含 hash 的固定开销，放不下则跳过该条，测试恰好等于与低于开销的边界。"
    },
    {
      "bug_id": "BF-025",
      "verdict": "confirmed",
      "confidence": "medium",
      "mapped_blue_id": null,
      "evidence": "03 :384-394 wrapUntrustedData 仅替换 </untrusted_data 与 <untrusted_data，正文中的 & < > 未转义（escapeAttr 只用于属性）；:358-372 utf8SafeTruncate 按 Character 截取已转义文本可能留下半个实体；:374 注释称“XML 隔离包裹”",
      "rebuttal": "事实成立但实际影响应校准为 low：该标签是给 LLM 看的分隔标记，并无 XML 解析器消费。两条修法皆可——若坚持 XML 承诺，逐字符计算转义后长度再用标准编码器输出；否则删除“XML”措辞、改称分隔标记并定义往返测试。红方已自限“仅判定格式正确性”。"
    },
    {
      "bug_id": "BF-026",
      "verdict": "confirmed",
      "confidence": "high",
      "mapped_blue_id": null,
      "evidence": "05 :349-354 同步截断顺序：① 锁存 → ② 清提案 → ③ SIGTERM→3s→SIGKILL 回收子进程 → ④ cancelled + 归还 EUI lease → ⑤ 停 SCK/CGEvent 与 TTS；WindowLayoutAXEngine.swift:849-853 releaseAllEUILeases 用 queue.sync；:617 perElementTimeout = 0.35；05 :368 验收 < 300ms",
      "rebuttal": "蓝方 Round 1 未覆盖。停声排在第 ⑤ 步，位于 3 s 子进程宽限与最多 350 ms 的 AX 同步等待之后，与 300 ms 目标在结构上不相容。修复成本极低：把 TTS 停播与 CGEvent/SCK 停止提到锁存之后立即执行（均为进程内同步操作），进程回收与 AX 归还异步化并单独计 deadline。"
    },
    {
      "bug_id": "BF-027",
      "verdict": "confirmed",
      "confidence": "high",
      "mapped_blue_id": null,
      "evidence": "04 :145-153 protocol DataConnector: Actor 仅 func shutdown() async；05 :355-356 要求 applicationWillTerminate 同步调用 shutdown() 且禁止 Task { }；smart-break.md:51 “No cleanup requiring another Task turn”、:163-173 Wrong/Correct 示例",
      "rebuttal": "蓝方 Round 1 未覆盖。actor 隔离的 async 方法无法在同步终止回调中直接 await；用信号量等待又违反规范“不依赖另一个 Task 轮次”。建议拆分：同步 cancel()（宿主侧取消 Task、关 socket、失效 watcher）供 willTerminate 调用；async shutdown() 仅用于正常禁用时的优雅排空。"
    },
    {
      "bug_id": "BF-028",
      "verdict": "confirmed",
      "confidence": "medium",
      "mapped_blue_id": null,
      "evidence": "02 :242-256 状态图仅 Active → Disabled 一条关闭路径；Mounting、Swapping、Suppressed、FallbackOrb 无终止转移；:320 VRM 首次挂载 1.2–2.5 s",
      "rebuttal": "蓝方 Round 1 未覆盖。挂载期间关闭开关后迟到的 ready 回调无规则可循，无法据图证明 0 panel。建议所有非终态允许关闭，挂载与重载共用代际标识，卸载同步解除 message handler / delegate / Task 引用；用延迟 ready 与双终止通知验收释放。"
    },
    {
      "bug_id": "BF-029",
      "verdict": "confirmed",
      "confidence": "medium",
      "mapped_blue_id": null,
      "evidence": "02 :131 文件 <= 80 MiB；:133 单张纹理 <= 4096×4096；:83 内存估算 160–340 MB；算术 6 × 4096² × 4 = 384 MiB",
      "rebuttal": "蓝方 Round 1 未覆盖。压缩源体积与解码后显存是两个量纲，合法文件即可超出估算高端。建议按像素格式累计全部纹理、mipmap 与同时存活副本，挂载前预估并按档位拒绝或降采样。"
    },
    {
      "bug_id": "BF-030",
      "verdict": "confirmed",
      "confidence": "high",
      "mapped_blue_id": null,
      "evidence": "02 :22 “CSP connect-src 'none'”；02 :113 “connect-src 'self' blob: devpilot-vrm:”",
      "rebuttal": "蓝方 Round 1 未覆盖的文档内直接矛盾。按 :22 验收则 GLTFLoader 本地加载违规，按 :113 验收则不能断言 connect-src 为 none。建议固定唯一 CSP 文本（应为 :113），单列“本地模型加载成功”与“外部网络请求为零”两条断言。"
    },
    {
      "bug_id": "BF-031",
      "verdict": "confirmed",
      "confidence": "high",
      "mapped_blue_id": null,
      "evidence": "[蓝方复算] 30 字节用户名下 /Users/<name>/Library/Application Support/MacDevPilot/companion/ipc/control.sock = 104 B、data.sock = 101 B；ClipboardMCPServer.swift:579 要求 utf8.count < MemoryLayout.size(ofValue: sun_path)（104）；03 :34 路径 < 104 B；mcp-bridge.md:15",
      "rebuttal": "蓝方 Round 1 未覆盖。control.sock 恰好 104 B 被拒而 data.sock 101 B 可建，形成半初始化；用户名上限实为 29 个 ASCII 字符。建议创建任一通道前一起校验两条路径，超限使用同等权限短目录或明确报错，任一失败即清理两者。"
    },
    {
      "bug_id": "BF-032",
      "verdict": "confirmed",
      "confidence": "medium",
      "mapped_blue_id": null,
      "evidence": "02 :274 仅在控制面描述 SidecarHandshake；PRD :103 双通道分离；ClipboardMCPServer.swift:673-683 现有 helper 仅校验同用户与有效 PID；mcp-bridge.md:18",
      "rebuttal": "蓝方 Round 1 未覆盖。启动 A 控制面就绪后数据面超时、启动 B 成功的场景无判定规则，数字 PID 不能区分两代。建议两路连接纳入同一带截止时间的启动事务，以 supervisor 启动代际标记回调，全部验证完成才进入 ready。"
    },
    {
      "bug_id": "BF-033",
      "verdict": "confirmed",
      "confidence": "high",
      "mapped_blue_id": null,
      "evidence": "05 :350 写明“递增 automationGeneration 并置位锁存”，但 :305-330 状态图 Classifying / RuleAndJev / Routing 无 EmergencyStopped 出口，全文无代际消费点；01 :287 evaluateIfAllowed 为 async",
      "rebuttal": "蓝方 Round 1 未覆盖。Jev 等待期间急停再恢复，旧结果返回时仅检查布尔锁存无法判断归属。建议所有非终态定义急停转移；异步工作启动时保存代际，完成后仅同代可继续；虚拟时钟断言恢复不重放旧任务。"
    },
    {
      "bug_id": "BF-034",
      "verdict": "confirmed",
      "confidence": "high",
      "mapped_blue_id": "BL-036",
      "evidence": "05 :274 无人值守最多执行 R0；:338 R1“首次模板确认后可会话放行”；:305-330 状态图 R1 直接转 Routing 无待处理分支；01 :788 “effectiveRisk >= R2 … 强制单次鼠标点击确认”；05 :308/:340 R3 → ManualTakeover 禁止自动提交",
      "rebuttal": "扩展 BL-036③：蓝方只指出 Cron 下 R1 归属未定，红方补了 R3 在 01（建提案点击确认）与 05（直接人工接管）两种互斥结果。建议以触发来源（交互/Cron）× 风险等级构建唯一转移表：Cron 的 R1 明确排队或拒绝，R3 仅人工接管。"
    },
    {
      "bug_id": "BF-035",
      "verdict": "confirmed",
      "confidence": "high",
      "mapped_blue_id": null,
      "evidence": "GlobalHotKeyRegistry.swift:299-307 beginRecordingLease 首次租约即 suspendActiveRegistrations；:699-707 把全部 registrations 移入 suspendedRegistrations、逐个 backend.unregister，且 registrations.isEmpty 时 backend.removeHandler()；05 :130 伴侣录制复用 HotKeyRecordingLeaseCoordinator",
      "rebuttal": "蓝方 Round 1 未覆盖。录制任何功能的快捷键期间，包括 .companionKillSwitch 在内的全部 Carbon 回调都被注销，事件处理器被移除。录制本身是用户触发的短暂窗口，但若此时有自动化在跑则无热键逃生口。建议录制开始前暂停需要急停保障的运行任务，界面保留明确可用的停止按钮。"
    },
    {
      "bug_id": "BF-036",
      "verdict": "confirmed",
      "confidence": "high",
      "mapped_blue_id": null,
      "evidence": "SmartBreakController.swift:484 guard monitoring, settings.enabled, enforceStorageSafety() else { return }；:512-515 注释“Equality-gated publication ignoring volatile timestamps (observedAt, idleSeconds)”；smart-break.md:47 “Global sharing, DND and exact lock/screensaver are unsupported”",
      "rebuttal": "蓝方 Round 1 未覆盖。05 :271 与 03 :725 假设可复用 SmartBreak 公开信号，但智能休息关闭时该发布源永不更新，开启时也刻意不发布 idleSeconds 变化——伴侣的 idleMinutes 无法由此派生。建议共享按需采样接口并携带时间戳与 unknown 状态，播报前复核；不可可靠获取的状态按降级处理。"
    },
    {
      "bug_id": "BF-037",
      "verdict": "confirmed",
      "confidence": "high",
      "mapped_blue_id": "BL-020",
      "evidence": "SettingsWindowController.swift:682 .frame(width: compact ? 69 : 199)；:301 contentMinSize 720；ui-design-system.md:12 gutter 24/42、:151 要求“visual inspection at smallest supported width”；720 − 69 − 1 − 48 = 602pt；05 :44 ViewThatFits minWidth 660",
      "rebuttal": "与 BL-020 一致，红方给出蓝方缺少的精确侧栏宽度 69pt：720 窗口下子页 602pt，760 窗口下 642pt，两者都应选 2 列；若把 760 直接喂给子页则误选 4 列。规范本就要求最小宽度而非 760。建议用完整 SettingsView 按点测 720×520、760、1159、1160，另围绕 660pt 测网格折列。"
    },
    {
      "bug_id": "BF-038",
      "verdict": "confirmed",
      "confidence": "high",
      "mapped_blue_id": null,
      "evidence": "SettingsWindowController.swift 对 SettingsPane 的穷尽 switch 共 4 处：:364 symbol、:781、:833 detailContent、:1085 footerText（均无 default）；PRD :161 仅列 init/navGroups/hasPane/windowWillClose；NativeSettingsHarness.swift:317-327 遍历 SettingsPane.allCases 各渲染 light/dark 两态",
      "rebuttal": "蓝方 Round 1 只发现 symbol 一处并把 hasPane 的 default: true 单独记录。PRD 的“最小改动点”漏了三处编译断点与 detailContent 的 nil builder 分支决策；既有 harness 必然渲染 .companion + nil builder。建议把四处 switch 与无 builder 占位纳入 Delta，单测 nil builder 时侧栏隐藏与直接路由两种路径。"
    },
    {
      "bug_id": "BF-039",
      "verdict": "confirmed",
      "confidence": "high",
      "mapped_blue_id": null,
      "evidence": "GlobalHotKeyRegistry.swift:174 fileprivate enum Owner；:371 fileprivate func registerCommand；:568-578 nonWindowLayoutConflict 的 switch owner 无 default；:290 adapter 由 registry 文件内部构造（GlobalCommandHotKeyAdapter(registry: self, owner: .workflow(id))）；05 :208 把该文件归为“可选参数默认 nil 注入”",
      "rebuttal": "蓝方 Round 1 未覆盖。新增 .companionKillSwitch owner 需同步补 :184-186 与 :569-576 两处 switch 臂，且外部组合根无法引用 fileprivate Owner——adapter 必须在 registry 文件内暴露工厂；若 adapter 引用 Companion 类型又会破坏 verify-window-layout.py 的独立编译列表。05 :208 低估了改动面。"
    },
    {
      "bug_id": "BF-040",
      "verdict": "confirmed",
      "confidence": "high",
      "mapped_blue_id": "BL-017",
      "evidence": "01 :512-516 voice_mode 仅 normal/whisper；:518-530 user_emotion 7 项；:552-561 pacing_energy 四级 0–3；02 :283 要求 muted、8 种助手情绪、prosodyWarmth 0–1；02 :285 riskTighten 在 01 包 3 无对应问题",
      "rebuttal": "与 BL-017 / BL-018 一致。红方额外指出 user_emotion（用户）与 CompanionEmotion（助手）是两个不同概念，映射未定义。建议以 02 枚举为唯一真相源，01 criteria key 与枚举 rawValue 逐一相等，补穷尽映射、分值转换与未知值回退；muted 作为本机状态不入 Jev 输出。"
    },
    {
      "bug_id": "BF-041",
      "verdict": "confirmed",
      "confidence": "high",
      "mapped_blue_id": "BL-015",
      "evidence": "01 :388 heartbeatSpeakThreshold = 0.72、:776 >= 0.72；03 :764 >= 0.70；01 :777 播音要求 value_urgency.score >= 2.0；03 :741-759 请求无 value_urgency 问题；05 :119 默认上限 2 次；03 :725 固定检查 >= 3",
      "rebuttal": "扩展 BL-015：蓝方只记录 0.70 vs 0.72 与 20 vs 120 min，红方补了 03 请求缺少 01 播音必需的 value_urgency，以及默认上限 2 vs 3 的差异。should_speak_now = 0.71 时两套规则给出相反结果。建议统一读取用户上限与同一阈值，明确缺 urgency 时仅可静默。"
    },
    {
      "bug_id": "BF-042",
      "verdict": "confirmed",
      "confidence": "medium",
      "mapped_blue_id": null,
      "evidence": "01 :854 “默认不阻塞首包播报（异步复核用于拦截下一句）”；:900 “立即丢弃草稿并切安全兜底回复模板”；:988 JEV-NEG-12 “包 7 丢弃草稿切安全模板”",
      "rebuttal": "蓝方 Round 1 未覆盖。设计意图（拦截下一句）清晰，但 :900 与 JEV-NEG-12 的“丢弃草稿”断言对流式已播部分不可成立，最多终止后续交付。建议拆分：要求整稿拦截的模式先审再播；流式模式验收改为“停止后续交付”。"
    },
    {
      "bug_id": "BF-043",
      "verdict": "confirmed",
      "confidence": "high",
      "mapped_blue_id": "BL-031",
      "evidence": "01 :140-157 SystemOneQuestion 为带关联值枚举且仅声明 Codable；:129-136 DecisionJSONValue 同理（Swift 合成为带 _0 键的对象而非 JSON 标量）；01 :188 legend: [String: String]（字典）vs 03 :594 legend: [...]（数组）；01 :224 usage: SystemOneUsage?（可选）",
      "rebuttal": "扩展 BL-031：蓝方只提 SystemOneQuestion 需手写 codec，红方补了 DecisionJSONValue 需透明映射、legend 字典/数组冲突、以及 usage 可选与线上必填的差异（后者为红方对 docs.typesafe.ai 的外部引用，蓝方未独立核实）。建议按 type 分派自定义 codec，本地回退与线上必填字段分层，用文档 JSON 作双向金样。"
    },
    {
      "bug_id": "BF-044",
      "verdict": "confirmed",
      "confidence": "medium",
      "mapped_blue_id": null,
      "evidence": "01 :263-274 DecisionReceipt 仅单个 bundle: DecisionBundleKind，无区域/计价快照字段；:932 推荐包 1+2+3 合并为单次请求共享一次 usage；05 :99-102 UI 展示估算 tokens/费用",
      "rebuttal": "蓝方 Round 1 未覆盖。合并请求的 token 归属与按区计价在回执结构上无法表达，复制求和会三倍计费、保留一份则无法表示单包降级。建议按 requestID 记录一次用量与计价区域，另存每包结果与原因。"
    },
    {
      "bug_id": "BF-045",
      "verdict": "confirmed",
      "confidence": "high",
      "mapped_blue_id": null,
      "evidence": "01 :926-932 表格 30 天；PRD :125 与 05 :102 省略天数；算术 355500 × 30 × 0.0462 / 1e6 = 0.4927，× 31 = 0.5091",
      "rebuttal": "蓝方 Round 1 复核了 30 天算术正确但未外推。事实成立，实际影响应校准为 low。建议 PRD 与总结合并注明“30 天估算”，设置页按自然月累计。"
    },
    {
      "bug_id": "BF-046",
      "verdict": "confirmed",
      "confidence": "high",
      "mapped_blue_id": null,
      "evidence": "[蓝方外部核实] huggingface.co/microsoft/OmniParser-v2.0@f55d0750e5b94db2125ef0b45b0fa4a85ddc59b4/README.md 许可表：icon_detect = AGPL-3.0、icon_detect_v3 = MIT、icon_caption = MIT；PRD :37 D7 杜绝 AGPL-3.0；PRD :207 V3-02 写“MIT OmniParser V2”；LICENSE:552-561 §13 明文允许 GPLv3 与 AGPLv3 组合",
      "rebuttal": "蓝方 Round 1 未覆盖。PRD 的产品名标签只有在选用 icon_detect_v3 + icon_caption 时成立，默认 icon_detect 违反 D7；红方对 LICENSE §13 的辨析正确——D7 是项目策略而非法律必要。建议 V3 清单限定为核准修订的 MIT 组件，逐文件记录许可证与哈希。"
    },
    {
      "bug_id": "BF-047",
      "verdict": "confirmed",
      "confidence": "high",
      "mapped_blue_id": null,
      "evidence": "build-app.sh:6-7 默认 configuration=Debug、signing_profile=adhoc；:42-45 非 adhoc 需 DEVPILOT_SIGN_IDENTITY；smoke.py:19-24 剥离 --bundle-only 后要求恰好 1 个非 -- 参数否则 return 64；PRD :200 V2-04 门禁写“build-app.sh + smoke.py --bundle-only”",
      "rebuttal": "蓝方 Round 1 未覆盖。按 PRD 原文执行得到 Debug adhoc 构建，smoke 因缺路径返回 64；即便补上路径，bundle 检查也不验证 EXP-01 的 Keychain 持久化。建议 PRD 改为 ./build-app.sh --configuration Release --signing-profile developer-id 与 python3 smoke.py --bundle-only <app>，另列 EXP-01 独立验收。"
    },
    {
      "bug_id": "BF-048",
      "verdict": "confirmed",
      "confidence": "high",
      "mapped_blue_id": "BL-032",
      "evidence": "PRD :3 “待 @verifier Pattern 05 只读批评审查”、:23 “待生成”、:219 “06（待生成）”而 06 :6/:80 已记录 APPROVED；SettingsWindowController.swift:744 为真实 accessibilityIdentifier（:728 是 padding）；01 :91 的 :72-77 实为 modelID 校验，baseURL/credentialReference 扫描在 :87-89，publicCloud https 在 :383-386",
      "rebuttal": "与 BL-032 一致。红方把 PRD 状态过期与 06 CR-007 自身锚点错误（:728 → :744）合并为一条，蓝方 Round 1 分别记录于 §1.8 与 BL-032。建议区分上次审查结果与新轮次，更新导航与源码引用，保留 :301 的正确锚点。"
    },
    {
      "bug_id": "BF-049",
      "verdict": "confirmed",
      "confidence": "high",
      "mapped_blue_id": null,
      "evidence": "03 :217 “Migration v2 … V1 语义检索启用”；PRD :198 V2-02 “SQLite Migration v2/v3”；PRD :178 MVP-04 交付 v1；PRD :188 V1 阶段未列迁移任务",
      "rebuttal": "蓝方 Round 1 未覆盖。两份文档对 vec0 交付阶段给出 V1 与 V2 两个答案；若 MEM-T01..T10 全作 MVP 必过项又会提前要求 v3。建议指定每个产品阶段支持的最高迁移版本，拆开纯 FTS5、可选扩展、完整图谱三组验收集。"
    },
    {
      "bug_id": "BF-050",
      "verdict": "confirmed",
      "confidence": "high",
      "mapped_blue_id": null,
      "evidence": "03 :782 MEM-T06 标题“对 Jev / 云端 LLM / 云端 TTS 零字节外发”，断言仅列举 api.typesafe.ai 与 api.us.typesafe.ai；04 :205-216 EgressEnvelope 含 sessionID；05 :253-264 Cron 任务无会话继承规则",
      "rebuttal": "蓝方 Round 1 未覆盖。用例名承诺三类目的地，断言只观察 Jev 两个域名——其他目的地计数器取任何值结果相同，不能提供所标覆盖；跨回合、Cron、关怀与子任务如何继承 sessionID 亦未规定。建议以 sessionID 与任务父子关系组织用例，对每类目的地独立断言调用数与字节数。"
    },
    {
      "bug_id": "BF-051",
      "verdict": "confirmed",
      "confidence": "high",
      "mapped_blue_id": null,
      "evidence": "03 :417 “Slot 3（USER.md，云端仅放行显式 [L1]/[L2] 行且须过 .personaContract/.redactedSummary 白名单）”；04 :311 “.personaContract … 不含 USER.md/MEMORY.md”；04 :337-340 例外仅允许单元素来源集",
      "rebuttal": "蓝方 Round 1 未覆盖。同一条用户标记为 L2 的偏好，按 03 可进前缀候选、按 04 即便已审核也不可行；若再混入本轮用户文本，来源并集不符合任何单元素例外。建议统一按文件 × 目标列出前缀构造条件，USER.md 排除在 personaContract 外，未定义组合回退本地。"
    },
    {
      "bug_id": "BF-052",
      "verdict": "confirmed",
      "confidence": "high",
      "mapped_blue_id": null,
      "evidence": "WorkflowContracts.swift:75-77 PanelRouter.commandModes 仅 /svc /port /tool @bot；:83-99 bareCommandPrefix 无 /ask /do /cron /web；:114-131 未匹配前缀落入 PanelRoutingResult(mode: .clipboard)；QuickCommandPanel.swift:53-62 QuickCommandRouter.route 直接转调 PanelRouter.route、:751 裸前缀展开亦依赖 bareCommandPrefix；PRD :162 把目标文件写成 QuickCommandPanel.swift",
      "rebuttal": "蓝方 Round 1 未覆盖。实际分派入口在 DevPilotCore 的 PanelRouter 而非 PRD 所指文件；/ask + 文本返回 clipboard 模式，裸 /cron 得到 nil 不展开。两个入口（route 与 bareCommandPrefix）都需覆盖。建议在 Core 以功能开关注册成对前缀处理，或为两个入口注入同一解析器；分别覆盖开启、关闭、输入法组合与剪贴板搜索锁定。"
    }
  ],
  "summary": { "total": 52, "confirmed": 52, "false_positive": 0, "disputed": 0 }
}
```

---

## 2. 复核方法与证据边界

- **独立复现环境**：`~/miniconda3/bin/sqlite3` 3.51.0（与红方同版本），`:memory:` 库，合成标记 `bluemarkerxq7`，DDL 原文取自 03 `:56–65, :72–270`。未落盘任何用户数据。
- **源码直读**：`GatewayTransport.swift:140–175`、`GatewayHTTPReader.swift:40–77`、`OpenAICompatibleGateway.swift:8–20, :245–280`、`GatewayTLSTransport.swift:48–58`、`WindowLayoutAXEngine.swift:845–865`、`GlobalHotKeyRegistry.swift:170–185, :290–310, :368–386, :565–580, :696–710`、`SmartBreakController.swift:480–520`、`SettingsWindowController.swift:650–690, :833–845, :1084–1102`、`NativeSettingsHarness.swift:315–327`、`QuickCommandPanel.swift:50–64, :745–755`、`WorkflowContracts.swift:74–132`、`ClipboardMCPServer.swift:570–605`、`build-app.sh:1–12, :36–46, :80–86`、`smoke.py:15–30`、`LICENSE:550–562`。
- **规范直读**：`smart-break.md:42–51, :159–174`、`local-llm-and-organizer.md:83–86`、`ui-design-system.md:151`。
- **外部核实**：仅 BF-046 的 OmniParser 模型卡（HuggingFace 指定修订），其余 TypeSafe 线上契约（BF-043 `usage` 必填）沿用红方引用、未独立核实。
- **未执行**：Swift 6 类型检查（与红方同受只读沙箱限制）；真机 UI / TCC / UDS / WebKit / AX 测试；`vec0` 扩展加载。
- **未读取**：`.env` / `auth.json` / Keychain / cookies / 凭据目录 / 私有日志。

---

*蓝方 Round 2 交叉质询完毕。建议协调者以 `BL-001..036 ∪ BF-001..052` 为完整缺陷面，优先处理 6 项 MVP 阻断级：BF-001（三道白名单）、BF-012（遗忘事务 v1 不可执行）、BF-014（FTS5 残留）、BF-022（预设超预算）、BF-002（Retry-After 丢失）、BL-008（PetKit 口型矛盾）。*
