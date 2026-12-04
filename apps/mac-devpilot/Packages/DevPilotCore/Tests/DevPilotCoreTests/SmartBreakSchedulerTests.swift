import Foundation
import Testing

@testable import DevPilotCore

@Suite("SmartBreak deterministic scheduling")
struct SmartBreakSchedulerTests {
  private let date = Date(timeIntervalSince1970: 1_800_000_000)

  private func enabledSettings() -> SmartBreakSettings {
    var value = SmartBreakSettings()
    value.enabled = true
    value.workIntervalMinutes = 15
    return value
  }

  private func clear(_ time: TimeInterval) -> SmartPauseSnapshot {
    var signal = SmartPauseSnapshot()
    signal.observedAt = time
    signal.cameraInUse = false
    signal.displayMirroring = false
    signal.externalDisplayConnected = false
    signal.fullScreen = false
    signal.frontmostBundleIdentifier = "com.example.editor"
    signal.idleSeconds = 0
    return signal
  }

  private func tick(_ scheduler: inout BreakScheduler, at time: TimeInterval) {
    scheduler.tick(now: time, wallDate: date.addingTimeInterval(time), signals: clear(time))
  }

  private func advance(_ scheduler: inout BreakScheduler, from: Int, through: Int) {
    guard from <= through else { return }
    for second in from...through { tick(&scheduler, at: Double(second)) }
  }

  @Test func sb001DefaultDisabledAndActionsCannotCreateSession() {
    var scheduler = BreakScheduler()
    tick(&scheduler, at: 0)
    scheduler.requestBreak(now: 1, wallDate: date, signals: clear(1))
    scheduler.pause(.init(until: nil), now: 2)
    scheduler.resume(now: 3)
    scheduler.snooze(now: 4)
    #expect(scheduler.snapshot.phase == .disabled)
    #expect(scheduler.snapshot.sessionID == nil)
  }

  @Test func sb002003WarningAndOneBreakAfterActualWork() {
    var scheduler = BreakScheduler(settings: enabledSettings())
    advance(&scheduler, from: 0, through: 889)
    #expect(scheduler.snapshot.phase == .monitoring)
    tick(&scheduler, at: 890)
    #expect(scheduler.snapshot.phase == .warning)
    #expect(scheduler.snapshot.remainingWorkSeconds == 10)
    advance(&scheduler, from: 891, through: 900)
    #expect(scheduler.snapshot.phase == .breakActive)
    #expect(scheduler.snapshot.sessionKind == .scheduled)
    #expect(scheduler.snapshot.statusText == "正在休息")
    #expect(scheduler.snapshot.remainingBreakSeconds == 180)
    #expect(scheduler.snapshot.elapsedBreakSeconds == 0)
    let id = scheduler.snapshot.sessionID
    scheduler.requestBreak(now: 900, wallDate: date, signals: clear(900))
    tick(&scheduler, at: 901)
    #expect(scheduler.snapshot.sessionID == id)
    #expect(scheduler.snapshot.elapsedBreakSeconds == 1)
    #expect(scheduler.snapshot.remainingBreakSeconds == 179)
  }

  @Test(arguments: [1, 3, 5, 10])
  func sb004005BreakDurationsAndSingleCompletion(minutes: Int) {
    var settings = enabledSettings()
    settings.breakDurationMinutes = minutes
    var scheduler = BreakScheduler(settings: settings)
    scheduler.requestBreak(now: 0, wallDate: date, signals: clear(0))
    advance(&scheduler, from: 1, through: minutes * 60 - 1)
    #expect(scheduler.snapshot.phase == .breakActive)
    #expect(scheduler.snapshot.remainingBreakSeconds == 1)
    tick(&scheduler, at: Double(minutes * 60))
    #expect(scheduler.snapshot.phase == .completed)
    #expect(scheduler.snapshot.sessionID == nil)
    let records = scheduler.drainHistory()
    #expect(records.count == 1)
    #expect(records.first?.outcome == .completed)
    #expect(records.first?.durationSeconds == Double(minutes * 60))
    #expect(scheduler.drainHistory().isEmpty)
    tick(&scheduler, at: Double(minutes * 60 + 1))
    #expect(scheduler.snapshot.phase == .monitoring)
    #expect(scheduler.snapshot.remainingWorkSeconds == 900)
  }

  @Test func naturalIdleDoesNotInterruptActiveThreeMinuteRest() {
    var settings = enabledSettings()
    settings.breakDurationMinutes = 3
    var scheduler = BreakScheduler(settings: settings)
    scheduler.requestBreak(now: 0, wallDate: date, signals: clear(0))
    for second in 1...180 {
      var signal = clear(Double(second))
      signal.idleSeconds = Double(second)
      scheduler.tick(
        now: Double(second), wallDate: date.addingTimeInterval(Double(second)), signals: signal)
    }
    #expect(scheduler.snapshot.phase == .completed)
    #expect(scheduler.drainHistory().first?.outcome == .completed)
  }

  @Test func sb006DisableImmediatelyDropsActiveSessionAndReenableStartsFresh() {
    var settings = enabledSettings()
    var scheduler = BreakScheduler(settings: settings)
    scheduler.requestBreak(now: 0, wallDate: date, signals: clear(0))
    tick(&scheduler, at: 1)
    settings.enabled = false
    scheduler.configure(settings, now: 1)
    #expect(scheduler.snapshot.phase == .disabled)
    #expect(scheduler.snapshot.sessionID == nil)
    tick(&scheduler, at: 500)
    #expect(scheduler.snapshot.phase == .disabled)
    settings.enabled = true
    scheduler.configure(settings, now: 501)
    tick(&scheduler, at: 501)
    #expect(scheduler.snapshot.phase == .monitoring)
    #expect(scheduler.snapshot.remainingWorkSeconds == 900)
  }

  @Test func sb007013ManualMeetingFreezesRemainingAndAutoExpiresWithGrace() {
    var scheduler = BreakScheduler(settings: enabledSettings())
    advance(&scheduler, from: 0, through: 100)
    scheduler.pause(.init(until: date.addingTimeInterval(120), meetingMode: true), now: 100)
    advance(&scheduler, from: 101, through: 119)
    #expect(scheduler.snapshot.phase == .paused)
    #expect(scheduler.snapshot.pause?.meetingMode == true)
    #expect(scheduler.snapshot.remainingWorkSeconds == 800)
    tick(&scheduler, at: 120)
    #expect(scheduler.snapshot.phase == .monitoring)
    #expect(scheduler.snapshot.graceRemainingSeconds == 120)
    advance(&scheduler, from: 121, through: 240)
    #expect(scheduler.snapshot.remainingWorkSeconds == 800)
    tick(&scheduler, at: 241)
    #expect(scheduler.snapshot.remainingWorkSeconds == 799)
  }

  @Test func indefinitePauseRequiresExplicitResume() {
    var scheduler = BreakScheduler(settings: enabledSettings())
    tick(&scheduler, at: 0)
    scheduler.pause(.init(until: nil), now: 0)
    tick(&scheduler, at: 100_000)
    #expect(scheduler.snapshot.phase == .paused)
    scheduler.resume(now: 100_000)
    #expect(scheduler.snapshot.graceRemainingSeconds == 120)
    #expect(scheduler.snapshot.pause == nil)
  }

  @Test func sb008012MeetingEndsWithoutImmediateBreakOrLostRemaining() {
    var scheduler = BreakScheduler(settings: enabledSettings())
    advance(&scheduler, from: 0, through: 899)
    var signal = clear(900)
    signal.frontmostBundleIdentifier = "us.zoom.xos"
    scheduler.tick(now: 900, wallDate: date, signals: signal)
    #expect(scheduler.snapshot.phase == .suppressed)
    #expect(scheduler.snapshot.remainingWorkSeconds == 1)
    tick(&scheduler, at: 901)
    #expect(scheduler.snapshot.phase == .monitoring)
    #expect(scheduler.snapshot.graceRemainingSeconds == 120)
    advance(&scheduler, from: 902, through: 1021)
    #expect(scheduler.snapshot.phase == .monitoring)
    tick(&scheduler, at: 1022)
    #expect(scheduler.snapshot.phase == .breakActive)
  }

  @Test func suppressionDuringBreakClosesItAndResetsCycle() {
    var scheduler = BreakScheduler(settings: enabledSettings())
    scheduler.requestBreak(now: 0, wallDate: date, signals: clear(0))
    var signal = clear(1)
    signal.cameraInUse = true
    scheduler.tick(now: 1, wallDate: date, signals: signal)
    #expect(scheduler.snapshot.phase == .suppressed)
    #expect(scheduler.snapshot.sessionID == nil)
    #expect(scheduler.snapshot.remainingWorkSeconds == 900)
    #expect(scheduler.drainHistory().first?.outcome == .interrupted)
    tick(&scheduler, at: 2)
    #expect(scheduler.snapshot.graceRemainingSeconds == 120)
  }

  @Test func sb014015SleepAndUnobservedSuspensionNeverAccumulateWork() {
    var scheduler = BreakScheduler(settings: enabledSettings())
    advance(&scheduler, from: 0, through: 20)
    var signal = clear(21)
    signal.systemSleeping = true
    scheduler.tick(now: 21, wallDate: date, signals: signal)
    #expect(scheduler.snapshot.phase == .suppressed)
    tick(&scheduler, at: 10_000)
    #expect(scheduler.snapshot.remainingWorkSeconds == 880)
    #expect(scheduler.snapshot.graceRemainingSeconds == 120)
    #expect(scheduler.snapshot.sessionID == nil)
    tick(&scheduler, at: 20_000)
    #expect(scheduler.snapshot.remainingWorkSeconds == 880)
    #expect(scheduler.snapshot.graceRemainingSeconds == 120)
  }

  @Test func idleNaturalRestResetsWorkButRetainsManualPause() {
    var scheduler = BreakScheduler(settings: enabledSettings())
    advance(&scheduler, from: 0, through: 200)
    var signal = clear(201)
    signal.idleSeconds = 180
    scheduler.tick(now: 201, wallDate: date, signals: signal)
    #expect(scheduler.snapshot.phase == .suppressed)
    #expect(scheduler.snapshot.remainingWorkSeconds == 900)
    tick(&scheduler, at: 202)
    #expect(scheduler.snapshot.graceRemainingSeconds == 120)
    scheduler.pause(.init(until: nil), now: 202)
    signal.observedAt = 203
    scheduler.tick(now: 203, wallDate: date, signals: signal)
    #expect(scheduler.snapshot.phase == .paused)
  }

  @Test func sb016017TerminationAbsorbsEveryCallbackAndRestartIsFresh() {
    var settings = enabledSettings()
    var scheduler = BreakScheduler(settings: settings)
    scheduler.requestBreak(now: 0, wallDate: date, signals: clear(0))
    scheduler.shutdown(now: 1)
    scheduler.configure(settings, now: 2)
    scheduler.requestBreak(now: 3, wallDate: date, signals: clear(3))
    scheduler.pause(.init(until: nil), now: 4)
    scheduler.resume(now: 5)
    scheduler.snooze(now: 6)
    scheduler.finishEarly(now: 7, wallDate: date, emergency: true)
    tick(&scheduler, at: 8)
    settings.enabled = false
    scheduler.configure(settings, now: 9)
    #expect(scheduler.snapshot.phase == .terminated)
    #expect(scheduler.snapshot.sessionID == nil)
    let restarted = BreakScheduler(settings: enabledSettings())
    #expect(restarted.snapshot.phase == .monitoring)
    #expect(restarted.snapshot.remainingWorkSeconds == 900)
    #expect(restarted.snapshot.sessionID == nil)
  }

  @Test func earlyFinishPolicyNeverRemovesEmergencyEscape() {
    var settings = enabledSettings()
    settings.allowEarlyFinish = false
    var scheduler = BreakScheduler(settings: settings)
    scheduler.requestBreak(now: 0, wallDate: date, signals: clear(0))
    scheduler.finishEarly(now: 1, wallDate: date)
    #expect(scheduler.snapshot.phase == .breakActive)
    scheduler.finishEarly(now: 2, wallDate: date, emergency: true)
    #expect(scheduler.snapshot.phase == .monitoring)
    #expect(scheduler.snapshot.sessionID == nil)
    #expect(scheduler.drainHistory().first?.outcome == .emergencyExit)
  }

  @Test func snoozeReplacesDueTimeWithoutPendingQueue() {
    var scheduler = BreakScheduler(settings: enabledSettings())
    scheduler.requestBreak(now: 0, wallDate: date, signals: clear(0))
    scheduler.snooze(now: 1)
    scheduler.snooze(now: 1)
    #expect(scheduler.snapshot.remainingWorkSeconds == 300)
    #expect(scheduler.snapshot.sessionID == nil)
    #expect(scheduler.drainHistory().count == 1)
    advance(&scheduler, from: 2, through: 301)
    #expect(scheduler.snapshot.phase == .breakActive)
  }

  @Test func invalidClockAndStaleSignalsCannotTriggerBreak() {
    var scheduler = BreakScheduler(settings: enabledSettings())
    scheduler.requestBreak(now: .nan, wallDate: date, signals: clear(0))
    #expect(scheduler.snapshot.sessionID == nil)
    #expect(scheduler.snapshot.phase == .suppressed)
    scheduler.requestBreak(now: 100, wallDate: date, signals: clear(0))
    #expect(scheduler.snapshot.phase == .suppressed)
    scheduler.requestBreak(now: 101, wallDate: date, signals: clear(101))
    #expect(scheduler.snapshot.sessionID == nil)
    #expect(scheduler.snapshot.graceRemainingSeconds == 120)
  }

  @Test func sb020RapidSwitchesKeepOneSessionAndHistoryExactlyOnce() {
    var settings = enabledSettings()
    var scheduler = BreakScheduler(settings: settings)
    for second in 0..<100 {
      let time = Double(second)
      scheduler.requestBreak(now: time, wallDate: date, signals: clear(time))
      scheduler.requestBreak(now: time, wallDate: date, signals: clear(time))
      scheduler.pause(.init(until: nil), now: time)
      scheduler.resume(now: time)
      settings.enabled = false
      scheduler.configure(settings, now: time)
      settings.enabled = true
      scheduler.configure(settings, now: time)
      #expect(scheduler.snapshot.sessionID == nil)
      #expect(scheduler.snapshot.remainingWorkSeconds == 900)
    }
    let history = scheduler.drainHistory()
    #expect(history.count == 100)
    #expect(Set(history.map(\.id)).count == history.count)
  }

  @Test func invalidConfigurationFailsClosedAndTimingEditsReset() {
    var scheduler = BreakScheduler(settings: enabledSettings())
    advance(&scheduler, from: 0, through: 10)
    var settings = enabledSettings()
    settings.workIntervalMinutes = 30
    scheduler.configure(settings, now: 10)
    #expect(scheduler.snapshot.remainingWorkSeconds == 1800)
    settings.breakDurationMinutes = -1
    scheduler.configure(settings, now: 11)
    #expect(scheduler.snapshot.phase == .disabled)
  }

  @Test func manualScreensaverWhileDisabledTracksElapsedAndRestoresDisabledPhase() {
    var scheduler = BreakScheduler()
    #expect(scheduler.snapshot.phase == .disabled)

    scheduler.startManualScreensaver(now: 10, wallDate: date.addingTimeInterval(10))
    #expect(scheduler.snapshot.phase == .breakActive)
    #expect(scheduler.snapshot.sessionKind == .manualScreensaver)
    #expect(scheduler.snapshot.statusText == "前台屏保中")
    #expect(scheduler.snapshot.remainingBreakSeconds == 0)
    #expect(scheduler.snapshot.elapsedBreakSeconds == 0)
    let firstID = scheduler.snapshot.sessionID
    #expect(firstID != nil)

    tick(&scheduler, at: 11)
    #expect(scheduler.snapshot.elapsedBreakSeconds == 1)

    // Re-entering while already in manual screensaver is a no-op.
    scheduler.startManualScreensaver(now: 11, wallDate: date.addingTimeInterval(11))
    #expect(scheduler.snapshot.sessionID == firstID)
    #expect(scheduler.snapshot.elapsedBreakSeconds == 1)

    advance(&scheduler, from: 12, through: 60)
    #expect(scheduler.snapshot.elapsedBreakSeconds == 50)

    // Exit before minimum break duration (180s): returns to disabled without history.
    scheduler.exitManualScreensaver(now: 60.5, wallDate: date.addingTimeInterval(60.5))
    #expect(scheduler.snapshot.phase == .disabled)
    #expect(scheduler.snapshot.sessionID == nil)
    #expect(scheduler.snapshot.sessionKind == nil)
    #expect(scheduler.snapshot.elapsedBreakSeconds == 0)
    #expect(scheduler.drainHistory().isEmpty)

    // Start again while disabled and stay >= breakDurationMinutes * 60 (180s).
    scheduler.startManualScreensaver(now: 100, wallDate: date.addingTimeInterval(100))
    advance(&scheduler, from: 101, through: 280)
    #expect(scheduler.snapshot.elapsedBreakSeconds == 180)
    scheduler.exitManualScreensaver(now: 280, wallDate: date.addingTimeInterval(280))
    #expect(scheduler.snapshot.phase == .disabled)
    #expect(scheduler.snapshot.sessionID == nil)
    #expect(scheduler.snapshot.sessionKind == nil)
    let history = scheduler.drainHistory()
    #expect(history.count == 1)
    #expect(history.first?.outcome == .completed)
    #expect(history.first?.durationSeconds == 180)
  }

  @Test func manualScreensaverIsImmuneToAutoCompleteSuppressionActionsAndConfigure() {
    var settings = enabledSettings()
    settings.allowEarlyFinish = true
    var scheduler = BreakScheduler(settings: settings)
    advance(&scheduler, from: 0, through: 50)
    #expect(scheduler.snapshot.remainingWorkSeconds == 850)

    scheduler.startManualScreensaver(now: 50, wallDate: date.addingTimeInterval(50))
    let sessionID = scheduler.snapshot.sessionID
    #expect(sessionID != nil)

    // Tick far past 180s with all suppression signals active: never auto-completes or suppresses.
    for second in 51...500 {
      var signals = clear(0)  // intentionally stale observedAt
      signals.cameraInUse = true
      signals.displayMirroring = true
      signals.externalDisplayConnected = true
      signals.fullScreen = true
      signals.frontmostBundleIdentifier = "us.zoom.xos"
      signals.idleSeconds = 600
      signals.systemSleeping = true
      signals.sessionActive = false
      signals.presentationBlocked = true
      scheduler.tick(
        now: Double(second), wallDate: date.addingTimeInterval(Double(second)), signals: signals)
    }
    #expect(scheduler.snapshot.phase == .breakActive)
    #expect(scheduler.snapshot.sessionKind == .manualScreensaver)
    #expect(scheduler.snapshot.sessionID == sessionID)
    #expect(scheduler.snapshot.elapsedBreakSeconds == 450)
    #expect(scheduler.snapshot.remainingBreakSeconds == 0)
    #expect(scheduler.snapshot.reasons.isEmpty)
    #expect(scheduler.drainHistory().isEmpty)

    // Invalid monotonic tick leaves manual screensaver intact and clears lastNow until next valid tick.
    scheduler.tick(now: .nan, wallDate: date.addingTimeInterval(501), signals: clear(501))
    #expect(scheduler.snapshot.phase == .breakActive)
    #expect(scheduler.snapshot.sessionKind == .manualScreensaver)
    tick(&scheduler, at: 505)
    #expect(scheduler.snapshot.elapsedBreakSeconds == 450)
    tick(&scheduler, at: 506)
    #expect(scheduler.snapshot.elapsedBreakSeconds == 451)

    // finishEarly (normal & emergency), snooze, requestBreak, pause, resume do not interrupt screensaver.
    scheduler.finishEarly(now: 506, wallDate: date.addingTimeInterval(506), emergency: false)
    scheduler.finishEarly(now: 506, wallDate: date.addingTimeInterval(506), emergency: true)
    scheduler.snooze(now: 506)
    scheduler.requestBreak(now: 506, wallDate: date.addingTimeInterval(506), signals: clear(506))
    scheduler.pause(.init(until: nil), now: 506)
    scheduler.resume(now: 506)
    #expect(scheduler.snapshot.phase == .breakActive)
    #expect(scheduler.snapshot.sessionKind == .manualScreensaver)
    #expect(scheduler.snapshot.sessionID == sessionID)

    // configure() updates settings without interrupting active manual screensaver.
    var disabledSettings = settings
    disabledSettings.enabled = false
    scheduler.configure(disabledSettings, now: 506)
    #expect(scheduler.snapshot.phase == .breakActive)
    #expect(scheduler.snapshot.sessionKind == .manualScreensaver)
    #expect(scheduler.snapshot.sessionID == sessionID)

    scheduler.exitManualScreensaver(now: 506, wallDate: date.addingTimeInterval(506))
    #expect(scheduler.snapshot.phase == .disabled)
    #expect(scheduler.drainHistory().first?.outcome == .completed)
  }

  @Test func manualScreensaverShortExitRestoresFrozenWorkWarningGraceAndPauseState() {
    // 1. Monitoring restoration preserves remaining and elapsed work.
    var scheduler = BreakScheduler(settings: enabledSettings())
    advance(&scheduler, from: 0, through: 200)
    #expect(scheduler.snapshot.remainingWorkSeconds == 700)
    #expect(scheduler.snapshot.elapsedWorkSeconds == 200)

    scheduler.startManualScreensaver(now: 200, wallDate: date.addingTimeInterval(200))
    advance(&scheduler, from: 201, through: 260)
    scheduler.exitManualScreensaver(now: 260, wallDate: date.addingTimeInterval(260))
    #expect(scheduler.snapshot.phase == .monitoring)
    #expect(scheduler.snapshot.remainingWorkSeconds == 700)
    #expect(scheduler.snapshot.elapsedWorkSeconds == 200)
    #expect(scheduler.snapshot.graceRemainingSeconds == 0)
    #expect(scheduler.drainHistory().isEmpty)

    // 2. Warning threshold gets capped 60s grace upon short exit.
    var warnScheduler = BreakScheduler(settings: enabledSettings())
    advance(&warnScheduler, from: 0, through: 895)
    #expect(warnScheduler.snapshot.phase == .warning)
    #expect(warnScheduler.snapshot.remainingWorkSeconds == 5)
    warnScheduler.startManualScreensaver(now: 895, wallDate: date.addingTimeInterval(895))
    advance(&warnScheduler, from: 896, through: 925)
    warnScheduler.exitManualScreensaver(now: 925, wallDate: date.addingTimeInterval(925))
    #expect(warnScheduler.snapshot.phase == .monitoring)
    #expect(warnScheduler.snapshot.remainingWorkSeconds == 5)
    #expect(warnScheduler.snapshot.elapsedWorkSeconds == 895)
    #expect(warnScheduler.snapshot.graceRemainingSeconds == 60)
    #expect(warnScheduler.drainHistory().isEmpty)

    // 3. Timed pause restores .paused while unexpired, and .monitoring after expiration.
    var pausedScheduler = BreakScheduler(settings: enabledSettings())
    advance(&pausedScheduler, from: 0, through: 100)
    pausedScheduler.pause(.init(until: date.addingTimeInterval(300), meetingMode: true), now: 100)
    pausedScheduler.startManualScreensaver(now: 100, wallDate: date.addingTimeInterval(100))
    advance(&pausedScheduler, from: 101, through: 130)
    pausedScheduler.exitManualScreensaver(now: 130, wallDate: date.addingTimeInterval(130))
    #expect(pausedScheduler.snapshot.phase == .paused)
    #expect(pausedScheduler.snapshot.pause?.meetingMode == true)
    #expect(pausedScheduler.snapshot.remainingWorkSeconds == 800)

    pausedScheduler.startManualScreensaver(now: 130, wallDate: date.addingTimeInterval(130))
    advance(&pausedScheduler, from: 131, through: 305)
    pausedScheduler.exitManualScreensaver(now: 305, wallDate: date.addingTimeInterval(305))
    #expect(pausedScheduler.snapshot.phase == .monitoring)
    #expect(pausedScheduler.snapshot.pause == nil)
    #expect(pausedScheduler.snapshot.remainingWorkSeconds == 800)

    // 4. Indefinite pause always restores .paused after short exit.
    pausedScheduler.pause(.init(until: nil), now: 305)
    pausedScheduler.startManualScreensaver(now: 305, wallDate: date.addingTimeInterval(305))
    advance(&pausedScheduler, from: 306, through: 320)
    pausedScheduler.exitManualScreensaver(now: 320, wallDate: date.addingTimeInterval(320))
    #expect(pausedScheduler.snapshot.phase == .paused)
    #expect(pausedScheduler.snapshot.pause == SmartBreakPause(until: nil))
  }

  @Test func manualScreensaverLongExitRecordsCompletedClamps600sAndIgnoresSleepGaps() {
    // Sub-tick exit reaching exact 180s minimumRest records completed and resets work + grace.
    var exactScheduler = BreakScheduler(settings: enabledSettings())
    advance(&exactScheduler, from: 0, through: 895)
    exactScheduler.startManualScreensaver(now: 895, wallDate: date.addingTimeInterval(895))
    advance(&exactScheduler, from: 896, through: 1074)
    #expect(exactScheduler.snapshot.elapsedBreakSeconds == 179)
    exactScheduler.exitManualScreensaver(now: 1075, wallDate: date.addingTimeInterval(1075))
    #expect(exactScheduler.snapshot.phase == .monitoring)
    #expect(exactScheduler.snapshot.remainingWorkSeconds == 900)
    #expect(exactScheduler.snapshot.elapsedWorkSeconds == 0)
    #expect(exactScheduler.snapshot.graceRemainingSeconds == 0)
    let exactHistory = exactScheduler.drainHistory()
    #expect(exactHistory.count == 1)
    #expect(exactHistory.first?.outcome == .completed)
    #expect(exactHistory.first?.durationSeconds == 180)

    // Sleep discontinuities (>15s) are excluded and durations >600s are clamped to 600s.
    var longScheduler = BreakScheduler(settings: enabledSettings())
    advance(&longScheduler, from: 0, through: 200)
    longScheduler.startManualScreensaver(now: 200, wallDate: date.addingTimeInterval(200))
    advance(&longScheduler, from: 201, through: 400)
    #expect(longScheduler.snapshot.elapsedBreakSeconds == 200)
    tick(&longScheduler, at: 1000)  // 600s sleep gap > 15s -> 0 delta
    #expect(longScheduler.snapshot.elapsedBreakSeconds == 200)
    advance(&longScheduler, from: 1001, through: 1450)
    #expect(longScheduler.snapshot.elapsedBreakSeconds == 650)

    longScheduler.exitManualScreensaver(now: 1450.5, wallDate: date.addingTimeInterval(1450.5))
    #expect(longScheduler.snapshot.phase == .monitoring)
    #expect(longScheduler.snapshot.remainingWorkSeconds == 900)
    #expect(longScheduler.snapshot.elapsedWorkSeconds == 0)
    let longHistory = longScheduler.drainHistory()
    #expect(longHistory.count == 1)
    #expect(longHistory.first?.outcome == .completed)
    #expect(longHistory.first?.durationSeconds == 600)
  }

  @Test func manualScreensaverInterruptsScheduledBreakAndShutdownTerminatesCleanly() {
    var scheduler = BreakScheduler(settings: enabledSettings())
    scheduler.requestBreak(now: 0, wallDate: date, signals: clear(0))
    advance(&scheduler, from: 1, through: 15)
    #expect(scheduler.snapshot.phase == .breakActive)
    #expect(scheduler.snapshot.sessionKind == .scheduled)
    #expect(scheduler.snapshot.elapsedBreakSeconds == 15)
    let scheduledID = scheduler.snapshot.sessionID

    // Starting manual screensaver during scheduled break interrupts it cleanly.
    scheduler.startManualScreensaver(now: 15, wallDate: date.addingTimeInterval(15))
    #expect(scheduler.snapshot.phase == .breakActive)
    #expect(scheduler.snapshot.sessionKind == .manualScreensaver)
    #expect(scheduler.snapshot.sessionID != nil)
    #expect(scheduler.snapshot.sessionID != scheduledID)
    #expect(scheduler.snapshot.elapsedBreakSeconds == 0)
    #expect(scheduler.snapshot.remainingBreakSeconds == 0)

    advance(&scheduler, from: 16, through: 35)
    #expect(scheduler.snapshot.elapsedBreakSeconds == 20)

    scheduler.shutdown(now: 35)
    #expect(scheduler.snapshot.phase == .terminated)
    #expect(scheduler.snapshot.sessionID == nil)
    #expect(scheduler.snapshot.sessionKind == nil)
    #expect(scheduler.snapshot.elapsedBreakSeconds == 0)

    let history = scheduler.drainHistory()
    #expect(history.count == 2)
    #expect(history[0].outcome == .interrupted)
    #expect(history[0].durationSeconds == 15)
    #expect(history[1].outcome == .interrupted)
    #expect(history[1].durationSeconds == 20)

    // Terminated scheduler absorbs subsequent manual screensaver calls.
    scheduler.startManualScreensaver(now: 36, wallDate: date.addingTimeInterval(36))
    scheduler.exitManualScreensaver(now: 37, wallDate: date.addingTimeInterval(37))
    tick(&scheduler, at: 38)
    #expect(scheduler.snapshot.phase == .terminated)
    #expect(scheduler.snapshot.sessionID == nil)
    #expect(scheduler.drainHistory().isEmpty)
  }
}

@Suite("SmartBreak pause policy")
struct SmartBreakPausePolicyTests {
  private func clear() -> SmartPauseSnapshot {
    var signal = SmartPauseSnapshot()
    signal.observedAt = 0
    signal.cameraInUse = false
    signal.displayMirroring = false
    signal.externalDisplayConnected = false
    signal.fullScreen = false
    signal.frontmostBundleIdentifier = "com.example.editor"
    signal.idleSeconds = 0
    return signal
  }

  @Test func sb009010011CameraMirroringAndExternalAreIndependent() {
    var settings = SmartBreakSettings()
    var signals = clear()
    signals.externalDisplayConnected = true
    #expect(SmartPauseEngine.reasons(settings: settings, signals: signals, now: 0).isEmpty)
    settings.suppressWhenExternalDisplayConnected = true
    #expect(
      SmartPauseEngine.reasons(settings: settings, signals: signals, now: 0) == [.externalDisplay])
    settings.suppressWhenExternalDisplayConnected = false
    signals.displayMirroring = true
    #expect(
      SmartPauseEngine.reasons(settings: settings, signals: signals, now: 0) == [.displayMirroring])
    signals.displayMirroring = false
    signals.cameraInUse = true
    #expect(SmartPauseEngine.reasons(settings: settings, signals: signals, now: 0) == [.camera])
  }

  @Test func backgroundMeetingDoesNotPauseUnlessRuleOptedIn() {
    var settings = SmartBreakSettings()
    var signals = clear()
    signals.runningBundleIdentifiers = ["us.zoom.xos"]
    #expect(SmartPauseEngine.reasons(settings: settings, signals: signals, now: 0).isEmpty)
    settings.applicationRules[0].scope = .running
    #expect(
      SmartPauseEngine.reasons(settings: settings, signals: signals, now: 0) == [
        .meetingApplication
      ])
  }

  @Test func sb019UnknownSignalsAreNotSafeAndOptOutIsExplicit() {
    var settings = SmartBreakSettings()
    var signals = clear()
    signals.cameraInUse = nil
    #expect(
      SmartPauseEngine.reasons(settings: settings, signals: signals, now: 0) == [.cameraUnavailable]
    )
    settings.suppressDuringCameraUse = false
    #expect(SmartPauseEngine.reasons(settings: settings, signals: signals, now: 0).isEmpty)
    signals.displayMirroring = nil
    #expect(
      SmartPauseEngine.reasons(settings: settings, signals: signals, now: 0) == [
        .displayUnavailable
      ])
    signals = clear()
    signals.fullScreen = nil
    #expect(
      SmartPauseEngine.reasons(settings: settings, signals: signals, now: 0) == [
        .activityUnavailable
      ])
  }

  @Test func displayFailureInactiveSessionAndFullscreenSuppress() {
    var signals = clear()
    signals.presentationBlocked = true
    signals.sessionActive = false
    signals.fullScreen = true
    let reasons = SmartPauseEngine.reasons(settings: .init(), signals: signals, now: 0)
    #expect(reasons.contains(.displayUnavailable))
    #expect(reasons.contains(.inactiveSession))
    #expect(reasons.contains(.fullScreen))
  }

  @Test func staleFutureAndInvalidIdleSignalsFailClosed() {
    var signals = clear()
    #expect(
      SmartPauseEngine.reasons(settings: .init(), signals: signals, now: 16) == [
        .activityUnavailable
      ])
    signals.observedAt = 20
    #expect(
      SmartPauseEngine.reasons(settings: .init(), signals: signals, now: 0) == [
        .activityUnavailable
      ])
    signals.observedAt = 0
    signals.idleSeconds = .nan
    #expect(
      SmartPauseEngine.reasons(settings: .init(), signals: signals, now: 0) == [
        .activityUnavailable
      ])
  }
}
