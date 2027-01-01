# PasteMemo-app vs MacDevPilot — 综合调研与缺口矩阵

> **Phase 1 汇总产物**（基于 Pattern `03 并行` + `09 蜂群` 1 轮交叉质疑收敛）  
> **合规模板**：严格 Clean-Room 调研。`PasteMemo-app` 采用 GPL-3.0 协议；所有结论仅提炼功能缺口、UX 流程、边界缺陷与安全教训，严禁复制或改写 GPL 源码。  
> **来源报告**：
> - Domain 1（UX / 富预览 / 效率）：[01-ux-preview-ergonomics.md](01-ux-preview-ergonomics.md)（板贴 `#6`、`#14`）
> - Domain 2（接力模式 / 批量粘贴）：[02-relay-batch-paste.md](02-relay-batch-paste.md)（板贴 `#7`、`#13`）
> - Domain 3（自动化规则 / Workflow 重叠）：[03-automation-rules.md](03-automation-rules.md)（板贴 `#9`、`#12`）
> - Domain 4（AI Agent MCP Bridge / 备份 / 隐私设置）：[04-mcp-backup-privacy.md](04-mcp-backup-privacy.md)（板贴 `#8`、`#11`）

---

## 1. 执行摘要

MacDevPilot 的剪贴板底层在**安全性、确定性与契约严谨度**上已显著优于 `PasteMemo-app`（30 条规则 `ClipboardSecretScanner` + EXP-03 语料门禁、离主线程图像规范化与 PNG 清洗、`animationBehavior == .none` 瞬时关闭、PID 定向 `postToPid` + Secure Input + `UCKeyTranslate`、`pendingPasteID` 无静默推进、50 条内存队列上限、SQLite v1–v5 strict fail-closed、`.dpclip` 加密备份、`Workflow*` 的 `posix_spawn` + 摘要确认）。

真正值得补齐的缺口集中在 **P0 安全/体验微补丁** 与 **P1 高复用效率层**，并且必须共用 5 个核心原语，避免重复造轮子：

1. **单槽内存撤销提示条（`UndoToast`）** — 统一服务删除撤销（5s）与队列移除/清空撤销（6s，建议统一为 5s `[待业务拍板]`），休眠/锁屏/退出即清空。
2. **共享应用选择器（`ApplicationPickerSheet`）** — 仅保存归一化 `Set<String>` bundle ID（懒加载 `NSWorkspace` 图标/名称），统一服务采集排除名单（取代当前纯文本 `TextField`）、未来自动化规则条件、以及未来 MCP 应用黑名单。
3. **统一转换/配方管线（`ClipboardTextTransform` + `URLCleanerEngine` + `manualRecipe`）** — 在现有单步引擎上补 `.collapseBlankLines` 与可选额外追踪参数，并包一层轻量 2–6 步纯内存配方，同时驱动 `⌘K` 命令面板、离线链接卡片与接力队列只读 `→ diff` 预览。
4. **面板内 `⌘K` 命令面板（非 `NSPopover`）** — 规避 `NSPopover` 关闭延迟与焦点撕裂，统一收口颜色格式复制、保存为文件、转换配方、队列导航与文本切分操作。
5. **本地 MCP Bridge 安全基座（Wave 2 / P2，默认关闭）** — 严格复用 MacDevPilot 既有 `ManagedSocket` / `ManagedSocketListener`（`0o700`/`0o600`、`getpeereid`、`LOCAL_PEERPID`、1 MiB 帧上限）与 `ClipboardSecretScanner` 出站重扫，拒绝 PasteMemo 的无 chmod socket、无界 NDJSON 缓冲与静默篡改用户配置行为。

---

## 2. 跨领域能力矩阵

| 领域 | 能力项 | 分类 | 预估工作量 | 来源 | 关键结论 / 约束 |
| :--- | :--- | :---: | :---: | :--- | :--- |
| D4 安全 | 补齐 Enpass bundle ID（`com.enpass.Enpass`、`in.sinew.Enpass-Desktop`）至 `defaultExcludedBundleIDs`（11 → 13） | `Gap-High` | `S` | `04` (`#8`) | 零风险、零 schema 变更 |
| D2 安全 | `ClipboardPasteDelivery.system.post` 采用 `CGEventSource(stateID: .privateState)` | `Gap-High` | `S` | `02` (`#7`) | 防止物理修饰键残留/串扰 |
| D3 转换 | `ClipboardTextTransform` 增加 `.collapseBlankLines` 与 `URLCleanerEngine` 可选额外追踪参数 | `Enhance` | `S` | `03` (`#9`) | 保留 64 KiB UTF-8 边界与 JSON token |
| D4 隐私 UI | 共享 `ApplicationPickerSheet`（运行中应用 + `.app` 浏览、图标/名称）替换 `ClipboardSettingsView.swift:777-847` 纯文本输入 | `Gap-High` | `S` | `04` (`#8`) / `#14` | 一处实现，复用给排除名单 / 规则 / MCP 黑名单 |
| D1 + D2 UX | 单槽内存 `UndoToast`（条目删除撤销 + 队列移除/清空撤销） | `Gap-High` | `S` | `01` (`#6`), `02` (`#7`) | 恢复前校验 `storageFault`/`isHistoryBusy`；休眠/退出清空 |
| D1 预览 | 纯 Swift 颜色色块 + 不篡改原条目的 `HEX / RGB / RGBA / HSL` 复制 | `Gap-High` | `S` | `01` (`#6`) | 零网络、零 schema 变更 |
| D1 预览 | 静态离线链接卡片（复用 `URLCleanerEngine` 展示净化预览与复制净化 URL） | `Enhance` | `S` | `01` (`#6`) | 严禁 WebKit 或远程抓取 favicon/OG |
| D1 交互 | 4 种 0-TCC 面板定位模式（`remembered` / `cursor` / `menuBarIcon` / `screenCenter`）+ 尺寸记忆 | `Gap-High` | `S–M` | `01` (`#6`) | 暂缓需 AX 权限的 `windowCenter` |
| D1 + D3 交互 | 面板内 `⌘K` 命令面板（叠加层，不用 `NSPopover`）+ 轻量 `manualRecipe`（2–6 步，复用现有引擎） | `Gap-High` | `M` | `01` (`#6`), `03` (`#9`) | 保持 `animationBehavior == .none` 与瞬时关闭 |
| D2 队列 | 队列 `skip` / `prev` / `jumpTo` 游标导航、反转/重排、纯内存文本切分（≤64 KiB、≤50 条、逐片敏感重扫）、来源徽标、只读 `→ diff` 预览 | `Enhance` | `M` | `02` (`#7`) | 清除 `pendingPasteID` 时显式提示“目标状态未确认” |
| D1 预览 | 纯 Swift 离主线程代码检测与高亮（64 KiB 上限，不引入 JSC） | `Gap-High` | `M` | `01` (`#6`) | 与 `ClipboardOrganizerEngine.detectFormatTag` 统一分类器 |
| D4 AI Bridge | 默认关闭的本地 MCP Bridge（读-only v1：5 工具收窄至只读文本/OCR、`mcpSourceAppBlocklist`、`ClipboardSecretScanner` 出站重扫、仅提供复制配置片段） | `Gap-High` (Wave 2) | `M` | `04` (`#8`) | 复用 `ManagedSocket*`；暂缓 `clipboard_set`、图片 base64 与 SQLite v6 |
| D2 UI | 紧凑浮动 Hero 队列卡片 + 可折叠抽屉（`DevPilotAppearance.swift`） | `Enhance` (Wave 2) | `M` | `02` (`#7`) | 需接入 `BreakOverlay`/停止确认仲裁器，避免与 `ClipboardHistoryPanel` 抢焦点 |
| D3 规则 | `onCaptureMetadata` 确定性元数据路由（`skipCapture` / `assignGroup` / `addTags` / `setFavorite`） | `Gap-Low` (Wave 2) | `M` | `03` (`#9`) | 严禁自动改写原始正文；`skipCapture` 必须在敏感扫描之后执行 |
| D4 备份 | `.dpclip` 导入/导出确定性进度条 + 可选本地定时**加密**备份（Keychain 托管密码） | `Gap-Low` (Wave 2) | `S–M` | `04` (`#8`) | 严禁明文备份与明文密码 |
| D1 视图 | 图片网格视图（`.gridThumbnail` 384–420px） | `Gap-Low` (Wave 2) | `M` | `01` (`#6`) | 需单独评估 +~24 MiB 缓存预算 `[推导估算]` |
| 全部 | **明确拒绝（Reject）项**：WebKit/远程链接抓取、遥测 `UsageTracker`、Paste-All 连发、粘贴后自动回车/提交（`Return`/`Space`）、`⌘⇧↩` 无确认即删、明文 `relay-queue.json` 持久化、WebDAV 明文同步与明文 `UserDefaults` 密码、静默篡改用户 Agent 配置与 `SKILL.md`、`DevDataImporter` `/bin/sh -c` 重启、静默自动改写历史正文、无缓存用户正则（ReDoS）、通知携带正文 80 字预览、`ShortcutRunner` 无界执行、文件/音视频捕获（超出现有采集边界）、SVG `data:image/` 渲染 | `Reject` | — | `01`–`04` | 违反 `clipboard.md` / `clipboard-library.md` / 0-TCC / Local-first 安全底线 |

> 注：`01` 确认 PasteMemo 的 `AIReadyPaste.swift` 为未引用死代码，`cmd.pasteAsFile` 仅存在于本地化文案；`04` 确认 PasteMemo 的 `KeychainHelper.swift` 为死代码，WebDAV 实际明文存储密码；`02` 发现 PasteMemo 的 `updateItem` 会遗留过期 `pasteboardSnapshot`、`moveItem` 会意外重置 `.current`。

---

## 3. Round 2 事实纠偏与交叉质疑收敛

1. **事实纠偏（`#14` 核实 `#9` vs `#8`）**：`03-automation-rules.md` 曾误称 `ClipboardSettingsView.swift:780-842` 已包含 `NSOpenPanel`。经直接核实源码，第 777–847 行当前仅为纯文本 `TextField`（`devpilot.clipboard.exclusionInput`）加 3 个硬编码名称。因此 **`ApplicationPickerSheet` 属于真实新增需求**。
2. **明确降级/推迟的三项高争议提案**：
   - **AX `windowCenter` 定位 & 全局 `DoubleTapDetector`（`#6`）**：四位研究员一致认为会破坏 MacDevPilot 的 **0-TCC 默认关闭**立场（`.flagsChanged` 全局监听在 macOS 14/15 易触发输入监控弹窗），**全部推迟/拒绝**。
   - **自动 `pin` 动作 & 智能分组 `preservesItems`（`#6`、`#9`）**：均会与 `clipboard.md:27` 的 **50 条固定上限 / 64 MiB 固定图片上限**竞争并导致用户手动固定失败；v1 明确**剔除自动 `pin`**，智能分组也不新增第二套保留保护盾。
   - **`⌘⇧↩` 粘贴即删、`⇧↩` 粘贴+换行、及 opt-in `Tab` 粘贴后按键（`#6`、`#7`）**：由于 `postToPid` 无消费回执（`clipboard-library.md:10`），立即删除有丢数据风险，尾随换行/回车在终端等同自动提交。**v1 全部 Reject**（若未来确需“粘贴并前进/提交”，须走独立确认流）。
3. **Top 3 架构权衡（Tradeoffs）**：
   - **Tradeoff A（功能完整性 vs 零 TCC 与极简安全面）**：放弃 `windowCenter`、双击修饰键、Paste-All、自动回车提交与静默写回，换取零新增系统权限与零误提交风险。
   - **Tradeoff B（自动化灵活性 vs 不重复造轮子与 SQLite v5 稳定）**：不新建第二套正则/脚本引擎，不改动 SQLite schema 到 v6；仅用轻量 `manualRecipe` + 既有 `ClipboardTextTransform`/`URLCleanerEngine`，MCP v1 保持只读文本/OCR、不存未受信 `clientInfo.name` 列。
   - **Tradeoff C（AI Agent 生态 vs 数据出站最小化）**：MCP Bridge（Wave 2）虽属高价值差异化能力，但 `LOCAL_PEERPID` 仅验证进程身份而非防御提示词注入，因此必须**默认关闭 + `mcpSourceAppBlocklist` + `ClipboardSecretScanner` 全字段出站重扫 + 仅复制配置片段**四件套同时上线。

---

## 4. 建议分期路线图与 Trellis 子任务拆分（待规划模型拍板）

### Wave 1 — P0 安全加固与高回报体验补齐（推荐立刻进入 `prd.md` / `design.md` / `implement.md`）
- **子任务 A (`core-hardening`)**：
  - `defaultExcludedBundleIDs` 补齐 Enpass（11 → 13）
  - `ClipboardPasteDelivery.system.post` 改用 `CGEventSource(stateID: .privateState)`
  - `ClipboardTextTransform` 新增 `.collapseBlankLines`，`URLCleanerEngine` 支持可选额外追踪参数
  - 统一 `ClipboardSecretScanner` 出站/切片辅助接口（复用至队列切片与配方输出）
- **子任务 B (`ux-primitives-and-previews`)**：
  - `DevPilotAppearance.swift` / 共享组件新增 `ApplicationPickerSheet`（替换 `ClipboardSettingsView` 纯文本排除输入）与单槽内存 `UndoToast`
  - 接入删除撤销（5s）与队列移除/清空撤销（5s）
  - 纯 Swift 颜色色块 + 多格式非破坏复制（HEX/RGB/RGBA/HSL）
  - 静态离线链接卡片（复用 `URLCleanerEngine`）
  - 4 种 0-TCC 面板定位模式 + 尺寸记忆
- **子任务 C (`palette-recipes-and-queue`)**：
  - 面板内 `⌘K` 命令面板（叠加层，非 `NSPopover`）
  - 轻量 `manualRecipe`（2–6 步，存独立 prefs 或先内存+持久化方案，fail-closed）
  - 接力队列 `skip` / `prev` / `jumpTo`、反转/重排、纯内存文本切分（≤64 KiB、≤50 条、逐片敏感重扫）、来源徽标、只读 `→ diff` 预览（复用 `manualRecipe`）

### Wave 2 — P1/P2 独立演进（建议作为后续独立子任务规划）
- **子任务 D (`code-preview`)**：统一 `ClipboardOrganizerEngine.detectFormatTag` 与纯 Swift 离主线程代码检测/高亮（64 KiB 上限）
- **子任务 E (`mcp-bridge`)**：单独补 `.trellis/spec/mac-devpilot/native/mcp-bridge.md` 后实现默认关闭的只读本地 MCP Bridge（`ManagedSocket*` + 5 工具收窄 + 出站扫描 + 应用黑名单 + 复制配置片段）
- **子任务 F (`relay-hero-and-backup-ux`)**：紧凑浮动 Hero 队列卡片（接仲裁器）、`.dpclip` 进度条、`onCaptureMetadata`（无自动 `pin`）与可选本地定时加密备份
- **待业务拍板 (`[待业务拍板]`)**：
  1. 是否本次一并交付 Wave 1 的全部 3 个子任务（A + B + C），还是先从 A + B 起步？
  2. `UndoToast` 超时统一为 `5s` 还是 `6s`？
  3. 本次是否把 Wave 2 的 **纯 Swift 代码高亮** 或 **默认关闭的只读 MCP Bridge** 纳入规划范围？

---

## 5. 验证与证据说明
- **本阶段性质**：只读调研 + Swarm 交叉评审（未修改任何业务代码与 `PasteMemo-app` 源码，未运行 `task.py start`）。
- **已产出的 4 份带 `file:line` 引用的专题报告**：`01-ux-preview-ergonomics.md` (31 KB)、`02-relay-batch-paste.md` (40 KB)、`03-automation-rules.md` (38 KB)、`04-mcp-backup-privacy.md` (42 KB)。
- **下一阶段门禁**：移交规划模型锁定 `prd.md`、`design.md`、`implement.md`（及 JSONL 上下文），随后由独立实现 Worker + Core 测试验证器 + `ui-design-system.md` UI 审计器执行并验收。
