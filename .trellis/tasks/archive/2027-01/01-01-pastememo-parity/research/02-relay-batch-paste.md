# Domain 2 调研：接力模式 / 批量连续粘贴队列（PasteMemo-app vs MacDevPilot）

> **调研边界声明（Clean-Room）**
> - **参考仓库**：`PasteMemo-app`（GPL-3.0，只读）。本报告仅提取功能差异、交互流、边界条件与设计教训，**不复制、不改写任何 GPL 源码**。
> - **目标仓库**：`oh-my-tools-oss/apps/mac-devpilot`（只读审计）。
> - **零凭据边界**：未读取任何 `.env`、钥匙串、真实剪贴板或用户历史数据库。
> - **量化标注规范**：所有数值均标注 `[实测基线]`（源码常量/规范明确值）、`[推导估算]`（工程工作量/风险推演）或 `[待业务拍板]`（产品取舍阈值）。

---

## 1. 执行摘要（Top 5 高 ROI 差距与安全红线）

MacDevPilot **并非没有连续粘贴队列**，而是已经实现了一套安全基线极高的**显式单步队列**（`pasteQueue` / `pendingPasteID` / `ClipboardPasteDelivery`，位于 `ClipboardController.swift:36-39, 1431-1580` 与 `ClipboardPanel.swift:2328-2446`）。相比之下，PasteMemo-app 的 Relay 模式围绕“高频连续表单填充 / 批量处理”打磨了更轻量的操作体验，但在安全性、隐私边界和粘贴语义上存在多项**与 MacDevPilot 契约正面冲突**的设计。

### Top 5 高 ROI 可借鉴差距（Enhance / Gap-High）

1. **轻量浮动进度卡 + 可折叠队列抽屉（Gap-High，工作量 M，需重构以符合 `DevPilotAppearance`）**
   - 现状：MacDevPilot 的连续粘贴队列嵌入在 `1100×740` 的 `ClipboardHistoryPanel` 二级页面中，每次操作需呼出大窗并切入 `.queue` 页（`ClipboardPanel.swift:250, 739-741, 2261-2394`）。
   - 借鉴点：PasteMemo 将接力界面分层为 L1（当前条 + 进度色块 + 上一条/跳过/确认）与 L2（按需展开的队列抽屉），大幅降低连续填表时的视觉遮挡与往返心智成本（`docs/superpowers/specs/2026-04-19-relay-window-hero-redesign-design.md:25-68`）。MacDevPilot 应做**显式确认驱动的迷你浮窗模式**，保留 `pendingPasteID` 强确认门禁与 `DevPilotAppearance.swift` 原语。
2. **队列导航与管理原语补齐：回退 / 跳过 / 跳转 / 拖拽重排 / 反转 / 单条文本拆分（Gap-High，工作量 M）**
   - 现状：MacDevPilot 仅支持入队（`enqueuePaste`）、队首发送、确认移除、单条删除、清空（`ClipboardController.swift:1497-1523`），不支持 `skip`、`prev`、`jumpTo`、重排、反转，也不支持把多行/逗号文本拆分成多条队列项。
   - 借鉴点：在**不破坏 `pendingPasteID` 状态机**的前提下，补齐指针/游标或安全重排操作与纯本地 `splitItem`（强约束 ≤ 64 KiB、≤ 50 条上限、凭据复检、保留原始历史记录不变）。
3. **来源 App 徽标与逐条转换 diff 预览（Enhance，工作量 S）**
   - 现状：队列行仅显示类型图标 + 标题（`ClipboardPanel.swift:2414-2446`）；文本转换仅在单条 `.transform` 页提供（`ClipboardPanel.swift:2448-2535`）。
   - 借鉴点：在队列行展示已有的 `sourceBundleID` 图标，并允许为用户**显式选定**的本地 `ClipboardTextTransform` / `URLCleanerEngine` 在队列中渲染只读 `→ 预览` 行，不修改原始历史记录。
4. **队列项“回流/撤销删除”与非阻塞反馈（Enhance，工作量 S）**
   - 现状：从队列移除直接丢弃引用（`removePaste`，`ClipboardController.swift:1513-1516`）；因为 MacDevPilot 队列本身只保存历史 UUID 引用而不暂停主采集，条目不会丢，但误点移除/清空缺少轻量撤销。
   - 借鉴点：仅需在内存保留一个短时撤销快照（如 6 秒 `[待业务拍板]`），允许一键把刚移除的 UUID+hash 放回原位置（重新校验 `isAvailable`）。
5. **独立接力快捷键与可选纯文本覆盖开关（Enhance，工作量 S）**
   - 现状：MacDevPilot 已提供 `⌥⌘A/Q/V/C`（`ClipboardPanel.swift:877-880`），但需面板获焦才能生效，且队列仅支持按原始形态恢复，没有“本轮队列强制纯文本”开关。
   - 借鉴点：增加可选“队列纯文本/OCR 输出”切换（显式标示对图片项仅使用已有 `ocrText` 或跳过）；全局快捷键若要开放，需走共享 Carbon 独占注册表并坚持默认关闭或用户显式录制。

### 不可妥协的安全红线（必须 `Reject` 或强门禁）

- **自动连续连发（Paste All / Burst Loop）**：**`Reject`**。无消费回执的前提下连续 `post` ⌘V 会把敏感/错误内容灌入切错的输入框，直接违反 `clipboard-library.md:9-12`。
- **无条件自动推进（发送即 `advance()`）**：**`Reject`**。PasteMemo 在投递前就将当前条标记 `.done` 并推进下标（`RelayManager.swift:469`），MacDevPilot 必须保留 `pendingPasteID` 直到用户显式确认/移除/手动复制（`ClipboardController.swift:1575-1577`）。
- **无 PID 约束的 `.cghidEventTap` 注入与缺失 Secure Input / 辅助功能校验**：**`Reject`**。MacDevPilot 必须保持 `frontmostApplication == target`、`!IsSecureEventInputEnabled()`、`CGPreflightPostEventAccess()`、`UCKeyTranslate` 布局解析、`postToPid(target.processIdentifier)` 与关闭面板后二次校验（`ClipboardController.swift:1436-1488, 1564-1573`）。
- **跨重启明文持久化队列（含原始图片与 `pasteboardSnapshot`）**：**`Reject`**。PasteMemo 将含原图与快照的 JSON 明文落盘且默认权限（`RelayQueuePersistence.swift:38-55`），违反 MacDevPilot 的内存队列上限、休眠/会话丢失清空规则（`clipboard-library.md:10`）与 `0600`/加密持久化基线。
- **静默接管系统剪贴板并自动抓新复制入队 / 暂停主历史采集**：**默认 `Reject`（仅可探讨严格受限的显式 Opt-In 会话开关）**，详见第 3.6 节。

---

## 2. 功能逐项对比矩阵

分类定义：`Parity`（能力对等或 MacDevPilot 更优）｜`Enhance`（已有基础，值得增强）｜`Gap-High`（高价值缺失）｜`Gap-Low`（低优先/锦上添花）｜`Reject`（违反 MacDevPilot 契约，拒绝引入）。

工作量定义（`[推导估算]`）：`S`（≤ 1 天，局部改动）｜`M`（2–4 天，涉及状态机或独立浮窗）｜`L`（≥ 5 天，跨层架构改造）。

| # | 功能 / 行为 | PasteMemo-app (`file:line`) | MacDevPilot (`file:line`) | 分类 | 工作量 | 判定依据与关键差异 |
| --- | --- | --- | --- | --- | --- | --- |
| 1 | 队列容量上限 | `MAX_QUEUE_SIZE = 500`（`Sources/Relay/RelayManager.swift:10`）；单条文本上限 2 MiB（`Sources/Relay/RelayItem.swift:114`） `[实测基线]` | 内存上限 50 条唯一 UUID + `contentHashHex`（`ClipboardController.swift:1497-1506`）；单条文本上限 64 KiB（`ClipboardCapturePolicy.swift:10`） `[实测基线]` | Parity | — | MacDevPilot 容量更克制、安全边界更严；是否放宽至 100 `[待业务拍板]` 需配合内存与 UX 评估，但单条 64 KiB 不得放开。 |
| 2 | 队列条目状态机 | 4 态：`.pending` / `.current` / `.done` / `.skipped`（`Sources/Relay/RelayItem.swift:24-26`） `[实测基线]` | 隐式 2 态：队列首项 + 可选 `pendingPasteID`（`ClipboardController.swift:36-37, 1508-1511`） `[实测基线]` | Enhance | M | 显式区分 `skipped` 与 `done` 有助于支持 `prev` / 进度色块；但 `current` 必须在投递后保持 `pendingConfirmation`，禁止自动推进。 |
| 3 | 投递语义与消费确认 | 先 `advance()` 标 `.done`，再写剪贴板并发 ⌘V（`Sources/Relay/RelayManager.swift:469, 479-498`） `[实测基线]` | 先校验→写板→关窗→二次校验→`postToPid`→置 `pendingPasteID`，确认仅移除当前项、不自动预载下一条（`ClipboardController.swift:1508-1511, 1538-1579`） `[实测基线]` | Parity | — | **MacDevPilot 契约严格更优**。PasteMemo 存在“投递失败仍标记已完成”的竞态缺陷。 |
| 4 | 粘贴目标与系统安全校验 | 直接向 `.cghidEventTap` 发 ⌘V 四连事件，带 `DEVICE_LCMD_FLAG` 与 `.privateState`，无 Secure Input / Accessibility 预检、无 PID 锁定（`Sources/Relay/RelayPaster.swift:92-119`） `[实测基线]` | 强校验外部前台 PID、`!IsSecureEventInputEnabled()`、`CGPreflightPostEventAccess()`、`UCKeyTranslate` 动态键位、`postToPid` 及关窗后 `changeCount` 复核（`ClipboardController.swift:1436-1488, 1564-1573`） `[实测基线]` | Parity | — | **MacDevPilot 安全基线严格更优**；仅可评估在 `.privateState` 事件源上吸收“避免并入物理修饰键”的经验（见第 3.3 节），绝不退回 `.cghidEventTap`。 |
| 5 | 键盘布局解析 | 依赖外部 `KeyboardLayout.virtualKeyForV()`，使用 `.privateState`（`Sources/Relay/RelayPaster.swift:96-98`） `[实测基线]` | 使用 `TISCopyCurrentKeyboardLayoutInputSource` + `UCKeyTranslate` 在 `cmdKey >> 8` 修饰态下扫描 0..127 键码（`ClipboardController.swift:1436-1458`） `[实测基线]` | Parity | — | MacDevPilot 已原生兼容 Dvorak-QWERTY 等 Command 修饰布局差异。 |
| 6 | 浮窗形态：Hero 卡片 + 可折叠抽屉 | 默认紧凑态 320–800px 宽、`MAX_HEIGHT = 500`、非激活浮窗、左右边缘拖拽缩放、L1/L2/L3 分层（`Sources/Views/Relay/RelayFloatingWindowController.swift:4-10, 44-58, 192-330`；`Sources/Views/Relay/RelayHeroCard.swift:18-376`；`Sources/Views/Relay/RelayQueueView.swift:11-70`） `[实测基线]` | 仅内嵌在 `1100×740` 主面板的 `.queue` 子页，面板失焦/切换即销毁（`ClipboardPanel.swift:226-237, 250, 2261-2394`） `[实测基线]` | Gap-High | M | 这是两款产品在连续填表体验上**最大的直观差距**。需按 `DevPilotAppearance.swift` 重写轻量浮窗，并维持休眠/锁屏/退出自动关闭与清空。 |
| 7 | 进度可视化 | 分段色块进度条（done/current/skipped/pending）+ 等宽计数 `n/N` + hover 提示（`Sources/Views/Relay/RelayHeroCard.swift:36-38, 193-219`） `[实测基线]` | 仅在操作菜单文案与行序号显示数量与“下一条/待确认”（`ClipboardPanel.swift:2213, 2416-2430`） `[实测基线]` | Enhance | S | 在浮窗和 `.queue` 页顶部增加轻量分段进度条，直观区分待处理、待确认、已完成、已跳过。 |
| 8 | 跳过 / 回退 / 跳转任意条 | `skip()`、`rollback()`、`jumpTo(index:)`（前进跨项标 skipped，后退标 pending）（`Sources/Relay/RelayManager.swift:109-145`） `[实测基线]` | 无（只能移除队首或单条删除，`ClipboardController.swift:1513-1516`） `[实测基线]` | Gap-High | S | 连续填表高频动作；有 `pendingPasteID` 时必须先明确“放弃待确认并跳过/回退”，不得隐式丢失或自动预载下一条。 |
| 9 | 拖拽重排 & 反转队列 | `RelayDropDelegate` 拖拽重排（`Sources/Views/Relay/RelayQueueView.swift:74-93`；`RelayManager.swift:192-201`）与 `reverseItems()`（`RelayManager.swift:185-190`） `[实测基线]` | 无（仅按入队顺序 FIFO，`ClipboardController.swift:1504`） `[实测基线]` | Gap-Low | S | 实用但非阻塞；重排若涉及 `pendingPasteID` 所在队首，应禁止移走待确认项或先要求解除待确认状态。 |
| 10 | 单条文本拆分入队 | `RelaySplitter` 支持 `\n` / `,` / `、` / 自定义分隔符 + 独立预览弹窗（`Sources/Relay/RelaySplitter.swift:3-41`；`Sources/Views/Relay/SplitWindowController.swift:12-200`；`RelayManager.swift:203-219`） `[实测基线]` | 无 `[实测基线]` | Gap-High | M | 高价值场景（批量复制的 ID/邮箱/字段按换行或逗号拆成多条依次粘贴）。须做**纯内存衍生项** + ≤ 50 条上限 + 凭据复检，不篡改原始历史。 |
| 11 | 粘贴后自动补键（Tab/Enter/Space/方向键） | `RelayPostPasteKey` 7 种补键，在 ⌘V 休眠 100ms（burst 20ms）后再次向 `.cghidEventTap` 注入按键（`Sources/Relay/RelayPostPasteKey.swift:4-32`；`Sources/Relay/RelayPaster.swift:25-27, 121-133`） `[实测基线]` | 无 `[实测基线]` | Reject（默认）/ 审慎评估 Opt-In | M | 在无消费回执的前提下自动补发 Enter 可能误提交表单/发送消息/执行命令，与显式契约高风险冲突；详见第 3.3 节。 |
| 12 | 一键全部粘贴（Paste All / Burst） | `pasteAll()` 以 20ms/20ms/30ms 循环连发整队（`Sources/Relay/RelayManager.swift:429-464`；`Sources/Relay/RelayPaster.swift:7-8`） `[实测基线]` | 无 `[实测基线]` | Reject | — | 彻底绕过“无消费回执必须逐条确认”的安全基线；一次失焦/切窗会导致大批量误粘或数据泄露。 |
| 13 | 队列循环模式（Loop） | `loopEnabled` 开启后队尾耗尽自动重置全部为 `.pending` 并回到第 0 项（`Sources/Relay/RelayManager.swift:24-27, 507-524`） `[实测基线]` | 无 `[实测基线]` | Gap-Low（仅 Opt-In） | S | 仅适合重复填固定模板；必须默认为关，且每轮重置后仍需逐条显式确认投递，不得自动粘贴。 |
| 14 | 删除回流与 6s 撤销 Toast | 接力期间主监听暂停，删除项通过 `RelayRecirculation` 写回历史数据库并弹 6s 撤销 Toast（`Sources/Relay/RelayRecirculation.swift:12-72`；`Sources/Relay/RelayManager.swift:158-165, 528-555`；`Sources/Views/Relay/RelayUndoToast.swift:5-39`） `[实测基线]` | 移除仅删除内存 UUID 引用，不影响历史库（`ClipboardController.swift:1513-1516`）；无撤销 Toast `[实测基线]` | Enhance | S | MacDevPilot 无需写回历史（原记录本就在库中），但补充短时内存撤销（移除单条/清空队列）性价比很高。 |
| 15 | 队列内联编辑 | `RelayEditPanel` 浮窗编辑文本，调用 `updateItem(at:content:)`（`Sources/Views/Relay/RelayEditPanel.swift:4-119`；`RelayManager.swift:180-183`） `[实测基线]` | 无（历史原文不可就地修改；仅 `.transform` 页生成只读预览，`ClipboardPanel.swift:2448-2535`） `[实测基线]` | Gap-Low | S | 注意 PasteMemo 的**真实缺陷**：`updateItem` 未清除旧 `pasteboardSnapshot`，编辑后非纯文本模式仍会粘出旧快照。MacDevPilot 若支持，须以内存临时覆盖串实现并过 `ClipboardSecretScanner`。 |
| 16 | 自动捕获新复制入队 | `RelayClipboardMonitor` 每 500ms 轮询系统剪贴板、暂停主监听、跳过自身标记和 `pastememo` 来源、按 `relayAllowRepeatCopy` 去重（`Sources/Relay/RelayClipboardMonitor.swift:3-72`；`RelayManager.swift:290-291, 366-373`） `[实测基线]` | 仅允许从历史面板显式入队 `enqueuePaste(_:)`（`ClipboardController.swift:1497-1506`）；主监听独立运行 `[实测基线]` | Reject（默认）/ 仅严格 Opt-In | M | 自动抓新复制入队容易混入密码/并发复制项，且 PasteMemo 的图片去重键（`count` + 前 32 字节 `hashValue`）易碰撞；详见第 3.6 节。 |
| 17 | 规则转换与逐条 diff 预览 | `RelayRuleResolver` 绑定单条 `AutomationRule`，匹配 `contentType` 与 `sourceAppBundleID`，L1/L2 可预览 `→ 转换后`（64 KiB 上限）（`Sources/Relay/RelayRuleResolver.swift:10-37`；`Sources/Views/Relay/RelayHeroCard.swift:173-189`；`Sources/Views/Relay/RelayRow.swift:14-42`） `[实测基线]` | 仅支持单条 `.transform` 页（11 种 `ClipboardTextTransform` + `URLCleanerEngine`），含 64 KiB、NUL 与解码凭据拦截（`ClipboardTextTransform.swift:4-109`；`ClipboardPanel.swift:2448-2535`） `[实测基线]` | Enhance | S | 可在队列上**复用**现有纯函数 `ClipboardTextTransform` / `URLCleanerEngine` 做非破坏性只读预览与显式投递，避免重复造规则引擎（具体规则重叠由 Domain 3 详述）。 |
| 18 | 跨重启队列持久化 | 退出时明文写 `Application Support/PasteMemo/relay-queue.json`（含 `imageData` 与 `pasteboardSnapshot`），损坏即删（`Sources/Relay/RelayQueuePersistence.swift:28-71`；`RelayManager.swift:329-346`） `[实测基线]` | 纯内存队列；休眠、熄屏、会话退出、应用关闭均自动清空（`ClipboardController.swift:180, 1148-1161`；`clipboard-library.md:10`） `[实测基线]` | Reject | — | 违反 `clipboard-library.md:10` 的安全边界，且带来未加密原图/快照落盘与 stale UUID 恢复风险。 |
| 19 | 纯文本粘贴覆盖开关 | `pasteAsPlainText`（`UserDefaults`）强制走纯字符串粘贴路径，跳过富文本快照（`Sources/Relay/RelayManager.swift:20-23, 478-479`；`Sources/Views/Relay/RelaySettingsPopover.swift:19-28`） `[实测基线]` | MacDevPilot 默认就只以 `public.utf8-plain-text` / `.string` 或 `public.png` 恢复（`ClipboardPasteboard.swift:123-143`）；`⇧⌘V` 粘贴纯文本/OCR 文本（`ClipboardPanel.swift:883`） `[实测基线]` | Parity / Enhance | S | MacDevPilot 已天然“去富文本化”；仅对图片项是否“以 OCR 文本出队”提供可选队列级切换即可。 |
| 20 | 富文本快照与文件项（RTFD/HTML/File URL） | `pasteboardSnapshot` 二进制 plist 原样回放，并支持 `.file`（`NSFilenamesPboardType` + 可选内联图片）（`Sources/Relay/RelayItem.swift:12, 89-105`；`Sources/Relay/RelayPaster.swift:50-90`） `[实测基线]` | 采集策略显式拒绝 `public.file-url`、promised file、RTFD、PDF（`ClipboardCapturePolicy.swift:31-38`） `[实测基线]` | Reject | — | 符合 MacDevPilot 最小暴露与路径/二进制攻击面收敛原则。 |
| 21 | 队列全局快捷键 | Carbon 注册 4 个热键（ signature `"RLAY"`）：`⌃V` 粘贴、`⌃→` 跳过、`⌃←` 上一条、`⌥⌃V` 全部粘贴（`Sources/Relay/RelayHotkeyHandler.swift:4-7, 22-48`） `[实测基线]` | 仅在面板获焦时响应 `⌥⌘A/Q/V/C`（`ClipboardPanel.swift:161, 877-880`） `[实测基线]` | Enhance | M | `⌃V` / `⌃←` / `⌃→` 在终端（Emacs 键位/Vim/Spaces 切换）冲突严重；若新增全局快捷键，必须走 MacDevPilot 共享 Carbon 独占注册表，默认不绑定，由用户显式录制。 |
| 22 | 完成/粘贴音效 & 首次激活弹窗 | `SoundManager.playPaste()` / `playRelayComplete()` 可选音效（`RelayManager.swift:499, 508`；`RelaySettingsPopover.swift:74-92`）；首次激活弹 `NSAlert` 并临时切 `.regular` policy（`RelayManager.swift:223-249`） `[实测基线]` | 无音效，使用 VoiceOver `NSAccessibility.post` 播报（`ClipboardPanel.swift:617-621, 789-795`） `[实测基线]` | Gap-Low | S | 音效默认关、轻量可选；**Reject** 临时切换 `NSApp.setActivationPolicy(.regular)` 的弹窗方案（破坏焦点与菜单栏常驻体验）。 |
| 23 | 休眠/锁屏/退出自动清理与防自写 | 仅 `isPasteMemoWrite` 标记 + `lastChangeCount` 跳过（`RelayClipboardMonitor.swift:44-47`）；未见休眠清空队列逻辑 `[实测基线]` | `restoreMarkerType` + `.currentHostOnly` + 精确 `changeCount` 校验；休眠/熄屏/失活/关闭全清空队列，并支持可选系统剪贴板定时/休眠清理（`ClipboardPasteboard.swift:59, 123-143`；`ClipboardController.swift:1076-1085, 1148-1161`；`ClipboardPreferences.swift:32-43`） `[实测基线]` | Parity | — | **MacDevPilot 严格更优**。 |
| 24 | 并发串行化 & 异步原图解析防竞态 | `currentPasteTask` 链式 `await previous?.value` 串行化多次快速热键（`Sources/Relay/RelayManager.swift:259-260, 412-422`） `[实测基线]` | `queuedImageTask` + 挂起后复核取消、面板身份、队列首项、`pendingPasteID`、`contentHashHex` 与过期时间（`ClipboardPanel.swift:750-779`；`ClipboardController.swift:479-486, 1542-1573`） `[实测基线]` | Parity | — | 两者都识别到了并发投递竞态，但 MacDevPilot 对取消、过期和哈希变更的闭环校验更完备。 |

> **关键发现（PasteMemo 源码级边界教训）**：
> 1. `RelayManager.updateItem(at:content:)`（`Sources/Relay/RelayManager.swift:180-183`）只覆盖文本字段而未作废旧的 `pasteboardSnapshot`，导致非纯文本路径会粘贴编辑前的内容。
> 2. `RelayClipboardMonitor.dedupKey(for:)`（`Sources/Relay/RelayClipboardMonitor.swift:67-72`）对图片仅用字节数 + 前 32 字节 `hashValue`，同格式同尺寸截图可能被误判重复。
> 3. `RelayManager.moveItem(from:to:)`（`Sources/Relay/RelayManager.swift:192-201`）重排后无条件将 `.current` 移向首个非完成/非跳过项，易打断用户原本关注的当前项。

---

## 3. 安全与契约交互深度分析

本节逐一审查题述 9 项 Relay 增强点与 MacDevPilot 既有契约（`clipboard-library.md`、`clipboard.md`、显式粘贴、Secure Input、PID、Accessibility、隐私与 Swift 6 并发边界）的冲突点与门禁要求。

### 3.1 文本拆分（Text Splitting）
- **交互风险**：
  1. 原始历史不可篡改：拆分结果不应写入 `history.sqlite3` 或覆盖源 `ClipboardEntry`。
  2. 拆分爆炸与内存边界：PasteMemo 允许 500 条 × 2 MiB，MacDevPilot 内存上限是 50 条（`ClipboardController.swift:1499`）、文本上限 64 KiB（`ClipboardCapturePolicy.swift:10`）。
  3. 凭据切片与重组绕过：原文可能已在收录时通过检查，但拆分后某一片段（或去除前后空白后的片段）可能变成符合 `ClipboardSecretScanner` 的凭据。
  4. 含 NUL 字节 / 空行 / 超长定制分隔符可能导致异常或性能抖动。
- **准入结论**：**`Gap-High`（允许，须强约束）**
  - 仅作为**队列内内存衍生项**（引用 `sourceEntryID` + `sourceContentHashHex` + 分片索引/内存文本，上限 ≤ 64 KiB）。
  - 拆分总条数计入队列上限（默认 50 条 `[实测基线]`），超出时**显式截断拒绝或提示**，绝不静默丢弃。
  - 每个分片入队前强制过 `ClipboardSecretScanner.shared.firstMatch(in:)`，且拒绝空串与 NUL。
  - 当源 `ClipboardEntry` 过期/被删/哈希变化时，`reconcilePasteQueue()` 同步清理其所有衍生分片。
  - 使用纯字符串 `components(separatedBy:)`（禁用用户任意正则，规避 ReDoS）。

### 3.2 浮动 Hero 卡片 + 可折叠抽屉（Floating Hero Card + Drawer）
- **交互风险**：
  1. **焦点窃取与 PID 目标丢失**：PasteMemo 的 `RelayFloatingWindowController` 使用 `.nonactivatingPanel` + `.canJoinAllSpaces`（`RelayFloatingWindowController.swift:44-58`）。若用户点击浮窗按钮（跳过/确认/展开），必须确保 `PanelFocusTarget` **不把 MacDevPilot 自己误捕获为下一次粘贴目标 PID**（`ClipboardController.swift:1463-1465` 明确禁止向自身 PID 发送 ⌘V）。
  2. **无感退场与隐私暴露**：在 `willSleep` / `screensDidSleep` / `sessionDidResignActive` / 应用退出时，浮窗必须立即关闭并随 `clearPasteQueue()` 销毁展示数据（`ClipboardController.swift:1148-1161`），避免锁屏前或切出后残留敏感预览。
  3. **多窗口/确认仲裁**：若开启了 Smart Break 遮罩、服务/端口停止确认或主剪贴板面板（`clipboard.md:107`），迷你浮窗须配合退避或隐藏。
  4. **视觉与性能规范**：必须复用 `DevPilotAppearance.swift` 的 `DevPilotPalette`（line 105）、`DevPilotKeycap`（line 307）、`DevPilotButtonStyle`（line 321）、`DevPilotTypography`（line 349），遵守 `animationBehavior = .none`（至少对 show/hide 切换，抽屉内部动画避免阻塞主线程），并避免在浮窗内执行同步原图解码。
  5. **默认关闭 `NSApp.setActivationPolicy` 切换**：不得仿照 PasteMemo 临时变为 `.regular` app。
- **准入结论**：**`Gap-High`（允许，须显式从菜单/快捷键/队列页弹出）**
  - 浮窗仅在 `pasteQueue` 非空且用户显式“浮动置顶队列”时开启；关闭浮窗不清空队列，但会恢复主面板入口。
  - 粘贴按钮必须绑定**外部前台应用**快照，每次投递前重新读取 `NSWorkspace.shared.frontmostApplication` 并执行完整 `pasteDelivery.validate(target)`；若当前前台不是有效外部应用或处于 Secure Input，按钮降级为“仅复制到剪贴板”。

### 3.3 粘贴后自动补键（Post-Paste Key: Tab / Enter / Space / Arrows / None）
- **交互风险**：
  1. **最高风险：无消费回执 + 盲发 Enter/Space**。macOS 的 `postToPid` 仅代表事件入队，无法确认目标 App 已消费 ⌘V。在延迟 100ms（或 PasteMemo burst 的 20ms）后补发 `Return`，若目标 App 卡顿/弹窗/焦点已漂移，极易引发**错误提交表单、发出未完成消息、终端误执行命令**。
  2. **Secure Input 与 Accessibility 权限放大**：每次补键都是一次新的合成按键注入。若在 ⌘V 和补键之间的 `sleep` 窗口内用户切入密码框（`IsSecureEventInputEnabled()` 变 `true`）或切走焦点，无二次校验会直接击中敏感输入。
  3. **物理修饰键串扰**：PasteMemo 确实发现了一个真实工程教训——用 `Ctrl+V` 触发接力时用户物理按住 `Ctrl`，默认 `CGEventSource(stateID: nil)` 可能继承物理修饰位，导致 `⌘V` 变成 `Ctrl+⌘V` 或方向键变成 `Ctrl+Arrow`（`RelayPaster.swift:93-95, 123-128`）。注意：MacDevPilot 目前 `ClipboardPasteDelivery.system.post` 使用 `CGEvent(keyboardEventSource: nil, ...)`（`ClipboardController.swift:1479-1480`），在未来支持用户录制含 `Ctrl`/`Opt` 的热键时，改用 `CGEventSource(stateID: .privateState)` 并显式设置 `flags` 是一项值得吸收的**纯安全加固**。
  4. **PID 投递限制**：部分 Electron/远程桌面应用对 `postToPid` 接收 `Tab`/`Return` 的行为与 ⌘V 不一致，但绝不能为了兼容远程桌面而退回到全局 `.cghidEventTap`。
- **准入结论**：
  - **自动补发 `Return` / `Space`**：**`Reject`**（误提交/误执行后果不可逆）。
  - **自动补发 `Tab` / 方向键**：**默认 `Reject`；仅在用户显式 Opt-In（按会话启用、默认 `.none`、不持久化或每次开启弹窗提示 `[待业务拍板]`）下才可考虑**，且必须满足：
    - 仅面向 `postToPid(target.processIdentifier)`；
    - 在 ⌘V 后的 `sleep` 结束瞬间**再次校验** `running && sessionAvailable && frontmostApplication == target && !IsSecureEventInputEnabled() && CGPreflightPostEventAccess()`；
    - `CGEventSource(stateID: .privateState)` + 空 `flags`；
    - **仍然保留 `pendingPasteID` 待确认门禁**，不因补发了 `Tab` 就自动推进下一条。

### 3.4 循环模式（Loop）与删除回流（Recirculation）
> 需区分 PasteMemo 中两个不同概念：**队列循环（`loopEnabled`）**与**删除回流剪贴板历史（`RelayRecirculation`）**。

- **队列循环（`loopEnabled`）交互风险**：
  - 若开启循环后配合自动推进/连发，将形成无限粘贴风暴。
  - 若历史条目在循环期间已过期或被删除，重新回到队首时可能出现失效 UUID。
- **删除回流（`RelayRecirculation`）交互风险**：
  - PasteMemo 需要回流是因为它在接力期间**暂停了主剪贴板历史监听**；MacDevPilot **从不暂停主监听**，队列只存历史 UUID 引用，因此**不存在“删了队列项就永久丢失历史”的问题**。
  - 唯一风险是用户在队列里误删/误清空时缺少撤销。
- **准入结论**：
  - **队列循环**：**`Gap-Low`（严格 Opt-In，默认关闭）**。开启后仅在用户**显式确认最后一条已完成**时才将本轮列表重新置为待处理（重跑 `reconcilePasteQueue()` 剔除失效/过期项），且每条仍需用户显式触发并确认，绝不自动投递。
  - **删除回流历史库**：**`Reject`（架构不需要）**；替代方案为**纯内存 6s 撤销栈**（Enhance），撤销前重校验 `isAvailable(entry)`。

### 3.5 撤销 / 跳过 / 上一条 / 跳转（Undo / Skip / Prev / Jump）
- **交互风险**：
  - **关键契约碰撞点**：如果 `pendingPasteID != nil`（刚发出一次 ⌘V，尚未确认目标 App 是否消费），此时用户点“跳过”或“上一条”：
    - 绝不能静默自动把下一条写入剪贴板或自动再发 ⌘V；
    - 须明确视为“放弃对当前项的待确认标记”并移动游标，同时清理 `pendingPasteID`，并向 VoiceOver 与状态栏提示“已切换当前项（请确认目标应用内状态）”。
  - 若支持“重排 / 反转”，在 `pendingPasteID != nil` 时应禁止移动待确认队首，或先解除待确认状态。
- **准入结论**：**`Gap-High`（允许）**。游标移动只改变 UI 指向与队首候选，**绝不自动写系统剪贴板、绝不自动发送按键**。

### 3.6 自动复制捕获入队（Auto-Copy Capture into Relay）
- **交互风险**：
  1. **破坏 MacDevPilot 采集与隐私边界**：PasteMemo 的 `RelayClipboardMonitor` 是一条**独立于主采集管线的第二条轮询通道**（`RelayClipboardMonitor.swift:40-62`），若直接照搬会绕过或重复维护 MacDevPilot 现有的：
     - `ClipboardCapturePolicy`（密码管理器 bundleID 排除、concealed/transient/file-url/rtfd/pdf 过滤）
     - `ClipboardSecretScanner`（凭据正则扫描）
     - `ClipboardImageNormalizer` + `ClipboardImageSanitizer`（后台 PNG 归一化、文本块剥离、`otpauth://` 二维码拦截）
     - `recentRestore` 自写 marker 与 macOS 15.4 剪贴板读取权限状态机。
  2. **意外入队与敏感内容放大**：用户在接力间隙复制了一条密码或无关内容，如果自动进队并在随后误按粘贴快捷键，就会泄漏给表单/终端。
  3. **去重碰撞**：PasteMemo 用 `count + prefix(32).hashValue` 做图片去重，存在误判风险。
  4. **状态耦合**：若像 PasteMemo 一样在接力时暂停主历史记录，则所有未完成项被迫落入“回流/持久化”泥潭。
- **准入结论**：
  - **独立监听通道 & 暂停主采集**：**`Reject`**。
  - **基于主采集结果的可选“联动入队”**：**默认 `Reject`；仅作为严格会话级 Opt-In 选项 `[待业务拍板]`**。若业务确实需要，**必须复用 `ClipboardController.pollNow()` 的最终入库回调**（只有通过全部隐私、凭据、二维码、权限与去重校验、并已生成合法 `ClipboardEntry` UUID 的条目，才允许在“本次接力显式开启捕获”期间自动 `enqueuePaste(entry)`），休眠/关闭浮窗/退出时自动复位为关闭。

### 3.7 规则转换与接力预览（Rule-Transformed Relay Preview）
- **交互风险**：
  1. **篡改原文与身份漂移**：MacDevPilot 规范要求转换只作用在选中文本/OCR 上，保留原始记录，应用预览时重新核对源 UUID 与精确 UTF-8 字节（`clipboard-library.md:12`）。
  2. **输入/输出边界**：输入输出均须 ≤ 64 KiB UTF-8，拒绝空串与 NUL；解码类转换（`urlDecode` / `base64Decode`）必须经 `ClipboardSecretScanner` 复检（`ClipboardTextTransform.swift:101-106`）。
  3. **预览与实际投递不一致**：不能出现浮窗预览了转换后文本，但点“粘贴”却粘出原文，或相反；也不能静默吞掉转换失败（如非法 JSON）后回退原文。
  4. **UI 性能**：队列若同时展示多行转换预览，严禁在滚动渲染时对超长文本反复执行重型正则或 JSON 解析。
- **准入结论**：**`Enhance`（允许，高 ROI）**
  - 直接复用现有的 `ClipboardTextTransform`（11 种）与 `URLCleanerEngine`，**不引入第二套规则引擎**。
  - 队列级仅允许用户**显式选择一个**纯函数转换（或“无”），默认“无”；每行转换结果应缓存于 `(entry.id, contentHashHex, transformID)`。
  - 若某条转换失败或命中 `credentialDetected`，行内明确显示警告标记并**禁用该条的转换投递**（用户可手动选“粘贴原文”或跳过）。

### 3.8 跨重启队列持久化（Queue Persistence Across Restarts）
- **交互风险**：
  1. **直接违反 `clipboard-library.md:10`**：明确规定“内存最多保存 50 个唯一 UUID 与哈希；休眠、会话丢失与关闭时清空队列”。
  2. **明文泄密面**：PasteMemo 的 `relay-queue.json` 包含未加密文本、原图字节和完整剪贴板二进制快照，且使用默认文件权限（`RelayQueuePersistence.swift:38-55`），这与 MacDevPilot 的 `0700`/`0600` 目录文件权限、`secure_delete`、以及仅在显式加密导出时才落盘备份的设计相悖。
  3. **悬空状态与过期项**：重启后可能面临历史已按保留策略过期、存储模式已切回 `.session`、或磁盘库处于故障态。
- **准入结论**：**`Reject`**（维持纯内存 + 休眠/锁屏/退出即清空）。若未来有强烈的“模板重复填充”业务诉求 `[待业务拍板]`，应独立设计为“常用片段/模板集合”（Snippet Library），走现有 SQLite 严格校验与加密备份机制，而不是持久化临时粘贴队列。

### 3.9 纯文本开关（Plain-Text Toggle）
- **交互风险**：极低。MacDevPilot 在 `ClipboardPasteboard.swift:123-143` 本就只恢复 `public.utf8-plain-text` / `.string` 或 `public.png`，不保留 HTML/RTF/Office 私有 UTI。
- **需要注意的边界**：对 `.image` 条目开启“仅文本/OCR”时，若 `annotation.ocrText` 为空必须明确禁用投递并提示原因；若非空须经过 `ClipboardCapturePolicy.maximumTextBytes` 与 `ClipboardSecretScanner` 检查（`ClipboardPanel.swift:689-691` 已在 `.applyTransform` 实施，须一致复用）。
- **准入结论**：**`Parity / Enhance`（允许）**。

---

## 4. Clean-Room 实现建议与最小状态机升级方案

### 4.1 推荐的最小状态机升级（严格向后兼容 `clipboard-library.md`）

目前 `ClipboardController` 使用 `pasteQueue: [UUID]` + `pendingPasteID: UUID?` + `queuedHashes: [UUID: String]`（`ClipboardController.swift:36-38`）。为在不破坏现有单测与安全契约的前提下支持“跳过 / 上一条 / 进度色块 / 分片 / 短时撤销 / 可选纯函数转换预览”，建议最小化扩展为独立值类型（全部 `Sendable`，严守 Swift 6 严格并发）：

```swift
// Clean-room 概念设计草案（非业务代码修改）
enum PasteQueueItemState: String, Sendable {
  case pending
  case pendingConfirmation // 仅由显式投递动作置入；禁止静默推进
  case done                // 仅由用户显式确认或“复制并出队”置入
  case skipped             // 仅由用户显式跳过或前跳置入
}

enum PasteQueueItemPayload: Sendable {
  case entry(id: UUID, contentHashHex: String)
  case textSlice(sourceID: UUID, sourceHashHex: String, sliceText: String, sliceHashHex: String)
}

struct PasteQueueItem: Identifiable, Sendable {
  let id: UUID                         // 队列槽位自身 ID（避免同一源拆出多片时 ID 冲突）
  let payload: PasteQueueItemPayload
  var state: PasteQueueItemState
}

struct PasteQueueUndoSnapshot: Sendable {
  let items: [PasteQueueItem]
  let cursorIndex: Int
  let expiresAt: Date                  // 例如 +6s [待业务拍板]
}
```

**不变量（必须以单测锁定）**：
1. **容量上限**：`items.count <= 50` `[实测基线]`（如需调整 `[待业务拍板]`）；所有 `textSlice` 同样计入总上限，单片 ≤ 64 KiB UTF-8、无 NUL、且通过 `ClipboardSecretScanner`。
2. **唯一待确认槽位**：任意时刻最多存在 1 个 `.pendingConfirmation` 项，且必须等于 `cursorIndex` 指向项；与现有 `pendingPasteID` 计算属性保持完全一致（向后兼容现有 UI/测试）。
3. **零静默推进**：`confirmCurrent()` 仅将当前 `.pendingConfirmation` 标为 `.done`，并移动游标到下一个 `.pending`（**仅改变 UI 游标**，绝不写入 `NSPasteboard`，绝不触发按键事件）。
4. **安全清除**：`willSleep`、`screensDidSleep`、`sessionDidResignActive`、`shutdown()` 一律清空 `items`、`cursorIndex` 与 `undoSnapshot` 并同步关闭浮窗。
5. **源一致性校验**：`reconcilePasteQueue()` 在 `entries` 变更时剔除所有已过期/删除或 `contentHashHex` 不匹配的 `.entry` 与 `.textSlice`。
6. **并发与事件源加固**：
   - 在 `ClipboardPasteDelivery.system.post` 中考虑改用 `CGEventSource(stateID: .privateState)` 并显式赋 `flags = .maskCommand`（Clean-room 经验吸收：避免用户按下含 `Ctrl`/`Opt` 的快捷键时物理修饰位串扰合成 `⌘V`）。
   - 保持 `postToPid(target.processIdentifier)`、`!IsSecureEventInputEnabled()`、`CGPreflightPostEventAccess()`、`UCKeyTranslate` 及 `dismiss()` 后二次复核 `changeCount`。

### 4.2 浮窗 UI 分层建议（复用 `DevPilotAppearance.swift`）

- **入口**：在现有 `.queue` 页顶部增加“置顶浮窗”按钮；`ClipboardPanelController` 与迷你浮窗通过同一个 `ClipboardController` 驱动，互斥聚焦，避免两个窗口同时抢占 `PanelFocusTarget`。
- **L1（紧凑卡片，宽度建议 320–380pt `[待业务拍板]`）**：
  - 顶栏：等宽进度 `done/total`、可选转换 pill（如 `trim` / `URL 净化`）、展开/收起抽屉、关闭（仅隐藏浮窗，不清空队列）。
  - 内容区：来源 App 图标（复用现有 `appCache`）+ 最多 3 行预览（图片显示 64px 缩略图）；如启用了本地转换且与原文不同，显示单块只读 `→ 预览` 或报错警告。
  - 分段进度条：4 色语义（复用 `palette.accent` / `palette.warning` / `palette.muted` / 弱化完成态）。
  - 主操作区：弱化 `上一条` / `跳过`，突出 `复制本条` 与 `粘贴本条`（当处于 `.pendingConfirmation` 时切换为 `复制本条` / `重试本条` / `确认已粘贴`）。
- **L2（折叠抽屉）**：
  - 完整队列列表（拖拽重排、反转、单条文本拆分入口、移除、双击跳转）与“清空队列”（带 6s 内存撤销 Toast）。
- **可访问性与动画**：
  - 所有控件绑定 `DevPilotButtonStyle`、`DevPilotKeycap`、`DevPilotTypography` 与唯一 `accessibilityIdentifier`；
  - 浮窗 `animationBehavior = .none`；
  - 状态切换继续调用 `NSAccessibility.post(..., .announcementRequested)` 播报。

### 4.3 建议落地阶段（供后续排期拍板）

| 阶段 | 内容 | 预估工作量 `[推导估算]` | 风险 / 依赖 |
| --- | --- | --- | --- |
| P0 安全加固 | `ClipboardPasteDelivery.system.post` 改用 `.privateState` 事件源防物理修饰键串扰 + 补充含修饰键测试 | S | 极低；需真机验证 Dvorak/输入法与目标 App 兼容 |
| P1 队列状态机与核心动作 | 扩展 `skip` / `prev` / `jumpTo` / 6s 撤销栈 / 分片 `textSlice`（≤ 64 KiB + 凭据扫描 + 纯字符串分隔） | M | 中；须保留 `pendingPasteID` 与所有既有单测不变 |
| P2 预览增强 | 队列行展示来源 App 图标 + 可选单转换只读 `→ diff` 预览（复用 `ClipboardTextTransform` / `URLCleanerEngine`） + 分段进度条 | S | 低；缓存转换结果避免滚动卡顿 |
| P3 紧凑浮窗 | 新建 `.nonactivatingPanel` 轻量 Hero + 抽屉浮窗（复用 `DevPilotAppearance.swift`），与主面板 `.queue` 共享状态与休眠清空 | M | 中；需重点验证跨 App PID 捕获与 `PanelFocusTarget` 不指向自身 |
| 待拍板扩展 | 队列容量 50→100、会话级“联动入队”开关、队列全局热键录制、`Tab` 补键 Opt-In、Loop 开关 | S–M | `[待业务拍板]` 需安全评审确认后逐项开放 |

---

## 5. 待业务拍板事项汇总

1. **队列内存上限**：维持 `50` 条 `[实测基线]`，还是放宽到 `100` 条 `[待业务拍板]`？
2. **会话级自动入队**：是否需要“在浮窗开启期间，把已通过主采集安全校验的新复制自动加入队列”的显式 Opt-In 开关（默认关、休眠/关闭即复位）？ `[待业务拍板]`
3. **粘贴后补键 `Tab`**：是否完全拒绝一切补键，还是允许会话级 Opt-In 的纯 `Tab` 补键（仍严格禁止 `Return` / `Space`）？ `[待业务拍板]`
4. **队列全局快捷键**：是否支持用户在共享 Carbon 独占注册表中自定义“队列粘贴下一条 / 跳过 / 上一条”热键（默认空）？ `[待业务拍板]`
5. **撤销超时与浮窗默认宽度**：撤销 Toast 时长（参考 PasteMemo 为 `6s` `[实测基线]`）及浮窗默认宽度（建议 `340pt` `[待业务拍板]`）。
