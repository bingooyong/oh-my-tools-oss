# Stage 3 · 独立裁判裁决台账（Pattern 11 · GLM-5.4 vs GPT-6.3-Astra）

> **仲裁模式**：`Pattern 11 对抗审计（Adversarial Audit）` —— 跨厂商异构双盲 + 原地交叉质询 + 第三厂商独立裁判  
> **基准提交**：`main` @ `68a5c79ec6ca929459f9740087ecec3096e54c43`  
> **裁决结论**：**`REVISE` → 定向修订文档后可进入 `MVP-01` 编码**（上一阶段 `06-critic-review.md` 的 `APPROVED` 仅完成了跨文档一致性收口，未触及真实源码传输链、`EgressGate` 单槽 actor、FTS5 残留与 SQLite 所有权等结构性阻断）。

---

## 1. Orca 执行回执（Verified Receipts）

- **Orca 版本 / Run ID**：Orca `1.4.329` · `run_e9efd97fde25`
- **协调者句柄**：`term_97a7b893-0014-4bfb-84ce-af2da47abeee`（`companion-audit-coord`）
- **实时模型探测**：Stage 0A 实测本机未安装 `pi`，由 **`zcode`** 承载 GLM 家族；**`codex`** 承载 GPT 家族；协调者（**Gemini**）担任第三独立厂商裁判。

| 角色 | Orca Agent & `--model` | Effort | Round 1 Dispatch / Task | Round 2 Dispatch / Task | 产出文件 |
| --- | --- | --- | --- | --- | --- |
| **蓝方（Blue · Defender）** | `zcode` · `account:zai-individual-coding-plan/GLM-5.4` | 默认（CLI 拒绝 `--effort high`） | `ctx_bcce284b40b6` / `task_e05ce9b53c08` | `ctx_e1632f4fda3b` / `task_de6240207205` | `rounds/02-round1-blue.md`、`rounds/04-round2-rebuttal.md` |
| **红方（Red · Bug-Finder）** | `codex` · `gpt-6.3-astra` | `high` | `ctx_ee57d5d81f8d` / `task_d44f63a42a2a` | `ctx_cfbbe295261d` / `task_1972e0db0958` | `rounds/03-round1-red.md`、`rounds/05-round2-audit.md` |
| **独立裁判（Referee）** | Antigravity Coordinator（Gemini） | — | — | Stage 3 独立复核与机器重算 | 本文档 `adversarial-audit-ledger.md` |

---

## 2. 机器重算汇总统计（Recomputed Totals）

全部数字由协调者通过 Python 脚本直接解析 `03-round1-red.md`、`04-round2-rebuttal.md`、`05-round2-audit.md` JSON 块重算核对：

| 审计批次 | 总条数 | High (10) | Medium (5) | Low (1) | 分数 | 裁判裁决状态 |
| --- | ---: | ---: | ---: | ---: | ---: | --- |
| 红方 Round 1（`BF-001`–`BF-052`） | `52` | `11` | `37` *(校准前 38)* | `4` *(校准前 3)* | `299` *(原 303)* | 全部 `valid`（同意 `BF-025` 降为 `low`；蓝方 `52/52 confirmed`，45 高置信 / 7 中置信） |
| 蓝方 Round 1 独有增量（`BL-*`） | `36` | `1` *(valid 独有)* | `10` *(valid 独有)* | `4` *(valid 独有)* | — | **`15 valid`**、`13 duplicate`、**`5 needs-decision`**、**`3 invalid`** |
| 红方 Round 2 新增（`BF-R2-001`–`010`） | `10` | `0` | `8` | `2` | `42` | 全部 `valid` |
| **去重后有效缺陷总计** | **`77`** | **`12`** | **`55`** | **`10`** | **`341`（红方校准口径）** | 全部映射至下方文档修订清单（`rounds/*` 保持冻结） |

- **分类统计（`BF-001`–`052`）**：`architecture: 18`、`consistency: 12`、`concurrency: 7`、`privacy: 6`、`sqlite: 6`、`ui: 2`、`license: 1`
- **分类统计（`BF-R2-001`–`010`）**：`sqlite: 3`、`consistency: 3`、`architecture: 2`、`concurrency: 1`、`ui: 1`
- **蓝方 `52` 条 JSON 映射勘误**：`04-round2-rebuttal.md` 实际映射到 `17` 个不同 `BL` 编号、含 `7` 条独立复现标记（原台账为 16 / 7，蓝方正文为 17 / 8，见 §9 重算）。
- **独立裁判直接源码复核锚点（均经 `read_file` 核实）**：
  - `GatewayTLSTransport.swift:108–139`：独立硬编码 `GET -> models / POST -> chat/completions` 且 `POST` 强制 `headers.count == 3`（含 `Accept`）
  - `LoopbackLocalGatewayTransport.swift:122–140`：独立硬编码 `resource` 及 `request.body.count <= GatewayLimits.maxRequestBytes`（16 KiB）
  - `GatewayContracts.swift:470–569`：`EgressGate` 为具体 `actor`（单槽 `private var flight: Flight?`）、`EgressLease`/`GatewayRequestApproval` `init` 为 `fileprivate`、`:525` 硬限 16 KiB、`:527–531` 硬编码路径
  - `GatewayHTTPReader.swift:47–59`：响应头白名单不含 `retry-after`，非 2xx 直接丢弃头与正文仅返 `statusCode`
  - `WorkflowContracts.swift:136–161`：`SensitiveClass` 仅有 `standard`/`strict`，`ActionOrigin: String` 为原始值枚举（不可带关联值）

---

## 3. 12 项 High 级结构性阻断与裁决（必改清单）

| ID | 领域 / 阶段 | 缺陷摘要与实证 | 归属文档 | 最小收敛修复方案 |
| --- | --- | --- | --- | --- |
| **`BF-001` / `BL-001`** | Jev 出站 · `MVP-02` | Delta 只改 `EgressGate.acquire`，漏改 `PeerBoundGatewayTransport` (`GatewayTransport.swift:153–163`) 与 `GatewayTLSTarget` (`GatewayTLSTransport.swift:108–129`)，且 `01` 缺 `Accept` 头 → **两区 Jev 请求 100% 发送失败** | `01`, `04`, `PRD` | 将端点操作模式贯穿请求 / `PeerBoundGatewayTransport` / `GatewayTLSTarget`，共用精确资源表；补齐 `Accept` 头与两区 `wireBytes` 正例离线测试 |
| **`BF-004` / `BL-024`** | Jev 并发 · `MVP-02` | `EgressGate` 为单槽具体 `actor`（非协议），`EgressLease`/`GatewayRequestApproval` 为 `fileprivate`；只建一个新实例只能隔离 LLM，第 2 个并发 Jev 即 `.busy` | `01`, `04`, `PRD` | 明确采用 **4 个单槽 `EgressGate` 组成的池**（绑定槽与 lease）或在 `GatewayContracts.swift` 内实现多槽并发；移除“协议兼容实现”误称；补 4 并发 + 第 5 个溢出测试 |
| **`BF-005`** | Web Search / TTS · `V2-01` | `04` 强制全部出站走 Gate，但操作模式仅有 OpenAI 和 Jev，未定义搜索/云端 TTS 的操作、地址、头与响应契约 | `04`, `PRD` | 按实际启用服务单列操作、端点、头与响应契约；未适配服务在 UI 保持不可用/关闭 |
| **`BF-008` / `BL-004`** | 轨道 B 48 KiB · `V2-02` | `GatewayLimits.maxRequestBytes` (16 KiB) 被 `OpenAICompatibleGateway.swift:11–16`、`GatewayContracts.swift:525`、`LoopbackLocalGatewayTransport.swift:133` 多处硬限，单改 `validateCompanionLocalInput` 不可达 | `03`, `04`, `PRD` | MVP/V1 统一声明端到端 **16 KiB**；轨道 B `48 KiB` 明确仅在 V2 同步改造本机消息/审批/loopback 传输预算后开放（含 20 KiB 单条/多条回归） |
| **`BF-012`** | 遗忘事务 · `MVP-04` | MVP/纯 FTS5 降级模式未建 `memory_vec`/`embedding_cache`/`relations`，硬执行全表 `DELETE` 会因缺表失败 | `03`, `PRD` | 按已安装迁移版本与扩展能力动态装配遗忘事务（必要表缺失报损坏，可选表未安装则跳过）；分别测试 `v1`/`v2`/缺扩展/`v3` |
| **`BF-013`** | 遗忘残留 · `MVP-04` | 删除 `memory_items` 后仍保留可被夜间 Reflection 重新整理的对话原文 `turn_events` 与孤立实体名称 | `03`, `PRD` | 记录记忆 ↔ 轮次 ↔ 实体来源关系；遗忘事务按范围删/改原文、清孤立实体并使旧提案失效，验收覆盖下一次 Reflection |
| **`BF-014`** | FTS5 擦除 · `MVP-04` | **双厂商 SQLite 3.51.0 独立实测复现**：仅设 DB 级 `PRAGMA secure_delete=ON` + `VACUUM` 后 `memory_fts_data` 仍残留 **2 个明文块**（开表级 `secure-delete` 对照组为 **0**） | `03`, `PRD` | 为两张 FTS5 表显式开启表级 `secure-delete`（兼容探测 + 旧版重建策略），`MEM-T10` 增加 `*_data` 块字节扫描，且诚实标明不承诺底层 SSD 介质擦除 |
| **`BF-022`** | 人设装配 · `MVP-05` | 三套内置模板按原文装配均超出 Slot 1 预算（实测三组为 `1852 / 1998 / 1847 B`，超 `Slot 1 = 1536 B`） | `03`, `PRD` | 定义确定性投影函数（仅注入语气/身份核心段落，视觉与音色元数据独立消费），为 3 套原始模板各加默认轨道成功装配测试 |
| **`BF-023`** | Prompt 封包 · `MVP-04` | 固定预留 `512 B` 无法覆盖 JSON 转义与多消息结构开销（中文/引号/换行/包裹标记膨胀） | `03`, `PRD` | 用真实发送编码器计算最终 serialized `Data` 字节，按既定顺序回收历史与召回槽位，仍超限显式报错并复用同一份 `Data` 发送 |
| **`BF-026`** | 急停时钟 · `V1-04` | 同步顺序执行锁存/撤调度/停声/杀进程/AX 清理无法统一满足 `< 300 ms` 上限 | `05`, `PRD` | 拆分两段时钟：首段**同步**完成锁存、撤调度、停采集与停播报（`< 300 ms`，不等待 AX/进程）；后台异步收敛子进程并独立记录回收完成时间 |
| **`BF-027`** | 异步退出 · `V2-01` | `applicationWillTerminate` 要求同步退出（`smart-break.md:159`），与 `DataConnector.shutdown() async` 冲突 | `04`, `PRD` | 将取消令牌与宿主持有资源释放拆为同步入口；退出前可等待阶段收敛 actor 工作，终止回调仅做幂等同步兜底 |
| **`BL-025`** | SQLite 所有权 · `MVP-04` | `PRD` §3 将 SQLite 放进 V1 才有的 Sidecar，而 `03` `MEM-INV-03` 放在 Swift `actor`，导致 MVP-04 无法脱离 Sidecar 验收 | `03`, `05`, `PRD` | **统一锁定 Swift 宿主 `actor` 为 SQLite 唯一连接所有者**，V1 Sidecar 仅收发检索/写入请求，MVP 无 Sidecar 即可独立跑通 `MEM-T01..10` |

---

## 4. 重点 Medium / Low 补充清单（均纳入定向修订）

- **网关、Jev 与安全（`01` / `04` / `05`）**：
  - `BF-002`：`GatewayHTTPReader.swift:47–59` 丢失 429 `Retry-After`，须单独保留并校验该头（仍丢弃正文）。
  - `BF-003` / `BL-014`：`SessionGatewayCredentials` 为私有类型且按 `baseURL` 摘要切键 → 改为注入公开 `GatewayCredentialStoring` + 独立 `InMemoryGatewayCredentialStore`（明确切区重新录入/清除）。
  - `BF-006` / `BL-009`：`.webSearchResult` 组合来源在所有阶段集合中都不可上云 → 当前收敛为**仅本机综合**（UI 明示），V2 再单立组合来源策略。
  - `BF-007`：`ActionOrigin` 实位于 `WorkflowContracts.swift:142` 且为 `String` 原始值枚举，`SensitiveClass` 仅 `standard`/`strict` → 保留原始值枚举，证明字段外置独立 DTO；修正 PRD Delta 表文件名。
  - `BF-009`：区分**发送前拒绝 / 熔断跳过（断言 0 字节）**与**已发送超时/429/5xx（断言 0 重试并回退）**。
  - `BF-010` / `BL-005`：明确 MVP/V1 个人记忆全 `L0` 时云端重排合资格数为 `0`，为包 1/2/3/6/7 补齐字段级来源表与首次发送告知（`BL-012`）及 `BL-023` 必填上下文快照（禁省略默认 clean）。
  - `BF-R2-009`：明确 System-2 启动不盲等非关键 Jev 包（设独立硬截止 / 旁路异步）。
  - `BL-006`：诚实披露 `Connection: close` 每次新建连接在跨境 `R=150 ms` 下 TCP+TLS1.3+首字节约 `490 ms` `[推导估算]`，要求分阶段测冷连与后台探测后再调默认超时。
- **SQLite、记忆与调度（`03` / `05`）**：
  - `BF-016` / `BF-017` / `BF-018` / `BL-028`：补齐 `memory_items` → FTS5 同事务双写触发/契约；`reflection_proposals` `CHECK` 补禁 `web_search`/`clipboard` 并校验 `trust_level`；统一 `decision_engine`、`source_kind`（含 `local_files`/`web_search`）、`voice_mode`（`BL-016`）双向映射；补库内 UTF-8 字节上限。
  - `BF-R2-001` / `002` / `003` / `004`：修正包 4 引用不存在的 `episodes` 表；确定低置信回退与淘汰的先后顺序；未来 schema 版本检测必须**先只读校验再切 WAL**；检查 `wal_checkpoint(TRUNCATE)` 返回码而非假设完成。
  - `BL-030`：锁定 `sqlite-vec >= v0.1.6`（`PARTITION KEY` 语法实测自 `v0.1.6` 引入）并在发布构建验证加载与缺失回退。
  - `BF-R2-005`：`schedules.json` 补跨重启错失一次补跑的 `lastFiredInstanceID` 记录。
  - `03:669` RRF 量纲勘误（红方 Round 2 指出）：原始 RRF 分约 `1/(60+rank) ≈ 0.016`，与 `[0,1]` 的 `jevNorm` 加权前必须做 **min-max/rank 归一化**。
- **形象、UI 与协议洁净度（`02` / `05` / `PRD`）**：
  - `BL-013` / `BL-022`：移除 `WKWebView` 非公开 `drawsBackground` KVC 依赖，改公开 `underPageBackgroundColor` 并在实机验透明合成；为崩溃重载加**单挂载周期总重试上限与退避**（防第 `0/61/122s` 无限重启）。
  - `BF-R2-006` / `BF-R2-007`：`AvatarAppearanceProfile` 补 `autoHideAtEdge` 存储字段；澄清 VRM 轻呼吸节能档与 `0 FPS` 验收口径。
  - `BL-018`：显式消费 `HEARTBEAT` 包 5 的 `suppress` 为**零展示、零播报**，统一 `badge_only` 等枚举别名。
  - `BL-026`：`google/embeddinggemma-300m` 官方 HuggingFace 元数据为 **`license=gemma`（非 Apache-2.0）**，按 D7 **移出已核准随包权重清单**（改标外置/待法务评估，默认随包/推荐主选保留 `Qwen3-Embedding-0.6B` Apache-2.0）。
  - `BL-020` / `BL-033` / `BL-034` / `BF-R2-010`：Settings 窄宽验证从无源 `760px` 补充覆盖真实最小窗口 **`720px`**（内容区约 `600pt` `[推导估算]`）；未排期提供方（`Qwen3-ASR`/`WhisperKit`/`Tavily`）在 UI 不呈现可用态；统一 0-TCC 禁用 API 规范表与实际扫描表；架构图不再笼统标整个 `DevPilotCore` 为“无网络”。
  - `PRD` 状态同步：文首与 §8 链接同步为 **`v1.1 Audited (Pattern 05 + Pattern 11 GLM/GPT)`**。

---

## 5. 驳回的 3 项无效指控（`invalid`）

| 编号 | 驳回理由与源码依据 |
| --- | --- |
| **`BL-010`** | “新增 `.redacted` 就会自动放行到云”不成立：`GatewayContracts.swift:407–409` 与 `:522–524` 仍双层硬拒非 `.userLiteral` |
| **`BL-021`** | “把 `==` 改成 `>=`”会导致 R3 同时满足“可点击”和“禁止提交”；应改用穷尽 `switch` 表达互斥风险动作 |
| **`BL-035`** | `verify-pet-companion.py:79–105` 仅递归扫包和 App 顶层 `Pet*` 前缀 Swift 文件，并不要求所有新文件必须以 `Companion` 开头 |

---

## 6. 审计时隔离的五项决策（`needs-decision`）

以下为历史建议，最终裁决见 §9。

| 编号 | 决策事项 | 推荐默认值 `[待业务拍板]` |
| --- | --- | --- |
| **`BL-002`** | 本机 Embedding 执行位置（进程内 / Sidecar / 现有 `LoopbackLocalGatewayTransport` 扩展 `/embeddings`） | MVP 仅 FTS5；V2 优先放 Sidecar（进程内 `llama.cpp` 备用） |
| **`BL-007`** | `taintedByL0` 跨重启会话边界与自动清理语义（显式新建 vs 闲置 N 分钟自动新建） | **显式新建/清空确认**（不静默自动清污点） |
| **`BL-008`** | 像素桌宠四档口型同步（RMS）排期（MVP 仅复用现有 `PetPhase` vs V1/V2 扩 `DevPilotPetKit` 包格式） | **MVP 仅复用现有 `PetPhase`**，零改 `DevPilotPetKit` |
| **`BL-027`** | Gmail `gmail.readonly` 上线范围（纯个人本机自用 vs 公开分发评估 Google Restricted Scope 要求） | 先完成纯本机数据流核定再启 Gmail，优先标准 JMAP/IMAP |
| **`BL-036`** | 双 `Esc` 全局作用域、R1 无人值守排队/拒绝规则、Top-8/心跳样本口径 | 待与 D6 一并在 MVP-07 / V1-04 实现前确认 |

---

## 7. 冻结审计轮次 SHA-256 校验和

| 冻结文件 | SHA-256 |
| --- | --- |
| `rounds/00-baseline-snapshot.md` | `ad16839d6c265da932997d896ab7772262edae2ac6ab08df22a76eff37ab7acd` |
| `rounds/01-spec-blue.md` | `d2176aafaf7ab2ec66df3eedce73889e017225717a5e2be7089760dff8548200` |
| `rounds/01-spec-red.md` | `0b9d7177da9a9b433de4cf8acf74f727b873b905fe32db528b1d9bda70d6d945` |
| `rounds/02-round1-blue.md` | `97274ea96764f03e0318592fe9ccae216b87615cfd203ff861d5b9eab76dcdbc` |
| `rounds/03-round1-red.md` | `aa52c8398311df5b170ea2d15a12b17bb962b4993a308be032c4b992534ac613` |
| `rounds/04-round2-rebuttal-body.md` | `faa6a471f038bc1cb30de6446c194b67e575fb90ca30b7c2681ff0ba7da49bc9` |
| `rounds/04-round2-rebuttal.md` | `59fad47b4206037350875234d3d97b061073f997a4419cc5501b33110f7be8dc` *(提交前已脱敏 `~/` 本地路径，原审计时 `fc027af0df3291a3fa1935e0d4af64d05c3a17edcddd194dc61baf10328f6158`)* |
| `rounds/05-round2-audit-body.md` | `82b03eff78c65b02c005b29a7693fe4b90b72ac6cd02342f7e5b5770781d111a` |
| `rounds/05-round2-audit.md` | `d9cb657a45756a50a2b4d1a63f1095c23c9b625e98003aec49037ae62152f15a` |

---

## 8. Stage 3 修订后文档校验（历史快照）

- 全部 9 份 `rounds/*` 冻结文件 SHA-256 复测 **100% 未变更**。
- `06-critic-review.md` 保持未变更：`b8dfeb0a15bf2a727ce9c4cd776910e4aca5a02991c5c80b5bfebfea3dc794d0`。
- `apps/mac-devpilot/` 源码零改动。
- 经 Stage 3 并行修补（`#40`–`#44`）后的最新设计文档 SHA-256：

| 已修订文档 | 新 SHA-256 |
| --- | --- |
| `01-jev-decision-engine.md` | `f3ca9eae61eeaa96e8a59c3fb8298fd3b548307d4adec19a5c3e46e9e70ca464` *(提交前已脱敏 `~/` 本地路径)* |
| `02-configurable-avatar-and-voice-spec.md` | `be91396e39826b0766390f2cd67e6ed4f2240937be4f252c4552f5184eedc6f5` |
| `03-memory-persona-spec.md` | `222c4a5abc92193c938ce45488b5e3699286daefc6640c01e312ec06a4d0143a` |
| `04-connectors-egress-spec.md` | `d197dd134eb591403c2896b3dc1edf7ebb61b28fa15fb087cb42d19b4583e952` |
| `05-ui-and-task-architecture.md` | `cf0547e47acf3c4d925a3714170580a622c256411a1d6265ad6cf3bc40581a0c` |
| `PRD.md` (`v1.1 Audited`) | `8306001f0335f62955e3706abbfc58f6b21d4062306a2b0ea7f350a9fc3f04d7` |

---

## 9. 2027-01-01 定稿与工程阶段交接

用户授权按 JEV 裁决并继续实施 MVP-01 至 MVP-08。原 Pattern 11 审计及 06 审阅结论保持原口径。下列两项为本次 Pattern 03 独立设计复核回执，运行编号为 `run_05bfbdbd27ac`，基线为 `e01145b2568a6431f547f7f19b9d7f3f87eab2d7`。两项均由 Codex `gpt-6.1-sol`、`xhigh` 执行。工程阶段按 Pattern 04 修正并复验。

| 复核 | Task / Dispatch | 采纳结果 |
| --- | --- | --- |
| UI 与自动化 | `task_a377753bd24c` / `ctx_d5958a214389` | 复用 PetPhase，Carbon 全局急停，双 Esc 限伴侣自有窗口，R3 仅人工接管 |
| 记忆与隐私 | `task_7da165031428` / `ctx_5703622a96e2` | FTS5 先行，持久保留会话污点，邮箱接入推迟，Gmail 暂缓 |

五项结论与取舍见 [PRD §9](../PRD.md)。裁决不会改变历史缺陷数量。按 §2 的 10/5/1 权重，红方校准后 299 + 42 = 341，蓝方独有 64，全部 77 项合计 405。蓝方 20 条非空映射中，BL-029 出现 3 次、BL-004 出现 2 次，其余 15 个编号各 1 次，共 17 个不同编号。独立复现标记出现 7 条。

在本目录执行 `python3 verify-audit.py` 可复核 §7 的九份冻结文件、下表七份当前文档及逐条校准、去重和权重。06 仍与 §8 字节一致。原审计源码行号仅对应实施前基线。工程测试与设计审计分开记录。

| 定稿文件 | SHA-256 |
| --- | --- |
| `01-jev-decision-engine.md` | `6d850a36e81243505ed0418b48989045a772e8318fcd7dd2fc2cc2ae49e6e2aa` |
| `02-configurable-avatar-and-voice-spec.md` | `a42534779488863f0c45a91c4f3554f63ddfa50766d67d1f7d1114585ae71e1b` |
| `03-memory-persona-spec.md` | `add7fb83a8fca54b1f7b6a5fb0bb7fab8a65a5ad22e0627cbeb69a0ff86cbc12` |
| `04-connectors-egress-spec.md` | `f32166ca70b67d09d4fdbb0da12ca006d17113f1cf87528783e6d99cdd7c099b` |
| `05-ui-and-task-architecture.md` | `acb4f101bd94dd155bc4182ff7a208240fd0b455c5ab845826f5d257549653cd` |
| `06-critic-review.md` | `b8dfeb0a15bf2a727ce9c4cd776910e4aca5a02991c5c80b5bfebfea3dc794d0` |
| `PRD.md` | `96d3265828c4ceb1fa8c0aaa5eb7e7598027c8805fc2726663508bcc8570a222` |
