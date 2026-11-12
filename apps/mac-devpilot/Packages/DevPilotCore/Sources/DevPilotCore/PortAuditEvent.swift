import Foundation

public enum PortAuditAction: String, Codable, Sendable {
  case terminate, serviceStop, forceKill
}

public enum PortAuditStage: String, Codable, Sendable { case intent, result }

public enum PortAuditOutcome: String, Codable, Sendable {
  case pending, succeeded, refused, cancelled, timedOut, failed, unverified
}

public enum PortAuditReason: String, Codable, Sendable {
  case confirmed, auditUnavailable, identityUnavailable, identityChanged
  case policyChanged, policyDisabled, socketsChanged, associationChanged
  case expired, invalidProof, cancelled, permissionDenied, protectedProcess
  case unsupportedCapability, targetExited, listenersReleased, reoccupied, stillRunning
  case queryFailed, signalFailed, serviceFailed, timedOut, unverified, busy, invalidRequest
}

public enum PortAuditAssociationID: String, Codable, Sendable { case dsh }

/// No argv, environment, paths, command output or arbitrary diagnostic strings.
/// The digest is produced from the verified native identity, never from raw arguments.
public struct PortAuditEvent: Codable, Equatable, Sendable {
  public let operationID: UUID
  public let timestamp: Date
  public let action: PortAuditAction
  public let ports: [UInt16]
  public let pid: Int32
  public let identityDigest: String?
  public let associationID: PortAuditAssociationID?
  public let stage: PortAuditStage
  public let outcome: PortAuditOutcome
  public let reason: PortAuditReason
  public let durationMs: Int

  public init(
    operationID: UUID, timestamp: Date, action: PortAuditAction, ports: [UInt16], pid: Int32,
    identityDigest: String?, associationID: PortAuditAssociationID? = nil,
    stage: PortAuditStage, outcome: PortAuditOutcome, reason: PortAuditReason, durationMs: Int
  ) {
    self.operationID = operationID
    self.timestamp = timestamp
    self.action = action
    self.ports = ports
    self.pid = pid
    self.identityDigest = identityDigest
    self.associationID = associationID
    self.stage = stage
    self.outcome = outcome
    self.reason = reason
    self.durationMs = durationMs
  }

  var isValid: Bool {
    guard timestamp.timeIntervalSince1970.isFinite, pid > 0, durationMs >= 0,
      !ports.contains(0), Set(ports).count == ports.count
    else { return false }
    if let identityDigest {
      guard identityDigest.utf8.count == 64,
        identityDigest.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) })
      else { return false }
    }
    if action == .serviceStop && associationID != .dsh { return false }
    if action == .forceKill {
      // No supported identity-bound force capability ships in this version.
      return stage == .result && outcome == .refused && reason == .unsupportedCapability
    }
    switch stage {
    case .intent:
      return pid > 1 && identityDigest != nil && !ports.isEmpty
        && outcome == .pending && reason == .confirmed
    case .result:
      guard outcome != .pending else { return false }
      if [.succeeded, .timedOut, .unverified].contains(outcome) {
        return pid > 1 && identityDigest != nil && !ports.isEmpty
      }
      return true
    }
  }

  private enum CodingKeys: String, CodingKey, CaseIterable {
    case recordType, schemaVersion, operationID, timestamp, action, ports, pid
    case identityDigest, associationID, stage, outcome, reason, durationMs
  }

  public init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    guard CodingKeys.allCases.allSatisfy(container.contains),
      try container.decode(String.self, forKey: .recordType) == "portAudit",
      try container.decode(Int.self, forKey: .schemaVersion) == 1
    else {
      throw DecodingError.dataCorrupted(
        .init(codingPath: decoder.codingPath, debugDescription: "Invalid Ports audit envelope"))
    }
    self.init(
      operationID: try container.decode(UUID.self, forKey: .operationID),
      timestamp: try container.decode(Date.self, forKey: .timestamp),
      action: try container.decode(PortAuditAction.self, forKey: .action),
      ports: try container.decode([UInt16].self, forKey: .ports),
      pid: try container.decode(Int32.self, forKey: .pid),
      identityDigest: try container.decodeIfPresent(String.self, forKey: .identityDigest),
      associationID: try container.decodeIfPresent(
        PortAuditAssociationID.self, forKey: .associationID),
      stage: try container.decode(PortAuditStage.self, forKey: .stage),
      outcome: try container.decode(PortAuditOutcome.self, forKey: .outcome),
      reason: try container.decode(PortAuditReason.self, forKey: .reason),
      durationMs: try container.decode(Int.self, forKey: .durationMs))
    guard isValid else {
      throw DecodingError.dataCorrupted(
        .init(codingPath: decoder.codingPath, debugDescription: "Invalid Ports audit event"))
    }
  }

  public func encode(to encoder: any Encoder) throws {
    guard isValid else {
      throw EncodingError.invalidValue(
        "Ports audit event",
        .init(codingPath: encoder.codingPath, debugDescription: "Invalid event"))
    }
    var container = encoder.container(keyedBy: CodingKeys.self)
    try container.encode("portAudit", forKey: .recordType)
    try container.encode(1, forKey: .schemaVersion)
    try container.encode(operationID, forKey: .operationID)
    try container.encode(timestamp, forKey: .timestamp)
    try container.encode(action, forKey: .action)
    try container.encode(ports, forKey: .ports)
    try container.encode(pid, forKey: .pid)
    if let identityDigest {
      try container.encode(identityDigest, forKey: .identityDigest)
    } else {
      try container.encodeNil(forKey: .identityDigest)
    }
    if let associationID {
      try container.encode(associationID, forKey: .associationID)
    } else {
      try container.encodeNil(forKey: .associationID)
    }
    try container.encode(stage, forKey: .stage)
    try container.encode(outcome, forKey: .outcome)
    try container.encode(reason, forKey: .reason)
    try container.encode(durationMs, forKey: .durationMs)
  }
}

public protocol PortAuditRecording: Sendable {
  /// Success means the whole newline-delimited record was written. It does not mean fsync.
  func append(_ event: PortAuditEvent) async throws
}
