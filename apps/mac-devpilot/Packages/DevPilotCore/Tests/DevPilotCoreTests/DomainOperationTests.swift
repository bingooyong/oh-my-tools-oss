import Foundation
import Testing

@testable import DevPilotCore

private struct FixedDomainClock: DomainClock {
  let instant = Date(timeIntervalSince1970: 1_800_000_000)
  func now() -> Date { instant }
}

private actor OperationGate {
  private var continuation: CheckedContinuation<Void, Never>?
  private var entered = false
  private var observers: [CheckedContinuation<Void, Never>] = []
  private var released = false
  private(set) var calls = 0

  func run() async -> OperationOutcome {
    calls += 1
    entered = true
    for observer in observers { observer.resume() }
    observers.removeAll()
    if !released {
      await withCheckedContinuation { continuation = $0 }
    }
    return .succeeded(exitCode: 0)
  }

  func waitUntilEntered() async {
    if !entered { await withCheckedContinuation { observers.append($0) } }
  }

  func release() {
    released = true
    continuation?.resume()
    continuation = nil
  }
}

@Suite("Domain operation coordination", .timeLimit(.minutes(1)))
struct DomainOperationTests {
  let digest = ConfigurationDigest(rawValue: "fixture-config")

  @Test func tenDuplicateStartsShareOneOperation() async throws {
    let coordinator = OperationCoordinator(clock: FixedDomainClock())
    let gate = OperationGate()
    let submissions = await withTaskGroup(of: OperationSubmission.self) { group in
      for _ in 0..<10 {
        group.addTask {
          await coordinator.submit(serviceID: "test.web", action: .start, configDigest: digest) {
            _ in
            await gate.run()
          }
        }
      }
      var results: [OperationSubmission] = []
      for await result in group { results.append(result) }
      return results
    }
    let handles = submissions.compactMap(\.handle)
    #expect(handles.count == 10)
    #expect(Set(handles.map(\.record.id)).count == 1)
    #expect(submissions.filter { if case .accepted = $0 { true } else { false } }.count == 1)
    await gate.waitUntilEntered()
    #expect(await gate.calls == 1)
    await gate.release()
    for handle in handles {
      let result = await handle.result()
      #expect(result.outcome == .succeeded(exitCode: 0))
      #expect(result.finishedAt == FixedDomainClock().instant)
    }
    #expect(await coordinator.activeOperation(for: "test.web") == nil)
  }

  @Test func conflictAndChangedConfigurationAreBusyWithoutQueueing() async throws {
    let coordinator = OperationCoordinator(clock: FixedDomainClock())
    let gate = OperationGate()
    let first = await coordinator.submit(
      serviceID: "test.web", action: .start, configDigest: digest
    ) { _ in
      await gate.run()
    }
    let handle = try #require(first.handle)
    for action in [ServiceAction.stop, .restart] {
      let result = await coordinator.submit(
        serviceID: "test.web", action: action, configDigest: digest
      ) { _ in
        Issue.record("A conflicting operation must not run")
        return .failed(.invalidRequest)
      }
      if case .busy(let active) = result {
        #expect(active.id == handle.record.id)
      } else {
        Issue.record("Expected busy")
      }
    }
    let replaced = await coordinator.submit(
      serviceID: "test.web", action: .start,
      configDigest: ConfigurationDigest(rawValue: "new-config")
    ) { _ in
      Issue.record("A new config must not join an old in-flight operation")
      return .failed(.invalidRequest)
    }
    if case .busy = replaced {} else { Issue.record("Expected config conflict") }
    await gate.release()
    _ = await handle.result()
    let retry = await coordinator.submit(serviceID: "test.web", action: .stop, configDigest: digest)
    { _ in
      .failed(.timedOut)
    }
    let retryHandle = try #require(retry.handle)
    #expect(retryHandle.record.id != handle.record.id)
    #expect(await retryHandle.result().outcome == .failed(.timedOut))
  }

  @Test func otherServicesProgressAndWaiterCancellationDoesNotCancelOwner() async throws {
    let coordinator = OperationCoordinator(clock: FixedDomainClock())
    let gate = OperationGate()
    let first = await coordinator.submit(serviceID: "test.a", action: .start, configDigest: digest)
    { _ in
      await gate.run()
    }
    let firstHandle = try #require(first.handle)
    await gate.waitUntilEntered()
    let waiter = Task { await firstHandle.result() }
    waiter.cancel()
    let second = await coordinator.submit(serviceID: "test.b", action: .start, configDigest: digest)
    { _ in
      .succeeded(exitCode: 0)
    }
    let secondHandle = try #require(second.handle)
    #expect(await secondHandle.result().outcome == .succeeded(exitCode: 0))
    #expect(await coordinator.activeOperation(for: "test.a")?.id == firstHandle.record.id)
    await gate.release()
    #expect(await waiter.value.outcome == .succeeded(exitCode: 0))
  }

  @Test func restartReconciliationOnlyAcceptsProbeCapability() async {
    let initial = ServiceSnapshot.reconciling(serviceID: "test.colima")
    #expect(initial.status == .reconciling)
    let service = ServiceDefinition(
      id: "test.colima", name: "Fixture", config: .colima(.init(profile: "fixture")))
    let reconciler = ReadOnlyReconciler(clock: FixedDomainClock())
    let snapshot = await reconciler.reconcile(service: service) { _ in
      ProbeEvidence(tool: .value(.available), colima: .value(.stopped))
    }
    #expect(snapshot.status == .stopped)
    #expect(snapshot.probe?.checkedAt == FixedDomainClock().instant)
    // There is deliberately no executor/perform/replay capability in this boundary.
  }

  @Test func openWebCannotBecomeCommandExecution() async {
    let coordinator = OperationCoordinator(clock: FixedDomainClock())
    let submission = await coordinator.submit(
      serviceID: "test.web", action: .openWeb, configDigest: digest
    ) { _ in
      Issue.record("Open Web must not execute a CLI action")
      return .failed(.invalidRequest)
    }
    if case .rejected(.unsupportedAction) = submission {
    } else {
      Issue.record("Expected separate Open Web routing")
    }
  }

  @Test func successfulCommandStillRequiresAValidProbe() async throws {
    let coordinator = OperationCoordinator(clock: FixedDomainClock())
    let submission = await coordinator.submit(
      serviceID: "fixture", action: .start, configDigest: digest
    ) { _ in
      .succeeded(exitCode: 0)
    }
    let operation = try #require(submission.handle)
    #expect(await operation.result().outcome == .succeeded(exitCode: 0))
    let service = ServiceDefinition(
      id: "fixture", name: "Fixture", config: .colima(.init(profile: "fixture")))
    let snapshot = await ReadOnlyReconciler(clock: FixedDomainClock()).reconcile(service: service) {
      _ in
      ProbeEvidence(tool: .value(.available), colima: .unavailable(.malformedOutput))
    }
    #expect(snapshot.status == .unknown)
    #expect(snapshot.probe?.error == .malformedOutput)
  }
}
