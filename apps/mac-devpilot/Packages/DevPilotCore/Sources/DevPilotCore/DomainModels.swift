import Foundation

public enum ServiceKind: String, Codable, CaseIterable, Sendable {
  case colima, tmuxProcess
}

public struct ServiceDefinition: Identifiable, Equatable, Sendable {
  public let id: String
  public let name: String
  public let enabled: Bool
  public let config: ServiceConfiguration
  public var kind: ServiceKind { config.kind }

  public init(id: String, name: String, enabled: Bool = true, config: ServiceConfiguration) {
    self.id = id
    self.name = name
    self.enabled = enabled
    self.config = config
  }
}

public enum ServiceStatus: String, Codable, CaseIterable, Sendable {
  case reconciling, unknown, notInstalled, stopped, starting, running
  case unhealthy, stopping, failed, broken, external, portConflict
}

public enum ServiceAction: String, Codable, CaseIterable, Sendable {
  case start, stop, restart, refresh, openWeb, logs, details
}

/// Stable, non-sensitive diagnostics. Raw command output is handled separately by the journal.
public enum DomainError: String, Error, Codable, Sendable {
  case notObserved, missingTool, queryFailed, malformedOutput, timedOut, cancelled
  case unsupportedAction, invalidRequest, ownershipMismatch, contradictoryEvidence
}

public enum Observation<Value: Equatable & Sendable>: Equatable, Sendable {
  case value(Value)
  case unavailable(DomainError)

  public var error: DomainError? {
    if case .unavailable(let error) = self { error } else { nil }
  }
}

public enum ToolAvailability: String, Codable, Sendable { case available, missing }
public enum ColimaState: String, Codable, CaseIterable, Sendable {
  case running, stopped, starting, stopping, broken
}
public enum ListenerState: String, Codable, CaseIterable, Sendable {
  case absent, managed, external, unverified
}
public enum HTTPHealthState: String, Codable, CaseIterable, Sendable {
  case healthy, unhealthy, notChecked
}

/// A verdict is scoped to the action that was verified. It is never a general signal authorization.
public enum OwnershipVerdict: String, Codable, CaseIterable, Sendable {
  case managed, stale, external, insufficient, conflicting
}

public struct ProbeEvidence: Equatable, Sendable {
  public let tool: Observation<ToolAvailability>
  public let colima: Observation<ColimaState>
  public let session: Observation<Bool>
  public let ownership: Observation<OwnershipVerdict>
  public let listener: Observation<ListenerState>
  public let health: Observation<HTTPHealthState>

  public init(
    tool: Observation<ToolAvailability> = .unavailable(.notObserved),
    colima: Observation<ColimaState> = .unavailable(.notObserved),
    session: Observation<Bool> = .unavailable(.notObserved),
    ownership: Observation<OwnershipVerdict> = .unavailable(.notObserved),
    listener: Observation<ListenerState> = .unavailable(.notObserved),
    health: Observation<HTTPHealthState> = .unavailable(.notObserved)
  ) {
    self.tool = tool
    self.colima = colima
    self.session = session
    self.ownership = ownership
    self.listener = listener
    self.health = health
  }
}

public struct ProbeResult: Equatable, Sendable {
  public let status: ServiceStatus
  public let evidence: ProbeEvidence
  public let checkedAt: Date
  public let error: DomainError?
}

public struct ServiceSnapshot: Equatable, Sendable {
  public let serviceID: String
  public let service: ServiceDefinition?
  public let probe: ProbeResult?
  public var status: ServiceStatus { probe?.status ?? .reconciling }

  public init(service: ServiceDefinition, probe: ProbeResult) {
    serviceID = service.id
    self.service = service
    self.probe = probe
  }

  private init(serviceID: String) {
    self.serviceID = serviceID
    service = nil
    probe = nil
  }

  public static func reconciling(serviceID: String) -> Self { Self(serviceID: serviceID) }
}

public enum LifecyclePhase: Equatable, Sendable {
  case idle
  case starting(deadline: Date)
  case stopping
}

public enum OperationOutcome: Equatable, Sendable {
  case succeeded(exitCode: Int32?)
  case failed(DomainError)
  case cancelled
}

public struct OperationRecord: Identifiable, Equatable, Sendable {
  public let id: UUID
  public let serviceID: String
  public let action: ServiceAction
  public let configDigest: ConfigurationDigest
  public let requestedAt: Date
}

public struct OperationResult: Equatable, Sendable {
  public let operation: OperationRecord
  public let outcome: OperationOutcome
  public let finishedAt: Date
}

public protocol DomainClock: Sendable {
  func now() -> Date
}

public struct SystemDomainClock: DomainClock {
  public init() {}
  public func now() -> Date { Date() }
}

/// DTO only. DP-05's live broker must atomically consume it after checking peer identity.
/// Encoding a request or matching a digest never grants permission to spawn.
public struct LaunchAuthorization: Codable, Equatable, Sendable, CustomDebugStringConvertible {
  public let appInstanceID: UUID
  public let operationID: UUID
  public let serviceID: String
  public var action: ServiceAction { .start }
  public let configDigest: ConfigurationDigest
  public let issuedAt: Date
  public let expiresAt: Date
  public let nonce: Data
  public var debugDescription: String { "LaunchAuthorization(<redacted>)" }

  public init(
    appInstanceID: UUID, operationID: UUID, serviceID: String, configDigest: ConfigurationDigest,
    issuedAt: Date, expiresAt: Date, nonce: Data
  ) throws {
    let lifetime = expiresAt.timeIntervalSince(issuedAt)
    guard lifetime > 0, lifetime <= 30, nonce.count == 32, !serviceID.isEmpty else {
      throw DomainError.invalidRequest
    }
    self.appInstanceID = appInstanceID
    self.operationID = operationID
    self.serviceID = serviceID
    self.configDigest = configDigest
    self.issuedAt = issuedAt
    self.expiresAt = expiresAt
    self.nonce = nonce
  }

  private enum CodingKeys: String, CodingKey {
    case appInstanceID, operationID, serviceID, action, configDigest, issuedAt, expiresAt, nonce
  }

  public init(from decoder: Decoder) throws {
    let values = try decoder.container(keyedBy: CodingKeys.self)
    guard try values.decode(ServiceAction.self, forKey: .action) == .start else {
      throw DomainError.invalidRequest
    }
    try self.init(
      appInstanceID: values.decode(UUID.self, forKey: .appInstanceID),
      operationID: values.decode(UUID.self, forKey: .operationID),
      serviceID: values.decode(String.self, forKey: .serviceID),
      configDigest: values.decode(ConfigurationDigest.self, forKey: .configDigest),
      issuedAt: values.decode(Date.self, forKey: .issuedAt),
      expiresAt: values.decode(Date.self, forKey: .expiresAt),
      nonce: values.decode(Data.self, forKey: .nonce))
  }

  public func encode(to encoder: Encoder) throws {
    var values = encoder.container(keyedBy: CodingKeys.self)
    try values.encode(appInstanceID, forKey: .appInstanceID)
    try values.encode(operationID, forKey: .operationID)
    try values.encode(serviceID, forKey: .serviceID)
    try values.encode(action, forKey: .action)
    try values.encode(configDigest, forKey: .configDigest)
    try values.encode(issuedAt, forKey: .issuedAt)
    try values.encode(expiresAt, forKey: .expiresAt)
    try values.encode(nonce, forKey: .nonce)
  }
}
