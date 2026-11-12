import Foundation
import Testing

@testable import DevPilotCore

private actor RouterGate {
  private var entered = false
  private var released = false
  private var observers: [CheckedContinuation<Void, Never>] = []
  private var waiter: CheckedContinuation<Void, Never>?

  func hold() async {
    entered = true
    for observer in observers { observer.resume() }
    observers.removeAll()
    guard !released else { return }
    await withCheckedContinuation { waiter = $0 }
  }

  func waitUntilEntered() async {
    guard !entered else { return }
    await withCheckedContinuation { observers.append($0) }
  }

  func release() {
    released = true
    waiter?.resume()
    waiter = nil
  }
}

private final class RouterClock: @unchecked Sendable {
  private let lock = NSLock()
  private var value = Date()
  private var monotonicValue = ContinuousClock.now
  func now() -> Date {
    lock.lock()
    defer { lock.unlock() }
    return value
  }
  func monotonicNow() -> ContinuousClock.Instant {
    lock.lock()
    defer { lock.unlock() }
    return monotonicValue
  }
  func advance(by interval: TimeInterval) {
    lock.lock()
    value = value.addingTimeInterval(interval)
    monotonicValue = monotonicValue.advanced(by: .seconds(interval))
    lock.unlock()
  }
  func rollBackWallClock(by interval: TimeInterval) {
    lock.lock()
    value = value.addingTimeInterval(-interval)
    lock.unlock()
  }
}

private final class RouterStamps: @unchecked Sendable {
  private let lock = NSLock()
  private var values: [Int32: NativeIdentityStamp]
  init(_ values: [Int32: NativeIdentityStamp]) { self.values = values }
  func read(_ pid: Int32) throws -> NativeIdentityStamp {
    lock.lock()
    defer { lock.unlock() }
    guard let value = values[pid] else { throw ProcessDetailsIssue.unavailable }
    return value
  }
  func replace(_ pid: Int32) {
    lock.lock()
    defer { lock.unlock() }
    guard let old = values[pid] else { return }
    values[pid] = NativeIdentityStamp(
      pid: old.pid, realUID: old.realUID, effectiveUID: old.effectiveUID,
      startSeconds: old.startSeconds + 1, startMicroseconds: old.startMicroseconds,
      executableURL: old.executableURL)
  }
}

enum RouterChange: CaseIterable, Sendable {
  case policy, configuration, association, identity, socket, partial, wrongScope
  case wrongSnapshot, wrongGeneration, incompleteAssociation, protectedPort
}

enum RouterRead: CaseIterable, Sendable { case scan, association, configuration, policy }

private actor RouterEvidence: PortInventoryProviding, KnownServiceResolving {
  let originalProof: DshVerifiedAssociation
  var sockets: [PortSocketObservation]
  var settings = PortsPreferences()
  var revision = "r1"
  var configuration = try! DshLaunchConfiguration(workingDirectory: "/tmp/dsh-router-fixture")
  var change: RouterChange?
  var generation: UInt64 = 0
  var holdRead: RouterRead?
  var gate: RouterGate?

  init(proof: DshVerifiedAssociation, sockets: [PortSocketObservation]) {
    originalProof = proof
    self.sockets = sockets
  }

  func pauseNext(_ read: RouterRead, at gate: RouterGate) {
    holdRead = read
    self.gate = gate
  }

  private func pause(_ read: RouterRead) async {
    guard holdRead == read, let gate else { return }
    holdRead = nil
    self.gate = nil
    await gate.hold()
  }

  func mutate(_ change: RouterChange) throws {
    self.change = change
    switch change {
    case .policy: settings.enabled = false
    case .configuration:
      configuration = try DshLaunchConfiguration(workingDirectory: "/tmp/changed-router-fixture")
    case .protectedPort: settings.protectedPorts = [5080]
    default: break
    }
  }

  func policyValue() async -> PortsPolicySnapshot {
    await pause(.policy)
    return PortsPolicySnapshot(settings: settings, revision: revision, isValid: true)
  }

  func configurationValue() async -> DshLaunchConfiguration {
    await pause(.configuration)
    return configuration
  }

  func snapshot(refresh: Bool, scope: PortScanScope) async -> PortScanSnapshot {
    await freshSnapshot(scope: scope)
  }

  func freshSnapshot(scope: PortScanScope) async -> PortScanSnapshot {
    await pause(.scan)
    generation += 1
    var current = sockets
    if change == .socket {
      let old = sockets.last!
      current.append(
        PortSocketObservation(
          pid: old.pid, uid: old.uid, processName: old.processName, fileDescriptor: "99",
          address: "127.0.0.1", port: 6080, family: .ipv4, identity: old.identity))
    }
    return PortScanSnapshot(
      result: ListenerScanResult(
        scope: change == .wrongScope ? .process(4242) : .allVisible,
        observedAt: Date(), elapsed: .zero, sockets: current,
        status: change == .partial ? .partial : .ready), generation: generation)
  }

  func resolve(snapshot: PortScanSnapshot, configuration: DshLaunchConfiguration?) async
    -> ServiceAssociationResult
  {
    await pause(.association)
    let proof = DshVerifiedAssociation(
      sessionName: originalProof.sessionName, workingDirectory: originalProof.workingDirectory,
      sockets: originalProof.sockets,
      signature: change == .association ? "changed-proof" : originalProof.signature,
      affectedPIDs: originalProof.affectedPIDs,
      affectedIdentities: originalProof.affectedIdentities)
    return ServiceAssociationResult(
      snapshotID: change == .wrongSnapshot ? UUID() : snapshot.snapshotID,
      generation: change == .wrongGeneration ? snapshot.generation + 1 : snapshot.generation,
      configurationSignature: "router-config",
      associations: Dictionary(
        uniqueKeysWithValues: proof.affectedPIDs.map {
          (
            $0,
            PortServiceAssociation(
              pid: $0, kind: .externalDshVerified, serviceID: "dsh", signature: proof.signature)
          )
        }),
      isComplete: change != .incompleteAssociation, verifiedDsh: proof)
  }
}

private actor RouterAudit: PortAuditRecording {
  private(set) var events: [PortAuditEvent] = []
  var failedStage: PortAuditStage?
  var afterIntent: (@Sendable () async -> Void)?
  func fail(_ stage: PortAuditStage) { failedStage = stage }
  func afterIntent(_ operation: @escaping @Sendable () async -> Void) { afterIntent = operation }
  func append(_ event: PortAuditEvent) async throws {
    // Production encoding rejects duplicate ports and malformed audit events.
    _ = try JSONEncoder().encode(event)
    if event.stage == failedStage { throw OperationJournalError.ioFailed }
    events.append(event)
    if event.stage == .intent { await afterIntent?() }
  }
}

private actor RouterLifecycle: DshLifecycleManaging {
  let clock: RouterClock
  var lifetime: TimeInterval = 30
  var prepareGate: RouterGate?
  var stopGate: RouterGate?
  var stopFailure: DshLifecycleError?
  private(set) var stopCalls = 0
  private(set) var prepareCalls = 0
  init(clock: RouterClock) { self.clock = clock }
  func setLifetime(_ value: TimeInterval) { lifetime = value }
  func holdPreparation(at gate: RouterGate) { prepareGate = gate }
  func holdStop(at gate: RouterGate) { stopGate = gate }
  func refuseStop(_ error: DshLifecycleError) { stopFailure = error }
  func start(configuration: DshLaunchConfiguration) async -> DshOperationResult { .succeeded }
  func prepareStop(configuration: DshLaunchConfiguration) async throws -> DshStopConfirmation {
    prepareCalls += 1
    if let prepareGate { await prepareGate.hold() }
    return DshStopConfirmation(
      sessionName: "dshweb", workingDirectory: configuration.workingDirectory.path,
      listenerPIDs: [4242], expiresAt: clock.now().addingTimeInterval(lifetime))
  }
  func stop(_ confirmation: DshStopConfirmation, configuration: DshLaunchConfiguration) async
    -> DshOperationResult
  {
    stopCalls += 1
    if let stopGate { await stopGate.hold() }
    return .succeeded
  }

  func stopForPorts(
    _ confirmation: DshStopConfirmation, configuration: DshLaunchConfiguration,
    beforeSubmit: @escaping @Sendable () async throws -> Void
  ) async -> DshStopSubmissionResult {
    // Model the controller's slow inner verifiedSnapshot before its final guard.
    if let stopGate { await stopGate.hold() }
    if let stopFailure {
      return DshStopSubmissionResult(result: .failed(stopFailure), didSubmit: false)
    }
    do {
      try await beforeSubmit()
      try Task.checkCancellation()
    } catch {
      return DshStopSubmissionResult(result: .failed(.identityChanged), didSubmit: false)
    }
    stopCalls += 1
    return DshStopSubmissionResult(result: .succeeded, didSubmit: true)
  }
}

@MainActor
private struct RouterFixture {
  let clock: RouterClock
  let stamps: RouterStamps
  let evidence: RouterEvidence
  let audit: RouterAudit
  let lifecycle: RouterLifecycle
  let dashboard: ServiceDashboardModel
  let router: PortServiceStopRouter

  init() {
    let clock = RouterClock()
    let stampValues = Dictionary(
      uniqueKeysWithValues: [Int32(4242), 4243, 4244].map { pid in
        (
          pid,
          NativeIdentityStamp(
            pid: pid, realUID: getuid(), effectiveUID: geteuid(), startSeconds: 1_700_000_000,
            startMicroseconds: UInt64(pid),
            executableURL: URL(fileURLWithPath: "/tmp/router-helper"))
        )
      })
    let definitions: [(Int32, String, UInt16, String, PortAddressFamily)] = [
      (4242, "7", 3080, "127.0.0.1", .ipv4),
      (4242, "8", 3080, "[::1]", .ipv6),
      (4243, "9", 4080, "127.0.0.1", .ipv4),
      (4243, "10", 5080, "127.0.0.1", .ipv4),
    ]
    let sockets = definitions.map { pid, fd, port, address, family in
      PortSocketObservation(
        pid: pid, uid: getuid(), processName: "fixture-node", fileDescriptor: fd,
        address: address, port: port, family: family, identity: stampValues[pid]?.identity())
    }
    let proof = DshVerifiedAssociation(
      sessionName: "dshweb", workingDirectory: URL(fileURLWithPath: "/tmp/dsh-router-fixture"),
      sockets: Set(sockets.filter { $0.port == 3080 }), signature: "fixture-proof",
      affectedPIDs: [4242, 4243, 4244], affectedIdentities: stampValues.mapValues { $0.identity() })
    let stamps = RouterStamps(stampValues)
    let evidence = RouterEvidence(proof: proof, sockets: sockets)
    let audit = RouterAudit()
    let lifecycle = RouterLifecycle(clock: clock)
    let dashboard = ServiceDashboardModel(
      colima: RouterColima(), dsh: RouterDsh(), dshLifecycle: lifecycle)
    self.clock = clock
    self.stamps = stamps
    self.evidence = evidence
    self.audit = audit
    self.lifecycle = lifecycle
    self.dashboard = dashboard
    router = PortServiceStopRouter(
      inventory: evidence, associations: evidence, audit: audit, dispatcher: dashboard,
      policy: { await evidence.policyValue() },
      configuration: { await evidence.configurationValue() }, now: clock.now,
      stampReader: stamps.read, monotonicNow: clock.monotonicNow)
  }

  func assertReleased() {
    let reservation = dashboard.reserveDshForPorts()
    #expect(reservation != nil)
    if let reservation { dashboard.releaseDshForPorts(reservation) }
  }
}

@MainActor
@Suite("Ports service stop router")
struct PortServiceStopRouterTests {
  @Test func readonlyPolicyAllowsServiceStopWithCompleteMultiPIDFootprint() async throws {
    let fixture = RouterFixture()
    let confirmation = try await fixture.router.prepare(pid: 4243)
    #expect(confirmation.ports == [3080, 4080, 5080])
    #expect(confirmation.sockets.count == 4)
    #expect(Set(confirmation.sockets.map(\.pid)) == [4242, 4243])
    #expect(!((await fixture.evidence.policyValue()).permitsTermination))
    #expect(fixture.dashboard.pendingDshStop == nil)
    #expect(fixture.dashboard.reserveDshForPorts() == nil)
    let result = await fixture.router.confirm(confirmation)
    #expect(result.didAct && !result.auditWriteFailed)
    #expect(await fixture.lifecycle.stopCalls == 1)
    let events = await fixture.audit.events
    #expect(events.count == 2 && events.allSatisfy { $0.ports == [3080, 4080, 5080] })
    #expect(events.allSatisfy { $0.associationID == .dsh })
    fixture.assertReleased()
    #expect(await fixture.router.confirm(confirmation).reason == .invalidProof)
    #expect(await fixture.lifecycle.stopCalls == 1)
  }

  @Test func intentFailurePreventsStopAndReleasesLane() async throws {
    let fixture = RouterFixture()
    await fixture.audit.fail(.intent)
    let confirmation = try await fixture.router.prepare(pid: 4242)
    let result = await fixture.router.confirm(confirmation)
    #expect(!result.didAct && result.reason == .auditUnavailable && result.auditWriteFailed)
    #expect(await fixture.lifecycle.stopCalls == 0)
    fixture.assertReleased()
  }

  @Test func resultFailureDoesNotRepeatSubmittedStop() async throws {
    let fixture = RouterFixture()
    await fixture.audit.fail(.result)
    let confirmation = try await fixture.router.prepare(pid: 4242)
    let result = await fixture.router.confirm(confirmation)
    #expect(result.didAct && result.auditWriteFailed)
    #expect(await fixture.lifecycle.stopCalls == 1)
    #expect(await fixture.audit.events.count == 1)
    #expect(await fixture.router.confirm(confirmation).reason == .invalidProof)
    #expect(await fixture.lifecycle.stopCalls == 1)
    fixture.assertReleased()
  }

  @Test(arguments: [false, true])
  func forgedConfirmationConsumesAndReleasesOriginal(cancel: Bool) async throws {
    let fixture = RouterFixture()
    let original = try await fixture.router.prepare(pid: 4242)
    let forged = PortActionConfirmation(
      id: original.id, action: original.action, pid: 9999, processName: original.processName,
      executableURL: original.executableURL, sockets: original.sockets,
      expiresAt: original.expiresAt, serviceName: original.serviceName,
      workingDirectory: original.workingDirectory)
    if cancel {
      await fixture.router.cancel(forged)
    } else {
      #expect(await fixture.router.confirm(forged).reason == .invalidProof)
    }
    #expect(await fixture.router.confirm(original).reason == .invalidProof)
    #expect(await fixture.lifecycle.stopCalls == 0)
    #expect(await fixture.audit.events.last?.reason == .invalidProof)
    fixture.assertReleased()
  }

  @Test(arguments: RouterChange.allCases)
  func changedEvidenceAfterIntentRefusesWithAudit(change: RouterChange) async throws {
    let fixture = RouterFixture()
    let confirmation = try await fixture.router.prepare(pid: 4242)
    await fixture.audit.afterIntent {
      if change == .identity {
        fixture.stamps.replace(4244)
      } else {
        try? await fixture.evidence.mutate(change)
      }
    }
    let result = await fixture.router.confirm(confirmation)
    #expect(!result.didAct && result.outcome == .refused)
    #expect(await fixture.lifecycle.stopCalls == 0)
    let events = await fixture.audit.events
    #expect(events.count == 2 && events.last?.outcome == .refused)
    fixture.assertReleased()
  }

  @Test func changedConfigurationBeforeConfirmWritesOnlyRefusal() async throws {
    let fixture = RouterFixture()
    let confirmation = try await fixture.router.prepare(pid: 4242)
    try await fixture.evidence.mutate(.configuration)
    let result = await fixture.router.confirm(confirmation)
    #expect(result.reason == .associationChanged && !result.didAct)
    #expect(await fixture.audit.events.count == 1)
    #expect(await fixture.audit.events.first?.stage == .result)
    #expect(await fixture.lifecycle.stopCalls == 0)
    fixture.assertReleased()
  }

  @Test func initialIdentityMustMatchVerifiedAssociation() async {
    let fixture = RouterFixture()
    fixture.stamps.replace(4244)
    await #expect(throws: PortActionError(reason: .identityChanged)) {
      try await fixture.router.prepare(pid: 4242)
    }
    #expect(await fixture.lifecycle.prepareCalls == 0)
    fixture.assertReleased()
  }

  @Test(arguments: [
    RouterChange.partial, .wrongScope, .wrongSnapshot, .wrongGeneration, .incompleteAssociation,
  ])
  func incompleteInitialEvidenceCannotPrepare(change: RouterChange) async throws {
    let fixture = RouterFixture()
    try await fixture.evidence.mutate(change)
    await #expect(throws: PortActionError(reason: .queryFailed)) {
      try await fixture.router.prepare(pid: 4242)
    }
    #expect(await fixture.lifecycle.prepareCalls == 0)
    fixture.assertReleased()
  }

  @Test func innerExpiryBoundsDisplayAndPendingExpiryReleasesLane() async throws {
    let fixture = RouterFixture()
    await fixture.lifecycle.setLifetime(3)
    let confirmation = try await fixture.router.prepare(pid: 4242)
    #expect(confirmation.expiresAt == fixture.clock.now().addingTimeInterval(3))
    fixture.clock.advance(by: 4)
    let fresh = try await fixture.router.prepare(pid: 4242)
    #expect(await fixture.audit.events.first?.reason == .expired)
    #expect(await fixture.router.confirm(confirmation).reason == .invalidProof)
    await fixture.router.cancel(fresh)
    fixture.assertReleased()
  }

  @Test func expiryAfterIntentWritePreventsServiceStop() async throws {
    let fixture = RouterFixture()
    let confirmation = try await fixture.router.prepare(pid: 4242)
    await fixture.audit.afterIntent { fixture.clock.advance(by: 31) }
    let result = await fixture.router.confirm(confirmation)
    #expect(result.reason == .expired && !result.didAct)
    #expect(await fixture.lifecycle.stopCalls == 0)
    #expect(await fixture.audit.events.last?.reason == .expired)
    fixture.assertReleased()
  }

  @Test func cancelledInnerPreparationNeverPublishesProofOrKeepsLane() async throws {
    let fixture = RouterFixture()
    let gate = RouterGate()
    await fixture.lifecycle.holdPreparation(at: gate)
    let task = Task { try await fixture.router.prepare(pid: 4242) }
    await gate.waitUntilEntered()
    task.cancel()
    await gate.release()
    await #expect(throws: PortActionError(reason: .cancelled)) { try await task.value }
    #expect(await fixture.lifecycle.stopCalls == 0)
    fixture.assertReleased()
  }

  @Test(arguments: RouterRead.allCases)
  func cancellationDuringPostIntentAwaitPreventsStop(read: RouterRead) async throws {
    let fixture = RouterFixture()
    let confirmation = try await fixture.router.prepare(pid: 4242)
    let gate = RouterGate()
    await fixture.audit.afterIntent { await fixture.evidence.pauseNext(read, at: gate) }
    let task = Task { await fixture.router.confirm(confirmation) }
    await gate.waitUntilEntered()
    task.cancel()
    await gate.release()
    let result = await task.value
    #expect(result.reason == .cancelled && !result.didAct)
    #expect(await fixture.lifecycle.stopCalls == 0)
    fixture.assertReleased()
  }

  @Test func explicitCancelDuringIntentAwaitInvalidatesConsumedConfirmation() async throws {
    let fixture = RouterFixture()
    let confirmation = try await fixture.router.prepare(pid: 4242)
    let gate = RouterGate()
    await fixture.audit.afterIntent { await gate.hold() }
    let task = Task { await fixture.router.confirm(confirmation) }
    await gate.waitUntilEntered()
    await fixture.router.cancel(confirmation)
    await gate.release()
    #expect(await task.value.reason == .cancelled)
    #expect(await fixture.lifecycle.stopCalls == 0)
    fixture.assertReleased()
  }

  @Test func concurrentPrepareAndCardStopShareOneLane() async throws {
    let fixture = RouterFixture()
    let gate = RouterGate()
    await fixture.lifecycle.holdPreparation(at: gate)
    let first = Task { try await fixture.router.prepare(pid: 4242) }
    await gate.waitUntilEntered()
    await #expect(throws: PortActionError(reason: .busy)) {
      try await fixture.router.prepare(pid: 4243)
    }
    let config = await fixture.evidence.configurationValue()
    #expect(fixture.dashboard.prepareDshStop(configuration: config) == nil)
    #expect(fixture.dashboard.startDsh(configuration: config) == nil)
    await gate.release()
    let confirmation = try await first.value
    await fixture.router.cancel(confirmation)
    #expect(await fixture.lifecycle.prepareCalls == 1)
    #expect(await fixture.lifecycle.stopCalls == 0)
    fixture.assertReleased()
  }

  @Test(arguments: [
    RouterChange.policy, .configuration, .protectedPort, .identity, .socket, .partial, .wrongScope,
  ])
  func changedEvidenceDuringInnerControllerAwaitPreventsSubmission(change: RouterChange)
    async throws
  {
    let fixture = RouterFixture()
    let confirmation = try await fixture.router.prepare(pid: 4242)
    let gate = RouterGate()
    await fixture.lifecycle.holdStop(at: gate)
    let task = Task { await fixture.router.confirm(confirmation) }
    await gate.waitUntilEntered()
    if change == .identity {
      fixture.stamps.replace(4244)
    } else {
      try await fixture.evidence.mutate(change)
    }
    await gate.release()
    let result = await task.value
    #expect(!result.didAct && result.outcome == .refused)
    #expect(await fixture.lifecycle.stopCalls == 0)
    #expect(await fixture.audit.events.last?.outcome == .refused)
    fixture.assertReleased()
  }

  @Test(arguments: [false, true])
  func cancellationDuringInnerControllerAwaitPreventsSubmission(explicit: Bool) async throws {
    let fixture = RouterFixture()
    let confirmation = try await fixture.router.prepare(pid: 4242)
    let gate = RouterGate()
    await fixture.lifecycle.holdStop(at: gate)
    let task = Task { await fixture.router.confirm(confirmation) }
    await gate.waitUntilEntered()
    if explicit { await fixture.router.cancel(confirmation) } else { task.cancel() }
    await gate.release()
    let result = await task.value
    #expect(!result.didAct && result.reason == .cancelled)
    #expect(await fixture.lifecycle.stopCalls == 0)
    fixture.assertReleased()
  }

  @Test func expiryDuringInnerControllerAwaitPreventsSubmission() async throws {
    let fixture = RouterFixture()
    let confirmation = try await fixture.router.prepare(pid: 4242)
    let gate = RouterGate()
    await fixture.lifecycle.holdStop(at: gate)
    let task = Task { await fixture.router.confirm(confirmation) }
    await gate.waitUntilEntered()
    fixture.clock.advance(by: 31)
    await gate.release()
    let result = await task.value
    #expect(!result.didAct && result.reason == .expired)
    #expect(await fixture.lifecycle.stopCalls == 0)
    fixture.assertReleased()
  }

  @Test func wallClockRollbackCannotExtendConsumedServiceProof() async throws {
    let fixture = RouterFixture()
    let confirmation = try await fixture.router.prepare(pid: 4242)
    let gate = RouterGate()
    await fixture.lifecycle.holdStop(at: gate)
    let task = Task { await fixture.router.confirm(confirmation) }
    await gate.waitUntilEntered()
    fixture.clock.advance(by: 31)
    fixture.clock.rollBackWallClock(by: 300)
    #expect(fixture.clock.now() < confirmation.expiresAt)
    await gate.release()
    let result = await task.value
    #expect(!result.didAct && result.reason == .expired)
    #expect(await fixture.lifecycle.stopCalls == 0)
    fixture.assertReleased()
  }

  @Test func monotonicExpiryReclaimsPendingLaneAfterWallClockRollback() async throws {
    let fixture = RouterFixture()
    let confirmation = try await fixture.router.prepare(pid: 4242)
    fixture.clock.advance(by: 31)
    fixture.clock.rollBackWallClock(by: 300)
    let replacement = try await fixture.router.prepare(pid: 4242)
    #expect(await fixture.router.confirm(confirmation).reason == .invalidProof)
    #expect(await fixture.audit.events.first?.reason == .expired)
    await fixture.router.cancel(replacement)
    #expect(await fixture.lifecycle.stopCalls == 0)
    fixture.assertReleased()
  }

  @Test(arguments: [DshLifecycleError.busy, .confirmationExpired, .identityChanged])
  func controllerRefusalNeverClaimsCommandWasSubmitted(error: DshLifecycleError) async throws {
    let fixture = RouterFixture()
    let confirmation = try await fixture.router.prepare(pid: 4242)
    await fixture.lifecycle.refuseStop(error)
    await fixture.audit.fail(.result)
    let result = await fixture.router.confirm(confirmation)
    #expect(!result.didAct && result.outcome == .refused && result.auditWriteFailed)
    #expect(await fixture.lifecycle.stopCalls == 0)
    #expect(!result.message.contains("已执行"))
    fixture.assertReleased()
  }
}

private struct RouterColima: ColimaMaintaining {
  func refresh() async -> ColimaMaintenanceStatus { .init(status: .unknown, checkedAt: Date()) }
  func start() async -> OperationOutcome { .failed(.invalidRequest) }
  func stop() async -> OperationOutcome { .failed(.invalidRequest) }
}

private struct RouterDsh: DshStatusChecking {
  func refresh() async -> DshStatusSnapshot {
    .init(
      session: .present, port: .present, listenerPIDs: [4242], httpStatus: nil, httpError: nil,
      checkedAt: Date())
  }
}
