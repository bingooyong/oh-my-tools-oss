import Foundation

public enum PetBubbleSeverity: String, Codable, Equatable, Sendable { case info, warning, error, success }
public struct PetBubble: Equatable, Sendable { public var content: PetBubbleContent; public var expiresAt: Date?; public init(content: PetBubbleContent, expiresAt: Date? = nil) { self.content=content; self.expiresAt=expiresAt } }
public struct PetState: Equatable, Sendable {
  public var phase: PetPhase
  public var sleepReason: PetSleepReason?
  public var shouldHidePanel: Bool
  public var targetFPS: Int
  public var bubble: PetBubble?
  public var badgeCount: Int
  public var revision: UInt64
  public var phaseSince: Date
  public var lastInteractionAt: Date
  public var workingPresenceSince: Date?
  public var secretWindowStartedAt: Date?
  public var blockedCountInWindow: Int
  public var lastCelebrationKey: String?
  public var presentationUntil: Date?
  public var isMuted: Bool
  public init(phase: PetPhase = .disabled, now: Date = .distantPast) { self.phase=phase; sleepReason=nil; shouldHidePanel=phase == .sleeping || phase == .disabled; targetFPS=phase.targetFPS; bubble=nil; badgeCount=0; revision=0; phaseSince=now; lastInteractionAt=now; workingPresenceSince=nil; secretWindowStartedAt=nil; blockedCountInWindow=0; lastCelebrationKey=nil; presentationUntil=nil; isMuted=false }
}
