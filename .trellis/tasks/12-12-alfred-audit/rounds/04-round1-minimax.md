# Round 1 独立审计（MiniMax-M4）— Alfred 文件搜索 / Workflows 与 OpenAI 网关

- 审计员：MiniMax-M4（独立只读审计）
- 日期：2026-12-12
- 任务 ID：`task_23ef44ba8599`（Orca dispatch `ctx_dd620071d557`）
- 范围：仅 `.trellis/tasks/12-12-alfred-file-search/` 与 `.trellis/tasks/12-12-alfred-workflows-openai-gateway/` 下的规划材料（`prd.md`、`design.md`、`implement.md`、`task.json`、`implement.jsonl`、`check.jsonl`、`research/**`）
- 基线：`.trellis/tasks/12-12-alfred-audit-baseline.md:1-9`（branch `main` / commit `1e0286bb6e8c3f38a2f7eb1c0d0c67edfcc51d91`）
- 边界：只读审计，未修改任何业务代码、规划材料或既有 `.qoder/**` 用户改动；仅新增本报告文件
- 聚焦维度：产品优先级、开源方案选型、协议兼容、运行时最小切片、验收可行性
- **结论：REVISE（4 High / 11 Medium / 5 Low 未闭环）**

---

## 0. 审计方法与证据核验

本轮对规划材料中的关键引用做了独立复核（只读），核验结果如下。这些核验用于区分“材料内部自洽”与“材料与仓库现状一致”。

| 核验项 | 方法 | 结果 |
| --- | --- | --- |
| 研究材料引用的源文件是否存在 | `wc -l` 逐个核对 | 全部存在；引用行号均在文件行数内（例：`ClipboardPanel.swift` 914 行、`MacDevPilotApp.swift` 228 行、`LoopbackHTTPProbeTests.swift` 211 行、`PHASE0-HANDOFF.md` 67 行、`DESKTOP-ASSISTANT-LOCAL-BOT-PLAN.md` ≥292 行） |
| `DESKTOP-ASSISTANT-LOCAL-BOT-PLAN.md:237-240` 的 trust class 条款 | 逐行读取 | 与 research 引用一致（三态 `EndpointTrustClass`、拒收 `:cloud` 与回环中继代理、无本地端侧模型则明示阻塞、绝不静默降级） |
| `DESKTOP-ASSISTANT-LOCAL-BOT-PLAN.md:262-267` 的阶段攻击面预算 | 逐行读取 | 与 research 引用一致（Phase 1a Outbound=0；Phase 1b Outbound=1 单 HTTPS、Inbound=0、Subprocess 增量=0、≤20 轮内存历史） |
| `ConfirmationArbiter` / `QuickCommandPanel` / `EgressGate` / `EndpointTrustClass` / `ActionOrigin` 是否已在源码实现 | `rg -l`（排除 `.trellis/`、`docs/`、`.qoder/`） | **0 命中**，与 research 的“仓库未发现”一致 |
| Phase 0 是否交付 `ConfirmationArbiter` | 读 `docs/mac-devpilot/PHASE0-HANDOFF.md:14-20`, `63-67` | Phase 0 仅交付 L1–L4；`QuickCommandPanel` 被列为 **Phase 1a 下一步**，未启动 |
| LiteLLM 许可证元数据（`design.md:17` 的 `NOASSERTION` 断言） | GitHub API `repos/BerriAI/litellm`（2026-12-12 读取） | **断言成立**：`license.spdx_id = NOASSERTION`、`pushed_at = 2026-12-12` |
| `nanobot` 指代 | GitHub API 仓库名检索（2026-12-12） | 至少 5 个同名仓库，许可证分别为 MIT / Apache-2.0 / AGPL-3.0 / GPL-3.0，**无法据 `design.md:17` 确定被评估对象** |
| REA 许可证留痕 | 读 `research/codex-file-search.md:61` | 已留痕（MIT + 读取日期），并明确“只分析自己拥有或获授权的软件” |

**证据质量正面结论**：两份 research 的引用行号、事实/推断/未验证分层（`research/codex-file-search.md:115`, `154-162`；`research/codex-repo-architecture.md:55-61`, `82-83`）质量较高，未发现伪造引用。本轮 High/Medium 问题集中在 **design/implement 与已签署规划合同、仓库现状之间的落差**，而非 research 造假。

---

## 1. High 风险（阻断进入实现）

### H-01 `ConfirmationArbiter` 被当作“既有”依赖，但源码不存在且无实现归属

- 证据：
  - `.trellis/tasks/12-12-alfred-workflows-openai-gateway/design.md:9` — “高危动作进入既有 ConfirmationArbiter，Return 不能绕过确认”
  - `.trellis/tasks/12-12-alfred-workflows-openai-gateway/implement.md:22` — “依赖 Phase 0 secret scanner/redactor 和现有 CommandPolicy/ConfirmationArbiter”
  - 反证：`.trellis/tasks/12-12-alfred-workflows-openai-gateway/research/codex-repo-architecture.md:13`, `:66` — “当前 App 只有服务停止/端口确认状态，没有全局 arbiter（符号扫描：仓库未发现）”
  - 反证：`docs/mac-devpilot/PHASE0-HANDOFF.md:14-20`（Phase 0 仅 L1–L4）、`:63-67`（`QuickCommandPanel` 属 Phase 1a，尚未启动）；`docs/mac-devpilot/DESKTOP-ASSISTANT-LOCAL-BOT-PLAN.md:264` 把 `ConfirmationArbiter` 列为 Phase 0 交付项，但 Phase 0 未交付
  - 本轮独立复核：`rg -l ConfirmationArbiter`（排除 `.trellis/`、`docs/`、`.qoder/`）→ **0 命中**
- 具体反例：实现者按 `implement.md` 执行时，阶段 1–4 没有任何一步构建或接入全局确认仲裁；`design.md:9` 的“Return 不能绕过确认”这条 P0 安全不变量因此没有承载组件。
- 影响：P0 安全门（`design.md:20`）缺少实现归属；Phase 1c 的提案卡闭环（`DESKTOP-ASSISTANT-LOCAL-BOT-PLAN.md:267`）失去前置。
- 建议：在 `design.md` 明确 arbiter 属本任务新建（或明确前置任务 ID + 交付判据），并在 `implement.md` 增加独立阶段与验收（单槽 `{owner, proposal}`、Esc/隐藏面板不取消已提交动作、Return 不提交、400ms 冷却）。

### H-02 网关 P0 切片缺少用户可达入口，且未声明对未启动 Phase 1a 的依赖

- 证据：
  - `.trellis/tasks/12-12-alfred-workflows-openai-gateway/design.md:4`, `:7`, `:20` — 定义了 runtime、触发器与 P0 范围，但**全文未出现任何入口/面板/命令词契约**（缺证；`design.md:7` 仅把“热键”列为触发器类型，不是用户入口契约）
  - `.trellis/tasks/12-12-alfred-workflows-openai-gateway/implement.md:13-16` — 阶段 3 的 UI 仅为“workflow 列表、导入、启停、运行状态、取消和调试摘要”
  - 上游要求：`docs/mac-devpilot/DESKTOP-ASSISTANT-LOCAL-BOT-PLAN.md:144-152`（`QuickCommandPanel` 以精确命令词加空格切 `/svc `/`/port `/`/tool `/`@bot `，普通文本回退剪贴板，`⌃Tab`/`⌘K`/Mode Chip 逃生）、`:265`（Phase 1a 交付该壳层）
  - 反证：`.trellis/tasks/12-12-alfred-workflows-openai-gateway/research/codex-repo-architecture.md:61` — “当前代码没有该面板或模式 router，只有剪贴板专用 panel”；`docs/mac-devpilot/PHASE0-HANDOFF.md:67` — Phase 1a 尚未创建任务
  - 对照：文件搜索任务至少声明了面板复用路径（`.trellis/tasks/12-12-alfred-file-search/design.md:12`）
- 具体反例：按现有 `implement.md` 交付后，用户只能在设置/列表界面触发 workflow；`@bot` 多轮问答这一 P0 能力没有任何键盘入口，也没有与剪贴板历史共存的模式仲裁（`plan:144-152` 明确要求普通文本如 `/etc/hosts`、`@gmail` 必须回退剪贴板）。
- 影响：P0 切片不可达；且若自行发明入口，将与 Phase 1a 的 `QuickCommandPanel` 契约冲突（两套面板/两套模式路由）。
- 建议：在 `design.md` 冻结入口契约（命令词、模式仲裁、逃生键、与 `ClipboardPanel` 的互斥），或显式把 Phase 1a 列为阻塞前置并写明其交付判据。

### H-03 文件搜索的 `/`、`~` 导航与“仅授权根目录”权限模型自相矛盾

- 证据：
  - `.trellis/tasks/12-12-alfred-file-search/design.md:4` — “第一阶段只搜索用户明确授权的根目录”
  - `.trellis/tasks/12-12-alfred-file-search/design.md:9` — “`FileSearchQuery` 解析 `/`、`~`、相对路径、`*` 前缀通配”
  - `.trellis/tasks/12-12-alfred-file-search/design.md:7` — `FileSearchRoot` 仅持有“用户选择的 URL”；`:18` — “不自动请求全盘访问”，首次使用经 `NSOpenPanel` 选择目录并持久化 security-scoped bookmark
  - 行为来源：`.trellis/tasks/12-12-alfred-file-search/research/codex-file-search.md:51` — Alfred 以 `/` 进入根目录、`~` 进入用户目录
  - 未决产品决策：`.trellis/tasks/12-12-alfred-file-search/research/codex-file-search.md:161` — “用户希望支持的默认根目录、排除目录和是否允许全盘搜索；这些是产品决策，当前源码没有答案”
- 具体反例：用户仅授权 `~/Projects`。输入 `/` 时，`design.md:9` 要求按根目录导航解析，但 `/` 不属于任何 `FileSearchRoot`；实现只有两种出口——枚举 `/`（违反 `design.md:4` 与 `:18`）或报错/空态（违反 `design.md:9` 的解析承诺）。`~` 同理（用户主目录整体未授权）。
- 影响：MVP 权限边界、索引范围、性能预算（`design.md:21` 的 10 万文件树假设）与验收矩阵全部依赖这个未决选择；`research/codex-file-search.md:130` 的“根目录外 URL 必须拒绝”与 `:128` 的 `/`、`~` 解析用例直接冲突。
- 建议：在 `design.md` 明确 `/`、`~` 在 MVP 的语义（例如：仅当对应目录已被显式授权时才解析，否则返回 typed `rootNotAuthorized` 并引导授权），并把“是否允许全盘/主目录”升级为待签署产品决策（对应 `research:161`）。

### H-04 网关 trust class 规则弱于已签署的 Q-02 安全合同，Strict 门禁按现设计无法达标

- 证据：
  - `.trellis/tasks/12-12-alfred-workflows-openai-gateway/design.md:12` — “只允许 HTTPS 或明确的本机 onDevice endpoint，禁止自动跟随跨主机重定向”；`:14` — “剪贴板、日志、截图上下文默认只允许 onDevice trust class，普通自由问答才可使用用户授权的外部网关”
  - 已签署合同：`docs/mac-devpilot/DESKTOP-ASSISTANT-LOCAL-BOT-PLAN.md:238` — 端点必须经用户**显式分类**为 `onDevice`/`privateGateway`/`publicCloud`；`:239` — `Info.plist` 只允许 `NSAllowsLocalNetworking`，严禁 `NSAllowsArbitraryLoads`；`:240` — Strict 模式**拒收带 `:cloud` 远程标签的本地 Ollama 或回环中继代理**，**若无可用本地端侧模型则明示阻塞报错引导配置，绝不静默降级至云端**
  - 硬门禁：`docs/mac-devpilot/DESKTOP-ASSISTANT-LOCAL-BOT-PLAN.md:266` — “Strict 模式对 `:cloud` / 无宣言本地转发拦截率 100%”
  - 缺口：`design.md:12`、`:14` 均未包含回环中继代理拒绝规则、`:cloud` 标签拒绝规则、无 onDevice 端点时的阻塞语义、`Info.plist` 约束，也未定义 trust class 由谁分类、是否可被 endpoint 变更失效
- 具体反例：用户把 `http://127.0.0.1:11434`（转发到云端的回环中继）标记为 `onDevice`；仅按 `design.md:12`/`:14` 实现时该请求会被放行，因为设计里没有任何“回环中继/`:cloud` 标签”判定，`plan:266` 的 100% 拦截门禁无法通过（`research/codex-repo-architecture.md:71` 也记录了同一威胁 `SEC-018`）。
- 影响：P0 的脱敏与出站审查（`design.md:20`）在最敏感路径（剪贴板/日志/截图）上可被绕过；且 `implement.md:10` 仅写“实现 baseURL 校验、trust class”，无对应 negative case 验收（`implement.md:19` 的 “policy negative cases” 未列具体用例）。
- 建议：把 `plan:238-240` 的四条规则逐条写入 `design.md`（分类主体、回环中继/`:cloud` 拒绝、无 onDevice 时阻塞不降级、`Info.plist` 约束），并在 `implement.md`/`check.jsonl` 增加可执行的 negative 用例与 100% 拦截门禁。

---

## 2. Medium 风险

### M-01 开源方案选型无证据留痕，且 `prd.md` 的待研究项未被回答

- 证据：`.trellis/tasks/12-12-alfred-workflows-openai-gateway/prd.md:14`（待研究：开源 bot/workflow runtime 的许可证、沙箱、取消、并发和导入格式）；`.trellis/tasks/12-12-alfred-workflows-openai-gateway/design.md:17`（LiteLLM `NOASSERTION`、Flowise/n8n 体量、nanobot 需单独审核、“第一阶段不引入第三方 runtime”）
- 缺证：两个任务的 `research/**` 中**没有任何开源方案调研文件**（仅 `codex-file-search.md` 与两份 `codex-repo-architecture.md`）；`implement.jsonl:1-5`、`check.jsonl:1-3` 也未引用任何外部仓库证据
- 本轮核验：`design.md:17` 的 LiteLLM `NOASSERTION` 断言**成立**（GitHub API 2026-12-12），但仓库内无 URL/日期/读取方式留痕；而 `nanobot` 至少存在 5 个同名仓库（MIT / Apache-2.0 / AGPL-3.0 / GPL-3.0），`design.md:17` 未指明评估对象，“需单独审核许可证”无法执行
- 未回答项：`prd.md:14` 的沙箱、取消、并发、导入格式四项在 `design.md:17` 中均无结论（只有“体量超出本地 MVP”这类定性判断）
- 影响：选型结论（不引入第三方 runtime）方向保守、风险低，但 PRD 待研究项未闭环，且后续若有人依据 `design.md:17` 反向引入第三方组件，缺少可复核的许可证与运行时边界证据
- 建议：新增 `research/oss-runtime-selection.md`，逐个候选记录仓库 URL、许可证 SPDX、读取日期、沙箱/取消/并发/导入格式四项结论与“不采纳”理由；`nanobot` 必须写明 `owner/repo`

### M-02 OpenAI 协议最小面未冻结，且 design 与 implement 的协议范围不一致

- 证据：`.trellis/tasks/12-12-alfred-workflows-openai-gateway/design.md:12`（协议模式 `chatCompletions|responses`、能力探测 `/v1/models`、“Responses endpoint”、SSE 处理 event/data/多行/终止/断流/取消）；`.trellis/tasks/12-12-alfred-workflows-openai-gateway/implement.md:10`（阶段 2 只实现“OpenAI Chat Completions adapter 和 SSE 解码”）
- 不一致：`responses` 协议模式与能力探测在 `implement.md` 的任何阶段都没有交付步骤（缺证）；`prd.md:9` 已把 “SSE/Responses 能力探测” 列为已确认需求
- 协议面缺证（`design.md` 全文未定义）：baseURL 与 `/v1` 的拼接规范化（用户填 `https://h/v1` 与 `https://h` 两种写法）、认证头与组织/项目头、错误分类（`research/codex-repo-architecture.md:49` 明确 “gateway error taxonomy 仓库未发现”）、Responses 事件模型与 Chat Completions 增量结构的差异、tool/function 调用与结构化输出是否支持、`usage`/token 计量、模型列表响应形状与能力缓存失效条件、探测失败时的降级语义
- 具体反例：用户把 baseURL 配成 `https://api.example.com/v1`，实现若按 `design.md:12` 字面拼接 `/v1/chat/completions` 将得到 `/v1/v1/chat/completions`；设计未规定规范化规则，也未规定探测失败是否回退到另一协议模式
- 建议：在 `design.md` 冻结“最小协议面”清单（路径规范化、认证、错误分类、事件模型、是否支持 tool 调用、探测与降级语义），并让 `implement.md` 与 `prd.md:9` 对齐（要么 P0 只做 Chat Completions 并把 `responses` 移出 `design.md:12`，要么在阶段 2 明确交付 Responses adapter 与探测）

### M-03 会话/历史生命周期在设计中缺失（≤20 轮、内存、一键清空、不落盘）

- 证据：上游合同 `docs/mac-devpilot/DESKTOP-ASSISTANT-LOCAL-BOT-PLAN.md:266`（内存 ≤20 轮会话历史、一键清空、不落盘）；`.trellis/tasks/12-12-alfred-workflows-openai-gateway/research/codex-repo-architecture.md:70`, `:82`（20 轮内存上限与 clear 属应覆盖测试）
- 缺证：`.trellis/tasks/12-12-alfred-workflows-openai-gateway/design.md:7` 只定义 workflow run（run ID、状态、取消原因、节点状态、审计摘要、bounded output），`:14` 仅提到“Workflow 历史”不保留凭据；**全文无会话/轮次/内存历史上限/清空/落盘策略**；`implement.md:3-19` 无对应步骤
- 具体反例：实现者没有任何依据决定多轮 `@bot` 上下文保留多少轮、是否落盘、用户如何清空；而 `plan:266` 把“≤20 轮、一键清空、不落盘”列为 Phase 1b 硬门禁（内存漂移 `R-05`）
- 建议：在 `design.md` 增加 session 契约（轮次上限、内存 only、清空入口、退出清理、与 workflow run 历史的边界），并在 `implement.md` 阶段 2/3 增加对应步骤与测试项

### M-04 单飞并发 1 与多触发器并存，缺排队/丢弃/合并策略

- 证据：`.trellis/tasks/12-12-alfred-workflows-openai-gateway/design.md:7`（触发器含关键词、热键、剪贴板/文件事件、定时器）；`:9`（“runtime 单飞默认并发 1，支持取消、超时、背压和应用退出清理”）
- 缺证：未定义并发 1 下的排队上限、溢出策略（丢弃/合并/拒绝）、触发器饥饿保护，以及“背压”对事件触发器的具体含义
- 具体反例：一次长耗时模型调用占满单飞槽时，剪贴板事件触发器与定时器触发器如何处理未定义；若直接拒绝，则用户无感知地丢失自动化；若排队，则无上限队列与 `plan:266` 的内存预算冲突
- 建议：冻结队列语义（每触发器独立有界队列、溢出即显式丢弃并记审计摘要、模型调用与确定性动作用不同槽位）

### M-05 manifest 导入的权限声明审批语义与来源信任未定义

- 证据：`.trellis/tasks/12-12-alfred-workflows-openai-gateway/design.md:7`（manifest 含权限声明与超时）、`:9`（严格解码、大小/节点/边/变量上限、未知字段拒绝、版本迁移；“导入 manifest 不能改变命令策略、终止确认、网络信任或凭据访问规则”）
- 缺证：导入时权限声明由谁在何时批准（导入即授予 vs 首次运行授予）、是否需要逐项确认、manifest 来源信任与签名/来源校验、导出是否携带权限声明与敏感默认值，均未定义
- 具体反例：一个声明“剪贴板事件触发 + 外部网关调用”的导入 manifest，在 `design.md:9` 的规则下既不改变网络信任也不改变凭据规则，但它组合出的数据流（剪贴板 → publicCloud）恰好绕过 `H-04` 的敏感上下文限制；设计未要求导入期对“触发器 × 权限 × trust class”组合做审批
- 建议：冻结导入审批契约（权限声明逐项确认、敏感组合显式拒绝或降级、导入来源记录与可撤销），并纳入 `implement.md` 阶段 1/3

### M-06 文件搜索性能门禁缺少可复现的测量协议

- 证据：`.trellis/tasks/12-12-alfred-file-search/design.md:21`（本地 SSD、10 万 synthetic 文件树、首批 20 条 p95 ≤ 300ms、增量 p95 ≤ 100ms、并发 2–4、channel 256、预览 4MiB/256KiB、缓存 64MiB；“预算属于验收门槛，需在实现后以实测报告确认”）；`.trellis/tasks/12-12-alfred-file-search/implement.md:7`（阶段 1 只用 synthetic root，不接真实用户目录）、`:16`（阶段 3 “独立记录…大目录性能门禁”）
- 缺证：未定义 10 万文件树的生成方式（目录深度、文件名分布、类型分布）、p95 的样本量与统计方法、冷/热缓存口径、测量机器规格、CI 是否执行该门禁、由谁签署实测报告
- 反证：`.trellis/tasks/12-12-alfred-file-search/research/codex-file-search.md:115` 明确这些数字是“建议…属于推断”，`:162` 把“真实目录规模、用户可接受的首次索引时间、内存上限”列为未验证项
- 具体反例：同一实现，在冷启动 + 慢速外接卷与热缓存 + 本地 SSD 上 p95 可相差数量级；没有口径的“p95 ≤ 300ms”既不可证伪也不可复现，验收时必然出现争议
- 建议：在 `design.md` 或新增 `research/perf-protocol.md` 冻结夹具生成规则、样本量（如 ≥30 次）、冷热口径、机器规格与报告格式；未冻结前把该门禁标注为“待定口径”，不作为完成判据

### M-07 索引结构、内存占用与跨重启持久化未决，但设计已隐含持久化

- 证据：`.trellis/tasks/12-12-alfred-file-search/design.md:7`（`FileSearchRoot` 持有“索引版本”）、`:8`（默认 provider 为有界异步目录枚举）、`:21`（增量查询 p95 ≤ 100ms、结果缓存 ≤ 64MiB）；`.trellis/tasks/12-12-alfred-file-search/implement.md:11`（设置含“索引状态和重建操作”）
- 缺证：未定义索引数据结构（内存全量 / 分页 / 磁盘）、10 万条索引的内存预算、索引版本迁移与损坏处理、是否跨重启持久化、重建触发条件与耗时上限
- 反证：`.trellis/tasks/12-12-alfred-file-search/research/codex-file-search.md:121`（索引持久化应有最大条数/字节数、版本号、重建耗时统计）、`:152`（索引库未知版本/损坏应只读保留并提供显式重建）、`:162`（是否需要跨重启持久化索引属未决）
- 具体反例：“索引版本”字段 + “重建操作”已暗示存在持久化索引，但 `design.md:8` 的 provider 只描述枚举；若实现为每次打开面板重新枚举，则 `design.md:21` 的增量 p95 ≤ 100ms 与 10 万文件树假设不成立；若实现为持久化，则缺少版本/损坏/迁移契约（`research:152`）
- 建议：明确 MVP 是否持久化索引；若持久化，冻结 schema 版本、损坏只读保留、显式重建、条数/字节上限与内存预算；若不持久化，删除 `design.md:7` 的“索引版本”并重算性能预算

### M-08 键盘交互契约缺失（PRD 明确要求）

- 证据：`.trellis/tasks/12-12-alfred-file-search/prd.md:18`（规划验收要求明确“键盘交互”）；`.trellis/tasks/12-12-alfred-file-search/design.md:12`（仅声明“复用 ClipboardPanel 的 AppKit 面板生命周期、焦点恢复和输入法兼容模式”，无按键契约）；`.trellis/tasks/12-12-alfred-file-search/implement.md:12`（“增加路径导航、上下/左右/Return/Escape、预览和焦点恢复”，仅列键名）
- 反证：`.trellis/tasks/12-12-alfred-file-search/research/codex-file-search.md:18`（需新增路径导航、右箭头进入目录、左箭头返回等按键契约；现有面板的键盘路由是剪贴板专用）、`:52`（`⌘⇧I` 预览开关、导航/打开文件夹按键可配置）、`:53`（文件缓冲区 `⌥↑/⌥↓/⌥←/⌥→/⌥⌫`）、`:132`（动作失败保持面板，成功按面板合同同步交还焦点）
- 具体反例：未定义 IME marked text 期间左右箭头是移动候选还是导航目录（`research:18` 指出现有面板在 marked text 时不拦截候选导航）、未定义 `⌘⇧I` 是否纳入 MVP、未定义预览键与目录进入键冲突时的优先级
- 建议：在 `design.md` 增加按键契约表（键、上下文、IME marked text 行为、失败保持面板语义），并与 `research:18`/`:52` 对齐

### M-09 失败矩阵未落入 design（PRD 明确要求）

- 证据：`.trellis/tasks/12-12-alfred-file-search/prd.md:18`（要求明确“失败矩阵”）；`.trellis/tasks/12-12-alfred-file-search/design.md:15`（仅有状态机 `idle -> authorizing -> indexing -> ready` 与 `permissionDenied`/`incomplete`/`failed`）、`:11`（动作失败保留面板）
- 缺证：`design.md` 无“情况 → UI/状态 → 用户可执行动作”的矩阵；`research/codex-file-search.md:144-152` 已给出建议表（未配置根目录、用户取消授权、权限撤销、provider 错误、文件消失/身份改变、预览超限、索引库损坏），但未被 design 采纳
- 具体反例：`incomplete` 状态在 `design.md:15` 出现但未定义进入/退出条件与 UI 语义（`research:149` 建议“保留已显示结果并标记不完整”）；“索引库未知版本/损坏”的只读保留策略（`research:152`）在 design 中不存在
- 建议：把 `research:144-152` 采纳为 `design.md` 的失败矩阵，并补齐每个状态的进入/退出条件与用户可执行动作

### M-10 `prd.md` 声称“复用现有 QuickCommand”，与仓库现状不符

- 证据：`.trellis/tasks/12-12-alfred-file-search/prd.md:8`（“仓库已有原生 MacDevPilot 面板、菜单、设置、剪贴板和安全扫描规范，需要复用现有 QuickCommand/权限/隐私边界”）
- 反证：`.trellis/tasks/12-12-alfred-file-search/research/codex-repo-architecture.md:57`（`apps/mac-devpilot` 中没有 `FileSearch`、`QuickCommandPanel`…）、`:58`（`QuickCommandPanel` 只在规划文档出现，尚未实现）、`:91`（“当前仓库没有已经抽象出的 `QuickCommandPanel`”）；`docs/mac-devpilot/PHASE0-HANDOFF.md:67`（Phase 1a 才创建该面板任务）
- 本轮独立复核：`rg -l QuickCommand`（排除 `.trellis/`、`docs/`、`.qoder/`）→ **0 命中**
- 影响：PRD 的“当前已确认”段落包含不实现状陈述，可能导致实现者低估入口工作量（与 H-02 同源）
- 建议：改为“面板/菜单/设置/剪贴板规范已存在可复用；`QuickCommandPanel` 属 Phase 1a 未实现，本任务不依赖其存在”，并在 `prd.md:6-10` 明确区分“已存在”与“规划中”

### M-11 跨任务依赖与优先级标注冲突

- 证据：
  - `.trellis/tasks/12-12-alfred-workflows-openai-gateway/design.md:20`（P0 = manifest、确定性常用任务、单一 adapter、Keychain 引用、取消/超时/脱敏、审计；P1 含“文件搜索调用”）；`.trellis/tasks/12-12-alfred-workflows-openai-gateway/implement.md:15`（阶段 3 常用任务模板含“本地文件搜索调用”）
  - `.trellis/tasks/12-12-alfred-file-search/design.md:4`（第一阶段仅授权根目录 + 名称/路径匹配）与 `research/codex-file-search.md:69-73`（MVP-A/B/C 分层）未冻结任何可供外部调用的编程契约
  - 两个 `task.json:10` 均为 `"priority": "P2"`，`task.json:20-23` 的 `subtasks`/`children`/`parent`/`relatedFiles` 全为空
- 具体反例：网关阶段 3 的“本地文件搜索调用”依赖文件搜索任务尚未冻结的 provider 契约（`design.md:8` 的 `FileSearchProvider` 未声明稳定 API、错误类型或版本），而两份 `task.json` 均未声明依赖关系；同时网关 `design.md:20` 自称 P0 交付，`task.json:10` 却标 P2，优先级来源不一致
- 影响：排期与验收无法判定先后；网关阶段 3 存在无契约依赖
- 建议：统一优先级来源（以 `design.md:20` 的 P0/P1/P2 为准并回写 `task.json`，或反之），在两份 `task.json` 的 `relatedFiles`/`notes` 中声明依赖与先后，并明确“文件搜索调用”属 P1、不得进入网关阶段 3 的 P0 验收

---

## 3. Low 风险

### L-01 `implement.jsonl` / `check.jsonl` 的证据链接不完整

- 证据：`.trellis/tasks/12-12-alfred-file-search/implement.jsonl:1-4`、`check.jsonl:1-3` 未引用 `.trellis/spec/mac-devpilot/native/clipboard.md`、`docs/mac-devpilot/PHASE0-HANDOFF.md`、`docs/mac-devpilot/planning/SECURITY.md`；`.trellis/tasks/12-12-alfred-workflows-openai-gateway/check.jsonl:1-3` 未引用 `docs/mac-devpilot/PHASE0-HANDOFF.md`
- 反证：research 多处以这些文件为依据——文件搜索 `research/codex-file-search.md:32`、`:40`（`clipboard.md`、`planning/SECURITY.md`），`research/codex-repo-architecture.md:58`、`:77`、`:86`（`PHASE0-HANDOFF.md`、`clipboard.md`）；网关 `research/codex-repo-architecture.md:33`、`:65`、`:83`（`PHASE0-HANDOFF.md`）
- 建议：把被 research 依赖的规范与交接文件补入两个 jsonl，避免实现/检查阶段丢失 Phase 0 残余项（`PHASE0-HANDOFF.md:46-49` 的 `EXP-01 NOT_RUN` 等）

### L-02 research 引用路径风格不一致，存在解析歧义

- 证据：`.trellis/tasks/12-12-alfred-file-search/research/codex-repo-architecture.md:83` 引用 `scripts/verify-native-ui.sh:16-24`（无 `apps/mac-devpilot/` 前缀），同句其他引用使用 `apps/mac-devpilot/scripts/verify.sh:19-38`
- 本轮核验：该文件实际位于 `apps/mac-devpilot/scripts/verify-native-ui.sh`（存在），内容可核对，但相对路径写法与同文件其他引用不一致
- 建议：统一为仓库根相对路径

### L-03 两个任务存在同名不同内容的 research 文件

- 证据：`12-12-alfred-file-search/research/codex-repo-architecture.md`（93 行，文件搜索视角）与 `12-12-alfred-workflows-openai-gateway/research/codex-repo-architecture.md`（91 行，网关视角）同名但内容不同（章节结构与结论均不同）
- 风险：跨任务引用或后续归档时容易串读；`implement.jsonl`/`check.jsonl` 目前靠目录前缀区分，尚可工作
- 建议：改名为 `codex-repo-architecture-file-search.md` / `codex-repo-architecture-gateway.md`（改名属规划材料变更，需协调方决定）

### L-04 PRD 的三方异构审计要求与基线“两轮 + 协调方裁决”未对齐

- 证据：两份 `prd.md:19`（“经 Antigravity/Gemini Neon、MiniMax-M4、Codex 异构审计，无未处理 High 风险”）；`.trellis/tasks/12-12-alfred-audit-baseline.md:9`（“Exit cap: two audit rounds plus independent coordinator verdict”）
- 缺口：未定义三方审计如何映射到两轮（例如每轮是否需三方各自出报告、缺失一方是否阻塞），也未定义“无未处理 High”的判定主体与记录位置（当前 `.trellis/tasks/12-12-alfred-audit/rounds/` 在本轮开始时为空）
- 建议：在基线或 PRD 中写明每轮参与方、缺失处理与 High 闭环记录格式

### L-05 符号链接与目录环的枚举期语义未定义

- 证据：`.trellis/tasks/12-12-alfred-file-search/design.md:11`（仅规定动作前重新验证符号链接边界）、`:15`（状态机无环检测相关状态）、`.trellis/tasks/12-12-alfred-file-search/implement.md:6`（阶段 1 提到“权限/符号链接/文件身份校验”，未说明枚举期行为）
- 反证：`.trellis/tasks/12-12-alfred-file-search/research/codex-file-search.md:121`（循环链接应计数但不刷屏）、`:130`（符号链接逃逸、目录循环应拒绝或标记错误，不跨根读取）
- 具体反例：根目录内存在指向自身的符号链接目录时，枚举是否跟随、是否计入结果、是否标记，design 未定义；仅在动作前校验无法阻止枚举期跨根读取
- 建议：在 `design.md:8`/`:11` 明确枚举期不跟随越界符号链接、环检测与计数上限，并在失败矩阵中体现

---

## 4. 维度小结

- **产品优先级**：方向合理（文件搜索先做授权根目录、网关先做单一 adapter），但 `task.json:10` 的 P2 与 `design.md:20` 的 P0 冲突，跨任务依赖未声明（M-11）；网关 P0 缺入口（H-02）。
- **开源方案选型**：结论保守（不引入第三方 runtime），但零证据留痕、PRD 待研究未答、`nanobot` 指代不明（M-01）；LiteLLM `NOASSERTION` 断言经本轮实测成立，REA MIT 已在 `research/codex-file-search.md:61` 留痕。
- **协议兼容**：`design.md:12` 的协议面过薄且与 `implement.md:10` 不一致（M-02）；trust class 规则弱于已签署 Q-02 合同（H-04）。
- **运行时最小切片**：arbiter 误称既有且无归属（H-01）、入口缺失（H-02）、会话生命周期缺失（M-03）、并发/排队语义缺失（M-04）、导入审批语义缺失（M-05）。
- **验收可行性**：文件搜索的权限范围自相矛盾（H-03）、性能门禁无测量协议（M-06）、索引持久化未决（M-07）、键盘契约与失败矩阵未落 design（M-08、M-09）；网关的 Strict 100% 拦截门禁按现设计不可达（H-04）。

## 5. 结论与放行条件

**结论：REVISE**

进入实现前必须闭环（协调方判定）：

1. H-01：明确 `ConfirmationArbiter` 的归属（新建或前置任务）与交付判据，并写入 `implement.md` 阶段与验收。
2. H-02：冻结网关入口契约，或显式声明 Phase 1a 为阻塞前置并写明其交付判据。
3. H-03：确定 `/`、`~` 在 MVP 的语义与“是否允许全盘/主目录”产品决策，消除 `design.md:4` 与 `:9` 的冲突。
4. H-04：把 `DESKTOP-ASSISTANT-LOCAL-BOT-PLAN.md:238-240` 的四条 trust class 规则写入 `design.md`，并补 100% 拦截的 negative 用例。

建议同轮处理：M-01（开源选型证据）、M-02（协议最小面与 design/implement 对齐）、M-03（会话生命周期）、M-06（性能测量协议）、M-09（失败矩阵）、M-10（PRD 现状陈述更正）。其余 Medium/Low 可在实现前或第一轮实现检查中收口。

---

## 附录 A：本轮只读核验命令（可复现）

```sh
# 引用文件存在性与行数边界
wc -l apps/mac-devpilot/Apps/MacDevPilot/ClipboardPanel.swift \
      apps/mac-devpilot/Apps/MacDevPilot/MacDevPilotApp.swift \
      apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/{PathResolver,LoopbackHTTPProbe,DiagnosticRedactor}.swift \
      docs/mac-devpilot/{PHASE0-HANDOFF.md,DESKTOP-ASSISTANT-LOCAL-BOT-PLAN.md} \
      .trellis/spec/mac-devpilot/native/{index,processes,contracts,clipboard}.md

# 规划组件是否已在源码实现（0 命中）
rg -l "ConfirmationArbiter|QuickCommand|EgressGate|EndpointTrustClass|ActionOrigin" \
   --glob '!.trellis/**' --glob '!docs/**' --glob '!.qoder/**'

# 上游合同条款
awk 'NR>=232 && NR<=242 || NR>=262 && NR<=267 {printf "%d: %s\n", NR, $0}' \
    docs/mac-devpilot/DESKTOP-ASSISTANT-LOCAL-BOT-PLAN.md

# 开源许可证元数据（2026-12-12 读取）
curl -s https://api.github.com/repos/BerriAI/litellm
curl -s "https://api.github.com/search/repositories?q=nanobot+in:name&per_page=5"
```

## 附录 B：未纳入本轮范围的项

- 未审计 `.trellis/tasks/12-12-alfred-audit-baseline.md` 之外的其他任务材料，未审计 `docs/`、`apps/` 业务代码质量。
- 未执行任何构建、测试或网络写操作；未读取 `.env`、Keychain、cookie、用户文件内容或私有会话日志（遵守 `12-12-alfred-audit-baseline.md:7`）。
- 本报告仅新增 `.trellis/tasks/12-12-alfred-audit/rounds/04-round1-minimax.md` 一个文件，未修改任何被审计材料。
