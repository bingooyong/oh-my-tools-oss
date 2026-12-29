import AppKit
import ApplicationServices
import CoreGraphics
import Darwin
import DevPilotCore
import Foundation

// MARK: - Sendable Handle & Value Contracts

/// Opaque cross-isolation handle referencing an `AXUIElement` owned exclusively by
/// `WindowLayoutAXExecutor`. No `AXUIElement` ever crosses the executor boundary.
struct WindowLayoutTargetHandle: Hashable, Sendable {
  let id: UUID

  init(id: UUID = UUID()) {
    self.id = id
  }
}

struct WindowLayoutAppInfo: Equatable, Sendable {
  let pid: Int32
  let bundleIdentifier: String?
  let localizedName: String?
  let isRegularPolicy: Bool
  let isHidden: Bool
  let isTerminated: Bool
  let isSelf: Bool
}

struct WindowLayoutCapturedTarget: Equatable, Sendable {
  let handle: WindowLayoutTargetHandle
  let pid: Int32
  let bundleIdentifier: String?
  let applicationName: String?
  let incarnation: WindowLayoutProcessIncarnation?
  let windowID: UInt32?
  let preCaptureFrame: WindowLayoutRect
  let displayTopologyGeneration: UInt64
  let presentationGeneration: UInt64

  var historyKey: WindowLayoutWindowKey? {
    WindowLayoutWindowKey.make(process: incarnation, windowID: windowID)
  }
}

enum WindowLayoutCaptureResult: Equatable, Sendable {
  case captured(WindowLayoutCapturedTarget)
  case rejected(String)
}

enum WindowLayoutEUIReadState: Equatable, Sendable {
  case enabled
  case disabled
  case unsupported
  case error(Int32)
}

enum WindowLayoutEUIRestoreStatus: Equatable, Sendable {
  case restored
  case skippedNotFlipped
  case skippedStillOwned
  case skippedProcessMismatch
  case skippedUnsupported
  case unverified(Int32?)
}

enum WindowLayoutApplyOutcome: Equatable, Sendable {
  case applied(
    actualRect: WindowLayoutRect,
    preOpRect: WindowLayoutRect,
    euiRestore: WindowLayoutEUIRestoreStatus?
  )
  case partiallyApplied(
    lastObservedRect: WindowLayoutRect,
    preOpRect: WindowLayoutRect,
    reason: String,
    reverted: Bool,
    euiRestore: WindowLayoutEUIRestoreStatus?
  )
  case failedUnchanged(
    reason: String,
    euiRestore: WindowLayoutEUIRestoreStatus?
  )
  case cancelled
}

// MARK: - Protocol Seams (for Fake AX / System Injection in Harnesses)

protocol WindowLayoutAXBackend: AnyObject, Sendable {
  func isAccessibilityTrusted(prompt: Bool) -> Bool
  func readDisplays(reserveStageManagerStrip: Bool) -> [WindowLayoutDisplay]
  func captureTargetSync(
    app: WindowLayoutAppInfo,
    displayTopologyGeneration: UInt64,
    presentationGeneration: UInt64,
    ignoredBundleIDs: Set<String>,
    menuBarTopY: Double
  ) -> WindowLayoutCaptureResult
  func captureTargetAsync(
    app: WindowLayoutAppInfo,
    displayTopologyGeneration: UInt64,
    presentationGeneration: UInt64,
    ignoredBundleIDs: Set<String>,
    menuBarTopY: Double
  ) async -> WindowLayoutCaptureResult
  func retainHandle(_ handle: WindowLayoutTargetHandle)
  func releaseHandle(_ handle: WindowLayoutTargetHandle)
  func releaseAllHandles()
  func applyLayout(
    target: WindowLayoutCapturedTarget,
    spec: WindowLayoutTargetSpec,
    targetRect: WindowLayoutRect,
    restoreReference: WindowLayoutRect?,
    menuBarTopY: Double,
    ignoredBundleIDs: Set<String>,
    isTopologyValid: @escaping @Sendable () -> Bool,
    shouldCancel: @escaping @Sendable () -> Bool
  ) async -> WindowLayoutApplyOutcome
  func liveWindowKeys(from candidates: Set<WindowLayoutWindowKey>) -> Set<WindowLayoutWindowKey>
  func handleProcessTerminated(pid: Int32)
  func releaseAllEUILeases()
  func shutdown()
}

extension WindowLayoutAXBackend {
  func captureTargetAsync(
    app: WindowLayoutAppInfo,
    displayTopologyGeneration: UInt64,
    presentationGeneration: UInt64,
    ignoredBundleIDs: Set<String>,
    menuBarTopY: Double
  ) async -> WindowLayoutCaptureResult {
    captureTargetSync(
      app: app,
      displayTopologyGeneration: displayTopologyGeneration,
      presentationGeneration: presentationGeneration,
      ignoredBundleIDs: ignoredBundleIDs,
      menuBarTopY: menuBarTopY
    )
  }
}

@MainActor
protocol WindowLayoutSystemAppProviding: AnyObject {
  func frontmostApp() -> WindowLayoutAppInfo?
  func app(for pid: Int32) -> WindowLayoutAppInfo?
  func runningRegularApps() -> [WindowLayoutAppInfo]
  func activate(pid: Int32) -> Bool
  func openAccessibilitySettings() -> Bool
  func isReduceMotionEnabled() -> Bool
}

@MainActor
final class SystemWindowLayoutAppProvider: WindowLayoutSystemAppProviding {
  func frontmostApp() -> WindowLayoutAppInfo? {
    NSWorkspace.shared.frontmostApplication.map(Self.mapApp)
  }

  func app(for pid: Int32) -> WindowLayoutAppInfo? {
    NSRunningApplication(processIdentifier: pid).map(Self.mapApp)
  }

  func runningRegularApps() -> [WindowLayoutAppInfo] {
    let selfPID = getpid()
    let selfBundle = Bundle.main.bundleIdentifier
    return NSWorkspace.shared.runningApplications
      .filter {
        $0.activationPolicy == .regular
          && !$0.isTerminated
          && $0.processIdentifier != selfPID
          && ($0.bundleIdentifier == nil || $0.bundleIdentifier != selfBundle)
      }
      .map(Self.mapApp)
      .sorted { lhs, rhs in
        (lhs.localizedName ?? lhs.bundleIdentifier ?? "")
          .localizedCaseInsensitiveCompare(rhs.localizedName ?? rhs.bundleIdentifier ?? "")
          == .orderedAscending
      }
  }

  func activate(pid: Int32) -> Bool {
    guard let app = NSRunningApplication(processIdentifier: pid), !app.isTerminated else {
      return false
    }
    NSApp.yieldActivation(to: app)
    return app.activate(from: .current, options: [])
  }

  func openAccessibilitySettings() -> Bool {
    guard
      let url = URL(
        string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
    else { return false }
    return NSWorkspace.shared.open(url)
  }

  func isReduceMotionEnabled() -> Bool {
    NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
  }

  static func mapApp(_ app: NSRunningApplication) -> WindowLayoutAppInfo {
    let selfPID = getpid()
    let selfBundle = Bundle.main.bundleIdentifier
    let bundleID = app.bundleIdentifier
    let isSelf = app.processIdentifier == selfPID || (selfBundle != nil && bundleID == selfBundle)
    return WindowLayoutAppInfo(
      pid: app.processIdentifier,
      bundleIdentifier: bundleID,
      localizedName: app.localizedName,
      isRegularPolicy: app.activationPolicy == .regular,
      isHidden: app.isHidden,
      isTerminated: app.isTerminated,
      isSelf: isSelf
    )
  }
}

// MARK: - Public-API Helpers (CG Window Matching, Process Incarnation, Whitelist)

struct WindowLayoutCGWindowDescriptor: Equatable, Sendable {
  let windowID: UInt32
  let ownerPID: Int32
  let layer: Int
  let cgBounds: WindowLayoutRect // Quartz top-left origin coordinates
}

enum WindowLayoutCGWindowMatcher {
  static let defaultTolerance: Double = 2.0

  static func matchUniqueNormalWindow(
    appKitFrame: WindowLayoutRect,
    ownerPID: Int32,
    cgWindows: [WindowLayoutCGWindowDescriptor],
    menuBarTopY: Double,
    tolerance: Double = defaultTolerance
  ) -> (windowID: UInt32?, layer: Int?, matchCount: Int, hasNonZeroLayerMatch: Bool) {
    let expectedAX = WindowLayoutGeometry.appKitToAX(appKitFrame, menuBarTopY: menuBarTopY)
    var normalMatches: [UInt32] = []
    var nonZeroMatchLayer: Int?

    for window in cgWindows where window.ownerPID == ownerPID {
      let matches =
        abs(window.cgBounds.x - expectedAX.x) <= tolerance
        && abs(window.cgBounds.y - expectedAX.y) <= tolerance
        && abs(window.cgBounds.width - expectedAX.width) <= tolerance
        && abs(window.cgBounds.height - expectedAX.height) <= tolerance
      guard matches else { continue }
      if window.layer == Int(kCGNormalWindowLevel) {
        normalMatches.append(window.windowID)
      } else if nonZeroMatchLayer == nil {
        nonZeroMatchLayer = window.layer
      }
    }

    if normalMatches.count == 1 {
      return (normalMatches[0], Int(kCGNormalWindowLevel), 1, nonZeroMatchLayer != nil)
    }
    if normalMatches.count > 1 {
      // Ambiguous same-bounds normal windows: never guess a window ID.
      return (nil, Int(kCGNormalWindowLevel), normalMatches.count, nonZeroMatchLayer != nil)
    }
    if let nonZeroMatchLayer {
      return (nil, nonZeroMatchLayer, 0, true)
    }
    return (nil, nil, 0, false)
  }

  static func currentOnScreenWindows() -> [WindowLayoutCGWindowDescriptor] {
    copyWindows(options: [.optionOnScreenOnly, .excludeDesktopElements])
  }

  /// Includes off-Space and minimized windows so pruning never drops undo history for live windows.
  static func currentAllWindows() -> [WindowLayoutCGWindowDescriptor] {
    copyWindows(options: [.optionAll, .excludeDesktopElements])
  }

  private static func copyWindows(options: CGWindowListOption) -> [WindowLayoutCGWindowDescriptor] {
    guard
      let rawList = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]]
    else {
      return []
    }
    var results: [WindowLayoutCGWindowDescriptor] = []
    results.reserveCapacity(rawList.count)
    for info in rawList {
      guard let pidNumber = info[kCGWindowOwnerPID as String] as? NSNumber,
        let layerNumber = info[kCGWindowLayer as String] as? NSNumber,
        let idNumber = info[kCGWindowNumber as String] as? NSNumber,
        let boundsDict = info[kCGWindowBounds as String] as? NSDictionary,
        let bounds = CGRect(dictionaryRepresentation: boundsDict)
      else {
        continue
      }
      let rect = WindowLayoutRect(
        x: Double(bounds.origin.x),
        y: Double(bounds.origin.y),
        width: Double(bounds.size.width),
        height: Double(bounds.size.height)
      )
      guard rect.isValidPositiveSize else { continue }
      results.append(
        WindowLayoutCGWindowDescriptor(
          windowID: idNumber.uint32Value,
          ownerPID: pidNumber.int32Value,
          layer: layerNumber.intValue,
          cgBounds: rect
        ))
    }
    return results
  }
}

enum WindowLayoutProcessIncarnationResolver {
  /// Resolves a process incarnation via `proc_pidinfo(PROC_PIDTBSDINFO)` first, then
  /// `launchDate` fallback, and finally `nil` (never a `0` sentinel).
  static func resolve(
    pid: Int32,
    kernelStartMicros: (Int32) -> UInt64? = kernelStartTimeMicros,
    fallbackLaunchDate: (Int32) -> Date? = runningAppLaunchDate
  ) -> WindowLayoutProcessIncarnation? {
    guard pid > 0 else { return nil }
    if let micros = kernelStartMicros(pid), micros > 0,
      let incarnation = WindowLayoutProcessIncarnation(pid: pid, launchTimeMicros: micros)
    {
      return incarnation
    }
    if let date = fallbackLaunchDate(pid) {
      let raw = date.timeIntervalSince1970 * 1_000_000.0
      if raw.isFinite, raw >= 1.0, raw < Double(UInt64.max) {
        let micros = UInt64(raw)
        if let incarnation = WindowLayoutProcessIncarnation(pid: pid, launchTimeMicros: micros) {
          return incarnation
        }
      }
    }
    return nil
  }

  static func kernelStartTimeMicros(pid: Int32) -> UInt64? {
    guard pid > 0 else { return nil }
    var info = proc_bsdinfo()
    let expectedSize = Int32(MemoryLayout<proc_bsdinfo>.stride)
    let copied = proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, expectedSize)
    guard copied == expectedSize else { return nil }
    let sec = info.pbi_start_tvsec
    let usec = info.pbi_start_tvusec
    guard sec > 0 || usec > 0 else { return nil }
    let (secMicros, overflow) = sec.multipliedReportingOverflow(by: 1_000_000)
    guard !overflow else { return nil }
    let (total, addOverflow) = secMicros.addingReportingOverflow(usec)
    guard !addOverflow, total > 0 else { return nil }
    return total
  }

  static func runningAppLaunchDate(pid: Int32) -> Date? {
    NSRunningApplication(processIdentifier: pid)?.launchDate
  }
}

struct WindowLayoutRoleSnapshot: Equatable, Sendable {
  let role: String?
  let roleError: Int32?
  let subrole: String?
  let subroleError: Int32?
  let modal: Bool?
  let modalError: Int32?
  let minimized: Bool?
  let minimizedError: Int32?
  let fullScreen: Bool?
  let fullScreenError: Int32?
  let cgLayer: Int?
  let hasNonZeroLayerMatch: Bool
  let positionSettable: Bool
  let sizeSettable: Bool
  let frame: WindowLayoutRect?

  init(
    role: String?,
    roleError: Int32?,
    subrole: String?,
    subroleError: Int32?,
    modal: Bool?,
    modalError: Int32?,
    minimized: Bool?,
    minimizedError: Int32?,
    fullScreen: Bool?,
    fullScreenError: Int32?,
    cgLayer: Int?,
    hasNonZeroLayerMatch: Bool = false,
    positionSettable: Bool,
    sizeSettable: Bool,
    frame: WindowLayoutRect?
  ) {
    self.role = role
    self.roleError = roleError
    self.subrole = subrole
    self.subroleError = subroleError
    self.modal = modal
    self.modalError = modalError
    self.minimized = minimized
    self.minimizedError = minimizedError
    self.fullScreen = fullScreen
    self.fullScreenError = fullScreenError
    self.cgLayer = cgLayer
    self.hasNonZeroLayerMatch = hasNonZeroLayerMatch
    self.positionSettable = positionSettable
    self.sizeSettable = sizeSettable
    self.frame = frame
  }
}

enum WindowLayoutTargetValidator {
  static let systemExcludedBundleIDs: Set<String> = [
    "com.apple.dock",
    "com.apple.PIPAgent",
    "com.apple.notificationcenterui",
    "com.apple.loginwindow",
    "com.apple.WindowManager",
    "com.apple.screencaptureui",
  ]

  static func validateApp(
    _ app: WindowLayoutAppInfo,
    ignoredBundleIDs: Set<String>
  ) -> String? {
    guard !app.isSelf else { return "不能操作 DevPilot 自身窗口" }
    guard app.isRegularPolicy else { return "当前前台不是普通应用窗口" }
    guard !app.isHidden else { return "目标应用处于隐藏状态" }
    guard !app.isTerminated else { return "目标应用已退出" }
    if let bundleID = app.bundleIdentifier {
      if systemExcludedBundleIDs.contains(bundleID) {
        return "不能操作受保护的系统窗口"
      }
      if ignoredBundleIDs.contains(bundleID) {
        return "该应用已在忽略列表中"
      }
    }
    return nil
  }

  /// Fail-closed whitelist validator. Any unreadable or non-standard attribute rejects the target.
  static func validateWindow(_ snapshot: WindowLayoutRoleSnapshot) -> String? {
    guard snapshot.roleError == nil, snapshot.role == (kAXWindowRole as String) else {
      return "目标元素不是标准窗口（\(snapshot.role ?? "未知角色")）"
    }
    guard snapshot.subroleError == nil, snapshot.subrole == (kAXStandardWindowSubrole as String)
    else {
      return "暂不支持调整对话框或浮动面板（\(snapshot.subrole ?? "未知子角色")）"
    }
    if let error = snapshot.modalError, !isBenignAbsentError(error) {
      return "无法确认窗口模态状态"
    }
    if snapshot.modal == true {
      return "不能调整模态窗口"
    }
    if let error = snapshot.minimizedError, !isBenignAbsentError(error) {
      return "无法确认窗口最小化状态"
    }
    if snapshot.minimized == true {
      return "窗口已最小化"
    }
    if let error = snapshot.fullScreenError, !isBenignAbsentError(error) {
      return "无法确认窗口全屏状态"
    }
    if snapshot.fullScreen == true {
      return "不能调整原生全屏窗口"
    }
    if snapshot.hasNonZeroLayerMatch {
      return "检测到同位置非普通层级窗口，已拒绝调整"
    }
    guard snapshot.cgLayer == Int(kCGNormalWindowLevel) else {
      return "仅支持调整普通层级窗口"
    }
    guard let frame = snapshot.frame, frame.isValidPositiveSize else {
      return "无法读取目标窗口位置或尺寸"
    }
    guard frame.width >= WindowLayoutGeometry.minimumDimension,
      frame.height >= WindowLayoutGeometry.minimumDimension
    else {
      return "窗口尺寸过小，已跳过调整"
    }
    guard snapshot.positionSettable && snapshot.sizeSettable else {
      return "目标窗口不支持修改位置或尺寸"
    }
    return nil
  }

  static func isBenignAbsentError(_ raw: Int32) -> Bool {
    raw == AXError.noValue.rawValue || raw == AXError.attributeUnsupported.rawValue
  }
}

// MARK: - Instance-Scoped Owner-Token Idempotent EUI Lease Store

/// Tracks `AXEnhancedUserInterface` suspension leases keyed strictly by process incarnation
/// (`pid + launchTimeMicros > 0`).
///
/// Only operations that observe `.enabled` and successfully flip it to `false` record
/// `originalFlippedFromTrue = true`. Concurrent operations hold independent owner tokens;
/// cancelling one operation never restores EUI while another token remains active.
struct WindowLayoutEUILeaseStore: Sendable {
  struct Entry: Sendable {
    let originalFlippedFromTrue: Bool
    var owners: Set<UUID>
  }

  private var entries: [WindowLayoutProcessIncarnation: Entry] = [:]

  var activeIncarnations: Set<WindowLayoutProcessIncarnation> {
    Set(entries.keys)
  }

  func ownerCount(for incarnation: WindowLayoutProcessIncarnation) -> Int {
    entries[incarnation]?.owners.count ?? 0
  }

  mutating func acquire(
    token: UUID,
    incarnation: WindowLayoutProcessIncarnation,
    readState: () -> WindowLayoutEUIReadState,
    writeEnabled: (Bool) -> Int32
  ) {
    if var existing = entries[incarnation] {
      existing.owners.insert(token)
      entries[incarnation] = existing
      return
    }
    let state = readState()
    guard state == .enabled else {
      // Distinguish `.disabled` / `.unsupported` / `.error` — never flip or restore.
      entries[incarnation] = Entry(originalFlippedFromTrue: false, owners: [token])
      return
    }
    let writeStatus = writeEnabled(false)
    // R2-H2: Record `originalFlippedFromTrue = true` immediately upon issuing `writeEnabled(false)`
    // unless it failed definitively before delivery (`.invalidUIElement` / `.attributeUnsupported`
    // / `.illegalArgument` / `.noValue`), so a cancel or deadline during readback still guarantees
    // EUI restoration on lease release. On macOS 27 `.cannotComplete` can still take effect.
    let definitivePreDeliveryFailure =
      writeStatus == AXError.invalidUIElement.rawValue
      || writeStatus == AXError.attributeUnsupported.rawValue
      || writeStatus == AXError.illegalArgument.rawValue
      || writeStatus == AXError.noValue.rawValue
    let afterFlip = readState()
    let flipped: Bool
    if afterFlip == .disabled {
      flipped = true
    } else if afterFlip == .enabled || afterFlip == .unsupported {
      flipped = false
    } else {
      // Readback errored (e.g. cancelled / deadline expired): assume flip may have taken effect
      // unless the write itself failed definitively before delivery.
      flipped = !definitivePreDeliveryFailure
    }
    entries[incarnation] = Entry(originalFlippedFromTrue: flipped, owners: [token])
  }

  mutating func release(
    token: UUID,
    incarnation: WindowLayoutProcessIncarnation,
    isSameLiveIncarnation: (WindowLayoutProcessIncarnation) -> Bool,
    readState: () -> WindowLayoutEUIReadState,
    writeEnabled: (Bool) -> Int32
  ) -> WindowLayoutEUIRestoreStatus {
    guard var entry = entries[incarnation], entry.owners.remove(token) != nil else {
      return .skippedNotFlipped
    }
    if !entry.owners.isEmpty {
      entries[incarnation] = entry
      return .skippedStillOwned
    }
    entries.removeValue(forKey: incarnation)
    guard entry.originalFlippedFromTrue else {
      return .skippedNotFlipped
    }
    guard isSameLiveIncarnation(incarnation) else {
      return .skippedProcessMismatch
    }
    let status = writeEnabled(true)
    let readback = readState()
    if readback == .enabled {
      return .restored
    }
    if readback == .unsupported {
      return .skippedUnsupported
    }
    if case .error(let err) = readback {
      return .unverified(err)
    }
    return .unverified(status)
  }

  mutating func removeProcess(pid: Int32) {
    entries = entries.filter { $0.key.pid != pid }
  }

  mutating func removeAll(
    isSameLiveIncarnation: (WindowLayoutProcessIncarnation) -> Bool,
    readState: (WindowLayoutProcessIncarnation) -> WindowLayoutEUIReadState,
    writeEnabled: (WindowLayoutProcessIncarnation, Bool) -> Int32
  ) {
    let snapshot = entries
    entries.removeAll()
    for (incarnation, entry) in snapshot where entry.originalFlippedFromTrue {
      guard isSameLiveIncarnation(incarnation) else { continue }
      _ = writeEnabled(incarnation, true)
      _ = readState(incarnation)
    }
  }
}

// MARK: - Production Off-MainActor Serial AX Executor

/// Owns every `AXUIElement` behind a dedicated serial queue and exposes only `Sendable`
/// `WindowLayoutTargetHandle` values. Never mutates the system-wide AX timeout.
final class WindowLayoutAXExecutor: WindowLayoutAXBackend, @unchecked Sendable {
  private static let perElementTimeout: Float = 0.35
  private static let wholeOperationBudget: TimeInterval = 1.2
  private static let settleDelay: TimeInterval = 0.15
  private static let maxSettleAttempts = 2
  private static let maxApplyAttempts = 3
  private static let enhancedUIAttribute = "AXEnhancedUserInterface"
  private static let fullScreenAttribute = "AXFullScreen"

  private struct HandleRecord {
    let element: AXUIElement
    let appElement: AXUIElement
    let pid: Int32
    let bundleIdentifier: String?
    let incarnation: WindowLayoutProcessIncarnation?
    var refCount: Int
  }

  private let queue = DispatchQueue(
    label: "com.bingooyong.mac-devpilot.window-layout-ax", qos: .userInteractive)
  // All mutable state below is strictly confined to `queue`.
  private var handles: [UUID: HandleRecord] = [:]
  private var euiLeases = WindowLayoutEUILeaseStore()
  private var isShutDown = false

  func isAccessibilityTrusted(prompt: Bool) -> Bool {
    if prompt {
      let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
      return AXIsProcessTrustedWithOptions(options)
    }
    return AXIsProcessTrusted()
  }

  func readDisplays(reserveStageManagerStrip: Bool) -> [WindowLayoutDisplay] {
    let screens = NSScreen.screens
    let shouldReserveStrip = reserveStageManagerStrip && isStageManagerStripVisible()
    var displays: [WindowLayoutDisplay] = []
    displays.reserveCapacity(screens.count)
    for screen in screens {
      guard
        let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
      else { continue }
      let frame = WindowLayoutRect(
        x: Double(screen.frame.origin.x),
        y: Double(screen.frame.origin.y),
        width: Double(screen.frame.size.width),
        height: Double(screen.frame.size.height)
      )
      var visible = WindowLayoutRect(
        x: Double(screen.visibleFrame.origin.x),
        y: Double(screen.visibleFrame.origin.y),
        width: Double(screen.visibleFrame.size.width),
        height: Double(screen.visibleFrame.size.height)
      )
      if shouldReserveStrip {
        let onTrailing = isDockOnLeft(screen: screen)
        visible = WindowLayoutDisplay.reservingStageManagerStrip(
          in: visible, onTrailingEdge: onTrailing)
      }
      displays.append(WindowLayoutDisplay(id: number.uint32Value, frame: frame, visibleFrame: visible))
    }
    return WindowLayoutGeometry.normalizeDisplays(displays)
  }

  func captureTargetSync(
    app: WindowLayoutAppInfo,
    displayTopologyGeneration: UInt64,
    presentationGeneration: UInt64,
    ignoredBundleIDs: Set<String>,
    menuBarTopY: Double
  ) -> WindowLayoutCaptureResult {
    if let appError = WindowLayoutTargetValidator.validateApp(
      app, ignoredBundleIDs: ignoredBundleIDs)
    {
      return .rejected(appError)
    }
    return queue.sync {
      self.captureTargetOnQueue(
        app: app,
        displayTopologyGeneration: displayTopologyGeneration,
        presentationGeneration: presentationGeneration,
        ignoredBundleIDs: ignoredBundleIDs,
        menuBarTopY: menuBarTopY
      )
    }
  }

  func captureTargetAsync(
    app: WindowLayoutAppInfo,
    displayTopologyGeneration: UInt64,
    presentationGeneration: UInt64,
    ignoredBundleIDs: Set<String>,
    menuBarTopY: Double
  ) async -> WindowLayoutCaptureResult {
    if let appError = WindowLayoutTargetValidator.validateApp(
      app, ignoredBundleIDs: ignoredBundleIDs)
    {
      return .rejected(appError)
    }
    return await withCheckedContinuation { continuation in
      queue.async { [weak self] in
        guard let self else {
          continuation.resume(returning: .rejected("窗口布局已关闭"))
          return
        }
        continuation.resume(
          returning: self.captureTargetOnQueue(
            app: app,
            displayTopologyGeneration: displayTopologyGeneration,
            presentationGeneration: presentationGeneration,
            ignoredBundleIDs: ignoredBundleIDs,
            menuBarTopY: menuBarTopY
          ))
      }
    }
  }

  private func captureTargetOnQueue(
    app: WindowLayoutAppInfo,
    displayTopologyGeneration: UInt64,
    presentationGeneration: UInt64,
    ignoredBundleIDs: Set<String>,
    menuBarTopY: Double
  ) -> WindowLayoutCaptureResult {
    dispatchPrecondition(condition: .onQueue(queue))
    guard !isShutDown else { return .rejected("窗口布局已关闭") }
    let deadline = ProcessInfo.processInfo.systemUptime + Self.wholeOperationBudget
    let appElement = AXUIElementCreateApplication(app.pid)
    guard clampTimeout(appElement, deadline: deadline) else { return .rejected("读取目标窗口超时") }

    var focusedRef: CFTypeRef?
    let focusedStatus = AXUIElementCopyAttributeValue(
      appElement, kAXFocusedWindowAttribute as CFString, &focusedRef)
    guard focusedStatus == .success, let focusedRef,
      CFGetTypeID(focusedRef) == AXUIElementGetTypeID()
    else {
      return .rejected("目标应用当前没有可调整的聚焦窗口")
    }
    let windowElement = unsafeDowncast(focusedRef, to: AXUIElement.self)
    guard clampTimeout(windowElement, deadline: deadline) else { return .rejected("读取目标窗口超时") }

    let cgWindows = WindowLayoutCGWindowMatcher.currentOnScreenWindows()
    let snapshot = readRoleSnapshot(
      windowElement: windowElement,
      ownerPID: app.pid,
      cgWindows: cgWindows,
      menuBarTopY: menuBarTopY,
      deadline: deadline
    )
    guard hasBudget(until: deadline) else { return .rejected("读取目标窗口超时") }
    if let rejection = WindowLayoutTargetValidator.validateWindow(snapshot.role) {
      return .rejected(rejection)
    }
    guard let frame = snapshot.role.frame else {
      return .rejected("无法读取窗口坐标")
    }
    let incarnation = WindowLayoutProcessIncarnationResolver.resolve(pid: app.pid)
    let handle = WindowLayoutTargetHandle()
    handles[handle.id] = HandleRecord(
      element: windowElement,
      appElement: appElement,
      pid: app.pid,
      bundleIdentifier: app.bundleIdentifier,
      incarnation: incarnation,
      refCount: 1
    )
    return .captured(
      WindowLayoutCapturedTarget(
        handle: handle,
        pid: app.pid,
        bundleIdentifier: app.bundleIdentifier,
        applicationName: app.localizedName,
        incarnation: incarnation,
        windowID: snapshot.windowID,
        preCaptureFrame: frame,
        displayTopologyGeneration: displayTopologyGeneration,
        presentationGeneration: presentationGeneration
      ))
  }

  func retainHandle(_ handle: WindowLayoutTargetHandle) {
    queue.async { [weak self] in
      guard let self, !self.isShutDown, var record = self.handles[handle.id] else { return }
      record.refCount += 1
      self.handles[handle.id] = record
    }
  }

  func releaseHandle(_ handle: WindowLayoutTargetHandle) {
    queue.async { [weak self] in
      guard let self, var record = self.handles[handle.id] else { return }
      record.refCount -= 1
      if record.refCount <= 0 {
        self.handles.removeValue(forKey: handle.id)
      } else {
        self.handles[handle.id] = record
      }
    }
  }

  func releaseAllHandles() {
    queue.sync {
      dispatchPrecondition(condition: .onQueue(queue))
      handles.removeAll()
    }
  }

  func liveWindowKeys(from candidates: Set<WindowLayoutWindowKey>) -> Set<WindowLayoutWindowKey> {
    guard !candidates.isEmpty else { return [] }
    // R2-M5: Use `.optionAll` so minimized or other-Space live windows keep their undo history.
    let cgWindows = WindowLayoutCGWindowMatcher.currentAllWindows()
    let cgIDsByPID = Dictionary(grouping: cgWindows, by: \.ownerPID).mapValues {
      Set($0.map(\.windowID))
    }
    var live = Set<WindowLayoutWindowKey>()
    for key in candidates {
      guard let ids = cgIDsByPID[key.process.pid], ids.contains(key.windowID) else { continue }
      guard let currentIncarnation = WindowLayoutProcessIncarnationResolver.resolve(pid: key.process.pid),
        currentIncarnation == key.process
      else { continue }
      live.insert(key)
    }
    return live
  }

  func handleProcessTerminated(pid: Int32) {
    queue.async { [weak self] in
      guard let self else { return }
      self.handles = self.handles.filter { $0.value.pid != pid }
      self.euiLeases.removeProcess(pid: pid)
    }
  }

  func releaseAllEUILeases() {
    queue.sync {
      dispatchPrecondition(condition: .onQueue(queue))
      releaseAllEUILeasesOnQueue()
    }
  }

  func shutdown() {
    queue.sync {
      dispatchPrecondition(condition: .onQueue(queue))
      isShutDown = true
      releaseAllEUILeasesOnQueue()
      handles.removeAll()
    }
  }

  func applyLayout(
    target: WindowLayoutCapturedTarget,
    spec: WindowLayoutTargetSpec,
    targetRect: WindowLayoutRect,
    restoreReference: WindowLayoutRect?,
    menuBarTopY: Double,
    ignoredBundleIDs: Set<String>,
    isTopologyValid: @escaping @Sendable () -> Bool,
    shouldCancel: @escaping @Sendable () -> Bool
  ) async -> WindowLayoutApplyOutcome {
    await withCheckedContinuation { continuation in
      queue.async { [weak self] in
        guard let self else {
          continuation.resume(returning: .cancelled)
          return
        }
        let outcome = self.performApplyOnQueue(
          target: target,
          spec: spec,
          targetRect: targetRect,
          restoreReference: restoreReference,
          menuBarTopY: menuBarTopY,
          ignoredBundleIDs: ignoredBundleIDs,
          isTopologyValid: isTopologyValid,
          shouldCancel: shouldCancel
        )
        continuation.resume(returning: outcome)
      }
    }
  }

  // MARK: - Queue-Confined Execution

  private func performApplyOnQueue(
    target: WindowLayoutCapturedTarget,
    spec: WindowLayoutTargetSpec,
    targetRect: WindowLayoutRect,
    restoreReference: WindowLayoutRect?,
    menuBarTopY: Double,
    ignoredBundleIDs: Set<String>,
    isTopologyValid: @escaping @Sendable () -> Bool,
    shouldCancel: @escaping @Sendable () -> Bool
  ) -> WindowLayoutApplyOutcome {
    dispatchPrecondition(condition: .onQueue(queue))
    guard !isShutDown, !shouldCancel(), isTopologyValid() else { return .cancelled }
    guard let record = handles[target.handle.id] else {
      return .failedUnchanged(reason: "目标窗口句柄已失效，请重新触发", euiRestore: nil)
    }
    if let bundleID = record.bundleIdentifier, ignoredBundleIDs.contains(bundleID) {
      return .failedUnchanged(reason: "该应用已在忽略列表中", euiRestore: nil)
    }
    if let expectedIncarnation = target.incarnation {
      guard isSameLiveIncarnation(expectedIncarnation) else {
        return .failedUnchanged(reason: "目标进程已退出或重启", euiRestore: nil)
      }
    }

    let deadline = ProcessInfo.processInfo.systemUptime + Self.wholeOperationBudget
    let cgWindows = WindowLayoutCGWindowMatcher.currentOnScreenWindows()
    let snapshot = readRoleSnapshot(
      windowElement: record.element,
      ownerPID: record.pid,
      cgWindows: cgWindows,
      menuBarTopY: menuBarTopY,
      deadline: deadline,
      isTopologyValid: isTopologyValid,
      shouldCancel: shouldCancel
    )
    if shouldCancel() || !isTopologyValid() {
      return .cancelled
    }
    if let rejection = WindowLayoutTargetValidator.validateWindow(snapshot.role) {
      return .failedUnchanged(reason: rejection, euiRestore: nil)
    }
    guard let preOpRect = snapshot.role.frame else {
      return .failedUnchanged(reason: "无法读取调整前窗口位置", euiRestore: nil)
    }
    guard hasBudget(until: deadline), !shouldCancel(), isTopologyValid() else { return .cancelled }

    let leaseToken = UUID()
    let activeIncarnation = target.incarnation ?? record.incarnation
    if let activeIncarnation {
      euiLeases.acquire(
        token: leaseToken,
        incarnation: activeIncarnation,
        readState: { [self] in
          guard hasBudget(until: deadline), !shouldCancel(), isTopologyValid(),
            clampTimeout(record.appElement, deadline: deadline)
          else { return .error(AXError.cannotComplete.rawValue) }
          return readEUIState(appElement: record.appElement)
        },
        writeEnabled: { [self] enabled in
          guard hasBudget(until: deadline), !shouldCancel(), isTopologyValid(),
            clampTimeout(record.appElement, deadline: deadline)
          else { return AXError.cannotComplete.rawValue }
          return writeEUIState(appElement: record.appElement, enabled: enabled)
        }
      )
    }

    var didReleaseEUI = false
    let releaseEUI: () -> WindowLayoutEUIRestoreStatus? = {
      guard !didReleaseEUI else { return nil }
      didReleaseEUI = true
      guard let activeIncarnation else { return nil }
      // R2-M1: Bound EUI release timeout to remaining deadline (with minimum floor, never 0).
      let releaseDeadline = max(
        ProcessInfo.processInfo.systemUptime + 0.15,
        deadline
      )
      return self.euiLeases.release(
        token: leaseToken,
        incarnation: activeIncarnation,
        isSameLiveIncarnation: { [self] in self.isSameLiveIncarnation($0) },
        readState: { [self] in
          guard self.clampTimeout(record.appElement, deadline: releaseDeadline) else {
            return .error(AXError.cannotComplete.rawValue)
          }
          return self.readEUIState(appElement: record.appElement)
        },
        writeEnabled: { [self] enabled in
          guard self.clampTimeout(record.appElement, deadline: releaseDeadline) else {
            return AXError.cannotComplete.rawValue
          }
          return self.writeEUIState(appElement: record.appElement, enabled: enabled)
        }
      )
    }
    defer { _ = releaseEUI() }

    let targetAX = WindowLayoutGeometry.appKitToAX(targetRect, menuBarTopY: menuBarTopY)
    var lastObserved = preOpRect
    var didWriteAnything = false
    var didReadPostWriteFrame = false

    for attempt in 0..<Self.maxApplyAttempts {
      guard hasBudget(until: deadline), !shouldCancel(), isTopologyValid() else {
        break
      }
      didWriteAnything = true
      applyPositionSizePosition(
        element: record.element,
        targetAX: targetAX,
        spec: spec,
        deadline: deadline,
        isTopologyValid: isTopologyValid,
        shouldCancel: shouldCancel
      )
      guard hasBudget(until: deadline), !shouldCancel(), isTopologyValid() else {
        if hasBudget(until: deadline),
          let observed = readAppKitFrame(
            windowElement: record.element,
            menuBarTopY: menuBarTopY,
            deadline: deadline,
            isTopologyValid: isTopologyValid,
            shouldCancel: shouldCancel
          )
        {
          didReadPostWriteFrame = true
          lastObserved = observed
        }
        break
      }
      if let observed = readAppKitFrame(
        windowElement: record.element,
        menuBarTopY: menuBarTopY,
        deadline: deadline,
        isTopologyValid: isTopologyValid,
        shouldCancel: shouldCancel
      ) {
        didReadPostWriteFrame = true
        lastObserved = observed
        if WindowLayoutGeometry.accepts(
          actual: observed,
          target: targetRect,
          spec: spec,
          restoreReference: restoreReference
        ) {
          let euiRestore = releaseEUI()
          return .applied(actualRect: observed, preOpRect: preOpRect, euiRestore: euiRestore)
        }
      }
      if attempt + 1 < Self.maxApplyAttempts {
        sleepCancellable(
          duration: 0.03, deadline: deadline, isTopologyValid: isTopologyValid,
          shouldCancel: shouldCancel)
      }
    }

    // Bounded cancellable settle readback for Electron/Chromium async frame commits.
    for _ in 0..<Self.maxSettleAttempts {
      let remaining = deadline - ProcessInfo.processInfo.systemUptime
      guard remaining > 0.02, !shouldCancel(), isTopologyValid() else { break }
      sleepCancellable(
        duration: Self.settleDelay, deadline: deadline, isTopologyValid: isTopologyValid,
        shouldCancel: shouldCancel)
      guard hasBudget(until: deadline), !shouldCancel(), isTopologyValid() else { break }
      if let observed = readAppKitFrame(
        windowElement: record.element,
        menuBarTopY: menuBarTopY,
        deadline: deadline,
        isTopologyValid: isTopologyValid,
        shouldCancel: shouldCancel
      ) {
        didReadPostWriteFrame = true
        lastObserved = observed
        if WindowLayoutGeometry.accepts(
          actual: observed,
          target: targetRect,
          spec: spec,
          restoreReference: restoreReference
        ) {
          let euiRestore = releaseEUI()
          return .applied(actualRect: observed, preOpRect: preOpRect, euiRestore: euiRestore)
        }
      }
    }

    if shouldCancel() || !isTopologyValid() {
      let euiRestore = releaseEUI()
      // R2-H3: Once any mutating write was issued, treat post-write cancel/topology/readback
      // interruption as `.partiallyApplied` so `preOpRect` undo history is preserved even if
      // readback failed or timed out while leaving `lastObserved == preOpRect`.
      if didWriteAnything {
        return .partiallyApplied(
          lastObservedRect: lastObserved,
          preOpRect: preOpRect,
          reason: isTopologyValid() ? "操作已取消，已保留撤销记录" : "显示拓扑已变更，已取消延迟写入并保留撤销记录",
          reverted: false,
          euiRestore: euiRestore
        )
      }
      return .cancelled
    }

    if !didWriteAnything {
      let euiRestore = releaseEUI()
      return .failedUnchanged(reason: "目标窗口拒绝了本次位置或尺寸调整", euiRestore: euiRestore)
    }

    if !hasMovedMeaningfully(from: preOpRect, to: lastObserved) {
      let euiRestore = releaseEUI()
      // R2-H3: A post-write readback failure or deadline timeout must not discard undo.
      if !didReadPostWriteFrame || !hasBudget(until: deadline) {
        return .partiallyApplied(
          lastObservedRect: lastObserved,
          preOpRect: preOpRect,
          reason: !didReadPostWriteFrame ? "写入后读回失败，已保留撤销记录" : "写入后读回超时，已保留撤销记录",
          reverted: false,
          euiRestore: euiRestore
        )
      }
      return .failedUnchanged(reason: "目标窗口拒绝了本次位置或尺寸调整", euiRestore: euiRestore)
    }

    if WindowLayoutGeometry.acceptsClampedMinimumSize(
      actual: lastObserved,
      target: targetRect,
      spec: spec
    ) {
      let euiRestore = releaseEUI()
      return .applied(actualRect: lastObserved, preOpRect: preOpRect, euiRestore: euiRestore)
    }

    // Attempt a single best-effort rollback to `preOpRect` if budget permits.
    var reverted = false
    if hasBudget(until: deadline), isTopologyValid(), !shouldCancel() {
      let revertAX = WindowLayoutGeometry.appKitToAX(preOpRect, menuBarTopY: menuBarTopY)
      applyPositionSizePosition(
        element: record.element,
        targetAX: revertAX,
        spec: nil,
        deadline: deadline,
        isTopologyValid: isTopologyValid,
        shouldCancel: shouldCancel
      )
      if hasBudget(until: deadline), isTopologyValid(), !shouldCancel(),
        let afterRevert = readAppKitFrame(
          windowElement: record.element,
          menuBarTopY: menuBarTopY,
          deadline: deadline,
          isTopologyValid: isTopologyValid,
          shouldCancel: shouldCancel
        )
      {
        reverted = !hasMovedMeaningfully(from: preOpRect, to: afterRevert)
        lastObserved = afterRevert
      }
    }

    let euiRestore = releaseEUI()
    return .partiallyApplied(
      lastObservedRect: lastObserved,
      preOpRect: preOpRect,
      reason: reverted ? "目标窗口受最小尺寸限制，已回退原位置" : "目标窗口仅部分应用布局，可撤销恢复",
      reverted: reverted,
      euiRestore: euiRestore
    )
  }

  private func applyPositionSizePosition(
    element: AXUIElement,
    targetAX: WindowLayoutRect,
    spec: WindowLayoutTargetSpec?,
    deadline: TimeInterval,
    isTopologyValid: () -> Bool,
    shouldCancel: () -> Bool
  ) {
    guard hasBudget(until: deadline), !shouldCancel(), isTopologyValid(),
      clampTimeout(element, deadline: deadline)
    else { return }
    _ = writePoint(element: element, x: targetAX.x, y: targetAX.y)
    guard hasBudget(until: deadline), !shouldCancel(), isTopologyValid(),
      clampTimeout(element, deadline: deadline)
    else { return }
    _ = writeSize(element: element, width: targetAX.width, height: targetAX.height)
    guard hasBudget(until: deadline), !shouldCancel(), isTopologyValid(),
      clampTimeout(element, deadline: deadline)
    else { return }
    let accepted =
      readAXSize(element: element) ?? CGSize(width: targetAX.width, height: targetAX.height)
    let reanchorX = targetAX.x + (targetAX.width - Double(accepted.width)) / 2.0
    guard hasBudget(until: deadline), !shouldCancel(), isTopologyValid(),
      clampTimeout(element, deadline: deadline)
    else { return }
    _ = writePoint(element: element, x: min(targetAX.x, reanchorX), y: targetAX.y)
    guard hasBudget(until: deadline), !shouldCancel(), isTopologyValid(),
      clampTimeout(element, deadline: deadline)
    else { return }
    _ = writeSize(element: element, width: targetAX.width, height: targetAX.height)
    guard hasBudget(until: deadline), !shouldCancel(), isTopologyValid(),
      clampTimeout(element, deadline: deadline)
    else { return }
    let finalSize =
      readAXSize(element: element) ?? CGSize(width: targetAX.width, height: targetAX.height)
    let (finalX, finalY) =
      spec.map {
        WindowLayoutGeometry.anchoredAXOrigin(
          targetAX: targetAX,
          actualWidth: Double(finalSize.width),
          actualHeight: Double(finalSize.height),
          spec: $0
        )
      } ?? (targetAX.x, targetAX.y)
    guard hasBudget(until: deadline), !shouldCancel(), isTopologyValid(),
      clampTimeout(element, deadline: deadline)
    else { return }
    _ = writePoint(element: element, x: finalX, y: finalY)
  }

  private func sleepCancellable(
    duration: TimeInterval,
    deadline: TimeInterval,
    isTopologyValid: () -> Bool,
    shouldCancel: () -> Bool
  ) {
    var remaining = min(duration, max(0, deadline - ProcessInfo.processInfo.systemUptime))
    while remaining > 0, !shouldCancel(), isTopologyValid() {
      let slice = min(0.03, remaining)
      Thread.sleep(forTimeInterval: slice)
      remaining = min(remaining - slice, max(0, deadline - ProcessInfo.processInfo.systemUptime))
    }
  }

  private func clampTimeout(_ element: AXUIElement, deadline: TimeInterval) -> Bool {
    let remaining = deadline - ProcessInfo.processInfo.systemUptime
    guard remaining > 0 else { return false }
    let timeout = Float(min(Double(Self.perElementTimeout), max(0.01, remaining)))
    AXUIElementSetMessagingTimeout(element, timeout)
    return true
  }

  private func releaseAllEUILeasesOnQueue() {
    dispatchPrecondition(condition: .onQueue(queue))
    euiLeases.removeAll(
      isSameLiveIncarnation: { [self] in self.isSameLiveIncarnation($0) },
      readState: { [self] incarnation in
        let appElement = AXUIElementCreateApplication(incarnation.pid)
        AXUIElementSetMessagingTimeout(appElement, Self.perElementTimeout)
        return self.readEUIState(appElement: appElement)
      },
      writeEnabled: { [self] incarnation, enabled in
        let appElement = AXUIElementCreateApplication(incarnation.pid)
        AXUIElementSetMessagingTimeout(appElement, Self.perElementTimeout)
        return self.writeEUIState(appElement: appElement, enabled: enabled)
      }
    )
  }

  private func hasBudget(until deadline: TimeInterval) -> Bool {
    ProcessInfo.processInfo.systemUptime < deadline
  }

  private func hasMovedMeaningfully(from lhs: WindowLayoutRect, to rhs: WindowLayoutRect) -> Bool {
    abs(lhs.x - rhs.x) >= WindowLayoutHistory.minimumDelta
      || abs(lhs.y - rhs.y) >= WindowLayoutHistory.minimumDelta
      || abs(lhs.width - rhs.width) >= WindowLayoutHistory.minimumDelta
      || abs(lhs.height - rhs.height) >= WindowLayoutHistory.minimumDelta
  }

  private func isSameLiveIncarnation(_ expected: WindowLayoutProcessIncarnation) -> Bool {
    guard let live = WindowLayoutProcessIncarnationResolver.resolve(pid: expected.pid) else {
      return false
    }
    return live == expected
  }

  private func readRoleSnapshot(
    windowElement: AXUIElement,
    ownerPID: Int32,
    cgWindows: [WindowLayoutCGWindowDescriptor],
    menuBarTopY: Double,
    deadline: TimeInterval,
    isTopologyValid: () -> Bool = { true },
    shouldCancel: () -> Bool = { false }
  ) -> (role: WindowLayoutRoleSnapshot, windowID: UInt32?) {
    func canQuery() -> Bool {
      !shouldCancel() && isTopologyValid() && self.clampTimeout(windowElement, deadline: deadline)
    }
    let roleResult =
      canQuery()
      ? readStringAttribute(windowElement, kAXRoleAttribute as CFString)
      : (nil, AXError.cannotComplete.rawValue)
    let subroleResult =
      canQuery()
      ? readStringAttribute(windowElement, kAXSubroleAttribute as CFString)
      : (nil, AXError.cannotComplete.rawValue)
    let modalResult =
      canQuery()
      ? readBoolAttribute(windowElement, kAXModalAttribute as CFString)
      : (nil, AXError.cannotComplete.rawValue)
    let minimizedResult =
      canQuery()
      ? readBoolAttribute(windowElement, kAXMinimizedAttribute as CFString)
      : (nil, AXError.cannotComplete.rawValue)
    let fullScreenResult =
      canQuery()
      ? readBoolAttribute(windowElement, Self.fullScreenAttribute as CFString)
      : (nil, AXError.cannotComplete.rawValue)
    let frame = readAppKitFrame(
      windowElement: windowElement,
      menuBarTopY: menuBarTopY,
      deadline: deadline,
      isTopologyValid: isTopologyValid,
      shouldCancel: shouldCancel
    )
    let posSettable =
      canQuery()
      ? isAttributeSettable(windowElement, kAXPositionAttribute as CFString)
      : false
    let sizeSettable =
      canQuery()
      ? isAttributeSettable(windowElement, kAXSizeAttribute as CFString)
      : false
    let cgMatch = frame.map {
      WindowLayoutCGWindowMatcher.matchUniqueNormalWindow(
        appKitFrame: $0,
        ownerPID: ownerPID,
        cgWindows: cgWindows,
        menuBarTopY: menuBarTopY
      )
    }
    return (
      WindowLayoutRoleSnapshot(
        role: roleResult.value,
        roleError: roleResult.error,
        subrole: subroleResult.value,
        subroleError: subroleResult.error,
        modal: modalResult.value,
        modalError: modalResult.error,
        minimized: minimizedResult.value,
        minimizedError: minimizedResult.error,
        fullScreen: fullScreenResult.value,
        fullScreenError: fullScreenResult.error,
        cgLayer: cgMatch?.layer,
        hasNonZeroLayerMatch: cgMatch?.hasNonZeroLayerMatch ?? false,
        positionSettable: posSettable,
        sizeSettable: sizeSettable,
        frame: frame
      ),
      cgMatch?.windowID
    )
  }

  private func readEUIState(appElement: AXUIElement) -> WindowLayoutEUIReadState {
    var value: CFTypeRef?
    let status = AXUIElementCopyAttributeValue(appElement, Self.enhancedUIAttribute as CFString, &value)
    switch status {
    case .success:
      guard let boolRef = value, CFGetTypeID(boolRef) == CFBooleanGetTypeID() else {
        return .error(AXError.failure.rawValue)
      }
      return CFBooleanGetValue(unsafeDowncast(boolRef, to: CFBoolean.self)) ? .enabled : .disabled
    case .attributeUnsupported, .noValue:
      return .unsupported
    default:
      return .error(status.rawValue)
    }
  }

  private func writeEUIState(appElement: AXUIElement, enabled: Bool) -> Int32 {
    let value: CFBoolean = enabled ? kCFBooleanTrue : kCFBooleanFalse
    return AXUIElementSetAttributeValue(appElement, Self.enhancedUIAttribute as CFString, value).rawValue
  }

  private func readStringAttribute(
    _ element: AXUIElement, _ attribute: CFString
  ) -> (value: String?, error: Int32?) {
    var raw: CFTypeRef?
    let status = AXUIElementCopyAttributeValue(element, attribute, &raw)
    guard status == .success else { return (nil, status.rawValue) }
    return (raw as? String, nil)
  }

  private func readBoolAttribute(
    _ element: AXUIElement, _ attribute: CFString
  ) -> (value: Bool?, error: Int32?) {
    var raw: CFTypeRef?
    let status = AXUIElementCopyAttributeValue(element, attribute, &raw)
    guard status == .success else { return (nil, status.rawValue) }
    guard let ref = raw, CFGetTypeID(ref) == CFBooleanGetTypeID() else {
      return (nil, AXError.failure.rawValue)
    }
    return (CFBooleanGetValue(unsafeDowncast(ref, to: CFBoolean.self)), nil)
  }

  private func isAttributeSettable(_ element: AXUIElement, _ attribute: CFString) -> Bool {
    var settable = DarwinBoolean(false)
    let status = AXUIElementIsAttributeSettable(element, attribute, &settable)
    return status == .success && settable.boolValue
  }

  private func readAppKitFrame(
    windowElement: AXUIElement,
    menuBarTopY: Double,
    deadline: TimeInterval,
    isTopologyValid: () -> Bool = { true },
    shouldCancel: () -> Bool = { false }
  ) -> WindowLayoutRect? {
    // R2-M1: Guard both halves (position AND size) against budget/cancel/topology.
    guard !shouldCancel(), isTopologyValid(), clampTimeout(windowElement, deadline: deadline),
      let pos = readAXPosition(element: windowElement)
    else { return nil }
    guard !shouldCancel(), isTopologyValid(), clampTimeout(windowElement, deadline: deadline),
      let size = readAXSize(element: windowElement)
    else { return nil }
    let axRect = WindowLayoutRect(
      x: Double(pos.x),
      y: Double(pos.y),
      width: Double(size.width),
      height: Double(size.height)
    )
    let appKit = WindowLayoutGeometry.axToAppKit(axRect, menuBarTopY: menuBarTopY)
    return appKit.isValidPositiveSize ? appKit : nil
  }

  private func readAXPosition(element: AXUIElement) -> CGPoint? {
    var raw: CFTypeRef?
    guard AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &raw) == .success,
      let raw, CFGetTypeID(raw) == AXValueGetTypeID()
    else { return nil }
    var point = CGPoint.zero
    guard AXValueGetValue(unsafeDowncast(raw, to: AXValue.self), .cgPoint, &point) else {
      return nil
    }
    return point
  }

  private func readAXSize(element: AXUIElement) -> CGSize? {
    var raw: CFTypeRef?
    guard AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &raw) == .success,
      let raw, CFGetTypeID(raw) == AXValueGetTypeID()
    else { return nil }
    var size = CGSize.zero
    guard AXValueGetValue(unsafeDowncast(raw, to: AXValue.self), .cgSize, &size) else {
      return nil
    }
    return size
  }

  private func writePoint(element: AXUIElement, x: Double, y: Double) -> Bool {
    var point = CGPoint(x: x, y: y)
    guard let value = AXValueCreate(.cgPoint, &point) else { return false }
    return AXUIElementSetAttributeValue(element, kAXPositionAttribute as CFString, value) == .success
  }

  private func writeSize(element: AXUIElement, width: Double, height: Double) -> Bool {
    var size = CGSize(width: width, height: height)
    guard let value = AXValueCreate(.cgSize, &size) else { return false }
    return AXUIElementSetAttributeValue(element, kAXSizeAttribute as CFString, value) == .success
  }

  private func isStageManagerStripVisible() -> Bool {
    guard let defaults = UserDefaults(suiteName: "com.apple.WindowManager") else { return false }
    let enabled = defaults.object(forKey: "GloballyEnabled") as? Bool ?? false
    let autoHide = defaults.object(forKey: "AutoHide") as? Bool ?? false
    return enabled && !autoHide
  }

  private func isDockOnLeft(screen: NSScreen) -> Bool {
    screen.visibleFrame.minX > screen.frame.minX + 1.0
  }
}
