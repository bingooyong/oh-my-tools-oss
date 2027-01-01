# Round 1 · 蓝方盲审报告（Blue Team · 架构验证与保守硬化）

> **Pattern 11 · GLM vs GPT 对抗审计 · Round 1 盲审**  
> **审计方**：蓝方（Orca agent `zcode`，模型 `account:zai-individual-coding-plan/GLM-5.4`）  
> **审计日期**：2027-01-01  
> **基线**：`main` @ `68a5c79ec6ca929459f9740087ecec3096e54c43`；8 份冻结文件 SHA-256 与 `rounds/00-baseline-snapshot.md` **逐项一致**（已用 `shasum -a 256` 复核）。  
> **盲审声明**：本轮**未读取** `rounds/03-round1-red.md`（审计时尚不存在）与 `rounds/01-spec-red.md`；未修改 `PRD.md`、`01`–`06`、任何源码、`00-baseline-snapshot.md`；未执行 `git commit` / `git push`；未触碰 `.env` / `auth.json` / Keychain / cookies / 凭据目录。  
> **证据标注**：`[实测基线]`（直读仓库源码/规范核实）· `[推导估算]` · `[待业务拍板]`。

---

## 0. 执行摘要

**一句话结论**：设计包在**跨文档一致性层面**已相当扎实（06 的 12 项 CR 确实闭环），但在**源码可行性层面**存在一批 06 批评者**未触及**的结构性阻断——最严重的是 Jev 出站路径需改 **3 处**硬编码白名单而非 1 处、轨道 B `48 KiB` 被 **4 处**硬编码 `16 KiB` 校验锁死、以及 `pixelPet` 口型同步与 "PetKit 零修改" **不可兼得**。`06` 的 `APPROVED` 结论应视为**有条件通过**，建议进入 Round 3 而非直接进入 `MVP-01` 编码。

**关键数字**：核验源码锚点 **41 项**，其中完全吻合 **27 项**、行号微偏 **6 项**、归属/类型错误 **4 项**、规范不存在 **4 项**；提出硬化建议 **36 条**（High **11** / Medium **19** / Low **6**）；待拍板项 **9 条**。

**Top-5 阻断级发现（均为 06 未覆盖）**：

| # | 发现 | 证据 |
| --- | --- | --- |
| 1 | `POST /systemone` 除 `EgressGate.acquire` 外，还被 **`GatewayTLSTransport.swift:108–113`**（publicCloud 真实出口）与 **`LoopbackLocalGatewayTransport.swift:123–127`** 两处硬编码 `GET→models / POST→chat/completions` 白名单拦截；PRD/01/04 的 Delta Spec **全部遗漏**，`NEG-EGR-03` 会"通过"但功能彻底不可用 | `[实测基线]` 见 §1.9、§2.1 |
| 2 | 轨道 B `onDeviceExtended = 49_152 B` 在 `.onDevice` 路径上被 `GatewayContracts.swift:6,525`、`LoopbackLocalGatewayTransport.swift:133`、`OpenAICompatibleGateway.swift:14`、`LocalInferenceGuard.swift:52,130–131`、`AlfredCommandCoordinator.swift:474` **多处锁死**；03 §3.1 / 04 §4.3.B.2 只提到来源校验，未提到体积校验 | `[实测基线]` 见 §2.3 |
| 3 | `GatewayTLSTransport.swift:131–139` 写死 `Connection: close`，每个 Jev 请求需 **TCP + TLS 1.3 + HTTP ≈ 3×RTT**；01 §4.2 延迟模型只计 1×RTT。大陆跨境 `+150–400 ms` RTT 下端到端最小 `~686–1476 ms`，**恒超** 300/450 ms 热路径阈值 → 连续 3 次即熔断 open，Jev 对大陆用户**永久失效** | `[实测基线]`+`[推导估算]` 见 §2.1 |
| 4 | `pixelPet` 口型同步（02 §2.2 `reportLipSyncAmplitude` → `PetSpriteLayer` 按 RMS 切 4 档帧）要求修改 `DevPilotPetKit` 的 `PetSignal`（`PetSignal.swift:5–14` 无 `speaking` 相位、无振幅字段）与 `PetPackState`（`PetPack.swift:26–31` 为离散 `{frames:[Int], fps:Int}`），与 PRD §6 "DevPilotPetKit 零修改" **直接冲突**；05 §2.1 自己也写了"（或仅可选纯内存嘴型相位枚举）" | `[实测基线]` 见 §2.2 |
| 5 | 01 的 G3 门禁 `origins == [.userLiteral]`（`:345`）在**诚实标注**下会杀死 7 个决策包中的 **5 个**：包 4 候选记忆摘要、包 5 `userState` 行为遥测、包 6 `proposedOperationSummary`（模型生成 = `.modelProposal` = `.strict`）、包 7 `draftReply`（同上）、包 3 的逻辑悖论（用云端判断"是否太敏感而不能上云"）均非 `.userLiteral`。文档未提供 Jev `state` 字段级来源分类 | `[实测基线]`+`[推导估算]` 见 §2.1 |

---

## 1. 基线核验表

### 1.1 冻结完整性 `[实测基线]`

| 文件 | SHA-256 前 8 位 | 与快照一致 |
| --- | --- | --- |
| `01-jev-decision-engine.md` | `cb15fb9f` | ✅ |
| `02-configurable-avatar-and-voice-spec.md` | `0782f864` | ✅ |
| `03-memory-persona-spec.md` | `924a5cbb` | ✅ |
| `04-connectors-egress-spec.md` | `7f78249a` | ✅ |
| `05-ui-and-task-architecture.md` | `720451bf` | ✅ |
| `06-critic-review.md` | `b8dfeb0a` | ✅ |
| `PRD.md` | `84a46e53` | ✅ |
| `research/jarvis-cyber-companion/README.md` | `c61c91d7` | ✅ |

`git rev-parse HEAD` = `68a5c79ec6ca929459f9740087ecec3096e54c43`，分支 `main` ✅。

### 1.2 PRD.md 锚点核验

| PRD 声称 | 真实源码 `[实测基线]` | 判定 |
| --- | --- | --- |
| `GatewayContracts.swift:399` `enum GatewayConnectionPolicy` | `:399 public enum GatewayConnectionPolicy {` | ✅ 精确 |
| `.localOnly` 阻断 `:404–406` | `:404–406 guard !origins.contains(where: \.localOnly) else { throw .fileSearchOriginBlocked }` | ✅ 精确 |
| 非 `.userLiteral` 上云 `:407–409` | `:407–409 if profile.trustClass != .onDevice && origins != [.userLiteral] { throw .strictDataRequiresOnDevice }` | ✅ 精确 |
| `.strict` `.onDevice` 校验 `:410–414` | `:410–414` 三条件 `verifiedLocalModelID == modelID` / `forwardingDisabled` / `!contains(":cloud")` | ✅ 精确 |
| `EgressGate.acquire :517–543` | 函数签名 `:514–516`，guard 体 `:517–543` | ⚠️ 微偏：省略签名行，建议 `:514–543` |
| 路径白名单 `:526–533` | `let path` `:526`，`switch method` `:527–531`，URL 绑定 `:532–534` | ⚠️ 微偏：闭合括号在 `:534` |
| `LocalInferenceGuard.swift:52` `maxPromptBytes = 16 KiB` | `:52 public static let maxPromptBytes = GatewayLimits.maxRequestBytes  // 16 KiB` | ✅ 精确，但**隐性耦合**：它是 `GatewayLimits.maxRequestBytes` 的别名，非独立常量 |
| `LocalInferenceGuard.swift:53` `maxScanBytes = 64 KiB` | `:53 = ClipboardSecretScanner.maximumScanBytes`（`ClipboardSecretScanner.swift:64 = 65_536`） | ✅ 精确 |
| `SettingsWindowController.swift:301` `contentMinSize = NSSize(width: 720, height: 520)` | `:301` 完全一致 | ✅ 精确 |
| "新增 `ActionOrigin` 枚举" 目标文件 `GatewayContracts.swift`（§6 Delta 表） | `ActionOrigin` 实际定义于 **`WorkflowContracts.swift:142–161`**，`GatewayContracts.swift` 仅引用 | ❌ 归属错误：新增 case 必须改 `WorkflowContracts.swift` |
| `DevPilotTheme` 4 套主题 | `DevPilotAppearance.swift:5–6` `case midnight, daylight, pine, dusk` | ✅，但 `:34–38` 浅色模式强制返回 `.daylight`，实际可渲染面为 `{daylight} ∪ {midnight, pine, dusk}` |
| 共享原语 `DevPilotSettingsCardBox/Row/Divider/Typography/StatusBadge/ButtonStyle` | `:430 / :483 / :454 / :351 / :462 / :323` 全部存在 | ✅ |
| `verify-settings-window.py` 等 6 个既有脚本 | 全部存在于 `apps/mac-devpilot/scripts/` | ✅ |
| `verify-companion-ui.py`（待建） | 不存在 | ✅ 符合预期 |
| 空闲基线 `~0.1% CPU / ~37 CSW/s` | `HANDOFF.md:36–37` 一致 | ✅ |
| `LICENSE` GNU GPL v3 | `LICENSE:1–2` "GNU GENERAL PUBLIC LICENSE / Version 3, 29 June 2007" | ✅ |
| `DevPilotPetKit` 零外部依赖 | `Packages/DevPilotPetKit/Package.swift` 无任何 `.package` 依赖，`platforms: [.macOS(.v14)]` | ✅ |
| 4 套原创 `.petpack` ID `devpilot.pip.{hoodie,aloha,astro}` | `BuiltInPetPacks.swift:5–8`（另含 `devpilot.nyan.bit`） | ✅ |

### 1.3 01-jev-decision-engine.md 锚点核验

| 01 声称 | 真实源码 `[实测基线]` | 判定 |
| --- | --- | --- |
| `:7` `EgressGate.acquire :513–545` | 实际 `:514–543`；`:545` 已是 `consume` 声明 | ⚠️ 与 PRD 的 `:517–543` **互相矛盾**，两者皆非精确 |
| `:28` / `:86` `:407–414` 与 `:526–533` | 同 §1.2 | ⚠️ 同上 |
| `:91` "`:340–345` 强制 `.publicCloud` 必须 https" | `:340–345` 实为 **path traversal 校验**；publicCloud https 在 `:383–386` | ❌ 行号误归属 |
| `:91` "`:423–449` 无 proxy / SNI / DNS global" | proxy `:421`，SNI `:435–437`，trustClass switch `:448–460` | ⚠️ 范围大致覆盖，起止不准 |
| `:91` "`GatewayProfile (:72–77)` 强制 `credentialReference` 与 `baseURL` 过 Scanner" | modelID 扫描 `:73–80`，baseURL/credentialReference 扫描 `:87–89` | ⚠️ 微偏 |
| `:91` "复用 `SessionGatewayCredentials`" | 该类为 **`private final class`**（`AlfredCommandCoordinator.swift:3735`），不可跨文件复用 | ❌ 需先解除 `private` 或抽取——未列入任何 Delta |
| `:377` "注入 `EgressGate` 协议兼容实现" | `EgressGate` 是 `actor`，仓库**无** `EgressGateProtocol`；`OpenAICompatibleGateway.swift:183` 持有的是具体类型 `private let gate: EgressGate` | ❌ 不存在的抽象 |
| `:355` `preferNoProxies=true` | `local-llm-and-organizer.md:45` 确认 `LoopbackLocalGatewayTransport` 用 `preferNoProxies = true`；TLS 侧由 `:143 !usedProxy` 保证 | ✅ |
| `:1021` `GatewayContracts.swift (:1–569)` | `wc -l` = 569 | ✅ |
| `:1022` `LocalInferenceGuard.swift (:1–151)` | `wc -l` = 151 | ✅ |
| `:1.1` 端点 `POST https://api.typesafe.ai/v1/systemone` | `normalizedBaseURL :391` 自动补 `/v1`，`repeatedVersionPath :349–353` 要求 `v1` 为末段 | ✅ URL 形态与现有校验兼容 |
| `:42` 鉴权 `Authorization: Bearer` + `Content-Type: application/json` | `GatewayTLSTransport.swift:122–129` 要求**恰好** `Authorization: Bearer` / `Accept` / `Content-Type` 三头，`Accept ∈ {application/json, text/event-stream}` | ✅ 兼容，但 01 未提 `Accept` 必填 |

### 1.4 02-configurable-avatar-and-voice-spec.md 锚点核验

| 02 声称 | 真实源码 `[实测基线]` | 判定 |
| --- | --- | --- |
| `:41` "精确对齐 `DevPilotAppearance.swift:120–145`" | `DevPilotPalette.init` 在 `:127`，`switch theme` `:129–150` | ⚠️ 微偏（约 5 行） |
| `:45` midnight `#A3AEFF/#4B59DF/#50DBAE/#FFBC65` | `:133` `accent=0xA3AEFF, primary=0x4B59DF, success=0x50DBAE, warning=0xFFBC65` | ✅ 4/4 精确 |
| `:46` daylight `#2455CF/#C4D4FF/#007759/#A55A06` | `:138` `accent=0x2455CF, sky1=0xC4D4FF, success=0x007759, warning=0xA55A06` | ✅ 4/4 精确（注意 daylight `aura` 取 `sky1` 而非 `primary`，与 midnight 映射键不同） |
| `:18` PetKit 禁用 API `URLSession/WKWebView/AVCaptureDevice/AXUIElement/CGEvent` | `desktop-pet.md:29` 规范列表为 `CGEvent.tapCreate / AXUIElement / CGWindowListCreateImage / addGlobalMonitorForEvents / NSAppleScript / AXIsProcessTrusted / URLSession` | ⚠️ 02 列表 ≠ 规范列表 |
| `:259` "与 `desktop-pet.md` §3.5 一致" | `desktop-pet.md:48 §3.5 Preferences persistence & fail-closed recovery` 存在 | ✅ |
| `:60–63` `PetCompanionBridge.reportCompanionPhase / reportLipSyncAmplitude` | `PetCompanionBridge.swift:18–19` 为 `@MainActor final class`（internal），现有方法仅 `reportCommandActivity(active:)` `:81`，**两方法均不存在** | ❌ 需新增方法，`PetCompanionBridge.swift` 未列入 Delta 表 |
| `:62` "`PetSpriteLayer` 按 RMS 阈值切换 4 档帧" | `PetSpriteLayer.swift:115 setFrame(_ atlasFrame:)` 仅接离散帧；`PetPackState`（`PetPack.swift:26–31`）无振幅字段 | ❌ 需改 PetKit |
| `:82` `webView.setValue(false, forKey: "drawsBackground")` | 私有 KVC 键 | ⚠️ 与 `:102` 自身"严禁私有键"矛盾 |
| `:132` glTF 2.0 魔数 `0x67 0x6C 0x54 0x46` | `"glTF"` ASCII | ✅ |

### 1.5 03-memory-persona-spec.md 锚点核验

| 03 声称 | 真实源码 `[实测基线]` | 判定 |
| --- | --- | --- |
| `:7` `.localOnly` 阻断位于 `:405` | guard 跨 `:404–406` | ⚠️ 单行引用不完整 |
| `:183` DDL `decision_engine CHECK IN ('jev_cloud','local_rule','local_small_llm')` | 01 `:229–233` `DecisionEngineKind` rawValue 为 `jevCloud / localRule / localSmallLLM`（camelCase） | ❌ 直接写 `rawValue` 即违反 CHECK；与 03 `:603` "直接复用 01 类型"自相矛盾 |
| `:149` DDL `voice_mode CHECK IN ('text','normal','whisper')` | 02 `:178–182` `CompanionVoiceMode` 为 `normal / whisper / muted` | ❌ 集合不交（DB 有 `text` 无 `muted`，枚举反之） |
| `:189` `reflection_proposals CHECK (source_kind NOT IN ('wechat','wecom','email','untrusted_external'))` | 与 01 `:25/:642` 一致 | ✅ 但与 03 `:597`（含 `clipboard`）、04 `:77`（含 `webSearch`）**三份列表互异** |
| `:103–108` `source_kind` 11 值 | 含 `local_files`（CR-011 已补） | ✅ |
| `:221–225` `vec0(... privacy_tier TEXT PARTITION KEY ...)` | sqlite-vec `PARTITION KEY` 语法需 **v0.1.6+** | ⚠️ 版本未锁定；sqlite-vec 仍为 0.1.x |
| `:57–64` PRAGMA 组 | `STRICT` 表需 SQLite ≥ 3.37、`trigram` 需 ≥ 3.34；macOS 14 系统 SQLite 3.43 满足 | ✅ |
| `:282` Cascade Forget 含 `wal_checkpoint(TRUNCATE)` | — | ✅ 已覆盖 WAL 残留 |

### 1.6 04-connectors-egress-spec.md 锚点核验

| 04 声称 | 真实源码 `[实测基线]` | 判定 |
| --- | --- | --- |
| `:7` 全部行号 | 同 §1.2 | ✅/⚠️ 同 PRD |
| `:293–298` 现行代码逐行引用 | 5 条引用与源码**逐字一致** | ✅ 五份文档中最精确 |
| `:313` "`.localOnly == true` 会连同 `.onDevice` 一起阻断，故新 case 取 `localOnly=false + .strict`" | `:404–406` 先于 `:407` 执行，推理正确 | ✅ 关键设计核对正确 |
| `:333` `ClipboardMCPServer` `0o700/0o600`、`getpeereid`、`LOCAL_PEERPID`、`1 MiB`、最多 `8` 并发、预言机折叠 | `mcp-bridge.md:15–20, :29` 全部一致 | ✅ |
| `:309` `.webSearchResult` 可在 MVP/V1 "经 `EgressGate` 校验的 `.cloudLLM`" | 与 `:327` "`:407–414` MVP/V1 不放宽" 矛盾；V2 白名单 `:337–340` 亦**不含** `.webSearchResult` | ❌ 该来源**永远**无法到达 publicCloud |
| `:310` `.redactedSummary` → `sensitiveClass = .redacted` | `SensitiveClass`（`WorkflowContracts.swift:136–139`）仅 `.standard / .strict`；`GatewayContracts.swift:410` 与 `LocalInferenceGuard.swift:79` 均以 `== .strict` 判断 | ❌ 新增 `.redacted` 会**静默绕过**两处 strict 校验 |
| `:323–325` `acquire(..., endpointMode:, envelope:)` | 仅覆盖 `EgressGate.acquire:527–531`，**未覆盖** `GatewayTLSTransport.swift:108–113` | ❌ Delta 不完整 |

### 1.7 05-ui-and-task-architecture.md 锚点核验

| 05 声称 | 真实源码/规范 `[实测基线]` | 判定 |
| --- | --- | --- |
| `:10` `.localOnly` 检查位于 `:405` | 同 03 | ⚠️ |
| `:20–21` `maxWidth: 996` / `42pt`/`24pt` / `compact < 1160` | `ui-design-system.md:10–14` 逐字一致 | ✅ |
| `:21` "最小支持内容宽度 720pt（`:301`），重点验收 **`760px`**" | `ui-design-system.md` **不存在** `760`；`:301` 的 720 是**窗口**内容宽，非 pane 内容宽；compact 侧栏约 50–70pt + 1pt 分隔 + 2×24pt gutter → pane 实际最小 ≈ **600–620pt** `[推导估算]` | ❌ 760 无来源；720 被误读为 pane 宽 |
| `:24` `waveform.and.mic` 与 "§3 列出的 15 个已占用图标零冲突" | `ui-design-system.md:65–79` 恰 15 行；真实 `SettingsPane` 16 case（含 `.hosts`，spec 漏列），`waveform.and.mic` 不在其中 | ✅ 且 05 已预警 `.hosts` |
| `:31` "`ui-design-system.md` §4 硬性规定 `.segmented` 仅限 ≤3" | `ui-design-system.md:115` 一致 | ✅ |
| `:83` "唯一允许 Checkbox 的位置" | `ui-design-system.md:107` "Checkboxes are allowed ONLY for multi-select checklist rows" | ✅ |
| `:140–143` 四套主题 28 个 hex 值 | 与 `DevPilotAppearance.swift:130–149` **28/28 精确** | ✅ |
| `:341` `WindowLayoutAXExecutor` `1.2s` / `0.35s` | 类型存在于 `WindowLayoutAXEngine.swift`（`WindowLayoutCoordinator.swift:84` 使用）；`:617 perElementTimeout = 0.35`、`:618 wholeOperationBudget = 1.2` | ✅ |
| `:271` `currentSystemPresentationOptions` | `smart-break.md:43` 一致 | ✅ |
| `:356` "`applicationWillTerminate` 同步 `shutdown()`，禁 `Task { }`" | `smart-break.md:154` 将 `Task { shutdown() }` 列为 Wrong、`:159` 同步为 Correct | ✅ |
| `:154` 侧栏 ID `devpilot.settings.pane.companion` | `SettingsWindowController.swift:744` `.accessibilityIdentifier("devpilot.settings.pane.\(pane)")`（`:696` 为容器 ID `devpilot.settings.pane`） | ✅ 格式正确 |
| `:191` "DevPilotPetCore 零变更 **（或仅可选纯内存嘴型相位枚举）**" | 与 `:186`、`:192` "零变更" 自相矛盾 | ❌ |
| `:115` 搜索后端 `Exa / Brave / Tavily / 本地 SearXNG / 关闭` | PRD D4 与 04 仅 `Exa / Brave / SearXNG` | ⚠️ `Tavily` 范围蔓延 |

### 1.8 06-critic-review.md 核验

| 06 声称 | 核验 `[实测基线]` | 判定 |
| --- | --- | --- |
| CR-008 "`EgressGate.acquire switch method :527–531（:526–533 含声明与闭合括号）`" | 与源码一致 | ✅ 06 自身核验正确，但 PRD/01/04 仍写 `:517–543`/`:526–533` 而未按此收口 |
| CR-007 "`SettingsWindowController.swift:728` 为 `.accessibilityIdentifier(...)`" | 实际 `:744`（`:728` 是 `.padding(.horizontal, compact ? 0 : 12)`） | ❌ **批评者自己的行号错 16 行** |
| CR-004 "已关闭：复用 `DecisionEngineKind`" | 03 `:183` DDL CHECK 仍为 snake_case | ❌ 关闭不完整 |
| CR-006 "已关闭：阈值统一" | 心跳 `0.70`（03 `:764`）vs `0.72`（01 `:388,:776`）；距上次对话 `<20 min`（03 `:725`）vs `<120 min`（01 `:779`） | ❌ 关闭不完整 |
| CR-011 "已关闭：`'dialogue'` + DDL 补 `local_files`" | 01 `:654` 已为 `"dialogue"`；03 `:107` 含 `local_files` | ✅ |
| "APPROVED，0 未决" | 本报告 §2 列出的 **结构性问题均未被 12 项 CR 覆盖** | ⚠️ 结论过于乐观 |

### 1.9 隐性偏差汇总（源码侧，设计文档普遍未提及）`[实测基线]`

| # | 位置 | 事实 | 影响 |
| --- | --- | --- | --- |
| H-1 | `GatewayTLSTransport.swift:108–113` | **第二处**硬编码 `GET→"models"` / `POST→"chat/completions"`；`:114` 要求 URL 精确等于 `baseURL + resource` | Jev `/systemone` 在 transport 层抛 `endpointNotBound` |
| H-2 | `LoopbackLocalGatewayTransport.swift:123–127` | **第三处**同样白名单 | V2 本机 `/v1/embeddings` 等新端点被拒 |
| H-3 | `GatewayTLSTransport.swift:131–139` | 手写 HTTP/1.1，`Connection: close`，无 keep-alive | 每请求 3×RTT（见 §2.1） |
| H-4 | `GatewayTLSTransport.swift:127` | POST 必须**恰好** 3 个 header | 无余地放 `X-Request-Id` 等 |
| H-5 | `GatewayLimits.maxRequestBytes = 16 * 1_024`（`GatewayContracts.swift:6`） | 被 `:525`、`Loopback:133`、`TLS:119`、`OpenAICompatibleGateway:14`、`AlfredCommandCoordinator:426,474,3387`、`LocalInferenceGuard:52` 七处引用 | 轨道 B 不可行（§2.3） |
| H-6 | `WorkflowContracts.swift:142–161` `ActionOrigin` | 唯一穷尽 `switch` 在 `:149–156`（`sensitiveClass`）；`localOnly` `:158–160` 用 `self == .fileSearch` | 新增 case 仅 1 处编译断点；`localOnly` **静默**默认 `false` |
| H-7 | `EgressGate` 为单 `flight: Flight?`（`:510`） | 独立实例仍是 single-flight；并发 4 需新 actor 类型或多槽重构 | 01 `:377` / 04 `:322` 描述二义 |
| H-8 | `OpenAICompatibleGateway.swift:187` `gate: EgressGate = .shared` | 可注入 → 独立实例在架构上**可行** | 正面：PRD 方案成立 |
| H-9 | `GatewayLimits.sessionTimeout = 120`（`:11`） | 长流最长持锁 120s | `.busy` 碰撞问题真实（CR-005 正确） |
| H-10 | `SettingsWindowController.swift:566–579` `hasPane` 含 `default: true` | 新 case 若不显式加分支会**默认显示** | 05 `:216` 已正确要求加 `companionSettingsBuilder != nil` 分支 |
| H-11 | `DevPilotAppearanceMode.theme()` `:34–38` | 浅色模式强制 `.daylight` | "4 主题对比度"实为 1 浅 + 3 深；另有 `increasedContrast`（`:127`）第 5 维 |
| H-12 | `DevPilotDensity` 3 档 `rowHeight 40/48/56`（`:52–58`） | 密度影响布局 | UI 截断测试需覆盖 3 档密度 |
| H-13 | `verify-pet-companion.py:79–84` | 仅构建并扫描 `Packages/DevPilotPetKit` 自身 | `Companion*.swift` 命名是**约定**非该脚本门禁 |
| H-14 | `PetSignal.swift:5–14`、`PetPack.swift:26–31` | 无 `speaking` 相位、无振幅字段 | `pixelPet` 口型同步需改 PetKit |

---

## 2. 架构与契约稳健性评估

### 2.1 TypeSafe AI Jev System-1

**总体评价**：隐私不变量设计（单调收紧、零字节短路、`noul` 无伪造 `confidence`）在**逻辑层**是正确且严谨的；`JEV-NEG-01..14` 覆盖面好。问题集中在**物理可达性**与**来源分类**两层。

**(a) `.publicCloud` 定性** ✅ 正确。`normalizedBaseURL :383–389` 对 publicCloud 强制 https + 非私网；`:456–460` 要求解析地址全为 `.global`。Jev 无法被伪标为 `.onDevice`（需 loopback）或 `.privateGateway`（需 `authorizedHosts/Addresses`）。

**(b) `jevEgressGate` 并发** ⚠️ 方向正确、描述失准。`EgressGate.shared` 为单 `flight` 槽（`:510`），租约从 `OpenAICompatibleGateway:274 acquire` 持到 `:299/:302 release`（流式最长 120s），`.busy` 碰撞真实存在（CR-005 判断正确）。但：
- 01 `:377` 称"注入 `EgressGate` **协议**兼容实现"——仓库无此协议（❌）；
- 04 `:322` 写"独立实例 **或** 内部按 destination 设并发槽"——两种实现语义不同（前者 4 个实例无跨实例协调；后者需把 `flight: Flight?` 改为字典并保证 `.openAICompatible` 槽仍为 1）；
- 二者均未说明 `GatewayTLSTransport` 侧（H-1）如何放行 `/systemone`。

**(c) 双域名白名单** ✅ `{"https://api.typesafe.ai/v1", "https://api.us.typesafe.ai/v1"}` 与 `normalizedBaseURL` 的 `/v1` 补全、`repeatedVersionPath` 校验兼容。04 `:325` 的精确 `url.absoluteString == profile.baseURL + "/systemone"` 匹配方式正确。

**(d) `noul` 无 `confidence`** ✅ 01 `:59`、`:190–202` `apiConfidence` 对 `.noul` 返回 `nil`、`:204–208` `noulCertaintyMargin` 明确标注"仅作辅助展示"，未伪造。03 `:592` 同样正确。

**(e) `taintedByL0` 零外发** ⚠️ 逻辑正确，但**会话边界未定义**（04 `:238–245` 仅在"用户新建干净会话"时清除）。03 DDL `:100` `privacy_tier DEFAULT 'L0'` + PRD D2 "记忆全锁 L0 零例外" → **任意一次记忆召回即污染整个会话**。对一个常驻菜单栏、以"记住你"为核心卖点的伴侣而言，Jev 在首个真实对话回合后即永久降级。01 `:914` 成本模型假设"60% 回合可上云"**缺乏依据**。

**(f) 单调安全不变量** ✅ 包 3 `effectiveTier = min(codeTier, jevTier)`（01 `:581`）与 `DataPrivacyTier: Int, Comparable`（04 `:31–42`）配合正确；包 6 `max(ruleRisk, jevRisk)`（05 `:289`）正确，`nil` 合并退化为 `.r0ReadOnly` 不影响单调性；包 4 DB CHECK + 代码双检正确。**但** 05 `:291` `requiresClickApproval = (effectiveRisk == .r2Irreversible)` 用 `==` 而非 `>=`，若未来枚举扩展会漏判。

**(g) G3 门禁与 `state` 字段来源** ❌ **本面最严重的结构性问题**。01 `:345` G3 要求 `origins == [.userLiteral]`，`:86` 明令"不得把记忆/连接器数据伪标为 `.userLiteral`"。然而：
- 包 4 `candidates[].summary`（`:651–664`）是记忆内容，来源非 `.userLiteral`；
- 包 5 `userState.idleMinutes / recentActivityCategory / lastInteractionMinutesAgo / recentMoodLabel`（`:722–727`）是系统观测行为遥测；
- 包 6 `proposedOperationSummary`（`:798`）与包 7 `draftReply`（`:866`）由模型生成，按 `WorkflowContracts.swift:141` 注释"Model text cannot assign this value"属 `.modelProposal` → `.strict`；
- 包 1 `capabilities`（`:418–423`）、包 2 `session.*`（`:503–507`）是用户配置 + 环境事实，性质介于两者之间。

结论：**若调用方诚实标注，包 4/5/6/7 全部被 G3 拦截（Jev 实际只服务包 1/2）；若调用方统一填 `[.userLiteral]`，则违反 01 `:86` 自身禁令。** 文档缺少字段级来源白名单。

**(h) 包 3 逻辑悖论** ❌ 包 3 的目的是检测代码扫描器漏掉的**隐式** PII（`:599–610`），示例文本（`:589` "老板私聊发我的下季度裁员名单和报价底价"）正是待检测对象。但 Jev 要判断它，**必须先收到它**——判定为 L0 时数据已离开本机。单调不变量保证的是"下游不再转发"，**不覆盖首次外发**。01/PRD 均未承认此悖论，也未要求 TypeSafe 提供零保留/不训练的合同保证。

**(i) 延迟模型量化错误** ❌ `GatewayTLSTransport.swift:133` 写死 `Connection: close`，每请求独立 TCP（1 RTT）+ TLS 1.3（1 RTT）+ HTTP（1 RTT）= **3 RTT** + 服务端。01 `:939` 表格仅叠加 1×RTT（"有效 p50 ~390–680 ms"）。按其自身假设重算：大陆 RTT 150–400 ms → 握手 450–1200 ms + 服务端 236–276 ms = **686–1476 ms**，恒超热路径 300/450 ms；后台 600 ms 亦紧张。配合 `:967` "连续超时 3 次即熔断 30s"，大陆用户 Jev 将在 **open → halfOpen 探测超时 → open** 间永久循环，且每次 halfOpen 探测都在热路径白付 300 ms。

**(j) 测试矩阵缺口** ⚠️ `JEV-INT-01`（01 `:991`）与 `NEG-EGR-03`（04 `:351`）仅断言 `EgressGate` 层拒绝；**缺正向集成测试**证明请求能穿过 `GatewayTLSTransport` 抵达 Mock 服务器且路径为 `/v1/systemone`。在当前 Delta 下，该正向测试会失败——而所有负向测试全部通过，形成"全绿但功能死"的假阳性。

### 2.2 可配置多形态形象引擎

**(a) 四形态与 `0 FPS` 空闲基线** ✅ `AvatarRendererProtocol`（02 `:226–237`）热切换仅 swap 渲染器、`AvatarRenderFrame`（`:213–223`）严格定长零隐私文本、状态机（`:242–256`）`IdleZeroFPS` 转移清晰。`:258` 统一空闲周期（光团 10s / 桌宠 15s / VRM 10s 或 15 FPS）。`DevPilotDesign.reduceMotion`（`DevPilotAppearance.swift:187`）存在，Reduce Motion 兜底有落点。

**(b) `vrm3DCompanion` WKWebView 隔离** ✅ 总体扎实：`WKURLSchemeHandler` 白名单路由（`:103–105`）、CSP `default-src 'none'; connect-src 'self' blob: devpilot-vrm:`（`:107–120`）、`nonPersistent()`（`:123`）、导航仅放行主文档（`:124`）、JS→Swift 仅 2 类定长消息（`:127`）、Swift→JS 禁拼用户文本（`:128`）。**瑕疵**：
- `:82` `setValue(false, forKey: "drawsBackground")` 是私有 KVC，与 `:102` 禁私有键原则冲突；macOS 12+ 有公开 `underPageBackgroundColor = .clear`；
- `:125` 崩溃恢复"60s 内连续 ≥2 次"——若崩溃间隔 61s（慢循环）**永不触发**降级，每分钟重载一次直到永远；
- CSP `script-src 'self'` 未含 `'wasm-unsafe-eval'`，若 `.vrm` 使用 meshopt/draco 压缩，three.js 的 WASM 解码器会被拦截；
- `:127` `capabilities` 对象的 schema 与大小上限未定义。

**(c) `pixelPet` 与 PetKit 零修改** ❌ **不可兼得**。证据链：02 `:61` "`speaking` → **新增**可选口型振幅参数"；`:62` `reportLipSyncAmplitude <= 12 Hz`；`:64` "`PetSpriteLayer` 按 RMS 阈值（0.0/0.15/0.40/0.70）切换"。而 `PetSignal.swift:5–14` 相位为 `disabled/sleeping/idle/celebrating/working/resting/breakWarning/secretBlocked/errorUnhealthy/needsApproval`（无 `speaking/listening/thinking`），`PetPackState`（`PetPack.swift:26–31`）为 `{frames:[Int], fps:Int}`，`PetSpriteLayer.setFrame`（`:115`）仅接离散帧。05 `:191` 自己写"（或仅可选纯内存嘴型相位枚举）"承认需改 PetCore。`listening→.idle`、`thinking→.working` 两个映射**无需**改 PetKit；仅 `speaking` 口型需要。

**(d) `CompanionSubtitleOverlay`** ✅ 独立 App 层、默认关（02 `:199`）、展示前经 `GatewayTextSanitizer`（`:65`），与 CR-001 收口一致。保护 `PetBubbleCatalog` 静态模板的论证成立。

**(e) 主题色** ✅ 02 `:45–46` 8 个 hex、05 `:140–143` 28 个 hex 全部与 `DevPilotAppearance.swift:130–149` 精确一致。⚠️ 但 `DevPilotAppearanceMode.theme()` `:34–38` 浅色模式强制 `.daylight`，"4 主题"实为 1 浅 + 3 深；`increasedContrast`（`:127`）第 5 维未被任何文档的对比度测试覆盖。

**(f) GPLv3 洁净度** ⚠️ `three.js / three-vrm / three-vrm-animation` MIT ✅；`tattn/VRMKit` MIT ✅；04 `:181` 正确规避 GPL-2.0 的 `WechatExporter` ✅。**但** 02 `:272` 引入 `Pipecat`（BSD-2）/ `sherpa-onnx`（Apache-2.0）/ `mlx-audio`（MIT）三个 **Python 侧依赖**，`:299` 引入 `EmbeddingGemma`（**Gemma Terms of Use**，含使用限制条款，非 OSI 许可）——后者与 PRD D7 "只合入 MIT / Apache-2.0 / BSD" 冲突。`Smart-Turn v3` 与 `Silero VAD` 的**权重**许可（非代码）亦未核实。

**(g) 跨文档词表漂移** ❌ 同一概念出现 3–4 套命名：
- 手势：01 `avatar_gesture` 7 项（`gentle_nod/warm_smile/soft_tilt_empathy/curtsy_ack/celebrate_spark/thinking_focus/none`，`:539–551`）vs 02 `CompanionGesture` 7 项（`none/nodListen/wave/curtsyBow/thinkTilt/shyHide/alertPulse`，`:174–176`）vs 02 `:97` `.vrma` 5 项 vs 03 `gestureMap` 6 项（`:509–515`）——**四套互不匹配**；
- 包 2 输出：02 `:283` 称 Jev 输出 `voiceMode: normal/whisper/muted`、`emotion: 8 情绪`、`prosodyWarmth: Score 0–1`；01 包 2 实际为 `voice_mode: normal/whisper`、`user_emotion: 7 项`、`pacing_energy: Score 0–3`。`muted` 是用户本地状态非 Jev 决策；`user_emotion(7)` → `CompanionEmotion(8)` 映射未定义；
- 包 5 `delivery_channel`：01 5 项（含 `suppress`）vs 02 `:284` 4 项（`voice/bubble/badge/defer`，命名不同、无 `suppress`）vs 03 `:753–758` 4 项（无 `suppress`）。**`suppress` 是最安全的默认项却在两处丢失**。

### 2.3 SQLite DDL / FTS5 / sqlite-vec / Prompt Packer

**(a) DDL 质量** ✅ `STRICT` 表、`privacy_tier DEFAULT 'L0'`、`trust_level DEFAULT 'untrusted_external'`、`tainted_by_l0 DEFAULT 1`、`confidence/importance` 范围 CHECK、自引用 FK + `ON DELETE SET NULL`、`reflection_proposals` 的 `CHECK (source_kind NOT IN (...))` ——整体 Fail-Closed 取向正确。**缺口**：
- `origin_raw`（`:102`）无值域 CHECK，`ActionOrigin` 新增/废弃 case 时旧行无法解码且 DB 不报错；
- `content <= 4096 B`、`summary_short <= 240 B`（`:97–98`）仅注释，**无 DB 级 CHECK**；
- `reflection_proposals.source_kind`（`:181`）无值域 CHECK（与 `memory_items.source_kind` 不对称），拼写错误可绕过 `:189`；
- `memory_fts.id UNINDEXED`（`:132`）——从 `memory_items.id` 反查 FTS 行（更新/删除）需全表扫，未声明 `memory_fts.rowid == memory_items.rowid` 映射或 external-content 模式；
- `summary_short <= 240 B` vs `memory_fts_trigram` 注释 "`<= 200 chars`"（`:137`）单位不一致。

**(b) FTS5 `NLTokenizer` 预分词** ✅ 思路正确（中文无空格，`unicode61` 无法切词）。`MEM-T03` 覆盖中文/英文/错误码。⚠️ `remove_diacritics 2` 会折叠拼音声调；`trigram` 兜底对 `< 3` 字符查询无效。

**(c) sqlite-vec** ⚠️ `PARTITION KEY` 需 v0.1.6+，版本未锁定；扩展需打包进 `.app` 并参与签名/公证；03 `:277` 已规划"缺扩展则降级纯 FTS5" ✅。`:223` 注释"云端查询永不扫描 L0 分区"具有**误导性**——向量检索始终在本机，分区是性能优化而非隐私边界。

**(d) 所有权矛盾** ❌ PRD §3 架构图把 `Mem["SQLite (WAL) + FTS5 + sqlite-vec"]` 画在 **Sidecar 子进程**内；03 `MEM-INV-03` 要求 SQLite 封装在 **Swift `actor CompanionMemoryStore`** 内并用 `NaturalLanguage.NLTokenizer` 预分词。两者不可能同时成立。若 Sidecar（Python）也开 DB，则 `busy_timeout`/`synchronous=FULL` 的多进程语义需重新评估，且 Python 侧无 `NLTokenizer`。

**(e) `16 KiB` Prompt Packer 轨道 A** ✅ 预算算术正确（Slot 1–6 合计 7,892 B，余 7,980 B = 15,872 − 7,892）；`utf8SafeTruncate`（`:358–372`）按 `Character` 回退安全；`wrapUntrustedData`（`:375–400`）转义 `</untrusted_data`/`<untrusted_data` 大小写不敏感 + `escapeAttr` 处理 `&"< >` 与换行；10 步装配（`:413–424`）"红线不截断"、"污染即抛错不静默删改"、"二次 `LocalInferenceGuard` 校验"均正确。

**(f) 轨道 B `48 KiB`** ❌ **当前架构下不可实现**。`.onDevice` 请求同样流经 `EgressGate.acquire`（`:525` `body.count <= maxRequestBytes`）→ `LoopbackLocalGatewayTransport`（`:133` 同一检查）→ `OpenAICompatibleGateway:14`（单消息 `<= 16 KiB`）；`AlfredCommandCoordinator:474` 对整体 JSON 再查一次；`LocalInferenceGuard:130–131` 三重 `<= maxPromptBytes`。03 `:351` 与 04 `:341` 只提到"通过 `GatewayConnectionPolicy.validate` 相同校验"（**来源**校验），完全遗漏**体积**校验。CR-003 统一了数字（48 KiB）却未验证可行性。

**(g) DB CHECK 禁晋升** ✅ 单层有效：`reflection_proposals:189` 阻止创建提案。但 `USER.md`/`MEMORY.md` 是文件，DB 无法守卫直接写入路径；03 `:436` "AGENTS.md 严禁被任何预设覆盖" 与 `:417` "禁止静默覆写" 仅靠代码纪律。建议增加 `promotable` 派生列 + 触发器或 SQLite `authorizer` 作第二层。

**(h) 跨文档编码不一致** ❌ `decision_engine` DDL snake_case vs Swift camelCase（§1.5）；`voice_mode` DB vs 枚举（§1.5）；`clipboard` 是否属阻断来源三处互异（01 `:25/:642` 无、03 `:597` 有、03 DDL `:189` 无）；`web_search` 在 04 `:77` 被阻断但 DDL `:189` 放行。

### 2.4 `DataConnector` / `EgressEnvelope` / WeChat Tier A / WeCom L0 / 搜索防外带

**(a) 协议与 DTO** ✅ `DataConnector: Actor`（04 `:145`）Swift 6 友好；`ConnectorQuery.includeSensitive` 为 `let` 默认 `false` 且 `init` 不暴露（`:91–103`）——结构上无法开启敏感旁路，**优秀设计**；`limit` 夹在 [1,10]、`maxSnippetBytes` 夹在 [128,4000]；`ConnectorError` 全部 rule-free（`:123–143`）。

**(b) `EgressEnvelope` 覆盖面** ⚠️ 概念正确（统一出站信封 + `min(tier)` 木桶效应，`:210`），但 04 `:191` 要求"所有出站经 `EgressGate` 校验"，而 `EgressGate.acquire` 签名与白名单是 **OpenAI 兼容 LLM 专用**。`webSearch`（Exa/Brave 非 OpenAI 协议）、`cloudTTS`（Fish Audio）、`cloudRealtime`（**WebSocket**，当前手写 HTTP/1.1 `Connection: close` 传输层根本不支持 Upgrade）三类目的地**无法**通过现有 `EgressGate`。文档未为它们定义各自的窄白名单或新 gate 类型。

**(c) `ActionOrigin` 新增矩阵** ✅ 04 `:302–313` 对 `.localOnly=false + .strict` 的推理**完全正确**（避开 `:404–406` 的 onDevice 连带阻断，落入 `:410–414` 的 onDevice 条件放行）。❌ 但：
- 新 case 应加在 `WorkflowContracts.swift:142–147`，PRD §6 与 MVP-02 目标路径均写 `GatewayContracts.swift`；
- `.webSearchResult`（`:309`）在 `:407` 不放宽（`:327`）的前提下**永远**到不了 publicCloud，V2 白名单（`:337–340`）也没加它 → `/web` 结果只能由本机 LLM 摘要，16GB 无本机大模型用户 `/web` 形同虚设，PRD 未披露；
- `.redactedSummary → .redacted`（`:310`）会绕过 `GatewayContracts:410` 与 `LocalInferenceGuard:79` 的 `== .strict` 判断（**静默放行到云**），V2 实现前必须在两处补 `.redacted` 分支。

**(d) `SessionTaintState`** ✅ 单调感染（`:259–265`）、`reasons` 上限 16（`:262`）、`canSendOffDevice` 对 `.localLLM` 以外一律要求未污染（`:274–277`）——实现正确。❌ 会话边界未定义（§2.1(e)）。⚠️ `GatewayConnectionPolicy.validate` 可选重载 `sessionTaintedByL0: Bool = false`（`:327`）——默认 `false` 对既有调用方正确，但对**忘记传参**的 companion 新调用方是 fail-open；建议主防线放在 `EgressGate.acquire` 的 `envelope` 检查（`:325` 已有），`validate` 侧改为无默认值的显式枚举。

**(e) WeChat Tier A** ✅ 仅用户主动导出导入、`50 MiB` 上限、`O_NOFOLLOW`、不留原备份副本（除非显式）、禁 Tier C、禁 GPL-2.0 源码内嵌（`:181`）——与 PRD D3 一致，边界清晰。

**(f) WeCom L0** ✅ 禁逆向 WCDB/SQLCipher、仅人工片段或企业书面批准网关、`publicCloud` 恒拒（`:182`，`NEG-CON-03` 覆盖）。⚠️ `privateGateway` 要求 `authorizedHosts + authorizedAddresses` 双重固定（`GatewayContracts:452–455`），而 `qyapi.weixin.qq.com` 解析到频繁变动的 CDN IP，**运维上不可行**，需评估改为仅 host 固定或走企业自建代理。

**(g) 搜索防外带** ✅ 查询词须 `.userLiteral` + `!taintedByL0`、`<= 512` 字符、拒绝 `/Users/`、`~/`、`.env`、Scanner 命中（`:183`，`NEG-CON-05`）。⚠️ SearXNG 为 AGPL-3.0，PRD D4/D7 以"容器隔离"规避——法律上成立（不链接），但需在 UI 明示。

**(h) Email OAuth** ⚠️ `gmail.readonly` 是 Google **restricted scope**，公开 OAuth 客户端需年度 CASA 安全评估（费用高昂）否则限 100 用户；04 `:180` 未提及。JMAP 与 Microsoft `Mail.Read` 无此限制，应作为主路径。

### 2.5 Native Settings `.companion` UI

**(a) `ui-design-system.md` 合规** ✅ 不进 `paneOwnsChrome`（05 `:19`，真实 `paneOwnsChrome` 仅 `.services/.workflow/.hosts` 三项，`SettingsWindowController.swift:593–597`）；子视图只用 `.frame(maxWidth: .infinity)` 不重复 `996`（`:20`）；4 子分区用自定义 `CompanionTabBar` 避开 4 项 `.segmented`（`:31`，规范 `:115`）；Checkbox 仅批量遗忘（`:83`，规范 `:107`）；picker `210pt` 在规范 `180–220pt` 内；布尔项 `.switch`；静态零定时器缩略图（`:45`）守 `~0.1%` CPU。

**(b) `760px` 无截断** ❌ **无源数字**。`ui-design-system.md` 无 760；`SettingsWindowController.swift:301` 的 720 是**窗口**内容宽，05 `:21` 误读为 pane 宽。按 compact 侧栏（`:650–679`，图标态约 50–70pt）+ 1pt 分隔 + 2×24pt gutter 推算，窗口 720 时 pane 内容宽 ≈ **600–620pt** `[推导估算]`。在 760 测试会**漏掉真实最小宽度下的截断**。另 `DevPilotDensity` 3 档（`rowHeight 40/48/56`）未纳入测试矩阵。

**(c) 4 主题对比度** ✅ 28 个 hex 全部精确；`:139` 已要求 `increasedContrast` 自动提亮。⚠️ 应明确"浅色模式仅 `.daylight`"（`DevPilotAppearance.swift:34–38`），并把 `increasedContrast = true/false` × 4 主题 = **8 种组合**纳入 `verify-companion-ui.py`。

**(d) 独立 harness 零耦合** ✅ `companionSettingsBuilder: (() -> AnyView)? = nil` 默认注入（05 `:208`）、`hasPane(.companion)` 需显式加分支（`:216`，否则 `:578 default: true` 会默认显示）、既有 7 个 `verify-*.py` 全部存在且未被列入改动、`smart-break.md:154/159` 的同步 `shutdown()` 纪律已对齐（`:356`）。⚠️ `verify-pet-companion.py` 只扫 PetKit 包，"禁 `Pet*.swift` 命名"是**约定**而非门禁，PRD §6 表述应修正。

**(e) 文案卫生** ✅ `:145` 禁泄漏 17 个内部类型名、`taintedByL0` 统一为"含本机私密数据"；`:146` 保留用户可认知的产品词。⚠️ `:98` API Key "保存"按钮在 ad-hoc 签名下仅存内存（`SessionGatewayCredentials` 事实），按钮名应改为"本次会话使用"以免误导。

**(f) 范围蔓延** ⚠️ `Tavily`（`:115`）、`Qwen3-ASR` / `WhisperKit`（`:90`）未在 PRD D4 或 02 中出现。

### 2.6 MVP→V3 任务拆解可落地性

**(a) 依赖图** ✅ 无环：MVP-01 → {02→03, 04→05, 06} → 07 → 08；V1-01 → {02, 04}，V1-03 ← MVP-06；V2-01 ← V1-04，V2-02 ← {MVP-04, V2-01}，V2-03 ← V1-04，V2-04 ← 签名；V3-01 ← V2-03，V3-02 ← V3-01。四泳道（Core / Memory / UI / QA）并行划分合理。

**(b) 验证门禁完整性** ❌ **缺口**：
1. **MVP-02 目标路径错误且不完整**：写"`GatewayContracts.swift`"，实际须同时改 `WorkflowContracts.swift:142–161`（`ActionOrigin`）、`GatewayTLSTransport.swift:108–113`、`LoopbackLocalGatewayTransport.swift:123–127`；
2. **缺正向 transport 集成门禁**：`NEG-EGR-01..05` 与 `JEV-INT-01` 全是负向，"全绿但 Jev 不可用"无法被发现；
3. **缺 TypeSafe 契约联调门禁**：01 `:34` 自己要求"正式编码前须对照 live `docs.typesafe.ai/api.md` 做一次契约联调校验"，无对应任务；
4. **缺 Sidecar 分发任务**：V1-02 列出 `SenseVoice / Silero / Smart-Turn / Qwen3-TTS 0.6B–1.7B / CosyVoice 3 / Kokoro`，但**无任何任务**负责 Python 运行时打包、模型下载/首次安装、磁盘占用（数 GB）与签名；
5. **缺 PetCompanionBridge 改动任务**：02 `:60–63` 新方法无归属任务；
6. **缺 `SessionGatewayCredentials` 抽取任务**（01 `:91` 要求复用 `private` 类）；
7. **V1-03 "断网 0 字节外网请求"** 观测手段未定义（`nw_connection` 计数？系统网络 trace？）；
8. **V2-02** 无 sqlite-vec 扩展在公证构建中加载失败的门禁；
9. **MVP-06 "禁高频写 `radar.v1.json`"** 无自动化断言；
10. `verify-companion-ui.py` 以 760 为基准（§2.5(b)）。

**(c) R1 在无人值守 Cron 下的归属未定义**：05 `:274` 说"最多执行 R0"，`:338` 说 R1 "首次模板确认后可会话放行"——Cron 无会话，R1 是拒是放未定。

**(d) 工期** ⚠️ MVP 2–3 周完成 8 项（含 SQLite+FTS5+Prompt Packer、Jev 引擎 + 7 包 DTO、光团/桌宠/菜单栏三形态、4 Tab Settings UI、Cron 调度器、全套回归）对 1 名工程师**偏激进** `[推导估算]`，且上述 (b) 缺口补入后会更长。

---

## 3. 保守工程硬化建议（BL-001 .. BL-036）

> 格式：**编号 · priority · 精确位置 → 建议动作 · 理由**。位置中"文档:"指设计文档行，"源码:"指仓库真实行。

### High（阻断编码或造成静默安全绕过）

| 编号 | 位置 | 建议动作 | 理由 |
| --- | --- | --- | --- |
| **BL-001** | 源码:`GatewayTLSTransport.swift:108–118`；文档:PRD §6、01 §1.3/§6.1、04 §4.3.A.2 | Delta Spec 增加 `GatewayTLSRequest.init` 的 `endpointMode` 感知资源映射：`.jevSystemOne → "systemone"`，其余保持 `"models"/"chat/completions"`；新增正向集成测试 `JEV-INT-03`："Mock TLS 服务器收到路径 `== /v1/systemone`、method `== POST`、3 header 精确匹配" | 否则 `EgressGate` 放行后 transport 抛 `endpointNotBound` → `egressPolicyRejected` → **功能全死而负向测试全绿** |
| **BL-002** | 源码:`LoopbackLocalGatewayTransport.swift:123–135`；文档:PRD §7 V2-02 | 同上为 loopback 传输层增加 `endpointMode`；若 V2 本机 Embedding 走 `/v1/embeddings`，需新增 `.localEmbeddings` 模式并同样过 `EgressGate` | 第三处白名单；任何新本机端点都会在此被拒 |
| **BL-003** | 源码:`WorkflowContracts.swift:142–161`；文档:PRD §6 Delta 表、§7 MVP-02 | 将"新增 `ActionOrigin` case"的目标文件改为 `WorkflowContracts.swift`；显式为新 case 写 `sensitiveClass` 与 `localOnly` 分支（勿依赖 `:158–160` 的 `== .fileSearch` 默认 `false`）；新增单测断言每个 case 的两个属性 | 唯一穷尽 `switch` 在 `:149–156`；`localOnly` 静默默认是潜在误标源 |
| **BL-004** | 源码:`GatewayContracts.swift:6,525`、`LoopbackLocalGatewayTransport.swift:133`、`GatewayTLSTransport.swift:119`、`OpenAICompatibleGateway.swift:14`、`AlfredCommandCoordinator.swift:426,474,3387`、`LocalInferenceGuard.swift:52,130–131`；文档:03 §3.1 `:335–351`、04 §4.3.B.2、PRD §6 | **二选一**：① 将轨道 B 从 V2 范围移除，明确"MVP–V2 仅轨道 A"；② 立项独立重构"`GatewayLimits.maxRequestBytes` 按 `trustClass` 分档"，枚举上述全部 7 处引用点并保证 `.publicCloud/.privateGateway` 仍为 16 KiB。无论哪种，03 `:351` / 04 `:341` 须补写"体积校验位于 transport 层，非仅 `GatewayConnectionPolicy.validate`" | 当前 Delta 只改 `LocalInferenceGuard` 侧，`.onDevice` 请求在 transport 层被 `requestTooLarge` 拒绝 |
| **BL-005** | 文档:01 §2.2 `:345`（G3）、§3 各包 `state`；04 §4.2 `:302–313` | 新增 `JevStateFieldPolicy`：字段级白名单，每个允许进入 `state` 的字段标注 `{originClass: userLiteral \| userConfig \| systemMetadata \| modelDerived, allowCloud: Bool}`。**明确决策**：MVP/V1 Jev 仅服务包 1/2 且 `state` 只含 `userText` + 用户显式配置的布尔/枚举标志；包 4/5/6/7 在 MVP/V1 **固定走本地回退**，待 V2 评审后再议。同步修正 01 `:914` 成本模型的可上云比例假设 | 诚实标注下 G3 杀死 5/7 包；统一填 `.userLiteral` 违反 01 `:86`；当前描述让实现者二选一犯错 |
| **BL-006** | 源码:`GatewayTLSTransport.swift:131–139`；文档:01 §4.2 `:936–939`、§2.2 熔断 `:363` | ① 重写延迟表：端到端 = 3×RTT + 服务端；② 在 PRD D1/NEW-1 明示"Jev 假设海外直连；大陆跨境默认不可用，UI 应提示而非静默熔断"；③ 若要支持大陆，立项"TLS 连接复用 / 0-RTT 会话恢复"作为显式 Delta（需改手写 HTTP 传输层）；④ 熔断 halfOpen 探测改为**仅后台包**触发，热路径探测期间直接走本地不再等待 | 现模型低估 2×RTT；大陆用户会陷入永久熔断循环并每轮白付 300 ms |
| **BL-007** | 文档:04 §3.3 `:238–245`；03 DDL `:100`；PRD D2 | **定义会话**：建议"连续 `N` 分钟无交互（默认 30 `[待业务拍板]`）自动开启新会话并清污点"，并区分 `sessionTaintedByL0`（会话级）与 `itemPrivacyTier`（条目级）；同时**定义哪些 `source_kind + trust_level` 组合可为 L1/L2**（当前 DDL 默认全 L0 → 包 4 云端路径恒死）。若 D2 坚持全 L0，则在 PRD 明示"Jev 记忆重排在 MVP/V1 不可用" | 常驻伴侣首次记忆召回后 Jev 永久降级；成本模型 60% 假设无依据 |
| **BL-008** | 源码:`PetSignal.swift:5–14`、`PetPack.swift:26–31`、`PetSpriteLayer.swift:115`、`PetCompanionBridge.swift:18–19,81`；文档:02 §2.2 `:60–64`、05 §2.1 `:191`、PRD §6 | **MVP 决策**：`pixelPet` 的 `speaking` 映射到既有相位（建议 `.celebrating` 或 `.working`），**删除** `reportLipSyncAmplitude` 与 4 档帧切换；将"PetKit 口型扩展"列为 **V2 独立任务**，附 `verify-pet-companion.py` 重跑 + `.petpack` schema 版本升级方案。PRD §6 "PetKit 零修改"与 05 `:191` "或仅可选"二选一删除 | 当前三份文档对同一问题给出三种答案 |
| **BL-009** | 文档:04 `:309` vs `:327` vs `:337–340`；PRD §6 | **二选一**：① 将 `.webSearchResult` 加入 V2 `:407` 例外白名单（`origins.isSubset(of: [.userLiteral, .webSearchResult])` 且 `!taintedByL0`）并配 `NEG` 测试；② 在 PRD D4 与 05 UI 明示"`/web` 结果仅本机模型摘要，16GB 档位不可用"。删除 `:309` "MVP/V1 可达 `.cloudLLM`"的错误表述 | 当前文档承诺 MVP/V1 可用，实际 `:407` 恒拒且 V2 白名单也未纳入 |
| **BL-010** | 源码:`GatewayContracts.swift:410`、`LocalInferenceGuard.swift:74–83`、`WorkflowContracts.swift:136–139`；文档:04 `:310` | V2 实施前必须：① `SensitiveClass` 增 `.redacted` 时同步在 `:410` 改为 `.strict ∪ .redacted`（且 `.redacted` 额外要求 `redactionProofDigest` 匹配 + 有效 nonce）；② `LocalInferenceGuard:79` 同步；③ 新增 `NEG`："`.redacted` 无 digest/nonce 时 `.publicCloud` 必拒" | 新增枚举值若未补两处 `== .strict` 判断即**静默放行到云**——这是 V2 最危险的潜伏缺陷 |
| **BL-011** | 文档:03 DDL `:183` vs `:603`；01 `:229–233` | 统一为 **camelCase**（DDL CHECK 改为 `IN ('jevCloud','localRule','localSmallLLM')`）或引入显式 `DBEncoding` 映射层 + 单测"枚举每个 rawValue 均可通过 DDL CHECK" | 直接写 `rawValue` 即触发 `CHECK constraint failed`；CR-004 关闭不完整 |

### Medium（影响实现正确性 / 合规一致性 / 可运维性）

| 编号 | 位置 | 建议动作 | 理由 |
| --- | --- | --- | --- |
| **BL-012** | 文档:01 包 3 `:583–589`、§0 不变量 2；PRD NEW-1 | 在 PRD §4 与 01 §3 包 3 前言**显式承认**："Jev 包 3 的首次调用本身即外发；单调不变量仅保护下游不再转发"。MVP-03 前置门禁增加：核实 TypeSafe 数据处理条款（零保留 / 不用于训练 / 地理驻留）并记录到 `docs/`；在 05 `:96` Jev 开关说明中加一句"开启即表示同意将非私密会话的语音转写文本发送至 TypeSafe AI" | 不承认悖论 = 误导用户；`[待业务拍板]` |
| **BL-013** | 文档:02 `:82` | 改为公开 API `webView.underPageBackgroundColor = .clear` + `NSWindow.isOpaque = false`；删除 `setValue(forKey: "drawsBackground")` | 与 `:102` 禁私有键原则一致；避免 macOS 更新破坏与公证风险 |
| **BL-014** | 源码:`AlfredCommandCoordinator.swift:3735`（`private final class SessionGatewayCredentials`）；文档:01 `:91`、04 `:180`、05 `:98` | 将 `SessionGatewayCredentials` 抽取为 DevPilotCore 内 `public final class InMemorySessionCredentialStore: GatewayCredentialStoring`（或直接复用已有 `InMemoryGatewayCredentialStore` actor，`GatewayContracts.swift:183–203`）；列入 PRD §6 Delta 表 | 当前为 `private`，"复用"不可实现；仓库已有等价 actor 可直接用 |
| **BL-015** | 文档:01 `:388,:776,:779` vs 03 `:725,:764` | 统一心跳阈值（建议 `0.72`）与"距上次对话"窗口（建议 `120 min`）到 `JevDecisionThresholds` + 新增 `HeartbeatSuppressPolicy`；`MEM`/`JEV` 测试各加一条断言引用同一常量 | CR-006 声称已统一但两处仍不一致 |
| **BL-016** | 文档:03 DDL `:149` vs 02 `:178–182` | DDL `voice_mode CHECK IN ('text','normal','whisper','muted')`；或 Swift 枚举增 `text`。二者取一并加迁移说明 | 集合不交会导致写入失败或状态丢失 |
| **BL-017** | 文档:01 `:539–551`、02 `:97,:174–176`、03 `:461–467,:509–515` | 以 02 `CompanionGesture` / `CompanionEmotion` 为**唯一真相源**；01 包 2 `avatar_gesture.criteria` 的 key 改为与枚举 rawValue **逐一相等**；03 预设 `gestureMap`/`expressionMap` 改为引用枚举；新增单测"Jev 返回的任何 key 都能 `CompanionGesture(rawValue:)` 成功" | 四套词表互不匹配，实现者必然手写映射且出错 |
| **BL-018** | 文档:01 `:283–285`、03 `:750–758` | 包 5 `delivery_channel` 三处统一为 01 的 5 项（**必须含 `suppress`**），02 `:284` 改用同名 key；包 2 输出字段名对齐 01（删 `muted`、`prosodyWarmth`→`pacing_energy`） | `suppress` 是最安全默认项，却在两处丢失 |
| **BL-019** | 文档:01 `:25,:642`、03 `:597,:189`、04 `:77` | 定义单一 `NonPromotableSourceKind` 集合（建议 `{wechat, wecom, email, clipboard, untrusted_external, web_search}`），DDL CHECK、`allowsNightlyAutoPromotion`、Jev 前置过滤三处**引用同一常量**并加交叉断言测试 | 三份列表互异，`clipboard` 与 `web_search` 归属不明 |
| **BL-020** | 文档:05 `:21,:31,:364,:367`、PRD §7 MVP-07 | 将 `760px` 改为 **`720pt` 窗口最小宽度**（并注明 pane 内容约 600–620pt）；`verify-companion-ui.py` 矩阵 = {720, 1160−ε, 1160+ε} × 3 密度 × 4 主题 × `increasedContrast` {on,off} | 760 无来源；真实最小宽度下才会暴露截断 |
| **BL-021** | 文档:05 `:291` | `requiresClickApproval = (effectiveRisk >= .r2Irreversible)` | 防御性：枚举扩展时 `==` 会漏判 |
| **BL-022** | 文档:02 `:125,:260`、PRD V1-03 | 崩溃恢复改为"累计崩溃计数 + 指数退避（第 n 次重载前等待 `min(2^n × 5s, 5min)`），累计 ≥3 次或 10 min 内 ≥2 次即降级" | 61s 间隔的慢崩溃循环永不触发降级 |
| **BL-023** | 文档:04 `:325,:327` | `.jevSystemOne` 模式下 `envelope` 改为**非可选**参数（不同重载）；`GatewayConnectionPolicy.validate` 的 `sessionTaintedByL0` 改为无默认值的 `TaintSnapshot` 枚举 `.clean/.tainted`，companion 路径必须显式传入 | `Optional == false` 虽 fail-closed 但语义隐蔽；`Bool = false` 默认值对忘记传参的新调用方是 fail-open |
| **BL-024** | 文档:01 `:377,:1000`、04 `:322` | 明确采用**新 actor `JevEgressGate`**（`[UUID: Flight]` + `maxInFlight = 4`），并把 `EgressGate.acquire:518–525,:535–537` 的来源/体积/Scanner 校验抽为共享 `EgressPolicyValidator` 供两个 actor 调用；删除"协议兼容"与"或"的表述 | `EgressGate` 无协议抽象；单 `flight` 槽结构上不支持并发 4 |
| **BL-025** | 文档:PRD §3 架构图、03 `MEM-INV-03` | PRD 图中将 `Mem` 节点移出 `Sidecar` 子图，标注"SQLite 唯一所有者为 Swift 宿主 `CompanionMemoryStore` actor；Sidecar 无状态、不持有 DB 句柄"；若 Sidecar 需读写记忆，仅经 `control.sock` NDJSON 请求宿主代读 | Sidecar（Python）无 `NLTokenizer`，与 03 的 FTS 预分词方案不兼容 |
| **BL-026** | 文档:02 `:299`、03 `:88,:284`、PRD D7 | 将 `EmbeddingGemma` 从候选列表移除，或标注 `[待业务拍板]` 并说明 Gemma Terms of Use 含使用限制、非 OSI 许可；补齐 `Smart-Turn v3` / `Silero VAD` **权重**许可核实（代码许可 ≠ 权重许可） | 与 D7 "只合入 MIT/Apache/BSD" 冲突 |
| **BL-027** | 文档:04 `:180` | Email 主路径改为 **JMAP + Microsoft `Mail.Read`**；`gmail.readonly` 标注 `[待业务拍板]`：Google restricted scope 对公开客户端需年度 CASA 评估或限 100 用户 | 未提及的发布阻断 |
| **BL-028** | 文档:03 `:189,:97–98,:102,:132,:137,:181` | ① `reflection_proposals.source_kind` 加与 `memory_items` 相同的值域 CHECK；② `content`/`summary_short` 加 `CHECK (length(CAST(x AS BLOB)) <= N)`；③ `origin_raw` 加值域 CHECK 或迁移策略；④ 声明 `memory_fts.rowid == memory_items.rowid`（或 external-content）；⑤ 统一 `200 chars` vs `240 bytes` | 皆为 Fail-Closed 取向下的低成本补强 |
| **BL-029** | 文档:03 `:62,:282,:786` | "彻底遗忘"默认执行 `VACUUM`（非 opt-in）；`MEM-T10` 增加 `-wal`/`-shm` 字节扫描断言；文档诚实声明"SSD 磨损均衡 / APFS 快照 / Time Machine 备份不在应用可控范围，建议用户在 OS 层处理" | `secure_delete` + `wal_checkpoint` 不覆盖历史已释放页与备份介质 |
| **BL-030** | 文档:03 `:221–225,:277`；PRD V2-02 | 锁定 `sqlite-vec >= 0.1.6`（`PARTITION KEY` 最低版本）并记录到 `Package`/vendoring 清单；V2-02 门禁增加"公证构建中扩展加载失败 → 降级纯 FTS5 且 UI 显示'纯关键词模式'"；修正 `:223` 注释为"性能分区（向量检索始终在本机）" | 版本漂移风险；注释误导为隐私边界 |

### Low（工程整洁度 / 文档精度 / 测试补齐）

| 编号 | 位置 | 建议动作 | 理由 |
| --- | --- | --- | --- |
| **BL-031** | 文档:01 `:101–157` | 在 §2.1 注明"`SystemOneQuestion` / `SystemOneAnswer` **必须手写** `encode(to:)` / `init(from:)`：Swift 为带关联值枚举合成的 Codable 输出 `{"_0":…,"_1":…}`，非 TypeSafe 线格式" | 实现者若依赖合成 Codable 会产出错误 JSON |
| **BL-032** | 文档:PRD `:8`、01 `:7,:28,:91`、04 `:7` | 统一为 `EgressGate.acquire :514–543`（签名 `:514–516`，guard `:517`，`switch` `:527–531`，URL 绑定 `:532–534`）；01 `:91` 的 `:340–345` 改为 `:383–389`、`:72–77` 改为 `:73–80,:87–89`；06 CR-007 的 `:728` 改为 `:744` | "精确锚点"是本设计包的卖点，行号应自洽 |
| **BL-033** | 文档:05 `:90,:115` | `Tavily`、`Qwen3-ASR`、`WhisperKit` 要么写入 PRD D4 与 02，要么从 05 删除 | 范围蔓延 |
| **BL-034** | 文档:02 `:18` | 对齐 `desktop-pet.md:29` 的 7 项禁用 API 列表 | 与规范不一致 |
| **BL-035** | 文档:PRD §6 `:163`、05 `:186,:215` | 将"`verify-pet-companion.py` 0-TCC 静态扫描 100% 干净"与"`Companion*.swift` 命名"解耦：前者是门禁，后者是约定；或扩展脚本增加对 `Apps/MacDevPilot/Pet*.swift` 的扫描使其成为真门禁 | 当前表述让读者误以为命名受脚本强制 |
| **BL-036** | 文档:05 `:98,:348,:274`、01 `:922` vs 03 `:768`、03 `:137` | ① API Key "保存"按钮改名"本次会话使用"；② 双击 Esc 急停标注 `[待业务拍板]` 并默认 opt-in；③ 无人值守 Cron 的 R1 归属明确（建议同 R2 入队待批）；④ 包 4 token 估算统一（`400–600` vs `1,600`）；⑤ `summary_short` 200 chars / 240 bytes 统一 | 皆为低成本一致性修补 |

---

## 4. 已知盲区与待拍板项

### 4.1 文档尚未覆盖的边缘风险（不美化）

| # | 盲区 | 说明 | 建议归属 |
| --- | --- | --- | --- |
| B-1 | **Jev 首次外发悖论** | 包 3 用云端判断"能否上云"，判断时已上云；单调不变量不覆盖首次外发 | BL-012 |
| B-2 | **会话边界** | 常驻伴侣无自然"会话"概念；污点仅在用户显式操作时清除 | BL-007 |
| B-3 | **`state` 字段来源分类缺失** | 7 包中 5 包含非 `.userLiteral` 字段；无字段级白名单 | BL-005 |
| B-4 | **大陆跨境可达性** | 3×RTT 握手 + 300/450ms 超时 + 3 次熔断 = 永久失效；`api.typesafe.ai` 大陆直连可达性本身未验证；系统代理被 `:421 proxyNotAllowed` 拒绝，TUN/路由级 VPN 虽不被检测但用户群体不明 | BL-006 |
| B-5 | **TypeSafe 数据处理条款** | 零保留 / 不训练 / 地理驻留 / 子处理商均未核实；"美区 1.1×"仅解决驻留不解决保留 | BL-012 |
| B-6 | **TypeSafe 契约漂移** | 01 `:34` 自认"未直接抓取 `llms.txt`"，字段均来自搜索结果；`jev-1.14.0` 是否为真实可固定版本、`api.us.typesafe.ai` 是否真实存在均未联调验证 | 任务缺口 (b)-3 |
| B-7 | **Sidecar 分发** | Python 运行时 + 数 GB 模型如何进入用户机器、如何签名/公证、首启下载体验、磁盘占用告知——**无任何任务** | 任务缺口 (b)-4 |
| B-8 | **Python 侧许可** | `Pipecat` / `sherpa-onnx` / `mlx-audio` 代码许可可查，但 `Smart-Turn v3` / `Silero VAD` / `SenseVoice` **权重**许可未核实；`EmbeddingGemma` 为 Gemma Terms | BL-026 |
| B-9 | **`cloudRealtime` 传输层** | WebSocket 与当前手写 HTTP/1.1 `Connection: close` 传输层不兼容；`EgressEnvelope` 要求经 `EgressGate` 但签名不匹配 | 未在 BL 中单列（V2+），建议 PRD 明示"V2 前不支持 Realtime" |
| B-10 | **WeCom `privateGateway` 运维** | `authorizedAddresses` 固定 CDN IP 不可行 | §2.4(f)，`[待业务拍板]` |
| B-11 | **物理遗忘的介质边界** | SSD 磨损均衡 / APFS 快照 / Time Machine 不可控 | BL-029 |
| B-12 | **Gmail restricted scope** | 年度 CASA 评估或限 100 用户 | BL-027 |
| B-13 | **`increasedContrast` × 密度 × 浅色强制 daylight** | 对比度测试矩阵实际为 8 组合 × 3 密度，非"4 主题" | BL-020 |
| B-14 | **R1 无人值守归属** | Cron 下 R1 是拒是放未定 | BL-036 |
| B-15 | **工期** | MVP 2–3 周对 1 人偏激进，补入缺口后更长 | `[推导估算]` |

### 4.2 待拍板项 `[待业务拍板]`

| # | 决策 | 选项 | 蓝方倾向 |
| --- | --- | --- | --- |
| D-A | Jev 在 MVP/V1 的服务范围 | ① 仅包 1/2（纯 `userText` + 配置标志）② 保留 7 包但放松 `:407` 引入 `.companionSystemMetadata` 新来源 | **①**（不改现有阻断逻辑，最保守） |
| D-B | 会话定义 | ① 30 min 无交互自动新会话 ② 仅用户显式 ③ 每日 04:00 重置 | **①**，并明示 UI |
| D-C | 轨道 B 48 KiB | ① 移出 V2 ② 立项 7 处 `maxRequestBytes` 分档重构 | **①**（MVP–V2 仅轨道 A） |
| D-D | `pixelPet` 口型 | ① MVP 用既有相位，口型列 V2 独立任务 ② 接受修改 PetKit 并重跑 0-TCC 扫描 | **①** |
| D-E | `.webSearchResult` | ① V2 白名单纳入 ② `/web` 永仅本机摘要并在 UI 明示 | **②**（MVP/V1）+ ① 留 V2 评审 |
| D-F | 记忆 L0 默认 | ① 维持全 L0（包 4 云端恒本地）② 定义 `user_explicit + trusted_local` 为 L1 | **①**（与 D2 一致），但须修正成本模型 |
| D-G | 大陆用户 Jev | ① 标注"海外直连专用" ② 立项连接复用 | **①**（MVP）+ ②（V2 评估） |
| D-H | `EmbeddingGemma` | ① 移除 ② 保留并明示 Gemma Terms | **①** |
| D-I | TypeSafe 数据处理条款 | 是否以"零保留 + 不训练"为 MVP-03 硬门禁 | **是**（否则包 3 不应上线） |

---

## 附录 A · 核验方法与证据路径

- **冻结校验**：`shasum -a 256` 对 8 份文件逐一比对 `00-baseline-snapshot.md`；`git rev-parse HEAD`。
- **源码直读**（行号均为 `Read` 工具 `cat -n` 输出）：
  - `apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/GatewayContracts.swift`（569 行，全文）
  - `apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/LocalInferenceGuard.swift`（151 行，全文）
  - `apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/GatewayTLSTransport.swift:95–178`
  - `apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/LoopbackLocalGatewayTransport.swift:110–189`
  - `apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/WorkflowContracts.swift:130–162`
  - `apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/OpenAICompatibleGateway.swift`（`grep` 关键行）
  - `apps/mac-devpilot/Apps/MacDevPilot/SettingsWindowController.swift:190–420, :555–615, :696, :726–744`
  - `apps/mac-devpilot/Apps/MacDevPilot/DevPilotAppearance.swift:1–190`
  - `apps/mac-devpilot/Apps/MacDevPilot/AlfredCommandCoordinator.swift:3735–3743`
  - `apps/mac-devpilot/Apps/MacDevPilot/PetCompanionBridge.swift`（`grep`）
  - `apps/mac-devpilot/Packages/DevPilotPetKit/Sources/DevPilotPetCore/{PetSignal,PetPack,BuiltInPetPacks}.swift`、`DevPilotPetUI/PetSpriteLayer.swift`（`grep`）
  - `apps/mac-devpilot/Packages/DevPilotPetKit/Package.swift`
  - `apps/mac-devpilot/Apps/MacDevPilot/WindowLayoutAXEngine.swift:617–618`
  - `apps/mac-devpilot/scripts/verify-pet-companion.py:71–131`
- **规范直读**：`.trellis/spec/mac-devpilot/native/{ui-design-system, mcp-bridge, desktop-pet, local-llm-and-organizer, smart-break, window-management}.md`；`HANDOFF.md:25–37`；`LICENSE:1–2`。
- **`grep` 全仓扫描**：`ActionOrigin` 穷尽 switch（仅 `WorkflowContracts.swift:153` 一处）、`GatewayLimits.maxRequestBytes` 引用点（7 处）、`EgressEndpointMode / jevEgressGate / EgressEnvelope / taintedByL0`（源码中**零命中**，确认为全新绿地域）、`Companion*.swift`（零命中）。
- **未读取**：`rounds/03-round1-red.md`、`rounds/01-spec-red.md`、任何 `.env` / `auth.json` / Keychain / cookies / 凭据目录 / 私有日志。

## 附录 B · 本报告未覆盖

- `research/jarvis-cyber-companion/*.md` 五份调研文档（仅核对其 `README.md` SHA-256，未逐篇审阅内容与本设计包的引用一致性）。
- TypeSafe API 的真实行为（无网络联调；本报告对 `:407–414` 之外的所有 Jev 契约判断均以 01 文档自述为准）。
- `sqlite-vec` 在 macOS 14 系统 SQLite 上的实际加载与 `PARTITION KEY` 行为（未编译验证）。
- `WKWebView + three-vrm` 在透明窗下的实际渲染表现（无真机）。
- 工期估算的合理性仅作定性提示，未做燃尽推演。

---

*蓝方 Round 1 盲审完毕。等待 Round 2 交叉质询。*
