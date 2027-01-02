import Foundation
import os

public enum CompanionRisk: Int, CaseIterable, Comparable, Codable, Sendable {
  case r0ReadOnly, r1Reversible, r2Irreversible, r3RedLine
  public static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
}

public enum CompanionOperation: Sendable {
  case read, reminder, reversibleLocalChange, externalWrite, delete, script, unknown
  case payment, authentication, changeSecurity, untrustedInstruction
}

public enum CompanionRiskClassifier {
  public enum Disposition: Equatable, Sendable {
    case run, requireClick, manualTakeover, reject
  }

  public static func classifyRule(_ action: CompanionOperation) -> CompanionRisk {
    switch action {
    case .read, .reminder: .r0ReadOnly
    case .reversibleLocalChange: .r1Reversible
    case .externalWrite, .delete, .script, .unknown: .r2Irreversible
    case .payment, .authentication, .changeSecurity, .untrustedInstruction: .r3RedLine
    }
  }

  public static func disposition(
    _ action: CompanionOperation, hint: CompanionRisk?, unattended: Bool,
    approvedTemplate: Bool, stopped: Bool = false
  ) -> Disposition {
    guard !stopped else { return .reject }
    switch max(classifyRule(action), hint ?? .r0ReadOnly) {
    case .r0ReadOnly: return unattended && !approvedTemplate ? .reject : .run
    case .r1Reversible: return !unattended && approvedTemplate ? .run : .requireClick
    case .r2Irreversible: return .requireClick
    case .r3RedLine: return .manualTakeover
    }
  }
}

public enum DataSourceKind: String, Codable, Sendable {
  case localFiles = "local_files"
  case obsidian, email, wechat, wecom
  case webSearch = "web_search"
}

public enum DataPrivacyTier: Int, Comparable, Codable, Sendable {
  case l0LocalOnly, l1RedactedSummary, l2CloudAllowed
  public static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
}

public enum EgressDestinationKind: String, CaseIterable, Codable, Sendable {
  case localLLM, cloudLLM, cloudRealtime, cloudTTS, webSearch, jevSystemOne, cronNotification
  case computerUseParams
}

public struct EgressEnvelope: Equatable, Sendable {
  public let session: CompanionSession.Snapshot
  public let destination: EgressDestinationKind
  public let targetTrustClass: GatewayTrustClass
  public let origins: Set<ActionOrigin>
  public let effectiveTier: DataPrivacyTier
  public let sourceConnectorIDs: Set<DataSourceKind>
  public let payloadUTF8Bytes: Int
  public var sessionID: UUID { session.sessionID }
  public var sessionTaintedByL0: Bool { session.tainted }
  public var redactionProofDigest: String? { nil }
  public var confirmationProposalID: UUID? { nil }

  public init(
    session: CompanionSession.Snapshot, destination: EgressDestinationKind,
    targetTrustClass: GatewayTrustClass, origins: Set<ActionOrigin>, tiers: [DataPrivacyTier],
    sourceConnectorIDs: Set<DataSourceKind> = [], payloadUTF8Bytes: Int
  ) {
    self.session = session
    self.destination = destination
    self.targetTrustClass = targetTrustClass
    self.origins = origins
    self.sourceConnectorIDs = sourceConnectorIDs
    self.payloadUTF8Bytes = payloadUTF8Bytes
    effectiveTier =
      session.tainted || !sourceConnectorIDs.isEmpty || origins != [.userLiteral]
      ? .l0LocalOnly : (tiers.min() ?? .l0LocalOnly)
  }

  public var allowsCloud: Bool {
    guard !session.stopped, !session.tainted, targetTrustClass == .publicCloud,
      effectiveTier == .l2CloudAllowed,
      (1...GatewayLimits.maxRequestBytes).contains(payloadUTF8Bytes)
    else { return false }
    return destination == .jevSystemOne || destination == .cloudLLM
  }
}

/// Serializes the last permission check with enqueueing the first HTTP byte. Disk writes
/// happen only on session transitions. A disabled companion never creates this object.
public final class CompanionSession: Sendable {
  public struct Snapshot: Equatable, Codable, Sendable {
    let schemaVersion: Int
    public let sessionID: UUID
    public fileprivate(set) var revision: UInt64
    public fileprivate(set) var tainted: Bool
    public fileprivate(set) var stopped: Bool
  }

  private struct State: Sendable {
    var snapshot: Snapshot
    var original: Data?
    var preserveOriginal: Bool
  }

  private let state: OSAllocatedUnfairLock<State>
  private let storage: CatalogPrivateDirectory?
  private static let file = "session.json"

  /// Without a directory this session is ephemeral and still requires explicit creation.
  public init(directory: URL? = nil) throws {
    let store = try directory.map { try CatalogPrivateDirectory(directory: $0) }
    storage = store
    let bytes = try store?.read(Self.file)
    var snapshot = Snapshot(
      schemaVersion: 1, sessionID: UUID(), revision: 0, tainted: true, stopped: false)
    var preserveOriginal = bytes != nil
    if let bytes, (try? CatalogJSONPreflight.validate(bytes, maximumBytes: 1024)) != nil,
      let saved = try? JSONDecoder().decode(Snapshot.self, from: bytes),
      saved.schemaVersion == 1, saved.revision < UInt64.max,
      let object = try? JSONSerialization.jsonObject(with: bytes) as? [String: Any],
      object.count == 5
    {
      snapshot = saved
      preserveOriginal = false
    }
    state = OSAllocatedUnfairLock(
      initialState: State(snapshot: snapshot, original: bytes, preserveOriginal: preserveOriginal))
  }

  public var snapshot: Snapshot { state.withLock { $0.snapshot } }

  public func startCleanSession() throws {
    try update { old in
      guard !old.stopped else { throw EgressGateError.staleApproval }
      old = Snapshot(
        schemaVersion: 1, sessionID: UUID(), revision: 0, tainted: false, stopped: false)
    }
  }

  /// Call before making private material visible to any prompt, including local history.
  public func markTainted() throws {
    try update { $0.tainted = true }
  }

  /// Invalidate outstanding send permissions without clearing the privacy floor.
  public func revoke() throws {
    try update(force: true) { _ in }
  }

  public func setStopped(_ stopped: Bool) throws {
    try update { $0.stopped = stopped }
  }

  private func update(force: Bool = false, _ change: @Sendable (inout Snapshot) throws -> Void)
    throws
  {
    try state.withLock { current in
      var next = current.snapshot
      try change(&next)
      guard force || next != current.snapshot else { return }
      do {
        guard next.revision < UInt64.max - 1 else { throw EgressGateError.staleApproval }
        next.revision += 1
        if let storage {
          let bytes = try JSONEncoder().encode(next)
          if current.preserveOriginal, let original = current.original {
            try storage.replace(
              original, named: "session-preserved-" + UUID().uuidString + ".json", expected: nil)
          }
          try storage.replace(bytes, named: Self.file, expected: current.original)
          current.original = bytes
          current.preserveOriginal = false
        }
        current.snapshot = next
      } catch {
        current.snapshot.tainted = true
        current.snapshot.stopped = true
        throw error
      }
    }
  }

  func authorize(
    _ expected: Snapshot, deadline: ContinuousClock.Instant? = nil, enqueue: @Sendable () -> Void
  ) throws {
    try state.withLock { state in
      guard state.snapshot == expected, !expected.tainted, !expected.stopped else {
        throw EgressGateError.staleApproval
      }
      try Task.checkCancellation()
      if let deadline, ContinuousClock.now >= deadline { throw GatewayTransportError.timedOut }
      enqueue()
    }
  }
}
