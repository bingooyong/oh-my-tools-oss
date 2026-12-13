import Foundation

/// Pure, deterministic state machine governing pet phase, priority arbitration,
/// anti-flap hysteresis, dedup windows, sleep/hide rules, and equality-gated revisions.
public enum PetReducer {
  public static let workingDebounceSeconds: TimeInterval = 0.5
  public static let inactivitySleepSeconds: TimeInterval = 300
  public static let secretDedupWindowSeconds: TimeInterval = 60
  public static let secretActiveDurationSeconds: TimeInterval = 4
  public static let celebrationDurationSeconds: TimeInterval = 2.5
  public static let autoBubbleDurationSeconds: TimeInterval = 6
  public static let maxClockForwardJumpSeconds: TimeInterval = 3_600

  public static func reduce(
    state: PetState,
    signal: PetSignal,
    at rawNow: Date,
    preferences: PetPreferences
  ) -> PetState {
    let now = rawNow.timeIntervalSinceReferenceDate.isFinite ? rawNow : state.phaseSince
    var next = state
    // Preferences is the single source of truth for mute state (no sticky OR-latch).
    next.isMuted = preferences.muted

    // Clock-jump guard: reset transient deadlines on backwards or multi-hour leaps.
    let phaseDelta = now.timeIntervalSince(next.phaseSince)
    if phaseDelta < -0.001 || phaseDelta > maxClockForwardJumpSeconds {
      next.phaseSince = now
      next.lastInteractionAt = now
      next.workingPresenceSince = nil
      next.secretActiveUntil = nil
      next.celebratingUntil = nil
      next.presentationHideUntil = nil
      next.breakWarningSnoozedUntil = nil
      next.bubble = nil
      next.autoBubblePhaseKey = nil
    }

    // Apply incoming signal to stored live facts first.
    var forceSecretTriggerRule: String?
    var forceNewCelebrationKey: String?
    switch signal {
    case .serviceHealth(let unhealthy, let starting, let pending):
      next.serviceUnhealthyCount = max(0, unhealthy)
      next.serviceStartingCount = max(0, starting)
      next.servicePendingConfirmationCount = max(0, pending)

    case .portStatus(let conflicts, let pending):
      next.portConflictCount = max(0, conflicts)
      next.portPendingConfirmationCount = max(0, pending)

    case .secretBlocked(let ruleID):
      if let windowStart = next.secretWindowStartedAt,
        now.timeIntervalSince(windowStart) <= secretDedupWindowSeconds
      {
        next.blockedCountInWindow += 1
      } else {
        next.secretWindowStartedAt = now
        next.blockedCountInWindow = 1
      }
      next.lastBlockedRuleID = ruleID
      next.secretActiveUntil = now.addingTimeInterval(secretActiveDurationSeconds)
      forceSecretTriggerRule = ruleID

    case .breakState(let phase):
      next.breakPhase = phase

    case .radarUpdated(let snapshot):
      let prevSucceeded = next.radarSnapshot?.totals.succeeded ?? 0
      next.radarSnapshot = snapshot
      if let snapshot, snapshot.isFresh(at: now) {
        if snapshot.totals.succeeded > prevSucceeded,
          snapshot.totals.working == 0,
          snapshot.totals.waitingOnHuman == 0,
          snapshot.totals.failed == 0
        {
          let key = "radar-ok-\(snapshot.totals.succeeded)-\(Int(snapshot.updatedAtUnix))"
          if key != next.lastCelebrationKey {
            forceNewCelebrationKey = key
          }
        }
      }

    case .externalAgentPresence(let isRunning, let bundleID):
      next.externalAgentRunning = isRunning
      next.externalAgentBundleID = isRunning ? bundleID : nil

    case .systemActivity(let locked, let sleeping, let fullscreen):
      next.systemLocked = locked
      next.systemSleeping = sleeping
      next.systemFullscreen = fullscreen

    case .userInteraction(let kind):
      next.lastInteractionAt = now
      switch kind {
      case .tapped:
        if next.phase == .sleeping && next.sleepReason == .inactivity {
          next.sleepReason = nil
        }
        next.bubble = nil
      case .hovered(let hovering):
        next.isHovered = hovering
      case .toggleMute:
        next.isMuted.toggle()
        if next.isMuted { next.bubble = nil }
      case .snoozeBreakWarning(let until):
        next.breakWarningSnoozedUntil = until
        if next.phase == .breakWarning { next.bubble = nil }
      case .presentationHide(let until):
        next.presentationHideUntil = until
      case .wake:
        next.sleepReason = nil
        next.presentationHideUntil = nil
      }

    case .tick:
      break
    }

    if let celebrationKey = forceNewCelebrationKey {
      next.lastCelebrationKey = celebrationKey
      next.celebratingUntil = now.addingTimeInterval(celebrationDurationSeconds)
    }

    // Expire stale radar / timed states.
    if let radar = next.radarSnapshot, !radar.isFresh(at: now) {
      next.radarSnapshot = nil
    }
    if let secretUntil = next.secretActiveUntil, now >= secretUntil {
      next.secretActiveUntil = nil
    }
    if let celebUntil = next.celebratingUntil, now >= celebUntil {
      next.celebratingUntil = nil
    }
    if let hideUntil = next.presentationHideUntil, now >= hideUntil {
      next.presentationHideUntil = nil
    }
    if let snoozeUntil = next.breakWarningSnoozedUntil, now >= snoozeUntil {
      next.breakWarningSnoozedUntil = nil
    }

    // 1. Disabled short-circuit: 0 windows, 0 fps.
    if !preferences.enabled {
      next.phase = .disabled
      next.sleepReason = nil
      next.shouldHidePanel = true
      next.targetFPS = 0
      next.bubble = nil
      next.badgeCount = 0
      next.autoBubblePhaseKey = nil
      return finalizeRevision(previous: state, next: next, now: now)
    }

    // 2. Hard hide / system sleep / Smart Break overlay yield.
    if let hardSleep = resolveHardSleepReason(next, at: now, preferences: preferences) {
      next.phase = .sleeping
      next.sleepReason = hardSleep
      next.shouldHidePanel = true
      next.targetFPS = 0
      next.bubble = nil
      next.badgeCount = 0
      next.autoBubblePhaseKey = nil
      return finalizeRevision(previous: state, next: next, now: now)
    }

    // 3. Compute desired active phase + navigation target + badge + bubble candidate.
    let radar = next.radarSnapshot
    let radarWaiting = radar?.totals.waitingOnHuman ?? 0
    let radarFailed = radar?.totals.failed ?? 0
    let radarWorking = radar?.totals.working ?? 0

    let totalApprovals =
      next.servicePendingConfirmationCount + next.portPendingConfirmationCount + radarWaiting
    let totalErrors = next.serviceUnhealthyCount + next.portConflictCount + radarFailed

    let hasActiveWorkingSignal = next.serviceStartingCount > 0 || radarWorking > 0
    if hasActiveWorkingSignal {
      if next.workingPresenceSince == nil { next.workingPresenceSince = now }
    } else {
      next.workingPresenceSince = nil
    }
    let workingPassedDebounce =
      next.workingPresenceSince.map { now.timeIntervalSince($0) >= workingDebounceSeconds } ?? false

    var desiredPhase: PetPhase = .idle
    var navTarget: PetNavigationTarget =
      next.externalAgentRunning ? .externalAgent : .services
    var bubbleCandidate: PetBubbleContent =
      next.externalAgentRunning ? PetBubbleCatalog.externalAgentPresent : PetBubbleCatalog.idle
    var badgeCount = 0

    if totalApprovals > 0 {
      desiredPhase = .needsApproval
      badgeCount = totalApprovals + totalErrors
      if radarWaiting > 0 {
        navTarget = .externalAgent
      } else if next.portPendingConfirmationCount > 0 {
        navTarget = .ports
      } else {
        navTarget = .services
      }
      bubbleCandidate = PetBubbleCatalog.needsApproval(
        count: totalApprovals,
        errorCount: totalErrors,
        target: navTarget
      )
    } else if totalErrors > 0 {
      desiredPhase = .errorUnhealthy
      badgeCount = totalErrors
      if next.serviceUnhealthyCount > 0 {
        navTarget = .services
      } else if next.portConflictCount > 0 {
        navTarget = .ports
      } else {
        navTarget = .externalAgent
      }
      bubbleCandidate = PetBubbleCatalog.combinedErrors(
        serviceCount: next.serviceUnhealthyCount,
        portCount: next.portConflictCount,
        agentCount: radarFailed,
        target: navTarget
      )
    } else if next.secretActiveUntil != nil, let ruleID = next.lastBlockedRuleID {
      desiredPhase = .secretBlocked
      badgeCount = next.blockedCountInWindow
      navTarget = .clipboard
      bubbleCandidate = PetBubbleCatalog.secretBlocked(
        ruleID: ruleID, count: next.blockedCountInWindow)
    } else if next.breakPhase == .warning {
      desiredPhase = .breakWarning
      navTarget = .smartBreak
      bubbleCandidate = PetBubbleCatalog.breakWarning
    } else if workingPassedDebounce {
      desiredPhase = .working
      if radarWorking > 0 {
        navTarget = .externalAgent
        bubbleCandidate = PetBubbleCatalog.workingAgents(count: radarWorking)
      } else {
        navTarget = .services
        bubbleCandidate = PetBubbleCatalog.workingServices
      }
    } else if next.celebratingUntil != nil {
      desiredPhase = .celebrating
      navTarget = .externalAgent
      bubbleCandidate = PetBubbleCatalog.celebrating
    } else if now.timeIntervalSince(next.lastInteractionAt) >= inactivitySleepSeconds {
      desiredPhase = .sleeping
      navTarget = .services
      bubbleCandidate = PetBubbleCatalog.sleeping
    }

    // 4. Priority & downgrade minimum dwell hysteresis.
    let currentPhase = next.phase == .disabled ? .idle : next.phase
    let elapsedInCurrent = now.timeIntervalSince(next.phaseSince)
    let resolvedPhase: PetPhase
    if desiredPhase.priority >= currentPhase.priority {
      resolvedPhase = desiredPhase
    } else if elapsedInCurrent < minimumDwell(for: currentPhase) {
      resolvedPhase = currentPhase
    } else {
      resolvedPhase = desiredPhase
    }

    // Preserve secondary error badge count even during S1 needsApproval.
    if resolvedPhase == .needsApproval && totalErrors > 0 {
      badgeCount = totalApprovals + totalErrors
    }

    next.phase = resolvedPhase
    next.sleepReason = resolvedPhase == .sleeping ? .inactivity : nil
    next.shouldHidePanel = false
    next.targetFPS = preferences.reducedMotion ? 0 : resolvedPhase.targetFPS
    next.badgeCount = badgeCount
    next.navigationTarget = navTarget

    // 5. Speech bubble policy:
    //    - Muted -> never show bubble.
    //    - Hovered -> show current state's compile-time template.
    //    - Auto-show -> only on first transition into an autoShow state (or fresh secretBlocked trigger),
    //      with <= 6s expiry; suppressed old bubbles never replay.
    if next.isMuted {
      next.bubble = nil
    } else if next.isHovered {
      let hoverContent = resolvedBubbleContent(
        for: resolvedPhase, fallback: bubbleCandidate, state: next)
      next.bubble = PetBubble(content: hoverContent, expiresAt: nil)
    } else {
      let snoozedWarning =
        resolvedPhase == .breakWarning && next.breakWarningSnoozedUntil != nil
      let phaseKey = "\(resolvedPhase.rawValue)-\(badgeCount)-\(forceSecretTriggerRule ?? "")"
      let shouldAutoPopup =
        !snoozedWarning
        && bubbleCandidate.autoShow
        && resolvedPhase == desiredPhase
        && (next.autoBubblePhaseKey != phaseKey || forceSecretTriggerRule != nil)
      if shouldAutoPopup {
        next.bubble = PetBubble(
          content: bubbleCandidate,
          expiresAt: now.addingTimeInterval(autoBubbleDurationSeconds))
        next.autoBubblePhaseKey = phaseKey
      } else if let existing = next.bubble {
        // Hover-created bubbles have `expiresAt == nil` and must dismiss as soon as hover ends.
        if let expiry = existing.expiresAt {
          if now >= expiry || resolvedPhase == .idle || resolvedPhase == .sleeping {
            next.bubble = nil
          }
        } else {
          next.bubble = nil
        }
      }
      if resolvedPhase == .idle || resolvedPhase == .sleeping {
        next.bubble = nil
        next.autoBubblePhaseKey = nil
      }
    }

    return finalizeRevision(previous: state, next: next, now: now)
  }

  private static func resolveHardSleepReason(
    _ state: PetState,
    at now: Date,
    preferences: PetPreferences
  ) -> PetSleepReason? {
    if state.systemSleeping { return .systemSleep }
    if state.systemLocked { return .sessionInactive }
    if state.breakPhase == .active || state.breakPhase == .manualScreensaver {
      return .smartBreak
    }
    if state.systemFullscreen && preferences.hideInFullscreen { return .fullscreen }
    if let until = state.presentationHideUntil, now < until { return .presentationMode }
    return nil
  }

  private static func minimumDwell(for phase: PetPhase) -> TimeInterval {
    switch phase {
    case .errorUnhealthy: 8.0
    case .secretBlocked: 4.0
    case .working: 1.5
    case .celebrating: 2.5
    default: 0.0
    }
  }

  private static func resolvedBubbleContent(
    for phase: PetPhase,
    fallback: PetBubbleContent,
    state: PetState
  ) -> PetBubbleContent {
    switch phase {
    case .idle:
      return state.externalAgentRunning ? PetBubbleCatalog.externalAgentPresent : PetBubbleCatalog.idle
    case .sleeping:
      return PetBubbleCatalog.sleeping
    default:
      return fallback
    }
  }

  private static func finalizeRevision(
    previous: PetState,
    next: PetState,
    now: Date
  ) -> PetState {
    var result = next
    if previous.phase != result.phase {
      result.phaseSince = now
    }
    let renderedChanged =
      previous.phase != result.phase
      || previous.shouldHidePanel != result.shouldHidePanel
      || previous.targetFPS != result.targetFPS
      || previous.bubble != result.bubble
      || previous.badgeCount != result.badgeCount
      || previous.navigationTarget != result.navigationTarget
      || previous.isMuted != result.isMuted
      || previous.sleepReason != result.sleepReason
    result.revision = renderedChanged ? previous.revision &+ 1 : previous.revision
    return result
  }
}
