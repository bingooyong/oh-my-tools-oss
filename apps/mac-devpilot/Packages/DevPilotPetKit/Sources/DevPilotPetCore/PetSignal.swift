import Foundation

public enum PetPhase: String, Codable, Equatable, Hashable, Sendable, CaseIterable {
  case disabled, sleeping, idle, celebrating, working, resting, breakWarning, secretBlocked, errorUnhealthy, needsApproval
  public var priority: Int {
    switch self { case .needsApproval: 100; case .errorUnhealthy: 80; case .secretBlocked: 70; case .breakWarning: 60; case .resting: 55; case .working: 40; case .celebrating: 30; case .idle: 10; case .sleeping: 0; case .disabled: -1 }
  }
  public var targetFPS: Int { switch self { case .disabled, .idle, .sleeping, .resting: 0; case .working, .needsApproval, .errorUnhealthy, .breakWarning: 6; case .secretBlocked, .celebrating: 8 } }
}

public enum PetAnchorCorner: String, Codable, Equatable, Sendable, CaseIterable { case bottomRight, bottomLeft, topRight, topLeft }
public enum PetSleepReason: String, Codable, Equatable, Sendable { case inactivity, systemSleep, sessionInactive, fullscreen, smartBreak, presentationMode }
public enum PetNavigationTarget: String, Equatable, Sendable { case services, ports, clipboard, smartBreak, settings, externalAgent }
public enum PetBreakPhase: String, Codable, Equatable, Sendable { case idle, warning, active, manualScreensaver }
public enum PetUserInteraction: Equatable, Sendable { case tapped, hovered(Bool), toggleMute, snoozeBreakWarning(until: Date), presentationHide(until: Date), wake }
public struct PetRadarAgent: Codable, Equatable, Sendable { public var bundleID: String; public var isRunning: Bool; public init(bundleID: String, isRunning: Bool) { self.bundleID = bundleID; self.isRunning = isRunning } }
public struct PetRadarTotals: Codable, Equatable, Sendable { public var running: Int; public var total: Int; public init(running: Int = 0, total: Int = 0) { self.running = running; self.total = total } }
public struct PetRadarSnapshot: Codable, Equatable, Sendable { public var schemaVersion: Int; public var updatedAtUnix: TimeInterval; public var ttlSeconds: Int; public var agents: [PetRadarAgent]; public var totals: PetRadarTotals; public init(schemaVersion: Int = 1, updatedAtUnix: TimeInterval, ttlSeconds: Int, agents: [PetRadarAgent], totals: PetRadarTotals) { self.schemaVersion = schemaVersion; self.updatedAtUnix = updatedAtUnix; self.ttlSeconds = min(600, max(1, ttlSeconds)); self.agents = agents; self.totals = totals } }
public struct PetSignalSnapshot: Equatable, Sendable { public var phase: PetPhase; public var blockedCountInWindow: Int; public init(phase: PetPhase = .disabled, blockedCountInWindow: Int = 0) { self.phase = phase; self.blockedCountInWindow = blockedCountInWindow } }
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
