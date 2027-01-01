# PasteMemo-app 剪贴板对标调研与 Clean-Room 完善（PRD）

## 1. 背景与目标

基于 [00-gap-synthesis.md](research/00-gap-synthesis.md) 及 4 份专题调研报告（`01..04`），以 **Clean-Room（净室）** 方式在不引入 GPL-3.0 源码、不破坏既有安全/契约/性能边界的前提下，补齐 `MacDevPilot` 剪贴板的高回报能力缺口。

## 2. 已锁定的范围决策

- **Wave 1（本次实现）**：完整交付 3 个独立子任务：
  1. **Child 1 — `pastememo-core-hardening`**：Core 安全加固与纯 Swift 基础原语（Enpass 排除项、`.collapseBlankLines`、`URLCleanerEngine` 额外追踪参数、`ClipboardColorParser`、`ClipboardTransformRecipe`、`ClipboardQueueSplitter`）。
  2. **Child 2 — `pastememo-ux-previews`**：共享 UI 原语与预览/定位增强（`DevPilotUndoToastBanner`、`DevPilotApplicationPickerSheet`、5s 单槽删除撤销、纯 Swift 颜色色块与非破坏格式复制、静态离线链接卡片、4 种 0-TCC 面板定位模式与尺寸记忆）。
  3. **Child 3 — `pastememo-palette-queue`**：面板内 `⌘K` 命令面板（叠加层，非 `NSPopover`）、多步转换配方（2–6 步）以及增强批量粘贴队列（`skip`/`jumpTo`/上移下移/反转/纯内存文本切分/来源徽标/只读配方 `→ diff` 预览、5s 队列撤销、`.privateState` `CGEventSource`）。
- **Unified Undo Timeout**：删除撤销与队列移除/清空撤销统一采用 **5 秒**单槽内存提示条，休眠/锁屏/会话失效/退出即清空。
- **Wave 2（当前执行，独立子任务）**：
  - Child D — `pastememo-code-preview`：统一 `.color` 分类（`ClipboardColorParser`）+ 纯 Swift 离主线程单遍代码检测/高亮（`ClipboardCodeHighlighter`，≤ 64 KiB、零 JSC、4 主题 ≥ 4.5:1、临时语言切换）
  - Child E — `pastememo-mcp-bridge`：新增 `mcp-bridge.md` 规范 + 默认关闭的只读本地 Unix-socket MCP Bridge（`0o700`/`0o600`、`getpeereid`/`LOCAL_PEERPID`、1 MiB 帧上限、≤ 8 并发、4 只读工具、全字段敏感重扫、`mcpSourceAppBlocklist` 计数前过滤、仅复制配置片段）
  - Child F — `pastememo-backup-rules-ux`：`.dpclip` 导入/导出确定性进度条 + 确定性零突变 `onCaptureMetadata` 自动整理规则（`devpilot.clipboard.automation.v1`，默认关闭、无正则、无自动 `pin`）
- **后续候选（不在 Wave 2 范围）**：紧凑浮动 Hero 队列卡片、可选本地定时加密备份、图片网格视图（`.gridThumbnail` 384–420px）、`clipboard_set` / 图片 base64 / SQLite schema v6。

## 3. 明确拒绝（Reject）项

以下能力违反 `clipboard.md`、`clipboard-library.md`、0-TCC 默认关闭或 local-first 安全立场，Wave 1/2 均不引入：

- WebKit 或远程链接 metadata / favicon 抓取
- 遥测 `UsageTracker`
- Paste-All 无节制连发与确认前静默推进队列头
- 粘贴后自动回车/提交（`Return`/`Space`）及无回执 `Tab` 键
- `⌘⇧↩` 无确认粘贴即删（`postToPid` 无消费回执）
- 明文 `relay-queue.json` 落盘持久化
- WebDAV 明文备份与明文密码存储
- 静默自动改写历史正文或未授权篡改外部 Agent 配置/`SKILL.md`
- AX `windowCenter` 窗口居中定位与全局 `.flagsChanged` 双击修饰键监听（破坏 0-TCC）
- 自动 `pin` 动作与绕过 50-pin / 64 MiB 配额的第二套保留盾
- SVG `data:image/` 渲染及文件/音视频捕获（超出现有采集边界）

## 4. 验收标准

- **AC1（安全与 Core 原语）**：`defaultExcludedBundleIDs` 包含 Enpass 两个 bundle ID（共 13 项）；`ClipboardPasteDelivery.system.post` 使用 `CGEventSource(stateID: .privateState)`；`ClipboardTextTransform.collapseBlankLines` 与 `URLCleanerEngine.clean(_:extraTrackingParameters:)` 保持 64 KiB UTF-8 与 JSON/raw-slice 不变量；`ClipboardColorParser`、`ClipboardTransformRecipe`（含出站敏感扫描）、`ClipboardQueueSplitter`（含逐片敏感过滤与 50 条上限）均通过聚焦单元测试。
- **AC2（向后兼容与持久化）**：`ClipboardSettings` v1 新增 `panelPositionMode` / `panelWidth` / `panelHeight` 在缺失字段时回退默认值，显式越界值 fail-closed 触发 recovery；不新增 SQLite schema 版本（保持 v1–v5）。
- **AC3（UI 契约与视觉规范）**：`DevPilotUndoToastBanner` 与 `DevPilotApplicationPickerSheet` 复用 `DevPilotAppearance.swift` token，4 主题（`midnight`/`daylight`/`pine`/`dusk`）达标；保留所有既有 `accessibilityIdentifier`（`devpilot.clipboard.search`、`devpilot.clipboard.exclusionInput`、`devpilot.clipboard.addExclusion`、`devpilot.clipboard.pasteQueue`）；`ClipboardHistoryPanel` 维持 `animationBehavior == .none` 与瞬时关闭顺序。
- **AC4（交互闭环）**：面板内 `⌘K` 命令面板支持筛选与键盘执行且尊重 IME marked text；颜色卡片与离线链接卡片零网络、不篡改原记录；队列支持 `skip` / `jumpTo` / 重排 / 反转 / 文本切分 / 只读配方 `→ diff` 预览；清除 `pendingPasteID` 时明确提示“上一条粘贴状态未确认”。
- **AC5（构建与验证）**：`verify.sh unit`、`DevPilotPetKit` SwiftPM 测试、`verify.sh scaffold`（Debug/Release universal `arm64`/`x86_64` + Swift 6 `-warnings-as-errors`）、`verify-clipboard-preview.py --filters`（及可运行的隔离 harness）全部通过；独立 `core-verifier` 与 `ui-auditor` 均给出 `APPROVE`。
