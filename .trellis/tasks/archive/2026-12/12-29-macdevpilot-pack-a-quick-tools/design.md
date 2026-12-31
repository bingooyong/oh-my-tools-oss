# 技术设计与 JEV 决策（Pack A + 窗口极简循环）

## 1. 第一性原理与 JEV 决策矩阵

最高优先级依次为：**（1）100% 公开 API 与 +0 TCC、0 空闲轮询，（2）用户数据与系统状态零误伤/可同步释放，（3）与现有 `DevPilotCore` / App DI / 测试契约向后兼容。**

| 判断 | 证据 | 价值与代价 |
| --- | --- | --- |
| **Keep Awake 仅用公开 `IOPMAssertionCreateWithName` + 事件驱动电源回调，坚决不做 `sudoers` 合盖与鼠标微动** | `vorssaint-utils` `KeepAwakeManager.swift:815-1038` 显示合盖不休眠需修改 `/etc/sudoers.d/*` 免密执行 `pmset disablesleep`；鼠标微动需 `CGEvent`/AX 权限 | 价值：+0 TCC、0 提权残留风险、0 后台轮询、可同步释放。代价：不支持合盖防休眠（UI 明确标注） |
| **Keep Awake 状态栏仅用静态激活徽章，不做每秒文字倒计时** | 菜单栏每秒刷新会破坏空闲低功耗目标；用户打开菜单栏弹窗或运行 `/awake` 即可查看精确剩余时间 | 价值：激活期间零每秒 SwiftUI 视图刷新与 CPU 唤醒。代价：不打开弹窗时仅知“激活中/未激活” |
| **剪贴板自动清空比对 `changeCount` 且绝不触碰已保存历史（坦诚注明 TOCTOU 边界）** | `ClipboardPasteboard.swift:42-49` 已有 `changeCount`；系统剪贴板与本地 SQLite 历史是两个独立资产；AppKit 不提供跨进程原子 compare-and-clear | 价值：常规竞态下不误清用户新复制内容，不意外毁掉历史库，且自身清空返回值同步更新防止死循环重 arm。代价：跨进程极窄 TOCTOU 窗口仍客观存在，文档与 UI 如实表述 |
| **URL 净化纯按需执行，采用原始切片重建 + 保守域名限定名单** | `vorssaint-utils` `URLCleanerService.swift:47-145` 每 `0.8s` 轮询剪贴板；`si`/`spm` 等参数在部分非视频/非电商站可能承担业务语义 | 价值：0 轮询、完整保留 `&&`/空值/重复参数/flag/`%2F`/`%26`/`+`/`#fragment`、不破坏业务链接。代价：需手动调用 `cleanurl` 或剪贴板动作；复制走常规 `deliver(...)`（非 transient），前置经 `ClipboardSecretScanner` 复检 |
| **WindowLayout 循环用 `.custom(WindowLayoutCustomSpec)` 驱动 `effectiveTargetSpec` 并统一边缘 `windowGap`** | `WindowLayoutModels.swift` 当前 20 个动作已同时驱动设置行与 `WindowLayoutPickerPanel.swift:412` 穷尽 `switch`；`WindowLayoutGeometry.swift:282-313` 的 `.custom` 边缘轴需补齐 `windowGap` 一致性 | 价值：契合“少一些快捷键”诉求、避免设置页膨胀、边缘间隙与内置二分/三分像素级对齐。代价：`CycleState` 分离 `attemptedStepIndex` 与 `settledRect` 防 `1/4` 最小宽度卡死 |
| **保持既有 `effectiveAction(...)` 不变，向前升级兼容 `cycleMode` 且坦诚不做旧版二进制降级兼容** | `WindowLayoutTests.swift:310-376` 断言既有 `effectiveAction`；旧版 `WindowLayoutPreferences.swift:297-303, 349-364` 会严格拒绝未知 `cycleMode` 字段与键码 `51` | 价值：老用户配置无缝向前升级、老测试零修改、不削弱严格 UTF-8 预校验。代价：不支持把带 `cycleMode`/键码 `51` 的配置直接回退给旧版二进制读取 |
| **预设切换采用真正的组替换事务（全量注册新键 → 落盘 → 释旧键）** | `WindowLayoutCoordinator.swift:208-218` 现行 `updateSettings` 先落盘再逐个更新热键，部分失败会导致配置与注册分裂 | 价值：任一热键冲突或保存失败均可完整回滚，零半更新态。代价：需在 `GlobalHotKeyRegistry` 中新增组替换事务方法 |
| **统一快捷键总览走可选 DI 聚合 + `@ObservedObject` 子视图订阅实时变化** | `DevPilotShortcutSettings.swift` 调用点仅 `MacDevPilotApp.swift:272` 和 `V21SettingsFixtures.swift:28`；可选参数直接读属性不会响应 `ObservableObject` 发布 | 价值：实时刷新窗口布局/工作流热键与冲突态，`V21SettingsFixtures` 零改动编译通过。代价：改绑单个窗口/工作流快捷键时一键跳转到对应面板执行 |
| **`/awake` 与 `cleanurl ` 走 `/pet`/`/win` 式内联路由** | `AlfredCommandCoordinator.swift:705-732` 已成熟支持内联路由，不改动 `PanelMode` 或 `BuiltInToolsEngine.emptyStateCatalog()` 既有断言 | 价值：最小改动面、零测试回退。代价：不占用独立锁模式 |

---

## 2. 模块架构与公共 API 契约

### 2.1 `DevPilotCore` 新增/扩展（纯 Swift 6，零 AppKit / IOKit / TCC）

#### `KeepAwakeModels.swift`（新增）
```swift
public enum KeepAwakePreset: Equatable, Hashable, Sendable, Identifiable {
  case minutes(Int)     // 15, 30, 60, 120, 240, 480
  case indefinite
  case until(Date)      // 解析/确认后的未来绝对时间

  public static let builtInPills: [KeepAwakePreset] = [
    .minutes(15), .minutes(30), .minutes(60),
    .minutes(120), .minutes(240), .minutes(480), .indefinite,
  ]
  public var id: String { ... }
  public var shortLabel: String { ... } // "15分钟", "30分钟", "1小时", ..., "∞"
}

public struct KeepAwakeBatteryPolicy: Equatable, Codable, Sendable {
  public var stopOnLowBattery: Bool
  public var thresholdPercent: Int // 10, 15, 20, 25, 30（默认 20）
  public init(stopOnLowBattery: Bool = true, thresholdPercent: Int = 20)
  public func validate() throws
}

public struct KeepAwakePowerStatus: Equatable, Sendable {
  public let isOnBattery: Bool
  public let batteryPercent: Int? // 0...100，无法获取时 nil
  public init(isOnBattery: Bool, batteryPercent: Int?)
}

public enum KeepAwakeStopReason: String, Equatable, Sendable {
  case userStopped, expired, lowBattery, shutdown, assertionFailed
}

public enum KeepAwakeCommandParser {
  public enum Command: Equatable, Sendable {
    case status
    case activate(KeepAwakePreset)
    case stop
  }
  public static func isCommand(_ rawInput: String) -> Bool
  public static func parse(_ rawInput: String, now: Date = Date()) -> Command?
  public static func candidates(for rawInput: String, now: Date = Date()) -> [CommandCandidateItem]
}

public enum KeepAwakeSchedule {
  /// 若目标时分已过（<= now），自动顺延到次日同一时分（使用指定 calendar）。
  public static func nextOccurrence(
    hour: Int, minute: Int, after now: Date, calendar: Calendar = .current
  ) -> Date?
  public static func shouldStopForBattery(
    policy: KeepAwakeBatteryPolicy,
    power: KeepAwakePowerStatus
  ) -> Bool
}
```

#### `URLCleanerEngine.swift`（新增）
```swift
public struct URLCleanerResult: Equatable, Sendable {
  public let original: String
  public let cleaned: String
  public let removedParameters: [String]
  public var didChange: Bool { !removedParameters.isEmpty && original != cleaned }
}

public enum URLCleanerEngine {
  public static let maxInputBytes = 8_192
  public static let trackingExactNames: Set<String> // 通用跟踪参数：fbclid, gclid, gclsrc, dclid, msclkid, yclid, twclid, igshid, mc_cid, mc_eid, vd_source, share_source, share_medium, share_session_id, share_from, share_tag, _hsenc, _hsmi, hsctatracking, mkt_tok, ref_src, ref_url, rb_clickid, oly_anon_id, oly_enc_id, vero_id, s_kwcid, wickedid, __s, __twitter_impression
  public static let trackingPrefixes: [String] = ["utm_"] // 要求后缀非空（key.count > 4）
  public static let domainScopedTracking: [String: Set<String>] // si -> youtube.com/youtu.be/open.spotify.com; spm -> taobao.com/tmall.com/alicdn.com/alipay.com/bilibili.com

  public static func isCommand(_ rawInput: String) -> Bool // "cleanurl " / "/cleanurl "
  public static func extractArgument(_ rawInput: String) -> String?
  public static func clean(_ rawInput: String) -> URLCleanerResult?
}
```
实现要求：
- 严格校验 `scheme` 为 `http`/`https`、`host` 非空、**拒绝 `userinfo`（`user:pass@`）**、拒绝控制字符/NUL/嵌入空白、上限 `8,192` UTF-8 字节。
- **原始查询切片重建**：定位原始 `?` 与 `#` 位置，直接对 query 原文按 `&` 切分，原样保留 `&&` 空段、空值 `a=&b=`、重复参数、无 `=` flag 参数、`%2F`/`%26`/`+` 与原始 `#fragment`（绝不使用会重编码的 `URLComponents.queryItems`）。
- 仅对参数名做**单次严格 `%XX` 解码**并小写比对（非法 `%ZZ` 参数名不解码、保守原样保留）；`utm_` 必须后缀非空（`utm_=` 保留）；域名限定参数按 host 精确匹配或 `.domain` 后缀匹配。
- 若全部参数被剔除则连同 `?` 一并移除；若存在剩余参数仅输出被保留的原始切片。

#### `WindowLayoutModels.swift` / `WindowLayoutShortcut.swift` / `WindowLayoutGeometry.swift` / `WindowLayoutPreferences.swift`（向后兼容增量）
```swift
// WindowLayoutModels.swift
public enum WindowLayoutCycleMode: String, CaseIterable, Codable, Sendable {
  case off
  case thirds
  case quarters
  public var displayNameZH: String { ... }
}

// WindowLayoutSettings 新增字段（默认值兼容旧版）
public var cycleMode: WindowLayoutCycleMode // 默认 .off；与 sideRepeatCyclesThirds 同步

// WindowLayoutShortcut.swift
// supportedKeyNames 新增: 51: "⌫"
public static let minimalCyclePicker: WindowLayoutShortcut = .defaultPicker // ⌃⌥Space
public static let minimalCycleBindings: [WindowLayoutAction: WindowLayoutShortcut] // 6 动作 (+1 picker = 7 键)
//   leftHalf: ⌃⌥←, rightHalf: ⌃⌥→, topHalf: ⌃⌥↑, bottomHalf: ⌃⌥↓,
//   maximize: ⌃⌥Return, restore: ⌃⌥⌫

// WindowLayoutGeometry.swift
// 保留既有 effectiveAction(...) 原签名与语义不变！
// 在 targetRect(for: .custom) 中为边缘轴 (.left/.right/.top/.bottom) 统一应用与内置预设相同的 floor/ceil(windowGap/2) 规则（.center 豁免）。
public struct WindowLayoutCycleState: Equatable, Sendable {
  public let triggerAction: WindowLayoutAction
  public let attemptedStepIndex: Int // 与 settledRect 分离：最小尺寸拒绝时仍推进游标防卡死
  public let targetSpec: WindowLayoutTargetSpec
  public let settledRect: WindowLayoutRect?
  public let requestedRect: WindowLayoutRect
}

public static func effectiveTargetSpec(
  requested: WindowLayoutAction,
  previous: WindowLayoutCycleState?,
  currentRect: WindowLayoutRect,
  cycleMode: WindowLayoutCycleMode
) -> (spec: WindowLayoutTargetSpec, stepIndex: Int)
```
循环步表：
- `.off`: `[.action(requested)]`
- `.thirds`: `leftHalf: [1/2, 2/3, 1/3]`、`rightHalf: [1/2, 2/3, 1/3]`、`topHalf: [1/2, maximize]`（其余单步）
- `.quarters`:
  - `leftHalf`: `[.action(.leftHalf), .action(.leftTwoThirds), .action(.leftThird), .custom(.left, 0.25), .custom(.left, 0.75)]`
  - `rightHalf`: `[.action(.rightHalf), .action(.rightTwoThirds), .action(.rightThird), .custom(.right, 0.25), .custom(.right, 0.75)]`
  - `topHalf`: `[.action(.topHalf), .custom(.top, 1.0/3.0), .custom(.top, 2.0/3.0), .custom(.top, 0.25)]`
  - `bottomHalf`: `[.action(.bottomHalf), .custom(.bottom, 1.0/3.0), .custom(.bottom, 2.0/3.0), .custom(.bottom, 0.25)]`
  - `maximize`: `[.action(.maximize), .custom(.center, 0.80), .custom(.center, 0.60)]`

**向前升级兼容** JSON 规则（`WindowLayoutStrictJSONValidator` + `WindowLayoutSettings.init(from:)`；显式说明旧版二进制因严格拒绝未知 `cycleMode` 与键码 `51` 而不具备降级兼容性）：
- `requiredSettingsKeys`: 保留原有 10 个必需字段；`optionalSettingsKeys`: `["cycleMode"]`。
- 缺失 `cycleMode` → 解码后 `cycleMode = sideRepeatCyclesThirds ? .thirds : .off`；
- 存在 `cycleMode` → 校验必须是 `"off" | "thirds" | "quarters"`（显式 `null` 或未知值一律拒绝），解码后以 `cycleMode` 为准并同步 `sideRepeatCyclesThirds = (cycleMode != .off)`；
- `encode(to:)` 同时写出 `cycleMode` 与一致的 `sideRepeatCyclesThirds`；
- 继续严格执行原始 UTF-8 预校验（拒绝重复键含 `\uXXXX`、未知键、缺失必需键、显式 `null`、BOM、非有限数）。

---

### 2.2 App 层新增与最小接线

#### `KeepAwakeController.swift` & `KeepAwakeViews.swift`（新增）
- 注入协议 seam 便于隔离 harness 全模拟（零真电源副作用）：
  ```swift
  @MainActor protocol KeepAwakeAssertionBackend: AnyObject {
    func acquire(allowDisplaySleep: Bool, reason: String) -> KeepAwakeAssertionToken?
    func release(_ token: KeepAwakeAssertionToken)
  }
  @MainActor protocol KeepAwakePowerMonitoring: AnyObject {
    func currentStatus() -> KeepAwakePowerStatus
    @discardableResult
    func startMonitoring(onChange: @escaping @MainActor (KeepAwakePowerStatus) -> Void) -> Bool
    func stopMonitoring()
  }
  ```
- 真实实现：
  - `IOKitKeepAwakeBackend`: 调用 `IOPMAssertionCreateWithName`（`PreventUserIdleSystemSleep`；当 `!allowDisplaySleep` 时再取 `PreventUserIdleDisplaySleep` 组合为双断言句柄，**先建新断言成功再释旧断言**，任一步失败回滚已创建句柄）。
  - `IOKitPowerMonitor`: 使用 `IOPSNotificationCreateRunLoopSource` 挂载到主 RunLoop 仅在激活时生效；采用 `Unmanaged.passRetained` 上下文对象并在 `CFRunLoopRemoveSource` 完成后由 MainActor 平衡 `release()`（杜绝悬垂指针）；返回 `false` 时 UI 显示降级提示“低电量自动停止暂不可用”；无电池或缺少 `kIOPSPowerSourceStateKey`/最大容量键的桌面 Mac 统一返回 `KeepAwakePowerStatus(isOnBattery: false, batteryPercent: nil)`。
- 时钟与唤醒策略：
  - 相对时长（`15m..8h`）基于跨休眠单调时钟 `ContinuousClock` 计算；`until(Date)` 使用 wall `Date` 并在 `NSWorkspace.didWakeNotification` 与 `NSSystemClockDidChange` 时立即重检到期（DST 使用 `.nextTimePreservingSmallerComponents` + `.first`）。
  - 每次激活时**立即**调用 `currentStatus()` 核验一次低电量策略；所有异步/RunLoop 回调均校验 `generation: UInt64`。
- 状态持久化：`KeepAwakePreferencesStore`（`@MainActor`，`devpilot.keepAwake.preferences.v1`，`Data` JSON envelope，`schemaVersion: 1`，上限 `4,096` 字节，严格拒绝未知键/显式 `null`/非法阈值；异常时 fail-closed 保留原值并写入读回校验的 `devpilot.keepAwake.recoveryBackup` binary plist；缺失键零写入；**不持久化“正在激活”状态**）。
- `shutdown()` 同步释放断言、取消单次到期 `Task`、停止电源监听与通知订阅、置 `isTerminated = true`（absorbing）。
- UI：`KeepAwakeMenuCardView`（参考截图胶囊布局 + 展开选项 + `直到…` 时间选择器 + 明确文案“不含合盖防休眠”）、`KeepAwakeSettingsView`。

#### 剪贴板自动清空（`ClipboardPasteboard.swift`、`ClipboardPreferences.swift`、`ClipboardController.swift`、`ClipboardSettingsView.swift`、`ClipboardPanel.swift`）
- `ClipboardPasteboard`: 新增 `func clearContents() -> Int`（默认 extension 返回 `changeCount` 兼容既有 Fake；`SystemClipboardPasteboard` 调用 `pasteboard().clearContents()` 后返回新 `changeCount`）。
- `ClipboardAutoClearDelay`: `enum ClipboardAutoClearDelay: String, Codable, CaseIterable { case off, oneMinute, fiveMinutes, fifteenMinutes, thirtyMinutes }`（提供 `seconds: TimeInterval?` 与 `title: String`）。
- `ClipboardSettings`: 新增 `autoClearDelay: ClipboardAutoClearDelay = .off`、`autoClearOnSleepOrLock: Bool = false`，使用既有 `value(_:default:)` 兼容旧 JSON 并拒绝显式 `null`。
- `ClipboardController`:
  - 新增 `autoClearTask: Task<Void, Never>?`、`autoClearTargetChangeCount: Int?`、`autoClearLastSelfClearCount: Int?`、`autoClearGeneration: UInt64`。
  - 复用既有剪贴板采样周期（当采集关闭或暂停时，UI 明确提示延时自动清空仅在监控活跃期间自动重设）；检测到外部新写入（`changeCount != autoClearLastSelfClearCount`）或开启/保存延时设置时，取消旧任务、记录 `targetChangeCount = changeCount`、启动单次 `Task.sleep`；到期时若 `pasteboard.changeCount == targetChangeCount`，调用 `let cleared = pasteboard.clearContents()` 并写入 `autoClearLastSelfClearCount = cleared` 与 `baseline = cleared`（防自身清空重 arm，且**绝不修改 `entries` 或 SQLite 历史**）。说明窄 TOCTOU 竞态边界。
  - 休眠/锁屏清空：仅在 `autoClearOnSleepOrLock == true` 时分别响应 `NSWorkspace.willSleepNotification`、`NSWorkspace.screensDidSleepNotification`、`DistributedNotificationCenter.default()` 的 `com.apple.screenIsLocked` 与 `NSWorkspace.sessionDidResignActiveNotification`（`shutdown()` 注销全部订阅）。
- `ClipboardPanel.swift`: 在 `.transform` 动作页当 `URLCleanerEngine.clean(text)?.didChange == true` 时提供「净化链接（移除 N 个参数）」按钮；前置经过 `ClipboardSecretScanner` 复检（命中敏感规则则拒绝/提示确认）；明确标注 `.applyTransform` 走常规 `deliver(...)` 复制路径（不附带 transient/concealed 标记）。

#### 统一快捷键总览（`DevPilotShortcutSettings.swift`、`AlfredCommandCoordinator.swift`）
- `AlfredCommandCoordinator` 新增只读方法：`func workflowShortcutSummaries() -> [WorkflowShortcutSummary]`（含 `id`, `title`, `keyword`, `shortcutTitle`, `isRegistered`, `errorMessage`）。
- `DevPilotShortcutSettings` 新增可选参数（默认 `nil`，`V21SettingsFixtures` 零改动）：
  - `windowLayout: WindowLayoutCoordinator? = nil`
  - `onOpenWindowLayoutSettings: (@MainActor () -> Void)? = nil`
  - `onOpenWorkflowSettings: (@MainActor () -> Void)? = nil`
- **响应性要求**：将可选 `windowLayout` 解包传递给内部私有子视图 `WindowLayoutShortcutsOverviewSection(@ObservedObject var coordinator: WindowLayoutCoordinator, @ObservedObject var store: WindowLayoutPreferencesStore)`，确保快捷键变更/冲突/注册态实时刷新！
- 增加搜索过滤框与冲突汇总横幅，分组展示：全局启动器（保留原录制与遮罩） / 窗口布局快捷键 / 工作流快捷键 / 面板内快捷键。

#### 窗口循环、极简预设与组替换事务（`GlobalHotKeyRegistry.swift`、`WindowLayoutCoordinator.swift`、`WindowLayoutSettingsView.swift`）
- `GlobalHotKeyRegistry`: 新增窗口布局组替换事务方法 `replaceWindowLayoutGroup(picker:bindings:)`：
  1. 内部唯一性与校验全通过；
  2. 先注册全部新增/变更组合键（保持旧组合键继续活跃）；
  3. 任一失败立即注销本次新注册项，旧组合键零损失并返回具体冲突错误；
  4. 交由 `WindowLayoutCoordinator` 调用 `store.save(next)`，若保存失败亦回滚新注册项；
  5. 仅在落盘提交成功后释放被移除的旧组合键。
- `WindowLayoutCoordinator`:
  - `cycleByWindow: [WindowLayoutWindowKey: WindowLayoutCycleState]` 替换旧 `CycleMemory`（分离 `attemptedStepIndex` 与 `settledRect`）。
  - 执行布局时调用 `WindowLayoutGeometry.effectiveTargetSpec(...)`；即使 `1/4` 因最小尺寸限制被拒绝/夹紧，仍更新 `attemptedStepIndex` 并将 `settledRect` 设为当前未变动实际帧（使下次连按比对 `currentRect` 命中误差 `<= 8pt` 而继续推进游标，不会误归零到 step 0）。
  - 新增 `applyMinimalCyclePreset() -> Bool`（`cycleMode = .quarters`, `pickerShortcut = .minimalCyclePicker`, `bindings = .minimalCycleBindings`）与 `applyFullMagnetPreset() -> Bool`（`bindings = .defaultBindings`, `pickerShortcut = .defaultPicker`），全部走组替换事务。
- `WindowLayoutSettingsView`:
  - 用 `Picker` 绑定 `cycleMode`（关闭 / 三分循环 / 四分+居中全循环），取代孤立旧开关避免双真源。
  - 在快捷键卡片顶部放置两个一键按钮：**「极简循环预设（仅 7 键）」** 与 **「完整 Magnet 预设（17 键）」**（提示可按需追加 `⌃⌥⌘→` 移到下一屏）。

#### 最小接线（`ServiceMenuView.swift`、`SettingsWindowController.swift`、`AlfredCommandCoordinator.swift`、`MacDevPilotApp.swift`）
- `ServiceMenuView`: 新增可选 `keepAwakeQuickCard: (() -> AnyView)? = nil`（默认 `nil`，渲染在弹窗顶部或独立可选 Tab 中，不破坏任何既有 harness；优先用顶部可折叠紧凑卡片或在 `windowLayoutQuickBar` 上方渲染，避免改变原有 3-tab 宽度约束）。
- `SettingsWindowController` / `SettingsView`: 新增 `SettingsPane.keepAwake = "防休眠"` 与可选 `keepAwakeSettingsBuilder: (() -> AnyView)? = nil`（默认 `nil`）。
- `AlfredCommandCoordinator`: 在 `.clipboardSearch`（非 `clipboardSearchLocked`）内联处理 `/awake`（`KeepAwakeCommandParser`）与 `cleanurl `（`URLCleanerEngine`），通过可选回调 `keepAwakeStatusProvider` / `onKeepAwakeCommand` 解耦。
- `MacDevPilotApp`: 构造 `KeepAwakeController`，接入 `ServiceMenuView`、`SettingsWindowController`、`AlfredCommandCoordinator`、`DevPilotShortcutSettings`、`MenuBarIcon` 徽章与 `shutdown()`。

---

## 3. Phase B 严格互斥文件所有权矩阵

| 角色 | 独家拥有文件（不得越界编辑） | 职责 |
| --- | --- | --- |
| **`core-eng`** | `Packages/DevPilotCore/Sources/DevPilotCore/KeepAwakeModels.swift`（新）<br>`Packages/DevPilotCore/Sources/DevPilotCore/URLCleanerEngine.swift`（新）<br>`Packages/DevPilotCore/Sources/DevPilotCore/WindowLayoutModels.swift`<br>`Packages/DevPilotCore/Sources/DevPilotCore/WindowLayoutShortcut.swift`<br>`Packages/DevPilotCore/Sources/DevPilotCore/WindowLayoutGeometry.swift`<br>`Packages/DevPilotCore/Sources/DevPilotCore/WindowLayoutPreferences.swift`<br>`Packages/DevPilotCore/Tests/DevPilotCoreTests/PackACoreTests.swift`（新）<br>`Packages/DevPilotCore/Tests/DevPilotCoreTests/WindowLayoutTests.swift` | 全部纯 Swift 6 Core 模型、解析器、URL 净化、循环序列、向后兼容 JSON 校验与单元测试 |
| **`app-eng`** | `Apps/MacDevPilot/KeepAwakeController.swift`（新）<br>`Apps/MacDevPilot/KeepAwakeViews.swift`（新）<br>`Apps/MacDevPilot/GlobalHotKeyRegistry.swift`<br>`Apps/MacDevPilot/ClipboardPasteboard.swift`<br>`Apps/MacDevPilot/ClipboardPreferences.swift`<br>`Apps/MacDevPilot/ClipboardController.swift`<br>`Apps/MacDevPilot/ClipboardSettingsView.swift`<br>`Apps/MacDevPilot/ClipboardPanel.swift`<br>`Apps/MacDevPilot/DevPilotShortcutSettings.swift`<br>`Apps/MacDevPilot/WindowLayoutCoordinator.swift`<br>`Apps/MacDevPilot/WindowLayoutSettingsView.swift`<br>`Apps/MacDevPilot/ServiceMenuView.swift`<br>`Apps/MacDevPilot/SettingsWindowController.swift`<br>`Apps/MacDevPilot/AlfredCommandCoordinator.swift`<br>`Apps/MacDevPilot/MacDevPilotApp.swift`<br>`MacDevPilot.xcodeproj/project.pbxproj`（唯一编辑者） | Keep Awake 公开 IOKit 后端与 UI、组替换热键事务、剪贴板自动清空与 URL 净化动作、统一快捷键总览、窗口极简预设接线、Xcode 工程登记 |
| **`verifier`** | `Tests/NativePackAHarness/*`（新）<br>`scripts/verify-pack-a.py`（新） | 隔离 Fake-backed 验证全部新特性、Dark/Light 截图检查、既有回归与双架构 build/bundle/smoke |
| **`red-team`** | `docs/mac-devpilot/desktop-assistant-audit/pack-a-*.md` | Pattern 11 设计审计 & Pattern 05 实现只读审计 |
| **`architect`** | `.trellis/tasks/12-29-macdevpilot-pack-a-quick-tools/*` | 维护任务 PRD/design/implement 文档一致性 |

> 严禁修改：`Packages/DevPilotPetKit/`、`Apps/MacDevPilot/Pet*.swift`、`BuiltInToolsEngine.swift`、`WorkflowContracts.swift`。

---

## 4. 回滚与降级说明

- **Keep Awake**：默认未激活，用户关闭/停止或 App 退出时同步释放全部 IOKit 断言与电源通知源，无系统残留文件（零 `sudoers`）。
- **剪贴板自动清空**：默认 `.off` + `false`，且只清空系统剪贴板、不删历史数据库。
- **URL 净化**：纯函数按需调用，不修改任何后台状态。
- **WindowLayout**：向前升级兼容旧版配置（无 `cycleMode` 时按 `sideRepeatCyclesThirds` 推导），不支持旧版二进制降级读取含 `cycleMode`/键码 `51` 的新配置；组替换热键事务确保冲突或保存失败零半更新态；所有新 DI 参数默认 `nil`，现有 harness 与视图零破坏。
