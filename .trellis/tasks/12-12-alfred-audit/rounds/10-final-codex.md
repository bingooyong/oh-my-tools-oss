# Round 4 — 最新两个 Alfred Trellis 规划任务复核（Codex）

**结论：`REVISE`**

审计日期：2026-12-13。范围为最新的 `12-12-alfred-file-search`（FSP）与 `12-12-alfred-workflows-openai-gateway`（WFG）及其 `prd.md`、`design.md`、`implement.md`、`implement.jsonl`、`check.jsonl`、`research/*`；同时核对上游已签署 `docs/mac-devpilot/DESKTOP-ASSISTANT-LOCAL-BOT-PLAN.md`、当前相关 Swift/Plist 源码，以及 09-final-gemini/codex 报告。只读完成，未读取 secrets、Keychain、`.env` 或用户文件，未修改业务代码；本文件是唯一写入物。

五项 High 不能全部判为逐字闭环：H2 与 H4 的主合同已收敛，H1、H3、H5 仍有可执行歧义或跨文件冲突；此外 research 仍有与当前合同/源码不一致的陈述。因此规划继续保持 `REVISE`，不能进入实现阶段。

## 五项 High 复核

| High | 判定 | 证据与结论 |
|---|---|---|
| 1. 命令词、唯一热键、无 ⌃Space 假设 | **REVISE** | 无 `⌃Space` 假设已基本收敛：W0 摘要要求沿用 `ClipboardPreferences`，默认 `nil`，保留 `isValid` 的系统冲突拒绝（`research/local-bot-plan-summary.md:13`）；FSP 也明确不新增热键（`design.md:57`）。但签署的 Plan §3.1/147 只冻结 `/svc `、`/port `、`/tool `、`@bot `，而共享摘要又把 `/find `、`/wf `写成“提议扩展”（`local-bot-plan-summary.md:15`），没有对已签署 Plan 的修订/批准记录。WFG 只写 `/wf ` 或菜单（`design.md:7,27`），FSP 的 Alfred 映射又使用 `find ` 作为模式内 Reveal 子命令（`design.md:46-48`）；PRD、implement 和 JSONL 没有一份单一、完整的命令路由表，也没有明确 P0 禁止 per-workflow 全局 hotkey。故“符合 Plan 147”与模式内 `find`/新增 `/find`、`/wf` 尚未逐字闭合。 |
| 2. Q-02 TrustClass 与网关 HTTP/ATS | **基本闭环，但 research 仍需修订** | 当前 WFG 设计只保留 `onDevice`、`privateGateway`、`publicCloud`，未分类拒绝；`onDevice` 要求字面回环、HTTPS、本地模型和无转发证据，网关全面禁用 HTTP，Info.plist 的 127.0.0.1 例外只供既有探针（`design.md:39`）。WFG implement 同样要求所有 HTTP 拒绝并覆盖 IPv4/IPv6、未知中继与代理（`implement.md:33`）；PRD、design、implement、summary 都引用 `GatewayLimits.maxRequestBytes = 16_384`，且只允许 `GET /v1/models` 瞬时 5xx 重试一次（`prd.md:14`, `design.md:14,43`, `implement.md:11`, `research/local-bot-plan-summary.md:24`）。但 WFG research 仍写成 Info.plist 仅允许 `NSAllowsLocalNetworking`（`research/codex-repo-architecture.md:71`），与当前源码 `Info.plist:25-35` 的 `NSExceptionAllowsInsecureHTTPLoads`（仅 127.0.0.1）不一致；该 research 文件已被两份 JSONL 引用，需原地改正，才能满足“PRD/design/implement/jsonl/research 无冲突”。 |
| 3. FSP descriptor 路径、预览协议、编号 | **REVISE** | 主路径顺序已统一为授权 root dirfd、逐段 `openat + O_NOFOLLOW`、`fstat`、同设备/身份核对；预览也已从 `FileSearchReading` 分离为 `FilePreviewReading`（`FSP/design.md:27-29`, `implement.md:11,26`; WFG `design.md:49`）。安全矩阵已改用 `FS-SEC-01..12`，资源验收继续使用 `R-01..07`，编号不再冲突（`FSP/design.md:60`, `implement.md:16,27-29`）。但是路径合同仍明确写有叶节点 `fstatat`（`design.md:27`），不符合本轮要求的“只使用 root dirfd + openat/O_NOFOLLOW/fstat”；必须改为从已打开描述符执行 `fstat`，并冻结唯一 API 顺序。此外 FSP research 仍保留 `FilePermissionStore`/security-scoped bookmark 与 entitlement 待验证描述（`research/codex-file-search.md:111,156`），虽有“候选已由 design 取代”的说明（`:44`），但该 research 被 JSONL 纳入上下文，不能留下与“非沙箱、不使用 bookmark/新增 entitlement”的设计冲突。 |
| 4. 单一性能 fixture、冷建预算、NOT_RUN | **CLOSED（规划层）** | FSP design 目前只有一套固定合成树：种子 42、深度 8、最大扇出 256、100,000 叶条目，并明确 symlink/hard-link/硬排除组成与余数（`design.md:33-38`）；冷建、首批和增量均为 30 次，冷建 p95 ≤15s，心跳不得连续丢两次。implement 冻结 `performance.json`/`security-matrix.json` 字段、双架构独立证据、缺硬件 `NOT_RUN`、交叉编译不得替代实机，并明确 `swift-format` 缺失也记 `NOT_RUN`（`implement.md:16,27-29`）。资源 `R-01..07` 与 `FS-SEC-01..12` 已分开。research 中的 10 万树仅明确标为建议/推断（`research/codex-file-search.md:113-121`），不再构成合同冲突。 |
| 5. 完全一致 DTO、localOnly、确认面预算、摘要文件 | **REVISE** | W0 摘要已给出唯一 DTO 字段：Query 含 `rootID/generation/relativePath/query/limit/root snapshot`，Result 含 `id/rootID/generation/relativePath/displayName/kind/target snapshot`，双方固定 `ActionOrigin.fileSearch`、`sensitiveClass=strict`、`localOnly=true`（`research/local-bot-plan-summary.md:17-24`）；WFG 的共享入口也列出同一结果字段并将预览交给 FSP 的 `FilePreviewReading`（`design.md:49`），确认面预算表按阶段给出 2→3→3，且全局同时可见确认最多一个（summary `:5-13`）。但 FSP 仍把自身 `FileSearchResult` 描述为仅路径身份、名称、类型、大小、时间、匹配分数和元数据，并未明确它如何映射到上述完整 `FileSearchResultDTO`，也未列出 `rootID`、`generation`、`FileIdentitySnapshot`、`localOnly`（`FSP/design.md:10`）；这与 W0 的“跨任务版本合同”无法逐字段核验。FSP implement 只说“按共享合同核验来源与身份”（`implement.md:4`），没有字段级映射/编译契约。另 WFG design/implement 只通过摘要间接引用确认面预算，缺少单一账本的显式引用；应在两份 design/implement 各自原地引用同一预算表并冻结 DTO 映射。 |

## 仍存在的跨 artifact 冲突

1. **入口命令表不完整**：签署 Plan 的四个命令词、W0 摘要提出的六个命令词、WFG 的 `/wf ` 单项触发以及 FSP 内部 `find ` Reveal 子命令未组成一份优先级和消歧规则表。`prd.md`、`implement.md` 与 JSONL 只引用摘要，不能替代这份可执行表。
2. **路径安全 API 不唯一**：FSP design 同时出现要求中的 `fstat` 与 `fstatat`；需删除 `fstatat`，避免实现者选择不同的 descriptor 身份链。
3. **research 事实未同步**：WFG research `:71` 对 ATS key 的描述与 `Info.plist:25-35` 不符；FSP research `:111,156` 对 bookmark/entitlement 的待验证建议与 design 的硬性禁用不符。两份 research 都被 implement/check JSONL 引用，不能仅靠 design 的后置修订段落消解。
4. **DTO 只在 W0 摘要中完整冻结**：FSP 的 `FileSearchResult` 仍缺字段级到 `FileSearchResultDTO` 的映射，`FilePreviewReading` 虽已分离，但没有在 FSP PRD/design/implement 中写出完整 Sendable 签名和字段清单。

## 最小修订清单

- 在共享摘要与两任务 design/implement 中原地冻结唯一命令表：Plan §3.1 的 `/svc `、`/port `、`/tool `、`@bot `，以及经明确修订批准后才可加入的 `/find `、`/wf `；写明 P0 不注册 per-workflow 全局热键、模式内 `find ` 子命令的消歧，以及三种纯检索逃生开关。
- 将 FSP `design.md:27` 的叶节点 `fstatat` 改为已打开 fd 上的 `fstat`，并在路径安全段只保留 root dirfd → `openat(O_NOFOLLOW)` → `fstat` 顺序。
- 修订两份 research 中与当前合同/源码不符的 bookmark、entitlement 和 ATS 事实；保留“事实/推断/未验证”标记，但不能让被 JSONL 引用的研究文件保留旧方案作为未决实现选项。
- 在 FSP design/implement 加入完整 `FileSearchQueryDTO`/`FileSearchResultDTO`/`FileSearchReading`/`FilePreviewReading` 字段与方法签名，并明确内部 `FileSearchResult` 到 DTO 的一一映射；两份 implement/check JSONL 继续引用同一摘要、对方 design 和本审计报告。
- 在两任务 design/implement 明确引用摘要中的确认面总账（W0 ≤2、W1/1c/P1 ≤3、同时可见槽 ≤1）和同一证据文件路径，避免阶段预算只存在于 research summary。

本报告只判断规划 artifact 的内部一致性、上游合同一致性与当前源码事实一致性；没有运行实现测试，也没有把规划、静态检查或历史验收当作完成证明。
