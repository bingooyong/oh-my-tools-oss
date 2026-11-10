import Foundation
import Testing

@testable import DevPilotCore

private struct BrokerClock: DomainClock {
  let instant: Date
  func now() -> Date { instant }
}

private final class MutableBrokerClock: DomainClock, @unchecked Sendable {
  private let lock = NSLock()
  private var instant: Date

  init(_ instant: Date) { self.instant = instant }
  func now() -> Date { lock.withLock { instant } }
  func advance(to instant: Date) { lock.withLock { self.instant = instant } }
}

private actor IdentityFixture: IdentityProviding {
  private var value: ProcessIdentity
  private var blocked = false
  private var lookupStarted = false
  private var waiter: CheckedContinuation<Void, Never>?
  private var observers: [CheckedContinuation<Void, Never>] = []

  init(_ identity: ProcessIdentity) { value = identity }
  func replace(_ identity: ProcessIdentity) { value = identity }
  func block() { blocked = true }
  func waitForLookup() async {
    if lookupStarted { return }
    await withCheckedContinuation { observers.append($0) }
  }
  func release() {
    blocked = false
    waiter?.resume()
    waiter = nil
  }
  func identity(for pid: Int32) async throws -> ProcessIdentity {
    lookupStarted = true
    for observer in observers { observer.resume() }
    observers.removeAll()
    if blocked { await withCheckedContinuation { waiter = $0 } }
    return value
  }
}

@Suite("Launch authorization broker", .timeLimit(.minutes(1)))
struct LaunchAuthorizationBrokerTests {
  private let issuedAt = Date(timeIntervalSince1970: 1_800_000_000)
  private let appInstanceID = UUID(uuidString: "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE")!
  private let operationID = UUID(uuidString: "11111111-2222-3333-4444-555555555555")!
  private let digest = ConfigurationDigest(rawValue: "fixture-config")

  private func peer(
    pid: Int32 = 42, uid: UInt32 = 501, startedAt: Date? = nil,
    executable: String = "/usr/bin/fixture", cwd: String? = "/tmp"
  ) -> ProcessIdentity {
    ProcessIdentity(
      pid: pid, uid: uid, startedAt: startedAt ?? issuedAt.addingTimeInterval(-60),
      executableURL: URL(fileURLWithPath: executable),
      workingDirectoryURL: cwd.map { URL(fileURLWithPath: $0) })
  }

  private func authorization(
    app: UUID? = nil, operation: UUID? = nil, service: String = "fixture.web",
    config: ConfigurationDigest? = nil, nonce: Data? = nil, issued: Date? = nil
  ) throws -> LaunchAuthorization {
    let start = issued ?? issuedAt
    return try LaunchAuthorization(
      appInstanceID: app ?? appInstanceID, operationID: operation ?? operationID,
      serviceID: service, configDigest: config ?? digest, issuedAt: start,
      expiresAt: start.addingTimeInterval(30), nonce: nonce ?? Data(repeating: 0xA5, count: 32))
  }

  private func makeBroker(
    at: Date? = nil, maxPending: Int = 128, maxConsumed: Int = 1_024
  ) -> (LaunchAuthorizationBroker, IdentityFixture, ProcessIdentity) {
    let expected = peer()
    let provider = IdentityFixture(expected)
    let broker = LaunchAuthorizationBroker(
      appInstanceID: appInstanceID, configDigest: digest, identityProvider: provider,
      clock: BrokerClock(instant: at ?? issuedAt.addingTimeInterval(1)),
      maxPending: maxPending, maxConsumed: maxConsumed)
    return (broker, provider, expected)
  }

  @Test func validAuthorizationIsConsumedOnce() async throws {
    let (broker, _, expected) = makeBroker()
    let token = try authorization()
    try await broker.register(token, peer: expected)
    try await broker.consume(token, peer: expected, configDigest: digest)
    #expect(await broker.pendingOperationIDs().isEmpty)
    await #expect(throws: LaunchAuthorizationError.replayed) {
      try await broker.consume(token, peer: expected, configDigest: digest)
    }
    await #expect(throws: LaunchAuthorizationError.replayed) {
      try await broker.register(token, peer: expected)
    }
  }

  @Test func concurrentConsumersHaveOneWinner() async throws {
    let (broker, _, expected) = makeBroker()
    let token = try authorization()
    try await broker.register(token, peer: expected)
    let successes = await withTaskGroup(of: Bool.self, returning: Int.self) { group in
      for _ in 0..<8 {
        group.addTask {
          do {
            try await broker.consume(token, peer: expected, configDigest: self.digest)
            return true
          } catch { return false }
        }
      }
      var count = 0
      for await accepted in group where accepted { count += 1 }
      return count
    }
    #expect(successes == 1)
  }

  @Test func allFreshPeerFieldsMustMatch() async throws {
    let changedPeers = [
      peer(pid: 43), peer(uid: 502), peer(startedAt: issuedAt.addingTimeInterval(1)),
      peer(executable: "/usr/bin/replaced"), peer(cwd: "/var"), peer(cwd: nil),
    ]
    for changed in changedPeers {
      let (broker, provider, expected) = makeBroker()
      let token = try authorization()
      try await broker.register(token, peer: expected)
      await provider.replace(changed)
      await #expect(throws: LaunchAuthorizationError.peerIdentityInvalid) {
        try await broker.consume(token, peer: expected, configDigest: digest)
      }
      #expect(await broker.pendingOperationIDs() == [operationID])
    }
  }

  @Test func configChangeRevokesEvenWhenDigestIsRestored() async throws {
    let (broker, _, expected) = makeBroker()
    let token = try authorization()
    try await broker.register(token, peer: expected)
    try await broker.updateConfigDigest(ConfigurationDigest(rawValue: "changed"))
    try await broker.updateConfigDigest(digest)
    await #expect(throws: LaunchAuthorizationError.configMismatch) {
      try await broker.consume(token, peer: expected, configDigest: digest)
    }
    await #expect(throws: LaunchAuthorizationError.replayed) {
      try await broker.register(token, peer: expected)
    }
  }

  @Test func closeInvalidatesPendingDuringIdentityAwait() async throws {
    let (broker, provider, expected) = makeBroker()
    let token = try authorization()
    try await broker.register(token, peer: expected)
    await provider.block()
    let consuming = Task { try await broker.consume(token, peer: expected, configDigest: digest) }
    await provider.waitForLookup()
    await broker.close()
    await provider.release()
    await #expect(throws: LaunchAuthorizationError.closed) { try await consuming.value }
    #expect(await broker.pendingOperationIDs().isEmpty)
  }

  @Test func configurationUpdateDuringLookupCannotBeUndone() async throws {
    let (broker, provider, expected) = makeBroker()
    let token = try authorization()
    try await broker.register(token, peer: expected)
    await provider.block()
    let consuming = Task { try await broker.consume(token, peer: expected, configDigest: digest) }
    await provider.waitForLookup()
    try await broker.updateConfigDigest(ConfigurationDigest(rawValue: "changed"))
    try await broker.updateConfigDigest(digest)
    await provider.release()
    await #expect(throws: LaunchAuthorizationError.configMismatch) { try await consuming.value }
  }

  @Test func authorizationExpiringDuringIdentityLookupIsRejected() async throws {
    let expected = peer()
    let provider = IdentityFixture(expected)
    let clock = MutableBrokerClock(issuedAt.addingTimeInterval(1))
    let broker = LaunchAuthorizationBroker(
      appInstanceID: appInstanceID, configDigest: digest, identityProvider: provider, clock: clock)
    let token = try authorization()
    try await broker.register(token, peer: expected)
    await provider.block()
    let consuming = Task { try await broker.consume(token, peer: expected, configDigest: digest) }
    await provider.waitForLookup()
    clock.advance(to: token.expiresAt)
    await provider.release()
    await #expect(throws: LaunchAuthorizationError.expired) { try await consuming.value }
    #expect(await broker.pendingOperationIDs() == [operationID])
  }

  @Test func rejectsOldInstanceNonceServiceAndOperationChanges() async throws {
    let (broker, _, expected) = makeBroker()
    let token = try authorization()
    try await broker.register(token, peer: expected)
    await #expect(throws: LaunchAuthorizationError.appInstanceMismatch) {
      try await broker.consume(
        try authorization(app: UUID()), peer: expected, configDigest: digest)
    }
    for changed in [
      try authorization(nonce: Data(repeating: 0xB6, count: 32)),
      try authorization(service: "another.web"),
      try authorization(issued: issuedAt.addingTimeInterval(-1)),
    ] {
      await #expect(throws: LaunchAuthorizationError.authorizationMismatch) {
        try await broker.consume(changed, peer: expected, configDigest: digest)
      }
    }
    await #expect(throws: LaunchAuthorizationError.unknownOperation) {
      try await broker.consume(
        try authorization(operation: UUID()), peer: expected, configDigest: digest)
    }
    await #expect(throws: LaunchAuthorizationError.configMismatch) {
      try await broker.consume(
        token, peer: expected, configDigest: ConfigurationDigest(rawValue: "caller-supplied"))
    }
    await #expect(throws: LaunchAuthorizationError.peerIdentityInvalid) {
      try await broker.consume(token, peer: peer(pid: 43), configDigest: digest)
    }
    #expect(await broker.pendingOperationIDs() == [operationID])
  }

  @Test func invalidPeerAndExpiredOrFutureAuthorizationAreRejected() async throws {
    for invalid in [peer(pid: 0), peer(uid: 0), peer(cwd: nil), peer(startedAt: .distantFuture)] {
      let (broker, _, _) = makeBroker()
      await #expect(throws: LaunchAuthorizationError.peerIdentityInvalid) {
        try await broker.register(try authorization(), peer: invalid)
      }
      #expect(await broker.pendingOperationIDs().isEmpty)
    }
    for now in [issuedAt.addingTimeInterval(-1), issuedAt.addingTimeInterval(30)] {
      let (broker, _, expected) = makeBroker(at: now)
      let token = try authorization()
      try await broker.register(token, peer: expected)
      await #expect(throws: LaunchAuthorizationError.expired) {
        try await broker.consume(token, peer: expected, configDigest: digest)
      }
    }
  }

  @Test func nonFiniteClockCannotIssue() async throws {
    let (broker, _, expected) = makeBroker(at: Date(timeIntervalSince1970: .nan))
    await #expect(throws: LaunchAuthorizationError.expired) {
      try await broker.issue(operationID: UUID(), serviceID: "fixture.web", peer: expected)
    }
  }

  @Test func peerPathsMustBeLocalAbsoluteFileURLs() async throws {
    let (broker, _, expected) = makeBroker()
    let invalidURLs = [
      URL(string: "file://remote.invalid/tmp/fixture")!,
      URL(string: "file:///tmp/fixture?query=value")!,
      URL(string: "file:///tmp/fixture#fragment")!,
      URL(string: "file:///tmp/fixture%00suffix")!,
    ]
    for invalidURL in invalidURLs {
      let identities = [
        ProcessIdentity(
          pid: expected.pid, uid: expected.uid, startedAt: expected.startedAt,
          executableURL: invalidURL, workingDirectoryURL: expected.workingDirectoryURL),
        ProcessIdentity(
          pid: expected.pid, uid: expected.uid, startedAt: expected.startedAt,
          executableURL: expected.executableURL, workingDirectoryURL: invalidURL),
      ]
      for identity in identities {
        await #expect(throws: LaunchAuthorizationError.peerIdentityInvalid) {
          try await broker.register(try authorization(), peer: identity)
        }
      }
    }
    #expect(await broker.pendingOperationIDs().isEmpty)
  }

  @Test func capacityNeverEvictsReplayProtection() async throws {
    let (broker, _, expected) = makeBroker(maxPending: 1, maxConsumed: 1)
    let token = try authorization()
    try await broker.register(token, peer: expected)
    await #expect(throws: LaunchAuthorizationError.capacityExceeded) {
      try await broker.register(try authorization(operation: UUID()), peer: expected)
    }
    try await broker.consume(token, peer: expected, configDigest: digest)
    await #expect(throws: LaunchAuthorizationError.capacityExceeded) {
      try await broker.register(try authorization(operation: UUID()), peer: expected)
    }
    await #expect(throws: LaunchAuthorizationError.replayed) {
      try await broker.consume(token, peer: expected, configDigest: digest)
    }
  }

  @Test func issueGeneratesNonceAndNewInstanceRejectsOldToken() async throws {
    let (broker, _, expected) = makeBroker()
    let first = try await broker.issue(
      operationID: UUID(), serviceID: "fixture.web", peer: expected)
    let second = try await broker.issue(
      operationID: UUID(), serviceID: "fixture.web", peer: expected)
    #expect(first.nonce.count == 32)
    #expect(second.nonce.count == 32)
    #expect(first.nonce != second.nonce)
    let restarted = LaunchAuthorizationBroker(
      appInstanceID: UUID(), configDigest: digest, identityProvider: IdentityFixture(expected),
      clock: BrokerClock(instant: issuedAt.addingTimeInterval(1)))
    await #expect(throws: LaunchAuthorizationError.appInstanceMismatch) {
      try await restarted.consume(first, peer: expected, configDigest: digest)
    }
  }
}
