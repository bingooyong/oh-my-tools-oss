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
    #expect(scheduler.snapshot.remainingBreakSeconds == 60)
    let id = scheduler.snapshot.sessionID
    scheduler.requestBreak(now: 900, wallDate: date, signals: clear(900))
    tick(&scheduler, at: 901)
    #expect(scheduler.snapshot.sessionID == id)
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
