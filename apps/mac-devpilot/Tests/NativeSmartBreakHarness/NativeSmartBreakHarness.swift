import AVFoundation
import AppKit
import Combine
import DevPilotCore
import SwiftUI

private enum HarnessFailure: Error { case failed(String) }

@MainActor
private final class HarnessClock {
  var uptime: TimeInterval = 100
  let epoch = Date()
  var date: Date { epoch.addingTimeInterval(uptime - 100) }
}

@MainActor
private final class HarnessGeometry {
  var value: BreakOverlayDisplayState
  init(_ value: BreakOverlayDisplayState) { self.value = value }
}

/// Injected signals exercise decisions; the separately recorded system probe uses real APIs.
@MainActor
private final class HarnessMonitor: SmartBreakMonitoring {
  var capabilityNotes = ["测试信号；不代表摄像头占用或镜像硬件验收。"]
  var changed: (@MainActor (SmartBreakMonitorEvent) -> Void)?
  var running = false
  var mirror = false
  var camera = false
  var idleSeconds: TimeInterval = 0
  private(set) var sampleCount = 0
  func start(
    settings: SmartBreakSettings,
    onChange: @escaping @MainActor (SmartBreakMonitorEvent) -> Void
  ) {
    running = true
    changed = onChange
  }
  func stop() {
    running = false
    changed = nil
  }
  func sample(settings: SmartBreakSettings, now: TimeInterval) -> SmartPauseSnapshot {
    sampleCount += 1
    var value = SmartPauseSnapshot()
    value.observedAt = now
    value.cameraInUse = camera
    value.displayMirroring = mirror
    value.externalDisplayConnected = false
    value.fullScreen = false
    value.frontmostBundleIdentifier = "test.smartbreak.harness"
    value.idleSeconds = idleSeconds
    return value
  }
}

@MainActor
final class HarnessHotKey: SmartBreakHotKeyControlling {
  private(set) var isRegistered = false
  private(set) var registrationError: String?
  private(set) var registeredShortcut: SmartBreakShortcut?
  private(set) var registerCalls = 0
  private(set) var unregisterCalls = 0
  var simulateConflict = false
  private var handler: (@MainActor () -> Void)?

  func register(shortcut: SmartBreakShortcut, onTrigger: @escaping @MainActor () -> Void) -> Bool {
    registerCalls += 1
    isRegistered = false
    registeredShortcut = nil
    handler = nil
    guard (try? shortcut.validate()) != nil else {
      registrationError = SmartBreakSettingsError.invalidSettings.message
      return false
    }
    if simulateConflict {
      registrationError = "全局快捷键 \(shortcut.displayTitle) 已被其他应用占用，请在设置中更换组合键。"
      return false
    }
    isRegistered = true
    registrationError = nil
    registeredShortcut = shortcut
    handler = onTrigger
    return true
  }

  func unregister() {
    unregisterCalls += 1
    isRegistered = false
    registrationError = nil
    registeredShortcut = nil
    handler = nil
  }

  func trigger() {
    guard isRegistered else { return }
    handler?()
  }
}

@MainActor
private final class HarnessLogin: LoginItemControlling {
  var status: LoginItemStatus { .notRegistered }
  func setEnabled(_ enabled: Bool) async throws { throw HarnessFailure.failed("login mutation") }
  func openSystemSettings() {}
}

@main
private struct NativeSmartBreakHarness {
  @MainActor static func main() {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let delegate = HarnessDelegate()
    app.delegate = delegate
    // A wedged fixture cannot become another permanent background application.
    let lifetime: TimeInterval =
      CommandLine.arguments.contains("--interactive")
      ? 650 : (CommandLine.arguments.contains("--full-durations") ? 360 : 120)
    DispatchQueue.global().asyncAfter(deadline: .now() + lifetime) { exit(70) }
    app.run()
    withExtendedLifetime(delegate) {}
  }
}

@MainActor
private final class HarnessDelegate: NSObject, NSApplicationDelegate {
  private let suite = "test.devpilot.smartbreak." + UUID().uuidString
  private var controller: SmartBreakController?
  private var presenter: BreakOverlayCoordinator?
  private var settingsWindow: NSWindow?
  private var output: URL!
  private var report: [String: Any] = [:]
  private var assertions: [String] = []

  func applicationDidFinishLaunching(_ notification: Notification) {
    guard CommandLine.arguments.count >= 2 else { exit(64) }
    output = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
    Task {
      do {
        try await verify()
        if !CommandLine.arguments.contains("--interactive") {
          try prepareTerminationProbe()
        }
        report["result"] = "PASS"
        report["assertions"] = assertions
        try writeReport()
        if CommandLine.arguments.contains("--interactive") {
          try showSettings()
          try Data().write(to: output.appendingPathComponent("interactive-ready"))
          try await Task.sleep(for: .seconds(600))
        }
      } catch {
        report["result"] = "FAIL"
        report["error"] = String(describing: error)
        report["assertions"] = assertions
        try? writeReport()
      }
      NSApplication.shared.terminate(nil)
    }
  }

  func applicationWillTerminate(_ notification: Notification) {
    controller?.shutdown()
    settingsWindow?.close()
    report["terminationClosedWindows"] = presenter?.windowCount == 0
    report["terminationStoppedScheduler"] = controller?.snapshot.phase == .terminated
    report["terminationRemovedObservers"] = controller?.activeObserverCount == 0
    report["terminationRemovedHotKey"] = !(controller?.isHotKeyRegistered ?? true)
    try? writeReport()
    UserDefaults.standard.removePersistentDomain(forName: suite)
  }

  private func verify() async throws {
    let defaults = try require(UserDefaults(suiteName: suite), "isolated defaults")
    defaults.removePersistentDomain(forName: suite)
    let store = SmartBreakPreferencesStore(preferences: defaults)
    try check(
      store.values.breakDurationMinutes == 3 && !store.values.allowEarlyFinish
        && store.values.forceBreakMode && store.values.shortcutEnabled
        && store.values.shortcut == .defaultToggle && store.values.screensaverCoversAllDisplays
        && store.values.v2DefaultsApplied && store.values.overlayTheme == .breathingHalo
        && store.values.ambientAnimationEnabled,
      "v2 default smart-break settings applied")

    let migrationSuite = suite + ".v1migration"
    let migrationDefaults = try require(
      UserDefaults(suiteName: migrationSuite), "isolated migration defaults")
    migrationDefaults.removePersistentDomain(forName: migrationSuite)
    defer { UserDefaults.standard.removePersistentDomain(forName: migrationSuite) }
    let legacyV1 = Data(
      #"{"schemaVersion":1,"settings":{"enabled":false,"breakDurationMinutes":1,"allowEarlyFinish":true}}"#
        .utf8)
    migrationDefaults.set(legacyV1, forKey: SmartBreakPreferencesStore.storageKey)
    let migratedStore = SmartBreakPreferencesStore(preferences: migrationDefaults)
    try check(
      !migratedStore.requiresRecovery && migratedStore.values.breakDurationMinutes == 3
        && !migratedStore.values.allowEarlyFinish && migratedStore.values.forceBreakMode
        && migratedStore.values.shortcutEnabled && migratedStore.values.shortcut == .defaultToggle
        && migratedStore.values.v2DefaultsApplied
        && migratedStore.values.overlayTheme == .breathingHalo
        && migratedStore.values.ambientAnimationEnabled
        && migrationDefaults.data(forKey: SmartBreakPreferencesStore.storageKey) == legacyV1,
      "legacy v1 JSON upgrades to 3m and buttonless defaults without mutating storage")

    let clock = HarnessClock()
    let monitor = HarnessMonitor()
    let hotKey = HarnessHotKey()
    let overlay = BreakOverlayCoordinator()
    presenter = overlay
    let model = SmartBreakController(
      store: store, presenter: overlay, monitor: monitor, hotKey: hotKey,
      monotonicNow: { clock.uptime }, wallNow: { clock.date }, automaticallyTicks: false)
    controller = model
    model.start()
    try check(
      model.snapshot.phase == .disabled && !monitor.running, "SB001 disabled without observers")
    try check(overlay.windowCount == 0, "SB001 no startup overlay")
    try check(
      model.isHotKeyRegistered && hotKey.isRegistered
        && hotKey.registeredShortcut == .defaultToggle,
      "default toggle shortcut registers while scheduled reminders disabled")

    model.setShortcutRecording(true)
    try check(
      !model.isHotKeyRegistered && !hotKey.isRegistered,
      "shortcut recording suspends hotkey registration")
    model.setShortcutRecording(false)
    try check(
      model.isHotKeyRegistered && hotKey.isRegistered,
      "ending shortcut recording restores hotkey registration")

    hotKey.simulateConflict = true
    var conflictSettings = model.settings
    conflictSettings.shortcut = SmartBreakShortcut(keyCode: 11, command: true, shift: true)
    model.save(conflictSettings)
    try check(
      !model.isHotKeyRegistered && model.hotKeyErrorMessage != nil,
      "hotkey registration conflict surfaces error message")
    hotKey.simulateConflict = false
    var restoredShortcutSettings = model.settings
    restoredShortcutSettings.shortcut = .defaultToggle
    model.save(restoredShortcutSettings)
    try check(
      model.isHotKeyRegistered && model.hotKeyErrorMessage == nil,
      "restoring non-conflicting shortcut clears hotkey error")

    let cameraBefore = AVCaptureDevice.authorizationStatus(for: .video).rawValue
    let real = SystemSmartBreakMonitor()
    real.start(settings: store.values, onChange: { _ in })
    let realSample = real.sample(settings: store.values, now: ProcessInfo.processInfo.systemUptime)
    report["realSystemProbe"] = [
      "cameraAuthorizationBefore": cameraBefore,
      "cameraAuthorizationAfter": AVCaptureDevice.authorizationStatus(for: .video).rawValue,
      "cameraKnown": realSample.cameraInUse != nil,
      "cameraInUse": realSample.cameraInUse as Any? ?? NSNull(),
      "displayMirroring": realSample.displayMirroring as Any? ?? NSNull(),
      "externalDisplay": realSample.externalDisplayConnected as Any? ?? NSNull(),
      "standardFullScreen": realSample.fullScreen as Any? ?? NSNull(),
      "idleReadable": realSample.idleSeconds?.isFinite == true,
      "frontmostAvailable": realSample.frontmostBundleIdentifier != nil,
      "screenCount": NSScreen.screens.count,
      "observerCountWhileEnabled": real.activeObserverCount,
      "mediaCapturePerformed": false,
    ]
    try check(
      cameraBefore == AVCaptureDevice.authorizationStatus(for: .video).rawValue,
      "SB019 camera metadata does not request authorization")
    try check(real.activeObserverCount > 0, "real workspace/display observer registration")
    real.stop()
    try check(real.activeObserverCount == 0 && !real.isRunning, "real observer teardown")
    guard let displays = BreakOverlayDisplayState.current(), !displays.mirrored else {
      throw HarnessFailure.failed(
        "Real unmirrored display unavailable; native overlay tests NOT RUN")
    }

    model.setEnabled(true)
    try check(model.snapshot.phase == .monitoring && monitor.running, "SB002 enable schedules")
    let relay = SmartBreakVisibilityRelay(controller: model)
    var relayChanges = 0
    let relaySubscription = relay.objectWillChange.sink { relayChanges += 1 }
    relay.setVisible(false)
    model.refresh()
    try check(
      relayChanges == 0 && !relay.isForwarding, "hidden retained view ignores countdown updates")
    relay.setVisible(true)
    let relayChangesOnShow = relayChanges
    model.refresh()
    try check(
      relayChangesOnShow > 0 && relayChanges > relayChangesOnShow && relay.isForwarding,
      "shown retained view catches up and observes countdown")
    relay.setVisible(false)
    let relayChangesOnHide = relayChanges
    model.refresh()
    try check(relayChanges == relayChangesOnHide, "hidden view cancels its countdown subscription")
    withExtendedLifetime(relaySubscription) {}
    let samplesBeforeBurst = monitor.sampleCount
    for _ in 0..<8 { monitor.changed?(.refresh) }
    try check(
      monitor.sampleCount == samplesBeforeBurst,
      "ordinary monitor events defer sampling while a burst is pending")
    try await Task.sleep(for: .milliseconds(250))
    try check(
      monitor.sampleCount == samplesBeforeBurst + 1,
      "ordinary monitor event burst performs exactly one delayed sample")
    let samplesBeforeSafety = monitor.sampleCount
    for _ in 0..<8 { monitor.changed?(.refresh) }
    monitor.changed?(.safety)
    try check(
      monitor.sampleCount == samplesBeforeSafety + 1,
      "safety event bypasses and cancels the ordinary refresh delay")
    try await Task.sleep(for: .milliseconds(150))
    try check(
      monitor.sampleCount == samplesBeforeSafety + 1,
      "cancelled ordinary burst cannot sample after a safety refresh")
    monitor.changed?(.refresh)
    let samplesBeforeStop = monitor.sampleCount
    model.setEnabled(false)
    try await Task.sleep(for: .milliseconds(150))
    try check(
      monitor.sampleCount == samplesBeforeStop,
      "disable cancels a deferred monitor refresh")

    try check(!model.settings.enabled, "manual screensaver starts while reminders disabled")
    hotKey.trigger()
    try await Task.sleep(for: .milliseconds(150))
    try check(
      model.snapshot.phase == .breakActive
        && model.snapshot.sessionKind == .manualScreensaver
        && !monitor.running
        && overlay.windowCount >= 1
        && overlay.visibleWindowCount == displays.screens.count,
      "manual screensaver opens fullscreen overlay while reminders disabled")
    let screensaverWindow = try require(breakWindow(), "manual screensaver window")
    let screensaverContent = try require(
      screensaverWindow.contentView, "manual screensaver content view")
    screensaverContent.layoutSubtreeIfNeeded()
    try check(
      buttonCount(in: screensaverContent) == 0,
      "manual screensaver overlay contains zero buttons")
    try captureBreak("screensaver-manual.png")
    var auroraScreensaverSettings = model.settings
    auroraScreensaverSettings.overlayTheme = .auroraDrift
    model.save(auroraScreensaverSettings)
    try await Task.sleep(for: .milliseconds(120))
    try captureBreak("screensaver-auroraDrift.png")
    var resetScreensaverSettings = model.settings
    resetScreensaverSettings.overlayTheme = .breathingHalo
    model.save(resetScreensaverSettings)
    try await Task.sleep(for: .milliseconds(80))
    let screensaverEscape = try require(
      NSEvent.keyEvent(
        with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
        windowNumber: screensaverWindow.windowNumber, context: nil, characters: "\u{1b}",
        charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53),
      "screensaver Escape event")
    screensaverWindow.keyDown(with: screensaverEscape)
    screensaverWindow.keyDown(with: screensaverEscape)
    try check(
      overlay.windowCount >= 1 && model.snapshot.phase == .breakActive
        && model.snapshot.sessionKind == .manualScreensaver,
      "two Escape presses do not dismiss manual screensaver when shortcut is enabled")
    monitor.camera = true
    monitor.idleSeconds = 600
    for _ in 0..<20 {
      clock.uptime += 10
      model.refresh()
    }
    clock.uptime += 1200
    model.refresh()
    try check(
      overlay.windowCount >= 1 && model.snapshot.phase == .breakActive
        && model.snapshot.sessionKind == .manualScreensaver
        && model.snapshot.elapsedBreakSeconds >= 200,
      "camera, idle, and elapsed time do not auto-close manual screensaver")
    monitor.camera = false
    monitor.idleSeconds = 0
    hotKey.trigger()
    try check(
      model.snapshot.phase == .disabled && model.snapshot.sessionKind == nil
        && overlay.windowCount == 0,
      "second hotkey trigger exits manual screensaver cleanly to disabled")

    model.setEnabled(true)
    model.startBreakNow()
    try await Task.sleep(for: .milliseconds(200))
    try check(
      model.snapshot.phase == .breakActive && model.snapshot.sessionKind == .scheduled
        && model.snapshot.remainingBreakSeconds == 180 && overlay.visibleWindowCount == 1,
      "SB003 real native 3-minute full-screen overlay visible")
    let primary = try require(
      displays.screens.first { $0.id == displays.primaryDisplayID }, "primary display")
    try check(overlay.windowFrames == [primary.frame], "SB018 real primary display frame")
    let session = model.snapshot.sessionID
    for _ in 0..<20 {
      model.startBreakNow()
      model.refresh()
    }
    try check(
      model.snapshot.sessionID == session && overlay.windowCount == 1,
      "SB020 repeated request retains one native session")
    try captureBreak("break-primary.png")
    for theme in SmartBreakOverlayTheme.allCases {
      var themed = model.settings
      themed.overlayTheme = theme
      themed.ambientAnimationEnabled = true
      model.save(themed)
      try await Task.sleep(for: .milliseconds(120))
      let themedWindow = try require(breakWindow(), "themed break window (\(theme.rawValue))")
      let themedContent = try require(themedWindow.contentView, "themed break content")
      themedContent.layoutSubtreeIfNeeded()
      try check(
        buttonCount(in: themedContent) == 0,
        "scheduled break theme \(theme.rawValue) contains zero buttons")
      try captureBreak("break-theme-\(theme.rawValue).png")
    }
    var staticAmbient = model.settings
    staticAmbient.overlayTheme = .breathingHalo
    staticAmbient.ambientAnimationEnabled = false
    model.save(staticAmbient)
    try await Task.sleep(for: .milliseconds(120))
    try captureBreak("break-static-fallback.png")
    var restoreAmbient = model.settings
    restoreAmbient.overlayTheme = .breathingHalo
    restoreAmbient.ambientAnimationEnabled = true
    model.save(restoreAmbient)
    try await Task.sleep(for: .milliseconds(80))

    // These topology cases are injected; they cannot prove physical monitor/mirror behavior.
    let geometry = HarnessGeometry(
      .init(
        screens: [primary], primaryDisplayID: primary.id, mirrored: false))
    let geometryOverlay = BreakOverlayCoordinator(displays: { geometry.value })
    let noop = SmartBreakActions(toggleShortcut: {}, emergencyExit: {}, quit: {})
    try check(
      geometryOverlay.render(snapshot: model.snapshot, settings: model.settings, actions: noop),
      "simulated topology: awake primary can present")
    let secondary = BreakOverlayScreen(id: primary.id + 1000, frame: primary.frame)
    geometry.value = .init(screens: [secondary], primaryDisplayID: primary.id, mirrored: false)
    try check(
      !geometryOverlay.render(snapshot: model.snapshot, settings: model.settings, actions: noop),
      "simulated topology: sleeping primary is not silently replaced")
    var allDisplays = model.settings
    allDisplays.displayStrategy = .all
    try check(
      geometryOverlay.render(snapshot: model.snapshot, settings: allDisplays, actions: noop)
        && geometryOverlay.windowCount == 1, "simulated topology: all displays uses awake secondary"
    )
    geometry.value = .init(
      screens: [primary, secondary], primaryDisplayID: primary.id, mirrored: false)
    let screensaverSnapshot = SmartBreakSnapshot(
      phase: .breakActive, sessionID: UUID(), sessionKind: .manualScreensaver)
    var screensaverAll = model.settings
    screensaverAll.screensaverCoversAllDisplays = true
    let tertiary = BreakOverlayScreen(id: primary.id + 2000, frame: primary.frame)
    geometry.value = .init(
      screens: [primary, secondary, tertiary], primaryDisplayID: primary.id, mirrored: false)
    try check(
      geometryOverlay.render(
        snapshot: screensaverSnapshot, settings: screensaverAll, actions: noop)
        && geometryOverlay.windowCount == 3,
      "simulated topology: 3-display screensaver renders shared state across all displays")
    geometryOverlay.dismiss()
    try check(
      geometryOverlay.windowCount == 0,
      "simulated topology: dismiss synchronously closes all 3 overlay windows")
    geometry.value = .init(
      screens: [primary, secondary], primaryDisplayID: primary.id, mirrored: false)
    try check(
      geometryOverlay.render(
        snapshot: screensaverSnapshot, settings: screensaverAll, actions: noop)
        && geometryOverlay.windowCount == 2,
      "simulated topology: screensaver covers all displays when enabled")
    var screensaverPrimary = screensaverAll
    screensaverPrimary.screensaverCoversAllDisplays = false
    try check(
      geometryOverlay.render(
        snapshot: screensaverSnapshot, settings: screensaverPrimary, actions: noop)
        && geometryOverlay.windowCount == 1,
      "simulated topology: screensaver uses primary display only when configured")
    let warningSnapshot = SmartBreakSnapshot(
      phase: .warning, remainingWorkSeconds: 5, sessionKind: .scheduled)
    try check(
      geometryOverlay.render(snapshot: warningSnapshot, settings: model.settings, actions: noop)
        && geometryOverlay.windowCount == 1,
      "simulated topology: warning toast presents on awake primary")
    let warnWindow = try require(warningWindow(), "warning toast window")
    let warnContent = try require(warnWindow.contentView, "warning toast content view")
    warnContent.layoutSubtreeIfNeeded()
    try check(
      warnWindow.ignoresMouseEvents && !warnWindow.canBecomeKey
        && buttonCount(in: warnContent) == 0,
      "warning toast is click-through, non-activating, and buttonless")
    geometry.value = .init(screens: [secondary], primaryDisplayID: primary.id, mirrored: true)
    try check(
      !geometryOverlay.render(snapshot: model.snapshot, settings: allDisplays, actions: noop)
        && geometryOverlay.windowCount == 0, "simulated topology: final mirror guard always refuses"
    )
    geometryOverlay.dismiss()

    try check(!model.settings.allowEarlyFinish, "v2 disables early finish by default")
    model.endBreak()
    try check(model.snapshot.phase == .breakActive, "early finish disabled preserves overlay")
    let window = try require(breakWindow(), "native break window")
    let breakContent = try require(window.contentView, "break overlay content view")
    breakContent.layoutSubtreeIfNeeded()
    try check(buttonCount(in: breakContent) == 0, "scheduled break overlay contains zero buttons")
    let escape = try require(
      NSEvent.keyEvent(
        with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
        windowNumber: window.windowNumber, context: nil, characters: "\u{1b}",
        charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53), "Escape event")
    window.keyDown(with: escape)
    try check(
      overlay.windowCount == 1 && model.snapshot.phase == .breakActive,
      "first Escape keeps scheduled break overlay open")
    try await Task.sleep(for: .milliseconds(1600))
    window.keyDown(with: escape)
    try check(
      overlay.windowCount == 1 && model.snapshot.phase == .breakActive,
      "Escape after 1.5s resets emergency prompt without dismissing")
    window.keyDown(with: escape)
    try check(
      overlay.windowCount == 0 && model.snapshot.phase == .monitoring,
      "second Escape within 1.5s triggers emergency exit")

    // Re-enable deliberately starts a fresh cycle, without a prior incomplete break.
    model.setEnabled(false)
    model.setEnabled(true)
    model.startBreakNow()
    model.setEnabled(false)
    try check(
      overlay.windowCount == 0 && !monitor.running && !model.isRunning,
      "SB006 disable synchronously dismisses and stops")
    model.setEnabled(true)
    try check(
      model.snapshot.sessionID == nil && model.snapshot.remainingWorkSeconds == 3600,
      "SB017 re-enable starts full work cycle")
    model.pause(minutes: nil, meeting: true)
    model.startBreakNow()
    try check(
      model.snapshot.phase == .paused && overlay.windowCount == 0,
      "SB007 meeting mode prevents manual and automatic presentation")
    let paused = model.snapshot.remainingWorkSeconds
    clock.uptime += 10
    model.refresh()
    try check(model.snapshot.remainingWorkSeconds == paused, "SB013 pause freezes remaining work")
    model.resume()
    try check(model.snapshot.graceRemainingSeconds >= 120, "SB012 resume grace")
    model.startBreakNow()
    try check(overlay.windowCount == 0, "SB012 no immediate recovery pop-up")

    // Injected hardware signals test controller wiring only, not real camera/mirror transitions.
    model.setEnabled(false)
    model.setEnabled(true)
    model.startBreakNow()
    monitor.camera = true
    monitor.changed?(.safety)
    try check(
      overlay.windowCount == 0 && model.snapshot.reasons.contains(.camera),
      "SB009 injected camera closes native overlay")
    monitor.camera = false
    monitor.mirror = true
    monitor.changed?(.safety)
    model.startBreakNow()
    try check(
      overlay.windowCount == 0 && model.snapshot.reasons.contains(.displayMirroring),
      "SB010 injected mirror blocks presentation")
    monitor.mirror = false
    model.setEnabled(false)
    model.setEnabled(true)
    model.pause(minutes: nil)
    model.shutdown()
    let restoredStore = SmartBreakPreferencesStore(preferences: defaults)
    let restoredHotKey = HarnessHotKey()
    let restored = SmartBreakController(
      store: restoredStore, presenter: overlay, monitor: monitor, hotKey: restoredHotKey,
      monotonicNow: { clock.uptime }, wallNow: { clock.date }, automaticallyTicks: false)
    controller = restored
    restored.start()
    try check(
      restored.snapshot.phase == .paused && overlay.windowCount == 0,
      "restart preserves indefinite pause without restoring break")
    restored.resume()
    restored.setEnabled(false)
    restored.setEnabled(true)
    restored.startBreakNow()
    restored.shutdown()
    monitor.changed?(.safety)
    restored.refresh()
    restored.setEnabled(true)
    try check(
      overlay.windowCount == 0 && restored.snapshot.phase == .terminated && !monitor.running
        && !restored.isHotKeyRegistered && !restoredHotKey.isRegistered,
      "SB016 termination absorbs stale callbacks and actions")

    // A delayed tick must re-read camera state before crossing a zero-warning deadline.
    var deadlineSettings = restoredStore.values
    deadlineSettings.workIntervalMinutes = 15
    deadlineSettings.warningSeconds = 0
    try restoredStore.save(deadlineSettings)
    let deadlineClock = HarnessClock()
    let deadlineMonitor = HarnessMonitor()
    let deadlineController = SmartBreakController(
      store: restoredStore, presenter: overlay, monitor: deadlineMonitor,
      hotKey: HarnessHotKey(), monotonicNow: { deadlineClock.uptime },
      wallNow: { deadlineClock.date })
    controller = deadlineController
    deadlineController.start()
    for _ in 0..<59 {
      deadlineClock.uptime += 15
      deadlineController.refresh()
    }
    deadlineClock.uptime += 12
    deadlineController.refresh()
    try check(
      deadlineController.snapshot.remainingWorkSeconds == 3, "fresh signal regression setup")
    deadlineMonitor.camera = true  // Deliberately omit the event callback.
    deadlineClock.uptime += 3.1
    // Allow two production timer periods. The first can have been scheduled just before
    // this injected clock advance while the harness is handling earlier native events.
    try await Task.sleep(for: .milliseconds(2200))
    report["delayedZeroWarning"] = [
      "phase": deadlineController.snapshot.phase.rawValue,
      "reasons": deadlineController.snapshot.reasons.map(\.rawValue),
      "windowCount": overlay.windowCount,
      "sampleCount": deadlineMonitor.sampleCount,
    ]
    try check(
      deadlineController.snapshot.reasons.contains(.camera) && overlay.windowCount == 0,
      "delayed zero-warning tick rechecks camera before opening")
    deadlineController.shutdown()

    // Actual one-second production Task clock, no accelerated elapsed-time injection.
    let timedMonitor = HarnessMonitor()
    let timed = SmartBreakController(
      store: restoredStore, presenter: overlay, monitor: timedMonitor, hotKey: HarnessHotKey())
    controller = timed
    timed.start()
    timed.startBreakNow()
    try check(
      timed.snapshot.phase == .breakActive && timed.settings.breakDurationMinutes == 3
        && timed.snapshot.remainingBreakSeconds == 180,
      "real timer starts 3-minute default native break")
    let cpuStart = clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID)
    let wallStart = ProcessInfo.processInfo.systemUptime
    let samplesAtStart = timedMonitor.sampleCount
    try await Task.sleep(for: .milliseconds(2200))
    try check(
      timed.snapshot.remainingBreakSeconds < 180 && timed.snapshot.remainingBreakSeconds > 175,
      "real production timer advances 3-minute countdown")
    report["performanceSample"] = [
      "wallSeconds": ProcessInfo.processInfo.systemUptime - wallStart,
      "processCPUSeconds": Double(clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID) - cpuStart) / 1e9,
      "additionalSensorSamples": timedMonitor.sampleCount - samplesAtStart,
      "note":
        "Owned native overlay with real timer; injected sensor, short sample, not a device benchmark.",
    ]
    try check(
      timedMonitor.sampleCount - samplesAtStart <= 1,
      "active countdown does not poll sensors each second")
    timed.setEnabled(false)
    let samplesAtDisable = timedMonitor.sampleCount
    try await Task.sleep(for: .milliseconds(1200))
    try check(
      overlay.windowCount == 0 && timed.snapshot.phase == .disabled && !timed.isRunning,
      "disabled remains stopped after timer wake")
    try check(
      timedMonitor.sampleCount == samplesAtDisable, "disabled performs no background sampling")
    if CommandLine.arguments.contains("--full-durations") {
      try await verifyFullDurations(timed, overlay: overlay)
    }
    try showSettings()
    try await Task.sleep(for: .milliseconds(150))
    if let settingsWindow {
      try capture(settingsWindow, name: "settings-smart-break.png")
      if let content = settingsWindow.contentView, let scrollView = findScrollView(in: content),
        let docView = scrollView.documentView
      {
        let midY = max(0, (docView.bounds.height - scrollView.contentView.bounds.height) * 0.48)
        scrollView.contentView.scroll(to: NSPoint(x: 0, y: midY))
        scrollView.reflectScrolledClipView(scrollView.contentView)
        try await Task.sleep(for: .milliseconds(120))
        try capture(settingsWindow, name: "settings-smart-break-themes.png")
      }
    }
    let retainedSettingsWindow = try require(settingsWindow, "retained settings window")
    retainedSettingsWindow.orderOut(nil)
    try await Task.sleep(for: .milliseconds(100))
    retainedSettingsWindow.makeKeyAndOrderFront(nil)
    try await Task.sleep(for: .milliseconds(100))
    try check(
      settingsWindow === retainedSettingsWindow && retainedSettingsWindow.isVisible,
      "hidden smart-break settings window reappears without recreation")
    settingsWindow?.close()
    report["simulatedTransitions"] = [
      "camera-in-use", "display-mirroring", "elapsed work", "manual deadlines",
    ]
    report["notRunRealScenarios"] = [
      "camera-in-use transition", "physical display mirroring",
      "external display hotplug/multiple screens",
      "system sleep/wake and lock", "Intel and macOS14 runtime",
      "real meeting application transition",
    ]
    report["realServicesOrLoginMutated"] = false
    report["defaultPreferencesUsed"] = false
  }

  private func verifyFullDurations(
    _ model: SmartBreakController, overlay: BreakOverlayCoordinator
  ) async throws {
    var durations: [[String: Any]] = []
    for minutes in [1, 3] {
      var settings = model.settings
      settings.enabled = false
      settings.breakDurationMinutes = minutes
      model.save(settings)
      model.setEnabled(true)
      let started = ProcessInfo.processInfo.systemUptime
      model.startBreakNow()
      let session = model.snapshot.sessionID
      try check(
        model.snapshot.phase == .breakActive && overlay.windowCount == 1,
        "real \(minutes)-minute break starts with one native window")
      let expected = TimeInterval(minutes * 60)
      while model.snapshot.phase == .breakActive
        && ProcessInfo.processInfo.systemUptime - started < expected + 15
      {
        try await Task.sleep(for: .milliseconds(200))
      }
      let elapsed = ProcessInfo.processInfo.systemUptime - started
      let completed = model.store.history.contains {
        $0.id == session && $0.outcome == .completed && $0.durationSeconds >= expected
      }
      try check(
        elapsed >= expected && elapsed < expected + 15 && overlay.windowCount == 0 && completed,
        "real \(minutes)-minute break completes and closes automatically")
      durations.append([
        "configuredSeconds": expected, "elapsedSeconds": elapsed,
        "windowCountAfterCompletion": overlay.windowCount, "completedHistory": completed,
        "signals": "injected; real monotonic clock, production timer and AppKit windows",
      ])
      model.setEnabled(false)
    }
    report["fullDurationRuns"] = durations
  }

  /// Exercise delegate teardown with the actual system monitor still registered.
  /// A real safety signal may prevent a break; report that state without overriding it.
  private func prepareTerminationProbe() throws {
    controller?.shutdown()
    let defaults = try require(UserDefaults(suiteName: suite), "termination defaults")
    let overlay = try require(presenter, "termination presenter")
    let store = SmartBreakPreferencesStore(preferences: defaults)
    var settings = store.values
    settings.enabled = true
    // Long automated duration runs can leave the host idle; this is test-suite configuration only.
    settings.pauseWhenIdle = false
    try store.save(settings)
    let model = SmartBreakController(store: store, presenter: overlay)
    controller = model
    model.start()
    model.startBreakNow()
    try check(model.activeObserverCount == 13, "real controller owns observers at App termination")
    report["terminationBefore"] = [
      "windowCount": overlay.windowCount,
      "observerCount": model.activeObserverCount,
      "hotKeyRegistered": model.isHotKeyRegistered,
      "phase": model.snapshot.phase.rawValue,
      "realSystemMonitor": true,
      "idleDetectionDisabledInTestOnly": true,
    ]
  }

  private func showSettings() throws {
    let model = try require(controller, "controller")
    let defaults = try require(UserDefaults(suiteName: suite), "defaults")
    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 800, height: 680),
      styleMask: [.titled, .closable], backing: .buffered, defer: false)
    window.title = "DevPilot Smart Break 验证 — 隔离配置"
    window.isReleasedWhenClosed = false
    window.contentView = NSHostingView(
      rootView: SettingsView(
        preferences: MaintenancePreferencesStore(preferences: defaults),
        login: LoginItemModel(controller: HarnessLogin()),
        portsPreferences: PortsPreferencesStore(preferences: defaults), initialPane: .smartBreak,
        smartBreak: model))
    window.center()
    window.makeKeyAndOrderFront(nil)
    NSApplication.shared.activate(ignoringOtherApps: true)
    settingsWindow = window
  }

  private func breakWindow() -> NSWindow? {
    NSApplication.shared.windows.first {
      $0.isVisible && $0.identifier?.rawValue.hasPrefix("devpilot.smartBreak.breakWindow") == true
    }
  }
  private func warningWindow() -> NSWindow? {
    NSApplication.shared.windows.first {
      $0.isVisible && $0.identifier?.rawValue.hasPrefix("devpilot.smartBreak.warningWindow") == true
    }
  }
  private func buttonCount(in view: NSView) -> Int {
    let current = view is NSButton ? 1 : 0
    return current + view.subviews.reduce(0) { $0 + buttonCount(in: $1) }
  }
  private func findScrollView(in view: NSView) -> NSScrollView? {
    if let scroll = view as? NSScrollView { return scroll }
    for sub in view.subviews {
      if let found = findScrollView(in: sub) { return found }
    }
    return nil
  }
  private func captureBreak(_ name: String) throws {
    try capture(require(breakWindow(), "break screenshot"), name: name)
  }
  private func capture(_ window: NSWindow, name: String) throws {
    let view = try require(window.contentView, "content view")
    view.layoutSubtreeIfNeeded()
    let bitmap = try require(view.bitmapImageRepForCachingDisplay(in: view.bounds), "bitmap")
    view.cacheDisplay(in: view.bounds, to: bitmap)
    let data = try require(bitmap.representation(using: .png, properties: [:]), "PNG")
    try data.write(to: output.appendingPathComponent(name))
  }
  private func check(_ value: Bool, _ name: String) throws {
    guard value else { throw HarnessFailure.failed(name) }
    assertions.append(name)
  }
  private func require<T>(_ value: T?, _ name: String) throws -> T {
    guard let value else { throw HarnessFailure.failed(name) }
    return value
  }
  private func writeReport() throws {
    try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
      .write(to: output.appendingPathComponent("result.json"))
  }
}
