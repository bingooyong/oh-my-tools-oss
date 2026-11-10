import Foundation

public enum LaunchAuthorizationError: Error, Equatable, Sendable {
  case unknownOperation
  case expired
  case appInstanceMismatch
  case configMismatch
  case peerIdentityInvalid
  case authorizationMismatch
  case replayed
  case closed
  case capacityExceeded
}

private struct PendingLaunch: Sendable {
  let authorization: LaunchAuthorization
  let peer: ProcessIdentity
}

/// In-memory, single-use launch authorizations owned by one App instance.
///
/// This is the Core side of the handshake. It deliberately does not deserialize a
/// peer identity from an untrusted request: the caller supplies a claimed PID and
/// the injected identity provider re-reads its complete live fingerprint before the
/// authorization is consumed. A future Runner transport must obtain that PID from
/// its local peer credentials and pass the same proof through this actor.
public actor LaunchAuthorizationBroker: LaunchAuthorizationConsuming {
  public let appInstanceID: UUID

  private let clock: any DomainClock
  private let identityProvider: any IdentityProviding
  private let maxPending: Int
  private let maxConsumed: Int
  private var currentConfigDigest: ConfigurationDigest
  private var pending: [UUID: PendingLaunch] = [:]
  private var consumed: Set<UUID> = []
  private var revoked: Set<UUID> = []
  private var isClosed = false

  public init(
    appInstanceID: UUID,
    configDigest: ConfigurationDigest,
    identityProvider: any IdentityProviding,
    clock: any DomainClock = SystemDomainClock(),
    maxPending: Int = 128,
    maxConsumed: Int = 1_024
  ) {
    self.appInstanceID = appInstanceID
    self.currentConfigDigest = configDigest
    self.identityProvider = identityProvider
    self.clock = clock
    self.maxPending = max(0, min(maxPending, 1_024))
    self.maxConsumed = max(0, min(maxConsumed, 65_536))
  }

  /// Register an authorization only after the App has approved the exact peer.
  public func register(_ authorization: LaunchAuthorization, peer: ProcessIdentity) throws {
    guard !isClosed else { throw LaunchAuthorizationError.closed }
    try validate(authorization)
    try validate(peer)
    guard authorization.appInstanceID == appInstanceID else {
      throw LaunchAuthorizationError.appInstanceMismatch
    }
    guard authorization.configDigest == currentConfigDigest else {
      throw LaunchAuthorizationError.configMismatch
    }
    guard pending[authorization.operationID] == nil,
      !consumed.contains(authorization.operationID), !revoked.contains(authorization.operationID)
    else { throw LaunchAuthorizationError.replayed }
    // Reserve history space now; revoke/consume never needs to evict an old ID.
    guard pending.count < maxPending,
      pending.count + consumed.count + revoked.count < maxConsumed
    else { throw LaunchAuthorizationError.capacityExceeded }
    pending[authorization.operationID] = PendingLaunch(authorization: authorization, peer: peer)
  }

  /// Issue and register a fresh authorization for a complete peer.
  @discardableResult
  public func issue(
    operationID: UUID, serviceID: String, peer: ProcessIdentity, lifetime: TimeInterval = 30
  ) throws -> LaunchAuthorization {
    guard lifetime > 0, lifetime <= 30, lifetime.isFinite else {
      throw LaunchAuthorizationError.expired
    }
    let issuedAt = clock.now()
    guard issuedAt.timeIntervalSince1970.isFinite else {
      throw LaunchAuthorizationError.expired
    }
    var generator = SystemRandomNumberGenerator()
    let nonce = Data(
      (0..<32).map { _ in UInt8.random(in: UInt8.min...UInt8.max, using: &generator) })
    let authorization = try LaunchAuthorization(
      appInstanceID: appInstanceID, operationID: operationID, serviceID: serviceID,
      configDigest: currentConfigDigest, issuedAt: issuedAt,
      expiresAt: issuedAt.addingTimeInterval(lifetime), nonce: nonce)
    try register(authorization, peer: peer)
    return authorization
  }

  /// A configuration update invalidates all pending actions permanently. Restoring
  /// the previous digest does not restore an authorization that was already revoked.
  public func updateConfigDigest(_ digest: ConfigurationDigest) throws {
    guard !isClosed else { throw LaunchAuthorizationError.closed }
    currentConfigDigest = digest
    for operationID in pending.keys { revoked.insert(operationID) }
    pending.removeAll(keepingCapacity: true)
  }

  /// App shutdown invalidates all unconsumed actions. Already-running services are
  /// intentionally outside this broker and remain untouched.
  public func close() {
    guard !isClosed else { return }
    for operationID in pending.keys { revoked.insert(operationID) }
    pending.removeAll(keepingCapacity: false)
    isClosed = true
  }

  public func consume(
    _ authorization: LaunchAuthorization, peer: ProcessIdentity, configDigest: ConfigurationDigest
  ) async throws {
    guard !isClosed else { throw LaunchAuthorizationError.closed }
    try validate(authorization)
    try validate(peer)
    guard authorization.appInstanceID == appInstanceID else {
      throw LaunchAuthorizationError.appInstanceMismatch
    }
    guard authorization.configDigest == configDigest,
      authorization.configDigest == currentConfigDigest
    else { throw LaunchAuthorizationError.configMismatch }
    guard let registered = pending[authorization.operationID] else {
      if consumed.contains(authorization.operationID) { throw LaunchAuthorizationError.replayed }
      if revoked.contains(authorization.operationID) {
        throw LaunchAuthorizationError.configMismatch
      }
      throw LaunchAuthorizationError.unknownOperation
    }
    guard registered.authorization == authorization else {
      throw LaunchAuthorizationError.authorizationMismatch
    }
    guard registered.peer == peer else { throw LaunchAuthorizationError.peerIdentityInvalid }
    let now = clock.now()
    guard now >= authorization.issuedAt, now < authorization.expiresAt else {
      throw LaunchAuthorizationError.expired
    }

    // This await deliberately permits config updates/close to race. All state is
    // rechecked after the fresh OS identity lookup before the token is removed.
    let freshPeer: ProcessIdentity
    do {
      freshPeer = try await identityProvider.identity(for: peer.pid)
    } catch {
      throw LaunchAuthorizationError.peerIdentityInvalid
    }
    guard freshPeer == peer else { throw LaunchAuthorizationError.peerIdentityInvalid }
    guard !isClosed, authorization.configDigest == currentConfigDigest,
      let latest = pending[authorization.operationID], latest.authorization == authorization,
      latest.peer == freshPeer
    else {
      if isClosed { throw LaunchAuthorizationError.closed }
      if revoked.contains(authorization.operationID) {
        throw LaunchAuthorizationError.configMismatch
      }
      if consumed.contains(authorization.operationID) { throw LaunchAuthorizationError.replayed }
      throw LaunchAuthorizationError.authorizationMismatch
    }
    let checkedAt = clock.now()
    guard checkedAt >= authorization.issuedAt, checkedAt < authorization.expiresAt else {
      throw LaunchAuthorizationError.expired
    }
    pending.removeValue(forKey: authorization.operationID)
    consumed.insert(authorization.operationID)
  }

  public func pendingOperationIDs() -> Set<UUID> { Set(pending.keys) }
  public func isAuthorizationClosed() -> Bool { isClosed }

  private func validate(_ authorization: LaunchAuthorization) throws {
    let issued = authorization.issuedAt.timeIntervalSince1970
    let expires = authorization.expiresAt.timeIntervalSince1970
    guard issued.isFinite, expires.isFinite, expires > issued,
      expires - issued <= 30, authorization.nonce.count == 32,
      (1...128).contains(authorization.serviceID.utf8.count),
      authorization.serviceID.utf8.allSatisfy({
        $0 == 45 || $0 == 46 || $0 == 95 || (48...57).contains($0)
          || (65...90).contains($0) || (97...122).contains($0)
      }),
      (1...128).contains(authorization.configDigest.rawValue.utf8.count)
    else { throw LaunchAuthorizationError.authorizationMismatch }
  }

  private func validate(_ peer: ProcessIdentity) throws {
    guard peer.pid > 0, peer.uid > 0, peer.startedAt.timeIntervalSince1970.isFinite,
      peer.startedAt.timeIntervalSince1970 > 0, peer.startedAt <= clock.now(),
      PathResolver.isAbsoluteFileURL(peer.executableURL),
      let workingDirectory = peer.workingDirectoryURL,
      PathResolver.isAbsoluteFileURL(workingDirectory)
    else { throw LaunchAuthorizationError.peerIdentityInvalid }
  }
}
