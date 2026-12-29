import AppKit
import Carbon.HIToolbox
import DevPilotCore
import Foundation
import os
#if WINDOW_LAYOUT_SETTINGS_VIEW
import SwiftUI
#endif

// Minimal shim matching `SettingsWindowController.swift:1312-1325` so this harness compiles
// under CommandLineTools without requiring Xcode's `SwiftUIMacros` plugin.
@MainActor
final class HotKeyRecordingLeaseCoordinator {
  private let onBegin: @MainActor (String) -> UUID
  private let onEnd: @MainActor (UUID) -> Void

  init(
    onBegin: @escaping @MainActor (String) -> UUID,
    onEnd: @escaping @MainActor (UUID) -> Void
  ) {
    self.onBegin = onBegin
    self.onEnd = onEnd
  }

  func begin(owner: String) -> UUID { onBegin(owner) }
  func end(_ token: UUID) { onEnd(token) }
}

private enum HarnessError: Error, CustomStringConvertible {
  case assertionFailed(String)

  var description: String {
    switch self {
    case .assertionFailed(let message): message
    }
  }
}

private func expect(_ condition: @autoclosure () -> Bool, _ message: String) throws {
  guard condition() else { throw HarnessError.assertionFailed(message) }
}

private func expectApprox(
  _ lhs: Double, _ rhs: Double, tolerance: Double = 1.0, _ message: String
) throws {
  guard abs(lhs - rhs) <= tolerance else {
    throw HarnessError.assertionFailed("\(message) (got \(lhs), expected \(rhs) ±\(tolerance))")
  }
}

private func expectRectApprox(
  _ lhs: WindowLayoutRect?, _ rhs: WindowLayoutRect, tolerance: Double = 1.0, _ message: String
) throws {
  guard let lhs else {
    throw HarnessError.assertionFailed("\(message) (got nil, expected \(rhs))")
  }
  try expectApprox(lhs.x, rhs.x, tolerance: tolerance, "\(message) .x")
  try expectApprox(lhs.y, rhs.y, tolerance: tolerance, "\(message) .y")
  try expectApprox(lhs.width, rhs.width, tolerance: tolerance, "\(message) .width")
  try expectApprox(lhs.height, rhs.height, tolerance: tolerance, "\(message) .height")
}

// MARK: - Fake HotKey System Backend

@MainActor
private final class FakeHotKeyBackend: GlobalHotKeySystemBackend {
  enum Event: Equatable {
    case installHandler
    case removeHandler
    case register(chord: GlobalHotKeyChord, id: UInt32, token: UInt64)
    case unregister(token: UInt64)
  }

  var events: [Event] = []
  var activeTokens: [UInt64: (chord: GlobalHotKeyChord, id: UInt32)] = [:]
  var failingChords: [GlobalHotKeyChord: OSStatus] = [:]
  private var nextToken: UInt64 = 0
  private var handler: (@MainActor (UInt32) -> Void)?

  var registerCallCount: Int {
    events.reduce(0) { count, event in
      if case .register = event { return count + 1 }
      return count
    }
  }

  func installHandler(handler: @escaping @MainActor (UInt32) -> Void) -> Bool {
    if self.handler == nil { events.append(.installHandler) }
    self.handler = handler
    return true
  }

  func removeHandler() {
    if handler != nil { events.append(.removeHandler) }
    handler = nil
  }

  func register(chord: GlobalHotKeyChord, id: UInt32) -> GlobalHotKeyRegisterOutcome {
    if let status = failingChords[chord] {
      return .failure(status)
    }
    nextToken += 1
    let token = nextToken
    activeTokens[token] = (chord, id)
    events.append(.register(chord: chord, id: id, token: token))
    return .success(token)
  }

  func unregister(token: UInt64) {
    activeTokens.removeValue(forKey: token)
    events.append(.unregister(token: token))
  }

  func simulatePress(id: UInt32) {
    handler?(id)
  }

  func resetEvents() {
    events.removeAll()
  }
}

// MARK: - Fake AX Backend & System App Provider

private final class FakeAXBackend: WindowLayoutAXBackend, @unchecked Sendable {
  struct ApplyRecord: Sendable {
    let target: WindowLayoutCapturedTarget
    let spec: WindowLayoutTargetSpec
    let targetRect: WindowLayoutRect
    let restoreReference: WindowLayoutRect?
    let topologyValidAtStart: Bool
    let topologyValidAfterSettle: Bool
    let cancelledAfterSettle: Bool
  }

  private struct State {
    var trusted = true
    var trustCheckCount = 0
    var readDisplaysCount = 0
    var captureCount = 0
    var applyCount = 0
    var retainCount = 0
    var releaseCount = 0
    var releaseAllHandlesCount = 0
    var releaseAllEUICount = 0
    var shutdownCount = 0
    var terminatedPIDs: [Int32] = []
    var displays: [WindowLayoutDisplay] = [
      WindowLayoutDisplay(
        id: 1,
        frame: WindowLayoutRect(x: 0, y: 0, width: 1440, height: 900),
        visibleFrame: WindowLayoutRect(x: 0, y: 24, width: 1440, height: 852),
        isPrimaryOrigin: true
      )
    ]
    var focusedWindowByPID: [Int32: (windowID: UInt32?, incarnation: WindowLayoutProcessIncarnation?, frame: WindowLayoutRect)] = [:]
    var captureRejection: String?
    var applyRecords: [ApplyRecord] = []
    var handleRefCounts: [UUID: Int] = [:]
    var releasedHandles: [UUID] = []
    var nextOutcome: WindowLayoutApplyOutcome?
    var forceOutcomeEvenIfCancelled = false
    var onApplyStart: (@Sendable () -> Void)?
    var liveKeysOverride: Set<WindowLayoutWindowKey>?
    var settleHook: (@Sendable () -> Void)?
    var settleDelayMs: UInt32 = 0
  }

  private let lock = OSAllocatedUnfairLock(initialState: State())

  var trusted: Bool {
    get { lock.withLock { $0.trusted } }
    set { lock.withLock { $0.trusted = newValue } }
  }
  var trustCheckCount: Int { lock.withLock { $0.trustCheckCount } }
  var readDisplaysCount: Int { lock.withLock { $0.readDisplaysCount } }
  var captureCount: Int { lock.withLock { $0.captureCount } }
  var applyCount: Int { lock.withLock { $0.applyCount } }
  var releaseCount: Int { lock.withLock { $0.releaseCount } }
  var releaseAllHandlesCount: Int { lock.withLock { $0.releaseAllHandlesCount } }
  var releaseAllEUICount: Int { lock.withLock { $0.releaseAllEUICount } }
  var shutdownCount: Int { lock.withLock { $0.shutdownCount } }
  var applyRecords: [ApplyRecord] { lock.withLock { $0.applyRecords } }
  var releasedHandles: [UUID] { lock.withLock { $0.releasedHandles } }

  var totalAXCalls: Int {
    lock.withLock { $0.trustCheckCount + $0.readDisplaysCount + $0.captureCount + $0.applyCount }
  }

  func setFocusedWindow(
    pid: Int32, windowID: UInt32?, incarnation: WindowLayoutProcessIncarnation?,
    frame: WindowLayoutRect
  ) {
    lock.withLock {
      $0.focusedWindowByPID[pid] = (windowID, incarnation, frame)
    }
  }

  func setNextOutcome(_ outcome: WindowLayoutApplyOutcome?, forceEvenIfCancelled: Bool = false) {
    lock.withLock {
      $0.nextOutcome = outcome
      $0.forceOutcomeEvenIfCancelled = forceEvenIfCancelled
    }
  }

  func setSettleHook(delayMs: UInt32 = 0, _ hook: (@Sendable () -> Void)?) {
    lock.withLock {
      $0.settleDelayMs = delayMs
      $0.settleHook = hook
    }
  }

  func handleRefCount(_ handle: WindowLayoutTargetHandle) -> Int {
    lock.withLock { $0.handleRefCounts[handle.id] ?? 0 }
  }

  func isAccessibilityTrusted(prompt: Bool) -> Bool {
    lock.withLock {
      $0.trustCheckCount += 1
      return $0.trusted
    }
  }

  func readDisplays(reserveStageManagerStrip: Bool) -> [WindowLayoutDisplay] {
    lock.withLock {
      $0.readDisplaysCount += 1
      return $0.displays
    }
  }

  func captureTargetSync(
    app: WindowLayoutAppInfo,
    displayTopologyGeneration: UInt64,
    presentationGeneration: UInt64,
    ignoredBundleIDs: Set<String>,
    menuBarTopY: Double
  ) -> WindowLayoutCaptureResult {
    lock.withLock {
      $0.captureCount += 1
      if let rejection = $0.captureRejection {
        return .rejected(rejection)
      }
      if let err = WindowLayoutTargetValidator.validateApp(app, ignoredBundleIDs: ignoredBundleIDs) {
        return .rejected(err)
      }
      guard let info = $0.focusedWindowByPID[app.pid] else {
        return .rejected("目标应用当前没有可调整的聚焦窗口")
      }
      let handle = WindowLayoutTargetHandle()
      $0.handleRefCounts[handle.id] = 1
      return .captured(
        WindowLayoutCapturedTarget(
          handle: handle,
          pid: app.pid,
          bundleIdentifier: app.bundleIdentifier,
          applicationName: app.localizedName,
          incarnation: info.incarnation,
          windowID: info.windowID,
          preCaptureFrame: info.frame,
          displayTopologyGeneration: displayTopologyGeneration,
          presentationGeneration: presentationGeneration
        ))
    }
  }

  func retainHandle(_ handle: WindowLayoutTargetHandle) {
    lock.withLock {
      $0.retainCount += 1
      $0.handleRefCounts[handle.id] = ($0.handleRefCounts[handle.id] ?? 0) + 1
    }
  }

  func releaseHandle(_ handle: WindowLayoutTargetHandle) {
    lock.withLock {
      $0.releaseCount += 1
      $0.releasedHandles.append(handle.id)
      let next = ($0.handleRefCounts[handle.id] ?? 0) - 1
      if next <= 0 {
        $0.handleRefCounts.removeValue(forKey: handle.id)
      } else {
        $0.handleRefCounts[handle.id] = next
      }
    }
  }

  func releaseAllHandles() {
    lock.withLock {
      $0.releaseAllHandlesCount += 1
      $0.handleRefCounts.removeAll()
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
    let topologyAtStart = isTopologyValid()
    let (hook, delayMs, overrideOutcome, forceOutcome) = lock.withLock {
      $0.applyCount += 1
      return ($0.settleHook, $0.settleDelayMs, $0.nextOutcome, $0.forceOutcomeEvenIfCancelled)
    }
    if delayMs > 0 {
      try? await Task.sleep(for: .milliseconds(Int(delayMs)))
    }
    hook?()
    let topologyAfterSettle = isTopologyValid()
    let cancelledAfterSettle = shouldCancel()

    lock.withLock {
      $0.applyRecords.append(
        ApplyRecord(
          target: target,
          spec: spec,
          targetRect: targetRect,
          restoreReference: restoreReference,
          topologyValidAtStart: topologyAtStart,
          topologyValidAfterSettle: topologyAfterSettle,
          cancelledAfterSettle: cancelledAfterSettle
        ))
    }

    if forceOutcome, let overrideOutcome {
      return overrideOutcome
    }
    if !topologyAfterSettle || cancelledAfterSettle {
      return .cancelled
    }
    if let overrideOutcome {
      return overrideOutcome
    }
    return .applied(actualRect: targetRect, preOpRect: target.preCaptureFrame, euiRestore: .skippedNotFlipped)
  }

  func liveWindowKeys(from candidates: Set<WindowLayoutWindowKey>) -> Set<WindowLayoutWindowKey> {
    lock.withLock { $0.liveKeysOverride ?? candidates }
  }

  func handleProcessTerminated(pid: Int32) {
    lock.withLock {
      $0.terminatedPIDs.append(pid)
    }
  }

  func releaseAllEUILeases() {
    lock.withLock { $0.releaseAllEUICount += 1 }
  }

  func shutdown() {
    lock.withLock { $0.shutdownCount += 1 }
  }
}

@MainActor
private final class FakeSystemApps: WindowLayoutSystemAppProviding {
  var currentFrontmost: WindowLayoutAppInfo?
  var knownApps: [Int32: WindowLayoutAppInfo] = [:]
  var activatedPIDs: [Int32] = []
  var reduceMotion = false
  var openedAccessibilitySettings = false

  func frontmostApp() -> WindowLayoutAppInfo? { currentFrontmost }
  func app(for pid: Int32) -> WindowLayoutAppInfo? { knownApps[pid] }
  func runningRegularApps() -> [WindowLayoutAppInfo] {
    knownApps.values.filter { $0.isRegularPolicy && !$0.isSelf && !$0.isTerminated }
  }
  func activate(pid: Int32) -> Bool {
    activatedPIDs.append(pid)
    return true
  }
  func openAccessibilitySettings() -> Bool {
    openedAccessibilitySettings = true
    return true
  }
  func isReduceMotionEnabled() -> Bool { reduceMotion }
}

// MARK: - Helpers

private func makeIsolatedDefaults() -> (UserDefaults, String) {
  let suite = "com.bingooyong.devpilot.window-layout-harness.\(UUID().uuidString)"
  let defaults = UserDefaults(suiteName: suite)!
  defaults.removePersistentDomain(forName: suite)
  return (defaults, suite)
}

private func waitForApplyCount(_ backend: FakeAXBackend, expected: Int, timeoutMs: Int = 2000) async
  throws
{
  let deadline = Date().addingTimeInterval(Double(timeoutMs) / 1000.0)
  while backend.applyCount < expected && Date() < deadline {
    try await Task.sleep(for: .milliseconds(10))
  }
  try expect(
    backend.applyCount >= expected,
    "Timed out waiting for applyCount >= \(expected) (got \(backend.applyCount))")
}

private func waitForMainIdle() async {
  for _ in 0..<6 {
    try? await Task.sleep(for: .milliseconds(15))
  }
}

@MainActor
private func waitUntil(timeoutMs: Int = 2000, _ message: String, _ predicate: @MainActor () -> Bool)
  async throws
{
  let deadline = Date().addingTimeInterval(Double(timeoutMs) / 1000.0)
  while !predicate() && Date() < deadline {
    try await Task.sleep(for: .milliseconds(10))
  }
  try expect(predicate(), message)
}

// MARK: - Main

@main
struct NativeWindowLayoutHarness {
  @MainActor
  static func main() async {
    let args = Array(CommandLine.arguments.dropFirst())
    let outputDir = args.first.map { URL(fileURLWithPath: $0, isDirectory: true) }
    var passedAssertions: [String] = []
    var failedAssertions: [[String: String]] = []

    @MainActor
    func run(_ name: String, _ body: @MainActor () async throws -> Void) async {
      do {
        try await body()
        passedAssertions.append(name)
      } catch {
        failedAssertions.append(["name": name, "error": String(describing: error)])
      }
    }

    let appA = WindowLayoutAppInfo(
      pid: 1001, bundleIdentifier: "com.example.editor", localizedName: "Editor",
      isRegularPolicy: true, isHidden: false, isTerminated: false, isSelf: false)
    let ignoredApp = WindowLayoutAppInfo(
      pid: 1002, bundleIdentifier: "com.example.game", localizedName: "IgnoredGame",
      isRegularPolicy: true, isHidden: false, isTerminated: false, isSelf: false)
    let selfApp = WindowLayoutAppInfo(
      pid: getpid(), bundleIdentifier: Bundle.main.bundleIdentifier ?? "com.bingooyong.mac-devpilot",
      localizedName: "MacDevPilot", isRegularPolicy: false, isHidden: false,
      isTerminated: false, isSelf: true)
    let incA = WindowLayoutProcessIncarnation(pid: 1001, launchTimeMicros: 1_700_000_000_000)!
    let incReused = WindowLayoutProcessIncarnation(pid: 1001, launchTimeMicros: 1_800_000_000_000)!
    let frameW1 = WindowLayoutRect(x: 100, y: 100, width: 800, height: 600)
    let frameW2 = WindowLayoutRect(x: 200, y: 120, width: 900, height: 650)

    // 1. Default-off invariant: 0 AXIsProcessTrusted, 0 AXUIElement*, 0 hotkeys.
    await run("default_off_zero_ax_zero_hotkeys") {
      let (defaults, suite) = makeIsolatedDefaults()
      defer { defaults.removePersistentDomain(forName: suite) }
      let store = WindowLayoutPreferencesStore(defaults: defaults)
      let hotKeyBackend = FakeHotKeyBackend()
      let registry = GlobalHotKeyRegistry(backend: hotKeyBackend)
      let ax = FakeAXBackend()
      let apps = FakeSystemApps()
      apps.currentFrontmost = appA
      let coordinator = WindowLayoutCoordinator(
        store: store,
        hotKey: registry.makeWindowLayoutAdapter(),
        axBackend: ax,
        systemApps: apps,
        recordingLease: registry.makeRecordingLeaseCoordinator()
      )
      coordinator.start()
      try expect(!store.settings.enabled, "Default settings must be disabled")
      try expect(coordinator.trustState == .disabledNotChecked, "Trust state must stay disabledNotChecked")
      try expect(ax.totalAXCalls == 0, "Disabled state must perform 0 AX calls (got \(ax.totalAXCalls))")
      try expect(ax.trustCheckCount == 0, "Disabled state must perform 0 AXIsProcessTrusted calls")
      try expect(hotKeyBackend.registerCallCount == 0, "Disabled state must register 0 hotkeys")
      try expect(!coordinator.isPickerRegistered, "Picker must not be registered while disabled")
      try expect(coordinator.registeredActions.isEmpty, "No actions may be registered while disabled")
      coordinator.handleActionHotKey(.leftHalf)
      coordinator.togglePicker()
      try expect(coordinator.captureTargetForQuickCommand() == nil, "QuickCommand capture must be nil when disabled")
      try expect(ax.totalAXCalls == 0, "Disabled actions must still perform 0 AX calls")
      coordinator.shutdown()
      registry.shutdown()
    }

    // 2. EUI owner-token concurrent cancel & reused-PID protection.
    await run("eui_owner_token_concurrent_cancel_and_reused_pid") {
      var store = WindowLayoutEUILeaseStore()
      var currentState: WindowLayoutEUIReadState = .enabled
      var writes: [Bool] = []
      let tokenA = UUID()
      let tokenB = UUID()

      store.acquire(
        token: tokenA, incarnation: incA,
        readState: { currentState },
        writeEnabled: { flag in
          writes.append(flag)
          currentState = flag ? .enabled : .disabled
          // Simulate macOS 27 cannotComplete even though the flip succeeded.
          return AXError.cannotComplete.rawValue
        })
      try expect(writes == [false], "First acquire on enabled EUI must flip false")
      try expect(store.ownerCount(for: incA) == 1, "Owner count should be 1")

      // Concurrent acquire B must NOT flip again.
      store.acquire(
        token: tokenB, incarnation: incA,
        readState: { currentState },
        writeEnabled: { flag in
          writes.append(flag)
          return 0
        })
      try expect(writes == [false], "Second concurrent acquire must not rewrite")
      try expect(store.ownerCount(for: incA) == 2, "Owner count should be 2")

      // Cancelling A must NOT restore EUI while B still owns.
      let releaseA1 = store.release(
        token: tokenA, incarnation: incA,
        isSameLiveIncarnation: { $0 == incA },
        readState: { currentState },
        writeEnabled: { flag in
          writes.append(flag)
          currentState = flag ? .enabled : .disabled
          return 0
        })
      try expect(releaseA1 == .skippedStillOwned, "Releasing A while B holds must return skippedStillOwned")
      try expect(writes == [false], "EUI must NOT be restored while B still owns")

      // Double-releasing A must be idempotent.
      let releaseA2 = store.release(
        token: tokenA, incarnation: incA,
        isSameLiveIncarnation: { $0 == incA },
        readState: { currentState },
        writeEnabled: { flag in
          writes.append(flag)
          return 0
        })
      try expect(releaseA2 == .skippedNotFlipped, "Double release must be a no-op")
      try expect(store.ownerCount(for: incA) == 1, "B must remain owner after double release of A")

      // Releasing B restores true and reads back .enabled.
      let releaseB = store.release(
        token: tokenB, incarnation: incA,
        isSameLiveIncarnation: { $0 == incA },
        readState: { currentState },
        writeEnabled: { flag in
          writes.append(flag)
          currentState = flag ? .enabled : .disabled
          return 0
        })
      try expect(releaseB == .restored, "Final release must restore EUI and verify readback")
      try expect(writes == [false, true], "Writes should be [false, true]")

      // Reused PID protection: same pid, different launchTimeMicros must NOT write true.
      writes.removeAll()
      currentState = .enabled
      let tokenC = UUID()
      store.acquire(
        token: tokenC, incarnation: incA,
        readState: { currentState },
        writeEnabled: { flag in
          writes.append(flag)
          currentState = flag ? .enabled : .disabled
          return 0
        })
      let releaseReused = store.release(
        token: tokenC, incarnation: incA,
        isSameLiveIncarnation: { $0 == incReused },
        readState: { currentState },
        writeEnabled: { flag in
          writes.append(flag)
          currentState = flag ? .enabled : .disabled
          return 0
        })
      try expect(releaseReused == .skippedProcessMismatch, "Reused PID must skip restore")
      try expect(writes == [false], "Reused PID must never receive writeEnabled(true)")

      // Disabled / unsupported / error states must never flip or restore.
      for nonEnabled in [
        WindowLayoutEUIReadState.disabled,
        .unsupported,
        .error(AXError.cannotComplete.rawValue),
      ] {
        writes.removeAll()
        let t = UUID()
        store.acquire(
          token: t, incarnation: incReused,
          readState: { nonEnabled },
          writeEnabled: { flag in writes.append(flag); return 0 })
        let res = store.release(
          token: t, incarnation: incReused,
          isSameLiveIncarnation: { $0 == incReused },
          readState: { nonEnabled },
          writeEnabled: { flag in writes.append(flag); return 0 })
        try expect(writes.isEmpty, "Non-enabled EUI state \(nonEnabled) must never write")
        try expect(res == .skippedNotFlipped, "Non-enabled EUI state must return skippedNotFlipped")
      }

      // R2-H2: writeEnabled(false) non-definitive status (.cannotComplete) + readback .error
      // must STILL mark originalFlippedFromTrue = true so lease release restores EUI!
      writes.removeAll()
      var r2Reads = 0
      let tokenR2H2 = UUID()
      store.acquire(
        token: tokenR2H2, incarnation: incA,
        readState: {
          r2Reads += 1
          return r2Reads == 1 ? .enabled : .error(AXError.cannotComplete.rawValue)
        },
        writeEnabled: { flag in
          writes.append(flag)
          return AXError.cannotComplete.rawValue
        })
      let r2Release = store.release(
        token: tokenR2H2, incarnation: incA,
        isSameLiveIncarnation: { $0 == incA },
        readState: { .enabled },
        writeEnabled: { flag in
          writes.append(flag)
          return 0
        })
      try expect(r2Release == .restored, "R2-H2: Readback error after non-definitive write must restore EUI")
      try expect(writes == [false, true], "R2-H2: Must attempt restore writeEnabled(true)")

      // R2-H2: Definitive pre-delivery failure (.invalidUIElement) + readback .error must NOT restore.
      writes.removeAll()
      var r2DefReads = 0
      let tokenR2Def = UUID()
      store.acquire(
        token: tokenR2Def, incarnation: incReused,
        readState: {
          r2DefReads += 1
          return r2DefReads == 1 ? .enabled : .error(AXError.invalidUIElement.rawValue)
        },
        writeEnabled: { flag in
          writes.append(flag)
          return AXError.invalidUIElement.rawValue
        })
      let r2DefRelease = store.release(
        token: tokenR2Def, incarnation: incReused,
        isSameLiveIncarnation: { $0 == incReused },
        readState: { .enabled },
        writeEnabled: { flag in
          writes.append(flag)
          return 0
        })
      try expect(
        r2DefRelease == .skippedNotFlipped && writes == [false],
        "R2-H2: Definitive pre-delivery failure must not restore EUI")
    }

    // 3. proc_pidinfo -> launchDate -> nil incarnation fallback.
    await run("incarnation_resolver_fallback_chain") {
      let fromKernel = WindowLayoutProcessIncarnationResolver.resolve(
        pid: 42,
        kernelStartMicros: { _ in 999_123 },
        fallbackLaunchDate: { _ in Date(timeIntervalSince1970: 500) }
      )
      try expect(fromKernel?.launchTimeMicros == 999_123, "Kernel start time must take priority")

      let fromDate = WindowLayoutProcessIncarnationResolver.resolve(
        pid: 42,
        kernelStartMicros: { _ in nil },
        fallbackLaunchDate: { _ in Date(timeIntervalSince1970: 12.5) }
      )
      try expect(fromDate?.launchTimeMicros == 12_500_000, "launchDate fallback must be used when kernel returns nil")

      let fromDateWhenKernelZero = WindowLayoutProcessIncarnationResolver.resolve(
        pid: 42,
        kernelStartMicros: { _ in 0 },
        fallbackLaunchDate: { _ in Date(timeIntervalSince1970: 2.0) }
      )
      try expect(fromDateWhenKernelZero?.launchTimeMicros == 2_000_000, "Zero kernel time must fall back to launchDate")

      let nilBoth = WindowLayoutProcessIncarnationResolver.resolve(
        pid: 42,
        kernelStartMicros: { _ in nil },
        fallbackLaunchDate: { _ in nil }
      )
      try expect(nilBoth == nil, "Missing kernel and launchDate must return nil (no 0 sentinel)")
      try expect(WindowLayoutProcessIncarnation(pid: 0, launchTimeMicros: 100) == nil, "pid=0 must fail")
      try expect(WindowLayoutProcessIncarnation(pid: 100, launchTimeMicros: 0) == nil, "launchTimeMicros=0 must fail")
      try expect(WindowLayoutWindowKey.make(process: nil, windowID: 1) == nil, "nil incarnation must yield nil key")
      try expect(WindowLayoutWindowKey.make(process: incA, windowID: 0) == nil, "windowID=0 must yield nil key")
    }

    // 4. Role whitelist & unique CG window matching.
    await run("role_whitelist_and_cg_matching") {
      let validSnap = WindowLayoutRoleSnapshot(
        role: kAXWindowRole as String, roleError: nil,
        subrole: kAXStandardWindowSubrole as String, subroleError: nil,
        modal: false, modalError: nil,
        minimized: false, minimizedError: nil,
        fullScreen: false, fullScreenError: nil,
        cgLayer: Int(kCGNormalWindowLevel),
        positionSettable: true, sizeSettable: true,
        frame: frameW1
      )
      try expect(WindowLayoutTargetValidator.validateWindow(validSnap) == nil, "Valid standard window should pass")

      let sheet = WindowLayoutRoleSnapshot(
        role: kAXSheetRole as String, roleError: nil,
        subrole: kAXStandardWindowSubrole as String, subroleError: nil,
        modal: false, modalError: nil, minimized: false, minimizedError: nil,
        fullScreen: false, fullScreenError: nil, cgLayer: 0,
        positionSettable: true, sizeSettable: true, frame: frameW1)
      try expect(WindowLayoutTargetValidator.validateWindow(sheet) != nil, "AXSheet must be rejected")

      let nonZeroLayer = WindowLayoutRoleSnapshot(
        role: kAXWindowRole as String, roleError: nil,
        subrole: kAXStandardWindowSubrole as String, subroleError: nil,
        modal: false, modalError: nil, minimized: false, minimizedError: nil,
        fullScreen: false, fullScreenError: nil, cgLayer: 3,
        positionSettable: true, sizeSettable: true, frame: frameW1)
      try expect(WindowLayoutTargetValidator.validateWindow(nonZeroLayer) != nil, "Non-0 CG layer must be rejected")

      // C07: Mixed-layer same-bounds window must fail closed even if a layer-0 entry also matched.
      let mixedLayer = WindowLayoutRoleSnapshot(
        role: kAXWindowRole as String, roleError: nil,
        subrole: kAXStandardWindowSubrole as String, subroleError: nil,
        modal: false, modalError: nil, minimized: false, minimizedError: nil,
        fullScreen: false, fullScreenError: nil, cgLayer: 0,
        hasNonZeroLayerMatch: true,
        positionSettable: true, sizeSettable: true, frame: frameW1)
      try expect(
        WindowLayoutTargetValidator.validateWindow(mixedLayer) != nil,
        "C07: Mixed-layer same-bounds window must fail closed")

      let modal = WindowLayoutRoleSnapshot(
        role: kAXWindowRole as String, roleError: nil,
        subrole: kAXStandardWindowSubrole as String, subroleError: nil,
        modal: true, modalError: nil, minimized: false, minimizedError: nil,
        fullScreen: false, fullScreenError: nil, cgLayer: 0,
        positionSettable: true, sizeSettable: true, frame: frameW1)
      try expect(WindowLayoutTargetValidator.validateWindow(modal) != nil, "Modal window must be rejected")

      let minimized = WindowLayoutRoleSnapshot(
        role: kAXWindowRole as String, roleError: nil,
        subrole: kAXStandardWindowSubrole as String, subroleError: nil,
        modal: false, modalError: nil, minimized: true, minimizedError: nil,
        fullScreen: false, fullScreenError: nil, cgLayer: 0,
        positionSettable: true, sizeSettable: true, frame: frameW1)
      try expect(WindowLayoutTargetValidator.validateWindow(minimized) != nil, "Minimized window must be rejected")

      let nonSettable = WindowLayoutRoleSnapshot(
        role: kAXWindowRole as String, roleError: nil,
        subrole: kAXStandardWindowSubrole as String, subroleError: nil,
        modal: false, modalError: nil, minimized: false, minimizedError: nil,
        fullScreen: false, fullScreenError: nil, cgLayer: 0,
        positionSettable: true, sizeSettable: false, frame: frameW1)
      try expect(WindowLayoutTargetValidator.validateWindow(nonSettable) != nil, "Non-settable size must be rejected")

      // C08: Exactly 80x80 (minimumDimension, e.g. center 10% clamp) must be allowed; 79x80 rejected.
      let exactMin = WindowLayoutRoleSnapshot(
        role: kAXWindowRole as String, roleError: nil,
        subrole: kAXStandardWindowSubrole as String, subroleError: nil,
        modal: false, modalError: nil, minimized: false, minimizedError: nil,
        fullScreen: false, fullScreenError: nil, cgLayer: 0,
        positionSettable: true, sizeSettable: true,
        frame: WindowLayoutRect(x: 0, y: 0, width: 80, height: 80))
      try expect(
        WindowLayoutTargetValidator.validateWindow(exactMin) == nil,
        "C08: Exactly 80x80 window must pass validateWindow")

      let tooSmall = WindowLayoutRoleSnapshot(
        role: kAXWindowRole as String, roleError: nil,
        subrole: kAXStandardWindowSubrole as String, subroleError: nil,
        modal: false, modalError: nil, minimized: false, minimizedError: nil,
        fullScreen: false, fullScreenError: nil, cgLayer: 0,
        positionSettable: true, sizeSettable: true,
        frame: WindowLayoutRect(x: 0, y: 0, width: 79, height: 80))
      try expect(WindowLayoutTargetValidator.validateWindow(tooSmall) != nil, "79x80 window must be rejected")

      try expect(
        WindowLayoutTargetValidator.validateApp(selfApp, ignoredBundleIDs: []) != nil,
        "Self app must be rejected")
      try expect(
        WindowLayoutTargetValidator.validateApp(
          WindowLayoutAppInfo(
            pid: 99, bundleIdentifier: "com.apple.dock", localizedName: "Dock",
            isRegularPolicy: true, isHidden: false, isTerminated: false, isSelf: false),
          ignoredBundleIDs: []) != nil,
        "System dock must be rejected")

      // CG window matching (unique vs ambiguous vs non-zero layer vs out-of-tolerance).
      let menuTop = 900.0
      let axBounds = WindowLayoutGeometry.appKitToAX(frameW1, menuBarTopY: menuTop)
      let unique = WindowLayoutCGWindowMatcher.matchUniqueNormalWindow(
        appKitFrame: frameW1, ownerPID: 1001,
        cgWindows: [WindowLayoutCGWindowDescriptor(windowID: 77, ownerPID: 1001, layer: 0, cgBounds: axBounds)],
        menuBarTopY: menuTop)
      try expect(unique.windowID == 77 && unique.matchCount == 1, "Unique match must return windowID 77")

      let ambiguous = WindowLayoutCGWindowMatcher.matchUniqueNormalWindow(
        appKitFrame: frameW1, ownerPID: 1001,
        cgWindows: [
          WindowLayoutCGWindowDescriptor(windowID: 77, ownerPID: 1001, layer: 0, cgBounds: axBounds),
          WindowLayoutCGWindowDescriptor(windowID: 78, ownerPID: 1001, layer: 0, cgBounds: axBounds),
        ],
        menuBarTopY: menuTop)
      try expect(ambiguous.windowID == nil && ambiguous.matchCount == 2, "Ambiguous match must yield nil windowID")

      let floating = WindowLayoutCGWindowMatcher.matchUniqueNormalWindow(
        appKitFrame: frameW1, ownerPID: 1001,
        cgWindows: [WindowLayoutCGWindowDescriptor(windowID: 79, ownerPID: 1001, layer: 8, cgBounds: axBounds)],
        menuBarTopY: menuTop)
      try expect(floating.windowID == nil && floating.hasNonZeroLayerMatch, "Floating layer must not return normal windowID")

      let far = WindowLayoutCGWindowMatcher.matchUniqueNormalWindow(
        appKitFrame: frameW1, ownerPID: 1001,
        cgWindows: [
          WindowLayoutCGWindowDescriptor(
            windowID: 80, ownerPID: 1001, layer: 0,
            cgBounds: WindowLayoutRect(x: axBounds.x + 10, y: axBounds.y, width: axBounds.width, height: axBounds.height))
        ],
        menuBarTopY: menuTop)
      try expect(far.windowID == nil && far.matchCount == 0, "Bounds outside 2pt tolerance must not match")
    }

    // 5. Ignored app blocking hotkeys, windowPicker, /win, AND Menu Bar.
    await run("ignored_app_blocks_all_four_entries") {
      let (defaults, suite) = makeIsolatedDefaults()
      defer { defaults.removePersistentDomain(forName: suite) }
      let store = WindowLayoutPreferencesStore(defaults: defaults)
      let hotKeyBackend = FakeHotKeyBackend()
      let registry = GlobalHotKeyRegistry(backend: hotKeyBackend)
      let ax = FakeAXBackend()
      ax.setFocusedWindow(pid: appA.pid, windowID: 101, incarnation: incA, frame: frameW1)
      ax.setFocusedWindow(pid: ignoredApp.pid, windowID: 202, incarnation: nil, frame: frameW1)
      let apps = FakeSystemApps()
      apps.currentFrontmost = appA
      apps.knownApps = [appA.pid: appA, ignoredApp.pid: ignoredApp]
      let coordinator = WindowLayoutCoordinator(
        store: store,
        hotKey: registry.makeWindowLayoutAdapter(),
        axBackend: ax,
        systemApps: apps,
        recordingLease: registry.makeRecordingLeaseCoordinator()
      )
      coordinator.start()
      _ = coordinator.addIgnoredBundleIdentifier(ignoredApp.bundleIdentifier!)
      coordinator.setEnabled(true)
      try expect(coordinator.isPickerRegistered, "Picker should register for non-ignored app")
      try expect(!coordinator.registeredActions.isEmpty, "Actions should register for non-ignored app")

      // Switch frontmost to ignored app.
      apps.currentFrontmost = ignoredApp
      coordinator.handleFrontmostAppChanged(ignoredApp)
      try expect(coordinator.isPausedForIgnoredApp, "Ignored app must pause hotkeys")
      try expect(!coordinator.isPickerRegistered, "Picker must unregister for ignored app")
      try expect(coordinator.registeredActions.isEmpty, "Actions must unregister for ignored app")

      let capturesBefore = ax.captureCount
      coordinator.handleActionHotKey(.leftHalf)
      try expect(ax.captureCount == capturesBefore && ax.applyCount == 0, "Action hotkey must be blocked")

      coordinator.showPicker()
      try expect(coordinator.picker.state.unavailableMessage != nil, "Picker must show unavailable message")
      try expect(ax.captureCount == capturesBefore, "Picker must not capture ignored app")
      coordinator.picker.hide(notifyCancel: false)

      try expect(coordinator.captureTargetForQuickCommand() == nil, "/win capture must return nil for ignored app")
      try expect(ax.captureCount == capturesBefore, "/win capture must not invoke AX for ignored app")

      let ignoredTarget = WindowLayoutCapturedTarget(
        handle: WindowLayoutTargetHandle(),
        pid: ignoredApp.pid,
        bundleIdentifier: ignoredApp.bundleIdentifier,
        applicationName: ignoredApp.localizedName,
        incarnation: nil,
        windowID: 202,
        preCaptureFrame: frameW1,
        displayTopologyGeneration: coordinator.currentDisplayTopologyGeneration,
        presentationGeneration: 1
      )
      let err = coordinator.executeQuickCommand(spec: .action(.leftHalf), capturedOpaque: ignoredTarget)
      try expect(err != nil && ax.applyCount == 0, "/win execute must reject ignored target")

      coordinator.executeFromMenuBar(.leftHalf)
      try expect(ax.captureCount == capturesBefore && ax.applyCount == 0, "Menu bar must reject ignored app")

      // Switch back to non-ignored app -> hotkeys restore.
      apps.currentFrontmost = appA
      coordinator.handleFrontmostAppChanged(appA)
      try expect(!coordinator.isPausedForIgnoredApp, "Switching back must resume")
      try expect(coordinator.isPickerRegistered, "Picker must re-register when leaving ignored app")
      try expect(!coordinator.registeredActions.isEmpty, "Actions must re-register when leaving ignored app")
      coordinator.shutdown()
      registry.shutdown()
    }

    // 6. Atomic register-new-then-unregister-old hotkey replacement & rollback.
    await run("hotkey_atomic_register_new_before_unregister_old_and_rollback") {
      let backend = FakeHotKeyBackend()
      let registry = GlobalHotKeyRegistry(backend: backend)
      let adapter = registry.makeWindowLayoutAdapter()
      let shortcutA = WindowLayoutShortcut(keyCode: UInt16(kVK_LeftArrow), command: false, shift: false, option: true, control: true)
      let shortcutB = WindowLayoutShortcut(keyCode: UInt16(kVK_RightArrow), command: false, shift: false, option: true, control: true)
      let shortcutC = WindowLayoutShortcut(keyCode: UInt16(kVK_ANSI_M), command: false, shift: false, option: true, control: true)

      let r1 = adapter.registerAction(.leftHalf, shortcut: shortcutA, onTrigger: {})
      try expect(r1.registered, "Initial register A must succeed")
      backend.resetEvents()

      let r2 = adapter.registerAction(.leftHalf, shortcut: shortcutB, onTrigger: {})
      try expect(r2.registered, "Replace A -> B must succeed")
      try expect(backend.events.count == 2, "Expected exactly [register(B), unregister(A)] (got \(backend.events))")
      if case .register(let chord, _, _) = backend.events[0],
        case .unregister = backend.events[1]
      {
        try expect(chord.keyCode == shortcutB.keyCode, "First event must register new chord B")
      } else {
        throw HarnessError.assertionFailed("Order must be register-new BEFORE unregister-old: \(backend.events)")
      }

      // Force C to fail with conflict -> B must stay active and NOT be unregistered.
      let mods = UInt32(optionKey | controlKey)
      backend.failingChords[GlobalHotKeyChord(keyCode: shortcutC.keyCode, modifiers: mods)] =
        OSStatus(eventHotKeyExistsErr)
      backend.resetEvents()
      let r3 = adapter.registerAction(.leftHalf, shortcut: shortcutC, onTrigger: {})
      try expect(!r3.registered, "Conflicting replace B -> C must fail")
      try expect(r3.error?.contains("已保留原有快捷键") == true, "Failure must report rollback preservation")
      try expect(backend.events.isEmpty, "Failed replace must not unregister old binding B")
      try expect(backend.activeTokens.count == 1, "Old binding B must remain active")

      // Same-chord refresh must not churn backend registrations.
      var fired = false
      backend.resetEvents()
      let r4 = adapter.registerAction(.leftHalf, shortcut: shortcutB, onTrigger: { fired = true })
      try expect(r4.registered && backend.events.isEmpty, "Same chord refresh must not re-register")
      if let onlyID = backend.activeTokens.values.first?.id {
        backend.simulatePress(id: onlyID)
      }
      try expect(fired, "Refreshed callback must fire")
      registry.shutdown()
    }

    // 7. Shared recording suspension lease across Clipboard / SmartBreak / WindowLayout.
    await run("shared_recording_suspension_lease") {
      let backend = FakeHotKeyBackend()
      let registry = GlobalHotKeyRegistry(backend: backend)
      let leaseCoord = registry.makeRecordingLeaseCoordinator()
      let clipboard = registry.makeClipboardAdapter()
      let smartBreak = registry.makeSmartBreakAdapter()
      let winAdapter = registry.makeWindowLayoutAdapter()
      var suspendedChanges: [Bool] = []
      registry.onRecordingStateDidChange = { suspendedChanges.append($0) }

      let clipKey = ClipboardHotKey(keyCode: UInt16(kVK_ANSI_V), modifiers: [.control, .option])!
      let sbKey = SmartBreakShortcut(keyCode: UInt16(kVK_ANSI_B), command: false, shift: false, option: true, control: true)
      let winKey = WindowLayoutShortcut(keyCode: UInt16(kVK_LeftArrow), command: false, shift: false, option: true, control: true)
      let conflictingWinKey = WindowLayoutShortcut(keyCode: UInt16(kVK_ANSI_V), command: false, shift: false, option: true, control: true)

      try expect(clipboard.replace(with: clipKey, onPress: {}) == .registered, "Clipboard register")
      try expect(smartBreak.register(shortcut: sbKey, onTrigger: {}), "SmartBreak register")
      try expect(winAdapter.registerAction(.leftHalf, shortcut: winKey, onTrigger: {}).registered, "WindowLayout register")
      try expect(backend.activeTokens.count == 3, "3 active Carbon tokens before lease")

      let leaseClipboard = leaseCoord.begin(owner: "clipboard")
      try expect(registry.isRecordingSuspended, "Registry must suspend on first lease")
      try expect(backend.activeTokens.isEmpty, "Active registrations must be suspended")

      // Logical conflict table (`reservedShortcuts`) must stay intact while suspended!
      let dup = winAdapter.registerAction(.rightHalf, shortcut: conflictingWinKey, onTrigger: {})
      try expect(!dup.registered, "Conflict check must still reject clipboard's reserved chord while suspended")

      let leaseSmartBreak = leaseCoord.begin(owner: "smartBreak")
      let leaseWindow = leaseCoord.begin(owner: "windowLayout.picker")
      try expect(registry.activeRecordingLeaseCount == 3, "3 overlapping leases expected")

      leaseCoord.end(leaseClipboard)
      try expect(registry.isRecordingSuspended, "Still suspended with 2 leases remaining")
      leaseCoord.end(leaseClipboard) // double end must be idempotent
      try expect(registry.activeRecordingLeaseCount == 2, "Double end must not decrement count")

      leaseCoord.end(leaseSmartBreak)
      try expect(registry.isRecordingSuspended, "Still suspended with windowLayout lease remaining")
      try expect(backend.activeTokens.isEmpty, "Still 0 active Carbon tokens")

      leaseCoord.end(leaseWindow)
      try expect(!registry.isRecordingSuspended, "Last lease end must resume")
      try expect(backend.activeTokens.count == 3, "All 3 registrations must restore")
      try expect(suspendedChanges == [true, false], "Aggregate callbacks should be [true, false]")

      // Gate window layout restoration off while keeping Clipboard & SmartBreak restored.
      registry.shouldRestoreWindowLayoutAfterRecording = { false }
      let t = leaseCoord.begin(owner: "clipboard")
      leaseCoord.end(t)
      try expect(backend.activeTokens.count == 2, "WindowLayout must stay unregistered when gate returns false")
      registry.shutdown()
    }

    // 8. Loop picker open -> hover/select -> preview frame + Reduce Motion -> commit/Esc.
    await run("loop_picker_preview_reduce_motion_commit_and_esc") {
      let (defaults, suite) = makeIsolatedDefaults()
      defer { defaults.removePersistentDomain(forName: suite) }
      let store = WindowLayoutPreferencesStore(defaults: defaults)
      let hotKeyBackend = FakeHotKeyBackend()
      let registry = GlobalHotKeyRegistry(backend: hotKeyBackend)
      let ax = FakeAXBackend()
      ax.setFocusedWindow(pid: appA.pid, windowID: 101, incarnation: incA, frame: frameW1)
      let apps = FakeSystemApps()
      apps.currentFrontmost = appA
      apps.reduceMotion = false
      let coordinator = WindowLayoutCoordinator(
        store: store,
        hotKey: registry.makeWindowLayoutAdapter(),
        axBackend: ax,
        systemApps: apps
      )
      coordinator.start()
      coordinator.setEnabled(true)

      coordinator.showPicker()
      try await waitUntil("Picker must be visible after async capture") { coordinator.picker.isVisible }
      try expect(coordinator.picker.previewIgnoresMouseEvents, "Preview overlay must ignore mouse events")
      let firstPreview = coordinator.picker.lastPreviewRect
      try expect(firstPreview != nil, "Preview rect must be computed on open")
      coordinator.picker.moveSelection(delta: 1)
      let secondPreview = coordinator.picker.lastPreviewRect
      try expect(secondPreview != nil && secondPreview != firstPreview, "Selection move must update preview rect")
      let releasesBeforeEsc = ax.releaseCount
      coordinator.picker.hide(notifyCancel: true)
      try expect(!coordinator.picker.isVisible && !coordinator.picker.previewIsVisible, "Esc must hide picker and preview")
      try expect(ax.releaseCount > releasesBeforeEsc, "Esc must release captured target handle")

      // Open with Reduce Motion enabled and commit.
      apps.reduceMotion = true
      coordinator.showPicker()
      try await waitUntil("Picker must reopen for commit") { coordinator.picker.isVisible }
      try expect(coordinator.picker.state.reduceMotion, "Picker must respect reduceMotion")
      coordinator.picker.selectIndex(0)
      coordinator.picker.commitSelection()
      try await waitForApplyCount(ax, expected: 1)
      await waitForMainIdle()
      try expect(!coordinator.picker.isVisible && !coordinator.picker.previewIsVisible, "Commit must hide picker and preview")
      try expect(ax.applyRecords.last?.spec == .action(.leftHalf), "Commit must apply selected action")
      // C04: Verify handle refCount strictly returned to 0 after picker commit.
      try expect(
        ax.handleRefCount(ax.applyRecords[0].target.handle) == 0,
        "C04: Picker commit must release handle down to refCount=0")
      coordinator.shutdown()
      registry.shutdown()
    }

    // 9. /win immutable W1 -> W2 target capture protection (never re-queries focused window).
    await run("quick_command_immutable_w1_to_w2_protection") {
      let (defaults, suite) = makeIsolatedDefaults()
      defer { defaults.removePersistentDomain(forName: suite) }
      let store = WindowLayoutPreferencesStore(defaults: defaults)
      let registry = GlobalHotKeyRegistry(backend: FakeHotKeyBackend())
      let ax = FakeAXBackend()
      ax.setFocusedWindow(pid: appA.pid, windowID: 101, incarnation: incA, frame: frameW1)
      let apps = FakeSystemApps()
      apps.currentFrontmost = appA
      let coordinator = WindowLayoutCoordinator(
        store: store,
        hotKey: registry.makeWindowLayoutAdapter(),
        axBackend: ax,
        systemApps: apps
      )
      coordinator.start()
      coordinator.setEnabled(true)

      let captured = coordinator.captureTargetForQuickCommand()
      try expect(captured != nil, "Pre-present capture must succeed for W1")
      let capturesAfterPrePresent = ax.captureCount

      // Switch App A's live focused window W1 -> W2 while panel is open!
      ax.setFocusedWindow(pid: appA.pid, windowID: 102, incarnation: incA, frame: frameW2)
      let err = coordinator.executeQuickCommand(spec: .action(.rightHalf), capturedOpaque: captured)
      try expect(err == nil, "/win execute should succeed")
      try await waitForApplyCount(ax, expected: 1)
      try expect(ax.captureCount == capturesAfterPrePresent, "/win must NEVER re-query focused window")
      let appliedTarget = ax.applyRecords[0].target
      try expect(appliedTarget.windowID == 101, "/win must apply to immutable W1 (101), not W2 (102)")
      try expectRectApprox(appliedTarget.preCaptureFrame, frameW1, "/win preCaptureFrame must be W1")

      // nil captured target must fail without querying focused window.
      let nilErr = coordinator.executeQuickCommand(spec: .action(.leftHalf), capturedOpaque: nil)
      try expect(nilErr != nil && ax.captureCount == capturesAfterPrePresent, "nil target must fail without AX query")
      coordinator.shutdown()
      registry.shutdown()
    }

    // 10. Menu Bar external-frontmost live W1 -> W2 vs DevPilot-frontmost pre-activation snapshot.
    await run("menu_bar_external_live_w1_to_w2_vs_self_fallback") {
      let (defaults, suite) = makeIsolatedDefaults()
      defer { defaults.removePersistentDomain(forName: suite) }
      let store = WindowLayoutPreferencesStore(defaults: defaults)
      let registry = GlobalHotKeyRegistry(backend: FakeHotKeyBackend())
      let ax = FakeAXBackend()
      ax.setFocusedWindow(pid: appA.pid, windowID: 101, incarnation: incA, frame: frameW1)
      let apps = FakeSystemApps()
      apps.currentFrontmost = appA
      apps.knownApps = [appA.pid: appA, selfApp.pid: selfApp]
      let coordinator = WindowLayoutCoordinator(
        store: store,
        hotKey: registry.makeWindowLayoutAdapter(),
        axBackend: ax,
        systemApps: apps
      )
      coordinator.start()
      coordinator.setEnabled(true)

      // External app stays frontmost and switches W1 -> W2.
      ax.setFocusedWindow(pid: appA.pid, windowID: 102, incarnation: incA, frame: frameW2)
      coordinator.executeFromMenuBar(.leftHalf)
      try await waitForApplyCount(ax, expected: 1)
      await waitForMainIdle()
      try expect(ax.applyRecords[0].target.windowID == 102, "External frontmost must resolve live W2")
      try expect(
        ax.handleRefCount(ax.applyRecords[0].target.handle) == 0,
        "C04: Menu bar live handle must release to refCount=0")

      // C06 + R2-M3: Deactivate App A captures snapshot of W102 while DevPilot is frontmost;
      // switch to W103 while DevPilot stays frontmost must still reuse W102 without re-querying!
      apps.currentFrontmost = selfApp
      coordinator.handleAppDeactivated(appA)
      let capturesAfterDeactivate = ax.captureCount
      try await waitUntil("Deactivation snapshot must complete") { ax.captureCount > capturesAfterDeactivate }
      await waitForMainIdle()
      ax.setFocusedWindow(pid: appA.pid, windowID: 103, incarnation: incA, frame: frameW1)
      let capturesBeforeMenuSelf = ax.captureCount
      coordinator.executeFromMenuBar(.rightHalf)
      try await waitForApplyCount(ax, expected: 2)
      await waitForMainIdle()
      try expect(ax.captureCount == capturesBeforeMenuSelf, "C06: DevPilot frontmost must reuse snapshot without re-querying")
      try expect(ax.applyRecords[1].target.pid == appA.pid, "DevPilot frontmost must target pre-activation app")
      try expect(ax.applyRecords[1].target.windowID == 102, "C06: DevPilot frontmost must target pre-activation window W102, not W103")
      try expect(apps.activatedPIDs.last == appA.pid, "DevPilot frontmost must restore focus to target app after apply")

      // R2-M3: If frontmost is NOT DevPilot when deactivation snapshot finishes, drop the stale snapshot.
      let otherApp = WindowLayoutAppInfo(
        pid: 1009, bundleIdentifier: "com.example.other", localizedName: "Other",
        isRegularPolicy: true, isHidden: false, isTerminated: false, isSelf: false)
      apps.currentFrontmost = otherApp
      let capBeforeR2M3 = ax.captureCount
      coordinator.handleAppDeactivated(appA)
      try await waitUntil("R2-M3 deactivation capture runs") { ax.captureCount > capBeforeR2M3 }
      await waitForMainIdle()
      apps.currentFrontmost = nil
      coordinator.executeFromMenuBar(.leftHalf)
      await waitForMainIdle()
      try expect(ax.applyCount == 2, "C06/R2-M3: nil frontmost must reject instead of falling back to snapshot")
      coordinator.shutdown()
      registry.shutdown()
    }

    // 11. Partial-failure undo preservation & restore peek -> apply -> commitPop.
    await run("partial_failure_undo_preservation_and_restore_commit_pop") {
      let (defaults, suite) = makeIsolatedDefaults()
      defer { defaults.removePersistentDomain(forName: suite) }
      let store = WindowLayoutPreferencesStore(defaults: defaults)
      let registry = GlobalHotKeyRegistry(backend: FakeHotKeyBackend())
      let ax = FakeAXBackend()
      ax.setFocusedWindow(pid: appA.pid, windowID: 101, incarnation: incA, frame: frameW1)
      let apps = FakeSystemApps()
      apps.currentFrontmost = appA
      let coordinator = WindowLayoutCoordinator(
        store: store,
        hotKey: registry.makeWindowLayoutAdapter(),
        axBackend: ax,
        systemApps: apps
      )
      coordinator.start()
      coordinator.setEnabled(true)

      // Partial failure without revert MUST preserve preOpRect for undo.
      ax.setNextOutcome(
        .partiallyApplied(
          lastObservedRect: WindowLayoutRect(x: 0, y: 24, width: 720, height: 600),
          preOpRect: frameW1,
          reason: "partial",
          reverted: false,
          euiRestore: .skippedNotFlipped
        ))
      coordinator.handleActionHotKey(.leftHalf)
      try await waitForApplyCount(ax, expected: 1)
      try expect(coordinator.trackedHistoryWindowCount == 1, "Unreverted partial failure must preserve undo entry")

      // Restore failing unchanged MUST keep history entry intact.
      ax.setNextOutcome(.failedUnchanged(reason: "restore failed", euiRestore: .skippedNotFlipped))
      coordinator.handleActionHotKey(.restore)
      try await waitForApplyCount(ax, expected: 2)
      try expectRectApprox(ax.applyRecords[1].restoreReference, frameW1, "Restore must peek frameW1")
      try expect(coordinator.trackedHistoryWindowCount == 1, "Failed restore must NOT pop history")

      // Restore partially failing MUST keep history entry intact.
      ax.setNextOutcome(
        .partiallyApplied(
          lastObservedRect: frameW2, preOpRect: frameW2, reason: "partial restore",
          reverted: false, euiRestore: .skippedNotFlipped))
      coordinator.handleActionHotKey(.restore)
      try await waitForApplyCount(ax, expected: 3)
      try expect(coordinator.trackedHistoryWindowCount == 1, "Partial restore must NOT pop history")

      // Successful restore commits pop.
      ax.setNextOutcome(.applied(actualRect: frameW1, preOpRect: frameW2, euiRestore: .skippedNotFlipped))
      coordinator.handleActionHotKey(.restore)
      try await waitForApplyCount(ax, expected: 4)
      try expect(coordinator.trackedHistoryWindowCount == 0, "Verified restore must commitPop history")
      coordinator.shutdown()
      registry.shutdown()
    }

    // 12. Display topology change cancelling pending settle.
    await run("display_topology_change_cancels_pending_settle") {
      let (defaults, suite) = makeIsolatedDefaults()
      defer { defaults.removePersistentDomain(forName: suite) }
      let store = WindowLayoutPreferencesStore(defaults: defaults)
      let registry = GlobalHotKeyRegistry(backend: FakeHotKeyBackend())
      let ax = FakeAXBackend()
      ax.setFocusedWindow(pid: appA.pid, windowID: 101, incarnation: incA, frame: frameW1)
      let apps = FakeSystemApps()
      apps.currentFrontmost = appA
      let coordinator = WindowLayoutCoordinator(
        store: store,
        hotKey: registry.makeWindowLayoutAdapter(),
        axBackend: ax,
        systemApps: apps
      )
      coordinator.start()
      coordinator.setEnabled(true)
      let genBefore = coordinator.currentDisplayTopologyGeneration
      coordinator.showPicker()

      ax.setSettleHook(delayMs: 120) {}
      coordinator.handleActionHotKey(.leftHalf)
      try await waitUntil("In-flight apply must start before topology change") { ax.applyCount == 1 }
      coordinator.handleDisplayTopologyChanged()
      try await waitUntil("In-flight apply record must finish") { ax.applyRecords.count == 1 }
      await waitForMainIdle()

      let record = ax.applyRecords[0]
      try expect(coordinator.currentDisplayTopologyGeneration == genBefore + 1, "Topology generation must increment")
      try expect(!record.topologyValidAfterSettle, "isTopologyValid must turn false after topology change")
      try expect(record.cancelledAfterSettle, "shouldCancel must turn true after topology change")
      try expect(!coordinator.picker.isVisible, "Picker must close on topology change")
      coordinator.shutdown()
      registry.shutdown()
    }

    // 12b. C01: Superseding Op A with Op B still reconciles Op A's undo bookkeeping.
    await run("c01_superseding_operation_reconciles_undo_bookkeeping") {
      let (defaults, suite) = makeIsolatedDefaults()
      defer { defaults.removePersistentDomain(forName: suite) }
      let store = WindowLayoutPreferencesStore(defaults: defaults)
      let registry = GlobalHotKeyRegistry(backend: FakeHotKeyBackend())
      let ax = FakeAXBackend()
      ax.setFocusedWindow(pid: appA.pid, windowID: 101, incarnation: incA, frame: frameW1)
      let apps = FakeSystemApps()
      apps.currentFrontmost = appA
      let coordinator = WindowLayoutCoordinator(
        store: store,
        hotKey: registry.makeWindowLayoutAdapter(),
        axBackend: ax,
        systemApps: apps
      )
      coordinator.start()
      coordinator.setEnabled(true)

      // Make Op A return .applied even though superseded while in flight (simulating race where physical write won).
      ax.setSettleHook(delayMs: 80) {}
      ax.setNextOutcome(
        .applied(actualRect: WindowLayoutRect(x: 0, y: 24, width: 720, height: 852), preOpRect: frameW1, euiRestore: .skippedNotFlipped),
        forceEvenIfCancelled: true
      )
      // Op A uses windowID=101; Op B supersedes with windowID=202 while A finishes.
      let tA = coordinator.captureTargetForQuickCommand()!
      ax.setFocusedWindow(pid: appA.pid, windowID: 202, incarnation: incA, frame: frameW2)
      let tB = coordinator.captureTargetForQuickCommand()!
      _ = coordinator.executeQuickCommand(spec: .action(.leftHalf), capturedOpaque: tA)
      try await waitUntil("Op A must enter applyLayout") { ax.applyCount == 1 }
      // Now start Op B, superseding Op A's activeOperationID.
      ax.setSettleHook(delayMs: 0) {}
      ax.setNextOutcome(nil, forceEvenIfCancelled: false)
      _ = coordinator.executeQuickCommand(spec: .action(.rightHalf), capturedOpaque: tB)
      try await waitForApplyCount(ax, expected: 2)
      await waitForMainIdle()
      // BOTH superseded Op A (window 101) AND Op B (window 202) must be reconciled into history!
      try expect(
        coordinator.trackedHistoryWindowCount == 2,
        "C01: Both superseded Op A and superseding Op B must be tracked (got \(coordinator.trackedHistoryWindowCount))")
      // Now verify an unreverted partial failure on a superseded handle also reconciles:
      // directly check handle refCount == 0 for borrowed /win handles after release.
      coordinator.releaseCapturedTarget(tA)
      coordinator.releaseCapturedTarget(tB)
      if let capA = tA as? WindowLayoutCapturedTarget, let capB = tB as? WindowLayoutCapturedTarget {
        try expect(ax.handleRefCount(capA.handle) == 0, "C04: Borrowed /win handle A released to 0")
        try expect(ax.handleRefCount(capB.handle) == 0, "C04: Borrowed /win handle B released to 0")
      }
      // Early rejection (.restore with empty history) must release owned hotkey handle to 0.
      ax.setFocusedWindow(pid: appA.pid, windowID: 303, incarnation: incA, frame: frameW1)
      let beforeRestoreRejectReleases = ax.releaseCount
      coordinator.handleActionHotKey(.restore)
      try await waitUntil("Restore early rejection must release owned handle") {
        ax.releaseCount > beforeRestoreRejectReleases
      }
      coordinator.shutdown()
      registry.shutdown()
    }

    // 12c. C10: SmartBreak adapter isRegistered reflects live registry state + restoration error.
    await run("c10_smart_break_adapter_live_status_and_restoration_error") {
      let backend = FakeHotKeyBackend()
      let registry = GlobalHotKeyRegistry(backend: backend)
      let sb = registry.makeSmartBreakAdapter()
      let sbKey = SmartBreakShortcut(
        keyCode: UInt16(kVK_ANSI_B), command: false, shift: false, option: true, control: true)
      try expect(sb.register(shortcut: sbKey, onTrigger: {}), "SmartBreak register succeeds")
      try expect(sb.isRegistered, "SmartBreak reports registered while active")
      let lease = registry.beginRecordingLease(owner: "clipboard")
      try expect(!sb.isRegistered, "C10: isRegistered must reflect suspended/unregistered live state")
      // Force restore failure when lease ends.
      let mods = UInt32(optionKey | controlKey)
      backend.failingChords[GlobalHotKeyChord(keyCode: sbKey.keyCode, modifiers: mods)] =
        OSStatus(eventHotKeyExistsErr)
      registry.endRecordingLease(lease)
      try expect(!sb.isRegistered, "C10: isRegistered must stay false after failed restore")
      try expect(sb.registrationError?.contains("无法恢复") == true, "C10: restoration error must be surfaced")
      sb.unregister()
      try expect(sb.registrationError == nil, "Unregister clears restoration error")
      registry.shutdown()
    }

    // 12d. C12 (both sites): Non-cycled custom layouts survive pruneExitedHistoryIfNeeded & handleAppTerminated.
    await run("c12_non_cycled_custom_history_preserved_on_prune_and_terminate") {
      let (defaults, suite) = makeIsolatedDefaults()
      defer { defaults.removePersistentDomain(forName: suite) }
      let store = WindowLayoutPreferencesStore(defaults: defaults)
      let registry = GlobalHotKeyRegistry(backend: FakeHotKeyBackend())
      let ax = FakeAXBackend()
      let apps = FakeSystemApps()
      let coordinator = WindowLayoutCoordinator(
        store: store,
        hotKey: registry.makeWindowLayoutAdapter(),
        axBackend: ax,
        systemApps: apps
      )
      coordinator.start()
      coordinator.setEnabled(true)

      // Apply custom (non-cycled!) layout to 18 distinct windows (> 16 triggers pruneExitedHistoryIfNeeded).
      for idx in 1...18 {
        let pid = Int32(2000 + idx)
        let app = WindowLayoutAppInfo(
          pid: pid, bundleIdentifier: "com.example.w\(idx)", localizedName: "App\(idx)",
          isRegularPolicy: true, isHidden: false, isTerminated: false, isSelf: false)
        let inc = WindowLayoutProcessIncarnation(pid: pid, launchTimeMicros: UInt64(1_700_000_000_000 + idx))!
        apps.currentFrontmost = app
        ax.setFocusedWindow(pid: pid, windowID: UInt32(idx), incarnation: inc, frame: frameW1)
        let cap = coordinator.captureTargetForQuickCommand()!
        let err = coordinator.executeQuickCommand(
          spec: .custom(WindowLayoutCustomSpec(axis: .center, fraction: 0.6)),
          capturedOpaque: cap
        )
        try expect(err == nil, "Custom apply \(idx) should succeed")
        try await waitForApplyCount(ax, expected: idx)
        await waitForMainIdle()
        coordinator.releaseCapturedTarget(cap)
      }
      // All 18 live non-cycled windows must STILL be tracked (not wiped by cycleByWindow prune!).
      try expect(
        coordinator.trackedHistoryWindowCount == 18,
        "C12: pruneExitedHistoryIfNeeded must preserve all 18 live non-cycled custom windows (got \(coordinator.trackedHistoryWindowCount))")

      // Terminating PID 2001 must drop ONLY PID 2001, keeping the other 17 non-cycled windows.
      coordinator.handleAppTerminated(pid: 2001)
      try expect(
        coordinator.trackedHistoryWindowCount == 17,
        "C12: handleAppTerminated must keep remaining 17 live non-cycled windows (got \(coordinator.trackedHistoryWindowCount))")

      // C13: isActiveForCapture must be false in recovery and disabled states.
      try expect(coordinator.isActiveForCapture, "C13: isActiveForCapture true while enabled & healthy")
      coordinator.setEnabled(false)
      try expect(!coordinator.isActiveForCapture, "C13: isActiveForCapture false while disabled")
      coordinator.shutdown()
      registry.shutdown()
    }

    // 12e. R2-H1: Two overlapping same-window restores must never double-pop R1 + R0.
    await run("r2_h1_overlapping_same_window_restores_never_double_pop") {
      let (defaults, suite) = makeIsolatedDefaults()
      defer { defaults.removePersistentDomain(forName: suite) }
      let store = WindowLayoutPreferencesStore(defaults: defaults)
      let registry = GlobalHotKeyRegistry(backend: FakeHotKeyBackend())
      let ax = FakeAXBackend()
      let apps = FakeSystemApps()
      apps.currentFrontmost = appA
      let coordinator = WindowLayoutCoordinator(
        store: store,
        hotKey: registry.makeWindowLayoutAdapter(),
        axBackend: ax,
        systemApps: apps
      )
      coordinator.start()
      coordinator.setEnabled(true)

      let frameR0 = WindowLayoutRect(x: 50, y: 50, width: 700, height: 500)
      let frameR1 = WindowLayoutRect(x: 150, y: 120, width: 820, height: 600)
      let frameR2 = WindowLayoutRect(x: 240, y: 160, width: 920, height: 680)

      // Push R0 onto window 101's undo stack.
      ax.setFocusedWindow(pid: appA.pid, windowID: 101, incarnation: incA, frame: frameR0)
      ax.setNextOutcome(.applied(actualRect: frameR1, preOpRect: frameR0, euiRestore: .skippedNotFlipped))
      let t0 = coordinator.captureTargetForQuickCommand()!
      _ = coordinator.executeQuickCommand(spec: .action(.leftHalf), capturedOpaque: t0)
      try await waitForApplyCount(ax, expected: 1)
      await waitForMainIdle()
      coordinator.releaseCapturedTarget(t0)

      // Push R1 onto window 101's undo stack (stack is now [R0, R1]).
      ax.setFocusedWindow(pid: appA.pid, windowID: 101, incarnation: incA, frame: frameR1)
      ax.setNextOutcome(.applied(actualRect: frameR2, preOpRect: frameR1, euiRestore: .skippedNotFlipped))
      let t1 = coordinator.captureTargetForQuickCommand()!
      _ = coordinator.executeQuickCommand(spec: .action(.rightHalf), capturedOpaque: t1)
      try await waitForApplyCount(ax, expected: 2)
      await waitForMainIdle()
      coordinator.releaseCapturedTarget(t1)

      // Fire overlapping restore #1 and restore #2 — BOTH peek R1 and BOTH return .applied!
      ax.setFocusedWindow(pid: appA.pid, windowID: 101, incarnation: incA, frame: frameR2)
      let r1Cap = coordinator.captureTargetForQuickCommand()!
      let r2Cap = coordinator.captureTargetForQuickCommand()!
      ax.setSettleHook(delayMs: 80) {}
      ax.setNextOutcome(
        .applied(actualRect: frameR1, preOpRect: frameR2, euiRestore: .skippedNotFlipped),
        forceEvenIfCancelled: true
      )
      _ = coordinator.executeQuickCommand(spec: .action(.restore), capturedOpaque: r1Cap)
      try await waitUntil("Restore #1 entered applyLayout") { ax.applyCount == 3 }
      ax.setSettleHook(delayMs: 0) {}
      _ = coordinator.executeQuickCommand(spec: .action(.restore), capturedOpaque: r2Cap)
      try await waitForApplyCount(ax, expected: 4)
      await waitForMainIdle()
      coordinator.releaseCapturedTarget(r1Cap)
      coordinator.releaseCapturedTarget(r2Cap)

      // R1 was popped ONCE; R0 MUST still remain on the stack!
      try expect(
        coordinator.trackedHistoryWindowCount == 1,
        "R2-H1: Overlapping restores must NOT double-pop R0")
      ax.setNextOutcome(.failedUnchanged(reason: "peek check", euiRestore: .skippedNotFlipped))
      let checkCap = coordinator.captureTargetForQuickCommand()!
      _ = coordinator.executeQuickCommand(spec: .action(.restore), capturedOpaque: checkCap)
      try await waitForApplyCount(ax, expected: 5)
      await waitForMainIdle()
      coordinator.releaseCapturedTarget(checkCap)
      try expectRectApprox(
        ax.applyRecords[4].restoreReference, frameR0,
        "R2-H1: Remaining top-of-stack undo entry must be R0")
      coordinator.shutdown()
      registry.shutdown()
    }

    // 13. reload() flipping requiresRecovery atomically revoking hotkeys & preserving raw bytes.
    await run("reload_requires_recovery_revokes_hotkeys_preserves_raw_bytes") {
      let (defaults, suite) = makeIsolatedDefaults()
      defer { defaults.removePersistentDomain(forName: suite) }
      let store = WindowLayoutPreferencesStore(defaults: defaults)
      let hotKeyBackend = FakeHotKeyBackend()
      let registry = GlobalHotKeyRegistry(backend: hotKeyBackend)
      let ax = FakeAXBackend()
      let apps = FakeSystemApps()
      apps.currentFrontmost = appA
      let coordinator = WindowLayoutCoordinator(
        store: store,
        hotKey: registry.makeWindowLayoutAdapter(),
        axBackend: ax,
        systemApps: apps
      )
      coordinator.start()
      coordinator.setEnabled(true)
      try expect(coordinator.isPickerRegistered && !hotKeyBackend.activeTokens.isEmpty, "Active before corruption")

      let corruptBytes = Data("{\"schemaVersion\":1,\"schemaVersion\":1,\"settings\":{}}".utf8)
      defaults.set(corruptBytes, forKey: WindowLayoutPreferencesStore.storageKey)
      store.reload()

      try expect(store.requiresRecovery, "Duplicate-key reload must enter requiresRecovery")
      try expect(
        defaults.data(forKey: WindowLayoutPreferencesStore.storageKey) == corruptBytes,
        "Raw corrupt bytes must be preserved untouched")
      try expect(!coordinator.isPickerRegistered, "Picker hotkey must be revoked immediately")
      try expect(coordinator.registeredActions.isEmpty, "All action hotkeys must be revoked immediately")
      try expect(hotKeyBackend.activeTokens.isEmpty, "Backend active tokens must be empty")
      try expect(coordinator.trustState == .disabledNotChecked, "Trust state must reset to disabledNotChecked")
      try expect(ax.releaseAllEUICount > 0, "EUI leases must be released on recovery")
      coordinator.shutdown()
      registry.shutdown()
    }

    // 14. Static 0-TCC / safety scan on WindowLayout*.swift & Pet*.swift.
    await run("static_privacy_and_0_tcc_scan") {
      guard args.count >= 2 else {
        throw HarnessError.assertionFailed("Missing appRoot path argument for static scan")
      }
      let appRoot = URL(fileURLWithPath: args[1], isDirectory: true)
      let fm = FileManager.default
      let appDir = appRoot.appendingPathComponent("Apps/MacDevPilot", isDirectory: true)
      let coreDir = appRoot.appendingPathComponent("Packages/DevPilotCore/Sources/DevPilotCore", isDirectory: true)
      let forbiddenWindowAPIs = [
        "CGEvent.tapCreate",
        "addGlobalMonitorForEvents",
        "NSAppleScript",
        "CGWindowListCreateImage",
        "URLSession",
        "_AXUIElementGetWindow",
      ]
      let appFiles = try fm.contentsOfDirectory(at: appDir, includingPropertiesForKeys: nil)
      let windowFiles = appFiles.filter {
        $0.lastPathComponent.hasPrefix("WindowLayout") && $0.pathExtension == "swift"
      }
      try expect(windowFiles.count == 4, "Expected 4 WindowLayout*.swift files in Apps/MacDevPilot")
      for file in windowFiles {
        let content = try String(contentsOf: file, encoding: .utf8)
        for token in forbiddenWindowAPIs {
          try expect(!content.contains(token), "\(file.lastPathComponent) contains forbidden token \(token)")
        }
      }
      let petFiles = appFiles.filter {
        $0.lastPathComponent.hasPrefix("Pet") && $0.pathExtension == "swift"
      }
      for file in petFiles {
        let content = try String(contentsOf: file, encoding: .utf8)
        for token in ["AXUIElement", "AXIsProcessTrusted", "CGEvent.tapCreate"] {
          try expect(!content.contains(token), "\(file.lastPathComponent) violates 0-TCC via \(token)")
        }
      }
      let coreFiles = try fm.contentsOfDirectory(at: coreDir, includingPropertiesForKeys: nil)
      let windowCoreFiles = coreFiles.filter {
        $0.lastPathComponent.hasPrefix("WindowLayout") && $0.pathExtension == "swift"
      }
      try expect(windowCoreFiles.count == 6, "Expected 6 WindowLayout*.swift files in DevPilotCore")
      for file in windowCoreFiles {
        let content = try String(contentsOf: file, encoding: .utf8)
        // Only check non-comment code lines for `JSONSerialization`.
        let codeLines = content.split(separator: "\n", omittingEmptySubsequences: false).filter {
          let t = $0.trimmingCharacters(in: .whitespaces)
          return !t.hasPrefix("//") && !t.hasPrefix("/*") && !t.hasPrefix("*")
        }
        try expect(
          !codeLines.joined(separator: "\n").contains("JSONSerialization"),
          "\(file.lastPathComponent) must not call JSONSerialization")
      }

      // Static verification for SwiftUIMacros-gated wiring fixes (C05, C09, C13, R2-H3, R2-M1/M2/M4/M5).
      let appSwift = try String(contentsOf: appDir.appendingPathComponent("MacDevPilotApp.swift"), encoding: .utf8)
      try expect(
        !appSwift.contains("windowLayout?.executeQuickCommand"),
        "C05: MacDevPilotApp must not optional-chain executeQuickCommand with ?? fallback")
      try expect(
        appSwift.contains("canCaptureBeforePresent") && appSwift.contains("isActiveForCapture"),
        "C13: MacDevPilotApp must gate capture hook with canCaptureBeforePresent / isActiveForCapture")
      try expect(
        appSwift.contains("refreshHotKeyRegistrationState")
          && appSwift.contains("hasSmartBreakRestorationError"),
        "R2-M4: MacDevPilotApp must refresh cached UI registration state after recording lease end")
      let clipboardView = try String(
        contentsOf: appDir.appendingPathComponent("ClipboardSettingsView.swift"), encoding: .utf8)
      try expect(
        clipboardView.contains("didResignKeyNotification") && clipboardView.contains("resignKeyObserver"),
        "C09: ClipboardHotKeyButton must observe and remove NSWindow.didResignKeyNotification")
      let quickPanel = try String(
        contentsOf: appDir.appendingPathComponent("QuickCommandPanel.swift"), encoding: .utf8)
      let closeSwitchSlice = quickPanel.components(separatedBy: "func closeForPanelSwitch()").dropFirst().first ?? ""
      let beforeGuard = closeSwitchSlice.components(separatedBy: "guard let panel = window else").first ?? ""
      try expect(
        beforeGuard.contains("pendingPresentGeneration &+= 1")
          && quickPanel.contains("expectedFrontPID"),
        "R2-M2: closeForPanelSwitch must bump pendingPresentGeneration before window guard & check foreground PID")
      let axEngine = try String(
        contentsOf: appDir.appendingPathComponent("WindowLayoutAXEngine.swift"), encoding: .utf8)
      try expect(
        axEngine.contains("if didWriteAnything")
          && axEngine.contains("currentAllWindows()")
          && axEngine.contains(".optionAll")
          && axEngine.contains("releaseDeadline"),
        "R2-H3/R2-M1/R2-M5: AXEngine must guard post-write outcomes, bound releaseDeadline, and use .optionAll for liveWindowKeys")
    }

    #if WINDOW_LAYOUT_SETTINGS_VIEW
    var settingsViewRenderStatus = "FAIL"
    await run("settings_view_and_menubar_light_dark_render_sanity") {
      let (defaults, suite) = makeIsolatedDefaults()
      defer { defaults.removePersistentDomain(forName: suite) }
      let store = WindowLayoutPreferencesStore(defaults: defaults)
      let registry = GlobalHotKeyRegistry(backend: FakeHotKeyBackend())
      let ax = FakeAXBackend()
      let apps = FakeSystemApps()
      apps.knownApps = [appA.pid: appA]
      let coordinator = WindowLayoutCoordinator(
        store: store,
        hotKey: registry.makeWindowLayoutAdapter(),
        axBackend: ax,
        systemApps: apps
      )
      coordinator.start()
      coordinator.setEnabled(true)

      @MainActor
      func renderPNG<V: View>(_ view: V, size: NSSize, dark: Bool, name: String) throws -> Bool {
        let appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let wrapped = view
          .environment(\.colorScheme, dark ? .dark : .light)
          .devPilotAppearance()
          .frame(width: size.width, alignment: .leading)
          .background(dark ? Color(red: 0.08, green: 0.09, blue: 0.12) : Color(red: 0.96, green: 0.97, blue: 0.98))
        let hosting = NSHostingView(rootView: wrapped)
        hosting.appearance = appearance
        hosting.frame = NSRect(origin: .zero, size: size)
        hosting.layoutSubtreeIfNeeded()
        guard let rep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else {
          return false
        }
        hosting.cacheDisplay(in: hosting.bounds, to: rep)
        guard rep.pixelsWide > 0, rep.pixelsHigh > 0 else { return false }
        if let outputDir, let png = rep.representation(using: .png, properties: [:]) {
          try? FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)
          try? png.write(to: outputDir.appendingPathComponent(name))
        }
        return true
      }

      let lightOK = try renderPNG(
        WindowLayoutSettingsView(coordinator: coordinator).padding(20),
        size: NSSize(width: 900, height: 1100), dark: false, name: "settings-light.png")
      let darkOK = try renderPNG(
        WindowLayoutSettingsView(coordinator: coordinator).padding(20),
        size: NSSize(width: 900, height: 1100), dark: true, name: "settings-dark.png")
      let menuLightOK = try renderPNG(
        WindowLayoutMenuQuickBarView(coordinator: coordinator, onOpenSettings: {}).padding(12),
        size: NSSize(width: 440, height: 140), dark: false, name: "menubar-light.png")
      let menuDarkOK = try renderPNG(
        WindowLayoutMenuQuickBarView(coordinator: coordinator, onOpenSettings: {}).padding(12),
        size: NSSize(width: 440, height: 140), dark: true, name: "menubar-dark.png")

      try expect(lightOK && darkOK, "Light/Dark WindowLayoutSettingsView must render")
      try expect(menuLightOK && menuDarkOK, "Light/Dark WindowLayoutMenuQuickBarView must render")
      settingsViewRenderStatus = "PASS"
      coordinator.shutdown()
      registry.shutdown()
    }
    #else
    let settingsViewRenderStatus = "BLOCKED_BY_XCODE_LICENSE_SWIFTUI_MACROS"
    #endif

    let report: [String: Any] = [
      "result": failedAssertions.isEmpty ? "PASS" : "FAIL",
      "assertionCount": passedAssertions.count,
      "assertions": passedAssertions,
      "failures": failedAssertions,
      "settingsViewRender": settingsViewRenderStatus,
    ]
    let jsonData = try! JSONSerialization.data(
      withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
    if let outputDir {
      try? FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)
      try? jsonData.write(to: outputDir.appendingPathComponent("window-layout-result.json"))
    }
    print(String(data: jsonData, encoding: .utf8)!)
    if !failedAssertions.isEmpty {
      exit(1)
    }
  }
}
