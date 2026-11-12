import Darwin
import Foundation

/// A generic TERM requires an exact, private proof. Service association never grants
/// this actor authority to stop a service; those targets use the service router.
public actor SafeProcessTerminator: PortTerminating {
  public typealias PolicyProvider = @Sendable () async -> PortsPolicySnapshot
  public typealias ConfigurationProvider = @Sendable () async -> DshLaunchConfiguration?
  typealias SignalSender = @Sendable (Int32, Int32) -> Bool
  typealias Sleeper = @Sendable (Duration) async throws -> Void

  private struct Evidence: Sendable {
    let stamp: NativeIdentityStamp
    let sockets: Set<PortSocketObservation>
    let policy: PortsPolicySnapshot
    let configuration: DshLaunchConfiguration?
    let association: PortServiceAssociation
    let configurationSignature: String
  }

  private struct Proof: Sendable {
    let confirmation: PortActionConfirmation
    let evidence: Evidence
    let monotonicDeadline: ContinuousClock.Instant
  }

  private enum TargetState: Equatable {
    case original, exited, replaced, unknown
  }

  private let inventory: any PortInventoryProviding
  private let associations: any KnownServiceResolving
  private let audit: any PortAuditRecording
  private let policyProvider: PolicyProvider
  private let configurationProvider: ConfigurationProvider
  private let inspector: any NativeProcessMetadataInspecting
  private let signal: SignalSender
  private let clock: any DomainClock
  private let proofLifetime: TimeInterval
  private let gracePeriod: Duration
  private let pollInterval: Duration
  private let sleep: Sleeper
  private let currentProcessID: Int32
  private let currentUserID: UInt32
  private var proofs: [UUID: Proof] = [:]
  // Reservations are acquired before the first await and survive result auditing.
  private var reservations: [Int32: UUID] = [:]
  private var active: [UUID: PortActionConfirmation] = [:]
  private var cancelled = Set<UUID>()

  public init(
    inventory: any PortInventoryProviding,
    associations: any KnownServiceResolving,
    audit: any PortAuditRecording,
    policy: @escaping PolicyProvider,
    configuration: @escaping ConfigurationProvider = { nil }
  ) {
    self.init(
      inventory: inventory, associations: associations, audit: audit, policy: policy,
      configuration: configuration, inspector: NativeProcessMetadataInspector(),
      signal: { pid, number in pid > 1 && number == SIGTERM && Darwin.kill(pid, number) == 0 })
  }

  init(
    inventory: any PortInventoryProviding,
    associations: any KnownServiceResolving,
    audit: any PortAuditRecording,
    policy: @escaping PolicyProvider,
    configuration: @escaping ConfigurationProvider = { nil },
    inspector: any NativeProcessMetadataInspecting,
    signal: @escaping SignalSender,
    clock: any DomainClock = SystemDomainClock(), proofLifetime: TimeInterval = 30,
    gracePeriod: Duration = .seconds(5), pollInterval: Duration = .milliseconds(100),
    sleep: @escaping Sleeper = { try await Task.sleep(for: $0) },
    currentProcessID: Int32 = ProcessInfo.processInfo.processIdentifier,
    currentUserID: UInt32 = getuid()
  ) {
    self.inventory = inventory
    self.associations = associations
    self.audit = audit
    policyProvider = policy
    configurationProvider = configuration
    self.inspector = inspector
    self.signal = signal
    self.clock = clock
    self.proofLifetime = proofLifetime.isFinite ? min(max(proofLifetime, 1), 30) : 30
    self.gracePeriod = min(max(gracePeriod, .zero), .seconds(5))
    self.pollInterval = min(max(pollInterval, .milliseconds(10)), .seconds(1))
    self.sleep = sleep
    self.currentProcessID = currentProcessID
    self.currentUserID = currentUserID
  }

  public func prepare(pid: Int32) async throws -> PortActionConfirmation {
    reclaimExpiredProofs()
    guard pid > 1 else { throw PortActionError(reason: .protectedProcess) }
    guard reservations[pid] == nil, reservations.count < 16 else {
      throw PortActionError(reason: .busy)
    }
    let nonce = UUID()
    reservations[pid] = nonce
    var retained = false
    defer { if !retained { reservations.removeValue(forKey: pid) } }
    try checkBoundary()
    let evidence = try await collect(pid: pid, expected: nil, proof: nil)
    try checkBoundary(stamp: evidence.stamp)
    let sockets = evidence.sockets.sorted(by: Self.socketOrder)
    let confirmation = PortActionConfirmation(
      id: nonce, action: .terminate, pid: pid, processName: sockets[0].processName,
      executableURL: evidence.stamp.executableURL, sockets: sockets,
      expiresAt: clock.now().addingTimeInterval(proofLifetime))
    proofs[nonce] = Proof(
      confirmation: confirmation, evidence: evidence,
      monotonicDeadline: .now.advanced(by: .seconds(proofLifetime)))
    retained = true
    return confirmation
  }

  public func cancel(_ confirmation: PortActionConfirmation) async {
    if let proof = proofs[confirmation.id], proof.confirmation == confirmation {
      proofs.removeValue(forKey: confirmation.id)
      reservations.removeValue(forKey: proof.confirmation.pid)
    } else if active[confirmation.id] == confirmation {
      // Confirmation has already been consumed. The in-flight operation checks
      // this at every suspension boundary; the PID reservation remains held.
      cancelled.insert(confirmation.id)
    }
  }

  public func confirm(_ confirmation: PortActionConfirmation) async -> PortActionResult {
    guard let proof = proofs.removeValue(forKey: confirmation.id) else {
      return PortActionResult(outcome: .refused, reason: .invalidProof, didAct: false)
    }
    let stored = proof.confirmation
    active[stored.id] = stored
    defer {
      active.removeValue(forKey: stored.id)
      cancelled.remove(stored.id)
      reservations.removeValue(forKey: stored.pid)
    }
    let started = ContinuousClock.now
    var didAct = false
    do {
      guard confirmation == stored, stored.action == .terminate else {
        throw PortActionError(reason: .invalidProof)
      }
      try checkBoundary(proof: proof)
      _ = try await collect(pid: stored.pid, expected: proof.evidence, proof: proof)
      try checkBoundary(proof: proof)
      do {
        try await audit.append(
          event(
            proof, stage: .intent, outcome: .pending, reason: .confirmed, durationMs: 0))
      } catch {
        // A partial/failed intent never permits a signal. A best-effort outcome
        // can describe the refusal; it cannot turn this intent into permission.
        return await finish(
          proof, outcome: .refused, reason: .auditUnavailable, didAct: false,
          started: started, previousAuditFailure: true)
      }
      try checkBoundary(proof: proof)
      // A separate fresh barrier excludes any scan begun before the intent append.
      _ = try await collect(pid: stored.pid, expected: proof.evidence, proof: proof)
      try checkBoundary(proof: proof)
      // There is no await/actor hop between the final exact native read and TERM.
      // POSIX still leaves an unavoidable check-to-signal race; this is not atomic.
      let finalStamp = try readStamp(stored.pid)
      guard finalStamp == proof.evidence.stamp else {
        throw PortActionError(reason: .identityChanged)
      }
      guard !Task.isCancelled, !cancelled.contains(stored.id) else {
        throw PortActionError(reason: .cancelled)
      }
      guard clock.now() < stored.expiresAt, .now < proof.monotonicDeadline else {
        throw PortActionError(reason: .expired)
      }
      guard signal(stored.pid, SIGTERM) else { throw PortActionError(reason: .signalFailed) }
      didAct = true
      let outcome = await observeOutcome(proof)
      return await finish(
        proof, outcome: outcome.0, reason: outcome.1, didAct: true, started: started)
    } catch {
      let reason = (error as? PortActionError)?.reason ?? .identityUnavailable
      let outcome: PortAuditOutcome =
        reason == .cancelled
        ? .cancelled
        : reason == .signalFailed ? .failed : .refused
      return await finish(proof, outcome: outcome, reason: reason, didAct: didAct, started: started)
    }
  }

  /// Re-read policy/configuration around the expensive scan and association work.
  /// A later concurrent external settings/process mutation remains a TOCTOU limit.
  private func collect(pid: Int32, expected: Evidence?, proof: Proof?) async throws -> Evidence {
    try checkBoundary(proof: proof)
    let policy = await policyProvider()
    try checkBoundary(stamp: expected?.stamp, proof: proof)
    guard policy.permitsTermination else { throw PortActionError(reason: .policyDisabled) }
    if let expected, expected.policy != policy { throw PortActionError(reason: .policyChanged) }
    let stamp = try readStamp(pid)
    if let expected, expected.stamp != stamp { throw PortActionError(reason: .identityChanged) }
    let configuration = await configurationProvider()
    try checkBoundary(stamp: stamp, proof: proof)
    if let expected, expected.configuration != configuration {
      throw PortActionError(reason: .associationChanged)
    }
    let snapshot = await inventory.freshSnapshot(scope: .process(pid))
    try checkBoundary(stamp: stamp, proof: proof)
    try requireReady(snapshot, scope: .process(pid))
    let sockets = Set(snapshot.result.sockets)
    guard !sockets.isEmpty, sockets.count == snapshot.result.sockets.count,
      sockets.count <= 512, Set(sockets.map(\.port)).count <= 32
    else { throw PortActionError(reason: .socketsChanged) }
    if let expected, expected.sockets != sockets { throw PortActionError(reason: .socketsChanged) }
    try requireUnprotected(stamp, sockets: snapshot.result.sockets, policy: policy)
    let resolved = await associations.resolve(snapshot: snapshot, configuration: configuration)
    try checkBoundary(stamp: stamp, proof: proof)
    guard resolved.isComplete, resolved.snapshotID == snapshot.snapshotID,
      resolved.generation == snapshot.generation,
      let association = resolved.association(for: pid), association.pid == pid,
      association.kind == .unassociated, association.protectionReason == nil,
      association.serviceID == nil, !association.signature.isEmpty,
      !resolved.configurationSignature.isEmpty,
      resolved.verifiedDsh?.affectedPIDs.contains(pid) != true
    else { throw PortActionError(reason: .protectedProcess) }
    if let expected,
      expected.association != association
        || expected.configurationSignature != resolved.configurationSignature
    {
      throw PortActionError(reason: .associationChanged)
    }
    let latestConfiguration = await configurationProvider()
    try checkBoundary(stamp: stamp, proof: proof)
    guard latestConfiguration == configuration else {
      throw PortActionError(reason: .associationChanged)
    }
    let latestPolicy = await policyProvider()
    try checkBoundary(stamp: stamp, proof: proof)
    guard latestPolicy.permitsTermination else { throw PortActionError(reason: .policyDisabled) }
    guard latestPolicy == policy else { throw PortActionError(reason: .policyChanged) }
    try requireUnprotected(stamp, sockets: snapshot.result.sockets, policy: latestPolicy)
    return Evidence(
      stamp: stamp, sockets: sockets, policy: latestPolicy, configuration: latestConfiguration,
      association: association, configurationSignature: resolved.configurationSignature)
  }

  private func checkBoundary(stamp: NativeIdentityStamp? = nil, proof: Proof? = nil) throws {
    guard !Task.isCancelled, proof.map({ !cancelled.contains($0.confirmation.id) }) ?? true else {
      throw PortActionError(reason: .cancelled)
    }
    if let proof {
      guard clock.now() < proof.confirmation.expiresAt, .now < proof.monotonicDeadline else {
        throw PortActionError(reason: .expired)
      }
    }
    if let expected = stamp ?? proof?.evidence.stamp {
      guard try readStamp(expected.pid) == expected else {
        throw PortActionError(reason: .identityChanged)
      }
    }
  }

  private func readStamp(_ pid: Int32) throws -> NativeIdentityStamp {
    do {
      let stamp = try inspector.stamp(for: pid)
      guard stamp.pid == pid else { throw PortActionError(reason: .identityChanged) }
      return stamp
    } catch let error as PortActionError {
      throw error
    } catch let error as ProcessDetailsIssue {
      throw PortActionError(
        reason: error == .permissionDenied ? .permissionDenied : .identityUnavailable)
    } catch { throw PortActionError(reason: .identityUnavailable) }
  }

  private func requireUnprotected(
    _ stamp: NativeIdentityStamp, sockets: [PortSocketObservation], policy: PortsPolicySnapshot
  ) throws {
    guard let ancestors = protectedAncestorPIDs() else {
      throw PortActionError(reason: .protectedProcess)
    }
    let protection = ProcessProtectionPolicy(
      currentProcessID: currentProcessID, currentUserID: currentUserID,
      protectedPorts: Set(policy.settings.protectedPorts))
    if case .refused(let reason) = protection.evaluate(
      pid: stamp.pid, stamp: stamp, sockets: sockets, protectedAncestorPIDs: ancestors)
    {
      throw PortActionError(reason: reason)
    }
  }

  private func protectedAncestorPIDs() -> Set<Int32>? {
    guard currentProcessID > 1 else { return nil }
    var ancestors = Set<Int32>()
    var current = currentProcessID
    for _ in 0..<64 {
      guard ancestors.insert(current).inserted,
        let before = try? inspector.metadata(for: current), before.stamp.pid == current,
        before.parentPID > 0, before.parentPID != current,
        let after = try? inspector.metadata(for: current), before == after
      else { return nil }
      if before.parentPID == 1 { return ancestors }
      current = before.parentPID
    }
    return nil
  }

  private func requireReady(_ snapshot: PortScanSnapshot, scope: PortScanScope) throws {
    guard !snapshot.isStale, snapshot.result.scope == scope, snapshot.result.isReady,
      snapshot.result.sockets.allSatisfy({ socket in
        switch scope {
        case .process(let pid): socket.pid == pid
        case .port(let port): socket.port == port
        case .allVisible: true
        }
      })
    else { throw PortActionError(reason: .queryFailed) }
  }

  private func observeOutcome(_ proof: Proof) async -> (PortAuditOutcome, PortAuditReason) {
    let deadline = ContinuousClock.now.advanced(by: gracePeriod)
    var identityTransition = false
    // The grace is five seconds in production. Do not begin another query after
    // it expires; only one in-flight scanner timeout can extend this bound.
    for round in 0..<512 {
      guard !Task.isCancelled, !cancelled.contains(proof.confirmation.id) else {
        return (.unverified, .cancelled)
      }
      if round > 0 && .now >= deadline {
        return identityTransition ? (.unverified, .unverified) : (.timedOut, .stillRunning)
      }
      let observed = await observeRound(proof, deadline: gracePeriod > .zero ? deadline : nil)
      identityTransition = observed.1 == .identityChanged
      if observed.1 != .stillRunning && !identityTransition { return observed }
      guard .now < deadline else {
        return identityTransition ? (.unverified, .unverified) : (.timedOut, .stillRunning)
      }
      do {
        try await sleep(max(.zero, min(pollInterval, ContinuousClock.now.duration(to: deadline))))
      } catch {
        return (.unverified, .cancelled)
      }
    }
    return identityTransition ? (.unverified, .unverified) : (.timedOut, .stillRunning)
  }

  private func observeRound(_ proof: Proof, deadline: ContinuousClock.Instant?) async
    -> (PortAuditOutcome, PortAuditReason)
  {
    let pid = proof.confirmation.pid
    let before = targetState(proof.evidence.stamp)
    guard before != .unknown else { return (.unverified, .unverified) }
    guard deadline.map({ .now < $0 }) ?? true else { return (.unverified, .unverified) }
    let process = await inventory.freshSnapshot(scope: .process(pid))
    guard !Task.isCancelled, !cancelled.contains(proof.confirmation.id) else {
      return (.unverified, .cancelled)
    }
    do { try requireReady(process, scope: .process(pid)) } catch {
      return (.unverified, .unverified)
    }
    var occupants: [PortSocketObservation] = []
    for port in proof.confirmation.ports {
      guard deadline.map({ .now < $0 }) ?? true else { return (.unverified, .unverified) }
      let snapshot = await inventory.freshSnapshot(scope: .port(port))
      guard !Task.isCancelled, !cancelled.contains(proof.confirmation.id) else {
        return (.unverified, .cancelled)
      }
      do { try requireReady(snapshot, scope: .port(port)) } catch {
        return (.unverified, .unverified)
      }
      occupants += snapshot.result.sockets.filter { socket in
        proof.evidence.sockets.contains(where: { Self.overlap(socket, $0) })
      }
    }
    let after = targetState(proof.evidence.stamp)
    guard after != .unknown else { return (.unverified, .unverified) }
    // Mixed observations across an exit/reuse need a new round; they prove
    // neither continued execution nor release of the old listener set.
    if before != after { return (.unverified, .identityChanged) }
    if occupants.contains(where: { $0.pid != pid || after != .original }) {
      return (.unverified, .reoccupied)
    }
    if after == .original {
      return process.result.sockets.isEmpty && occupants.isEmpty
        ? (.succeeded, .listenersReleased) : (.timedOut, .stillRunning)
    }
    guard occupants.isEmpty else { return (.unverified, .reoccupied) }
    return (.succeeded, .targetExited)
  }

  private func targetState(_ expected: NativeIdentityStamp) -> TargetState {
    do {
      return try inspector.stamp(for: expected.pid) == expected ? .original : .replaced
    } catch let error as ProcessDetailsIssue { return error == .exited ? .exited : .unknown } catch
    { return .unknown }
  }

  private static func overlap(_ lhs: PortSocketObservation, _ rhs: PortSocketObservation) -> Bool {
    guard lhs.port == rhs.port else { return false }
    let wildcards: Set<String> = ["*", "0.0.0.0", "::", "[::]"]
    // A dual-stack wildcard may cover either family. Conservatively report it
    // occupied; a released claim requires an unambiguous absence.
    if wildcards.contains(lhs.address) || wildcards.contains(rhs.address) { return true }
    return lhs.family == rhs.family && lhs.address == rhs.address
  }

  private func reclaimExpiredProofs() {
    let expired = proofs.filter {
      clock.now() >= $0.value.confirmation.expiresAt || .now >= $0.value.monotonicDeadline
    }
    for (id, proof) in expired {
      proofs.removeValue(forKey: id)
      reservations.removeValue(forKey: proof.confirmation.pid)
    }
  }

  private func event(
    _ proof: Proof, stage: PortAuditStage, outcome: PortAuditOutcome,
    reason: PortAuditReason, durationMs: Int
  ) -> PortAuditEvent {
    PortAuditEvent(
      operationID: proof.confirmation.id, timestamp: clock.now(), action: .terminate,
      ports: proof.confirmation.ports, pid: proof.confirmation.pid,
      identityDigest: PortActionDigest.identity(proof.evidence.stamp), stage: stage,
      outcome: outcome, reason: reason, durationMs: durationMs)
  }

  private func finish(
    _ proof: Proof, outcome: PortAuditOutcome, reason: PortAuditReason, didAct: Bool,
    started: ContinuousClock.Instant, previousAuditFailure: Bool = false
  ) async -> PortActionResult {
    let components = started.duration(to: .now).components
    let milliseconds = max(
      0, components.seconds * 1_000 + components.attoseconds / 1_000_000_000_000_000)
    var auditFailed = previousAuditFailure
    do {
      try await audit.append(
        event(
          proof, stage: .result, outcome: outcome, reason: reason, durationMs: Int(milliseconds)))
    } catch { auditFailed = true }
    return PortActionResult(
      outcome: outcome, reason: reason, didAct: didAct, auditWriteFailed: auditFailed)
  }

  private static func socketOrder(_ lhs: PortSocketObservation, _ rhs: PortSocketObservation)
    -> Bool
  {
    if lhs.port != rhs.port { return lhs.port < rhs.port }
    if lhs.address != rhs.address { return lhs.address < rhs.address }
    return lhs.fileDescriptor < rhs.fileDescriptor
  }
}
