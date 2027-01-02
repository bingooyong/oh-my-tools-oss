import Darwin
import Foundation
import Testing

@testable import DevPilotCore

private let safetyPID: Int32 = 4242
private let safetyAppPID: Int32 = 900_001
private let safetyUID: UInt32 = 501

enum SafetyNativeChange: CaseIterable, Sendable {
  case birth, microsecond, realUID, effectiveUID, path, exited, unavailable, permission
}

enum SafetyPost: CaseIterable, Sendable {
  case exited, releasedAlive, stillRunning, reoccupied, wildcardReoccupied, differentAddress
  case partial, unknownIdentity, reusedPID, exitsDuringScan
}

/// Only synthetic metadata and a recording signal closure. No POSIX signal is sent.
private final class SafetyNative: NativeProcessMetadataInspecting, DomainClock, @unchecked Sendable
{
  private let lock = NSLock()
  private var change: SafetyNativeChange?
  private var date = Date(timeIntervalSince1970: 1_700_000_100)
  private var sent: [(Int32, Int32)] = []
  private var remainingReads: Int?
  private var delayedChange: SafetyNativeChange?
  private var delayedExpiry = false
  private var delayedCancellation = false
  private var parentPID: Int32 = 1
  private var ancestorUnavailable = false
  private var signalSucceeded = true
  let post: SafetyPost

  init(post: SafetyPost = .exited) { self.post = post }

  func now() -> Date { lock.withLock { date } }
  func expire() { lock.withLock { date.addTimeInterval(31) } }
  func mutate(_ value: SafetyNativeChange) { lock.withLock { change = value } }
  func mutateAfterReads(_ count: Int, to value: SafetyNativeChange) {
    lock.withLock {
      remainingReads = count
      delayedChange = value
    }
  }
  func expireAfterReads(_ count: Int, cancel: Bool) {
    lock.withLock {
      remainingReads = count
      delayedExpiry = !cancel
      delayedCancellation = cancel
    }
  }
  func setAncestor(_ pid: Int32, unavailable: Bool = false) {
    lock.withLock {
      parentPID = pid
      ancestorUnavailable = unavailable
    }
  }
  func failSignal() { lock.withLock { signalSucceeded = false } }
  var signals: [(Int32, Int32)] { lock.withLock { sent } }
  var didSignal: Bool { lock.withLock { !sent.isEmpty && signalSucceeded } }

  func send(_ pid: Int32, _ signal: Int32) -> Bool {
    lock.withLock {
      sent.append((pid, signal))
      guard signalSucceeded else { return false }
      switch post {
      case .exited, .reoccupied, .wildcardReoccupied, .differentAddress: change = .exited
      case .unknownIdentity: change = .unavailable
      case .reusedPID: change = .birth
      default: break
      }
      return true
    }
  }

  func stamp(for pid: Int32) throws -> NativeIdentityStamp {
    try lock.withLock {
      if pid == safetyPID, let count = remainingReads {
        remainingReads = count - 1
        if count == 1 {
          if delayedExpiry { date.addTimeInterval(31) }
          if delayedCancellation { withUnsafeCurrentTask { $0?.cancel() } }
          if let delayedChange { change = delayedChange }
          remainingReads = nil
        }
      }
      return try makeStamp(pid, mutation: pid == safetyPID ? change : nil)
    }
  }

  func originalStamp(_ pid: Int32 = safetyPID) -> NativeIdentityStamp {
    // Synthetic constructor cannot fail without a requested mutation.
    NativeIdentityStamp(
      pid: pid, realUID: safetyUID, effectiveUID: safetyUID, startSeconds: 1_700_000_000,
      startMicroseconds: 123, executableURL: URL(fileURLWithPath: "/synthetic/bin/helper"))
  }

  func metadata(for pid: Int32) throws -> NativeProcessMetadata {
    try lock.withLock {
      if ancestorUnavailable { throw ProcessDetailsIssue.unavailable }
      return NativeProcessMetadata(
        stamp: try makeStamp(pid, mutation: nil),
        parentPID: pid == safetyAppPID ? parentPID : 1,
        workingDirectoryURL: nil, workingDirectoryIssue: .workingDirectoryUnavailable)
    }
  }

  private func makeStamp(_ pid: Int32, mutation: SafetyNativeChange?) throws -> NativeIdentityStamp
  {
    switch mutation {
    case .exited: throw ProcessDetailsIssue.exited
    case .unavailable: throw ProcessDetailsIssue.unavailable
    case .permission: throw ProcessDetailsIssue.permissionDenied
    default: break
    }
    return NativeIdentityStamp(
      pid: pid, realUID: mutation == .realUID ? 502 : safetyUID,
      effectiveUID: mutation == .effectiveUID ? 502 : safetyUID,
      startSeconds: mutation == .birth ? 1_700_000_001 : 1_700_000_000,
      startMicroseconds: mutation == .microsecond ? 124 : 123,
      executableURL: URL(
        fileURLWithPath: mutation == .path ? "/synthetic/bin/replaced" : "/synthetic/bin/helper"))
  }
}

private enum SafetyMutation: Sendable {
  case native(SafetyNativeChange)
  case policyDisabled, policyRevision, policySameRevision
  case configuration, association, configurationSignature, service, sockets, socketUID
  case socketIdentity, partial, wrongScope, stale, expire, taskCancelled, finalNative
  case finalExpiry, finalCancellation
}

private actor SafetyWorld: PortInventoryProviding, KnownServiceResolving, PortAuditRecording {
  let native: SafetyNative
  private var settings: PortsPreferences
  private var revision = "v1"
  private var configuration = try? DshLaunchConfiguration(workingDirectory: "/synthetic/dsh")
  private var associationSignature = "unassociated-v1"
  private var configurationSignature = "configuration-v1"
  private var service = false
  private var extraSocket = false
  private var wrongUID = false
  private var wrongIdentity = false
  private var partial = false
  private var wrongScope = false
  private var stale = false
  private var generation: UInt64 = 0
  private var counts: [String: Int] = [:]
  private var mutation: (String, Int, SafetyMutation)?
  private var gated: (String, Int)?
  private var resumeGate: CheckedContinuation<Void, Never>?
  private var gateObserver: CheckedContinuation<Void, Never>?
  private var gateReached = false
  private var failIntent = false
  private var failResult = false
  private var transitionDone = false
  private(set) var events: [PortAuditEvent] = []
  private(set) var calls: [String] = []
  private(set) var pollDelays: [Duration] = []

  init(native: SafetyNative, enabled: Bool = true) {
    self.native = native
    var settings = PortsPreferences()
    settings.enableTermination = enabled
    settings.allowForceKill = true
    self.settings = settings
  }

  func arm(_ event: String, occurrence: Int = 1, mutation: SafetyMutation) {
    counts[event] = 0
    self.mutation = (event, occurrence, mutation)
  }
  func gate(_ event: String, occurrence: Int = 1) {
    counts[event] = 0
    gated = (event, occurrence)
    gateReached = false
  }
  func awaitGate() async {
    if gateReached { return }
    await withCheckedContinuation { gateObserver = $0 }
  }
  func release() {
    resumeGate?.resume()
    resumeGate = nil
  }
  func configureAuditFailure(intent: Bool = false, result: Bool = false) {
    failIntent = intent
    failResult = result
  }
  func protectPort() { settings.protectedPorts = [37_421] }
  func count(_ event: String) -> Int { counts[event, default: 0] }

  func sleepForPoll(_ delay: Duration, grace: Duration) async throws {
    pollDelays.append(delay)
    // Allow one normal retry, then simulate a timer resuming after the deadline.
    // A third sleep would mean the terminator kept polling after expiry.
    switch pollDelays.count {
    case 1: try await Task.sleep(for: delay)
    case 2: try await Task.sleep(for: grace)
    default: throw CancellationError()
    }
  }

  func policy() async -> PortsPolicySnapshot {
    await step("policy")
    return PortsPolicySnapshot(settings: settings, revision: revision, isValid: true)
  }
  func config() async -> DshLaunchConfiguration? {
    await step("configuration")
    return configuration
  }
  func snapshot(refresh: Bool, scope: PortScanScope) async -> PortScanSnapshot {
    Issue.record("Safety action must use a fresh barrier")
    return await freshSnapshot(scope: scope)
  }
  func freshSnapshot(scope: PortScanScope) async -> PortScanSnapshot {
    let isPort: Bool
    if case .port = scope { isPort = true } else { isPort = false }
    await step(isPort ? "scan.port" : "scan.process")
    generation += 1
    let observedScope = wrongScope ? PortScanScope.allVisible : scope
    let pid: Int32
    if case .process(let value) = scope { pid = value } else { pid = safetyPID }
    var sockets = [
      socket(pid: pid, port: 37_421, fd: "7"), socket(pid: pid, port: 37_422, fd: "8"),
    ]
    if extraSocket { sockets.append(socket(pid: pid, port: 37_423, fd: "9")) }
    if native.didSignal {
      switch native.post {
      case .stillRunning: break
      case .reoccupied, .wildcardReoccupied:
        sockets =
          isPort
          ? [
            socket(pid: 5252, port: 37_421, fd: "10", wildcard: native.post == .wildcardReoccupied)
          ] : []
      case .reusedPID:
        sockets = [socket(pid: safetyPID, port: 37_421, fd: "10")]
      case .differentAddress:
        sockets = isPort ? [socket(pid: 5252, port: 37_421, fd: "10", otherAddress: true)] : []
      case .exitsDuringScan:
        if !isPort && !transitionDone {
          transitionDone = true
          native.mutate(.exited)
        } else {
          sockets = []
        }
      default: sockets = []
      }
    }
    if case .port(let port) = scope { sockets = sockets.filter { $0.port == port } }
    let isPartial = partial || (native.didSignal && native.post == .partial && isPort)
    return PortScanSnapshot(
      result: ListenerScanResult(
        scope: observedScope, observedAt: native.now(), elapsed: .zero, sockets: sockets,
        status: isPartial ? .partial : .ready, issues: isPartial ? [.permissionDenied] : []),
      generation: generation, isStale: stale)
  }

  func resolve(snapshot: PortScanSnapshot, configuration: DshLaunchConfiguration?) async
    -> ServiceAssociationResult
  {
    await step("association")
    return ServiceAssociationResult(
      snapshotID: snapshot.snapshotID, generation: snapshot.generation,
      configurationSignature: configurationSignature,
      associations: Dictionary(
        uniqueKeysWithValues: Set(snapshot.result.sockets.map(\.pid)).map {
          (
            $0,
            PortServiceAssociation(
              pid: $0, kind: service ? .protectedCandidate : .unassociated,
              signature: associationSignature,
              protectionReason: service ? .knownServiceUnverified : nil)
          )
        }), isComplete: true)
  }

  func append(_ event: PortAuditEvent) async throws {
    await step(event.stage == .intent ? "audit.intent" : "audit.result")
    if event.stage == .intent ? failIntent : failResult { throw OperationJournalError.ioFailed }
    #expect(event.isValid)
    events.append(event)
  }

  private func socket(
    pid: Int32, port: UInt16, fd: String, wildcard: Bool = false, otherAddress: Bool = false
  ) -> PortSocketObservation {
    let original = native.originalStamp(pid)
    let identity =
      wrongIdentity
      ? NativeIdentityStamp(
        pid: pid, realUID: safetyUID, effectiveUID: safetyUID, startSeconds: 2,
        startMicroseconds: 1, executableURL: original.executableURL
      ).identity() : original.identity()
    return PortSocketObservation(
      pid: pid, uid: wrongUID ? 502 : safetyUID, processName: "synthetic helper",
      fileDescriptor: fd,
      address: wildcard ? "0.0.0.0" : otherAddress ? "127.0.0.2" : "127.0.0.1",
      port: port, family: .ipv4, identity: identity)
  }

  private func step(_ event: String) async {
    calls.append(event)
    counts[event, default: 0] += 1
    let count = counts[event, default: 0]
    if let mutation, mutation.0 == event, mutation.1 == count {
      apply(mutation.2)
      self.mutation = nil
    }
    if let gated, gated.0 == event, gated.1 == count {
      self.gated = nil
      gateReached = true
      gateObserver?.resume()
      gateObserver = nil
      await withCheckedContinuation { resumeGate = $0 }
    }
  }

  private func apply(_ mutation: SafetyMutation) {
    switch mutation {
    case .native(let change): native.mutate(change)
    case .policyDisabled: settings.enableTermination = false
    case .policyRevision: revision = "v2"
    case .policySameRevision: settings.showIPv6.toggle()
    case .configuration:
      configuration = try? DshLaunchConfiguration(workingDirectory: "/synthetic/changed")
    case .association: associationSignature = "unassociated-v2"
    case .configurationSignature: configurationSignature = "configuration-v2"
    case .service: service = true
    case .sockets: extraSocket = true
    case .socketUID: wrongUID = true
    case .socketIdentity: wrongIdentity = true
    case .partial: partial = true
    case .wrongScope: wrongScope = true
    case .stale: stale = true
    case .expire: native.expire()
    case .taskCancelled: withUnsafeCurrentTask { $0?.cancel() }
    case .finalNative: native.mutateAfterReads(3, to: .microsecond)
    case .finalExpiry: native.expireAfterReads(3, cancel: false)
    case .finalCancellation: native.expireAfterReads(3, cancel: true)
    }
  }
}

private struct SafetyFixture: Sendable {
  let native: SafetyNative
  let world: SafetyWorld
  let terminator: SafeProcessTerminator

  init(post: SafetyPost = .exited, enabled: Bool = true, grace: Duration = .zero) {
    let native = SafetyNative(post: post)
    let world = SafetyWorld(native: native, enabled: enabled)
    self.native = native
    self.world = world
    terminator = SafeProcessTerminator(
      inventory: world, associations: world, audit: world,
      policy: { await world.policy() }, configuration: { await world.config() },
      inspector: native, signal: { native.send($0, $1) }, clock: native,
      gracePeriod: grace,
      sleep: { try await world.sleepForPoll($0, grace: grace) },
      currentProcessID: safetyAppPID, currentUserID: safetyUID)
  }
}

@Suite("Safe process termination", .timeLimit(.minutes(1)), .serialized)
struct SafeProcessTerminatorTests {
  @Test func disabledPolicyRefusesBeforeQuery() async {
    let fixture = SafetyFixture(enabled: false)
    await #expect(throws: PortActionError(reason: .policyDisabled)) {
      try await fixture.terminator.prepare(pid: safetyPID)
    }
    #expect(await fixture.world.count("scan.process") == 0)
    #expect(fixture.native.signals.isEmpty)
  }

  @Test func confirmationIncludesEveryPortAndOnlyOnePositiveTERMFollowsIntent() async throws {
    let fixture = SafetyFixture()
    let confirmation = try await fixture.terminator.prepare(pid: safetyPID)
    #expect(confirmation.ports == [37_421, 37_422])
    let result = await fixture.terminator.confirm(confirmation)
    #expect(result == PortActionResult(outcome: .succeeded, reason: .targetExited, didAct: true))
    #expect(fixture.native.signals.count == 1)
    #expect(fixture.native.signals.first?.0 == safetyPID)
    #expect(fixture.native.signals.first?.1 == SIGTERM)
    let events = await fixture.world.events
    #expect(events.map(\.stage) == [.intent, .result])
    #expect(events.allSatisfy { $0.pid == safetyPID && $0.ports == [37_421, 37_422] })
    let calls = await fixture.world.calls
    let intent = try #require(calls.firstIndex(of: "audit.intent"))
    #expect(calls.dropFirst(intent + 1).contains("scan.process"))
    #expect(await fixture.world.count("scan.port") == 2)
    #expect((await fixture.terminator.confirm(confirmation)).reason == .invalidProof)
    #expect(fixture.native.signals.count == 1)
    #expect(!(await fixture.world.policy()).permitsForceKill)
  }

  @Test(arguments: ["pid", "action", "name", "path", "sockets", "expiry", "service", "directory"])
  func alteredDTOConsumesProofWithoutUsingCallerFields(_ field: String) async throws {
    let fixture = SafetyFixture()
    let original = try await fixture.terminator.prepare(pid: safetyPID)
    let forged = PortActionConfirmation(
      id: original.id, action: field == "action" ? .forceKill : original.action,
      pid: field == "pid" ? 5252 : original.pid,
      processName: field == "name" ? "forged" : original.processName,
      executableURL: field == "path"
        ? URL(fileURLWithPath: "/synthetic/forged") : original.executableURL,
      sockets: field == "sockets" ? [] : original.sockets,
      expiresAt: field == "expiry" ? original.expiresAt.addingTimeInterval(30) : original.expiresAt,
      serviceName: field == "service" ? "forged" : nil,
      workingDirectory: field == "directory" ? URL(fileURLWithPath: "/synthetic") : nil)
    let result = await fixture.terminator.confirm(forged)
    #expect(result.reason == .invalidProof)
    #expect(!result.didAct)
    #expect(fixture.native.signals.isEmpty)
    #expect(
      (await fixture.world.events).allSatisfy { $0.pid == original.pid && $0.stage == .result })
    #expect((await fixture.terminator.confirm(original)).reason == .invalidProof)
  }

  @Test func pendingCancellationAndExpiryNeverSignalAndReleaseReservations() async throws {
    let fixture = SafetyFixture()
    let first = try await fixture.terminator.prepare(pid: safetyPID)
    await fixture.terminator.cancel(first)
    #expect((await fixture.terminator.confirm(first)).reason == .invalidProof)
    let second = try await fixture.terminator.prepare(pid: safetyPID)
    fixture.native.expire()
    #expect((await fixture.terminator.confirm(second)).reason == .expired)
    _ = try await fixture.terminator.prepare(pid: safetyPID)
    #expect(fixture.native.signals.isEmpty)
  }

  @Test func prepareReservationPrecedesFirstSuspension() async throws {
    let fixture = SafetyFixture()
    await fixture.world.gate("policy")
    let preparing = Task { try await fixture.terminator.prepare(pid: safetyPID) }
    await fixture.world.awaitGate()
    await #expect(throws: PortActionError(reason: .busy)) {
      try await fixture.terminator.prepare(pid: safetyPID)
    }
    await fixture.world.release()
    let confirmation = try await preparing.value
    await fixture.terminator.cancel(confirmation)
    #expect(fixture.native.signals.isEmpty)
  }

  @Test func confirmKeepsLockThroughAuditAndAcceptsExplicitCancel() async throws {
    let fixture = SafetyFixture()
    let confirmation = try await fixture.terminator.prepare(pid: safetyPID)
    await fixture.world.gate("audit.intent")
    let confirming = Task { await fixture.terminator.confirm(confirmation) }
    await fixture.world.awaitGate()
    await #expect(throws: PortActionError(reason: .busy)) {
      try await fixture.terminator.prepare(pid: safetyPID)
    }
    #expect((await fixture.terminator.confirm(confirmation)).reason == .invalidProof)
    await fixture.terminator.cancel(confirmation)
    await fixture.world.release()
    let result = await confirming.value
    #expect(result.reason == .cancelled && !result.didAct)
    #expect(fixture.native.signals.isEmpty)
    _ = try await fixture.terminator.prepare(pid: safetyPID)
  }

  @Test func outcomeAuditKeepsReservationAndCannotResendSignal() async throws {
    let fixture = SafetyFixture(post: .releasedAlive)
    let confirmation = try await fixture.terminator.prepare(pid: safetyPID)
    await fixture.world.gate("audit.result")
    let confirming = Task { await fixture.terminator.confirm(confirmation) }
    await fixture.world.awaitGate()
    await #expect(throws: PortActionError(reason: .busy)) {
      try await fixture.terminator.prepare(pid: safetyPID)
    }
    #expect((await fixture.terminator.confirm(confirmation)).reason == .invalidProof)
    await fixture.world.release()
    #expect(await confirming.value.didAct)
    #expect(fixture.native.signals.count == 1)
  }

  @Test func expiredProofCapacityIsReclaimed() async throws {
    let fixture = SafetyFixture()
    for offset in 0..<16 {
      _ = try await fixture.terminator.prepare(pid: safetyPID + Int32(offset))
    }
    await #expect(throws: PortActionError(reason: .busy)) {
      try await fixture.terminator.prepare(pid: safetyPID + 16)
    }
    fixture.native.expire()
    _ = try await fixture.terminator.prepare(pid: safetyPID + 16)
    #expect(fixture.native.signals.isEmpty)
  }

  @Test(
    arguments: SafetyNativeChange.allCases,
    ["policy", "configuration", "scan.process", "association", "audit.intent"])
  func nativeChangeAtSuspensionRefuses(_ change: SafetyNativeChange, _ boundary: String)
    async throws
  {
    let fixture = SafetyFixture()
    let confirmation = try await fixture.terminator.prepare(pid: safetyPID)
    await fixture.world.arm(boundary, mutation: .native(change))
    let result = await fixture.terminator.confirm(confirmation)
    #expect(!result.didAct)
    #expect(fixture.native.signals.isEmpty)
    #expect(
      [PortAuditReason.identityChanged, .identityUnavailable, .permissionDenied].contains(
        result.reason))
  }

  @Test(arguments: ["policy", "configuration", "scan.process", "association"])
  func postIntentNativeChangeRefuses(_ boundary: String) async throws {
    let fixture = SafetyFixture()
    let confirmation = try await fixture.terminator.prepare(pid: safetyPID)
    let occurrence = ["policy", "configuration"].contains(boundary) ? 3 : 2
    await fixture.world.arm(boundary, occurrence: occurrence, mutation: .native(.microsecond))
    let result = await fixture.terminator.confirm(confirmation)
    #expect(!result.didAct && result.reason == .identityChanged)
    #expect(fixture.native.signals.isEmpty)
    #expect((await fixture.world.events).map(\.stage) == [.intent, .result])
  }

  @Test func lastNativeReadChangesBeforeSignal() async throws {
    let fixture = SafetyFixture()
    let confirmation = try await fixture.terminator.prepare(pid: safetyPID)
    await fixture.world.arm("policy", occurrence: 4, mutation: .finalNative)
    let result = await fixture.terminator.confirm(confirmation)
    #expect(!result.didAct && result.reason == .identityChanged)
    #expect(fixture.native.signals.isEmpty)
  }

  @Test func finalNativeReadCannotOutliveConfirmationOrCancellation() async throws {
    for mutation in [SafetyMutation.finalExpiry, .finalCancellation] {
      let fixture = SafetyFixture()
      let confirmation = try await fixture.terminator.prepare(pid: safetyPID)
      await fixture.world.arm("policy", occurrence: 4, mutation: mutation)
      let result = await Task { await fixture.terminator.confirm(confirmation) }.value
      #expect(!result.didAct)
      #expect(result.reason == .expired || result.reason == .cancelled)
      #expect(fixture.native.signals.isEmpty)
      #expect((await fixture.world.events).map(\.stage) == [.intent, .result])
    }
  }

  @Test(arguments: ["policy", "configuration", "scan.process", "association", "audit.intent"])
  func cancellationAndExpiryAtSuspensionRefuse(_ boundary: String) async throws {
    for mutation in [SafetyMutation.expire, .taskCancelled] {
      let fixture = SafetyFixture()
      let confirmation = try await fixture.terminator.prepare(pid: safetyPID)
      await fixture.world.arm(boundary, mutation: mutation)
      // Cancellation remains local to this operation, not the test task.
      let result = await Task { await fixture.terminator.confirm(confirmation) }.value
      #expect(!result.didAct)
      #expect(result.reason == .expired || result.reason == .cancelled)
      #expect(fixture.native.signals.isEmpty)
    }
  }

  @Test(arguments: [1, 2])
  func changedSocketsAndClassificationRefuseBeforeAndAfterIntent(_ scan: Int) async throws {
    let cases: [(SafetyMutation, [PortAuditReason])] = [
      (.sockets, [.socketsChanged]), (.socketUID, [.queryFailed, .socketsChanged]),
      (.socketIdentity, [.socketsChanged]), (.partial, [.queryFailed]),
      (.wrongScope, [.queryFailed]), (.stale, [.queryFailed]),
      (.policyDisabled, [.policyDisabled]), (.policyRevision, [.policyChanged]),
      (.policySameRevision, [.policyChanged]), (.configuration, [.associationChanged]),
      (.association, [.associationChanged]), (.configurationSignature, [.associationChanged]),
      (.service, [.protectedProcess]),
    ]
    for (mutation, reasons) in cases {
      let fixture = SafetyFixture()
      let confirmation = try await fixture.terminator.prepare(pid: safetyPID)
      await fixture.world.arm("scan.process", occurrence: scan, mutation: mutation)
      let result = await fixture.terminator.confirm(confirmation)
      #expect(!result.didAct)
      #expect(reasons.contains(result.reason))
      #expect(fixture.native.signals.isEmpty)
    }
  }

  @Test func auditIntentFailureZeroSignalAndResultFailureDoesNotRetry() async throws {
    let refused = SafetyFixture()
    let first = try await refused.terminator.prepare(pid: safetyPID)
    await refused.world.configureAuditFailure(intent: true)
    let denied = await refused.terminator.confirm(first)
    #expect(!denied.didAct && denied.auditWriteFailed && denied.reason == .auditUnavailable)
    #expect(refused.native.signals.isEmpty)
    let acted = SafetyFixture()
    let second = try await acted.terminator.prepare(pid: safetyPID)
    await acted.world.configureAuditFailure(result: true)
    let outcome = await acted.terminator.confirm(second)
    #expect(outcome.didAct && outcome.auditWriteFailed)
    #expect(outcome.message.contains("请求已提交"))
    #expect((await acted.terminator.confirm(second)).reason == .invalidProof)
    #expect(acted.native.signals.count == 1)
  }

  @Test(arguments: SafetyPost.allCases)
  func postActionDistinguishesIdentityAndOriginalEndpointOccupation(_ post: SafetyPost) async throws
  {
    let fixture = SafetyFixture(post: post)
    let confirmation = try await fixture.terminator.prepare(pid: safetyPID)
    let result = await fixture.terminator.confirm(confirmation)
    let reason: PortAuditReason
    switch post {
    case .exited, .differentAddress: reason = .targetExited
    case .releasedAlive: reason = .listenersReleased
    case .stillRunning: reason = .stillRunning
    case .reoccupied, .wildcardReoccupied, .reusedPID: reason = .reoccupied
    case .partial, .unknownIdentity, .exitsDuringScan: reason = .unverified
    }
    #expect(result.didAct && result.reason == reason)
    #expect(fixture.native.signals.count == 1)
    #expect(fixture.native.signals.first?.1 == SIGTERM)
  }

  @Test func gracePollsUntilBoundWithoutEscalation() async throws {
    let grace = Duration.seconds(1)
    let fixture = SafetyFixture(post: .stillRunning, grace: grace)
    let confirmation = try await fixture.terminator.prepare(pid: safetyPID)
    let started = ContinuousClock.now
    let result = await fixture.terminator.confirm(confirmation)
    #expect(started.duration(to: .now) >= grace)
    #expect(result.outcome == .timedOut && result.reason == .stillRunning)
    #expect(await fixture.world.pollDelays == [.milliseconds(100), .milliseconds(100)])
    #expect(await fixture.world.count("scan.port") == 4)
    #expect(fixture.native.signals.count == 1)
    #expect(fixture.native.signals.first?.1 == SIGTERM)
  }

  @Test func identityTransitionIsRequeriedBeforeClaimingExit() async throws {
    let fixture = SafetyFixture(post: .exitsDuringScan, grace: .seconds(1))
    let confirmation = try await fixture.terminator.prepare(pid: safetyPID)
    let result = await fixture.terminator.confirm(confirmation)
    #expect(result.reason == .targetExited && result.didAct)
    #expect(await fixture.world.count("scan.port") == 4)
    #expect(fixture.native.signals.count == 1)
  }

  @Test func currentAppAncestorUnknownChainAndProtectedPortRefuse() async throws {
    for mode in 0..<3 {
      let fixture = SafetyFixture()
      if mode == 0 { fixture.native.setAncestor(safetyPID) }
      if mode == 1 { fixture.native.setAncestor(1, unavailable: true) }
      if mode == 2 { await fixture.world.protectPort() }
      await #expect(throws: PortActionError(reason: .protectedProcess)) {
        try await fixture.terminator.prepare(pid: safetyPID)
      }
      #expect(fixture.native.signals.isEmpty)
    }
  }

  @Test func signalFailureIsAuditedWithoutRetry() async throws {
    let fixture = SafetyFixture()
    let confirmation = try await fixture.terminator.prepare(pid: safetyPID)
    fixture.native.failSignal()
    let result = await fixture.terminator.confirm(confirmation)
    #expect(result == PortActionResult(outcome: .failed, reason: .signalFailed, didAct: false))
    #expect((await fixture.world.events).map(\.stage) == [.intent, .result])
    #expect(fixture.native.signals.count == 1)
    #expect((await fixture.terminator.confirm(confirmation)).reason == .invalidProof)
    #expect(fixture.native.signals.count == 1)
  }

  @Test func cancellationAfterSignalReportsActionAlreadyHappened() async throws {
    let fixture = SafetyFixture(post: .releasedAlive)
    let confirmation = try await fixture.terminator.prepare(pid: safetyPID)
    // confirm has two pre-signal process scans; the third is the outcome scan.
    await fixture.world.gate("scan.process", occurrence: 3)
    let confirming = Task { await fixture.terminator.confirm(confirmation) }
    await fixture.world.awaitGate()
    #expect(fixture.native.signals.count == 1)
    await fixture.terminator.cancel(confirmation)
    await fixture.world.release()
    let result = await confirming.value
    #expect(result.didAct && result.outcome == .unverified && result.reason == .cancelled)
    #expect((await fixture.world.events).last?.reason == .cancelled)
    #expect(fixture.native.signals.count == 1)
  }

  @Test func cancelledPrepareReleasesItsReservationWithoutCreatingProof() async throws {
    let fixture = SafetyFixture()
    await fixture.world.gate("scan.process")
    let preparing = Task { try await fixture.terminator.prepare(pid: safetyPID) }
    await fixture.world.awaitGate()
    preparing.cancel()
    await fixture.world.release()
    await #expect(throws: PortActionError(reason: .cancelled)) { try await preparing.value }
    let confirmation = try await fixture.terminator.prepare(pid: safetyPID)
    await fixture.terminator.cancel(confirmation)
    #expect(fixture.native.signals.isEmpty)
  }
}

@Suite("Process protection policy")
struct ProcessProtectionPolicyTests {
  private func decision(
    pid: Int32 = safetyPID, realUID: UInt32 = safetyUID, effectiveUID: UInt32 = safetyUID,
    path: String = "/synthetic/bin/helper", seconds: UInt64 = 1_700_000_000,
    microseconds: UInt64 = 123, name: String = "synthetic helper", ancestors: Set<Int32> = [],
    protectedPorts: Set<UInt16> = [], socketUID: UInt32? = nil, identityMatches: Bool = true
  ) -> ProcessProtectionDecision {
    let stamp = NativeIdentityStamp(
      pid: pid, realUID: realUID, effectiveUID: effectiveUID, startSeconds: seconds,
      startMicroseconds: microseconds, executableURL: URL(fileURLWithPath: path))
    let other = NativeIdentityStamp(
      pid: pid, realUID: realUID, effectiveUID: effectiveUID, startSeconds: seconds + 1,
      startMicroseconds: microseconds, executableURL: stamp.executableURL)
    let socket = PortSocketObservation(
      pid: pid, uid: socketUID ?? effectiveUID, processName: name, fileDescriptor: "7",
      address: "127.0.0.1", port: 37_421, family: .ipv4,
      identity: identityMatches ? stamp.identity() : other.identity())
    return ProcessProtectionPolicy(
      currentProcessID: safetyAppPID, currentUserID: safetyUID, protectedPorts: protectedPorts
    ).evaluate(pid: pid, stamp: stamp, sockets: [socket], protectedAncestorPIDs: ancestors)
  }

  @Test(arguments: [
    "/System/Library/CoreServices/loginwindow.app/Contents/MacOS/loginwindow",
    "/System/Applications/Finder.app/Contents/MacOS/Finder", "/usr/libexec/other",
    "/usr/libexec", "/usr/sbin/sshd", "/sbin/launchd", "/usr/bin/sudo",
    "/usr/bin/security", "/usr/bin/launchctl", "/synthetic/bin/DevPilotRunner",
  ])
  func protectedPathCannotBeAllowedByBenignName(_ path: String) {
    #expect(
      decision(path: path, name: "harmless development helper") == .refused(.protectedProcess))
  }

  @Test func namesNeverGrantOrRemoveNativeIdentityAuthority() {
    #expect(decision(name: "launchd") == .allowed)
    #expect(decision(path: "/usr/libexec-not-system/helper") == .allowed)
    #expect(decision(path: "/Systematic/helper") == .allowed)
    #expect(decision(name: "") == .refused(.identityUnavailable))
  }

  @Test func foreignUIDAndSetUIDRefuse() {
    #expect(decision(realUID: 502, effectiveUID: 502) == .refused(.permissionDenied))
    #expect(decision(realUID: safetyUID, effectiveUID: 0) == .refused(.permissionDenied))
    #expect(decision(realUID: 0, effectiveUID: safetyUID) == .refused(.permissionDenied))
  }

  @Test func specialIdentitiesAndUnknownMetadataRefuse() {
    #expect(decision(pid: 1) == .refused(.protectedProcess))
    #expect(decision(pid: -42) == .refused(.protectedProcess))
    #expect(decision(pid: safetyAppPID) == .refused(.protectedProcess))
    #expect(decision(ancestors: [safetyPID]) == .refused(.protectedProcess))
    #expect(decision(seconds: 0) == .refused(.identityUnavailable))
    #expect(decision(microseconds: 1_000_000) == .refused(.identityUnavailable))
    #expect(decision(path: "/") == .refused(.identityUnavailable))
    #expect(decision(path: "/synthetic/bad\npath") == .refused(.identityUnavailable))
    #expect(decision(socketUID: 502) == .refused(.identityUnavailable))
    #expect(decision(identityMatches: false) == .refused(.identityUnavailable))
    #expect(decision(protectedPorts: [37_421]) == .refused(.protectedProcess))
  }
}
