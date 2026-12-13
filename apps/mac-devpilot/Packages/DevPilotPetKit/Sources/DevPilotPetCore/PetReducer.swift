import Foundation

public enum PetReducer {
  public static let workingDebounceSeconds: TimeInterval = 0.5
  public static func reduce(state: PetState, signal: PetSignal, at now: Date, preferences: PetPreferences) -> PetState {
    let next = reduceUntracked(state: state, signal: signal, at: now, preferences: preferences)
    var result = next
    let renderedChanged = state.phase != next.phase || state.shouldHidePanel != next.shouldHidePanel || state.targetFPS != next.targetFPS || state.bubble != next.bubble || state.badgeCount != next.badgeCount
    result.revision = renderedChanged ? state.revision + 1 : state.revision
    return result
  }

  private static func reduceUntracked(state: PetState, signal: PetSignal, at now: Date, preferences: PetPreferences) -> PetState {
    var s = state
    let validNow = now.timeIntervalSinceReferenceDate.isFinite ? now : Date()
    let delta = validNow.timeIntervalSince(s.phaseSince)
    let clockJump = delta < -0.001 || delta > 3600
    if clockJump { s.phaseSince=validNow; s.workingPresenceSince=nil; s.presentationUntil=nil; s.bubble=nil }
    if !preferences.enabled { return finalize(s, phase: .disabled, reason: nil, hide: true, now: validNow) }
    switch signal {
    case .tick(let tickNow):
      return evaluateTime(s, at: tickNow, preferences: preferences)
    case .userInteraction(let kind):
      s.lastInteractionAt = validNow
      switch kind { case .snoozeBreakWarning(let until): s.presentationUntil=until; case .presentationHide(let until): s.presentationUntil=until; case .toggleMute: s.isMuted.toggle(); case .wake: s.sleepReason=nil; case .hovered, .tapped: break }
      if case .tapped = kind { s.bubble=nil }
    case .breakState(let phase):
      if phase == .active || phase == .manualScreensaver { return finalize(s, phase: .sleeping, reason: phase == .active ? .smartBreak : .systemSleep, hide: true, now: validNow) }
      if phase == .warning { return setPhase(s, .breakWarning, now: validNow, hide: false, reason: nil) }
      if s.phase == .sleeping { return setPhase(s, .idle, now: validNow, hide: false, reason: nil) }
    case .systemActivity(let locked, let sleeping, let fullscreen):
      if sleeping { return finalize(s, phase: .sleeping, reason: .systemSleep, hide: true, now: validNow) }
      if locked { return finalize(s, phase: .sleeping, reason: .sessionInactive, hide: true, now: validNow) }
      if fullscreen && preferences.hideInFullscreen { return finalize(s, phase: .sleeping, reason: .fullscreen, hide: true, now: validNow) }
      if s.phase == .sleeping && s.sleepReason != .inactivity { return setPhase(s, .idle, now: validNow, hide: false, reason: nil) }
    case .secretBlocked(let ruleID):
      if let start=s.secretWindowStartedAt, validNow.timeIntervalSince(start) <= 60 { s.blockedCountInWindow += 1 } else { s.secretWindowStartedAt=validNow; s.blockedCountInWindow=1 }
      s.badgeCount=s.blockedCountInWindow
      if s.phase.priority <= PetPhase.secretBlocked.priority || delta >= 4 { s.bubble = PetBubble(content: PetBubbleCatalog.secretBlocked(ruleID: ruleID, count: s.blockedCountInWindow), expiresAt: validNow.addingTimeInterval(6)); return setPhase(s,.secretBlocked,now:validNow,hide:false,reason:nil) }
    case .serviceHealth(let unhealthy, let starting, let pending):
      if unhealthy > 0 { s.badgeCount=unhealthy; return promote(s, phase: .errorUnhealthy, content: PetBubbleCatalog.serviceHealth(unhealthyCount: unhealthy), now: validNow, preferences: preferences) }
      if starting > 0 { if s.workingPresenceSince == nil { s.workingPresenceSince=validNow }; if validNow.timeIntervalSince(s.workingPresenceSince!) >= 0.5 { return promote(s, phase: .working, content: PetBubbleCatalog.working, now: validNow, preferences: preferences) } }
      if pending > 0 { return promote(s,phase:.needsApproval,content:PetBubbleCatalog.needsApproval(count:pending),now:validNow,preferences:preferences) }
    case .portStatus(let conflicts, let pending):
      if conflicts > 0 { s.badgeCount=conflicts; return promote(s, phase: .errorUnhealthy, content: PetBubbleCatalog.portStatus(conflictCount: conflicts), now: validNow, preferences: preferences) }
      if pending > 0 { return promote(s,phase:.needsApproval,content:PetBubbleCatalog.needsApproval(count:pending),now:validNow,preferences:preferences) }
    case .radarUpdated(let radar):
      if let radar, radar.agents.contains(where: { $0.isRunning }) { if s.workingPresenceSince == nil { s.workingPresenceSince=validNow } }
    case .externalAgentPresence(let running, _):
      if running { if s.workingPresenceSince == nil { s.workingPresenceSince=validNow }; if validNow.timeIntervalSince(s.workingPresenceSince!) >= 0.5 { return promote(s,phase:.working,content:PetBubbleCatalog.working,now:validNow,preferences:preferences) } }
    }
    return evaluateTime(s, at: validNow, preferences: preferences)
  }
  private static func evaluateTime(_ state: PetState, at now: Date, preferences: PetPreferences) -> PetState { var s=state; if now.timeIntervalSince(s.lastInteractionAt)>=300 && (s.phase == .idle || s.phase == .celebrating) { return finalize(s,phase:.sleeping,reason:.inactivity,hide:true,now:now) }; if let until=s.presentationUntil, now < until { return finalize(s,phase:.sleeping,reason:.presentationMode,hide:true,now:now) }; if s.phase == .celebrating && now.timeIntervalSince(s.phaseSince)>=2.5 { return setPhase(s,.idle,now:now,hide:false,reason:nil) }; if let bubble=s.bubble, let expiry=bubble.expiresAt, now>=expiry { s.bubble=nil }; return applyVisibility(s, preferences: preferences) }
  private static func promote(_ state: PetState, phase: PetPhase, content: PetBubbleContent?, now: Date, preferences: PetPreferences) -> PetState { var s=state; if phase.priority < s.phase.priority && now.timeIntervalSince(s.phaseSince) < dwell(for:s.phase) { return s }; if let content { s.bubble=PetBubble(content:content,expiresAt:now.addingTimeInterval(6)) }; return setPhase(s,phase,now:now,hide:false,reason:nil) }
  private static func dwell(for phase: PetPhase) -> TimeInterval { switch phase { case .errorUnhealthy:8; case .secretBlocked:4; case .working:1.5; case .celebrating:2.5; default:0 } }
  private static func setPhase(_ state: PetState, _ phase: PetPhase, now: Date, hide: Bool, reason: PetSleepReason?) -> PetState { var s=state; if s.phase != phase { s.phase=phase; s.phaseSince=now }; s.sleepReason=reason; s.shouldHidePanel=hide; s.targetFPS=phase.targetFPS; return s }
  private static func finalize(_ state: PetState, phase: PetPhase, reason: PetSleepReason?, hide: Bool, now: Date) -> PetState { setPhase(state,phase,now:now,hide:hide,reason:reason) }
  private static func applyVisibility(_ state: PetState, preferences: PetPreferences) -> PetState { var s=state; s.targetFPS=s.phase.targetFPS; s.shouldHidePanel = s.phase == .sleeping || s.phase == .disabled; return s }
}
