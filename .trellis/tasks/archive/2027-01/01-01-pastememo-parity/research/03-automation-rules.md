# Domain 3: 剪贴板自动化规则引擎与工作流（Clean-Room 差距与重叠审计）

> **审计范围**：`PasteMemo-app`（GPL-3.0，只读净室参考）的 `Sources/Engine/Automation/*`、`Sources/Views/Automation/*` 及直接调用点（`ClipboardManager.swift`、`NSPasteboard+PasteMemoMarker.swift`、`Relay/*`、`QuickPanelView.swift`） vs `MacDevPilot` 的剪贴板与工作流模块。  
> **净室声明**：本文仅提炼能力边界、交互模式、工程缺陷与安全权衡，不复制或改写任何 GPL-3.0 源代码。所有路径均附精确 `file:line` 引用；定量结论标注 `[实测基线]` / `[推导估算]` / `[待业务拍板]`。

---

## 1. 执行摘要（Executive Summary）

MacDevPilot **已经拥有比 PasteMemo 更安全、更分层、也更强** 的底层引擎矩阵（`ClipboardTextTransform`、`URLCleanerEngine`、`ClipboardOrganizerEngine`、`ClipboardSecretScanner`、`ClipboardCapturePolicy`、以及完整的 DAG 工作流引擎 `WorkflowManifest`/`WorkflowRuntime`/`WorkflowScript`）。真正缺失的**不是**另一套转换/脚本执行引擎，而是连接"复制事件 / 面板条目 / 粘贴队列"与现有引擎之间的 **声明式轻量触发与路由层**。

### Top 5 高 ROI 差距与重叠结论

1. **`Gap-High`（Effort: `M`）—— 来源应用级元数据路由（自动归组 / 收藏 / 跳过 / 纯文本标记）**  
   PasteMemo 支持按 `sourceApp` + `contentType` + `containsText`/`regex` 在捕获时执行元数据动作（`assignGroup` / `pin` / `skipCapture` / `markSensitive` / `stripRichText`）。MacDevPilot 目前仅支持全局 `userExcludedBundleIDs` 硬排除（`ClipboardPreferences.swift:40`）和手动编辑 `ClipboardAnnotation`（`ClipboardPanel.swift:2604-2606`），缺少"从特定应用复制时自动归入某分组/收藏"的低风险确定性规则。**与 MacDevPilot"不自动篡改原文"不变量完全兼容**（只写 `clipboard_annotation` 或 `pinned`）。
2. **`Gap-High`（Effort: `M`）—— 可组合的手动/队列级"转换配方"（复用 `ClipboardTextTransform` + `URLCleanerEngine`）**  
   PasteMemo 的 `AutomationEngine.apply(_:to:)` 将多步文本动作串成一条规则，既可在快速面板手动触发，也可绑定到 Relay 粘贴队列并在粘贴前实时预览（`RelayPaster.swift:17`、`RelayHeroCard.swift:191-199`）。MacDevPilot 的 `.transform` 页面一次只能选**单个** `ClipboardTextTransform` 枚举值（`ClipboardPanel.swift:2271,2454-2459`），粘贴队列只支持原样粘贴，无法把"去跟踪参数 + 去空白 + 转小写"保存为可复用配方或挂接到队列。
3. **`Enhance`（Effort: `S`）—— URL 净化与常见规则的"显式快捷触发"而非静默改写**  
   PasteMemo 内置 3 条默认规则（自动去 URL 跟踪参数、邮箱转小写、去多余空行），且默认开启自动写回/替换。MacDevPilot 的 `URLCleanerEngine`（`URLCleanerEngine.swift:1-266`）在正确性和安全性上**显著优于** PasteMemo 基于 `URLComponents` 的实现，但目前仅在 `.transform` 预览页或 `cleanurl ` 命令中按需出现。高 ROI 增强是提供**可选的显式"捕获时仅提示/生成净化建议"或"粘贴队列挂载 URLCleaner"**，而不是引入静默覆盖原始记录的默认规则 `[待业务拍板]`。
4. **`Parity` / 重叠警示 —— 严禁新建第二套正则/脚本/转换引擎**  
   PasteMemo 的 `RuleAction`（16 项）和 `ShortcutRunner`（调用 `/usr/bin/shortcuts`）与 MacDevPilot 现有的 `ClipboardTextTransform`（11 项）、`URLCleanerEngine`（30 个精确参数 + `utm_` 前缀 + 2 个域名作用域参数）、`ClipboardOrganizerEngine`（L0 分类+敏感分诊+L1 本地 LLM 归类）和 `WorkflowDocument`/`WorkflowRuntime`/`WorkflowScript`（32 节点 DAG、SHA-256 审批绑定、`posix_spawn` 沙箱化参数与管道）高度重叠。**唯一真正的外部扩展空白是"可选调用用户 macOS 快捷指令（Shortcuts）"**（归类 `Gap-Low`，需独立审批与超时/输出上限）。
5. **`Reject` —— 明确拒绝自动静默篡改历史原文、无界正则与无审批自动写回**  
   PasteMemo 的自动规则链在 `ClipboardManager.swift:196-226,1805-1857` 中存在多处与 MacDevPilot 核心不变量冲突的设计：直接覆写历史 `content` 且丢弃原文、`NSRegularExpression` 每轮重编译且无 ReDoS 防护、通知预览截取前 80 字符可能泄漏敏感信息、确认弹窗强行 `NSApp.activate(ignoringOtherApps: true)` 抢占焦点、以及 `ShortcutRunner` 写入临时文件且无输出字节上限。MacDevPilot **不得**照搬这些模式。

### 关键基线规模对比 `[实测基线]`

| 维度 | PasteMemo-app | MacDevPilot |
| --- | --- | --- |
| 自动化/规则源码文件数 | 8 个文件（Engine 6 + Views 2），共 1,876 行（不含调用方） | 核心无独立 RuleEngine；复用 `ClipboardTextTransform.swift` (220 行) + `URLCleanerEngine.swift` (266 行) + `ClipboardOrganizerEngine.swift` (661 行) + `Workflow*.swift` (6 文件) |
| 内置文本转换动作 | 8 种纯文本 + 1 种 URL 清理（无 JSON 美化/压缩、Base64、去重行、合并单行） | `ClipboardTextTransform` 11 种（含保 token 的 JSON 美化/压缩、去重行、单行、Base64）+ `URLCleanerEngine` |
| 条件原语 | 5 种（`contentType`、`anyText`、`regexMatch`、`containsText`、`sourceApp`）+ `all`/`any` | 历史筛选已支持 `category`、`source`、`time`、`query`、`favoritesOnly`、`pinnedOnly`；无持久化"条件→动作"对象 |
| 外部执行能力 | `/usr/bin/shortcuts run`（无审批、30s 超时、无输出上限） | `WorkflowScript`（Python3/Homebrew Python3/Bash/Zsh，`posix_spawn`，15s 超时，256 KiB 输出上限，逐项摘要审批） |
| 单条文本处理上限 | 无显式上限（`NSRegularExpression` 与 `Data(contentsOf:)` 均无字节帽） | 严格 64 KiB UTF-8（`ClipboardCapturePolicy.maximumTextBytes`） |
| 隐私/凭据前置拦截 | 无（规则先跑，`.markSensitive` 为事后动作） | 捕获前 `ClipboardCapturePolicy` + `ClipboardSecretScanner`（EXP-03 `recall >= 0.97`, `FP <= 0.02`, `< 100 ms`） |

---

## 2. 逐项功能对比表

分类定义：`Parity`（已覆盖或更强）| `Enhance`（已有基础，值得小幅增强）| `Gap-High`（高价值缺口）| `Gap-Low`（低频/低优先级缺口）| `Reject`（与安全/架构不变量冲突，明确拒绝）。工作量：`S`（≤1-2天）| `M`（3-5天）| `L`（>1周）`[推导估算]`。

| # | 能力点 | PasteMemo 位置 | MacDevPilot 现状与位置 | 分类 | 工作量 | 理由与关键差异 |
| --- | --- | --- | --- | --- | --- | --- |
| 1 | 条件逻辑组合（AND / OR） | `RuleCondition.swift:3-12`; `AutomationRule.swift:9-12`; `AutomationEngine.swift:87-110` | 无声明式规则条件模型；筛选器固定为 AND 交集（`ClipboardPanel.swift:912-915,1016`） | `Gap-High` | `M` | 轻量元数据路由/配方匹配需要 `all`/`any` 组合；直接复用现有 `ClipboardContentCategory` 与 lowercased `sourceBundleID` |
| 2 | 内容类型条件（`contentType` / `anyText`） | `RuleCondition.swift:4-8,15-18` | 已有确定性分类（`text`/`code`/`color`/`link`/`image`，见 `clipboard.md:105`）与 `ClipboardOrganizerEngine.detectFormatTag`（`ClipboardOrganizerEngine.swift:222-255`） | `Parity` | — | MacDevPilot 的 L0 `ClipboardFormatTag` 反而更细（额外区分 `json`/`url`/`shellCommand`/`stackTrace`），可直接作为规则条件枚举复用 |
| 3 | 文本包含条件（`containsText`） | `RuleCondition.swift:10,24-26` | 已有 `ClipboardCapturePolicy.matchesSearch`（`ClipboardCapturePolicy.swift:108-113`）使用固定 POSIX 大小写不敏感匹配 | `Enhance` | `S` | 可直接复用 `matchesSearch` 实现；PasteMemo 的 `localizedCaseInsensitiveContains` 随系统 Locale 波动，行为不如 POSIX 稳定 |
| 4 | 正则匹配条件（`regexMatch`） | `RuleCondition.swift:9,19-23` | 无用户自定义正则条件；仅 `ClipboardSecretScanner` 内置预编译线性正则（`ClipboardSecretScanner.swift:1-180`） | `Gap-Low` | `M` | 风险大于收益（ReDoS、语法错误、维护负担）；若开放，必须预编译+输入 64 KiB 上限+超时/子任务隔离或限定安全子集 |
| 5 | 来源应用条件（`sourceApp` Bundle ID 列表） | `RuleCondition.swift:11,27-31`; `AutomationRuleEditorView.swift:661-674` | 已有 `NSOpenPanel` 选取排除应用（`ClipboardSettingsView.swift:780-842`），但仅用于"排除捕获"，不能触发归组/收藏/配方 | `Gap-High` | `S` | 复用现有应用选择器与 `sourceBundleID` 归因，高 ROI（如"来自终端的命令自动归入 Shell 分组"） |
| 6 | 大小写/去空白转换（`upper`/`lower`/`trim`） | `RuleAction.swift:4-6,47-52` | `ClipboardTextTransform.uppercase` / `.lowercase` / `.trim`（`ClipboardTextTransform.swift:5-7,71-76`） | `Parity` | — | MacDevPilot 已内置且带 64 KiB/NUL/空结果边界保护 |
| 7 | 去多余空行（`removeBlankLines`） | `RuleAction.swift:7,53-54,89-95` | 仅有 `singleLine`、`uniqueLines`（`ClipboardTextTransform.swift:8-9,77-80`），缺 `collapseBlankLines` | `Enhance` | `S` | 在 `ClipboardTextTransform` 新增一个枚举 case 即可（无需新建引擎），且避免 PasteMemo 每轮重编译 `NSRegularExpression` |
| 8 | JSON 美化/压缩、单行、去重行、Base64 编解码 | **缺失**（`RuleAction.swift:3-23` 无此能力） | `ClipboardTextTransform` 完整支持且保留 JSON 原始 token（数值精度/重复键）与 Base64 凭据复检（`ClipboardTextTransform.swift:8-15,81-101,158-213`） | `Parity` | — | MacDevPilot 明显领先 |
| 9 | URL 编解码（`urlEncode` / `urlDecode`） | `RuleAction.swift:8-9,55-60` | `ClipboardTextTransform.urlEncode` / `.urlDecode`（`ClipboardTextTransform.swift:12-13,83-89,97-101`） | `Parity` | — | MacDevPilot 额外对 `.urlDecode` 结果二次调用 `ClipboardSecretScanner` 防凭据绕过 |
| 10 | URL 去跟踪参数（`removeQueryParams`） | `RuleAction.swift:10,61-62,97-116`; `BuiltInRules.swift:47-56` | `URLCleanerEngine`（`URLCleanerEngine.swift:1-266`）+ `.transform` 内嵌卡片（`ClipboardPanel.swift:2451,2467-2495`）+ `cleanurl ` 命令（`AlfredCommandCoordinator.swift:810,1347-1360`） | `Enhance` | `S` | MacDevPilot 引擎更正确（原始切片保留 `&&`/空值/重复参数/`%2F`/`+`/`#fragment`，域名作用域 `si`/`spm`，拒绝 userinfo）；仅缺"用户自定义额外移除参数列表"与"队列/规则挂载" |
| 11 | 前后缀添加（`addPrefix` / `addSuffix`） | `RuleAction.swift:12-13,65-68` | 可通过 `WorkflowScript` 实现，但 `ClipboardTextTransform` 无零配置前后缀操作 | `Gap-Low` | `S` | 若做多步转换配方（如 Markdown 引用前缀 `> `），可作为带参步骤纳入配方模型 |
| 12 | 正则替换（`regexReplace`） | `RuleAction.swift:11,63-64,118-122` | 无 | `Reject` | `M` | 任意用户输入正则 + 模板替换存在 ReDoS、捕获组膨胀突破内存上限与误改写凭据风险；如需复杂文本替换，走需显式审批的 `WorkflowScript` |
| 13 | 多动作串联流水线（Action Chain） | `AutomationEngine.swift:81-83,133-139` | `.transform` 页仅支持单动作预览（`ClipboardPanel.swift:2271,2448-2459`）；`WorkflowDocument` 支持多节点 DAG 但不直接挂接剪贴板条目/队列 | `Gap-High` | `M` | 支持"轻量纯本地配方（2-5 步）"显著提升效率，且完全在 64 KiB 边界内串行执行并复检敏感信息 |
| 14 | 元数据动作：`assignGroup` / `pin` / `skipCapture` | `RuleAction.swift:15,17-18`; `ClipboardManager.swift:1832-1840` | `ClipboardAnnotation.group` / `tags` / `isFavorite` 与 `isPinned` 已存在但仅支持手动或 L1 智能整理建议（`ClipboardPanel.swift:2132,2858-2866,3579`）；`skipCapture` 仅有排除应用列表 | `Gap-High` | `M` | 高价值且零原文突变风险：自动打标/归组/收藏或按来源+文本特征跳过记录（须遵守 `ClipboardAnnotation.validated` 与 50 条 pin 上限） |
| 15 | 事后标记敏感（`markSensitive`） | `RuleAction.swift:16`; `ClipboardManager.swift:1833-1835` | MacDevPilot 在捕获前直接通过 `ClipboardSecretScanner` 拦截（`ClipboardController.swift:957-960`）；智能整理支持 L0 `.sensitiveTransient` 提示清理（`ClipboardOrganizerEngine.swift:150-173`） | `Reject` | — | MacDevPilot 隐私模型严格强于"先落库再打敏感标签"；若想跳过某特征敏感文本，应走 `skipCapture`（不入库）而非事后 `markSensitive` |
| 16 | `stripRichText`（剥离富文本） | `RuleAction.swift:14`; `ClipboardManager.swift:1819-1823` | MacDevPilot 默认只采集 `public.utf8-plain-text` 与规范化 PNG（`ClipboardCapturePolicy.swift:72-78`），不存储 RTF | `Parity` | — | MacDevPilot 天生无富文本污染问题 |
| 17 | 自动规则在捕获时运行并静默篡改存储原文 | `AutomationEngine.swift:21-72`; `ClipboardManager.swift:196-226,1811-1818` | 明确禁止自动篡改原始记录（`clipboard-library.md:14`） | `Reject` | — | 违反 MacDevPilot 不变量；只允许写入 `annotation`/`pinned`/`skipCapture`，或以"非破坏性派生预览/写回建议"呈现 |
| 18 | 自动规则写回系统剪贴板（`writeBackToPasteboard`） | `AutomationRule.swift:24`; `ClipboardManager.swift:1850-1857` | 仅有用户显式触发的 `.applyTransform` 写入（`ClipboardPanel.swift:679-695`） | `Reject` | — | 静默覆盖剪贴板破坏用户预期、引入跨进程竞态与回环风险，且会覆盖非文本/富文本表示；可改为可选"非激活式提示/待确认建议" `[待业务拍板]` |
| 19 | 应用前确认弹窗（`notifyBeforeApply`） | `AutomationEngine.swift:60-62,68-70`; `ClipboardManager.swift:1897-1925` | 显式预览页（`.transform`、`ClipboardSmartOrganizeView`、`WorkflowApprovalSheetView`） | `Reject` | — | PasteMemo 在同步捕获路径上调 `NSApp.activate(ignoringOtherApps: true)` + 模态 `NSAlert` 且只显示前 200 字符，同时存在多规则只报首条规则名却执行全部动作的 bug（`AutomationEngine.swift:60-70`） |
| 20 | 触发通知（`notifyOnTrigger`） | `AutomationEngine.swift:55-58,142-157` | 敏感拦截仅上报规则 ID（`onSecretBlockedRuleID`，`ClipboardController.swift:1050-1053`）；无通用内容预览通知 | `Enhance` | `S` | 如做规则触发提示，**禁止**在系统通知中回显剪贴板正文（仅显示规则名与动作摘要） |
| 21 | 粘贴队列/Relay 绑定转换配方 + 实时预览 | `RelayRuleResolver.swift:25-37`; `RelayPaster.swift:17`; `RelayHeroCard.swift:191-199`; `RelayRow.swift:20-39` | 已有显式粘贴队列（`ClipboardPanel.swift:2375-2445`，上限 50 条，`clipboard-library.md:10`），但不支持挂载转换配方 | `Gap-High` | `M` | 极具实用价值（如逐条粘贴时自动 `trim` / `cleanURL` / `singleLine`），且保持"原始记录不变、仅粘贴输出转换、粘贴前复检敏感信息" |
| 22 | 手动规则入口（⌘K / 右键菜单过滤匹配项） | `AutomationRule.swift:81-94`; `QuickPanelView.swift:2121-2139` | 已有 `actionMenu`（`ClipboardPanel.swift:2192-2235`）含"转换文本…"与"交给工作流…" | `Enhance` | `S` | 在 `actionMenu` 或 `.transform` 页中根据 `ClipboardFormatTag` 排序/高亮匹配的转换配方，减少点击步数 |
| 23 | 内置默认规则种子与迁移（`BuiltInRules`） | `BuiltInRules.swift:4-72` | 工作流已有预设机制（需逐项审批，`alfred-assistant.md:45`）；剪贴板无规则种子 | `Enhance` | `S` | 若落地轻量规则，内置模板必须**默认关闭**或仅限"显式手动配方"（避免自动开启改变用户复制结果），且支持按 `templateVersion` 幂等迁移 |
| 24 | 调用 macOS 快捷指令（`runShortcut`） | `RuleAction.swift:22`; `ShortcutRunner.swift:1-381`; `QuickPanelView.swift:2140-2169` | 无 `/usr/bin/shortcuts` 调用；已支持导入 Alfred Workflow 与沙箱化 `WorkflowScript`（`WorkflowScript.swift:1-398`） | `Gap-Low` | `M` | 可作为**独立、仅手动触发、需用户显式授权**的动作扩展；必须修补 PasteMemo 的临时文件/输出无上限/超时杀进程缺陷（注：PasteMemo 注释 `RuleAction.swift:18-22` 与实现 `QuickPanelView.swift:2143-2164` 矛盾） |
| 25 | 规则管理 UI（分组列表、复制内置规则、拖拽重排、草稿编辑） | `AutomationManagerWindow.swift:1-203`; `AutomationRuleEditorView.swift:1-746` | 已有 `ClipboardSettingsView`（`DevPilotAppearance` 令牌）、`AlfredWorkflowEditorView`（含审批、测试、诊断） | `Gap-High` | `M` | 若引入规则/配方，应复用 `ClipboardSettingsView` 子区块或独立设置页，严格遵循 `ui-design-system.md`（禁止 PasteMemo 式 `NavigationSplitView` + 原生 `Form(.grouped)` 混用破坏一致性） |
| 26 | 规则导入导出（随备份迁移） | `DataPorter.swift:49,359,441,461`; `BackupEngine.swift:100` | `ClipboardBackup` 加密导出历史与标注；`WorkflowDocumentStore.exportNative` 导出不含审批记录的工作流（`WorkflowDocumentStore.swift:48-66,99-105`） | `Gap-Low` | `S` | 若新增规则/配方存储，复用 `WorkflowDocumentStore` 的"本地审批摘要不随导出迁移"模式 |

---

## 3. 重叠矩阵（避免重复造引擎）

下表显式映射 PasteMemo `Automation` 能力与 MacDevPilot 现有 4 大模块的重叠关系，明确"复用 / 扩展 / 新建边界"：

| PasteMemo 自动化子能力 | `ClipboardTextTransform` | `URLCleanerEngine` | `ClipboardOrganizerEngine` | Alfred `Workflow*` | 推荐归属与决策 |
| --- | --- | --- | --- | --- | --- |
| `lowercased` / `uppercased` / `trimWhitespace` | **完全重叠** | — | — | 部分重叠（`trimLines`） | **复用** `ClipboardTextTransform` |
| `removeBlankLines` | **邻近能力**（已有 `singleLine`/`uniqueLines`） | — | — | 部分重叠 | **小幅扩展** `ClipboardTextTransform` 新增 `.collapseBlankLines` |
| `urlEncode` / `urlDecode` | **完全重叠**（含敏感复检） | — | — | 完全重叠（`urlEncode`/`urlDecode`） | **复用** `ClipboardTextTransform` |
| `removeQueryParams`（默认跟踪参数） | — | **更强替代**（原始切片 + 域名作用域 + 拒 userinfo） | — | — | **复用并扩展** `URLCleanerEngine`（可选支持用户补充精确/前缀名单） |
| `addPrefix` / `addSuffix` | 可选新增带参变换 | — | — | 可通过 `runScript` 实现 | 归入轻量配方步骤参数，**不**改写 `WorkflowRuntime` |
| `regexReplace` | 不支持 | — | — | 可通过 `runScript`（审批后）实现 | **拒绝**进入无审批规则引擎；重需求交 `WorkflowScript` |
| `contentType` / `anyText` 判定 | — | — | **更强替代**（`detectFormatTag` + `category`） | — | **复用** `ClipboardContentCategory` / `ClipboardFormatTag` |
| `assignGroup` / `pin` | — | — | **重叠（L1 建议式）** | — | **复用** `ClipboardAnnotation` + `repository.updateAnnotation`；L0 确定性规则与 L1 LLM 整理互补 |
| `markSensitive` | — | — | **更强替代**（L0 `ClipboardSecretScanner`） | — | 拒绝事后标签；捕获前拦截由 `ClipboardCapturePolicy` + `ClipboardSecretScanner` 负责 |
| `skipCapture` | — | — | — | — | 在 `ClipboardController.pollNow()` 的元数据/文本门禁后增加轻量 `skipCapture` 规则检查（仅限确定性规则） |
| `runShortcut` / 外部脚本 | — | — | — | **更强替代**（`WorkflowScript` 沙箱化子进程+审批） | 优先用 `WorkflowScript`；如需调用 Shortcuts.app，应作为 `WorkflowDocument.NodeKind` 或独立需审批的手动动作，而非剪贴板自动规则 |
| 多步流水线 / 调试预览 | 单步 | 单步 | 批量整理预览 | **完整 DAG + 审批 + 测试面板** | **分工**：≤6 步纯本地无副作用配方归剪贴板域（复用 `ClipboardTextTransform`/`URLCleanerEngine`）；任意分支/脚本/LLM 走现有"交给工作流…"交接（`ClipboardPanel.swift:2221-2225`） |
| 规则结果回写 / 队列转换 | `.transform` 页手动复制/粘贴 | `.transform` 页净化按钮 | — | 抽屉手动复制 | 在 `ClipboardPanel` 粘贴队列层新增可选 `activeRecipeID`，**不**新建第二个 Relay 引擎 |

> **核心架构结论**：MacDevPilot 只需新增一个 **极薄的声明式规则/配方描述与评估层**（预计 `< 350` 行纯 Swift Core 代码 `[推导估算]`），所有实际变换、分类、敏感扫描、脚本执行、审批与持久化**全部复用现有模块**。

---

## 4. 安全性分析：Auto-on-Copy vs Manual Trigger

### 4.1 突变回环与自写标记（Mutation Loops / Self-Write Markers）

| 机制 | PasteMemo 现状 | MacDevPilot 现状 | 风险与结论 |
| --- | --- | --- | --- |
| 自写标记作用域 | `com.lifedever.pastememo` 空字符串标记（`NSPasteboard+PasteMemoMarker.swift:10-26`），未设置 `.currentHostOnly`，无一次性 token | `com.macdevpilot.clipboard.restore` 使用 `.currentHostOnly` + 精确 `changeCount` + 一次性随机 `marker` 校验（`ClipboardController.swift:1076-1085`；`clipboard.md:49`） | PasteMemo 标记可被任意第三方进程伪造导致绕过采集；MacDevPilot 的 `(changeCount, marker)` 绑定**显著更安全**，且支持被外部后续写入覆盖后立即恢复采样 |
| `writeBackToPasteboard` 竞态 | 先 `clearContents` + `setString` + `markAsPasteMemoWrite`，最后更新 `lastChangeCount = pasteboard.changeCount`（`ClipboardManager.swift:1850-1857`）；在 `setString` 与 `lastChangeCount` 之间仍有跨进程 TOCTOU 窗口 | 无自动写回；仅 `autoClear` 存在已知的跨进程 `changeCount` 检查→清空 TOCTOU（`keep-awake-and-quick-tools.md:36`） | 若引入任何自动写回，极易在多剪贴板工具共存时触发"A 改写→B 改写→A 再改写"死循环或覆盖用户刚复制的新内容。**建议**：Auto-on-Copy **禁止**写回系统剪贴板 |
| 多规则连锁执行 | `AutomationEngine.swift:38-63` 顺序执行全部匹配规则，前一条规则的变换结果直接喂给下一条的条件判定；某规则写回标记设为 `true` 后，即使触发写回的是另一条规则也会整体写回 | N/A | 若允许元数据规则链，应固定"规则按优先级匹配、元数据幂等合并、永不修改 `entry.text`/`entry.image`"；若允许手动配方链，每步必须在 `[1, 64 KiB]` 内且单调不可绕过 |

### 4.2 ReDoS 与正则编译风险

- **PasteMemo 缺陷 `[实测基线]`**：
  - `RuleCondition.swift:21-23` 每次匹配都重新编译 `NSRegularExpression(pattern:)`，无缓存、无输入长度上限、无复杂度限制。
  - `RuleAction.swift:91-97,118-122` 中 `removeExcessiveBlankLines` 和 `applyRegexReplace` 同样每次调用重编译正则，且对用户输入文本长度无上限。恶意或写错的嵌套量词（如 `(a+)+$`）会直接阻塞 `@MainActor` 主线程（PasteMemo 的 `AutomationEngine` 为 `@MainActor`，`AutomationEngine.swift:11`）。
- **MacDevPilot 优势与要求 `[实测基线]`**：
  - `ClipboardSecretScanner`（`ClipboardSecretScanner.swift:1-14,62`）记录了此前 inline regex 在 `eyJ-eyJ-…` 输入上耗时 **36 s** 的历史事故，现已改为预编译 + 字节级 prefilter + 64 KiB 上限 + `< 100 ms` 性能回归门禁。
  - **结论**：剪贴板自动化规则引擎默认**不开放任意用户正则**（使用 `containsText`、`prefix`/`suffix`、`sourceBundleID`、`ClipboardFormatTag`、`URLCleanerEngine` 精准/前缀参数名）。如未来业务明确拍板需要用户正则 `[待业务拍板]`，必须：(a) 独立于 `@MainActor` 执行并设硬超时；(b) 限制 pattern ≤ 256 字节、输入 ≤ 64 KiB；(c) 优先评估 Swift 6 `Regex` 或预编译缓存 + 拒绝对反向引用/嵌套量词的静态检查。

### 4.3 凭据与敏感信息泄漏风险

| 泄漏面 | PasteMemo 风险 | MacDevPilot 防护与兼容要求 |
| --- | --- | --- |
| 规则先于秘密检测执行 | `AutomationEngine.process` 在捕获流程中被调用，无前置凭据扫描；规则变换（如 `addPrefix` / `regexReplace` / `urlDecode`）甚至可能把原本不敏感的编码串解码成明文凭据 | **前置**：`ClipboardCapturePolicy.permitsText` 与 `ClipboardSecretScanner` 必须始终在任何规则评估之前运行（`ClipboardController.swift:957-960`）。**后置**：任何会产生新文本的解码/变换配方（尤其含 `urlDecode`/`base64Decode`）必须对最终输出复检 `ClipboardSecretScanner`（与 `ClipboardTextTransform.swift:97-101` 和 `ClipboardPanel.swift:687-690` 一致） |
| 通知/确认弹窗回显正文 | `AutomationEngine.swift:145-156` 在系统通知中直接写入前 80 字符正文；`ClipboardManager.swift:1915-1917` 在模态 `NSAlert` 中写入前 200 字符原文与转换后文本 | 通知中心内容会被 macOS 持久化/锁屏显示/第三方通知镜像读取。**严禁**在任何规则通知或日志中包含剪贴板正文、转换结果或哈希（仅允许规则名称、命中数量及 `ClipboardSecretScanner.Rule.rawValue`） |
| `ShortcutRunner` 临时文件与输出 | `ShortcutRunner.swift:66-74,199-206` 将图片/文件写入 `FileManager.default.temporaryDirectory`（未设 `0o600` 权限，若进程强杀则残留），且无凭据检查、无 `outputURL` 大小上限（`Data(contentsOf: outputURL)`，`L117`），无 `NSApp`/后台取消传播 | 若引入 Shortcuts 集成：必须写入私有 `0o700` 临时子目录、`0o600` 文件、启动时清扫遗留、限制输入/输出字节上限（如文本 64 KiB/256 KiB、图片 10 MiB）、对输出文本执行 `ClipboardSecretScanner` 检查、且绝不允许自动触发（仅手动触发） |
| PasteMemo 注释与实现漂移 | `RuleAction.swift:18-22` 声称 Shortcut 输出会写回剪贴板被重新捕获；但 `QuickPanelView.swift:2143-2164` 实际丢弃输出（`_ = try await ShortcutRunner.run(...)`）且注释称永不改写剪贴板；同时 `MainWindowView.swift:1101` 也需单独对齐 | 任何外部集成必须在单一契约中明确输出去向（展示预览 vs 手动复制），禁止隐式二次入库 |

### 4.4 `ShortcutRunner` 与 Shell/脚本动作风险对照

MacDevPilot 的 `WorkflowScript.swift` 已经解决了 PasteMemo `ShortcutRunner.swift` 的几乎全部进程安全缺陷：

| 维度 | PasteMemo `ShortcutRunner.swift` | MacDevPilot `WorkflowScript.swift` |
| --- | --- | --- |
| 进程启动与环境 | `Process()` 继承默认环境变量与工作目录（`L82-L92`） | `posix_spawn` + 最小化固定环境变量（`HOME=/var/empty`）+ `chdir("/")` + `CLOEXEC_DEFAULT`（`L135-L142,193-224`） |
| 超时与终止 | `Task.sleep(30s)` 后直接 `process.terminate()`，不校验 PID 身份（存在 PID 复用误杀风险），不处理拒收 `SIGTERM` 的子进程，且将任意 `uncaughtSignal` 误报为 `.timeout`（`L100-L113`） | 单 worker 持有 `waitpid`，终止前校验 `ProcessIdentityStamp`（防 PID 复用），`drainGrace` + `termGrace` 双阶段监督，区分 `.cancelled`/`.timedOut`/`.signaled`（`L182,276-309`） |
| 输出与编码边界 | 无字节上限；`looksLikeText` 仅抽样前 4 KiB（`L367-L380`） | `maxScriptBytes = 64 KiB`、`maxNodeOutputBytes = 256 KiB`、`stderrPreviewLimit = 4 KiB`、全量 UTF-8 round-trip 校验（`L51-L57,334-368`） |
| 审批模型 | 无内容摘要审批；编辑框改名后立即生效（`AutomationRuleEditorView.swift:541-569`） | 绑定 `stableDigest`、`language`、`input`、`source` 与 `executeScript` 权限；变更即撤销授权（`WorkflowRuntime.swift:162-177`; `alfred-assistant.md:48-49`） |

### 4.5 与 `ClipboardCapturePolicy` / `ClipboardDiskStorage` / `ClipboardSecretScanner` 的兼容性

1. **`ClipboardCapturePolicy` 兼容**：
   - 自动元数据规则必须排在 `captureKind`、`isRecentRestore`、`permitsText` / `permitsImage` **之后**运行；若规则为 `.skipCapture`，则在落库前直接丢弃（零 SQLite 写入）。
   - 对 `.image` 类型，仅允许读取 `kind`、`sourceBundleID` 与元数据（不可把 `displayTitle` 当作可转换文本喂给文本规则；OCR 结果仅在识别完成后才存在，若后续支持对 OCR 触发归组则需二次校验 UUID 与 contentHash）。
2. **`ClipboardDiskStorage` 兼容**：
   - 现有 schema v4/v5 的 `clipboard_annotation` 表以 `STRICT, WITHOUT ROWID` 存储，受 `ClipboardAnnotation.maximumEncodedBytes` 限制（`ClipboardDiskStorage.swift:50-54`; `ClipboardAnnotation.swift:22-23`），且 `clipboard_entry` 的 `content_hash` 为 `UNIQUE`（`ClipboardDiskStorage.swift:36`）。
   - **重要**：自动化规则**绝不应**改写 `clipboard_entry.body` 或 `content_hash`；自动归组/标签/收藏只通过现有的 `repository.updateAnnotation(...)`（与历史同一事务提交，见 `clipboard-library.md:3`）或 `pin` 接口更新（受 50 条 pin 上限与 64 MiB pinned image 上限约束）。
   - **规则自身存储**：建议独立存放在 `UserDefaults` 的版本化键（如 `devpilot.clipboard.automationRules.v1`），遵循 `ClipboardPreferences` 的 64 KiB 字节上限与失败封闭（fail-closed）策略，**不**污染 `history.sqlite3` 的 `user_version`（避免与 v1–v5 严格校验机制冲突，见 `clipboard.md:19,70`）。
3. **`ClipboardSecretScanner` 兼容**：
   - 自动 `skipCapture` 只能**加严**隐私过滤，绝不能绕过 `ClipboardSecretScanner`（即没有任何 "forceCapture / allowSecret" 动作）。
   - 手动/队列转换配方的输入与输出均受 `ClipboardCapturePolicy.maximumTextBytes`（64 KiB）与 `ClipboardSecretScanner.shared.firstMatch(in:)` 双重门禁保护。
   - **旧记录兼容**：与 `clipboard.md:45` 一致，规则配置解析损坏或版本未知时必须 fail-closed 保留原字节，不得导致历史库不可读或清空用户已保存记录。

---

## 5. Clean-Room 架构建议与最小 Schema 设计

### 5.1 设计原则

1. **双通道严格分离**：
   - **Auto-on-Copy（自动通道）**：**仅允许无副作用的元数据/过滤动作**（`skipCapture`、`assignGroup`、`addTags`、`setFavorite`、`pin`），**禁止**修改原始 `text`/`image`、**禁止**写回系统剪贴板、**禁止**执行外部脚本/Shortcut/网络请求、**禁止**弹窗抢焦点。
   - **Manual / Queue-Time（显式通道）**：允许组合多步纯本地转换配方（复用 `ClipboardTextTransform` 与 `URLCleanerEngine`），在 `.transform` 预览页或粘贴队列输出时即时计算（不落盘篡改原记录），写入剪贴板前必经 `ClipboardSecretScanner` 复检。
2. **零重复引擎**：所有变换、URL 净化、格式判定、秘密扫描、注解验证、重度脚本与 LLM 推理全部委托现有 `DevPilotCore` 类型。
3. **Swift 6 严格并发**：规则引擎为纯值类型（`Sendable` 枚举与结构体）+ 无状态静态评估器，不引入新的 `@MainActor` 全局单例或后台轮询定时器。
4. **UI 一致性**：设置界面嵌入 `ClipboardSettingsView` 或其二级 sheet，复用 `DevPilotAppearance.swift` 的 `DevPilotSettingsSection`、`DevPilotSettingsRow`、`DevPilotButtonStyle`、`DevPilotStatusBadge` 与主题令牌（遵循 `ui-design-system.md`），遵循 `ClipboardPanel` 的即时关闭与输入法 `hasMarkedText()` 守卫。

### 5.2 分阶段实施建议 `[推导估算]`

| 阶段 | 目标 | 改动面 | 预估工作量 |
| --- | --- | --- | --- |
| **Phase 1** | 最小可用增强：在 `ClipboardTextTransform` 新增 `.collapseBlankLines`；在 `URLCleanerEngine` 支持可选用户附加参数名单 | `ClipboardTextTransform.swift`、`URLCleanerEngine.swift`、单元测试 | `S` |
| **Phase 2** | 轻量声明式规则核心 `ClipboardAutomationRule.swift`（纯 Core + 单元/安全测试）+ `ClipboardAutomationPreferences`（fail-closed 64 KiB 存储）+ 接入 `ClipboardController.pollNow()` 的元数据/跳过通道 | `DevPilotCore` 1 个新文件 + `ClipboardController.swift` + `ClipboardPreferences.swift` | `M` |
| **Phase 3** | 手动/队列级转换配方 UI：在 `.transform` 页与粘贴队列支持选择已保存配方（2–6 步串联 + 实时预览 + 敏感复检），以及简洁的规则管理面板 | `ClipboardPanel.swift` + `ClipboardSettingsView.swift`（或 `ClipboardAutomationSettingsView.swift`） | `M` |
| **Phase 4（可选 `[待业务拍板]`）** | 若用户强烈需要调用 macOS Shortcuts：在 `WorkflowDocument` 或独立手动动作层接入有界、私有临时目录、显式授权的 `shortcuts run` 适配器 | `WorkflowScript` 同级模块 + 审批弹窗 | `M` |

### 5.3 最小 Schema 设计（Clean-Room，不依赖 SwiftData）

```swift
// 存储键：devpilot.clipboard.automation.v1（上限 64 KiB，版本封闭，损坏保留原字节）
public struct ClipboardAutomationCatalog: Codable, Equatable, Sendable {
  public static let currentVersion = 1
  public static let maxRules = 32
  public static let maxConditionsPerRule = 8
  public static let maxActionsPerRule = 6

  public let version: Int
  public var autoRulesEnabled: Bool          // 默认 false（显式开启）
  public var rules: [ClipboardAutomationRule]
}

public struct ClipboardAutomationRule: Identifiable, Codable, Equatable, Sendable {
  public let id: UUID
  public var name: String                    // 1...64 chars, 无控制字符
  public var enabled: Bool                   // 默认 false
  public var sortOrder: Int
  public var trigger: Trigger                // .onCaptureMetadata | .manualRecipe
  public var matchLogic: MatchLogic          // .all | .any
  public var conditions: [Condition]         // 空数组 = 仅手动配方可无条件显示；自动规则必须非空
  public var actions: [Action]               // 按 trigger 严格约束允许的动作集合
  public var notifyOnTrigger: Bool           // 仅允许泛型提示（规则名），禁止包含内容正文
}

public enum MatchLogic: String, Codable, Equatable, Sendable {
  case all, any
}

public enum Trigger: String, Codable, Equatable, Sendable {
  case onCaptureMetadata                     // 捕获后仅执行 skip/annotation/pin，不改原文、不写剪贴板
  case manualRecipe                          // 仅手动预览或粘贴队列输出时执行纯本地变换
}

public enum Condition: Codable, Equatable, Sendable {
  case formatTag(ClipboardFormatTag)         // 复用 ClipboardOrganizerEngine.detectFormatTag
  case entryKind(ClipboardEntryKind)         // .text | .image
  case sourceBundleIDs([String])             // 复用 ClipboardSettings.normalizedExclusions 规范化
  case containsText(String)                  // 复用 ClipboardCapturePolicy.matchesSearch（1...128 B）
  case textPrefix(String)                    // 1...64 B，替代高风险任意正则
  case textSuffix(String)                    // 1...64 B
}

public enum Action: Codable, Equatable, Sendable {
  // --- 仅 onCaptureMetadata 允许（零原文突变）---
  case skipCapture
  case assignGroup(String)                   // <= 64 chars，经 ClipboardAnnotation.validated 校验
  case addTags([String])                     // 合并去重，总 <= 16 个，单个 <= 32 chars
  case setFavorite
  case pin                                   // 受现有 50 条 pin 上限与容量限制约束

  // --- 仅 manualRecipe 允许（纯本地、<= 64 KiB、结果经 ClipboardSecretScanner 复检）---
  case textTransform(ClipboardTextTransform) // 直接复用 ClipboardTextTransform（含拟新增 .collapseBlankLines）
  case cleanURL(extraParams: [String])       // 直接复用 URLCleanerEngine（最多 32 个精确或前缀参数）
  case addPrefix(String)                     // <= 128 B，无 NUL
  case addSuffix(String)                     // <= 128 B，无 NUL
}
```

### 5.4 核心校验与不变量（实现时必须写入单元测试）

1. **Trigger–Action 类型隔离**：解码与保存时强制拒绝 `.onCaptureMetadata` 规则携带变换动作、或 `.manualRecipe` 规则携带 `skipCapture`/`assignGroup` 等自动元数据动作；自动规则的 `conditions` 不得为空（防止误伤全量复制）。
2. **固定预算与上限**：`maxRules = 32`、单规则最多 `8` 条件 / `6` 动作、序列化 ≤ `64 KiB`、单步与最终文本严格 ≤ `64 KiB` UTF-8、无 NUL 字符。
3. **敏感信息零泄漏**：
   - 自动通道在 `ClipboardCapturePolicy.permitsText` 与 `ClipboardSecretScanner` **之后**评估；
   - 手动配方在最终输出上强制复检 `ClipboardSecretScanner.shared.firstMatch(in:)`，命中则拒绝写入剪贴板且仅报规则 ID；
   - 任何规则的 `notifyOnTrigger` 文案均不含剪贴板原文、转换结果或内容哈希。
4. **不破坏既有存储**：规则只存储在独立的 `devpilot.clipboard.automation.v1` 键，损坏时 fail-closed 并保留原字节，绝不影响 `devpilot.clipboard.preferences.v1` 与 `history.sqlite3`（schema v1–v5）。
5. **非激活与 IME 安全**：规则管理与配方应用遵循 `ClipboardPanel` 的 `hasMarkedText()` 守卫、即时关闭及焦点归还契约；自动规则永不调用 `NSApp.activate` 或弹出模态窗口。
6. **业务待拍板事项 `[待业务拍板]`**：
   - 是否允许在自动规则中提供"按来源+格式弹出非激活横幅建议净化链接（但不自动改写剪贴板）"？
   - 是否需要在 `manualRecipe` 之外单独开放受审批的 macOS `shortcuts run` 手动动作，还是统一引导用户使用现有 `WorkflowScript`？
   - 是否在未来版本考虑为专业用户开放带超时与静态检查的受限正则匹配（当前建议默认不开放）？
