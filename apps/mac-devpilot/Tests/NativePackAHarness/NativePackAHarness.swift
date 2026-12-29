import AppKit
import Carbon.HIToolbox
import DevPilotCore
import Foundation
import os
import SwiftUI

private enum PackAHarnessError: Error, CustomStringConvertible {
  case assertionFailed(String)

  var description: String {
    switch self {
    case .assertionFailed(let message): message
    }
  }
}

private func expect(_ condition: @autoclosure () -> Bool, _ message: String) throws {
  guard condition() else { throw PackAHarnessError.assertionFailed(message) }
}

private func makeIsolatedDefaults() -> (UserDefaults, String) {
  let suite = "com.bingooyong.devpilot.pack-a-harness.\(UUID().uuidString)"
  let defaults = UserDefaults(suiteName: suite)!
  defaults.removePersistentDomain(forName: suite)
  return (defaults, suite)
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

// MARK: - Fake KeepAwake Backends

@MainActor
private final class FakeKeepAwakeAssertionBackend: KeepAwakeAssertionBackend {
  enum Event: Equatable {
    case acquire(tokenID: UUID, allowDisplaySleep: Bool, reason: String)
    case release(tokenID: UUID)
  }

  var events: [Event] = []
  var activeTokens: [UUID: KeepAwakeAssertionToken] = [:]
  var failAcquire = false

  func acquire(allowDisplaySleep: Bool, reason: String) -> KeepAwakeAssertionToken? {
    guard !failAcquire else { return nil }
    let token = KeepAwakeAssertionToken(allowDisplaySleep: allowDisplaySleep)
    activeTokens[token.id] = token
    events.append(.acquire(tokenID: token.id, allowDisplaySleep: allowDisplaySleep, reason: reason))
    return token
  }

  func release(_ token: KeepAwakeAssertionToken) {
    activeTokens.removeValue(forKey: token.id)
    events.append(.release(tokenID: token.id))
  }
}

@MainActor
private final class FakePowerMonitor: KeepAwakePowerMonitoring {
  var status = KeepAwakePowerStatus(isOnBattery: false, batteryPercent: nil)
  var startMonitoringResult = true
  var startCount = 0
  var stopCount = 0
  var isMonitoring = false
  private var onChange: (@MainActor (KeepAwakePowerStatus) -> Void)?

  func currentStatus() -> KeepAwakePowerStatus { status }

  func startMonitoring(onChange: @escaping @MainActor (KeepAwakePowerStatus) -> Void) -> Bool {
    startCount += 1
    guard startMonitoringResult else {
      isMonitoring = false
      self.onChange = nil
      return false
    }
    isMonitoring = true
    self.onChange = onChange
    return true
  }

  func stopMonitoring() {
    stopCount += 1
    isMonitoring = false
    onChange = nil
  }

  func emit(_ newStatus: KeepAwakePowerStatus) {
    status = newStatus
    onChange?(newStatus)
  }
}

// MARK: - Fake Clipboard Pasteboard

@MainActor
private final class FakeClipboardPasteboard: ClipboardPasteboard {
  var changeCount = 0
  var permission: ClipboardPermission = .allowed
  var currentText: String?
  var clearCount = 0

  func writeExternal(_ text: String) {
    currentText = text
    changeCount += 1
  }

  func snapshot() -> ClipboardBoardSnapshot? {
    guard let currentText else { return nil }
    let data = Data(currentText.utf8)
    return ClipboardBoardSnapshot(
      metadata: ClipboardBoardMetadata(
        itemTypes: [[NSPasteboard.PasteboardType.string.rawValue]],
        boardTypes: [NSPasteboard.PasteboardType.string.rawValue]
      ),
      readText: { data },
      readRestoreMarker: { nil }
    )
  }

  func restore(text: String, marker: Data) -> Int? {
    currentText = text
    changeCount += 1
    return changeCount
  }

  func clearContents() -> Int {
    currentText = nil
    clearCount += 1
    changeCount += 1
    return changeCount
  }
}

// MARK: - Fake HotKey & AX Backends (for Window Preset & Group Replace Transaction)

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
    if let status = failingChords[chord] { return .failure(status) }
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

  func resetEvents() { events.removeAll() }
}

private final class FakeWindowAXBackend: WindowLayoutAXBackend, @unchecked Sendable {
  private struct State {
    var displays: [WindowLayoutDisplay] = [
      WindowLayoutDisplay(
        id: 1,
        frame: WindowLayoutRect(x: 0, y: 0, width: 1440, height: 900),
        visibleFrame: WindowLayoutRect(x: 0, y: 24, width: 1440, height: 852),
        isPrimaryOrigin: true
      )
    ]
    var focused: (windowID: UInt32?, incarnation: WindowLayoutProcessIncarnation?, frame: WindowLayoutRect)?
    var applyRecords: [(spec: WindowLayoutTargetSpec, targetRect: WindowLayoutRect)] = []
    var outcomeOverride: WindowLayoutApplyOutcome?
  }

  private let lock = OSAllocatedUnfairLock(initialState: State())

  func setFocused(windowID: UInt32?, incarnation: WindowLayoutProcessIncarnation?, frame: WindowLayoutRect) {
    lock.withLock { $0.focused = (windowID, incarnation, frame) }
  }

  func setOutcomeOverride(_ outcome: WindowLayoutApplyOutcome?) {
    lock.withLock { $0.outcomeOverride = outcome }
  }

  var applyRecords: [(spec: WindowLayoutTargetSpec, targetRect: WindowLayoutRect)] {
    lock.withLock { $0.applyRecords }
  }

  func isAccessibilityTrusted(prompt: Bool) -> Bool { true }
  func readDisplays(reserveStageManagerStrip: Bool) -> [WindowLayoutDisplay] {
    lock.withLock { $0.displays }
  }
  func captureTargetSync(
    app: WindowLayoutAppInfo,
    displayTopologyGeneration: UInt64,
    presentationGeneration: UInt64,
    ignoredBundleIDs: Set<String>,
    menuBarTopY: Double
  ) -> WindowLayoutCaptureResult {
    lock.withLock {
      guard let f = $0.focused else { return .rejected("none") }
      return .captured(
        WindowLayoutCapturedTarget(
          handle: WindowLayoutTargetHandle(),
          pid: app.pid,
          bundleIdentifier: app.bundleIdentifier,
          applicationName: app.localizedName,
          incarnation: f.incarnation,
          windowID: f.windowID,
          preCaptureFrame: f.frame,
          displayTopologyGeneration: displayTopologyGeneration,
          presentationGeneration: presentationGeneration
        ))
    }
  }
  func retainHandle(_ handle: WindowLayoutTargetHandle) {}
  func releaseHandle(_ handle: WindowLayoutTargetHandle) {}
  func releaseAllHandles() {}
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
    let override = lock.withLock {
      $0.applyRecords.append((spec, targetRect))
      return $0.outcomeOverride
    }
    if let override { return override }
    return .applied(actualRect: targetRect, preOpRect: target.preCaptureFrame, euiRestore: .skippedNotFlipped)
  }
  func liveWindowKeys(from candidates: Set<WindowLayoutWindowKey>) -> Set<WindowLayoutWindowKey> {
    candidates
  }
  func handleProcessTerminated(pid: Int32) {}
  func releaseAllEUILeases() {}
  func shutdown() {}
}

@MainActor
private final class FakeSystemApps: WindowLayoutSystemAppProviding {
  var currentFrontmost: WindowLayoutAppInfo?
  func frontmostApp() -> WindowLayoutAppInfo? { currentFrontmost }
  func app(for pid: Int32) -> WindowLayoutAppInfo? { currentFrontmost }
  func runningRegularApps() -> [WindowLayoutAppInfo] {
    currentFrontmost.map { [$0] } ?? []
  }
  func activate(pid: Int32) -> Bool { true }
  func openAccessibilitySettings() -> Bool { true }
  func isReduceMotionEnabled() -> Bool { false }
}

private final class GateBox: Sendable {
  private let lock = OSAllocatedUnfairLock<CheckedContinuation<Void, Never>?>(initialState: nil)
  private let opened = OSAllocatedUnfairLock(initialState: false)

  func wait() async {
    let alreadyOpen = lock.withLock { _ in opened.withLock { $0 } }
    if alreadyOpen { return }
    await withCheckedContinuation { continuation in
      let shouldResume = opened.withLock { $0 }
      if shouldResume {
        continuation.resume()
      } else {
        lock.withLock { $0 = continuation }
      }
    }
  }

  func open() {
    opened.withLock { $0 = true }
    let cont = lock.withLock { c in
      let saved = c
      c = nil
      return saved
    }
    cont?.resume()
  }
}

private final class FakeClock: @unchecked Sendable {
  private let lock = OSAllocatedUnfairLock(initialState: Date(timeIntervalSince1970: 1_700_000_000))
  var now: Date {
    get { lock.withLock { $0 } }
    set { lock.withLock { $0 = newValue } }
  }
}

// MARK: - Main

@main
struct NativePackAHarness {
  @MainActor
  static func main() async {
    let args = Array(CommandLine.arguments.dropFirst())
    let outputDir = args.first.map { URL(fileURLWithPath: $0, isDirectory: true) }
    let appRoot = args.count >= 2 ? URL(fileURLWithPath: args[1], isDirectory: true) : nil
    var passed: [String] = []
    var failed: [[String: String]] = []

    @MainActor
    func run(_ name: String, _ body: @MainActor () async throws -> Void) async {
      do {
        try await body()
        passed.append(name)
      } catch {
        failed.append(["name": name, "error": String(describing: error)])
      }
    }

    // 1. Keep Awake: default inactive, acquire-new-before-release-old, toggle off, shutdown.
    await run("keep_awake_lifecycle_and_atomic_switch") {
      let (defaults, suite) = makeIsolatedDefaults()
      defer { defaults.removePersistentDomain(forName: suite) }
      let store = KeepAwakePreferencesStore(defaults: defaults)
      let backend = FakeKeepAwakeAssertionBackend()
      let monitor = FakePowerMonitor()
      let controller = KeepAwakeController(
        store: store,
        assertionBackend: backend,
        powerMonitor: monitor,
        workspaceCenter: NotificationCenter(),
        clockCenter: NotificationCenter()
      )
      try expect(!controller.isActive, "Default KeepAwake must be inactive")
      try expect(backend.events.isEmpty && monitor.startCount == 0, "Default inactive: 0 assertions, 0 monitors")

      controller.activate(.minutes(15))
      try expect(controller.isActive && controller.activePreset == .minutes(15), "15m activated")
      try expect(backend.activeTokens.count == 1 && monitor.isMonitoring, "1 assertion & monitor running")
      try expect(controller.showActiveMenuBarBadge, "Static badge enabled by default")

      // Switch 15m -> 30m: new acquire must happen BEFORE old release.
      let firstTokenID = backend.activeTokens.keys.first!
      backend.events.removeAll()
      controller.activate(.minutes(30))
      try expect(backend.events.count == 2, "Expected [acquire(new), release(old)]")
      if case .acquire = backend.events[0], case .release(let relID) = backend.events[1] {
        try expect(relID == firstTokenID, "Second event must release previous assertion")
      } else {
        throw PackAHarnessError.assertionFailed("Order must be acquire-new before release-old: \(backend.events)")
      }

      // Toggle off active preset stops cleanly.
      controller.togglePreset(.minutes(30))
      try expect(!controller.isActive && backend.activeTokens.isEmpty && !monitor.isMonitoring, "Toggle off releases all")
      try expect(controller.lastStopReason == .userStopped, "Stop reason userStopped")

      // Shutdown releases synchronously and blocks subsequent activate.
      controller.activate(.indefinite)
      try expect(controller.isActive, "Indefinite active")
      controller.shutdown()
      try expect(!controller.isActive && backend.activeTokens.isEmpty && !monitor.isMonitoring, "Shutdown releases all")
      controller.activate(.minutes(15))
      try expect(!controller.isActive && backend.activeTokens.isEmpty, "Shutdown absorbs future activate")
    }

    // 2. Keep Awake: low-battery immediate reject, event stop, desktop Mac safe, degraded monitor.
    await run("keep_awake_battery_policy_desktop_and_degraded_monitor") {
      let (defaults, suite) = makeIsolatedDefaults()
      defer { defaults.removePersistentDomain(forName: suite) }
      let store = KeepAwakePreferencesStore(defaults: defaults)
      let backend = FakeKeepAwakeAssertionBackend()
      let monitor = FakePowerMonitor()
      let controller = KeepAwakeController(
        store: store,
        assertionBackend: backend,
        powerMonitor: monitor,
        workspaceCenter: NotificationCenter(),
        clockCenter: NotificationCenter()
      )

      // Desktop Mac (no battery) activates safely.
      monitor.status = KeepAwakePowerStatus(isOnBattery: false, batteryPercent: nil)
      controller.activate(.minutes(15))
      try expect(controller.isActive, "Desktop Mac must activate")
      controller.stop(reason: .userStopped)

      // Immediate check on activate rejects below threshold (default 20%).
      monitor.status = KeepAwakePowerStatus(isOnBattery: true, batteryPercent: 15)
      backend.events.removeAll()
      controller.activate(.minutes(15))
      try expect(!controller.isActive && backend.events.isEmpty, "Low battery must reject before acquiring assertion")
      try expect(controller.lastStopReason == .lowBattery, "Reason must be lowBattery")

      // Start at 60%, then emit low-battery callback -> auto-stops & releases assertion.
      monitor.status = KeepAwakePowerStatus(isOnBattery: true, batteryPercent: 60)
      controller.activate(.indefinite)
      try expect(controller.isActive, "Activated at 60%")
      monitor.emit(KeepAwakePowerStatus(isOnBattery: true, batteryPercent: 18))
      try expect(!controller.isActive && backend.activeTokens.isEmpty, "Low battery event must stop & release")
      try expect(controller.lastStopReason == .lowBattery, "Reason must be lowBattery")

      // Degraded monitor (startMonitoring -> false) still activates and surfaces flag.
      monitor.status = KeepAwakePowerStatus(isOnBattery: false, batteryPercent: nil)
      monitor.startMonitoringResult = false
      controller.activate(.minutes(30))
      try expect(controller.isActive && controller.powerMonitoringDegraded, "Degraded monitor flagged")
      controller.shutdown()
    }

    // 3. Keep Awake: relative expiry & `until` wake/clock-change recheck.
    await run("keep_awake_relative_expiry_and_until_wake_recheck") {
      let (defaults, suite) = makeIsolatedDefaults()
      defer { defaults.removePersistentDomain(forName: suite) }
      let store = KeepAwakePreferencesStore(defaults: defaults)
      let backend = FakeKeepAwakeAssertionBackend()
      let monitor = FakePowerMonitor()
      let workspaceCenter = NotificationCenter()
      let clockCenter = NotificationCenter()
      let clock = FakeClock()
      let sleepGate = GateBox()

      let controller = KeepAwakeController(
        store: store,
        assertionBackend: backend,
        powerMonitor: monitor,
        workspaceCenter: workspaceCenter,
        clockCenter: clockCenter,
        nowProvider: { clock.now },
        sleepProvider: { _ in await sleepGate.wait() }
      )

      // Past `until` rejected.
      controller.activate(.until(clock.now.addingTimeInterval(-60)))
      try expect(!controller.isActive, "Past until date must be rejected")

      // Relative duration expires when monotonic sleep completes.
      controller.activate(.minutes(15))
      try expect(controller.isActive, "Active before expiry")
      sleepGate.open()
      try await waitUntil("KeepAwake must expire after sleep resolves") { !controller.isActive }
      try expect(controller.lastStopReason == .expired && backend.activeTokens.isEmpty, "Expired releases assertion")

      // Future `until` expires on didWakeNotification once wall clock advances past target.
      let wakeGate = GateBox()
      let controller2 = KeepAwakeController(
        store: store,
        assertionBackend: backend,
        powerMonitor: monitor,
        workspaceCenter: workspaceCenter,
        clockCenter: clockCenter,
        nowProvider: { clock.now },
        sleepProvider: { _ in await wakeGate.wait() }
      )
      let target = clock.now.addingTimeInterval(600)
      controller2.activate(.until(target))
      try expect(controller2.isActive, "Active until target")
      clock.now = target.addingTimeInterval(5)
      workspaceCenter.post(name: NSWorkspace.didWakeNotification, object: nil)
      try expect(!controller2.isActive && controller2.lastStopReason == .expired, "didWake must expire passed until")
      wakeGate.open()
      controller.shutdown()
      controller2.shutdown()
    }

    // 4. Keep Awake preferences store: missing=zero writes, fail-closed, binary plist backup.
    await run("keep_awake_preferences_fail_closed_and_backup") {
      let (defaults, suite) = makeIsolatedDefaults()
      defer { defaults.removePersistentDomain(forName: suite) }
      let store = KeepAwakePreferencesStore(defaults: defaults)
      try expect(defaults.object(forKey: KeepAwakePreferencesStore.storageKey) == nil, "Missing key must stay nil")
      try expect(!store.requiresRecovery, "Missing key must not require recovery")

      var prefs = store.preferences
      prefs.allowDisplaySleep = true
      prefs.batteryPolicy = KeepAwakeBatteryPolicy(stopOnLowBattery: true, thresholdPercent: 25)
      try store.save(prefs)
      let reloaded = KeepAwakePreferencesStore(defaults: defaults)
      try expect(reloaded.preferences == prefs, "Round-trip prefs match")

      // Inject unknown field -> fail-closed recovery preserving raw bytes.
      let badData = Data("{\"schemaVersion\":1,\"extra\":true,\"settings\":{\"allowDisplaySleep\":false,\"batteryPolicy\":{\"stopOnLowBattery\":true,\"thresholdPercent\":20},\"showMenuBarBadge\":true}}".utf8)
      defaults.set(badData, forKey: KeepAwakePreferencesStore.storageKey)
      reloaded.reload()
      try expect(reloaded.requiresRecovery, "Unknown field must require recovery")
      try expect(defaults.data(forKey: KeepAwakePreferencesStore.storageKey) == badData, "Raw corrupt bytes preserved")

      try reloaded.resetPreservingBackup()
      try expect(!reloaded.requiresRecovery, "Reset clears recovery")
      try expect(defaults.data(forKey: KeepAwakePreferencesStore.backupKey) != nil, "Binary plist backup written")

      // PA02: Strict UTF-8 pre-validator must reject duplicate keys incl. \uXXXX escape equivalents & explicit null.
      let dupEscape = Data("{\"schemaVersion\":1,\"settings\":{\"allowDisplaySleep\":false,\"\\u0061llowDisplaySleep\":true,\"batteryPolicy\":{\"stopOnLowBattery\":true,\"thresholdPercent\":20},\"showMenuBarBadge\":true}}".utf8)
      defaults.set(dupEscape, forKey: KeepAwakePreferencesStore.storageKey)
      reloaded.reload()
      try expect(reloaded.requiresRecovery, "PA02: Escape-equivalent duplicate key must require recovery")
      try expect(defaults.data(forKey: KeepAwakePreferencesStore.storageKey) == dupEscape, "PA02: Raw bytes preserved")

      let nullPolicy = Data("{\"schemaVersion\":1,\"settings\":{\"allowDisplaySleep\":false,\"batteryPolicy\":{\"stopOnLowBattery\":true,\"thresholdPercent\":null},\"showMenuBarBadge\":true}}".utf8)
      defaults.set(nullPolicy, forKey: KeepAwakePreferencesStore.storageKey)
      reloaded.reload()
      try expect(reloaded.requiresRecovery, "PA02: Explicit null in batteryPolicy must require recovery")

      let bomData = Data([0xEF, 0xBB, 0xBF]) + Data("{\"schemaVersion\":1,\"settings\":{\"allowDisplaySleep\":false,\"batteryPolicy\":{\"stopOnLowBattery\":true,\"thresholdPercent\":20},\"showMenuBarBadge\":true}}".utf8)
      defaults.set(bomData, forKey: KeepAwakePreferencesStore.storageKey)
      reloaded.reload()
      try expect(reloaded.requiresRecovery, "PA02: UTF-8 BOM must require recovery")
    }

    // 4b. PA03: Toggling allowDisplaySleep while active replaces assertion in place without resetting countdown.
    await run("pa03_allow_display_sleep_toggle_preserves_deadline") {
      let (defaults, suite) = makeIsolatedDefaults()
      defer { defaults.removePersistentDomain(forName: suite) }
      let store = KeepAwakePreferencesStore(defaults: defaults)
      let backend = FakeKeepAwakeAssertionBackend()
      let monitor = FakePowerMonitor()
      let clock = FakeClock()
      let controller = KeepAwakeController(
        store: store,
        assertionBackend: backend,
        powerMonitor: monitor,
        workspaceCenter: NotificationCenter(),
        clockCenter: NotificationCenter(),
        nowProvider: { clock.now },
        sleepProvider: { _ in try await Task.sleep(for: .seconds(3600)) }
      )
      controller.activate(.minutes(15))
      let initialExpiry = controller.expiresAt
      let firstTokenID = backend.activeTokens.keys.first!
      try expect(initialExpiry != nil, "Bounded activation sets expiresAt")

      clock.now = clock.now.addingTimeInterval(600) // simulate 10 min elapsed
      backend.events.removeAll()
      try expect(controller.updatePreferences { $0.allowDisplaySleep = true }, "Toggle allowDisplaySleep")
      try expect(controller.isActive && controller.expiresAt == initialExpiry, "PA03: expiresAt must NOT reset when allowDisplaySleep toggles")
      try expect(backend.events.count == 2, "Expected [acquire(new), release(old)]")
      if case .acquire(_, let allowDisplay, _) = backend.events[0],
        case .release(let relID) = backend.events[1]
      {
        try expect(allowDisplay && relID == firstTokenID, "PA03: Must acquire new allowDisplaySleep assertion before releasing old")
      } else {
        throw PackAHarnessError.assertionFailed("PA03: Wrong assertion replacement order: \(backend.events)")
      }
      controller.shutdown()
    }

    // 5. Clipboard auto-clear: delayed changeCount guard, self-clear non-rearm, history intact, sleep/lock.
    await run("clipboard_auto_clear_change_count_sleep_lock_and_history") {
      let (defaults, suite) = makeIsolatedDefaults()
      defer { defaults.removePersistentDomain(forName: suite) }
      let tempDir = FileManager.default.temporaryDirectory
        .appendingPathComponent("devpilot-pack-a-clip-\(UUID().uuidString)", isDirectory: true)
      defer { try? FileManager.default.removeItem(at: tempDir) }
      try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)

      let pasteboard = FakeClipboardPasteboard()
      let workspaceCenter = NotificationCenter()
      let distributedCenter = NotificationCenter()
      let sleepGate = GateBox()

      let controller = ClipboardController(
        directory: tempDir,
        defaults: defaults,
        pasteboard: pasteboard,
        hotKey: FakeClipboardHotKey(),
        frontmost: { "com.example.editor" },
        automaticMonitoring: true,
        workspaceCenter: workspaceCenter,
        distributedCenter: distributedCenter,
        autoClearSleep: { _ in await sleepGate.wait() }
      )
      controller.start()
      pasteboard.writeExternal("secret token value")
      await controller.pollNow()
      let historyBefore = controller.entries.count
      controller.setAutoClearDelay(.oneMinute)
      let targetCount = pasteboard.changeCount
      sleepGate.open()
      try await waitUntil("Auto-clear must clear matching changeCount") { pasteboard.clearCount == 1 }
      try expect(pasteboard.currentText == nil, "System pasteboard cleared")
      try expect(pasteboard.changeCount == targetCount + 1, "changeCount incremented once by self-clear")
      try expect(controller.entries.count == historyBefore, "Saved history must NOT be deleted by auto-clear")

      // Self-clear poll must NOT re-arm another clear.
      await controller.pollNow()
      try expect(pasteboard.clearCount == 1, "Self-clear must not re-arm")

      // If user copies something NEW before sleep resolves, delayed auto-clear MUST skip it.
      let skipGate = GateBox()
      let controller2 = ClipboardController(
        directory: tempDir,
        defaults: defaults,
        pasteboard: pasteboard,
        hotKey: FakeClipboardHotKey(),
        frontmost: { "com.example.editor" },
        automaticMonitoring: true,
        workspaceCenter: workspaceCenter,
        distributedCenter: distributedCenter,
        autoClearSleep: { _ in await skipGate.wait() }
      )
      controller2.start()
      pasteboard.writeExternal("item one")
      controller2.setAutoClearDelay(.oneMinute)
      pasteboard.writeExternal("item two newer")
      skipGate.open()
      try await Task.sleep(for: .milliseconds(40))
      try expect(pasteboard.currentText == "item two newer", "Must not clear newer user copy")

      // Sleep / screen-sleep / lock / session resign trigger clear when enabled.
      controller2.setAutoClearOnSleepOrLock(true)
      for (center, name) in [
        (workspaceCenter, NSWorkspace.willSleepNotification),
        (workspaceCenter, NSWorkspace.screensDidSleepNotification),
        (distributedCenter, Notification.Name("com.apple.screenIsLocked")),
        (workspaceCenter, NSWorkspace.sessionDidResignActiveNotification),
      ] {
        pasteboard.writeExternal("before \(name.rawValue)")
        center.post(name: name, object: nil)
        try expect(pasteboard.currentText == nil, "\(name.rawValue) must clear pasteboard when enabled")
      }

      controller2.setAutoClearOnSleepOrLock(false)
      pasteboard.writeExternal("after disabled")
      distributedCenter.post(name: Notification.Name("com.apple.screenIsLocked"), object: nil)
      try expect(pasteboard.currentText == "after disabled", "Lock must not clear when disabled")

      controller.shutdown()
      controller2.shutdown()
    }

    // 6. GlobalHotKeyRegistry.replaceWindowLayoutGroup atomic transaction + rollback.
    await run("window_layout_group_replace_transaction_and_rollback") {
      let backend = FakeHotKeyBackend()
      let registry = GlobalHotKeyRegistry(backend: backend)
      let adapter = registry.makeWindowLayoutAdapter()
      let pickerOld = WindowLayoutShortcut.defaultPicker
      let leftOld = WindowLayoutShortcut(keyCode: UInt16(kVK_LeftArrow), command: false, shift: false, option: true, control: true)
      let rightOld = WindowLayoutShortcut(keyCode: UInt16(kVK_RightArrow), command: false, shift: false, option: true, control: true)
      let delNew = WindowLayoutShortcut(keyCode: UInt16(kVK_Delete), command: false, shift: false, option: true, control: true)
      let topNew = WindowLayoutShortcut(keyCode: UInt16(kVK_UpArrow), command: false, shift: false, option: true, control: true)

      let noop: @MainActor @Sendable () -> Void = {}
      // Initial register: picker + left + right (3 keys).
      var persisted = false
      let initRes = adapter.replaceWindowLayoutGroup(
        picker: (pickerOld, noop),
        bindings: [.leftHalf: (leftOld, noop), .rightHalf: (rightOld, noop)],
        suspended: false,
        persist: { persisted = true; return true }
      )
      try expect(initRes.succeeded && persisted && backend.activeTokens.count == 3, "Initial 3-key group registered")

      // Conflict on topNew MUST rollback delNew and NOT call persist(); old 3 keys stay active.
      let conflictChord = GlobalHotKeyChord(keyCode: topNew.keyCode, modifiers: UInt32(optionKey | controlKey))
      backend.failingChords[conflictChord] = OSStatus(eventHotKeyExistsErr)
      persisted = false
      backend.resetEvents()
      let failRes = adapter.replaceWindowLayoutGroup(
        picker: (pickerOld, noop),
        bindings: [.restore: (delNew, noop), .topHalf: (topNew, noop)],
        suspended: false,
        persist: { persisted = true; return true }
      )
      try expect(!failRes.succeeded && !persisted, "Conflict must abort before persist()")
      try expect(backend.activeTokens.count == 3, "All 3 old keys must remain active after rollback")
      backend.failingChords.removeAll()

      // persist() failure MUST rollback new keys and preserve old 3 keys.
      backend.resetEvents()
      let persistFail = adapter.replaceWindowLayoutGroup(
        picker: (pickerOld, noop),
        bindings: [.restore: (delNew, noop)],
        suspended: false,
        persist: { false }
      )
      try expect(!persistFail.succeeded && backend.activeTokens.count == 3, "Persist failure must rollback to old 3 keys")

      // Success order: register new BEFORE unregister removed old.
      backend.resetEvents()
      let okRes = adapter.replaceWindowLayoutGroup(
        picker: (pickerOld, noop),
        bindings: [.restore: (delNew, noop)],
        suspended: false,
        persist: { true }
      )
      try expect(okRes.succeeded && backend.activeTokens.count == 2, "New group has picker + restore")
      let firstRegIdx = backend.events.firstIndex {
        if case .register = $0 { return true }
        return false
      }
      let firstUnregIdx = backend.events.firstIndex {
        if case .unregister = $0 { return true }
        return false
      }
      if let firstRegIdx, let firstUnregIdx {
        try expect(firstRegIdx < firstUnregIdx, "Must register new before unregistering removed old")
      }

      // PA04: Intra-group chord swap (leftHalf <-> rightHalf) reuses Carbon tokens without unregister/register churn.
      let leftNew = WindowLayoutShortcut(keyCode: UInt16(kVK_LeftArrow), command: false, shift: false, option: true, control: true)
      let rightNew = WindowLayoutShortcut(keyCode: UInt16(kVK_RightArrow), command: false, shift: false, option: true, control: true)
      let firedLog = OSAllocatedUnfairLock<[String]>(initialState: [])
      let swapInit = adapter.replaceWindowLayoutGroup(
        picker: nil,
        bindings: [
          .leftHalf: (leftNew, { @Sendable in firedLog.withLock { $0.append("left") } }),
          .rightHalf: (rightNew, { @Sendable in firedLog.withLock { $0.append("right") } }),
        ],
        suspended: false,
        persist: { true }
      )
      try expect(swapInit.succeeded && backend.activeTokens.count == 2, "Swap init registered 2 keys")
      backend.resetEvents()
      let swapRes = adapter.replaceWindowLayoutGroup(
        picker: nil,
        bindings: [
          .leftHalf: (rightNew, { @Sendable in firedLog.withLock { $0.append("left-swapped") } }),
          .rightHalf: (leftNew, { @Sendable in firedLog.withLock { $0.append("right-swapped") } }),
        ],
        suspended: false,
        persist: { true }
      )
      try expect(swapRes.succeeded && backend.events.isEmpty, "PA04: Intra-group swap must reuse existing tokens with 0 register/unregister churn (got \(backend.events))")
      // Verify swapped callbacks fire on the right chords.
      let rightID = backend.activeTokens.values.first { $0.chord.keyCode == rightNew.keyCode }!.id
      backend.simulatePress(id: rightID)
      let logged = firedLog.withLock { $0 }
      try expect(logged == ["left-swapped"], "PA04: Swapped owner callback must fire (got \(logged))")

      // PA05: Calling replaceWindowLayoutGroup while recording lease is suspended must keep reservedShortcuts intact!
      let lease = registry.beginRecordingLease(owner: "clipboard")
      try expect(registry.isRecordingSuspended, "Recording suspended")
      let suspendedReplace = adapter.replaceWindowLayoutGroup(
        picker: (WindowLayoutShortcut.minimalCyclePicker, noop),
        bindings: [.restore: (delNew, noop)],
        suspended: false,
        persist: { true }
      )
      try expect(suspendedReplace.succeeded, "PA05: Replace while recording suspended must succeed")
      // Conflict check against clipboard/picker reserved chord must still block duplicates.
      let dupWhileSuspended = adapter.registerAction(.topHalf, shortcut: WindowLayoutShortcut.minimalCyclePicker, onTrigger: noop)
      try expect(!dupWhileSuspended.registered, "PA05: reservedShortcuts must remain intact during recording suspension")
      registry.endRecordingLease(lease)
      try expect(backend.activeTokens.count == 2, "PA05: New staged group must activate when recording lease ends")
      registry.shutdown()
    }

    // 6b. PA01: `cleanurl` ⌘C (copySelected) and Return MUST both enforce ClipboardSecretScanner rejection.
    await run("pa01_cleanurl_cmd_c_enforces_secret_scanner") {
      let (defaults, suite) = makeIsolatedDefaults()
      defer { defaults.removePersistentDomain(forName: suite) }
      let boardName = NSPasteboard.Name("com.bingooyong.devpilot.pack-a-pa01.\(UUID().uuidString)")
      let board = NSPasteboard(name: boardName)
      defer { board.releaseGlobally() }
      board.clearContents()

      let cmd = AlfredCommandCoordinator(
        fileSearchStore: FileSearchPreferencesStore(preferences: defaults),
        gatewayStore: GatewayPreferencesStore(preferences: defaults),
        hotKeyStore: QuickCommandHotKeyPreferencesStore(preferences: defaults),
        fileSearchHotKeyStore: QuickCommandHotKeyPreferencesStore.fileSearch(preferences: defaults),
        workflowDocumentStore: WorkflowDocumentStore(defaults: defaults),
        commandPasteboard: { board }
      )
      let secretURL = "cleanurl https://example.com/?api_key=sk-1234567890abcdef1234567890&utm_source=test"
      cmd.updateLiveInput(mode: .clipboardSearch, text: secretURL, clipboardLocked: false)
      try expect(cmd.candidates.first?.id == "urlclean.copy", "urlclean.copy candidate produced")
      cmd.copySelected(at: 0)
      try expect(board.string(forType: .string) == nil, "PA01: ⌘C must refuse copying secret URL")
      try expect(cmd.statusBanner?.contains("敏感信息") == true, "PA01: Secret rejection banner shown")

      // Safe URL copies cleanly via ⌘C.
      let safeURL = "cleanurl https://example.com/page?a=1&utm_source=newsletter"
      cmd.updateLiveInput(mode: .clipboardSearch, text: safeURL, clipboardLocked: false)
      cmd.copySelected(at: 0)
      try expect(board.string(forType: .string) == "https://example.com/page?a=1", "PA01: Safe cleaned URL copies cleanly")
      cmd.shutdown()
    }

    // 7. WindowLayout presets (7-key minimal / 17-key full) & F11 repeat-cycle advance on refused step.
    await run("window_layout_presets_and_f11_cycle_advance") {
      let (defaults, suite) = makeIsolatedDefaults()
      defer { defaults.removePersistentDomain(forName: suite) }
      let store = WindowLayoutPreferencesStore(defaults: defaults)
      let registry = GlobalHotKeyRegistry(backend: FakeHotKeyBackend())
      let ax = FakeWindowAXBackend()
      let apps = FakeSystemApps()
      let app = WindowLayoutAppInfo(
        pid: 3001, bundleIdentifier: "com.example.dev", localizedName: "Dev",
        isRegularPolicy: true, isHidden: false, isTerminated: false, isSelf: false)
      let inc = WindowLayoutProcessIncarnation(pid: 3001, launchTimeMicros: 1_700_000_000_000)!
      apps.currentFrontmost = app
      let baseFrame = WindowLayoutRect(x: 100, y: 100, width: 800, height: 600)
      ax.setFocused(windowID: 501, incarnation: inc, frame: baseFrame)

      let coordinator = WindowLayoutCoordinator(
        store: store,
        hotKey: registry.makeWindowLayoutAdapter(),
        axBackend: ax,
        systemApps: apps
      )
      coordinator.start()
      coordinator.setEnabled(true)

      try expect(coordinator.applyMinimalCyclePreset(), "applyMinimalCyclePreset succeeds")
      try expect(store.settings.cycleMode == .quarters, "Minimal preset sets cycleMode=.quarters")
      try expect(store.settings.bindings.count == 6, "Minimal preset sets 6 action bindings (+1 picker = 7)")
      try expect(store.settings.bindings[.restore]?.keyCode == UInt16(kVK_Delete), "Restore bound to ⌃⌥⌫")

      // Drive 4 consecutive leftHalf presses where step 3 (1/4) fails unchanged -> step 4 MUST advance to 3/4!
      let steps: [(WindowLayoutRect, WindowLayoutApplyOutcome)] = [
        (WindowLayoutRect(x: 0, y: 24, width: 720, height: 852), .applied(actualRect: WindowLayoutRect(x: 0, y: 24, width: 720, height: 852), preOpRect: baseFrame, euiRestore: .skippedNotFlipped)),
        (WindowLayoutRect(x: 0, y: 24, width: 960, height: 852), .applied(actualRect: WindowLayoutRect(x: 0, y: 24, width: 960, height: 852), preOpRect: WindowLayoutRect(x: 0, y: 24, width: 720, height: 852), euiRestore: .skippedNotFlipped)),
        (WindowLayoutRect(x: 0, y: 24, width: 480, height: 852), .applied(actualRect: WindowLayoutRect(x: 0, y: 24, width: 480, height: 852), preOpRect: WindowLayoutRect(x: 0, y: 24, width: 960, height: 852), euiRestore: .skippedNotFlipped)),
        // Step 3 requests 1/4 (360pt) -> refused unchanged at 480pt!
        (WindowLayoutRect(x: 0, y: 24, width: 480, height: 852), .failedUnchanged(reason: "min width", euiRestore: .skippedNotFlipped)),
      ]
      var currentFrame = baseFrame
      for (idx, (nextFrame, outcome)) in steps.enumerated() {
        ax.setFocused(windowID: 501, incarnation: inc, frame: currentFrame)
        ax.setOutcomeOverride(outcome)
        coordinator.handleActionHotKey(.leftHalf)
        try await waitUntil("Step \(idx) applied") { ax.applyRecords.count == idx + 1 }
        try await Task.sleep(for: .milliseconds(25))
        currentFrame = nextFrame
      }
      // Step 4 MUST advance to 3/4 (1080pt), NOT reset to 1/2 (720pt)!
      ax.setFocused(windowID: 501, incarnation: inc, frame: currentFrame)
      ax.setOutcomeOverride(nil)
      coordinator.handleActionHotKey(.leftHalf)
      try await waitUntil("Step 4 applied") { ax.applyRecords.count == 5 }
      let lastSpec = ax.applyRecords[4].spec
      try expect(
        lastSpec == .custom(WindowLayoutCustomSpec(axis: .left, fraction: 0.75)),
        "F11: After refused 1/4, next press must advance to left 0.75 (got \(lastSpec))")

      try expect(coordinator.applyFullMagnetPreset(), "applyFullMagnetPreset succeeds")
      try expect(store.settings.bindings.count == 17, "Full preset restores 17 bindings")
      coordinator.shutdown()
      registry.shutdown()
    }

    // 8. Static TCC / private API / sudoers / JSONSerialization scan over KeepAwake*.swift, URLCleaner*.swift, Pet*.swift.
    await run("static_pack_a_privacy_0_tcc_scan") {
      guard let appRoot else {
        throw PackAHarnessError.assertionFailed("Missing appRoot argument")
      }
      let fm = FileManager.default
      let appDir = appRoot.appendingPathComponent("Apps/MacDevPilot", isDirectory: true)
      let coreDir = appRoot.appendingPathComponent("Packages/DevPilotCore/Sources/DevPilotCore", isDirectory: true)

      let forbiddenPackA = [
        "CGEvent.tapCreate",
        "addGlobalMonitorForEvents",
        "AXUIElement",
        "AXIsProcessTrusted",
        "NSAppleScript",
        "CGWindowListCreateImage",
        "URLSession",
        "/etc/sudoers",
        "sudoers.d",
        "/usr/bin/pmset",
        "SkyLight",
        "SACLockScreenImmediate",
        "SLSSetAppearanceThemeLegacy",
        "SLSGetAppearanceThemeLegacy",
        "_AXUIElementGetWindow",
        "JSONSerialization",
      ]
      let forbiddenPetTCC = ["CGEvent.tapCreate", "AXUIElement", "AXIsProcessTrusted"]

      let appFiles = try fm.contentsOfDirectory(at: appDir, includingPropertiesForKeys: nil)
      let coreFiles = try fm.contentsOfDirectory(at: coreDir, includingPropertiesForKeys: nil)
      let packATargets =
        appFiles.filter { $0.lastPathComponent.hasPrefix("KeepAwake") && $0.pathExtension == "swift" }
        + coreFiles.filter {
          ($0.lastPathComponent.hasPrefix("KeepAwake") || $0.lastPathComponent.hasPrefix("URLCleaner"))
            && $0.pathExtension == "swift"
        }
      let petTargets = appFiles.filter {
        $0.lastPathComponent.hasPrefix("Pet") && $0.pathExtension == "swift"
      }

      try expect(packATargets.contains { $0.lastPathComponent == "KeepAwakeController.swift" }, "Found KeepAwakeController.swift")
      try expect(packATargets.contains { $0.lastPathComponent == "KeepAwakeViews.swift" }, "Found KeepAwakeViews.swift")
      try expect(packATargets.contains { $0.lastPathComponent == "KeepAwakeModels.swift" }, "Found KeepAwakeModels.swift")
      try expect(packATargets.contains { $0.lastPathComponent == "URLCleanerEngine.swift" }, "Found URLCleanerEngine.swift")

      for file in packATargets {
        let content = try String(contentsOf: file, encoding: .utf8)
        let codeOnly = content.split(separator: "\n", omittingEmptySubsequences: false).filter {
          let t = $0.trimmingCharacters(in: .whitespaces)
          return !t.hasPrefix("//") && !t.hasPrefix("/*") && !t.hasPrefix("*")
        }.joined(separator: "\n")
        for token in forbiddenPackA {
          try expect(!codeOnly.contains(token), "\(file.lastPathComponent) contains forbidden token: \(token)")
        }
      }
      for file in petTargets {
        let content = try String(contentsOf: file, encoding: .utf8)
        let codeOnly = content.split(separator: "\n", omittingEmptySubsequences: false).filter {
          let t = $0.trimmingCharacters(in: .whitespaces)
          return !t.hasPrefix("//") && !t.hasPrefix("/*") && !t.hasPrefix("*")
        }.joined(separator: "\n")
        for token in forbiddenPetTCC {
          try expect(!codeOnly.contains(token), "\(file.lastPathComponent) violates 0-TCC via \(token)")
        }
      }

      // PA07 & PA08 static checks in DevPilotShortcutSettings.swift.
      let shortcutsSwift = try String(
        contentsOf: appDir.appendingPathComponent("DevPilotShortcutSettings.swift"), encoding: .utf8)
      let bannerSlice = shortcutsSwift.components(separatedBy: "struct ShortcutsConflictSummaryBanner").dropFirst().first ?? ""
      let bannerBody = bannerSlice.components(separatedBy: "var body:").first ?? ""
      try expect(
        bannerBody.contains("@ObservedObject var clipboard") && bannerSlice.contains("clipboard.hotKeyStatus"),
        "PA07: ShortcutsConflictSummaryBanner must observe clipboard.hotKeyStatus")
      let panelSlice = shortcutsSwift.components(separatedBy: "private var panelKeys: some View").dropFirst().first ?? ""
      try expect(
        panelSlice.contains("matchesQuery(") && panelSlice.contains("if !filtered.isEmpty"),
        "PA08: panelKeys must filter rows by search query and hide when empty")
    }

    // 9. Light/Dark offscreen PNG render sanity for KeepAwake, WindowLayout presets, and Unified Shortcuts Overview.
    var renderStatus = "FAIL"
    await run("light_dark_pack_a_png_renders") {
      let (defaults, suite) = makeIsolatedDefaults()
      defer { defaults.removePersistentDomain(forName: suite) }
      let tempDir = FileManager.default.temporaryDirectory
        .appendingPathComponent("devpilot-pack-a-render-\(UUID().uuidString)", isDirectory: true)
      defer { try? FileManager.default.removeItem(at: tempDir) }
      try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)

      let kaStore = KeepAwakePreferencesStore(defaults: defaults)
      let ka = KeepAwakeController(
        store: kaStore,
        assertionBackend: FakeKeepAwakeAssertionBackend(),
        powerMonitor: FakePowerMonitor(),
        workspaceCenter: NotificationCenter(),
        clockCenter: NotificationCenter()
      )
      let wlStore = WindowLayoutPreferencesStore(defaults: defaults)
      let registry = GlobalHotKeyRegistry(backend: FakeHotKeyBackend())
      let wl = WindowLayoutCoordinator(
        store: wlStore,
        hotKey: registry.makeWindowLayoutAdapter(),
        axBackend: FakeWindowAXBackend(),
        systemApps: FakeSystemApps()
      )
      wl.start()
      wl.setEnabled(true)
      _ = wl.applyMinimalCyclePreset()

      let clip = ClipboardController(
        directory: tempDir,
        defaults: defaults,
        pasteboard: FakeClipboardPasteboard(),
        hotKey: FakeClipboardHotKey(),
        automaticMonitoring: false
      )
      let sb = SmartBreakController(
        store: SmartBreakPreferencesStore(preferences: defaults),
        presenter: FakeSmartBreakPresenter(),
        hotKey: FakeSmartBreakHotKey(),
        automaticallyTicks: false
      )
      let cmd = AlfredCommandCoordinator(
        fileSearchStore: FileSearchPreferencesStore(preferences: defaults),
        gatewayStore: GatewayPreferencesStore(preferences: defaults),
        hotKeyStore: QuickCommandHotKeyPreferencesStore(preferences: defaults),
        fileSearchHotKeyStore: QuickCommandHotKeyPreferencesStore.fileSearch(preferences: defaults),
        workflowDocumentStore: WorkflowDocumentStore(defaults: defaults)
      )

      @MainActor
      func render<V: View>(_ view: V, size: NSSize, dark: Bool, name: String) throws -> Bool {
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
        guard let rep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else { return false }
        hosting.cacheDisplay(in: hosting.bounds, to: rep)
        guard rep.pixelsWide > 0, rep.pixelsHigh > 0 else { return false }
        if let outputDir, let png = rep.representation(using: .png, properties: [:]) {
          try? FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)
          try? png.write(to: outputDir.appendingPathComponent(name))
        }
        return true
      }

      let r1 = try render(KeepAwakeMenuCardView(controller: ka, onOpenSettings: {}).padding(12), size: NSSize(width: 440, height: 150), dark: false, name: "keepawake-menu-light.png")
      let r2 = try render(KeepAwakeMenuCardView(controller: ka, onOpenSettings: {}).padding(12), size: NSSize(width: 440, height: 150), dark: true, name: "keepawake-menu-dark.png")
      ka.activate(.minutes(60))
      let r3 = try render(KeepAwakeMenuCardView(controller: ka, onOpenSettings: {}).padding(12), size: NSSize(width: 440, height: 160), dark: true, name: "keepawake-menu-active-dark.png")
      let r4 = try render(KeepAwakeSettingsView(controller: ka).padding(20), size: NSSize(width: 900, height: 640), dark: false, name: "keepawake-settings-light.png")
      let r5 = try render(KeepAwakeSettingsView(controller: ka).padding(20), size: NSSize(width: 900, height: 640), dark: true, name: "keepawake-settings-dark.png")
      let r6 = try render(WindowLayoutSettingsView(coordinator: wl).padding(20), size: NSSize(width: 900, height: 960), dark: false, name: "windowlayout-presets-light.png")
      let r7 = try render(WindowLayoutSettingsView(coordinator: wl).padding(20), size: NSSize(width: 900, height: 960), dark: true, name: "windowlayout-presets-dark.png")
      let r8 = try render(DevPilotShortcutSettings(clipboard: clip, commands: cmd, smartBreak: sb, isVisible: true, openClipboard: {}, openWorkbench: {}, windowLayout: wl), size: NSSize(width: 1020, height: 980), dark: false, name: "shortcuts-overview-light.png")
      let r9 = try render(DevPilotShortcutSettings(clipboard: clip, commands: cmd, smartBreak: sb, isVisible: true, openClipboard: {}, openWorkbench: {}, windowLayout: wl), size: NSSize(width: 1020, height: 980), dark: true, name: "shortcuts-overview-dark.png")
      let ok = r1 && r2 && r3 && r4 && r5 && r6 && r7 && r8 && r9
      try expect(ok, "All Light/Dark Pack A PNG renders must succeed")
      renderStatus = "PASS"

      ka.shutdown()
      wl.shutdown()
      clip.shutdown()
      registry.shutdown()
    }

    let report: [String: Any] = [
      "result": failed.isEmpty ? "PASS" : "FAIL",
      "assertionCount": passed.count,
      "assertions": passed,
      "failures": failed,
      "renderStatus": renderStatus,
    ]
    let json = try! JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
    if let outputDir {
      try? FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)
      try? json.write(to: outputDir.appendingPathComponent("pack-a-result.json"))
    }
    print(String(data: json, encoding: .utf8)!)
    if !failed.isEmpty { exit(1) }
  }
}

@MainActor
private final class FakeClipboardHotKey: ClipboardHotKeyRegistering {
  func replace(with shortcut: ClipboardHotKey?, onPress: @escaping @MainActor () -> Void)
    -> ClipboardHotKeyStatus
  {
    shortcut == nil ? .disabled : .registered
  }
  func stop() {}
}

@MainActor
private final class FakeSmartBreakPresenter: SmartBreakPresenting {
  func render(
    snapshot: SmartBreakSnapshot, settings: SmartBreakSettings, actions: SmartBreakActions
  ) -> Bool { true }
  func dismiss() {}
}

@MainActor
private final class FakeSmartBreakHotKey: SmartBreakHotKeyControlling {
  var isRegistered = false
  var registrationError: String?
  func register(shortcut: SmartBreakShortcut, onTrigger: @escaping @MainActor () -> Void) -> Bool {
    isRegistered = true
    return true
  }
  func unregister() { isRegistered = false }
}
