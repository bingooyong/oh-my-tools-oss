# Round 3 — 最终对抗审计（Alfred 两任务）

**裁决：REVISE**

审计日期：2026-12-13。审计员：Codex（独立最终复核）。结论只覆盖规划完整性，不把任何计划、静态检查、历史报告或源码事实当作实现完成。

## 0. 范围与只读声明

- 读取：`12-12-alfred-file-search` 与 `12-12-alfred-workflows-openai-gateway` 的 `prd.md`、`design.md`、`implement.md`、`implement.jsonl`、`check.jsonl`、`task.json`、`research/*`；`12-12-alfred-audit/08-referee-verdict.md`、`adversarial-audit-ledger.md`、`rounds/02..07`；上游签署计划 `docs/mac-devpilot/DESKTOP-ASSISTANT-LOCAL-BOT-PLAN.md`、`docs/mac-devpilot/planning/SECURITY.md`、`docs/oh-my-tools-v2/RESOURCE-ACCEPTANCE.md`；以及 `apps/mac-devpilot` 现有源码事实。
- 未修改任何业务代码；未读取 secrets、Keychain、`.env`、用户文件或会话日志。本轮唯一写入是本报告。
- 路径缩写：`FSP` = `12-12-alfred-file-search`，`WFG` = `12-12-alfred-workflows-openai-gateway`，`Plan` = `docs/mac-devpilot/DESKTOP-ASSISTANT-LOCAL-BOT-PLAN.md`。
- 本轮与 Round 2 的关键差异：两任务均已新增「实现前闭环合同（2026-12-13 修订）」（`FSP/design.md:57-62`、`WFG/design.md:62-69`）与「High 门禁证据」（`FSP/implement.md:24-27`、`WFG/implement.md:30-34`）。因此本轮按**当前行号**重新判定，不沿用 Round 2 的行号。

## 1. 总结

**五个旧 High 全部仍 active（5 valid、0 closed），因此不能 APPROVE。**

| 旧 High 主线 | 本轮判定 | 闭环部分 | 仍缺部分 |
|---|---|---|---|
| H1 A′ 单面板/热键/设置归属（B-04/R2-005/H-02/RED-011） | **valid** | 唯一归属 W0、禁第二面板/热键已写入 | 热键事实与源码相反；命令词三方不一致且偏离已签署 `Plan:147`；设置侧栏作者未定 |
| H2 网关统一预算与 ATS/trust（B-05/R2-001/R2-002/H-04） | **valid** | 16 KiB/64 KiB/16 MiB/4096/30s/120s 数值统一，请求与响应预算已分列 | trust class 三处互斥且 `:66` 回退已签署 `Q-02`；`GatewayLimits` 强制条款被 PRD/jsonl 违反；重试范围冲突 |
| H3 预览同一 descriptor 身份链与硬链接/TOCTOU（B-06/R2-004/R2-010） | **valid** | 硬排除不可移除、R-01..R-12 矩阵、typed `previewUnavailable`、NSWorkspace 残余已声明 | 硬链接策略自相矛盾；「同一 descriptor chain」未定义；回退语义不一致；矩阵未落到 implement |
| H4 性能 fixture/证据合同（B-07/R2-011/R2-020） | **valid** | N>=30、heartbeat、报告路径、双架构提及 | 两套互斥 fixture；冷构建预算缺失；证据字段集不一致；R-ID 命名空间冲突；无 format 门禁 |
| H5 跨任务 DTO 与敏感上下文（R2-003/R2-006/B-03/RED-005） | **valid** | 双侧 origin 标记、网关缺字段拒绝、文件上下文强制 Strict | DTO 字段三方不一致；arbiter 归属双重表述；确认面账本未合并；新增本地读取信任面未签署 |

Medium 去重后 **25 条：24 valid + 1 needs-decision，0 invalid**。上一轮唯一 invalid 的 R2-016（transient marker/ActionOrigin/白名单/ProposalDTO）在本轮仍成立为已闭环，不重复计数。

## 2. 五个 High 的逐条复核

### H1 — A′ 单面板 / 热键 / 设置归属：**valid**

已闭环：`FSP/design.md:4,21,54,58` 与 `WFG/design.md:50,63` 已把入口唯一归属 W0，禁第二面板/第二热键/第二设置窗口；`WFG/design.md:50` 对现有面板优先级的描述与源码一致（`MacDevPilotApp.swift:184-207`：`showClipboard()` 四条件 guard + `Publishers.CombineLatest4` 关闭面板）。

仍缺：

1. **「现有 ⌃Space 入口」与源码相反。** `FSP/design.md:58` 写「`GlobalHotKeyRegistry` 只注册现有 `⌃Space` 入口」。源码中不存在任何 ⌃Space 注册：`ClipboardHotKey.swift:29-30` 明确**拒绝** `kVK_Space` + `.control`（注释「Spotlight's other common shortcut uses Control-Space」），`rg kVK_Space apps/mac-devpilot` 只命中该拒绝分支与键名表。采纳该前提等于推翻现有防冲突策略，且 `Plan` 全文未把 ⌃Space 定为 A′ 热键（`Plan:38,120,145,296` 只写「统一低冲突热键」）。
2. **「唯一热键」误述现状，且缺迁移合同。** `WFG/design.md:50` 写「W0 复用唯一热键」。源码存在两套独立 Carbon 注册器：`ClipboardHotKey.swift:120` 与 `SmartBreakDetectors.swift:345`（各自 `RegisterEventHotKey`），`Plan:145` 正是要求 `GlobalHotKeyRegistry` 统一「两套 Carbon handler `kEventHotKeyExclusive`、同步派发与内存泄漏分歧 `ARCH-009`」。当前 artifact 未写两套注册器的迁移范围、冲突期行为与回归证据。
3. **命令词三方不一致且偏离已签署合同。** `FSP/design.md:58` = `find`/`wf`/`@bot`；`WFG/design.md:50` = `/find `/`wf `/`@bot `（前两者带斜杠、`@bot` 不带）；已签署 `Plan:147` = `/svc `/`/port `/`/tool `/`@bot `。设计删掉三个已签署命令词、新增两个，未写修订声明。另 `FSP/design.md:46` 在文件模式内用 `find ` 表示「Reveal in Finder」，与 `find` 模式命令词同名冲突。
4. **设置侧栏作者未定。** 三处归属并存：`FSP/design.md:54`（依赖「Phase 1a … SettingsWindowController 导航改造」）、`WFG/design.md:50`（W0 = 本任务 App 集成负责人）、`WFG/design.md:63`（「设置 UI 由 App 负责人统一提供滚动侧栏」）。同时 `FSP/design.md:58` 禁止文件搜索任务创建设置，`FSP/implement.md:11` 却要求它「在 W0 提供的设置侧栏挂载根目录选择、排除规则、索引状态和重建操作」。谁写 find mode 侧栏段、哪个阶段、验收证据为何，均未冻结。源码仍为 `SettingsWindowController.swift:124-131`（五项 `SettingsPane`）+ `:182-186`（`.pickerStyle(.segmented)`、`maxWidth: 400`）。
5. **逃生开关条款丢失。** `Plan:148` 要求 `⌃Tab`/`⌘K`/可点击 Mode Chip 三种显式切回纯剪贴板检索；`WFG/design.md:50` 只保留「`⌃Tab` 切换」与含糊的「纯检索开关禁前缀」，丢掉 `⌘K` 与 Mode Chip。

### H2 — 网关统一预算与 ATS/trust：**valid**

已闭环：`WFG/design.md:12,65` 与 `WFG/implement.md:11,32` 的预算数值一致（请求 16 KiB、单帧 64 KiB、响应 16 MiB、事件 4096、空闲 30s、总时长 120s、最多重试 1 次、所有 3xx 恒定拒绝且不记录 `Location`）；`WFG/design.md:67` 已把请求/响应预算分列并命名常量 `GatewayLimits.maxRequestBytes = 16_384`；Responses 阶段冲突已消除（`WFG/prd.md:9,16` 与 `WFG/design.md:12,20` 同为 P2）。

仍缺：

1. **trust class 三处互斥，且 `:66` 回退已签署 `Q-02`。**
   - `WFG/design.md:53` = 用户逐个显式分类 `onDevice`/`privateGateway`/`publicCloud`，与已签署 `Plan:237-238,292,297`（`Q-02`/`OD-2`）一致。
   - `WFG/design.md:66` = 机械三态 `onDevice`/`remoteTLS`/`blocked`，删除 `privateGateway`/`publicCloud`，把用户分类替换为 scheme/host 判定，并丢失 `OD-2`「按数据类别分层出云」（`Plan:240,297`：剪贴板/日志/截图默认仅 `onDevice`）。
   - 主机与 scheme 三个口径互斥：`:12`「Strict 仅接受显式 onDevice，只允许解析后的 127.0.0.1 或 ::1」（允许 `::1`）；`:53`「onDevice 只接受字面回环 HTTPS，HTTP 全部停用，含 localhost、::1 和 127.0.0.1」；`:66` 允许「受 Info.plist 明确列出的 loopback HTTP」（即 127.0.0.1 HTTP），并把 IPv6 回环留作「发布检查中明确为 blocked 或单独声明」的未决项。
   - 三者无法同时满足，机械三态判定不可执行。
2. **复用 `LoopbackURLPolicy` 与「禁止字符串匹配」冲突。** `WFG/design.md:12` 写「P0 的 GatewayURLPolicy 复用 LoopbackURLPolicy」，而 `ConfigurationValidation.swift:183-212` 接受 `http` 与 `https`（`:188`）、`localhost` 字符串（`:203`）、`::1`（`:203`）与整个 127/8（`:204-211`），直接违反 `WFG/design.md:66`「不能由字符串匹配推断」。artifact 未写复用时的收窄规则。`Info.plist:25-35` 仅对 `127.0.0.1` 放行 `NSExceptionAllowsInsecureHTTPLoads`；继承合同 `SECURITY.md:38` 允许 health 使用 loopback HTTP/HTTPS，`:53` 的「HTTP 全部停用」属未声明的收紧。
3. **`GatewayLimits` 强制条款被自身文档违反。** `WFG/design.md:67` 要求「所有 PRD、design、implement、jsonl 和验收报告必须引用同一常量」。`WFG/prd.md:1-24` 无任何预算数值或常量引用；两个任务的 `implement.jsonl`/`check.jsonl` 均为文件清单，不含该常量。
4. **重试范围冲突。** `WFG/design.md:12` 写「重试最多 1 次」（无限定），`WFG/design.md:57` 写「仅模型列表瞬时 5xx 可重试一次」。按 `:12` 实现会把 chat/completions 的 5xx 也重试一次。
5. **分类主体与失效链仍缺可执行判据。** `:53` 的「解析、连接目标或 TLS 身份无法验证时拒绝」「每次连接前复核，地址、模型、分类或凭据变化递增 revision」未转成 `WFG/implement.md` 的逐项 negative test 清单（`WFG/implement.md:10,32` 只列 localhost/::1 ATS、代理、DNS 变化、无 onDevice 阻塞、100% Strict，未覆盖 TLS 身份失败、revision 递增后的在途取消与缓存清空、跨地址密钥复用禁止）。

### H3 — 预览同一 descriptor 身份链与硬链接/TOCTOU：**valid**

已闭环：硬排除改为进程内强制且不可由用户移除（`FSP/design.md:39`），用户仅可追加（`:27`）；安全负面矩阵固定为 R-01..R-12（`:60`）；预览禁止把原 URL 交给预览器（`:27,59`）；任一检查失败返回 typed `previewUnavailable`（`:59`）；`NSWorkspace` 末次检查后的竞争窗口作为残余如实记录（`:27,39`）；`FSP/implement.md:26` 把同一 descriptor chain、前后身份复核、硬排除、脱敏失败 typed error 列为 P1 启动前置。

仍缺：

1. **硬链接策略自相矛盾且缺处置结果。** `FSP/design.md:21`「目录符号链接、目录环、硬链接和 root 替换均 fail-closed」（一律拒绝）与 `:27`「按设备和 inode 去重目录，硬链接限制只针对普通文件 nlink > 1」（限定范围）冲突；`:27` 未写普通文件 `nlink > 1` 的处置（拒绝 / 去重 / 仅元数据），而 `:60` 要求「普通文件硬链接」记录拒绝点、typed error 与零正文读取证据。
2. **「同一 descriptor chain」未定义。** `:59` 要求 preview 使用「同一 descriptor chain」，但 `:27` 要求「动作及 P1 预览前重新遍历并比对身份、尺寸、mtime、权限与代次」——即重新建立链路而非同一 fd。「同一」指同一实例还是同一流程未定，而这正是 TOCTOU 性质所在。
3. **回退语义不一致。** `:27`「读取后重验、扫描并脱敏，失败退回元数据」与 `:59`「任一检查失败返回 typed `previewUnavailable`，不得回退到 URL 或正文」并存，元数据回退路径未绑定 typed error。
4. **P0/P1 读取边界重复且口径不同。** `FSP/design.md:10`「P0 正文读取次数必须为零」、`:62`「P0 只元数据」与 `FSP/implement.md:22`「MVP 只展示元数据…单次读取 <=4 MiB，文本片段 <=256 KiB」同段并存，MVP 与 P1 的字节限制归属仍需一句裁决。
5. **矩阵未落到 implement 的逐项映射。** `FSP/implement.md:16` 的测试清单缺「目录硬链接尝试、symlink 替换、root 替换、dev/inode 变化、NUL/越界 `..`、硬排除命中、TOCTOU 尺寸/mtime/权限变化」；`FSP/implement.md:27` 只泛指「R-01..R-12」，无逐 ID 映射。
6. **无上游规范依据。** `SECURITY.md:37` 只要求「符号链接/目录替换风险必须测试」，无硬链接、`openat`/`O_NOFOLLOW`、描述符链或预览脱敏合同；整条链仅存在于 `FSP/design.md` 自身，而 `FSP/implement.jsonl:8` 却把 `SECURITY.md` 标为「路径、资源和隐私安全合同」。

### H4 — 性能 fixture / 证据合同：**valid**

已闭环：`FSP/design.md:32,61` 已给 N>=30 冷/热、首批 p95<=300ms、增量 p95<=100ms、heartbeat<=100ms、报告路径 `apps/mac-devpilot/build/evidence/FileSearch/performance.json`、索引条数/字节上限、双架构与 commit SHA；`FSP/implement.md:16` 给出可执行命令且 `scripts/verify.sh` 确有 `unit`/`build` 子命令（`scripts/verify.sh:19-39`）。

仍缺：

1. **两套互斥 fixture 并存。** `FSP/design.md:36`「100 个目录各 1000 个中英文混合短文件名，另测深层树与超限」（深度 2、扇出 1000）与 `:61`「深度 8、最大扇出 256」冲突：`:36` 的扇出 1000 违反 `:61` 的 256 上限，且 `:61` 自称「固定」而 `:36` 仍是规范正文。
2. **冷构建预算未进入冻结合同。** `:36` 有「冷建 p95 目标 15 秒内」，`:61` 的冻结清单只有查询侧 p95，无冷构建预算；上一轮明确要求的冷构建预算在「固定」条款中缺失。
3. **证据字段集不一致。** `:32` 要求 macOS 版本、架构、文件树拓扑、样本数、缓存状态、CPU、`phys_footprint`、heartbeat；`:61` 要求 arm64 与 Intel 的 `phys_footprint`、样本数、失败样本、commit SHA——丢掉 CPU/缓存状态/macOS 版本，新增失败样本/commit SHA。无单一冻结字段表。
4. **64 MiB 归属三个不同对象。** `:32`「结果缓存 <= 64MiB」、`:34`「最多 100000 条或 64 MiB」（索引数组）、`:61`「索引快照≤64MiB」。
5. **双架构口径冲突。** `:61` 要求同一报告统一记录 arm64 与 Intel；`FSP/implement.md:16` 写「真实授权、Finder、VoiceOver、macOS 14、Intel 单独留证」。`scripts/verify.sh:23-39` 的 `build` 只证明 x86_64 可编译，无 Intel 运行时测量路径。
6. **R-ID 命名空间冲突。** `FSP/design.md:60` 与 `FSP/implement.md:27` 用 R-01..R-12 表示安全负面矩阵，`FSP/implement.md:16` 用 R-01..07 表示 `docs/oh-my-tools-v2/RESOURCE-ACCEPTANCE.md` 的资源项（已核对 `RESOURCE-ACCEPTANCE.md:15-21` 为 R-01..R-07），两者同写入 `build/evidence/FileSearch/`，证据 ID 不可分辨。
7. **无 format/lint 门禁与 NOT_RUN 规则。** 仓库不存在 swift-format 调用（`rg 'swift-format|swift format' apps/mac-devpilot/scripts .github` → 0 命中），`FSP/implement.md:16` 只列 `swift test`、`verify.sh unit`、`verify.sh build`、`git diff --check`，无环境前置与 NOT_RUN 规则；上一轮该条未变。
8. **审计回路未闭合。** 两个任务的 `check.jsonl`（FSP:1-6、WFG:1-7）与 `implement.jsonl` 均未引用本审计产物；`FSP/prd.md:22` 与 `WFG/prd.md:21` 仍写死供应商（Antigravity/Gemini Neon、MiniMax-M4、Codex），无 High/Medium 口径、闭环状态、轮次路径与缺失通道处理。

### H5 — 跨任务 DTO 与敏感上下文：**valid**

已闭环：双侧 origin 标记（`FSP/design.md:10,59`；`WFG/design.md:14,44,55,64`）；网关拒绝缺少字段的 file-search origin（`WFG/design.md:64`）；混入文件名、路径、预览、剪贴板、日志、截图即强制 Strict（`WFG/design.md:55`）；敏感清单已含文件搜索结果与路径（`WFG/design.md:14`）。上一轮 R2-003 的主体缺口已补。

仍缺：

1. **DTO 字段三方不一致。** `WFG/design.md:64` 要求 `FileSearchQueryDTO`/`FileSearchResultDTO`/`FileSearchReading` 均含 `rootID`、`generation`、`ActionOrigin`、`sensitiveClass`、`FileIdentitySnapshot`、`localOnly`；`WFG/design.md:50` 的 W0 签名写输入限 rootID/相对路径/query/limit 1...100、输出限不透明 ID/显示名/类型/generation/origin/敏感级别（输出缺 `rootID`、`FileIdentitySnapshot`、`localOnly`，输入缺 `generation`、`sensitiveClass`）；`FSP/design.md:59` 的清单没有 `localOnly`；`FSP/design.md:10` 的 `FileSearchResult` 描述（路径身份、名称、类型、大小、时间、匹配分数、元数据）不含任何 provenance 字段。所谓「跨任务版本合同」未冻结为单一字段表。
2. **交付顺序与 P0/P1 归属矛盾。** `WFG/design.md:50,64` 把 DTO 归 W0；`WFG/implement.md:15` 把文件搜索调用延后到「共享 DTO 契约和 P1 只读权限交付后」；`FSP/design.md:62` 又把 P1 预览阻塞在「WFG 的 `FileSearchReading` DTO」上，而 `FSP/design.md:59` 把 `FileSearchReading` 定为 P0 唯一读取边界。生产者/消费者顺序与阶段归属未统一。
3. **`ConfirmationArbiter` 归属双重表述。** `WFG/design.md:9,35` 写「本任务 P0 新建」「本任务新建的全局单槽」，`WFG/design.md:63` 与 `FSP/design.md:58` 写「W0 单例持有 / 唯一确认仲裁者」。缺少单一 owner + 阶段 + 签署证据。
4. **跨任务确认面账本未合并。** `FSP/design.md:25` 写「沿用 Phase 1a 两类确认面上限」（`Plan:265` → 确认面 <= 2），`WFG/design.md:43,60` 写「不超过 Phase 1b <=3」（`Plan:266` → <= 3），而 `Plan:158` 把**全局**交互面收敛到 <= 3 类。文件打开/定位/根目录选择新增确认后，合计上限未定义，两份 design 也未给出合并后的单一账本。
5. **新增本地读取信任面仍未签署（needs-decision）。** `FSP/prd.md:17` 只登记 `Outbound=0/Inbound=0/Subprocess=0`；`FSP/design.md:25` 写「协调方批准以合成目录开发」但无具名签署人、无触发条件/缓解/证据表，也未并入 `WFG/design.md:38-45` 的攻击面表。补充事实：`Plan` 全文无文件搜索/文件读取范围（`rg '文件搜索|FileSearch|根目录' Plan` → 0 命中），因此这是对已签署计划的范围扩展，需要显式计划修订而非任务内自登记。

## 3. 其他 Medium（去重后）

| ID | 状态 | 证据与结论 |
|---|---|---|
| M-01 | valid | R-ID 命名空间冲突：`FSP/design.md:60`、`FSP/implement.md:27`（R-01..R-12 安全矩阵）vs `FSP/implement.md:16`（`RESOURCE-ACCEPTANCE.md:15-21` 的 R-01..R-07 资源项），同写入 `build/evidence/FileSearch/`。 |
| M-02 | valid | `WFG/design.md:67` 的 `GatewayLimits` 强制引用条款被 `WFG/prd.md:1-24` 与两份 jsonl 违反。 |
| M-03 | valid | 重试范围：`WFG/design.md:12`（最多 1 次，无限定）vs `:57`（仅模型列表瞬时 5xx）。 |
| M-04 | valid | `FSP/research/codex-file-search.md:69,111,156,166` 仍建议 security-scoped bookmark、entitlement 待验证与「独立文件搜索面板」，与 `FSP/design.md:7,18,54,58` 冲突，却仍被 `FSP/implement.jsonl:1` 与 `FSP/check.jsonl:1` 引用为行为/验收来源。 |
| M-05 | valid | `SECURITY.md` 被 `FSP/implement.jsonl:8` 标为「路径、资源和隐私安全合同」，但其 `:37` 只有符号链接/目录替换测试要求，无硬链接、描述符链、预览脱敏内容。 |
| M-06 | valid | Track B S3 解锁条件（`WFG/design.md:60,69`）遗漏已签署 `Plan:133` 的「探针优先 `DevPilotCore` 编译期内置实现，禁止绕过 `CommandPolicy` 放开任意 Python/Bash 脚本（`BF-003`）」。 |
| M-07 | valid | fixture 拓扑互斥：`FSP/design.md:36`（扇出 1000）vs `:61`（最大扇出 256、深度 8）。 |
| M-08 | valid | 冷构建预算只存在于 `FSP/design.md:36`（15 秒），未进入 `:61` 冻结清单。 |
| M-09 | valid | 证据字段集不一致：`FSP/design.md:32` vs `:61`。 |
| M-10 | valid | 64 MiB 归属三个对象：`:32` 结果缓存、`:34` 索引数组、`:61` 索引快照。 |
| M-11 | valid | 双架构口径：`FSP/design.md:61`（同报告 arm64+Intel）vs `FSP/implement.md:16`（Intel 单独留证）；`scripts/verify.sh:23-39` 只覆盖 x86_64 编译。 |
| M-12 | valid | 无 swift-format/format 门禁与 NOT_RUN 规则（仓库 0 命中），`FSP/implement.md:16` 未覆盖。 |
| M-13 | valid | 审计回路未闭合：两份 `check.jsonl`/`implement.jsonl` 无审计引用；`FSP/prd.md:22`、`WFG/prd.md:21` 仍写死供应商且无口径/轮次路径/缺失通道处理。 |
| M-14 | valid | 命令词偏离已签署 `Plan:147`（`/svc `/`port `/`tool ` 被删、`/find `/`wf ` 新增且无修订声明），并与 `FSP/design.md:58` 拼写不一致。 |
| M-15 | valid | 「现有 ⌃Space 入口」（`FSP/design.md:58`）与源码相反：`ClipboardHotKey.swift:29-30` 明确拒绝该组合，仓库无任何 ⌃Space 注册。 |
| M-16 | valid | 「唯一热键」（`WFG/design.md:50`）与源码两套 Carbon 注册器（`ClipboardHotKey.swift:120`、`SmartBreakDetectors.swift:345`）及 `Plan:145` 的统一要求不符，缺迁移合同。 |
| M-17 | valid | 逃生开关条款丢失：`Plan:148` 的 `⌃Tab`/`⌘K`/Mode Chip 在 `WFG/design.md:50` 只剩 `⌃Tab` 与含糊的「纯检索开关禁前缀」。 |
| M-18 | valid | 设置侧栏作者未定：`FSP/design.md:54`、`WFG/design.md:50`、`WFG/design.md:63` 三种归属；`FSP/implement.md:11` 要求挂载而 `FSP/design.md:58` 禁止创建设置。 |
| M-19 | valid | DTO 字段三方不一致：`WFG/design.md:64` vs `WFG/design.md:50` vs `FSP/design.md:10,59`（`localOnly` 只出现在 `:64`）。 |
| M-20 | valid | 交付顺序矛盾：`WFG/implement.md:15`（等 DTO 与 P1 权限）vs `FSP/design.md:59,62`（`FileSearchReading` 为 P0 边界、P1 阻塞在 WFG DTO）。 |
| M-21 | valid | `ConfirmationArbiter` 归属双重表述：`WFG/design.md:9,35`（本任务新建）vs `WFG/design.md:63`、`FSP/design.md:58`（W0 单例）。 |
| M-22 | valid | 确认面账本未合并：`FSP/design.md:25`（Phase 1a <= 2）vs `WFG/design.md:43,60`（Phase 1b <= 3）vs `Plan:158`（全局 <= 3）。 |
| M-23 | valid | 硬链接处置未定义：`FSP/design.md:21`（一律 fail-closed）vs `:27`（仅普通文件 nlink>1，且无处置结果）vs `:60`（要求记录拒绝点与 typed error）。 |
| M-24 | valid | 「同一 descriptor chain」未定义：`FSP/design.md:59`（同一链路）vs `:27`（预览前重新遍历比对），实例/流程语义未定。 |
| M-25 | **needs-decision** | 新增本地读取信任面未签署：`FSP/prd.md:17` 只登记三项 0，`FSP/design.md:25` 无具名签署人与证据表，未并入 `WFG/design.md:38-45`；且 `Plan` 无文件搜索范围，属已签署计划的范围扩展。 |

**Medium 计数：25 条 = 24 valid + 1 needs-decision + 0 invalid。** `needs-decision` 在签署前不得计为通过。

## 4. 实现前 BLOCKED 门禁（保持）

1. A′：`GlobalHotKeyRegistry` 的真实热键选型（不得沿用被 `ClipboardHotKey.swift:29-30` 拒绝的 ⌃Space 而无签署）、两套 Carbon 注册器（`ClipboardHotKey.swift:120`、`SmartBreakDetectors.swift:345`）的迁移合同、命令词表与已签署 `Plan:147` 的修订声明、设置侧栏唯一作者与阶段、`⌃Tab`/`⌘K`/Mode Chip 逃生开关。
2. 网关：单一 trust class 口径（`WFG/design.md:12`/`:53`/`:66` 三者取一并与已签署 `Q-02` 对齐）、`LoopbackURLPolicy` 复用时的收窄规则、localhost/`::1`/127.0.0.1 与 `Info.plist:25-35` 的逐项映射、重试范围裁决、`GatewayLimits` 在 PRD/jsonl 的落地、TLS 身份失败与 revision 递增的 negative tests。
3. 预览与路径：硬链接处置结果、「同一 descriptor chain」定义、元数据回退的 typed error、R-01..R-12 与 implement 的逐 ID 映射、矩阵 ID 与资源 R-01..R-07 的命名空间分离。
4. 性能与证据：单一 fixture 拓扑、冷构建预算、冻结证据字段表、双架构测量路径（含 Intel 运行时）、format 门禁与 NOT_RUN 规则。
5. 跨任务：单一 DTO 字段表（含 `localOnly`）、`FileSearchReading` 的 P0/P1 归属与交付顺序、`ConfirmationArbiter` 单一 owner、合并后的确认面与本地读取信任面账本及具名签署人、对已签署 `Plan` 的范围修订声明。
6. 审计回路：两份 `check.jsonl`/`implement.jsonl` 引用本审计产物，`prd.md` 的 High/Medium 口径、轮次路径与缺失通道处理。

## 5. 边界声明

本裁决只判断规划 artifact 的内部一致性、与已签署上游合同（`Plan`、`SECURITY.md`、`RESOURCE-ACCEPTANCE.md`）的一致性，以及与当前源码事实的一致性。未运行任何构建或测试，未把任何计划、静态检查、历史报告或局部源码事实当作实现完成；`EXP-01`、`CR-L2-006/007`、Keychain 实机、VoiceOver、Intel/macOS 14 与 Track B S3 仍为未签署的 BLOCKED 项。
