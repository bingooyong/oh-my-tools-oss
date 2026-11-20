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
  let finish: () -> Void
  let emergencyExit: () -> Void
  let snooze: () -> Void
  let pause: () -> Void
  let disable: () -> Void
  let quit: () -> Void
}

/// One process-owned scheduler. Menu/window visibility never controls its lifetime.
@MainActor
final class SmartBreakController: ObservableObject {
  let store: SmartBreakPreferencesStore
  @Published private(set) var snapshot: SmartBreakSnapshot
  @Published private(set) var capabilityNotes: [String] = []
  @Published private(set) var errorMessage: String?

  var settings: SmartBreakSettings { store.values }
  var isRunning: Bool { monitoring && !terminated }
  var activeObserverCount: Int {
    (monitor as? SystemSmartBreakMonitor)?.activeObserverCount ?? 0
  }

  private let presenter: any SmartBreakPresenting
  private let monitor: any SmartBreakMonitoring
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
  private var monitoring = false
  private var started = false
  private var terminated = false
  private var generation = 0
  private var processing = false
  private var presenting = false
  private var pendingRefresh = false

  init(
    store: SmartBreakPreferencesStore = .init(), presenter: any SmartBreakPresenting,
    monitor: (any SmartBreakMonitoring)? = nil,
    monotonicNow: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
    wallNow: @escaping () -> Date = Date.init,
    automaticallyTicks: Bool = true,
    quitApplication: @escaping () -> Void = { NSApplication.shared.terminate(nil) }
  ) {
    self.store = store
    self.presenter = presenter
    self.monitor = monitor ?? SystemSmartBreakMonitor()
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
    if settings.enabled && !store.requiresRecovery {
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
    stopMonitoring()
    scheduler.shutdown(now: monotonicNow())
    snapshot = scheduler.snapshot
    flushHistory()
    storeSubscription?.cancel()
    storeSubscription = nil
  }

  func setEnabled(_ enabled: Bool) {
    guard !terminated else { return }
    var updated = settings
    updated.enabled = enabled
    if !enabled {
      // Safety is immediate even if persistence subsequently fails.
      stopMonitoring()
      scheduler.configure(updated, now: monotonicNow())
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
      if store.requiresRecovery || !settings.enabled { enforceStorageSafety() }
      objectWillChange.send()
      return
    }
    scheduler.configure(settings, now: monotonicNow())
    if previous.enabled != settings.enabled {
      store.savePause(nil)
    } else if previous.workIntervalMinutes != settings.workIntervalMinutes
      || previous.breakDurationMinutes != settings.breakDurationMinutes
    {
      // Changing durations resets work timing, but must not silently end an explicit meeting pause.
      restorePause()
    }
    if !settings.enabled || store.requiresRecovery {
      enforceStorageSafety()
      flushHistory()
    } else if started {
      if !monitoring { startMonitoring() } else { processTick(forceSample: true) }
    } else {
      snapshot = scheduler.snapshot
    }
  }

  /// UI must explicitly confirm recovery before calling this operation.
  func resetSettings() {
    guard !terminated else { return }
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

  private func applyPause(_ pause: SmartBreakPause) {
    store.savePause(pause)
    guard enforceStorageSafety() else { return }
    scheduler.pause(pause, now: monotonicNow())
    presenter.dismiss()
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
    guard automaticallyTicks else { return }
    tickTask = Task { @MainActor [weak self] in
      while !Task.isCancelled {
        do { try await Task.sleep(for: .seconds(1)) } catch { return }
        guard let self, self.monitoring, !self.terminated,
          self.generation == currentGeneration, !Task.isCancelled
        else { return }
        self.processTick(forceSample: false)
      }
    }
  }

  private func stopMonitoring() {
    generation += 1
    monitoring = false
    tickTask?.cancel()
    tickTask = nil
    refreshTask?.cancel()
    refreshTask = nil
    monitor.stop()
    lastSampleAt = nil
    pendingRefresh = false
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
    guard monitoring, !terminated, !processing, !presenting else { return }
    guard enforceStorageSafety() else { return }
    processing = true
    defer { processing = false }
    let now = monotonicNow()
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
    lastSampleAt = now
    capabilityNotes = monitor.capabilityNotes
  }

  private func publishAndPresent(now: TimeInterval) {
    guard !terminated, !presenting else { return }
    presenting = true
    defer { presenting = false }
    snapshot = scheduler.snapshot
    let actions = SmartBreakActions(
      finish: { [weak self] in self?.endBreak() },
      emergencyExit: { [weak self] in self?.endBreak(emergency: true) },
      snooze: { [weak self] in self?.snooze() },
      pause: { [weak self] in self?.pause(minutes: 15) },
      disable: { [weak self] in self?.setEnabled(false) },
      quit: { [weak self] in
        guard let self else { return }
        self.shutdown()
        self.quitApplication()
      })
    if !presenter.render(snapshot: snapshot, settings: settings, actions: actions) {
      presenter.dismiss()
      signals.presentationBlocked = true
      scheduler.tick(now: now, wallDate: wallNow(), signals: signals)
      snapshot = scheduler.snapshot
      errorMessage = "显示条件已变化，已停止休息界面，等待下一次安全检测。"
    } else if errorMessage != nil && store.errorMessage == nil {
      errorMessage = nil
    }
    flushHistory()
  }

  private func flushHistory() {
    let entries = scheduler.drainHistory()
    guard !entries.isEmpty else { return }
    store.appendHistory(entries, now: wallNow())
    if !terminated && !enforceStorageSafety() { return }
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
    guard !store.requiresRecovery, settings.enabled else {
      stopMonitoring()
      var disabled = settings
      disabled.enabled = false
      scheduler.configure(disabled, now: monotonicNow())
      snapshot = scheduler.snapshot
      errorMessage = store.errorMessage
      return false
    }
    return true
  }
}
