import Foundation

/// Routes a verified dsh footprint through the shared service lane. This type
/// never signals listener PIDs or treats association as launch ownership.
public actor PortServiceStopRouter: PortTerminating {
  private struct Pending: Sendable {
    let confirmation: PortActionConfirmation
    let reservation: UUID
    let inner: DshStopConfirmation
    let configuration: DshLaunchConfiguration
    let policy: PortsPolicySnapshot
    let sockets: Set<PortSocketObservation>
    let verified: DshVerifiedAssociation
    let stamps: [Int32: NativeIdentityStamp]
    let configurationSignature: String
    let preparedAt: Date
    let monotonicDeadline: ContinuousClock.Instant
  }

  private let inventory: any PortInventoryProviding
  private let associations: any KnownServiceResolving
  private let audit: any PortAuditRecording
  private let dispatcher: ServiceDashboardModel
  private let policy: @Sendable () async -> PortsPolicySnapshot
  private let configuration: @Sendable () async throws -> DshLaunchConfiguration
  private let now: @Sendable () -> Date
  private let monotonicNow: @Sendable () -> ContinuousClock.Instant
  private let stampReader: @Sendable (Int32) throws -> NativeIdentityStamp
  private var pending: [UUID: Pending] = [:]
  private var active: [UUID: Pending] = [:]
  private var cancelled = Set<UUID>()
  private var submissionRefusals: [UUID: PortAuditReason] = [:]
  private var expiryTasks: [UUID: Task<Void, Never>] = [:]

  public init(
    inventory: any PortInventoryProviding,
    associations: any KnownServiceResolving,
    audit: any PortAuditRecording,
    dispatcher: ServiceDashboardModel,
    policy: @escaping @Sendable () async -> PortsPolicySnapshot,
    configuration: @escaping @Sendable () async throws -> DshLaunchConfiguration,
    now: @escaping @Sendable () -> Date = Date.init
  ) {
    self.init(
      inventory: inventory, associations: associations, audit: audit, dispatcher: dispatcher,
      policy: policy, configuration: configuration, now: now,
      stampReader: { try NativeProcessMetadataInspector().stamp(for: $0) })
  }

  init(
    inventory: any PortInventoryProviding,
    associations: any KnownServiceResolving,
    audit: any PortAuditRecording,
    dispatcher: ServiceDashboardModel,
    policy: @escaping @Sendable () async -> PortsPolicySnapshot,
    configuration: @escaping @Sendable () async throws -> DshLaunchConfiguration,
    now: @escaping @Sendable () -> Date,
    stampReader: @escaping @Sendable (Int32) throws -> NativeIdentityStamp,
    monotonicNow: @escaping @Sendable () -> ContinuousClock.Instant = { .now }
  ) {
    self.inventory = inventory
    self.associations = associations
    self.audit = audit
    self.dispatcher = dispatcher
    self.policy = policy
    self.configuration = configuration
    self.now = now
    self.monotonicNow = monotonicNow
    self.stampReader = stampReader
  }

  deinit { for task in expiryTasks.values { task.cancel() } }

  public func prepare(pid: Int32) async throws -> PortActionConfirmation {
    try checkCancellation()
    guard pid > 1 else { throw PortActionError(reason: .protectedProcess) }
    // Also reclaim expired records when an injected clock advances between calls.
    for record in pending.values.filter({
      now() >= $0.confirmation.expiresAt || monotonicNow() >= $0.monotonicDeadline
    }) {
      await expire(record.confirmation.id)
    }
    let currentPolicy = await policy()
    try checkCancellation()
    guard currentPolicy.isValid, currentPolicy.settings.enabled else {
      throw PortActionError(reason: .policyDisabled)
    }
    let config: DshLaunchConfiguration
    do { config = try await configuration() } catch {
      try checkCancellation()
      throw PortActionError(reason: .invalidRequest)
    }
    try checkCancellation()
    guard let reservation = await dispatcher.reserveDshForPorts() else {
      throw PortActionError(reason: .busy)
    }
    do {
      try checkCancellation()
      let snapshot = await inventory.freshSnapshot(scope: .allVisible)
      try checkCancellation()
      let resolved = await associations.resolve(snapshot: snapshot, configuration: config)
      try checkCancellation()
      let verified = try verifiedAssociation(snapshot: snapshot, resolved: resolved, pid: pid)
      let sockets = Set(snapshot.result.sockets.filter { verified.affectedPIDs.contains($0.pid) })
      guard sockets.allSatisfy({ !currentPolicy.settings.protectedPorts.contains($0.port) }) else {
        throw PortActionError(reason: .protectedProcess)
      }
      let stamps = try readStamps(verified: verified, sockets: sockets)
      let inner = try await dispatcher.prepareDshStopForPorts(
        reservation: reservation, configuration: config)
      try checkCancellation()
      let preparedAt = now()
      let monotonicPreparedAt = monotonicNow()
      guard inner.sessionName == verified.sessionName,
        inner.workingDirectory == verified.workingDirectory.path,
        Set(inner.listenerPIDs) == Set(verified.listenerPIDs),
        inner.expiresAt.timeIntervalSince1970.isFinite
      else { throw PortActionError(reason: .associationChanged) }
      let expiresAt = min(preparedAt.addingTimeInterval(30), inner.expiresAt)
      guard now() < expiresAt else { throw PortActionError(reason: .expired) }
      guard let identity = verified.affectedIdentities[pid] else {
        throw PortActionError(reason: .identityUnavailable)
      }
      let display = PortActionConfirmation(
        id: UUID(), action: .serviceStop, pid: pid,
        processName: sockets.first(where: { $0.pid == pid })?.processName ?? "dsh",
        executableURL: identity.executableURL, sockets: sockets.sorted(by: Self.socketOrder),
        expiresAt: expiresAt, serviceName: "dsh", workingDirectory: verified.workingDirectory)
      let record = Pending(
        confirmation: display, reservation: reservation, inner: inner,
        configuration: config, policy: currentPolicy, sockets: sockets, verified: verified,
        stamps: stamps, configurationSignature: resolved.configurationSignature,
        preparedAt: preparedAt,
        monotonicDeadline: monotonicPreparedAt.advanced(
          by: .seconds(min(30, max(0, expiresAt.timeIntervalSince(preparedAt))))))
      // Inner preparation awaited a fresh terminal proof; do not publish an older
      // footprint if metadata or settings changed while it was being collected.
      try await revalidate(record)
      pending[display.id] = record
      scheduleExpiry(record)
      return display
    } catch {
      await dispatcher.releaseDshForPorts(reservation)
      throw error
    }
  }

  public func confirm(_ confirmation: PortActionConfirmation) async -> PortActionResult {
    guard let record = pending.removeValue(forKey: confirmation.id) else {
      return Self.refused(.invalidProof)
    }
    expiryTasks.removeValue(forKey: confirmation.id)?.cancel()
    active[confirmation.id] = record
    guard record.confirmation == confirmation else {
      return await finish(record, result: Self.refused(.invalidProof))
    }
    do {
      try await revalidate(record)
    } catch {
      return await finish(record, result: refusal(error))
    }
    let intent = event(record, stage: .intent, outcome: .pending, reason: .confirmed)
    do { try await audit.append(intent) } catch {
      await release(record)
      return PortActionResult(
        outcome: .refused, reason: .auditUnavailable, didAct: false, auditWriteFailed: true)
    }
    do {
      // Includes a scan that starts after the intent append returns, association
      // proof, then current settings/configuration and exact native stamps.
      try await revalidate(record)
    } catch {
      return await finish(record, result: refusal(error))
    }
    // The original controller independently consumes/revalidates its terminal
    // proof, including expiry. This actor hop and tmux spawn are not atomic.
    let outcome = await dispatcher.stopDshForPorts(
      reservation: record.reservation, confirmation: record.inner,
      configuration: record.configuration,
      beforeSubmit: { try await self.validateSubmission(record) })
    let result: PortActionResult
    switch outcome.result {
    case .succeeded:
      result = PortActionResult(outcome: .succeeded, reason: .confirmed, didAct: outcome.didSubmit)
    case .failed:
      if !outcome.didSubmit, let reason = submissionRefusals[confirmation.id] {
        result = Self.refused(reason)
      } else {
        result = PortActionResult(
          outcome: outcome.didSubmit ? .failed : .refused, reason: .serviceFailed,
          didAct: outcome.didSubmit)
      }
    }
    return await finish(record, result: result)
  }

  public func cancel(_ confirmation: PortActionConfirmation) async {
    if let record = pending.removeValue(forKey: confirmation.id) {
      expiryTasks.removeValue(forKey: confirmation.id)?.cancel()
      _ = await finish(
        record,
        result: record.confirmation == confirmation
          ? Self.refused(.cancelled) : Self.refused(.invalidProof))
    } else if let record = active[confirmation.id] {
      // A consumed confirmation can still be cancelled while fresh/audit reads
      // are suspended; only confirm owns releasing the live operation lane.
      cancelled.insert(record.confirmation.id)
    }
  }

  /// Called after the controller's inner proof. One bounded fresh socket query
  /// includes secondary ports changed during that await. Do not recurse into
  /// service association/controller verification and create a validation loop.
  private func validateSubmission(_ record: Pending) async throws {
    do {
      try check(record)
      let snapshot = await inventory.freshSnapshot(scope: .allVisible)
      try check(record)
      guard snapshot.result.scope == .allVisible, snapshot.result.isReady, !snapshot.isStale else {
        throw PortActionError(reason: .queryFailed)
      }
      let sockets = Set(
        snapshot.result.sockets.filter { record.verified.affectedPIDs.contains($0.pid) })
      guard sockets == record.sockets else { throw PortActionError(reason: .socketsChanged) }
      let latestConfig = try await configuration()
      try check(record)
      guard latestConfig == record.configuration else {
        throw PortActionError(reason: .associationChanged)
      }
      let latestPolicy = await policy()
      try check(record)
      guard latestPolicy.isValid, latestPolicy.settings.enabled, latestPolicy == record.policy,
        record.sockets.allSatisfy({ !latestPolicy.settings.protectedPorts.contains($0.port) })
      else { throw PortActionError(reason: .policyChanged) }
      guard try readStamps(verified: record.verified, sockets: record.sockets) == record.stamps
      else {
        throw PortActionError(reason: .identityChanged)
      }
      try check(record)
    } catch {
      let reason = (error as? PortActionError)?.reason ?? .associationChanged
      submissionRefusals[record.confirmation.id] = reason
      throw PortActionError(reason: reason)
    }
  }

  private func revalidate(_ record: Pending) async throws {
    try check(record)
    let snapshot = await inventory.freshSnapshot(scope: .allVisible)
    try check(record)
    let resolved = await associations.resolve(
      snapshot: snapshot, configuration: record.configuration)
    try check(record)
    let verified = try verifiedAssociation(
      snapshot: snapshot, resolved: resolved, pid: record.confirmation.pid)
    guard verified == record.verified,
      resolved.configurationSignature == record.configurationSignature
    else { throw PortActionError(reason: .associationChanged) }
    let sockets = Set(snapshot.result.sockets.filter { verified.affectedPIDs.contains($0.pid) })
    guard sockets == record.sockets else { throw PortActionError(reason: .socketsChanged) }
    let latestConfig: DshLaunchConfiguration
    do { latestConfig = try await configuration() } catch {
      try check(record)
      throw PortActionError(reason: .associationChanged)
    }
    try check(record)
    guard latestConfig == record.configuration else {
      throw PortActionError(reason: .associationChanged)
    }
    let latestPolicy = await policy()
    try check(record)
    guard latestPolicy.isValid, latestPolicy.settings.enabled,
      latestPolicy == record.policy,
      sockets.allSatisfy({ !latestPolicy.settings.protectedPorts.contains($0.port) })
    else { throw PortActionError(reason: .policyChanged) }
    guard try readStamps(verified: verified, sockets: sockets) == record.stamps else {
      throw PortActionError(reason: .identityChanged)
    }
    try check(record)
  }

  private func verifiedAssociation(
    snapshot: PortScanSnapshot, resolved: ServiceAssociationResult, pid: Int32
  ) throws -> DshVerifiedAssociation {
    guard snapshot.result.scope == .allVisible, snapshot.result.isReady, !snapshot.isStale,
      resolved.isComplete, resolved.snapshotID == snapshot.snapshotID,
      resolved.generation == snapshot.generation
    else { throw PortActionError(reason: .queryFailed) }
    guard let verified = resolved.verifiedDsh,
      !verified.signature.isEmpty, !verified.sockets.isEmpty,
      verified.affectedPIDs.contains(pid), verified.affectedPIDs.allSatisfy({ $0 > 1 }),
      Set(verified.affectedIdentities.keys) == verified.affectedPIDs,
      Set(snapshot.result.sockets).isSuperset(of: verified.sockets),
      verified.sockets.allSatisfy({ verified.affectedPIDs.contains($0.pid) })
    else { throw PortActionError(reason: .associationChanged) }
    let sockets = snapshot.result.sockets.filter { verified.affectedPIDs.contains($0.pid) }
    guard sockets.contains(where: { $0.pid == pid }),
      sockets.allSatisfy({
        resolved.association(for: $0.pid)?.kind == .externalDshVerified
          && resolved.association(for: $0.pid)?.serviceID == "dsh"
      })
    else { throw PortActionError(reason: .protectedProcess) }
    return verified
  }

  private func readStamps(
    verified: DshVerifiedAssociation, sockets: Set<PortSocketObservation>
  ) throws -> [Int32: NativeIdentityStamp] {
    var stamps: [Int32: NativeIdentityStamp] = [:]
    for pid in verified.affectedPIDs {
      guard let expected = verified.affectedIdentities[pid],
        let stamp = try? stampReader(pid), stamp.pid == pid,
        stamp.realUID == stamp.effectiveUID,
        PortSocketObservation.sameInstance(stamp.identity(), expected)
      else { throw PortActionError(reason: .identityChanged) }
      stamps[pid] = stamp
    }
    guard
      sockets.allSatisfy({ socket in
        guard let stamp = stamps[socket.pid], socket.uid == stamp.effectiveUID else { return false }
        return socket.identity.map { PortSocketObservation.sameInstance($0, stamp.identity()) }
          ?? true
      })
    else { throw PortActionError(reason: .identityChanged) }
    return stamps
  }

  private func checkCancellation() throws {
    guard !Task.isCancelled else { throw PortActionError(reason: .cancelled) }
  }

  private func check(_ record: Pending) throws {
    try checkCancellation()
    guard !cancelled.contains(record.confirmation.id) else {
      throw PortActionError(reason: .cancelled)
    }
    guard now() < record.confirmation.expiresAt, monotonicNow() < record.monotonicDeadline else {
      throw PortActionError(reason: .expired)
    }
  }

  private func scheduleExpiry(_ record: Pending) {
    let id = record.confirmation.id
    let delay = max(0, min(30, record.confirmation.expiresAt.timeIntervalSince(now())))
    let remaining = max(
      .zero, min(.seconds(delay), monotonicNow().duration(to: record.monotonicDeadline)))
    expiryTasks[id] = Task { [weak self] in
      do { try await Task.sleep(for: remaining) } catch { return }
      await self?.expire(id)
    }
  }

  private func expire(_ id: UUID) async {
    guard let record = pending.removeValue(forKey: id) else { return }
    expiryTasks.removeValue(forKey: id)?.cancel()
    _ = await finish(record, result: Self.refused(.expired))
  }

  private func finish(_ record: Pending, result: PortActionResult) async -> PortActionResult {
    var finalResult = result
    do {
      try await audit.append(
        event(record, stage: .result, outcome: result.outcome, reason: result.reason))
    } catch {
      finalResult = PortActionResult(
        outcome: result.outcome, reason: result.reason, didAct: result.didAct,
        auditWriteFailed: true)
    }
    await release(record)
    return finalResult
  }

  private func event(
    _ record: Pending, stage: PortAuditStage, outcome: PortAuditOutcome, reason: PortAuditReason
  ) -> PortAuditEvent {
    let digest = record.stamps[record.confirmation.pid].map(PortActionDigest.identity)
    let elapsed = now().timeIntervalSince(record.preparedAt)
    return PortAuditEvent(
      operationID: record.confirmation.id, timestamp: now(), action: .serviceStop,
      ports: record.confirmation.ports, pid: record.confirmation.pid,
      identityDigest: digest, associationID: .dsh, stage: stage, outcome: outcome, reason: reason,
      durationMs: elapsed.isFinite ? Int(max(0, min(elapsed, 86_400)) * 1000) : 0)
  }

  private func release(_ record: Pending) async {
    let id = record.confirmation.id
    active.removeValue(forKey: id)
    cancelled.remove(id)
    submissionRefusals.removeValue(forKey: id)
    expiryTasks.removeValue(forKey: id)?.cancel()
    await dispatcher.releaseDshForPorts(record.reservation)
  }

  private func refusal(_ error: any Error) -> PortActionResult {
    Self.refused((error as? PortActionError)?.reason ?? .queryFailed)
  }

  private static func refused(_ reason: PortAuditReason) -> PortActionResult {
    PortActionResult(
      outcome: reason == .cancelled ? .cancelled : .refused, reason: reason, didAct: false)
  }

  private static func socketOrder(_ lhs: PortSocketObservation, _ rhs: PortSocketObservation)
    -> Bool
  {
    if lhs.pid != rhs.pid { return lhs.pid < rhs.pid }
    if lhs.port != rhs.port { return lhs.port < rhs.port }
    if lhs.fileDescriptor != rhs.fileDescriptor { return lhs.fileDescriptor < rhs.fileDescriptor }
    return lhs.address < rhs.address
  }
}
