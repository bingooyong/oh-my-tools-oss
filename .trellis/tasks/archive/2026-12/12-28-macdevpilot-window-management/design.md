# 技术设计与 JEV 决策

## 1. 第一性原理与 JEV 决策矩阵

最高优先级依次为：**（1）用户可控与零隐性副作用（默认关闭、0 空闲 CPU、0 未授权 TCC），（2）目标窗口与用户配置绝对安全可恢复，（3）跨显示器与 Electron/Chromium 现实兼容性，（4）与现有 MacDevPilot 架构最小耦合**。

| 判断 | 证据 | 价值与代价 |
| --- | --- | --- |
| **默认关闭（`enabled = false`），关闭态零热键、零 AX 调用、零轮询** | `Info.plist:19-24` 为 `LSUIElement = true` 菜单栏工具；既有 `SmartBreak`（缺失禁用调度）与 `Pet`（默认 `enabled = false`）均遵循不打扰原则；`AXIsProcessTrustedWithOptions` 带 prompt 会主动弹系统授权框 | 价值：用户升级后零 TCC 弹窗、零热键抢占、零额外资源消耗。代价：首次使用需在「设置 → 窗口布局」显式开启并授权辅助功能 |
| **采用 4 入口协同（Loop 视觉呼出面板 + `/win` 命令 + Magnet 快捷键矩阵 + 菜单栏/设置）** | 用户明确需求及两张参考图；`QuickCommandPanel` 已有成熟非激活 HUD 与焦点捕获，`ServiceMenuView` 已有标签/快捷栏模式，`SettingsWindowController` 已有可选 DI | 价值：一套 `DevPilotCore` 几何与命令引擎驱动四个互补心智入口，无重复排版逻辑。代价：需严格共享同一份 `previousFocus` 目标捕获契约 |
| **本期延后 `CGEventTap` 拖拽贴边至 Phase 2** | `vorssaint-utils` `WindowGestureSupport.swift:648-661`（参考假设，含 Separate Spaces 例外）指出 macOS 15+ Sequoia 默认开启 `EnableTilingByEdgeDrag`/`EnableTopTilingByEdgeDrag`/`EnableTilingOptionAccelerator`；`.defaultTap` 拦截全局鼠标移动会破坏零空闲 CPU 并扩大 Input Monitoring/AX 风险与 tap-disabled 恢复复杂度 | 价值：保持 0 常驻 event tap、0 空闲 CPU、零 Sequoia 原生贴边冲突、更小攻击面。代价：本期不支持鼠标拖窗到屏幕边缘吸附（在 UI 说明中保持透明，留作 Phase 2 可选能力） |
| **Loop 选择器 v1 采用 press-to-toggle（`⌃⌥Space`）而非 hold-and-release 径向手势** | `GlobalHotKeyRegistry.swift:231-232` 当前仅监听 `kEventHotKeyPressed`；`register` 走 Carbon `RegisterEventHotKey` 无需 `CGEventTap` | 价值：最小化热键注册器改动，完全避免全局修饰键监听与松键竞态，键盘（方向键/Enter/Esc）与鼠标均可精准操作。代价：暂不支持“按住热键滑鼠松开即生效”，留作 Phase 2 增强 |
| **AX 执行强制在独立串行后台执行器运行，带总截止时间 + EUI owner-token 幂等租约 + 事务性 `pos→size→pos` / settle** | `vorssaint-utils` `EnhancedUserInterfaceSuspension.swift:12-38`（其 `resume()` 不读回且 `isEnabled` 将错误映射为 `false`）与 `WindowLayoutService.swift:840-866`；`GlobalHotKeyRegistry.swift:254-270` 在 MainActor 派发回调（若阻塞 7×3×0.35s≈7.35s 将冻结 UI） | 价值：不阻塞 MainActor、防并发取消误恢复 EUI、防进程复用误写、避免 Electron/Chrome 动画偏移。代价：每次操作经由串行后台队列与代际号校验 |
| **公开 API 解析窗口 ID，不引入私有 `_AXUIElementGetWindow`；歧义匹配/无启动时间时跳过历史** | 私有符号存在 macOS 升级失效风险；双同框窗口无法靠 bounds 消歧；`0` 哨兵会失效于 PID 复用 | 价值：100% 公开 API 稳定合规、零错误撤销/误恢复。代价：极少数同 PID 完全重叠同框窗口不记录撤销历史（仍可安全缩放该 captured AX 元素） |
| **跨屏迁移采用“保持当前尺寸并夹紧（最大化保持最大化）”而非按比例缩放** | `vorssaint-utils` `WindowLayoutSupport.swift:937-972` 在笔记本 ↔ 超宽屏场景显式保留物理/逻辑尺寸与前导偏移 | 价值：避免文字编辑器/终端在超宽屏突然变得不可读或小屏被压扁。代价：大屏移到小屏时会夹紧到目标 `visibleFrame` 尺寸 |
| **`/win` 采用 `/pet` 式内联路由，不扩充 `PanelMode` 枚举** | `AlfredCommandCoordinator.swift:685-690` 已有成熟内联范式；修改 `WorkflowContracts.swift:4-12` 的 `PanelMode` 会波及所有穷尽 `switch` 与编码测试 | 价值：零破坏性改动、独立开发并行度高、保留 `BuiltInToolsAndTranslationTests` 全部既有断言。代价：暂不支持把 `/win` 锁定成独立子模式（如 `/find `）；后续若有需要可平滑升级 |
| **定义独立 `WindowLayoutShortcut`，不修改 `SmartBreakShortcut.supportedKeyNames`** | `SmartBreakSettings.swift:72-86` 排除了方向键（`123..126`）与 `Return`（`36`），而 Magnet/Vorssaint 默认键位依赖 `⌃⌥←/→/↑/↓` 与 `⌃⌥Return` | 价值：不破坏 SmartBreak 既有快捷键校验边界测试，同时支持完整 Magnet 默认键位。代价：需要在 `GlobalHotKeyRegistry` 中新增 `windowLayout` 注册转换入口 |
| **采用 `@MainActor` `devpilot.windowManagement.preferences.v1` fail-closed 存储（JSON 对象 wire schema）+ 独立备份键** | 沿用 `SmartBreakPreferences.swift:5-6` 与 `PortsPreferences.swift:197-213` 契约；Swift 默认字典合成 `Codable` 会编成交替数组 | 价值：消除 `@unchecked Sendable` 并发竞态、固定可读 JSON 对象格式、严格拒绝未知/重复键与 `null`、损坏无损可恢复。代价：UI 需多一条显式恢复确认及 1 MiB 备份上限提示分支 |
| **窗口管理 AX 文件命名 `WindowLayout*.swift`，严禁 `Pet*.swift` 或放入 `DevPilotPetKit`** | `NativePetHarness.swift:364-410` 静态扫描 `DevPilotPetKit/Sources/**/*.swift` 与 `Apps/MacDevPilot/Pet*.swift` 禁用 `AXUIElement`/`CGEvent.tapCreate` | 价值：守住桌宠 0-TCC 硬门禁零妥协。代价：纯几何/命令/偏好留 `DevPilotCore`，App/AX 留 `Apps/MacDevPilot/WindowLayout*.swift` |

---

## 2. 模块架构与边界

```text
DevPilotCore (纯 Swift 6，零 AppKit / AX / TCC / 网络依赖)
├── WindowLayoutModels.swift        // 动作枚举、预设元数据、间距、DisplayInfo、WindowRect、Cycle/Ignored 模型
├── WindowLayoutGeometry.swift      // AppKit↔AX 翻转、visibleFrame+StageManager 计算、间隙、跨屏迁移、同向循环、容差验收
├── WindowLayoutHistory.swift       // 有界内存撤销栈（perWindowLimit = 20，跳过 <1pt，按显式调用修剪）
├── WindowLayoutCommandParser.swift // /win 命令解析（分数/百分比/动作）与中英文模糊检索
├── WindowLayoutShortcut.swift      // 支持方向键/Return/Space 的快捷键模型、校验与默认 17+1 键位矩阵
└── WindowLayoutPreferences.swift   // schema v1 编解码、fail-closed 恢复与备份校验

Apps/MacDevPilot (AppKit / SwiftUI / Carbon / AX，严禁命名 Pet*.swift)
├── WindowLayoutAXEngine.swift      // AXTarget 捕获/过滤、0.35s 超时、EUI 挂起/保证恢复、pos→size→pos、settle、协议抽象便于注入假实现
├── WindowLayoutCoordinator.swift   // 状态机（默认关/开启/录制/恢复）、热键同步、ignored apps 监听、撤销执行、Focus 传递
├── WindowLayoutPickerPanel.swift   // Loop 风格非激活视觉选择面板 + ignoresMouseEvents 半透明实时预览浮层（支持 Reduce Motion）
└── WindowLayoutSettingsView.swift  // 设置 → 窗口布局 + 菜单栏紧凑快捷面板（WindowLayoutMenuQuickBarView）

最小集成点（单点接线）
├── GlobalHotKeyRegistry.swift      // 新增 Owner.windowPicker / Owner.windowLayout、原子先新后旧替换、逻辑占位表与共享录制挂起租约
├── ClipboardSettingsView.swift     // 最小 3-5 行：ClipboardHotKeyRecorder 增加 onRecordingChange 回调接入共享挂起租约
├── SmartBreakViews.swift           // 最小 3-5 行：SmartBreak 录制器接入共享挂起租约
├── SettingsWindowController.swift  // 新增 SettingsPane.windowLayout 与可选 windowLayoutSettingsBuilder: (() -> AnyView)? = nil
├── ServiceMenuView.swift           // 新增可选 windowLayoutQuickBar: (() -> AnyView)? = nil
├── QuickCommandPanel.swift         // 新增 onBeforePresent 同步窗口捕获回调及只读 capturedWindowToken（仅在 window layout 开启时触发）
├── AlfredCommandCoordinator.swift  // 在 .clipboardSearch 增加 /win 内联路由（仿 /pet）与 provider 回调
└── MacDevPilotApp.swift            // 构造 WindowLayoutCoordinator 并完成 DI、录制租约与 shutdown 接线
```

---

## 3. `DevPilotCore` 公共 API 签名契约

以下接口在 Phase B 开始前冻结，供 `core-eng` 实现、`app-eng` 消费：

```swift
// WindowLayoutModels.swift
public enum WindowLayoutAction: String, CaseIterable, Codable, Hashable, Sendable {
  case leftHalf, rightHalf, topHalf, bottomHalf
  case topLeft, topRight, bottomLeft, bottomRight
  case leftThird, centerThird, rightThird
  case leftTwoThirds, rightTwoThirds
  case maximize, center, centerHalf, centerTwoThirds
  case nextDisplay, previousDisplay
  case restore
  // 自定义矩形（仅 /win 命令解析生成，不直接作为固定快捷键枚举）
  public static let pickerDefaultActions: [WindowLayoutAction]
  public var displayNameZH: String
  public var displayNameEN: String
  public var symbolName: String
  public var searchKeywords: [String]
  public var isFrameless: Bool // nextDisplay/previousDisplay/restore 预览策略区分
  public var exemptsWindowGap: Bool
}

public struct WindowLayoutRect: Equatable, Codable, Sendable {
  public var x: Double
  public var y: Double
  public var width: Double
  public var height: Double
  public init(x: Double, y: Double, width: Double, height: Double)
}

public struct WindowLayoutDisplay: Equatable, Sendable {
  public let id: UInt32
  public let frame: WindowLayoutRect        // AppKit 坐标
  public let visibleFrame: WindowLayoutRect // 已排除 menu bar、Dock 与（可选）Stage Manager 条
  public let isPrimaryOrigin: Bool          // abs(frame.x) < 0.5 && abs(frame.y) < 0.5
}

public struct WindowLayoutCustomSpec: Equatable, Sendable {
  public enum Axis: Equatable, Sendable { case left, right, top, bottom, center }
  public let axis: Axis
  public let fraction: Double // 0.10...1.00
}

public enum WindowLayoutTargetSpec: Equatable, Sendable {
  case action(WindowLayoutAction)
  case custom(WindowLayoutCustomSpec)
}

public struct WindowLayoutSettings: Codable, Equatable, Sendable {
  public var enabled: Bool                        // 默认 false
  public var pickerEnabled: Bool                  // 默认 true（仅在 enabled == true 时生效）
  public var pickerShortcut: WindowLayoutShortcut // 默认 ⌃⌥Space
  public var previewEnabled: Bool                 // 默认 true
  public var sideRepeatCyclesThirds: Bool         // 默认 false
  public var screenGap: Double                    // 0...32，默认 0
  public var windowGap: Double                    // 0...32，默认 0
  public var reserveStageManagerStrip: Bool       // 默认 false
  public var bindings: [WindowLayoutAction: WindowLayoutShortcut] // 默认 17 项
  public var ignoredBundleIdentifiers: [String]   // 去重、最多 128 项
  public func validate() throws
}

// WindowLayoutGeometry.swift
public enum WindowLayoutGeometry {
  public static let minimumDimension: Double = 80
  public static let frameTolerance: Double = 8
  public static let anchorTolerance: Double = 36

  public static func menuBarScreenTopY(in displays: [WindowLayoutDisplay]) -> Double
  public static func appKitToAX(_ rect: WindowLayoutRect, menuBarTopY: Double) -> WindowLayoutRect
  public static func axToAppKit(_ rect: WindowLayoutRect, menuBarTopY: Double) -> WindowLayoutRect
  public static func bestDisplay(for rect: WindowLayoutRect, in displays: [WindowLayoutDisplay]) -> WindowLayoutDisplay?
  public static func normalizeDisplays(_ raw: [WindowLayoutDisplay]) -> [WindowLayoutDisplay]
  public static func targetRect(
    for spec: WindowLayoutTargetSpec,
    currentRect: WindowLayoutRect,
    displays: [WindowLayoutDisplay],
    screenGap: Double,
    windowGap: Double
  ) -> WindowLayoutRect?
  public static func effectiveAction(
    requested: WindowLayoutAction,
    previousAction: WindowLayoutAction?,
    currentRect: WindowLayoutRect,
    lastSettledRect: WindowLayoutRect?,
    lastRequestedRect: WindowLayoutRect?,
    sideRepeatCyclesThirds: Bool
  ) -> WindowLayoutAction
  public static func accepts(
    actual: WindowLayoutRect,
    target: WindowLayoutRect,
    spec: WindowLayoutTargetSpec,
    restoreReference: WindowLayoutRect? = nil
  ) -> Bool
}

// WindowLayoutHistory.swift
public struct WindowLayoutProcessIncarnation: Hashable, Sendable {
  public let pid: Int32
  public let launchTimeMicros: UInt64 // 构造时强制 > 0；不可验证时上层持 WindowLayoutProcessIncarnation? = nil（严禁 0 哨兵）
}

public struct WindowLayoutWindowKey: Hashable, Sendable {
  public let process: WindowLayoutProcessIncarnation // 仅在 incarnation != nil 且 windowID != nil 时创建
  public let windowID: UInt32 // 仅来自唯一无歧义 CG 匹配
}

public struct WindowLayoutHistory: Sendable {
  public static let perWindowLimit = 20
  public init()
  public mutating func push(_ rect: WindowLayoutRect, for key: WindowLayoutWindowKey)
  public func peek(for key: WindowLayoutWindowKey) -> WindowLayoutRect?
  @discardableResult
  public mutating func commitPop(for key: WindowLayoutWindowKey) -> WindowLayoutRect?
  public mutating func prune(keeping liveKeys: Set<WindowLayoutWindowKey>)
  public mutating func removeAll()
}

// WindowLayoutCommandParser.swift
public struct WindowLayoutCommandCandidate: Equatable, Identifiable, Sendable {
  public let id: String
  public let spec: WindowLayoutTargetSpec
  public let title: String
  public let subtitle: String
  public let symbolName: String
  public let badge: String
}

public enum WindowLayoutCommandParser {
  public static func isCommand(_ rawInput: String) -> Bool
  public static func candidates(for rawInput: String) -> [WindowLayoutCommandCandidate]
  public static func parseSpec(_ rawQuery: String) -> WindowLayoutTargetSpec?
}

// WindowLayoutShortcut.swift
public struct WindowLayoutShortcut: Codable, Equatable, Hashable, Sendable {
  public var keyCode: UInt16
  public var command: Bool
  public var shift: Bool
  public var option: Bool
  public var control: Bool
  public static let supportedKeyNames: [UInt16: String] // 含 A-Z, 0-9, 标点, Space(49), Return(36), 方向键(123-126), F1-F12
  public static let defaultPicker: WindowLayoutShortcut // ⌃⌥Space
  public static let defaultBindings: [WindowLayoutAction: WindowLayoutShortcut] // 17 项默认，其余未绑定
  public var displayTitle: String
  public func validate() throws
}

// WindowLayoutPreferences.swift
public enum WindowLayoutPreferencesError: Error, Equatable, Sendable {
  case invalidSettings(String)
  case recoveryRequired
  case backupFailed
}

@MainActor
public final class WindowLayoutPreferencesStore: ObservableObject {
  public nonisolated static let storageKey = "devpilot.windowManagement.preferences.v1"
  public nonisolated static let backupKey = "devpilot.windowManagement.recoveryBackup"
  public nonisolated static let schemaVersion = 1
  public nonisolated static let maxStoredBytes = 65_536
  public nonisolated static let maxBackupBytes = 1_048_576
  @Published public private(set) var settings: WindowLayoutSettings
  @Published public private(set) var requiresRecovery: Bool
  @Published public private(set) var recoveryReason: String?
  public private(set) var revision: UInt64
  public var onStateDidChange: (@MainActor () -> Void)?
  public init(defaults: UserDefaults = .standard)
  public func reload()
  public func save(_ updated: WindowLayoutSettings) throws
  public func resetPreservingBackup() throws
}
```

### `GlobalHotKeyRegistry` 扩展签名

```swift
// GlobalHotKeyRegistry.swift 增量扩展（不破坏现有 adapter 与测试）
fileprivate enum Owner: Hashable {
  case clipboard
  case smartBreak
  case quickCommand
  case fileSearch
  case workflow(UUID)
  case windowPicker
  case windowLayout(WindowLayoutAction)
}

protocol WindowLayoutHotKeyControlling: AnyObject {
  @MainActor func registerPicker(
    shortcut: WindowLayoutShortcut,
    onTrigger: @escaping @MainActor () -> Void
  ) -> (registered: Bool, error: String?)
  @MainActor func registerAction(
    _ action: WindowLayoutAction,
    shortcut: WindowLayoutShortcut,
    onTrigger: @escaping @MainActor () -> Void
  ) -> (registered: Bool, error: String?)
  @MainActor func unregisterPicker()
  @MainActor func unregisterAction(_ action: WindowLayoutAction)
  @MainActor func unregisterAllWindowLayout()
}

// 新增工厂方法与共享录制挂起租约
func makeWindowLayoutAdapter() -> any WindowLayoutHotKeyControlling
func beginRecordingLease(owner: String) -> UUID
func endRecordingLease(_ token: UUID)
```

关键行为要求：
1. `WindowLayoutShortcut` 在 `GlobalHotKeyRegistry` 内转换为 Carbon `(keyCode: UInt16, modifiers: UInt32)`，共享同一个 `DPHK` event handler；**逻辑占位表（`reservedShortcuts`）与当前活跃 Carbon 注册表（`registrations`）分离**，录制挂起期间仅暂停活跃 Carbon 回调，绝不清空 `canUse(_:for:)` 冲突判定。
2. **原子先新后旧替换**：若新旧组合键相同则仅刷新回调；若不同则**先注册新组合键（同时保留旧组合键活跃）**，成功并提交后再注销旧组合键；失败则旧组合键保持原样且明确返回错误与回滚状态（严禁静默丢弃 `_ = restore(previous)`）。UI 注册状态严格源自注册表真实状态。
3. **共享录制挂起租约**：剪贴板（`ClipboardHotKeyRecorder` 增加 `onRecordingChange`）、快捷命令、文件搜索、智能休息（`SmartBreakViews`）、工作流与窗口布局录制器全部共享 `beginRecordingLease` / `endRecordingLease`（幂等 token）；租约归零时仅在 `enabled && !requiresRecovery && !terminated` 且前台不在忽略列表时恢复窗口布局热键。
4. `shutdown()` 无条件调用 `unregisterAllWindowLayout()`、清空所有租约与挂起状态。

---

## 4. 关键不变量与边界设计

### 4.1 焦点捕获、不可变窗口目标与白名单（Focus & Target Guard）
- **关闭态零触碰**：当 `enabled == false` 或 `requiresRecovery == true` 时，绝不创建 AX 元素、绝不调用 `AXIsProcessTrusted` / `AXIsProcessTrustedWithOptions`、绝不注册热键或 `NSWorkspace` 监听。
- **三个触发入口的同步不可变捕获（零 `AXUIElement` 跨隔离域传递）**：
  - 全局句柄边界：`WindowLayoutAXExecutor` 独家持有内部 `[UUID: AXUIElement]` 映射，对外仅暴露 **`WindowLayoutTargetHandle`（`struct: Hashable, Sendable { let id: UUID }`）**，确保 Swift 6 `SWIFT_STRICT_CONCURRENCY = complete` 下无任何非 `Sendable` 的 `AXUIElement` 跨越 `MainActor ↔ executor` 边界；面板关闭、取消、应用退出与 `shutdown()` 时显式释放句柄。
  - 全局快捷键 / Loop 选择器：在面板 `orderFront` **之前**同步捕获不可变 `WindowLayoutCapturedTarget`（绑定 `handle: WindowLayoutTargetHandle`、`incarnation: WindowLayoutProcessIncarnation?`、可选唯一无歧义 `windowID: UInt32?`、操作前 `preCaptureFrame`、`displayTopologyGeneration` 与 `presentationGeneration`）。
  - `/win` 命令：`QuickCommandPanelController` 新增 `onBeforePresent` 钩子，在 `orderFront` **之前**同步调用并保存不可变 `capturedWindowTarget`（仅在窗口管理启用时执行）；面板关闭时释放句柄。执行 `/win` 时**仅**校验并使用该捕获目标句柄（绝不重新查询 `kAXFocusedWindowAttribute`，防止 App A 从 W1 切到 W2 造成误缩放）；若无有效目标或等于自身 PID，直接提示“无可用外部窗口”。
  - 菜单栏快捷操作：不依赖异步 `MenuWindowVisibility.publishVisibility()`；点击时按前台状态分流——若 `NSWorkspace.shared.frontmostApplication` 当前为**外部常规应用**（如 `MenuBarExtra` 打开期间外部应用仍保持激活，覆盖同应用 W1→W2 切换），直接在 `WindowLayoutAXExecutor` 上解析该外部应用当前的**实时聚焦窗口**；仅当 `frontmostApplication` 为 **DevPilot 自身**时，才回退到 `didDeactivateApplicationNotification` 同步记录的激活前外部目标快照。执行前再次校验白名单；完成后仅在 DevPilot 仍为前台时条件恢复焦点。
- **公开 API 窗口 ID 与进程实例策略**：
  - 不使用私有 `_AXUIElementGetWindow`。通过 `CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)` 过滤 `ownerPID` 与 `kCGWindowLayer == 0` 且 bounds 与 AppKit 帧误差 `<= 2pt`：仅当**唯一匹配 1 条**时赋 `windowID`；`0` 或 `> 1` 条歧义匹配时置 `windowID = nil`（跳过撤销历史，避免同框错配）。
  - `WindowLayoutProcessIncarnation.launchTimeMicros` 为非可选且强制 `> 0`，优先取核态 `proc_pidinfo(PROC_PIDTBSDINFO)` 启动时间，次选 `NSRunningApplication.launchDate`；若均不可用则目标上 `incarnation: WindowLayoutProcessIncarnation?` 为 `nil`（不使用 `0` 哨兵值），跳过撤销历史与 EUI 租约。
- **严格角色白名单（fail-closed，操作前再次校验）**：
  1. `app.activationPolicy == .regular && !app.isHidden && !app.isTerminated`
  2. `app.bundleIdentifier != Bundle.main.bundleIdentifier` 且 `app.processIdentifier != getpid()`
  3. 不在 `ignoredBundleIdentifiers` 中（且不属 `com.apple.dock`、`com.apple.PIPAgent`、`com.apple.notificationcenterui`）
  4. `kAXRoleAttribute` 必须读取成功且严格等于 `kAXWindowRole`（`"AXWindow"`），直接拒绝 `AXSheet` 等非窗口角色
  5. `kAXSubroleAttribute` 必须读取成功且严格等于 `kAXStandardWindowSubrole`（`"AXStandardWindow"`），拒绝 `AXDialog`/`AXSystemDialog`/`AXFloatingWindow`
  6. 若 `kAXModalAttribute` 可读且为 `true` 则拒绝（非 `noValue`/`attributeUnsupported` 错误按 fail-closed 拒绝）
  7. 对应 CG 窗口存在且 `kCGWindowLayer == kCGNormalWindowLevel`（精确等于 `0`，排除高于普通层的浮窗）
  8. 排除 `kAXMinimizedAttribute == true`、`AXFullScreen == true`、`size <= 80×80`
  9. `AXUIElementIsAttributeSettable` 同时确认 `kAXPositionAttribute` 与 `kAXSizeAttribute` 为 `true`

### 4.2 `AXEnhancedUserInterface` 实例级 owner-token 幂等租约
- 维护 `WindowLayoutEUILeaseStore`（字典键：`WindowLayoutProcessIncarnation`）：
  ```swift
  struct LeaseEntry {
    let originalFlippedFromTrue: Bool // 仅在明确读到 true 且成功请求翻转 false 时为 true
    var owners: Set<UUID>
  }
  ```
- **状态区分**：读取 `AXEnhancedUserInterface` 必须区分 `.enabled(true)`、`.disabled(false)`、`.unsupported`、`.error(AXError)`；只有 `.enabled(true)` 才尝试写 `kCFBooleanFalse`（允许 macOS 27 `cannotComplete` 返回码，随后立即读回确认）并登记 `originalFlippedFromTrue = true`。
- **幂等释放**：每个操作与异步 settle 持有独立 `token: UUID`。`release(token:)` 先执行 `guard entry.owners.remove(token) != nil else { return }`（防 double-release），**仅当 `entry.owners.isEmpty && entry.originalFlippedFromTrue == true`** 时：校验该 `WindowLayoutProcessIncarnation` 仍存活且启动时间完全一致（绝不对复用 PID 写入），再写回 `kCFBooleanTrue` 并读回记录真实结果（`restored` / `unverified`）。
- 取消任务 A 只释放 A 的 `token`，若任务 B 仍持有同一进程实例租约，**绝不提前恢复 EUI**。
- `disable` / `shutdown()` / `didTerminateApplication` 对对应 owner 或已退出实例做有界同步清理（已退出进程仅删记录不发 AX 写）。

### 4.3 后台串行执行器、总截止时间与事务性 `pos→size→pos`
- **非 MainActor 执行**：所有阻塞 `AXUIElement*` C 调用与元素字典 `[UUID: AXUIElement]` 均封装于独立串行 `WindowLayoutAXExecutor`（专用串行队列，非 MainActor；跨边界仅传递 `Sendable` 的 `WindowLayoutTargetHandle`），单元素超时 `0.35s`（绝不修改 system-wide 元素超时），**整次操作总截止时间 `1.2s`**；每条 AX 消息前检查 `generation`、取消状态与剩余预算，超预算立即中止并返回超时结果。MainActor 仅负责触发与带 `generation` 守卫的 UI/历史回调。
- **拓扑感知与事务性执行**：
  - 每次操作携带当前 `displayTopologyGeneration`（监听 `NSApplication.didChangeScreenParametersNotification` 递增）；任何延迟 settle 写操作前若拓扑代际变更，立即取消，不写入旧屏幕坐标。
  - 操作前记录 `preOpFrame`（AppKit）。执行 `pos → size → readSize → reanchorPos → size → readFinalSize → reanchorPos`（最多 3 次尝试，容差 8pt）。
  - 返回强类型结果：`.applied(actualRect:)`、`.partiallyApplied(lastObservedRect:, reason:)`、`.failedUnchanged(reason:)`、`.cancelled`。
  - `.applied`（且变化 `>= 1pt`、非 `.restore`）：压入 `preOpFrame` 到历史栈。
  - `.partiallyApplied`（窗口已被部分移动但后续失败）：尝试一次回退至 `preOpFrame`；若回退失败则**保留 `preOpFrame` 在撤销栈**供用户恢复。
  - `.restore` 严格执行 **`peek → apply → commitPop`**：仅在确认目标符合 `savedRect`（原点与尺寸误差均 `<= 8pt`）后才出栈，失败时保留历史项。

### 4.4 几何边界与显示拓扑规则
- **显示器规范化**：空列表返回 `nil`；镜像显示器按 mirror-set / 重复边界去重，仅保留活跃主描画屏幕；按 `(frame.minX, frame.minY, displayID)` 升序确定性排序环绕 `nextDisplay`/`previousDisplay`；Stage Manager 预留条仅在构建 `WindowLayoutDisplay` 时扣减**一次**。
- **间距与极小值规则**：
  - `usableFrame = inset(visibleFrame, by: screenGap)`；若 `usableFrame.width < 80 || usableFrame.height < 80`，返回 `nil`（拒绝执行并提示可用空间不足）。
  - `custom(axis, fraction)`（如 `center 10%`）目标宽高按 `[min(80, usableFrame.width), usableFrame.width]` × `[min(80, usableFrame.height), usableFrame.height]` 夹紧并居中/贴边，确保 `800×600` + `screenGap = 32` + `center 10%` 收敛到 `80×80` 居中。
  - 共享内部边缘扣减 `windowGap / 2` 并对相邻边做统一取整（`floor`/`ceil`），确保互补区域拼接零重叠零漂移。
- **精确 `accepts` 契约**：
  - `.restore`：对照 `restoreReference`（`savedRect`）检查 `origin` 与 `size` 均 `<= 8pt`（绝不返回恒 `false`）。
  - 其它预设：检查目标锚边对齐（`<= 8pt` 或最小尺寸夹紧时锚边 `<= 36pt`）**且**宽/高误差均 `<= 8pt`（严禁将全屏宽窗口判定为 `.leftHalf`）。

### 4.5 忽略应用与零空闲开销
- 仅在 `enabled == true && !requiresRecovery` 时注册 `NSWorkspace.didActivateApplicationNotification`、`didTerminateApplicationNotification`、`NSApplication.didChangeScreenParametersNotification`。
- 当焦点切入忽略应用时，**同时挂起 `windowLayout` 动作热键与 `windowPicker`**；切离时恢复。`/win` 与菜单栏对忽略应用亦明确拒绝并给出提示。
- `enabled == false` 时：零通知订阅、零热键、零浮层、零 settle 任务、清空内存撤销栈与 EUI 租约、零 `AXIsProcessTrusted` 调用。

### 4.6 持久化 JSON Wire Format、并发安全与 1 MiB 备份上限
- **Store 并发模型**：`WindowLayoutPreferencesStore` 为 `@MainActor` + `baseline: Data?` + `revision: UInt64`。每次 `save` 前比对实时存储字节与 `baseline`，不一致则保留原数据、置 `requiresRecovery = true` 并抛 `.recoveryRequired`；写入后立即读回校验。`reload`/`save`/`reset` 均通过 `onStateDidChange` 触发协调器原子对账（进入恢复态立即注销全部热键与监听）。
- **冻结 JSON Wire Format（custom `Codable`）**：
  ```json
  {
    "schemaVersion": 1,
    "settings": {
      "enabled": false,
      "pickerEnabled": true,
      "pickerShortcut": {"keyCode": 49, "command": false, "shift": false, "option": true, "control": true},
      "previewEnabled": true,
      "sideRepeatCyclesThirds": false,
      "screenGap": 0,
      "windowGap": 0,
      "reserveStageManagerStrip": false,
      "bindings": {
        "leftHalf": {"keyCode": 123, "command": false, "shift": false, "option": true, "control": true}
      },
      "ignoredBundleIdentifiers": []
    }
  }
  ```
  - `bindings` 必须为 JSON 对象（键为 `WindowLayoutAction.rawValue`），拒绝 Swift 默认合成的交替数组。
  - 解码前必须先通过自定义原始 UTF-8 JSON 预校验器（不使用会静默覆盖重复键的 `JSONSerialization`）逐层解析对象作用域与字符串反转义，**严格拒绝同一对象内的重复键**（含 `\uXXXX` 转义等价键，如 `"leftHalf"` 与 `"\u006ceftHalf"`），同时拒绝缺失键、未知键、显式 `null`、未知枚举、非有限数字、超范围数值、`> 128` 忽略项及非法 bundleID，并配对单元测试覆盖。
- **备份与 1 MiB 上限策略**：`devpilot.windowManagement.recoveryBackup` 存 binary property list（含原始值/类型，上限 `1,048,576` 字节），读回字节一致前不覆盖原键。若保留 `previousBackup` 导致超限，先检查仅备份当前原值是否 `<= 1 MiB`；若仍超限或无法安全保留既有备份，抛 `.backupFailed` 并提示用户手工备份/导出，绝不静默丢弃旧备份。

### 4.7 安全与 0-TCC 隔离
- 所有新增 App 文件命名为 `WindowLayout*.swift`，`DevPilotPetKit` 与 `Pet*.swift` 零改动，确保 `NativePetHarness` 0-TCC 静态扫描 100% 通过。
- 补充专门门禁：在 `NativeWindowLayoutHarness` / `verify-window-layout.py` 中验证默认关闭态下 `AXIsProcessTrusted` / `AXUIElement*` / `RegisterEventHotKey` 调用计数均为 `0`。
- 窗口管理模块零 `URLSession`、零 `CGEvent.tapCreate`、零 `addGlobalMonitorForEvents`、零 `NSAppleScript`、零 `CGWindowListCreateImage`、零外部子进程。

---

## 5. Phase B 严格互斥文件所有权矩阵

为防止并发写冲突，Phase B 严格按以下所有权切分：

| 角色 | 独家拥有文件（不得越界编辑） | 职责 |
| --- | --- | --- |
| **`core-eng`** | `apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/WindowLayout*.swift`<br>`apps/mac-devpilot/Packages/DevPilotCore/Tests/DevPilotCoreTests/WindowLayout*Tests.swift` | 实现全部纯 Swift 6 几何、历史、`/win` 解析、快捷键模型、fail-closed 偏好存储与完整单元测试（不碰 `Apps/` 与 `project.pbxproj`） |
| **`app-eng`** | `apps/mac-devpilot/Apps/MacDevPilot/WindowLayout*.swift`<br>`apps/mac-devpilot/Apps/MacDevPilot/GlobalHotKeyRegistry.swift`<br>`apps/mac-devpilot/Apps/MacDevPilot/ClipboardSettingsView.swift`（仅 `ClipboardHotKeyRecorder` 回调）<br>`apps/mac-devpilot/Apps/MacDevPilot/SmartBreakViews.swift`（仅录制器租约回调）<br>`apps/mac-devpilot/Apps/MacDevPilot/SettingsWindowController.swift`<br>`apps/mac-devpilot/Apps/MacDevPilot/ServiceMenuView.swift`<br>`apps/mac-devpilot/Apps/MacDevPilot/QuickCommandPanel.swift`<br>`apps/mac-devpilot/Apps/MacDevPilot/AlfredCommandCoordinator.swift`<br>`apps/mac-devpilot/Apps/MacDevPilot/MacDevPilotApp.swift`<br>`apps/mac-devpilot/MacDevPilot.xcodeproj/project.pbxproj`（唯一编辑者） | 实现后台 AX 引擎与 EUI 租约、协调器、Loop 面板与预览浮层、Settings/MenuBar UI、共享录制挂起与原子热键替换、最小 DI/路由接线、Xcode 工程登记 |
| **`verifier`** | `apps/mac-devpilot/Tests/NativeWindowLayoutHarness/*`<br>`apps/mac-devpilot/scripts/verify-window-layout.py` | 独立编写隔离 harness（注入 Fake AX 后端 + 临时 `UserDefaults` suite），执行全部自动化验证、回归与双架构构建核验 |
| **`red-team`** | `docs/mac-devpilot/desktop-assistant-audit/window-management-*.md` | Pattern 11 设计审计 & Pattern 05 实现只读审计 |
| **`architect`** | `.trellis/tasks/12-28-macdevpilot-window-management/*` | 维护任务 PRD/design/implement 文档一致性 |

> 注：`core-eng` 可立即并行启动；`app-eng` 在 `core-eng` 冻结/产出 `DevPilotCore` 类型并通过 `swift build` 后完成接线与 `project.pbxproj` 注册；`verifier` 在 `app-eng` 完成后执行全量验证。

---

## 6. 验证策略与回滚点

- **分层验证**：
  1. `DevPilotCore` 单元测试：数学、解析、循环、撤销、快捷键校验、fail-closed 存储与恢复。
  2. 隔离 `NativeWindowLayoutHarness`：通过协议注入 Fake AX 与 Fake HotKey，无真实屏幕副作用地验证默认关闭 0-AX/0-hotkey、焦点捕获竞态、忽略应用、EUI 在失败/取消/退出时的必恢复、`pos→size→pos` 调用序列、录制挂起与冲突回滚、Loop 面板/预览 `ignoresMouseEvents` 与 Reduce Motion、`/win` 链路。
  3. 既有回归：`verify-pet-companion.py`、`verify-settings-window.py`、`verify-smart-break.py`、`verify-alfred-assistant.py`。
  4. 双架构构建：`Debug` + `Release`（`arm64` + `x86_64`），`-warnings-as-errors`。
- **回滚点**：
  - 开关级回滚：默认 `enabled = false`；用户随时关闭总开关即可释放所有热键与监听。
  - 配置级回滚：损坏配置始终保留原始字节并写入 `devpilot.windowManagement.recoveryBackup`。
  - 代码级回滚：功能通过可选 DI 注入（`SettingsWindowController` / `ServiceMenuView` 默认 `nil`），仅涉及 8 个现有文件的最小接线（含 `GlobalHotKeyRegistry.swift`、`ClipboardSettingsView.swift`、`SmartBreakViews.swift`、`SettingsWindowController.swift`、`ServiceMenuView.swift`、`QuickCommandPanel.swift`、`AlfredCommandCoordinator.swift`、`MacDevPilotApp.swift` 及 `project.pbxproj`）与独立 `WindowLayout*.swift` 新文件，可整体安全回退且不影响现有剪贴板、服务、端口、智能休息、桌宠与工作流。
