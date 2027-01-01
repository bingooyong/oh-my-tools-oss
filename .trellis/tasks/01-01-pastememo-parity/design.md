# PasteMemo Parity Wave 1 — 技术设计（design.md）

## 1. 文件落点策略（零工程/Harness 漂移）

- 新增纯 Swift 领域文件统一置于 `apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/`，由 SwiftPM、Xcode 与全部 `verify-*.py` harness 自动编译，无需修改 `project.pbxproj` 或脚本清单：
  - `ClipboardColorParser.swift`
  - `ClipboardTransformRecipe.swift`
  - `ClipboardQueueSplitter.swift`
- 共享 UI 原语统一置于 `apps/mac-devpilot/Apps/MacDevPilot/DevPilotAppearance.swift`：
  - `DevPilotUndoToastBanner`
  - `DevPilotApplicationPickerSheet`
- 既有文件按职责演进：
  - `ClipboardCapturePolicy.swift`、`ClipboardTextTransform.swift`、`URLCleanerEngine.swift`
  - `ClipboardPreferences.swift`、`ClipboardController.swift`、`ClipboardSettingsView.swift`、`ClipboardPanel.swift`

## 2. Core API 契约

- **`ClipboardCapturePolicy.defaultExcludedBundleIDs`**：新增 `"com.enpass.Enpass"`、`"in.sinew.Enpass-Desktop"`（11 → 13）。
- **`ClipboardTextTransform.collapseBlankLines`**：将连续 2 行及以上的空行/仅空白行折叠为 1 个空行；遵守 64 KiB UTF-8、NUL 与非空校验；不改变既有 case 行为。
- **`URLCleanerEngine.clean(_ rawInput: String, extraTrackingParameters: Set<String> = []) -> URLCleanerResult?`**：默认空集保持源兼容；额外参数先 trim + lowercase，拒绝空串/空白/控制字符，最多 100 项，按解码后参数名精准剥离。
- **`ClipboardColorParser`**：输入上限 128 UTF-8 字节；支持 `#RGB`/`#RGBA`/`#RRGGBB`/`#RRGGBBAA`、`rgb`/`rgba`/`hsl`/`hsla`（兼容逗号与 CSS Color 4 空格/`/` 语法）；输出 `ClipboardParsedColor`（`red`/`green`/`blue`/`alpha` ∈ `0...1`、`hasExplicitAlpha`、`formatted(.hex | .rgb | .rgba | .hsl)`）。
- **`ClipboardTransformRecipe`**：
  - `ClipboardTransformStep`: `.text(ClipboardTextTransform)` | `.cleanURL(extraTrackingParameters: [String] = [])`
  - `steps` 数量限定 `1...6`；内置 5 条预设（`clean-url-trim`、`collapse-unique-lines`、`trim-single-line`、`trim-json-pretty`、`trim-lowercase`）
  - `apply(to:)` 在输入、每步及输出均强制 64 KiB UTF-8、NUL 与非空校验，并在最终输出执行 `ClipboardSecretScanner.shared.firstMatch(in:) == nil` 出站重扫。
- **`ClipboardQueueSplitter`**：
  - `ClipboardSplitDelimiter`: `.newline` / `.comma` / `.semicolon` / `.tab` / `.custom(String)`
  - 拒绝空输入、> 64 KiB UTF-8、NUL 与空自定义分隔符；可选 trim；跳过空片段；逐片执行 `ClipboardSecretScanner.shared.firstMatch(in:)` 并计数（绝不记录或返回敏感内容）；上限 `min(max(0, maxItems), 50)` 并计数 `truncatedCount`。

## 3. 偏好、状态与生命周期设计

- **`ClipboardPreferences` (`devpilot.clipboard.preferences.v1`)**：
  - 新增 `ClipboardPanelPositionMode`（`.screenCenter` 默认、`.remembered`、`.cursor`、`.menuBarIcon`）
  - 新增 `panelWidth: Double?`（有效范围 `560...1400`）、`panelHeight: Double?`（有效范围 `420...1000`）
  - `init(from:)` 缺省回退默认值；越界值在 `load()` fail-closed 进入 recovery。
- **`ClipboardPasteDelivery.system.post`**：
  - 使用 `CGEventSource(stateID: .privateState)` 生成 down/up 事件，防止物理修饰键残留/串扰。
- **单槽 5s 撤销（`ClipboardUndoBannerState`）**：
  - 内存态，绝不落盘；支持 `.deletedEntry(title:)` 与 `.queueChanged(title:)`；统一 5 秒可取消 `Task` 定时器。
  - 删除条目时提前快照正文/已解析图片/annotation/pin/queued 状态；撤销时校验 `!storageFault && !isHistoryBusy` 后恢复并按需重入队。
  - 休眠/锁屏/会话失效/关闭/清空全部/存储模式切换/面板重置时立即清空撤销槽。
- **增强粘贴队列（`ClipboardPasteQueueItem`）**：
  - `.entry(id: UUID, contentHashHex: String)` | `.textSlice(id: UUID, text: String, sourceLabel: String)`
  - 维持 `pasteQueue: [UUID]` 与 `pasteQueueItems: [ClipboardPasteQueueItem]` 同步，共享总计 50 项上限。
  - 支持 `splitTextIntoPasteQueue`、`skipPasteHead`、`movePasteItemToFront`、`movePasteItem(fromIndex:toIndex:)`、`reversePasteQueue`、`removePaste`、`clearPasteQueue`、`performQueuedTextSlicePaste`。
  - 任一操作导致队头变化且 `pendingPasteID != nil` 时，清空 `pendingPasteID` 并提示 `"已切换队列项（上一条粘贴状态未确认）。"`。
  - `removePaste` / `clearPasteQueue`（非休眠/锁屏/退出/reconcile/confirm 触发）在变更前保存队列快照至 5s 撤销槽。

## 4. UI 与交互架构

- **`DevPilotUndoToastBanner`**：单槽药丸条，使用 `DevPilotPalette` / `DevPilotTypography` / `DevPilotMetrics`，满足 4 主题文本 ≥ 4.5:1、图标/边框 ≥ 3:1。
- **`DevPilotApplicationPickerSheet`**：搜索当前 `.regular` 运行中应用（懒加载图标/名称/bundle ID）+ `"浏览 .app..."`（`NSOpenPanel` 只读读取 `Bundle(url:)?.bundleIdentifier`），仅回传归一化 `Set<String>`。保留原有手动输入框标识符 `devpilot.clipboard.exclusionInput` 与 `devpilot.clipboard.addExclusion`。
- **面板定位与尺寸记忆**：仅在 `show(...)` 时依据 `panelPositionMode`（均为 0-TCC，钳制在目标屏幕 `visibleFrame` 内）定位并应用已保存尺寸；`windowDidEndLiveResize` 写回新尺寸；维持 `animationBehavior == .none` 与瞬时关闭焦点归还顺序。
- **面板内 `⌘K` 命令面板**：SwiftUI 叠加层（严禁 `NSPopover`），标识 `devpilot.clipboard.commandPalette`，组字或行内编辑器激活时禁用，`Esc`/`⌘K` 关闭。
- **富预览卡片**：纯 Swift 颜色色块（带 alpha 棋盘底）+ `HEX/RGB/RGBA/HSL` 非破坏复制；静态离线链接卡片（复用 `URLCleanerEngine`，显示可清理追踪参数计数与复制按钮）。
- **`.transform` 与 `.queue` 升级**：`.transform` 支持 `.collapseBlankLines` 与 2–6 步配方链路预览；`.queue` 显示 `.entry` 来源图标徽标与 `.textSlice`，支持拆分入队、导航/重排/反转与只读配方 `→ diff` 预览。

## 5. 回滚边界

- 无 SQLite schema 变更（保持 v1–v5），无需数据迁移或逆向脚本。
- 所有新增偏好字段可选或带默认回退；回滚代码后旧版本可忽略未知字段或通过既有 recovery 流程安全恢复。
