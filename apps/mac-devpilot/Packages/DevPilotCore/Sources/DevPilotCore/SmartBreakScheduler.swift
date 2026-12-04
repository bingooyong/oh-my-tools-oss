import Foundation

/// A single serial state machine. It owns no timer, windows, services or persisted session.
/// Callers provide monotonic time and coarse fresh signals; wall time only expires pauses/history.
public struct BreakScheduler: Sendable {
  public private(set) var snapshot: SmartBreakSnapshot
  private var settings: SmartBreakSettings
  private var lastNow: TimeInterval?
  private var lastWallDate = Date(timeIntervalSinceReferenceDate: 0)
  private var activeElapsed: TimeInterval = 0
  private var frozenWorkRemaining: TimeInterval?
  private var frozenWorkElapsed: TimeInterval?
  private var generatedHistory: [SmartBreakHistoryEntry] = []
  private let maximumTickGap: TimeInterval = 15

  public init(settings: SmartBreakSettings = .init()) {
    let valid = (try? settings.validate()) != nil
    self.settings = valid ? settings : SmartBreakSettings()
    self.snapshot = SmartBreakSnapshot(
      phase: valid && settings.enabled ? .monitoring : .disabled,
      remainingWorkSeconds: Double(self.settings.workIntervalMinutes * 60))
  }

  public mutating func configure(_ updated: SmartBreakSettings, now: TimeInterval) {
    guard snapshot.phase != .terminated else { return }
    let next = (try? updated.validate()) != nil ? updated : SmartBreakSettings()
    if snapshot.phase == .breakActive && snapshot.sessionKind == .manualScreensaver {
      settings = next
      if !next.enabled { snapshot.pause = nil }
      return
    }
    let reset =
      settings.enabled != next.enabled
      || settings.workIntervalMinutes != next.workIntervalMinutes
      || settings.breakDurationMinutes != next.breakDurationMinutes
    settings = next
    if !next.enabled || reset {
      interrupt(outcome: .interrupted, endedAt: lastWallDate)
      snapshot = SmartBreakSnapshot(
        phase: next.enabled ? .monitoring : .disabled,
        remainingWorkSeconds: Double(next.workIntervalMinutes * 60))
      activeElapsed = 0
      frozenWorkRemaining = nil
      frozenWorkElapsed = nil
      lastNow = now.isFinite ? now : nil
    }
  }

  public mutating func startManualScreensaver(now: TimeInterval, wallDate: Date) {
    guard snapshot.phase != .terminated, now.isFinite, now >= 0,
      wallDate.timeIntervalSinceReferenceDate.isFinite
    else { return }
    if snapshot.phase == .breakActive && snapshot.sessionKind == .manualScreensaver { return }
    if snapshot.sessionID != nil {
      interrupt(outcome: .interrupted, endedAt: wallDate)
    }
    frozenWorkRemaining = snapshot.remainingWorkSeconds
    frozenWorkElapsed = snapshot.elapsedWorkSeconds
    snapshot.phase = .breakActive
    snapshot.sessionKind = .manualScreensaver
    snapshot.sessionID = UUID()
    snapshot.remainingBreakSeconds = 0
    snapshot.elapsedBreakSeconds = 0
    snapshot.reasons = []
    activeElapsed = 0
    lastNow = now
    lastWallDate = wallDate
  }

  public mutating func exitManualScreensaver(now: TimeInterval, wallDate: Date) {
    guard snapshot.phase == .breakActive, snapshot.sessionKind == .manualScreensaver else { return }
    if now.isFinite, let lastNow, now >= lastNow, now - lastNow <= maximumTickGap {
      activeElapsed += now - lastNow
    }
    let minimumRest = Double(settings.breakDurationMinutes * 60)
    if activeElapsed >= minimumRest {
      record(.completed, endedAt: wallDate)
      resetWork()
      snapshot.graceRemainingSeconds = 0
    } else {
      snapshot.remainingWorkSeconds =
        frozenWorkRemaining ?? Double(settings.workIntervalMinutes * 60)
      snapshot.elapsedWorkSeconds = frozenWorkElapsed ?? 0
      if settings.enabled && snapshot.remainingWorkSeconds <= Double(settings.warningSeconds) {
        snapshot.graceRemainingSeconds = Double(min(60, settings.resumeGraceSeconds))
      }
    }
    snapshot.sessionID = nil
    snapshot.sessionKind = nil
    snapshot.remainingBreakSeconds = 0
    snapshot.elapsedBreakSeconds = 0
    activeElapsed = 0
    frozenWorkRemaining = nil
    frozenWorkElapsed = nil
    lastNow = now.isFinite ? now : nil
    if wallDate.timeIntervalSinceReferenceDate.isFinite {
      lastWallDate = wallDate
    }
    if !settings.enabled {
      snapshot.phase = .disabled
      snapshot.pause = nil
      snapshot.graceRemainingSeconds = 0
    } else if let pause = snapshot.pause, pause.until == nil || pause.until! > wallDate {
      snapshot.phase = .paused
    } else {
      snapshot.pause = nil
      snapshot.phase = .monitoring
    }
  }

  public mutating func tick(now: TimeInterval, wallDate: Date, signals: SmartPauseSnapshot) {
    guard snapshot.phase != .terminated else { return }
    if snapshot.phase == .breakActive && snapshot.sessionKind == .manualScreensaver {
      guard now.isFinite, now >= 0, wallDate.timeIntervalSinceReferenceDate.isFinite else {
        lastNow = nil
        return
      }
      let rawDelta = lastNow.map { now - $0 } ?? 0
      let delta = (rawDelta < 0 || rawDelta > maximumTickGap) ? 0 : rawDelta
      lastNow = now
      lastWallDate = wallDate
      activeElapsed += delta
      snapshot.elapsedBreakSeconds = activeElapsed
      return
    }
    guard settings.enabled else { return }
    guard now.isFinite, now >= 0, wallDate.timeIntervalSinceReferenceDate.isFinite else {
      interrupt(outcome: .interrupted, endedAt: lastWallDate)
      snapshot.phase = .suppressed
      snapshot.reasons = [.activityUnavailable]
      lastNow = nil
      return
    }
    let previousNow = lastNow
    let rawDelta = previousNow.map { now - $0 } ?? 0
    let discontinuity = rawDelta < 0 || rawDelta > maximumTickGap
    var delta = discontinuity ? 0 : rawDelta
    lastNow = now
    lastWallDate = wallDate

    // Manual pause remains dominant, but natural rest still resets the next work period.
    let reasons = SmartPauseEngine.reasons(settings: settings, signals: signals, now: now)
      .filter { $0 != .idle || snapshot.phase != .breakActive }
    if reasons.contains(.idle) { resetWork() }
    if let pause = snapshot.pause {
      if pause.until == nil || pause.until! > wallDate {
        interrupt(outcome: .interrupted, endedAt: wallDate)
        snapshot.phase = .paused
        snapshot.reasons = []
        return
      }
      snapshot.pause = nil
      snapshot.phase = .monitoring
      snapshot.graceRemainingSeconds = Double(settings.resumeGraceSeconds)
      delta = 0
    }

    if !reasons.isEmpty {
      interrupt(outcome: .interrupted, endedAt: wallDate)
      snapshot.phase = .suppressed
      snapshot.reasons = reasons
      return
    }
    if snapshot.phase == .suppressed || discontinuity {
      interrupt(outcome: .interrupted, endedAt: wallDate)
      snapshot.phase = .monitoring
      snapshot.graceRemainingSeconds = Double(settings.resumeGraceSeconds)
      delta = 0
    }
    snapshot.reasons = []
    if snapshot.graceRemainingSeconds > 0 {
      snapshot.graceRemainingSeconds = max(0, snapshot.graceRemainingSeconds - delta)
      snapshot.phase = .monitoring
      return
    }
    if snapshot.phase == .breakActive {
      let consumed = min(delta, snapshot.remainingBreakSeconds)
      activeElapsed += consumed
      snapshot.elapsedBreakSeconds = activeElapsed
      snapshot.remainingBreakSeconds = max(0, snapshot.remainingBreakSeconds - consumed)
      if snapshot.remainingBreakSeconds <= 0 {
        record(.completed, endedAt: wallDate)
        snapshot.sessionID = nil
        snapshot.sessionKind = nil
        snapshot.elapsedBreakSeconds = 0
        activeElapsed = 0
        resetWork()
        snapshot.phase = .completed
      }
      return
    }
    if snapshot.phase == .completed {
      snapshot.phase = .monitoring
      // Completion is observable for one tick; no compensating work delta is charged.
      return
    }
    let consumed = min(delta, snapshot.remainingWorkSeconds)
    snapshot.remainingWorkSeconds = max(0, snapshot.remainingWorkSeconds - consumed)
    snapshot.elapsedWorkSeconds += consumed
    if snapshot.remainingWorkSeconds <= 0 {
      beginBreak()
    } else if settings.warningSeconds > 0
      && snapshot.remainingWorkSeconds <= Double(settings.warningSeconds)
    {
      snapshot.phase = .warning
    } else {
      snapshot.phase = .monitoring
    }
  }

  public mutating func pause(_ pause: SmartBreakPause, now: TimeInterval) {
    guard operational, pause.until?.timeIntervalSinceReferenceDate.isFinite != false else { return }
    if snapshot.phase == .breakActive && snapshot.sessionKind == .manualScreensaver {
      snapshot.pause = pause
      return
    }
    interrupt(outcome: .interrupted, endedAt: lastWallDate)
    snapshot.pause = pause
    snapshot.phase = .paused
    snapshot.reasons = []
    snapshot.graceRemainingSeconds = 0
    lastNow = now.isFinite ? now : nil
  }

  public mutating func resume(now: TimeInterval) {
    guard operational, snapshot.pause != nil else { return }
    if snapshot.phase == .breakActive && snapshot.sessionKind == .manualScreensaver {
      snapshot.pause = nil
      return
    }
    snapshot.pause = nil
    snapshot.phase = .monitoring
    snapshot.reasons = []
    snapshot.graceRemainingSeconds = Double(settings.resumeGraceSeconds)
    lastNow = now.isFinite ? now : nil
  }

  public mutating func snooze(now: TimeInterval, seconds: TimeInterval = 300) {
    guard operational, snapshot.pause == nil, snapshot.phase != .suppressed,
      snapshot.sessionKind != .manualScreensaver,
      seconds.isFinite, (1...14_400).contains(seconds)
    else { return }
    if snapshot.sessionID != nil { record(.snoozed, endedAt: lastWallDate) }
    snapshot.sessionID = nil
    snapshot.sessionKind = nil
    snapshot.remainingBreakSeconds = 0
    snapshot.elapsedBreakSeconds = 0
    activeElapsed = 0
    snapshot.remainingWorkSeconds = seconds
    snapshot.elapsedWorkSeconds = 0
    snapshot.phase = .monitoring
    lastNow = now.isFinite ? now : nil
  }

  public mutating func requestBreak(
    now: TimeInterval, wallDate: Date, signals: SmartPauseSnapshot
  ) {
    guard operational else { return }
    tick(now: now, wallDate: wallDate, signals: signals)
    guard snapshot.pause == nil, snapshot.graceRemainingSeconds <= 0,
      snapshot.reasons.isEmpty, snapshot.phase == .monitoring || snapshot.phase == .warning
    else { return }
    beginBreak()
  }

  public mutating func finishEarly(
    now: TimeInterval, wallDate: Date, emergency: Bool = false
  ) {
    guard operational, snapshot.phase == .breakActive,
      snapshot.sessionKind != .manualScreensaver,
      emergency || settings.allowEarlyFinish
    else { return }
    if now.isFinite, let lastNow, now >= lastNow, now - lastNow <= maximumTickGap {
      activeElapsed += min(now - lastNow, snapshot.remainingBreakSeconds)
    }
    record(emergency ? .emergencyExit : .earlyFinish, endedAt: wallDate)
    snapshot.sessionID = nil
    snapshot.sessionKind = nil
    snapshot.remainingBreakSeconds = 0
    snapshot.elapsedBreakSeconds = 0
    activeElapsed = 0
    resetWork()
    snapshot.phase = .monitoring
    snapshot.graceRemainingSeconds = Double(settings.resumeGraceSeconds)
    lastNow = now.isFinite ? now : nil
  }

  public mutating func shutdown(now: TimeInterval) {
    guard snapshot.phase != .terminated else { return }
    interrupt(outcome: .interrupted, endedAt: lastWallDate)
    snapshot.phase = .terminated
    snapshot.pause = nil
    snapshot.reasons = []
    snapshot.graceRemainingSeconds = 0
    frozenWorkRemaining = nil
    frozenWorkElapsed = nil
    lastNow = nil
  }

  public mutating func drainHistory() -> [SmartBreakHistoryEntry] {
    let result = generatedHistory
    generatedHistory.removeAll(keepingCapacity: true)
    return result
  }

  private var operational: Bool { settings.enabled && snapshot.phase != .terminated }

  private mutating func beginBreak() {
    guard snapshot.sessionID == nil else { return }
    snapshot.phase = .breakActive
    snapshot.sessionKind = .scheduled
    snapshot.sessionID = UUID()
    snapshot.remainingBreakSeconds = Double(settings.breakDurationMinutes * 60)
    snapshot.elapsedBreakSeconds = 0
    activeElapsed = 0
  }

  private mutating func interrupt(outcome: SmartBreakOutcome, endedAt: Date) {
    guard snapshot.sessionID != nil else { return }
    record(outcome, endedAt: endedAt)
    snapshot.sessionID = nil
    snapshot.sessionKind = nil
    snapshot.remainingBreakSeconds = 0
    snapshot.elapsedBreakSeconds = 0
    activeElapsed = 0
    resetWork()
  }

  private mutating func resetWork() {
    snapshot.remainingWorkSeconds = Double(settings.workIntervalMinutes * 60)
    snapshot.elapsedWorkSeconds = 0
  }

  private mutating func record(_ outcome: SmartBreakOutcome, endedAt: Date) {
    guard let id = snapshot.sessionID, endedAt.timeIntervalSinceReferenceDate.isFinite else {
      return
    }
    generatedHistory.append(
      .init(
        id: id, endedAt: endedAt, durationSeconds: min(600, max(0, activeElapsed)), outcome: outcome
      ))
    if generatedHistory.count > 200 { generatedHistory.removeFirst(generatedHistory.count - 200) }
  }
}
