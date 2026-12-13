# Round 2 Blue Team 复审报告（Rebuttal & Closure Audit）

- **审计角色**: Blue Team 复审员（Antigravity / Gemini 4 Neon）
- **审计模式**: 只读复审（不修改业务代码或任何规划 artifact，仅写入本报告）
- **审计日期**: 2026-12-13
- **基线核验**: `main @ 1e0286bb6e8c3f38a2f7eb1c0d0c67edfcc51d91`（只读 `git rev-parse HEAD` 与 `.trellis/tasks/12-12-alfred-audit-baseline.md:4` 一致；工作区 `.qoder/repowiki/**` 既有改动未触碰；`rg` 复核 `ConfirmationArbiter|QuickCommand|EgressGate|EndpointTrustClass|ActionOrigin|GlobalHotKeyRegistry` 在 `apps/mac-devpilot/**/*.swift` 仍为 0 命中）
- **复审输入**:
  - Round 1 报告：`02-round1-blue.md`（7H/3M/1L）、`03-round1-red.md`（11H/10M/3L）、`04-round1-minimax.md`（4H/11M/5L）
  - 当前修订后规划产物：`.trellis/tasks/12-12-alfred-file-search/{prd.md,design.md,implement.md,implement.jsonl,check.jsonl,task.json,research/codex-file-search.md}`、`.trellis/tasks/12-12-alfred-workflows-openai-gateway/{prd.md,design.md,implement.md,implement.jsonl,check.jsonl,task.json}`、`.trellis/tasks/12-12-alfred-audit-baseline.md`
  - 独立交叉核验源码与已签署计划：`docs/mac-devpilot/DESKTOP-ASSISTANT-LOCAL-BOT-PLAN.md`、`docs/mac-devpilot/PHASE0-HANDOFF.md`、`docs/mac-devpilot/planning/SECURITY.md`、`.trellis/spec/mac-devpilot/native/release.md`、`apps/mac-devpilot/Apps/MacDevPilot/{Info.plist,SettingsWindowController.swift,MacDevPilotApp.swift,ServicesSettingsView.swift,PortsView.swift}`、`apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/{LoopbackHTTPProbe.swift,ConfigurationValidation.swift}`、`apps/mac-devpilot/MacDevPilot.xcodeproj/project.pbxproj`、`apps/mac-devpilot/scripts/verify.sh`
- **最终裁决**: **REVISE**

---

## 0. 路径缩写与复审总览

- `FSP/*` = `.trellis/tasks/12-12-alfred-file-search/*`
- `WFG/*` = `.trellis/tasks/12-12-alfred-workflows-openai-gateway/*`
- `BASE` = `.trellis/tasks/12-12-alfred-audit-baseline.md`
- `Plan` = `docs/mac-devpilot/DESKTOP-ASSISTANT-LOCAL-BOT-PLAN.md`
- `HANDOFF` = `docs/mac-devpilot/PHASE0-HANDOFF.md`
- `SEC` = `docs/mac-devpilot/planning/SECURITY.md`

### 闭环统计（全量 Round 1 High / Medium）

| Round 1 来源 | 审计项范围 | `fixed` | `confirmed` | `needs-decision` | 关键结论 |
| :--- | :--- | :---: | :---: | :---: | :--- |
| **Blue (`02-round1-blue.md`)** | 7 High + 3 Med | 2 (1H/1M) | 7 (6H/1M) | 1 (0H/1M) | 去沙箱/去书签、`jsonl`/`task.json` 已收口；但 `16 MiB` 回归、`CR-L2-006/007`、`EXP-01`、设置分段控件溢出、敏感文件预览、冷枚举性能与索引持久化仍未闭环。 |
| **Red (`03-round1-red.md`)** | 11 High + 10 Med | 5 (4H/1M) | 14 (6H/8M) | 2 (1H/1M) | 定时器移出、零重定向、`home/filesystemRoot` 废弃与 A′ 接入已闭环；但 `RED-002/004/005/006/007/008/009` 等 7 条 High（含 1 条 `needs-decision`）及 9 条 Med 未闭环。 |
| **MiniMax (`04-round1-minimax.md`)** | 4 High + 11 Med | 2 (1H/1M) | 12 (3H/9M) | 1 (0H/1M) | `/`、`~` 语义与队列上限已闭环；但 `H-01/H-02/H-04` 仍有实质缺口，且 P0/P1 切分与协议最小面仍未收口。 |
| **本轮新检出回归/自相矛盾** | 5 项 | — | 5 | — | **最大回归**：`WFG/design.md:12` 将请求体上限写为 **`16 MiB`**，超已签署 `Plan:170,236,266`（**`16 KiB`**）**1,024 倍**；另有 4 处半改导致的文档内自相矛盾。 |

> **正面肯定**：本轮修订已彻底闭环 6 条核心架构问题——非沙箱去 `security-scoped bookmark`（`B-01`）、定时/事件触发移出本任务至 Track B S3（`RED-001`）、全量拒绝 3xx 重定向且不记录 Location（`RED-003`）、`/` 与 `~` 收敛为已授权根目录内虚拟导航并废弃 `home/filesystemRoot`（`H-03`/`RED-010`）、文件搜索纳入 `A′` 统一 `QuickCommand` `find` mode 并标记 `BLOCKED`（`RED-011`）、以及补齐 `jsonl`/`task.json` 与 REA 五列表（`B-10`/`B-11`/`RED-012`）。

---

## 1. Round 1 Blue Findings 逐条复审（`B-01` .. `B-10`）

| ID | 级别 | 状态 | 当前引用 (`artifact:line`) | 复审证据与残余缺口 |
| :--- | :---: | :---: | :--- | :--- |
| **B-01** | High | **`fixed`** | `FSP/prd.md:10,17`、`FSP/design.md:7,18`、`FSP/implement.md:4` | 已明确 `MacDevPilot` 保持非 App Sandbox、不使用 `security-scoped bookmark`、不新增 entitlements，改用非沙箱路径+文件身份摘要并在启动与动作前重探权限；与 `project.pbxproj:116-117` 及 `release.md:29` 一致。（注：非沙箱下不可移除敏感目录/文件硬排除残余缺口归入 `RED-008`/`B-06` 跟踪。） |
| **B-02** | High | **`confirmed`** | `WFG/prd.md:16`、`WFG/design.md:7,20,27`、`WFG/implement.md:4,14-16,19` | 定时器和剪贴板/文件事件已移出 P0/本任务并归入 Track B S3（`WFG/design.md:7,20`、`WFG/implement.md:16`）。**未闭环**：(1) `WFG/design.md:20` 将“文件搜索调用、导入导出”归入 **P1**，但 `WFG/implement.md:14-15` 未做 P0/P1 隔离，仍在阶段 3 实施“导入”与“本地文件搜索调用”；(2) 未写入 `Plan:133` 的 Track B S3 硬解锁条件（Track A 1b 稳定 + 时区/DST/租约/`fail-closed` 冲突状态 + 业主新增签署）；(3) `WFG/implement.md:19` 仍残留“定时睡眠唤醒保持单独门禁”。 |
| **B-03** | High | **`confirmed`** | `WFG/prd.md:11`、`WFG/design.md:9,14,20`、`WFG/implement.md:4,9,19,22`、`WFG/implement.jsonl:8` | `ConfirmationArbiter` 归属已修正为本任务 P0 新建组件（`WFG/prd.md:11`、`WFG/design.md:9`），并已在 `jsonl` 注入 `PHASE0-HANDOFF.md`。**未闭环**：(1) `WFG/design.md` 与 `WFG/implement.md` 未将 `HANDOFF:31,65` 的 L2 残余缺陷 **`CR-L2-006`**（`token_mode=supersecretpass` 短词豁免）与 **`CR-L2-007`**（全字母 OpenAI/Anthropic Key 漏检）列为 `EgressGate` 复用 `ClipboardSecretScanner` 的前置条件；(2) 未将 `HANDOFF:47` / `release.md:30` 的 **`EXP-01 NOT_RUN`** 列为生产 Keychain 的阻塞门禁（`WFG/implement.md:19` 仅泛称“Keychain ACL 保持单独门禁”）；(3) `WFG/design.md:9` 仅覆盖“文件/服务危险动作”，遗漏端口终止确认及 `Plan:152,158-163` 的单槽 `{owner, proposal}`、`400 ms` 冷却与显隐解耦。 |
| **B-04** | High | **`confirmed`** | `FSP/prd.md:11`、`FSP/design.md:4,12,21`、`FSP/implement.md:10-11,19`、`WFG/design.md:20`、`WFG/implement.md:4,14-15,22` | `FSP` 已对齐 `Q-01`（`A′` 统一 `QuickCommand` `find` mode）并在 `QuickCommand shell` / `GlobalHotKeyRegistry` 交付前标记 `BLOCKED`。**未闭环**：(1) `FSP/implement.md:11` 仍要求“增加设置 pane”，但两任务均未改造 `SettingsWindowController.swift:124-131,182-187` 现有 5 项 `.segmented` Picker 的 `maxWidth: 400` 溢出问题；(2) `WFG/implement.md:4` 仍直接引用“统一 QuickCommand”却未像 `FSP` 一样声明 Phase 1a `QuickCommandPanel` / `GlobalHotKeyRegistry` 交付前 `BLOCKED`，也未说明与 `MacDevPilotApp.swift:184-207` `CombineLatest4` 的模态仲裁优先级；(3) 跨任务“本地文件搜索调用协议”在 `FSP/implement.md:19` 与 `WFG/implement.md:22` 写为 Workflow P0 先交付，但 `WFG/design.md:20` 将“文件搜索调用”列为 P1，两份 `design.md` 均未定义任何协议/DTO 签名，且两份 `implement.jsonl` 零互相引用。 |
| **B-05** | High | **`confirmed`** | `WFG/prd.md:9,16`、`WFG/design.md:12,14,20`、`WFG/implement.md:10-11` | 零重定向（全量拒绝 3xx、不记录 Location、禁降级）已修复，`responses` 已移出 P0。**未闭环且存在严重回归**：(1) **1,024× 预算回归**：`WFG/design.md:12` 写“**请求和响应各有 16 MiB 上限**”，直接违反已签署 `Plan:170,236,266` 的请求正文 **`<= 16 KiB`** 硬上限；(2) 仍未处理 `Info.plist:25-35` ATS 仅放行 `127.0.0.1` 的源码事实（`http://localhost:11434` 仍会报 `-1022`）；(3) 未规定 `URLSessionConfiguration.ephemeral`、`connectionProxyDictionary = [:]`、禁用 cookie/cache/credentialStorage 与复用 `LoopbackURLPolicy`（`ConfigurationValidation.swift:183-199`）；(4) `WFG/design.md:14` 仍缺少不可逆每轮随机占位符（`<REDACTED_SECRET_#N>`）、`Text(verbatim:)` + BiDi/ANSI 清洗与重试上限（`<= 1`）；(5) 内部自相矛盾：`WFG/design.md:12` 写 `Responses 留作 P1`，`:20` 写 `P2 是 Responses`，`WFG/prd.md:9` 仍保留 `SSE/Responses 能力探测`。 |
| **B-06** | High | **`confirmed`** | `FSP/prd.md:16`、`FSP/design.md:7-11,18,21,24,33`、`FSP/research/codex-file-search.md:78-108` | `/`、`~` 已收敛为已授权 root 内虚拟导航，枚举不跟随目录符号链接、path components 判定、`lstat`、环与硬链接 fail-closed 已落入 `FSP/design.md:11,21`。**未闭环**：(1) `FSP/design.md:18` 仍仅排除敏感**目录**且声明“排除清单可配置”，缺少不可移除的敏感**文件**预览阻断清单（`.env*`、`*.pem`、`*.key`、`*.p12`、`*.kdbx`、`id_rsa*`、`.npmrc`、`.netrc`）；(2) `FSP/design.md:10,24` 定义 `PreviewProvider` 读取 `<= 4MiB`/文本 `<= 256KiB`（且与 `:33` “MVP 仅元数据”存在范围张力），未要求文本脱敏与 `clipboard.md:26` 的 off-main ImageIO 降采样；(3) 未按 `SEC:31` 诚实记录 `lstat` 与 `NSWorkspace.open` 间的残余 POSIX TOCTOU 窗口；(4) `FSP/design.md:7-11`（`FileSearchRoot`/`FileSearchResult`/`PreviewProvider`）与 `research/codex-file-search.md:78-108`（`AuthorizedRoot`/`FileSearchItem`/`FilePermissionStore`）的 Swift 6 协议命名与 `generation` 签名仍未统一冻结。 |
| **B-07** | High | **`confirmed`** | `FSP/design.md:8-9,24`、`FSP/implement.md:16`、`WFG/design.md:7,9,12`、`WFG/implement.md:11,19` | `WFG/design.md:7,9,12` 补齐了部分数字（manifest 256 KiB / 32 节点 / 64 边 / 64 变量 / 队列 8 / 历史 20 / 空闲 30s / 总时长 120s）。**未闭环**：(1) `FSP/design.md:24` 写“**固定 5 次冷启动**和 20 次热查询，首批 20 条元数据 p95 <= 300ms”——5 个样本算 `p95` 在统计上等价于 `max`（应 `N >= 30`），且仍未解开“冷枚举 10 万文件 + 全局排序 `<= 300ms`”的物理矛盾，也缺少合成树拓扑参数、主线程 100ms 心跳检查与 `R-01..R-07`；(2) `FSP/implement.md:16` 仍强制运行本机未安装的 **`Swift format`**（`HANDOFF:48`），两任务 `implement.md` 均未列出精确可执行命令（`apps/mac-devpilot/scripts/verify.sh unit` / `build` / `bundle`、`git diff --check`）；(3) `WFG/design.md:12` 的 **`16 MiB`** 与 `Plan:170,236,266` 的 `16 KiB` 冲突，“固定事件上限”、单帧上限、“bounded output”字节上限、“重试上限”（`WFG/implement.md:11`）及 `400 ms` 冷却均无数值；两任务均未纳入 `R-01..R-07` 与 `EXP-01/03/06`。 |
| **B-08** | Med | **`needs-decision`** | `FSP/design.md:7,8,15,24`、`FSP/implement.md:11` | 未改动。MVP 索引究竟采用**纯内存快照**还是**磁盘版本化 SQLite**（及 `0700/0600` 路径、未知版本/损坏只读保留原字节的 `fail-closed` 合同）仍未拍板；同时 `FSP/design.md:15` 仍保留“面板关闭取消未完成查询、预览和枚举”，与 10 万文件 `indexing` 生命周期及“重建索引”仍自相矛盾。 |
| **B-09** | Med | **`confirmed`** | `WFG/design.md:7,9,14,28`、`WFG/implement.md:4,15-16,22` | 无环 DAG、导入默认 `disabled` + 仅引用既有 `GatewayProfile ID`、禁 shell 插值、20 条内存环形缓冲已修复。**未闭环**：(1) `WFG/design.md` 全文未出现 `ActionOrigin` 来源传播真值表与参数本地快照装订（`Plan:244-247`）；(2) 未纳入高危生态进程保护白名单（`Orca`/`Hermes`/`OpenClaw`/`limactl`/`ollama`，`Plan:248`）；(3) `WFG/implement.md:15` 保留 JSON/时间戳/Base64/URL 等微工具模板，但未要求回写剪贴板附加 `org.nspasteboard.transienttype` 与自写 marker，亦未明确与 Phase 1a 微工具共享实现（`Plan:250-252`）。 |
| **B-10** | Med | **`fixed`** | `FSP/implement.jsonl:1-8`、`FSP/check.jsonl:1-6`、`WFG/implement.jsonl:1-9`、`WFG/check.jsonl:1-7`、`FSP/task.json:7-10,23`、`WFG/task.json:7-10,23`、`FSP/prd.md:13-17`、`WFG/prd.md:13-16`、`BASE:10` | 两任务 `implement.jsonl`/`check.jsonl` 已补入 `clipboard.md`、`release.md`、`SECURITY.md` 与 `PHASE0-HANDOFF.md`；`task.json` 已补 `dev_type`/`package`/`scope`/`relatedFiles`；`prd.md` 已改为“待决策门禁”；`BASE:10` 已补审计轮次产物约定。（非阻断小缺口：`FSP/check.jsonl` 漏引 `PHASE0-HANDOFF.md`，`WFG/implement.jsonl` 漏引 `service-catalog.md` 及跨任务设计文件，审计产物未入 `check.jsonl` 见 `RED-019`。） |
| *(B-11)* | *Low* | **`fixed`** | `FSP/design.md:26-34`、`WFG/design.md:22-29` | 两份 `design.md` 均已补齐五列 `Alfred 行为映射` 表。（残余键位细节归入 `M-08`。） |

---

## 2. Round 1 Red Findings 逐条复审（`RED-001` .. `RED-021`）

| ID | 级别 | 状态 | 当前引用 (`artifact:line`) | 复审证据与残余缺口 |
| :--- | :---: | :---: | :--- | :--- |
| **RED-001** | High | **`fixed`** | `WFG/prd.md:16`、`WFG/design.md:7,20,27`、`WFG/implement.md:4,16` | 定时器触发与定时自动化已从 P0/P1 移除，明确属于 Track B S3，“当前任务不实现、不注册后台监听”。（建议顺手清理 `WFG/implement.md:19` 残留的“定时睡眠唤醒”字样并补引 `Plan:133` S3 解锁前提。） |
| **RED-002** | High | **`needs-decision`** | `FSP/prd.md:17`、`FSP/design.md:4,18`、`WFG/prd.md:16`、`WFG/design.md:9,20` | **阻断性未闭环**：(1) 两份 `design.md` 均无对照 `Plan:265-267` 的“攻击面预算账本”；(2) `FSP/prd.md:17` 宣称“新增文件访问信任面预算为零”，但 `FSP/design.md:4,18` 在非沙箱进程中新增了目录枚举、`NSOpenPanel` 授权根、文件预览与 `NSWorkspace.open` 动作，属于实质新增信任面，需业主明确批准预算增量而非以“预算为零”掩盖；(3) `WFG/design.md:20` 的 P2 超预算项（多 provider、并行 fan-out、webhook、MCP 入站、任意脚本）未标 `BLOCKED` 及所需签署（`Q-12` 已明文关闭 MCP 入站），且 P0 未约束单 manifest 最多 32 节点不得突破 `Outbound = 1`（多 `GatewayProfile` 外发）。 |
| **RED-003** | High | **`fixed`** | `WFG/design.md:12`、`WFG/implement.md:10` | 已与 `LoopbackHTTPProbe.swift:158-163` 及 `SEC:38` 对齐：对所有 3xx 恒定拒绝（含同主机与 HTTPS→HTTP 降级），不记录 `Location`。（建议在 `WFG/implement.md:19` 显式列出同主机 302/307、跨主机、协议降级与 `..` 相对路径 4 条 negative tests。） |
| **RED-004** | High | **`confirmed`** | `WFG/design.md:12`、`WFG/implement.md:10,19` | 虽新增了响应上限、空闲 30s、总时长 120s，但：(1) 请求上限误写为 **`16 MiB`**，较已签署 `Plan:170,236,266`（`16 KiB`）扩大 **1,024 倍**；(2) “固定事件上限”无具体数值，缺少单帧字节上限、累计字符上限与最多 1 次重试上限；(3) 网关层未写“单在途请求”与 `URLSession.AsyncBytes` pull 反压（`Plan:168,170`），且未定义“未终止即超限”SSE 失败路径与合成测试。 |
| **RED-005** | High | **`confirmed`** | `WFG/design.md:14`、`WFG/implement.md:15`、`FSP/design.md:10,24` | **完全未修复**。`WFG/design.md:14` 的 Strict `onDevice` 敏感上下文清单仍仅列“剪贴板、日志、截图”，未纳入文件搜索的全部产物（路径、名称、元数据、预览片段）；而 `WFG/implement.md:15` 仍保留“本地文件搜索调用”模板，`fileSearch -> modelCall(publicCloud)` 组合仍可绕过 `Plan:240` 边界。 |
| **RED-006** | High | **`confirmed`** | `WFG/design.md:4,7,9`、`WFG/implement.md:4,22` | 仅在 `WFG/implement.md:4,22` 出现 `ActionOrigin` 类型名。`WFG/design.md:7` 的 manifest 字段清单仍无 `origin`/provenance 与跨节点传播规则；`WFG/design.md:4,9` 仍未强制模型输出只能进入提案通道，经本地 schema 校验 + **本地确定性快照参数装订**（`Plan:247`，禁止模型覆写 `serviceID`/`PID`/路径）+ `ConfirmationArbiter` 人工确认，且无“缺失 provenance 一律 fail-closed”条款。 |
| **RED-007** | High | **`confirmed`** | `WFG/design.md:7,9`、`WFG/implement.md:5,14`、`FSP/design.md:18` | 已补充“仅引用本地既有 `GatewayProfile ID`”和“导入默认 `disabled`，启用需人工审阅”。**未闭环**：(1) 仍未规定 manifest 中 `权限声明`（`WFG/design.md:7`）仅是“请求”而非授予，必须逐项由用户批准、默认拒绝并记录用户授权；(2) 重写 `WFG/design.md:9` 时反而丢失了原先“不能改变命令策略、终止确认或凭据访问规则”的表述，且仍未禁止 manifest 覆盖文件搜索的已授权 root 与排除清单（`FSP/design.md:18`）；(3) 未规定导入审阅界面须展示完整权限请求与出站目的地。 |
| **RED-008** | High | **`confirmed`** | `FSP/prd.md:10,17`、`FSP/design.md:7,18`、`FSP/implement.md:4` | 已决定不启用 App Sandbox 并删除 `security-scoped bookmark`。**未闭环**：在非沙箱前提下，`FSP/design.md:18` 仍写“排除清单**可配置**且必须显式展示”，未将 `~/.ssh`、`~/.aws`、`~/Library/Keychains`、凭据文件（`.env*`/`*.pem`/`*.key`/`id_rsa*`）固化为**不可移除的硬排除基线**，也未如实声明 root 边界仅为进程内逻辑校验而非 OS 内核沙箱边界。 |
| **RED-009** | High | **`confirmed`** | `FSP/design.md:11,21`、`FSP/implement.md:6,16`、`FSP/research/codex-file-search.md:130` | **设计主干已闭环，实施与边界细节残余（降为 Medium 级残余）**：`FSP/design.md:11,21` 已冻结路径标准化 + 符号链接解析 + `path components` 判定（禁字符串前缀）、逐段 `lstat`、动作前重验 `dev/inode/size/mtime`、目录符号链接/环/硬链接/root 替换 fail-closed。**残余缺口**：(1) `FSP/implement.md:6,16` 仍未逐项写入 `research:130` 的负面测试矩阵（兄弟前缀 `Projects-evil`、APFS 大小写/`/private` firmlink、硬链接、根目录替换、身份改变、目录环、超长路径，`SEC:37`）；(2) `FSP/design.md:21` “硬链接 fail-closed”需限定针对普通文件（`S_ISREG && st_nlink > 1`，避免误杀 `st_nlink >= 2` 的正常目录）并明确跨设备 `st_dev` 策略；(3) 未按 `SEC:31` 声明 `lstat` 到 `NSWorkspace.open` 间的残余 POSIX TOCTOU 边界。 |
| **RED-010** | High | **`fixed`** | `FSP/research/codex-file-search.md:80`、`FSP/prd.md:16`、`FSP/design.md:9,21,29` | `research:80` 已更新为 `authorizedRoots, currentDirectory; home/filesystemRoot deferred`，消除与 `design` 的直接矛盾。（建议在 `FSP/implement.md:6` 显式列出“未授权 scope fail-closed 且零文件系统 I/O”单测。） |
| **RED-011** | High | **`fixed`** | `FSP/prd.md:11`、`FSP/design.md:4,21`、`FSP/implement.md:10` | 已放弃独立面板与第二热键，明确作为统一 `QuickCommand` 面板的 `find` mode，并在 shell 与 `GlobalHotKeyRegistry` 交付前标记 `BLOCKED`。（注：解阻前须在 Phase 1a `QuickCommandPanel` 契约中冻结 `/find ` 精确命令词与 `CombineLatest4` 仲裁优先级。） |
| **RED-012** | Med | **`fixed`** | `FSP/design.md:26-34`、`FSP/prd.md:7,16` | 已在 `FSP/design.md:26-34` 落地五列 `Alfred 行为映射` 表，并在 `FSP/prd.md:16` 声明全盘/主目录/Spotlight/File Buffer/Recent Documents 不属于本任务。（建议补充 `in` 内容搜索与文件类型过滤两行映射，并将 `FSP/prd.md:7` 措辞改为“已确认的公开行为事实”。） |
| **RED-013** | Med | **`confirmed`** | `FSP/prd.md:4,9`、`FSP/design.md:37`、`WFG/prd.md:10` | **完全未修复**。三处文本未变，仍缺少“证据仅限 Alfred 公开文档与本机可观察用户态行为”、禁止反编译/逆向 Alfred 二进制资源、禁止运行 `npx rea-agents setup` 或向本机/外部 Agent 配置安装 REA/MCP/Hopper/IDA/JEB 的硬约束（`Plan:306` `Q-11`）。 |
| **RED-014** | Med | **`confirmed`** | `WFG/prd.md:15`、`WFG/design.md:16-17` | 已为 LiteLLM 补充日期 `2026-12-12` 与 `NOASSERTION`，并将 `nanobot` 消歧为 `HKUDS/nanobot`（MIT 样本、非依赖）。**未闭环**：`Flowise`（`NOASSERTION`）与 `n8n`（Sustainable Use License，非 OSI 开源）仍无仓库 URL、许可证核验记录与“禁止复制节点定义/元数据/代码”的同级审查门，章节标题仍称 `开源方案取舍`。 |
| **RED-015** | Med | **`confirmed`** | `WFG/design.md:12`、`WFG/implement.md:10` | **完全未修复**。未引用 `LoopbackURLPolicy`（`ConfigurationValidation.swift:183-199`）拒绝 userinfo/query/fragment/百分号编码主机与超长 URL，未规定 `onDevice` 字面 loopback 解析复核（防 DNS 漂移）与能力缓存 key 绑定（`endpoint + credentialRef + trustClass`）。 |
| **RED-016** | Med | **`needs-decision`** | `WFG/design.md:12`、`WFG/implement.md:10,22`、`Info.plist:25-35` | **完全未提及**。源码 `apps/mac-devpilot/Apps/MacDevPilot/Info.plist:25-35` 仅对 `127.0.0.1` 放行 HTTP，未放行 `localhost`/`[::1]` 也无 `NSAllowsLocalNetworking`。必须拍板并记录：(a) 沿用 `LoopbackHTTPProbe.swift:38` 将 `localhost` 规范化为 `127.0.0.1` 且不改 `Info.plist`，或 (b) 按 `Plan:239` 启用 `NSAllowsLocalNetworking`（严禁 `NSAllowsArbitraryLoads`）并按发布规范声明能力变更。 |
| **RED-017** | Med | **`confirmed`** | `FSP/design.md:24`、`FSP/implement.md:16`、`FSP/research/codex-file-search.md:115,121,162` | 新增了记录项列表与脚本/JSON 证据要求，但仍缺少：fixture 生成规格（深度/扇出/文件名分布/Unicode 与链接比例）、合法 `p95` 样本量（当前仅 5 次冷启动、20 次热查询）、主线程 100ms 心跳断言、JSON 证据报告路径，以及索引最大条数/字节数/深度上限。 |
| **RED-018** | Med | **`confirmed`** | `FSP/research/codex-file-search.md:8,44`、`ServicesSettingsView.swift:247`、`PortsView.swift:485-500` | **半改导致文件内自相矛盾**：`research:8` 已更正并承认 `ServicesSettingsView.swift:247` 使用 `NSOpenPanel`，但**同文件 `:44` 仍写“未发现 … `NSOpenPanel` … 现有 `NSWorkspace` 使用主要是打开系统设置/读取前台应用”**；且 `PortsView.swift:485-500`（`validatedDirectory(identity:)` 后调用 `NSWorkspace.shared.open(url)`）的现网先例与符号扫描命令/commit 仍完全缺失。 |
| **RED-019** | Med | **`confirmed`** | `FSP/prd.md:22`、`WFG/prd.md:21`、`FSP/check.jsonl:1-6`、`WFG/check.jsonl:1-7`、`BASE:8-10` | `BASE:10` 补充了 Round 1 产物路径与 Round 2 要求。**未闭环**：两份 PRD 仍写死模型供应商名（`Antigravity/Gemini Neon、MiniMax-M4、Codex`）；未定义 High/Med 严重度口径与闭环判定状态；两份 `check.jsonl` 均未引用 `.trellis/tasks/12-12-alfred-audit/**` 或 `BASE`。 |
| **RED-020** | Med | **`confirmed`** | `FSP/research/codex-file-search.md:4`、`FSP/research/codex-repo-architecture.md:3`、`WFG/research/codex-repo-architecture.md:3`、`BASE:7` | **完全未修复**。三份研究文档及 `BASE:7` 均未附可核验只读命令摘要与禁读命令清单（禁 `env`/`printenv`/`security dump-keychain` 等，对照 `HANDOFF:55` 真实环境变量泄露教训）。 |
| **RED-021** | Med | **`confirmed`** | `WFG/design.md:14`、`WFG/implement.md:9,19`、`WFG/implement.jsonl:8` | **完全未修复**。`WFG/design.md:14` 未增加凭据生命周期状态机（create/read/rotate/delete/export-deny/migrate 及孤儿引用失败态），未在 `design.md`/`implement.md` 显式继承 `EXP-01 NOT_RUN` 阻塞门禁与“测试禁读用户登录 Keychain”约束。 |

---

## 3. Round 1 MiniMax Findings 逐条复审（`H-01` .. `H-04`、`M-01` .. `M-11`）

| ID | 级别 | 状态 | 当前引用 (`artifact:line`) | 复审证据与残余缺口 |
| :--- | :---: | :---: | :--- | :--- |
| **H-01** | High | **`confirmed`** | `WFG/prd.md:11`、`WFG/design.md:9,20`、`WFG/implement.md:4,19,22` | 归属已明确（本任务 P0 新建 `ConfirmationArbiter`），但 `WFG/design.md:9` 与 `WFG/implement.md:4,19` 仍缺少核心交付判据：单槽 `{owner, proposal}`、`400 ms` 防连击冷却、`hidePanel` 不取消已提交动作（显隐解耦），以及统一接管端口终止确认（`Plan:152,158-163`）。 |
| **H-02** | High | **`confirmed`** | `WFG/prd.md:11`、`WFG/design.md:7,20`、`WFG/implement.md:4,14` | **未闭环**。`WFG/implement.md:4` 直接写“P0 入口仅统一 QuickCommand 的手动 keyword/menu/hotkey”，但源码中不存在 `QuickCommandPanel`（本轮 `rg` 0 命中），`WFG/prd.md:11` 也未列出 `QuickCommandPanel`/Phase 1a；`WFG/design.md` 既未冻结入口命令词/模式路由/剪贴板回退（`/etc/hosts`、`@gmail`）契约，也未像 `FSP/design.md:21` 那样将原生入口标记为对 Phase 1a 的 `BLOCKED` 依赖。 |
| **H-03** | High | **`fixed`** | `FSP/prd.md:16`、`FSP/design.md:9,21,29`、`FSP/research/codex-file-search.md:80` | 已明确 `/` 与 `~` 仅在已授权根目录内作为虚拟导航令牌，不扩大权限，未配置匹配根目录时仅展示选择目录入口；全盘/主目录搜索明确排除在本任务外。 |
| **H-04** | High | **`confirmed`** | `WFG/design.md:12,14`、`WFG/implement.md:10,19` | `WFG/design.md:12` 补入了拒绝 `:cloud`、代理转发与未声明端点。**未闭环**：仍缺少 `Plan:238-240,266` 的其余关键条款——(1) 三态 `onDevice`/`privateGateway`/`publicCloud` 由用户显式分类及 endpoint 变更时失效机制；(2) 无可用 `onDevice` 模型时**明示阻塞报错引导配置、绝不静默降级至云端**；(3) `Info.plist` ATS 约束；(4) `WFG/implement.md:19` 缺少可执行 negative 用例清单与 Strict 100% 拦截门禁。 |
| **M-01** | Med | **`confirmed`** | `WFG/prd.md:15`、`WFG/design.md:17` | 补了 LiteLLM 读取日期与 `HKUDS/nanobot` 消歧，但仍无 `research/oss-runtime-selection.md` 证据文件，未留痕 Flowise/n8n 仓库 URL 与许可证，亦未对沙箱、取消、并发、导入格式给出结构化结论。 |
| **M-02** | Med | **`confirmed`** | `WFG/prd.md:9,16`、`WFG/design.md:12,20`、`WFG/implement.md:10` | P0 已统一为 `chatCompletions`。**未闭环**：(1) `WFG/design.md:12`（`Responses 留作 P1`）与 `:20`（`P2 是 Responses`）及 `WFG/prd.md:9`（已确认含 `Responses 能力探测`）三处互相冲突；(2) OpenAI 最小协议面仍未冻结（`baseURL` 与 `/v1` 拼接规范化防 `/v1/v1`、认证/组织头、错误分类 taxonomy、tools/structured output 支持边界、`usage` 计量、`/v1/models` 缓存失效与探测失败降级语义）。 |
| **M-03** | Med | **`confirmed`** | `WFG/design.md:7`、`WFG/implement.md:16` | Workflow 运行历史已限定为最多 20 条内存环形缓冲、退出即清除。**未闭环**：`@bot` 多轮会话历史（`≤20 轮`）、**一键清空**入口、清空同步重置 `ActionOrigin` 链（`Plan:162,266`），以及 Workflow run 历史与 `@bot` 会话历史的边界仍未定义。 |
| **M-04** | Med | **`fixed`** | `WFG/design.md:7,9` | P0 已移除剪贴板/文件事件与定时器触发，并明确并发 1 + 额外触发排队上限 8，消除了多事件触发器饿死与无界队列风险。（建议补一句：队满第 9 次触发显式拒绝并记审计摘要，且确定性本地动作与长模型调用区分槽位或明确排队反馈。） |
| **M-05** | Med | **`confirmed`** | `WFG/design.md:7,9`、`WFG/implement.md:14` | 同 `RED-007`：虽新增默认 `disabled` 与 `GatewayProfile ID` 限制，但仍缺少逐项权限批准时机（导入 vs 首次运行）、来源记录与撤销、敏感组合拒收（`敏感上下文 -> publicCloud`）及导出零凭据/零历史契约。 |
| **M-06** | Med | **`confirmed`** | `FSP/design.md:24`、`FSP/implement.md:16` | 同 `RED-017`/`B-07`：测量协议仍不可复现（5 次冷启动算 `p95`、无 fixture 生成规则、无机器/CI 执行策略、无报告路径与签署主体）。 |
| **M-07** | Med | **`needs-decision`** | `FSP/design.md:7,8,24`、`FSP/implement.md:11` | 同 `B-08`：MVP 是否跨重启持久化索引尚未拍板；`索引版本` 与 `重建操作` 仍暗示持久化，但无数据结构、内存预算、条数/字节上限与损坏只读保留合同。 |
| **M-08** | Med | **`confirmed`** | `FSP/prd.md:21`、`FSP/design.md:12,30-33`、`FSP/implement.md:12` | `FSP/design.md:30-33` 仅在映射表出现 3 个快捷键，仍无完整按键契约表（上下/左右目录导航、`Esc`、`⌘C`、`Return`、`⌘↩`、`⌘⇧I`）、IME `hasMarkedText()` 期间左右键/回车/空格处理规则，且 `FSP/design.md:30` 的“**Return/空格打开**”未消歧在搜索框中输入普通空格与打开动作的冲突。 |
| **M-09** | Med | **`confirmed`** | `FSP/prd.md:21`、`FSP/design.md:15`、`FSP/research/codex-file-search.md:144-152` | **完全未修复**。`FSP/design.md:15` 仍无失败矩阵表（`情况 -> UI/状态 -> 用户动作`），`incomplete` 进出条件与损坏索引只读保留均未落盘。 |
| **M-10** | Med | **`confirmed`** | `FSP/prd.md:8,11` | **半改导致文档内自相矛盾**：`FSP/prd.md:11` 新增说明 `A′` 单面板与热键尚未实现，但 **`:8` 仍保留“需要复用现有 QuickCommand/权限/隐私边界”**，未删除“现有 QuickCommand”不实陈述。 |
| **M-11** | Med | **`confirmed`** | `FSP/task.json:10,20-26`、`WFG/task.json:10,20-26`、`WFG/design.md:20`、`WFG/implement.md:14-15,22`、`FSP/implement.md:19` | 两份 `task.json:10` 仍标 `P2` 且 `subtasks`/`children`/`parent`/`notes` 为空，与 `WFG/design.md:20` 的 P0 冲突；同时 `WFG/design.md:20`（文件搜索调用与导入属 P1）与 `WFG/implement.md:14-15,22`（阶段 3 实现导入与文件搜索调用、P0 先交付文件搜索调用协议）直接矛盾，且该共享协议在两份 `design.md` 中零定义。 |

*(注：Round 1 Low 项快速抽查：`RED-022` 事件触发移出 P0 已随 `RED-001` 缓解；`RED-023` 运行历史不落盘已于 `WFG/design.md:7` 修复，导出不含凭据/历史仍待补；`RED-024` 同 `H-01` 仍缺 `400 ms`/单槽/显隐解耦；`L-05` 枚举期不跟随符号链接与环跳过计数已于 `FSP/design.md:11,21` 修复。)*

---

## 4. 本轮修订新引入的回归与自相矛盾汇总

1. **[High 回归] `WFG/design.md:12` 请求体上限写为 `16 MiB`**：直接突破已签署 `Plan:170,236,266` 的 **`16 KiB`** 请求正文硬上限 **1,024 倍**（归并入 `B-05`/`B-07`/`RED-004`）。
2. **[Med 自相矛盾] `Responses` 阶段归属三处冲突**：`WFG/prd.md:9`（当前已确认含 `Responses 能力探测`） vs `WFG/design.md:12`（`Responses 留作 P1`） vs `WFG/design.md:20`（`P2 是 Responses`）（归并入 `B-05`/`M-02`）。
3. **[Med 自相矛盾] 半改残留**：
   - `FSP/research/codex-file-search.md:8`（承认 `ServicesSettingsView.swift:247` `NSOpenPanel`） vs 同文件 `:44`（仍称 `未发现 ... NSOpenPanel`）（`RED-018`）；
   - `FSP/prd.md:11`（`A′` 未实现） vs 同文件 `:8`（仍称 `复用现有 QuickCommand`）（`M-10`）；
   - `WFG/implement.md:16`（定时/睡眠唤醒不在本任务实现） vs 同文件 `:19`（仍保留 `定时睡眠唤醒保持单独门禁`）（`B-02`/`RED-001`）。
4. **[Med 协议空心化] 跨任务协议归属与阶段冲突**：`WFG/implement.md:22` 与 `FSP/implement.md:19` 把“本地文件搜索调用协议”交给 Workflow P0 定义，但 `WFG/design.md:20` 把“文件搜索调用”放在 P1，且两份 `design.md` 均未写出任何协议/DTO（`B-04`/`M-11`）。
5. **[Med 交互冲突] `FSP/design.md:30` “Return/空格打开”未消歧搜索框输入空格**：未说明是仅首位空格触发、聚焦结果列表触发，还是如何兼容 IME `hasMarkedText()`（`M-08`）。

---

## 5. 最终裁决与最小闭环清单（APPROVE 前置条件）

### 裁决：**REVISE**

当前仍存在多条阻断级 High 未闭环（特别是 **`16 MiB` vs `16 KiB` 回归**、`RED-005` 文件搜索产物漏出敏感上下文、`RED-006` `ActionOrigin`/快照装订缺失、`RED-007` 权限逐项审批与防覆写缺失、`RED-008`/`B-06` 非沙箱不可移除敏感目录/文件硬排除缺失、`H-01`/`B-03` `CR-L2-006/007` 与 `EXP-01` 门禁缺失、`H-02`/`B-04` `WFG` 未声明 Phase 1a `BLOCKED` 与设置 400pt 分段控件溢出、`H-04` Q-02 无 `onDevice` 阻断不降级缺失，以及 `RED-002` 攻击面预算账本），**不满足无未处理 High 的放行条件**。

### 进入 APPROVE 所需的最小闭环动作

1. **三项必拍板决策（`needs-decision`）**：
   - **`RED-002` 攻击面预算账本**：在两份 `design.md` 补全对照 `Plan:265-267` 的预算表；如实登记文件搜索的非沙箱本地文件访问/动作信任面增量并获取业主签署（删除 `FSP/prd.md:17` 矛盾的“预算为零”措辞）；将 `WFG/design.md:20` P2 超预算项标 `BLOCKED` 并限制 P0 单 manifest 不得突破 `Outbound = 1`。
   - **`B-08`/`M-07` 索引持久化决策**：拍板 MVP 为“纯内存快照（删持久化歧义，解耦瞬时查询取消与后台建索引）”或“版本化 SQLite（补 `0700/0600`、条数/字节上限与未知版本/损坏只读保留）”。
   - **`RED-016` ATS 策略决策**：明确 `onDevice` HTTP 是沿用 `LoopbackHTTPProbe.swift:38` 将 `localhost` 规范化为 `127.0.0.1`（保持现 `Info.plist:25-35` 不变），还是按 `Plan:239` 启用 `NSAllowsLocalNetworking` 并声明发布能力变更。
2. **Task 2 (`WFG`) 阻断级修订**：
   - 立即将 `WFG/design.md:12` 请求正文上限由 `16 MiB` 改回 **`16 KiB`**（对齐 `Plan:170,236,266`），补齐单帧/事件数/输出/重试（`<= 1`）上限、`URLSessionConfiguration.ephemeral`、`connectionProxyDictionary = [:]`、`LoopbackURLPolicy` 校验继承、`AsyncBytes` pull 反压、`EgressGate` 不可逆占位符 + `Text(verbatim:)` + BiDi/ANSI 清洗，并统一 `Responses` 归属（P2）及冻结最小协议面（含 `/v1` 拼接规范化）。
   - 补全 Q-02 全部 4 条（三态用户分类及变更失效、无 `onDevice` 明示阻塞绝不静默降级云端、ATS 规则、100% 拦截 negative 用例）并将**文件搜索产物**纳入 `WFG/design.md:14` 的敏感上下文清单（`RED-005`）。
   - 补全 `ConfirmationArbiter` 契约（单槽 `{owner, proposal}`、`400 ms` 冷却、显隐解耦、覆盖端口终止）、`ActionOrigin` 传播真值表与本地快照参数装订、生态进程保护白名单、导入权限“请求=默认拒绝+逐项批准+禁改策略/root/排除清单”、`CR-L2-006/007` 与 `EXP-01 NOT_RUN` 前置门禁、凭据生命周期状态机、剪贴板回写 `transienttype`、`@bot` 会话一键清空与 `WFG` 对 Phase 1a `QuickCommandPanel`/`GlobalHotKeyRegistry` 的 `BLOCKED` 声明。
   - 对齐 P0/P1 切分（将 `导入` 与 `本地文件搜索调用` 明确移出 P0 或冻结跨任务只读协议并互引 `jsonl`），删除 `WFG/implement.md:19` 残留“定时睡眠唤醒”。
3. **Task 1 (`FSP`) 阻断级修订**：
   - 在 `FSP/design.md:18` 固化**不可移除的敏感目录与敏感文件硬排除/禁自动预览清单**（`~/.ssh`、`~/.aws`、`~/Library/Keychains`、`.env*`、`*.pem`、`*.key`、`*.p12`、`id_rsa*`、`.npmrc`、`.netrc`），明确非沙箱为进程内逻辑校验、记录 `NSWorkspace` 残余 TOCTOU、区分 `S_ISREG && st_nlink > 1` 与 `st_dev` 检查，并统一 `design.md` 与 `research` 的 Swift 6 协议命名。
   - 拆分“冷/热索引构建”与“索引就绪后排序查询”指标，将样本量升至 `N >= 30`，补 fixture 规格、100ms 心跳、`R-01..R-07`、JSON 报告路径、完整按键契约表（含 IME 与空格消歧）、失败矩阵表、`SettingsWindowController.swift:182-187` 导航改造项、`implement.md` 负面测试矩阵与精确 `verify.sh` 命令（去掉本机未安装的强制 `Swift format`）。
   - 清理全部半改自相矛盾：`FSP/prd.md:8`（删“现有 QuickCommand”）、`FSP/research/codex-file-search.md:44`（与 `:8` 同步并补 `PortsView.swift:485-500` 与扫描命令）、两任务 `prd.md` 审计口径/模型解绑、`check.jsonl` 注入审计产物、三份研究补只读与禁读命令清单、以及 `RED-013`/`RED-014`/`M-01` 合规与许可证同级留痕。
