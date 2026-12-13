import Foundation

public struct PetBubble: Equatable, Sendable {
  public let content: PetBubbleContent
  public let expiresAt: Date?

  public init(content: PetBubbleContent, expiresAt: Date? = nil) {
    self.content = content
    self.expiresAt = expiresAt
  }
}

/// Complete deterministic state owned by `PetReducer`.
public struct PetState: Equatable, Sendable {
  public var phase: PetPhase
  public var phaseSince: Date
  public var sleepReason: PetSleepReason?
  public var shouldHidePanel: Bool
  public var targetFPS: Int
  public var bubble: PetBubble?
  public var badgeCount: Int
  public var navigationTarget: PetNavigationTarget
  public var externalAgentBundleID: String?
  public var isMuted: Bool
  public var isHovered: Bool
  public var lastInteractionAt: Date
  public var revision: UInt64

  // Latest observed live signal levels (kept so clearing a high-priority signal cleanly restores lower ones).
  public var serviceUnhealthyCount: Int
  public var serviceStartingCount: Int
  public var servicePendingConfirmationCount: Int
  public var portConflictCount: Int
  public var portPendingConfirmationCount: Int
  public var breakPhase: PetBreakPhase
  public var radarSnapshot: PetRadarSnapshot?
  public var externalAgentRunning: Bool
  public var systemLocked: Bool
  public var systemSleeping: Bool
  public var systemFullscreen: Bool

  // Anti-flap, dedup & timed suppression metadata.
  public var workingPresenceSince: Date?
  public var secretWindowStartedAt: Date?
  public var blockedCountInWindow: Int
  public var lastBlockedRuleID: String?
  public var secretActiveUntil: Date?
  public var celebratingUntil: Date?
  public var lastCelebrationKey: String?
  public var presentationHideUntil: Date?
  public var breakWarningSnoozedUntil: Date?
  public var autoBubblePhaseKey: String?

  public init(
    phase: PetPhase = .disabled,
    now: Date = Date(),
    isMuted: Bool = false
  ) {
    self.phase = phase
    self.phaseSince = now
    self.sleepReason = nil
    self.shouldHidePanel = phase == .disabled || phase == .sleeping || phase == .resting
    self.targetFPS = phase.targetFPS
    self.bubble = nil
    self.badgeCount = 0
    self.navigationTarget = .services
    self.externalAgentBundleID = nil
    self.isMuted = isMuted
    self.isHovered = false
    self.lastInteractionAt = now
    self.revision = 0

    self.serviceUnhealthyCount = 0
    self.serviceStartingCount = 0
    self.servicePendingConfirmationCount = 0
    self.portConflictCount = 0
    self.portPendingConfirmationCount = 0
    self.breakPhase = .idle
    self.radarSnapshot = nil
    self.externalAgentRunning = false
    self.systemLocked = false
    self.systemSleeping = false
    self.systemFullscreen = false

    self.workingPresenceSince = nil
    self.secretWindowStartedAt = nil
    self.blockedCountInWindow = 0
    self.lastBlockedRuleID = nil
    self.secretActiveUntil = nil
    self.celebratingUntil = nil
    self.lastCelebrationKey = nil
    self.presentationHideUntil = nil
    self.breakWarningSnoozedUntil = nil
    self.autoBubblePhaseKey = nil
  }
}
