import AppKit
import Combine
import DevPilotCore
import Foundation

@MainActor
protocol SmartBreakPresenting: AnyObject {
  /// Returns false if current display conditions prevent safe presentation.
  func render(
    snapshot: SmartBreakSnapshot, settings: SmartBreakSettings, actions: SmartBreakActions
  ) -> Bool
  func dismiss()
}

@MainActor
struct SmartBreakActions {
  let toggleShortcut: () -> Void
  let emergencyExit: () -> Void
  let quit: () -> Void
  let windowHandlesToggleShortcut: Bool

  init(
    toggleShortcut: @escaping () -> Void,
    emergencyExit: @escaping () -> Void,
    quit: @escaping () -> Void,
    windowHandlesToggleShortcut: Bool = false
  ) {
    self.toggleShortcut = toggleShortcut
    self.emergencyExit = emergencyExit
    self.quit = quit
    self.windowHandlesToggleShortcut = windowHandlesToggleShortcut
  }
}

/// One process-owned scheduler. Menu/window visibility never controls its lifetime.
@MainActor
final class SmartBreakController: ObservableObject {
  let store: SmartBreakPreferencesStore
  @Published private(set) var snapshot: SmartBreakSnapshot
  @Published private(set) var capabilityNotes: [String] = []
  @Published private(set) var errorMessage: String?
  @Published private(set) var hotKeyErrorMessage: String?
  @Published private(set) var isRecordingShortcut = false
  /// Latest sampled system signals (lock/session, sleep, fullscreen).
  ///
  /// This mirrors the controller's own `signals` sample so other surfaces can read the
  /// system state without creating a second `AVCaptureDevice` discovery session or a
  /// second `NSWorkspace` observer.
  @Published private(set) var latestSystemSignals = SmartPauseSnapshot()

  var settings: SmartBreakSettings { store.values }
  var isRunning: Bool { monitoring && !terminated }
  var isHotKeyRegistered: Bool { hotKey.isRegistered }
  var activeObserverCount: Int {
    (monitor as? SystemSmartBreakMonitor)?.activeObserverCount ?? 0
  }

  private let presenter: any SmartBreakPresenting
  private let monitor: any SmartBreakMonitoring
  private let hotKey: any SmartBreakHotKeyControlling
  private let monotonicNow: () -> TimeInterval
  private let wallNow: () -> Date
  private let automaticallyTicks: Bool
  private let quitApplication: () -> Void
  private var scheduler: BreakScheduler
  private var tickTask: Task<Void, Never>?
  private var refreshTask: Task<Void, Never>?
  private var storeSubscription: AnyCancellable?
  private var signals = SmartPauseSnapshot()
  private var lastSampleAt: TimeInterval?
  private var registeredShortcut: SmartBreakShortcut?
  private var monitoring = false
  private var started = false
  private var terminated = false
  private var generation = 0
  private var tickGeneration = 0
  private var processing = false
  private var presenting = false
  private var pendingRefresh = false

  init(
    store: SmartBreakPreferencesStore = .init(), presenter: any SmartBreakPresenting,
    monitor: (any SmartBreakMonitoring)? = nil,
    hotKey: any SmartBreakHotKeyControlling = CarbonSmartBreakHotKeyController(),
    monotonicNow: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
    wallNow: @escaping () -> Date = Date.init,
    automaticallyTicks: Bool = true,
    quitApplication: @escaping () -> Void = { NSApplication.shared.terminate(nil) }
  ) {
    self.store = store
    self.presenter = presenter
    self.monitor = monitor ?? SystemSmartBreakMonitor()
    self.hotKey = hotKey
    self.monotonicNow = monotonicNow
    self.wallNow = wallNow
    self.automaticallyTicks = automaticallyTicks
    self.quitApplication = quitApplication
    scheduler = BreakScheduler(settings: store.values)
    snapshot = scheduler.snapshot
    errorMessage = store.errorMessage
    storeSubscription = store.objectWillChange.sink { [weak self] in
      MainActor.assumeIsolated { self?.objectWillChange.send() }
    }
  }

  func start() {
    guard !started, !terminated else { return }
    started = true
    scheduler.configure(settings, now: monotonicNow())
    if store.requiresRecovery {
      _ = enforceStorageSafety()
      return
    }
    syncHotKey()
    if settings.enabled {
      restorePause()
      guard enforceStorageSafety() else { return }
      startMonitoring()
    } else {
      presenter.dismiss()
      snapshot = scheduler.snapshot
      errorMessage = store.errorMessage
    }
  }

  /// Synchronous teardown: no Task or later run-loop callback is required to remove windows.
  func shutdown() {
    guard !terminated else { return }
    terminated = true
    isRecordingShortcut = false
    unregisterHotKey()
    stopMonitoring()
    scheduler.shutdown(now: monotonicNow())
    snapshot = scheduler.snapshot
    flushHistory()
    storeSubscription?.cancel()
    storeSubscription = nil
  }

  func setShortcutRecording(_ recording: Bool) {
    guard !terminated, isRecordingShortcut != recording else { return }
    isRecordingShortcut = recording
    syncHotKey()
  }

  func toggleScreensaver() {
    guard started, !terminated, !store.requiresRecovery else { return }
    if snapshot.phase == .breakActive {
      if snapshot.sessionKind == .manualScreensaver {
        exitManualScreensaver()
      } else {
        endBreak(emergency: true)
      }
    } else {
      startManualScreensaver()
    }
  }

  func startManualScreensaver() {
    guard started, !terminated else { return }
    guard !store.requiresRecovery else {
      _ = enforceStorageSafety()
      return
    }
    let now = monotonicNow()
    scheduler.startManualScreensaver(now: now, wallDate: wallNow())
    ensureTicking()
    publishAndPresent(now: now)
  }

  func exitManualScreensaver() {
    guard started, !terminated else { return }
    guard !store.requiresRecovery else {
      _ = enforceStorageSafety()
      return
    }
    guard scheduler.snapshot.phase == .breakActive,
      scheduler.snapshot.sessionKind == .manualScreensaver
    else { return }
    let now = monotonicNow()
    scheduler.exitManualScreensaver(now: now, wallDate: wallNow())
    if !monitoring { stopTicking() }
    publishAndPresent(now: now)
  }

  func setEnabled(_ enabled: Bool) {
    guard !terminated else { return }
    var updated = settings
    updated.enabled = enabled
    if !enabled {
      // Safety is immediate even if persistence subsequently fails.
      stopSensorMonitoring()
      scheduler.configure(updated, now: monotonicNow())
      if !isManualScreensaverActive {
        stopTicking()
        presenter.dismiss()
      }
      snapshot = scheduler.snapshot
    }
    save(updated)
  }

  func save(_ updated: SmartBreakSettings) {
    guard !terminated else { return }
    let previous = settings
    do {
      try store.save(updated)
      errorMessage = nil
    } catch {
      errorMessage = store.errorMessage ?? "智能休息设置无法保存，原配置已保留。"
      if store.requiresRecovery || !settings.enabled {
        _ = enforceStorageSafety()
      } else {
        syncHotKey()
      }
      objectWillChange.send()
      return
    }
    let now = monotonicNow()
    scheduler.configure(settings, now: now)
    if previous.enabled != settings.enabled {
      store.savePause(nil)
    } else if previous.workIntervalMinutes != settings.workIntervalMinutes
      || previous.breakDurationMinutes != settings.breakDurationMinutes
    {
      // Changing durations resets work timing, but must not silently end an explicit meeting pause.
      restorePause()
    }
    if store.requiresRecovery {
      _ = enforceStorageSafety()
      flushHistory()
      return
    }
    syncHotKey()
    if !settings.enabled {
      stopSensorMonitoring()
      if started && isManualScreensaverActive {
        ensureTicking()
        publishAndPresent(now: now)
      } else {
        stopTicking()
        presenter.dismiss()
        snapshot = scheduler.snapshot
        flushHistory()
      }
    } else if started {
      if !monitoring {
        startMonitoring()
      } else if isManualScreensaverActive {
        ensureTicking()
        publishAndPresent(now: now)
      } else {
        processTick(forceSample: true)
      }
    } else {
      snapshot = scheduler.snapshot
    }
  }

  /// UI must explicitly confirm recovery before calling this operation.
  func resetSettings() {
    guard !terminated else { return }
    isRecordingShortcut = false
    if isManualScreensaverActive {
      scheduler.exitManualScreensaver(now: monotonicNow(), wallDate: wallNow())
    }
    stopMonitoring()
    do {
      try store.resetPreservingBackup()
      scheduler.configure(settings, now: monotonicNow())
      snapshot = scheduler.snapshot
      errorMessage = nil
    } catch {
      var disabled = settings
      disabled.enabled = false
      scheduler.configure(disabled, now: monotonicNow())
      snapshot = scheduler.snapshot
      errorMessage = store.errorMessage ?? "无法保存恢复备份，未覆盖原始智能休息配置。"
    }
    syncHotKey()
  }

  func pause(minutes: Int?, meeting: Bool = false) {
    guard started, !terminated, settings.enabled else { return }
    if let minutes, !(1...1440).contains(minutes) { return }
    let until = minutes.map { wallNow().addingTimeInterval(TimeInterval($0 * 60)) }
    applyPause(.init(until: until, meetingMode: meeting))
  }

  func pauseUntilTomorrow() {
    guard started, !terminated, settings.enabled else { return }
    let calendar = Calendar.current
    guard
      let until = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: wallNow()))
    else { return }
    applyPause(.init(until: until))
  }

  func resume() {
    guard started, !terminated, settings.enabled else { return }
    store.savePause(nil)
    guard enforceStorageSafety() else { return }
    scheduler.resume(now: monotonicNow())
    processTick(forceSample: true)
  }

  func snooze() {
    guard started, !terminated, settings.enabled else { return }
    scheduler.snooze(now: monotonicNow())
    processTick(forceSample: true)
  }

  func startBreakNow() {
    guard started, !terminated, settings.enabled, monitoring else { return }
    let now = monotonicNow()
    updateSignals(now: now)
    scheduler.requestBreak(now: now, wallDate: wallNow(), signals: signals)
    publishAndPresent(now: now)
  }

  func endBreak(emergency: Bool = false) {
    guard !terminated else { return }
    scheduler.finishEarly(now: monotonicNow(), wallDate: wallNow(), emergency: emergency)
    publishAndPresent(now: monotonicNow())
  }

  /// Also lets the isolated harness drive the real controller using an injected clock.
  func refresh() { processTick(forceSample: true) }

  private var isManualScreensaverActive: Bool {
    scheduler.snapshot.phase == .breakActive
      && scheduler.snapshot.sessionKind == .manualScreensaver
  }

  private var shouldTick: Bool {
    started && !terminated && !store.requiresRecovery && (monitoring || isManualScreensaverActive)
  }

  private func syncHotKey() {
    guard started, !terminated, !store.requiresRecovery else {
      unregisterHotKey()
      return
    }
    if settings.shortcutEnabled && !isRecordingShortcut {
      if hotKey.isRegistered && registeredShortcut == settings.shortcut {
        hotKeyErrorMessage = hotKey.registrationError
        return
      }
      let registered = hotKey.register(shortcut: settings.shortcut) { [weak self] in
        self?.toggleScreensaver()
      }
      registeredShortcut = registered ? settings.shortcut : nil
      hotKeyErrorMessage = hotKey.registrationError
    } else {
      unregisterHotKey()
    }
  }

  private func unregisterHotKey() {
    registeredShortcut = nil
    hotKey.unregister()
    hotKeyErrorMessage = nil
  }

  private func applyPause(_ pause: SmartBreakPause) {
    store.savePause(pause)
    guard enforceStorageSafety() else { return }
    scheduler.pause(pause, now: monotonicNow())
    if !isManualScreensaverActive { presenter.dismiss() }
    processTick(forceSample: true)
  }

  private func restorePause() {
    guard let pause = store.manualPause else { return }
    if let until = pause.until, until <= wallNow() {
      store.savePause(nil)
    } else {
      scheduler.pause(pause, now: monotonicNow())
    }
  }

  private func startMonitoring() {
    guard started, !terminated, !monitoring, settings.enabled, !store.requiresRecovery else {
      return
    }
    generation += 1
    let currentGeneration = generation
    monitoring = true
    lastSampleAt = nil
    monitor.start(settings: settings) { [weak self] event in
      guard let self, self.monitoring, !self.terminated, self.generation == currentGeneration else {
        return
      }
      self.handleMonitorEvent(event, generation: currentGeneration)
    }
    processTick(forceSample: true)
    ensureTicking()
  }

  private func ensureTicking() {
    guard automaticallyTicks, shouldTick, tickTask == nil else { return }
    tickGeneration += 1
    let currentTickGeneration = tickGeneration
    tickTask = Task { @MainActor [weak self] in
      while !Task.isCancelled {
        do { try await Task.sleep(for: .seconds(1)) } catch { return }
        guard let self, self.shouldTick, self.tickGeneration == currentTickGeneration,
          !Task.isCancelled
        else { return }
        self.processTick(forceSample: false)
      }
    }
  }

  private func stopTicking() {
    tickGeneration += 1
    tickTask?.cancel()
    tickTask = nil
  }

  private func stopSensorMonitoring() {
    generation += 1
    monitoring = false
    refreshTask?.cancel()
    refreshTask = nil
    monitor.stop()
    lastSampleAt = nil
    pendingRefresh = false
  }

  private func stopMonitoring() {
    stopSensorMonitoring()
    stopTicking()
    presenter.dismiss()
  }

  private func handleMonitorEvent(_ event: SmartBreakMonitorEvent, generation: Int) {
    switch event {
    case .safety:
      refreshTask?.cancel()
      refreshTask = nil
      if processing || presenting {
        pendingRefresh = true
        return
      }
      processTick(forceSample: true)
    case .refresh:
      guard refreshTask == nil else { return }
      refreshTask = Task { @MainActor [weak self] in
        do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
        guard let self, self.monitoring, !self.terminated, self.generation == generation,
          !Task.isCancelled
        else { return }
        self.refreshTask = nil
        if self.processing || self.presenting {
          self.pendingRefresh = true
          return
        }
        self.processTick(forceSample: true)
      }
    }
  }

  private func processTick(forceSample: Bool) {
    guard !terminated, !processing, !presenting else { return }
    guard !store.requiresRecovery else {
      _ = enforceStorageSafety()
      return
    }
    processing = true
    defer { processing = false }
    let now = monotonicNow()
    if isManualScreensaverActive {
      scheduler.tick(now: now, wallDate: wallNow(), signals: signals)
      if settings.enabled, let pause = store.manualPause, let until = pause.until,
        until <= wallNow()
      {
        store.savePause(nil)
        guard enforceStorageSafety() else { return }
      }
      publishAndPresent(now: now)
      return
    }
    guard monitoring, settings.enabled, enforceStorageSafety() else { return }
    // Timer delivery can be delayed by more than the normal one-second cadence.
    // Sample age is at least the unaccounted work delta, so include it when deciding
    // whether this tick could enter Warning/BreakActive. Revalidate before the
    // transition, while natural idle still suppresses work rather than an active rest.
    let sampleAge = max(0, now - (lastSampleAt ?? now))
    let nearPresentation =
      snapshot.phase == .warning
      || (snapshot.phase == .monitoring
        && snapshot.remainingWorkSeconds <= TimeInterval(settings.warningSeconds)
          + max(2, sampleAge))
    if forceSample || pendingRefresh || nearPresentation || lastSampleAt == nil
      || now - (lastSampleAt ?? now) >= 5
      || now < (lastSampleAt ?? now)
    {
      pendingRefresh = false
      updateSignals(now: now)
    }
    scheduler.tick(now: now, wallDate: wallNow(), signals: signals)
    if let pause = store.manualPause, let until = pause.until, until <= wallNow() {
      store.savePause(nil)
      guard enforceStorageSafety() else { return }
    }
    publishAndPresent(now: now)
  }

  private func updateSignals(now: TimeInterval) {
    signals = monitor.sample(settings: settings, now: now)
    // Equality-gated publication ignoring volatile timestamps (`observedAt`, `idleSeconds`) so
    // downstream observers (PetCompanionBridge, Settings) are not woken every 5 seconds when the
    // semantic system state is unchanged.
    if !Self.sameSemanticSystemSignals(latestSystemSignals, signals) {
      latestSystemSignals = signals
    }
    lastSampleAt = now
    let notes = monitor.capabilityNotes
    if capabilityNotes != notes { capabilityNotes = notes }
  }

  private static func sameSemanticSystemSignals(
    _ lhs: SmartPauseSnapshot,
    _ rhs: SmartPauseSnapshot
  ) -> Bool {
    lhs.cameraInUse == rhs.cameraInUse
      && lhs.displayMirroring == rhs.displayMirroring
      && lhs.externalDisplayConnected == rhs.externalDisplayConnected
      && lhs.fullScreen == rhs.fullScreen
      && lhs.frontmostBundleIdentifier == rhs.frontmostBundleIdentifier
      && lhs.runningBundleIdentifiers == rhs.runningBundleIdentifiers
      && lhs.systemSleeping == rhs.systemSleeping
      && lhs.sessionActive == rhs.sessionActive
      && lhs.presentationBlocked == rhs.presentationBlocked
  }

  private func publishAndPresent(now: TimeInterval) {
    guard !terminated, !presenting else { return }
    presenting = true
    defer { presenting = false }
    snapshot = scheduler.snapshot
    let actions = SmartBreakActions(
      toggleShortcut: { [weak self] in self?.toggleScreensaver() },
      emergencyExit: { [weak self] in self?.endBreak(emergency: true) },
      quit: { [weak self] in
        guard let self else { return }
        self.shutdown()
        self.quitApplication()
      },
      windowHandlesToggleShortcut: settings.shortcutEnabled && !isHotKeyRegistered)
    if !presenter.render(snapshot: snapshot, settings: settings, actions: actions) {
      presenter.dismiss()
      if snapshot.phase == .breakActive && snapshot.sessionKind == .manualScreensaver {
        scheduler.exitManualScreensaver(now: now, wallDate: wallNow())
        if !monitoring { stopTicking() }
        snapshot = scheduler.snapshot
        errorMessage = "当前显示器正在镜像或无可用屏幕，无法开启前台屏保。"
      } else {
        signals.presentationBlocked = true
        scheduler.tick(now: now, wallDate: wallNow(), signals: signals)
        snapshot = scheduler.snapshot
        errorMessage = "显示条件已变化，已停止休息界面，等待下一次安全检测。"
      }
    } else if errorMessage != nil && store.errorMessage == nil {
      errorMessage = nil
    }
    flushHistory()
  }

  private func flushHistory() {
    let entries = scheduler.drainHistory()
    guard !entries.isEmpty else { return }
    store.appendHistory(entries, now: wallNow())
    if !terminated && store.requiresRecovery {
      _ = enforceStorageSafety()
      return
    }
    if !terminated && settings.playCompletionSound
      && entries.contains(where: { $0.outcome == .completed })
    {
      NSSound(named: "Glass")?.play()
    }
  }

  /// A persistence conflict/corruption can invalidate the published settings during any action.
  /// Do not leave observers or windows alive until the next timer callback notices it.
  @discardableResult
  private func enforceStorageSafety() -> Bool {
    if store.requiresRecovery {
      isRecordingShortcut = false
      unregisterHotKey()
      if isManualScreensaverActive {
        scheduler.exitManualScreensaver(now: monotonicNow(), wallDate: wallNow())
      }
      stopMonitoring()
      var disabled = settings
      disabled.enabled = false
      scheduler.configure(disabled, now: monotonicNow())
      snapshot = scheduler.snapshot
      errorMessage = store.errorMessage
      return false
    }
    guard settings.enabled else {
      stopSensorMonitoring()
      if !isManualScreensaverActive {
        stopTicking()
        presenter.dismiss()
        var disabled = settings
        disabled.enabled = false
        scheduler.configure(disabled, now: monotonicNow())
        snapshot = scheduler.snapshot
      }
      if let storeError = store.errorMessage {
        errorMessage = storeError
      }
      return false
    }
    return true
  }
}
