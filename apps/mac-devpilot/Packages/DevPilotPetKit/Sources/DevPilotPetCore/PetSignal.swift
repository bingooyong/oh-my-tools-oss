import Foundation

/// High-level visual and behavioral phase of the desktop pet.
public enum PetPhase: String, Codable, Equatable, Hashable, Sendable, CaseIterable {
  case disabled
  case sleeping
  case idle
  case celebrating
  case working
  case resting
  case breakWarning
  case secretBlocked
  case errorUnhealthy
  case needsApproval

  /// Explicit priority order (higher wins immediately).
  public var priority: Int {
    switch self {
    case .needsApproval: 100
    case .errorUnhealthy: 80
    case .secretBlocked: 70
    case .breakWarning: 60
    case .resting: 55
    case .working: 40
    case .celebrating: 30
    case .idle: 10
    case .sleeping: 0
    case .disabled: -1
    }
  }

  /// Target discrete animation frame rate. Zero means a static single frame with zero timers.
  public var targetFPS: Int {
    switch self {
    case .disabled, .sleeping, .resting: 0
    case .idle: 2
    case .working, .needsApproval, .errorUnhealthy, .breakWarning: 6
    case .secretBlocked, .celebrating: 8
    }
  }

  /// Canonical state key inside `pet.json`.
  public var spriteStateKey: String {
    switch self {
    case .disabled, .idle: "idle"
    case .sleeping, .resting: "sleeping"
    case .working: "working"
    case .needsApproval: "needsApproval"
    case .errorUnhealthy: "errorUnhealthy"
    case .secretBlocked: "secretBlocked"
    case .breakWarning: "breakWarning"
    case .celebrating: "celebrating"
    }
  }
}

public enum PetAnchorCorner: String, Codable, Equatable, Hashable, Sendable, CaseIterable {
  case bottomRight
  case bottomLeft
  case topRight
  case topLeft

  public var isRightEdge: Bool {
    self == .bottomRight || self == .topRight
  }

  public var isTopEdge: Bool {
    self == .topRight || self == .topLeft
  }
}

public enum PetSleepReason: String, Codable, Equatable, Hashable, Sendable {
  case inactivity
  case systemSleep
  case sessionInactive
  case fullscreen
  case smartBreak
  case presentationMode
}

/// Strictly navigation-only destinations. The pet never executes destructive actions directly.
public enum PetNavigationTarget: String, Codable, Equatable, Hashable, Sendable {
  case services
  case ports
  case clipboard
  case smartBreak
  case settings
  case externalAgent
}

public enum PetBubbleSeverity: String, Codable, Equatable, Hashable, Sendable {
  case info
  case warning
  case error
  case shield
}

public enum PetBreakPhase: String, Codable, Equatable, Hashable, Sendable {
  case idle
  case warning
  case active
  case manualScreensaver
}

public enum PetUserInteraction: Equatable, Sendable {
  case tapped
  case hovered(Bool)
  case toggleMute
  case snoozeBreakWarning(until: Date)
  case presentationHide(until: Date)
  case wake
}

/// Bounded, secret-free domain signals fed into `PetReducer`.
public enum PetSignal: Equatable, Sendable {
  case serviceHealth(unhealthyCount: Int, startingCount: Int, pendingConfirmationCount: Int)
  case portStatus(conflictCount: Int, pendingConfirmationCount: Int)
  case secretBlocked(ruleID: String)
  case breakState(phase: PetBreakPhase)
  case radarUpdated(PetRadarSnapshot?)
  case externalAgentPresence(isRunning: Bool, bundleID: String?)
  case systemActivity(locked: Bool, sleeping: Bool, fullscreen: Bool)
  case userInteraction(kind: PetUserInteraction)
  case tick(now: Date)
}
