# Round 5 — Codex closure review

**审计日期：2026-12-13**

**裁决：技术规划 `REVISE`（H1 尚有一处路由冲突）；显式用户范围 `HOLD/PENDING`。** 本轮只复核规划，不实现、不提交，也不把静态校验或历史证据当作运行完成。两任务 JSONL 当前均可由 `task.py validate` 通过（FSP 14/12 entries，WFG 16/14 entries）。

路径简称：FSP = `.trellis/tasks/12-12-alfred-file-search/`；WFG = `.trellis/tasks/12-12-alfred-workflows-openai-gateway/`；W0 = WFG `research/local-bot-plan-summary.md`。表内文件名随对应任务解释，10-final 指同目录 `10-final-codex.md`。

## 对 10-final-codex.md 的闭环

| High | 当前结论 | 复核证据 |
|---|---|---|
| H1 命令路由、单面板/热键 | **OPEN（High，范围已缩小）** | Carbon 迁移/回滚、默认无热键、唯一 owner、纯检索逃生、禁独立 workflow 热键及新增命令批准门禁已闭合（W0 `research/local-bot-plan-summary.md:13-15`; FSP `design.md:56-62`, `implement.md:31`; WFG `design.md:48`, `implement.md:38`）。但新表明确“从上到下命中第一项”（W0 `:28`），最后一行却将“及其余输入”无条件送回剪贴板（`:38`）。**反例：已经通过菜单进入文件模式，提交普通文件查询 `invoice.pdf`**；它既不是 `find `/`open `（`:34`），也不含命令前缀（`:35`），最终命中 `:38`，变成剪贴板检索，与 FSP `prd.md:14`、`design.md:8-10` 的文件查询行为冲突。服务/端口/工具/Bot/workflow 的普通模式内余串也缺对应保留规则。故 10-final §13、§21 的“单一可执行路由表”尚未完全闭环。 |
| H3 descriptor 路径、预览协议、编号 | **CLOSED（技术层）** | 当前路径合同只保留已验证 root dirfd → 逐段 `openat + O_NOFOLLOW` → 已打开 fd 上 `fstat`，并要求逐段设备/身份核对（FSP `design.md:23-29`）；预览独立为 `FilePreviewReading`，失败丢弃缓冲并禁止 URL 回退（`:29`, `implement.md:11,22,26,33`）。安全矩阵使用 `FS-SEC-01..12`，资源证据使用 `R-01..07`（FSP `design.md:59-60`, `implement.md:16,27-29`）。研究文件中的旧 `FilePermissionStore` 仅位于明确标注的“候选接口”，并注明候选已由当前 design 取代（`research/codex-file-search.md:44,77-113`），不再构成未决实现合同。 |
| H5 DTO、来源、确认面预算 | **CLOSED（技术层）** | W0 单一字段表冻结 Query/Result 的 `rootID`、`generation`、路径、快照、`ActionOrigin.fileSearch`、`sensitiveClass=strict`、`localOnly=true`，并规定文件来源及衍生值对所有网关零请求（`research/local-bot-plan-summary.md:17-24`）。FSP 明确内部结果内嵌完整 W0 DTO、字段原样投影，并以 `FileSearchReading`/独立 `FilePreviewReading` 交付（`design.md:10`, `implement.md:11,33`）；WFG 延后文件调用至共享 DTO/权限契约稳定后，并在请求构造前拒绝文件来源（`implement.md:15,22`, `design.md:41`）。两任务均引用同一 2→3→3 阶段确认面预算和全局单槽（FSP `design.md:62`, `implement.md:31`; WFG `design.md:48`, `implement.md:38`; W0 `:5-13`）。这解决 10-final §17、§24、§31-32 的跨任务冲突。 |

## H2/H4 对齐检查

- **H2：aligned。** W0、WFG PRD/design/implement 统一 `GatewayLimits.maxRequestBytes = 16_384`，仅 `GET /v1/models` 瞬时 5xx 可重试一次；WFG 统一 `onDevice`/`privateGateway`/`publicCloud`、全 HTTP 拒绝、代理清零、3xx 拒绝、地址/端点绑定失败即阻断（W0 `:24`; WFG `prd.md:13-16`, `design.md:11-16,38-43`, `implement.md:10-11,28,32-34`）。研究文件的 ATS 事实与源码一致地记为 127.0.0.1 既有探针例外，且网关仍拒绝所有 HTTP（WFG `research/codex-repo-architecture.md:70-74`; `apps/mac-devpilot/Apps/MacDevPilot/Info.plist:25-35`）。真实 Keychain、端点和签名 ACL 仍是后续 `BLOCKED/NOT_RUN` 门禁。
- **H4：aligned（规划层）。** FSP 使用单一固定合成树、明确深度/扇出/目录与叶条目组成、索引 100,000 条或 64 MiB 上限、macOS 14 arm64/Intel 分开测量、冷建/首批/增量各 N=30、p95 预算和 100 ms 心跳；超限与缺硬件均有显式状态/`NOT_RUN` 证据规则（`design.md:33-38`; `implement.md:16,27-29`）。当前夹具预计可索引 92,000 个普通文件和 1,024 个真实目录，共 93,024 条，低于 100,000 条上限；跳过项保持 `incomplete`，仍允许查询已验证部分，独立超限夹具另验截断（`design.md:31,34,36,38`），先前目录数和状态疑点已收敛。

## 明确未闭环的用户范围

W0 仍写明新增 `/find `/`/wf `、真实目录读取和新增本地读取能力须由 `lvyong` 书面审阅并记录日期，当前为 `PENDING`（`research/local-bot-plan-summary.md:3,15,37-40`）。上游已签署 Plan §3.1 当前只冻结 `/svc `/`/port `/`/tool `/`@bot `（`docs/mac-devpilot/DESKTOP-ASSISTANT-LOCAL-BOT-PLAN.md:145-152`）；该范围 hold 独立于上述 H1 技术 blocker；即使用户批准范围，也不会自动消除路由冲突。两任务 metadata 仍为 `planning`，本报告不启动任务或授权实现。

## 最小闭环条件与证据边界

只需修订 W0 路由表：在全局前缀匹配之前，明确已选目标模式的全部输入留在该模式，文件模式再解析自身子命令；把最后的字面剪贴板回落限制为默认剪贴板模式。保留纯检索锁定和 IME 优先级，并将“文件模式 `invoice.pdf`”“文件模式 `/svc demo`”“Bot 模式普通文本”“默认模式 `/etc/hosts`”列入 W0 `verification.md` 的预期模式、完整余串和副作用计数。修订后复核 H1 即可；无需重开 H3/H5。

W0 `verification.md`、FileSearch `performance.json`/`security-matrix.json` 当前未作为本轮运行证据交付；它们是实施计划中的未来验收载体（W0 `:40`; FSP `implement.md:16,22,27`）。本轮复跑的 JSONL validate 仅证明上下文文件存在、格式有效，不证明路由、预览、安全或性能已运行通过。`12-planning-decision.md:13` 的“无剩余 High”须在上述路由反例消解后才可由独立复核支持。

## Reviewed SHA256

| artifact | SHA256 |
|---|---|
| `.trellis/tasks/12-12-alfred-file-search/design.md` | `8e211f6047abe806b1cc9637f483ab57df954bdee97f9accbb48a858c89f8dab` |
| `.trellis/tasks/12-12-alfred-file-search/implement.md` | `599072a465eb04c36039a98770568420aead4d21766147b1077d3d72c4f04fd2` |
| `.trellis/tasks/12-12-alfred-workflows-openai-gateway/design.md` | `471b7825693dac4931a783b94dece2bfd85d0932b3488542d62226ba87f404b4` |
| `.trellis/tasks/12-12-alfred-workflows-openai-gateway/implement.md` | `9037c81a89885576172d5070851ddfed3179c4810456ce08193c9d94a3dfc2b4` |
| `.trellis/tasks/12-12-alfred-workflows-openai-gateway/research/local-bot-plan-summary.md` | `db4e2e840a5543cd708d1d806d515eee12a2f0c4f55a64ee50a33891323deccf` |

Reviewed against: `rounds/10-final-codex.md`, `rounds/11-gemini-4-neon.md`, `12-planning-decision.md`, both task PRD/design/implement artifacts, both JSONL context manifests, current W0 summary, relevant research, and the signed upstream plan. No business files or other task artifacts were modified.
