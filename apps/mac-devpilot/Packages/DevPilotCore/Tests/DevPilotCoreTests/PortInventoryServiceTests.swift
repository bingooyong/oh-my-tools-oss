import Foundation
import Testing

@testable import DevPilotCore

private func inventorySocket(port: UInt16 = 43123) -> PortSocketObservation {
  PortSocketObservation(
    pid: 4242, uid: 501, processName: "fixture", fileDescriptor: "3", address: "127.0.0.1",
    port: port, family: .ipv4)
}

private func inventoryResult(
  scope: PortScanScope = .allVisible, sockets: [PortSocketObservation] = [inventorySocket()],
  status: ListenerScanStatus = .ready, issues: [ScanIssue] = [], time: TimeInterval = 100
) -> ListenerScanResult {
  ListenerScanResult(
    scope: scope, observedAt: Date(timeIntervalSince1970: time), elapsed: .milliseconds(1),
    sockets: sockets, status: status, issues: issues)
}

private actor ImmediateInventoryScanner: ListenerScanning {
  private var results: [ListenerScanResult]
  var calls = 0

  init(_ results: [ListenerScanResult] = []) { self.results = results }

  func scan(scope: PortScanScope) async -> ListenerScanResult {
    calls += 1
    return results.isEmpty ? inventoryResult(scope: scope, sockets: []) : results.removeFirst()
  }
}

private actor GatedInventoryScanner: ListenerScanning {
  private var pending: [Int: CheckedContinuation<ListenerScanResult, Never>] = [:]
  private var deadlines: [Int: Task<Void, Never>] = [:]
  private var scopes: [PortScanScope] = []
  private var cancelled: Set<Int> = []
  var calls: Int { scopes.count }
  var cancellations: Int { cancelled.count }

  func scan(scope: PortScanScope) async -> ListenerScanResult {
    let id = scopes.count
    scopes.append(scope)
    return await withTaskCancellationHandler {
      await withCheckedContinuation { continuation in
        pending[id] = continuation
        // A broken test cannot leave a permanently suspended fake request.
        deadlines[id] = Task {
          do { try await Task.sleep(for: .seconds(5)) } catch { return }
          finish(id, status: .failed, issues: [.timedOut])
        }
      }
    } onCancel: {
      Task { await self.recordCancellation(id) }
    }
  }

  private func recordCancellation(_ id: Int) { cancelled.insert(id) }

  func finish(
    _ id: Int, sockets: [PortSocketObservation] = [inventorySocket()],
    status: ListenerScanStatus = .ready, issues: [ScanIssue] = []
  ) {
    guard let continuation = pending.removeValue(forKey: id) else { return }
    deadlines.removeValue(forKey: id)?.cancel()
    continuation.resume(
      returning: inventoryResult(
        scope: scopes[id], sockets: sockets, status: status, issues: issues))
  }
}

private enum InventoryTestFailure: Error { case conditionDidNotSettle }

private actor SequentialInventoryProvider: PortInventoryProviding {
  private var snapshots: [PortScanSnapshot]
  var calls = 0

  init(_ snapshots: [PortScanSnapshot]) { self.snapshots = snapshots }

  func snapshot(refresh: Bool, scope: PortScanScope) async -> PortScanSnapshot {
    calls += 1
    return snapshots.count > 1 ? snapshots.removeFirst() : snapshots[0]
  }
}

private func inventoryEventually(_ condition: @Sendable () async -> Bool) async throws {
  for _ in 0..<500 {
    if await condition() { return }
    try await Task.sleep(for: .milliseconds(2))
  }
  throw InventoryTestFailure.conditionDidNotSettle
}

@Suite("shared scoped listener inventory")
struct PortInventoryServiceTests {
  @Test func freshBarrierWaitsForScanStartedAfterItsInvocation() async throws {
    let scanner = GatedInventoryScanner()
    let inventory = PortInventoryService(scanner: scanner)
    let display = Task { await inventory.snapshot() }
    try await inventoryEventually { await scanner.calls == 1 }
    let action = Task { await inventory.freshSnapshot(scope: .allVisible) }
    try await inventoryEventually { await inventory.activeConsumerCount == 2 }
    #expect(await scanner.calls == 1)
    await scanner.finish(0)
    let old = await display.value
    try await inventoryEventually { await scanner.calls == 2 }
    #expect(await inventory.activeConsumerCount == 1)
    #expect(await scanner.cancellations == 0)
    await scanner.finish(1, sockets: [inventorySocket(port: 43124)])
    let fresh = await action.value
    #expect(fresh.generation > old.generation)
    #expect(fresh.snapshotID != old.snapshotID)
    #expect(fresh.result.sockets.map(\.port) == [43124])
    #expect(await inventory.latestSnapshot() == fresh)
  }

  @Test func concurrentFreshConsumersShareTheNextFlight() async throws {
    let scanner = GatedInventoryScanner()
    let inventory = PortInventoryService(scanner: scanner)
    let display = Task { await inventory.snapshot() }
    try await inventoryEventually { await scanner.calls == 1 }
    let actions = (0..<8).map { _ in
      Task { await inventory.freshSnapshot(scope: .allVisible) }
    }
    try await inventoryEventually { await inventory.activeConsumerCount == 9 }
    await scanner.finish(0)
    #expect(await display.value.result.isReady)
    try await inventoryEventually { await scanner.calls == 2 }
    await scanner.finish(1)
    var received: [PortScanSnapshot] = []
    for task in actions { received.append(await task.value) }
    #expect(Set(received.map(\.snapshotID)).count == 1)
    #expect(Set(received.map(\.generation)) == [2])
    #expect(await scanner.calls == 2)
    #expect(await inventory.activeConsumerCount == 0)
  }

  @Test func cancelledFreshWaiterDoesNotCancelDisplayOrLaunchUnneededNextScan() async throws {
    let scanner = GatedInventoryScanner()
    let inventory = PortInventoryService(scanner: scanner)
    let display = Task { await inventory.snapshot() }
    try await inventoryEventually { await scanner.calls == 1 }
    let action = Task { await inventory.freshSnapshot(scope: .allVisible) }
    try await inventoryEventually { await inventory.activeConsumerCount == 2 }
    action.cancel()
    #expect(await action.value.result.status == .cancelled)
    #expect(await inventory.activeConsumerCount == 1)
    #expect(await scanner.cancellations == 0)
    await scanner.finish(0)
    #expect(await display.value.result.isReady)
    #expect(await scanner.calls == 1)
    #expect(await inventory.activeQueryCount == 0)
  }

  @Test func laterFreshBoundaryDoesNotJoinAnAlreadyStartedFreshFlight() async throws {
    let scanner = GatedInventoryScanner()
    let inventory = PortInventoryService(scanner: scanner)
    let first = Task { await inventory.freshSnapshot(scope: .allVisible) }
    try await inventoryEventually { await scanner.calls == 1 }
    let second = Task { await inventory.freshSnapshot(scope: .allVisible) }
    try await inventoryEventually { await inventory.activeConsumerCount == 2 }
    await scanner.finish(0)
    #expect(await first.value.generation == 1)
    try await inventoryEventually { await scanner.calls == 2 }
    let third = Task { await inventory.freshSnapshot(scope: .allVisible) }
    try await inventoryEventually { await inventory.activeConsumerCount == 2 }
    await scanner.finish(1)
    #expect(await second.value.generation == 2)
    try await inventoryEventually { await scanner.calls == 3 }
    await scanner.finish(2)
    #expect(await third.value.generation == 3)
    #expect(await inventory.activeConsumerCount == 0)
  }

  @Test func freshWaiterSurvivesCancelledPreviousFlightAndIgnoresItsLateSuccess() async throws {
    let scanner = GatedInventoryScanner()
    let inventory = PortInventoryService(scanner: scanner)
    let display = Task { await inventory.snapshot() }
    try await inventoryEventually { await scanner.calls == 1 }
    let action = Task { await inventory.freshSnapshot(scope: .allVisible) }
    try await inventoryEventually { await inventory.activeConsumerCount == 2 }
    display.cancel()
    #expect(await display.value.result.status == .cancelled)
    try await inventoryEventually { await scanner.cancellations == 1 }
    #expect(await inventory.activeConsumerCount == 1)
    await scanner.finish(0)
    try await inventoryEventually { await scanner.calls == 2 }
    #expect(await inventory.latestSnapshot() == nil)
    await scanner.finish(1, sockets: [inventorySocket(port: 43124)])
    let value = await action.value
    #expect(value.result.isReady)
    #expect(value.result.sockets.map(\.port) == [43124])
    #expect(value.generation == 2)
    #expect(await inventory.activeQueryCount == 0)
  }

  @Test func cancellationOfLastFreshConsumerReclaimsItsFlight() async throws {
    let scanner = GatedInventoryScanner()
    let inventory = PortInventoryService(scanner: scanner)
    let action = Task { await inventory.freshSnapshot(scope: .process(4242)) }
    try await inventoryEventually { await scanner.calls == 1 }
    action.cancel()
    #expect(await action.value.result.status == .cancelled)
    try await inventoryEventually { await scanner.cancellations == 1 }
    await scanner.finish(0)
    try await inventoryEventually { await inventory.activeQueryCount == 0 }
    #expect(await inventory.activeConsumerCount == 0)
    #expect(await inventory.latestSnapshot(scope: .process(4242)) == nil)
  }

  @Test func freshWaitersShareExistingBoundsAndPreserveFailureEvidence() async throws {
    let scanner = GatedInventoryScanner()
    let inventory = PortInventoryService(scanner: scanner, maximumConcurrentScopes: 1)
    let display = Task { await inventory.snapshot() }
    try await inventoryEventually { await scanner.calls == 1 }
    let actions = (0..<127).map { _ in
      Task { await inventory.freshSnapshot(scope: .allVisible) }
    }
    try await inventoryEventually { await inventory.activeConsumerCount == 128 }
    #expect(await inventory.freshSnapshot(scope: .allVisible).result.issues == [.queryFailed])
    #expect(await inventory.freshSnapshot(scope: .port(43123)).result.issues == [.queryFailed])
    await scanner.finish(0)
    #expect(await display.value.result.isReady)
    try await inventoryEventually { await scanner.calls == 2 }
    await scanner.finish(1, sockets: [], status: .failed, issues: [.timedOut])
    for task in actions {
      let value = await task.value
      #expect(value.result.status == .failed)
      #expect(value.result.issues == [.timedOut])
      #expect(value.result.sockets.isEmpty)
      #expect(!value.isStale)
    }
    #expect(await scanner.calls == 2)
    #expect(await inventory.activeConsumerCount == 0)
  }

  @Test func defaultFreshBarrierRequiresAdvancingGenerationAndNewSnapshotID() async {
    let first = PortScanSnapshot(result: inventoryResult(), generation: 10)
    let valid = PortScanSnapshot(result: inventoryResult(), generation: 11)
    let repeatedID = PortScanSnapshot(
      result: inventoryResult(), generation: 11, snapshotID: first.snapshotID)
    let sameGeneration = PortScanSnapshot(result: inventoryResult(), generation: 10)
    let oldGeneration = PortScanSnapshot(result: inventoryResult(), generation: 9)
    let stale = PortScanSnapshot(result: inventoryResult(), generation: 11, isStale: true)
    let wrongScope = PortScanSnapshot(
      result: inventoryResult(scope: .port(43123)), generation: 11)
    for invalid in [first, repeatedID, sameGeneration, oldGeneration, stale, wrongScope] {
      let provider = SequentialInventoryProvider([first, invalid])
      let result = await provider.freshSnapshot(scope: .allVisible)
      #expect(result.result.status == .failed)
      #expect(result.result.issues == [.queryFailed])
      #expect(result.result.sockets.isEmpty)
      #expect(await provider.calls == 2)
    }
    let provider = SequentialInventoryProvider([first, valid])
    #expect(await provider.freshSnapshot(scope: .allVisible) == valid)
    #expect(await provider.calls == 2)
  }

  @Test func freshBarrierRejectsInvalidScopeAndCancelledCallersWithoutScanning() async {
    let scanner = ImmediateInventoryScanner()
    let inventory = PortInventoryService(scanner: scanner)
    #expect(await inventory.freshSnapshot(scope: .process(0)).result.issues == [.invalidScope])
    let cancelled = Task {
      withUnsafeCurrentTask { $0?.cancel() }
      return await inventory.freshSnapshot(scope: .allVisible)
    }
    #expect(await cancelled.value.result.status == .cancelled)
    #expect(await scanner.calls == 0)
    let provider = SequentialInventoryProvider([
      PortScanSnapshot(result: inventoryResult(), generation: 1)
    ])
    #expect(await provider.freshSnapshot(scope: .port(0)).result.issues == [.invalidScope])
    let cancelledFallback = Task {
      withUnsafeCurrentTask { $0?.cancel() }
      return await provider.freshSnapshot(scope: .allVisible)
    }
    #expect(await cancelledFallback.value.result.status == .cancelled)
    #expect(await provider.calls == 0)
  }

  @Test func joinsSameScopeAndPublishesBeforeResumingWaiters() async throws {
    let scanner = GatedInventoryScanner()
    let inventory = PortInventoryService(scanner: scanner)
    let tasks = (0..<8).map { _ in Task { await inventory.snapshot() } }
    try await inventoryEventually { await inventory.activeConsumerCount == 8 }
    #expect(await scanner.calls == 1)
    await scanner.finish(0)
    var received: [PortScanSnapshot] = []
    for task in tasks {
      let value = await task.value
      received.append(value)
      #expect(await inventory.latestSnapshot() == value)
    }
    #expect(Set(received.map(\.snapshotID)).count == 1)
    #expect(Set(received.map(\.generation)) == [1])
    #expect(await inventory.activeQueryCount == 0)
  }

  @Test func dismissingOneConsumerDoesNotCancelAnExplicitAction() async throws {
    let scanner = GatedInventoryScanner()
    let inventory = PortInventoryService(scanner: scanner)
    let menu = Task { await inventory.snapshot() }
    let action = Task { await inventory.snapshot() }
    try await inventoryEventually { await inventory.activeConsumerCount == 2 }
    menu.cancel()
    #expect(await menu.value.result.status == .cancelled)
    #expect(await inventory.activeConsumerCount == 1)
    #expect(await scanner.cancellations == 0)
    await scanner.finish(0)
    #expect(await action.value.result.isReady)
    #expect(await scanner.calls == 1)
  }

  @Test func lastCancellationAndImmediateReopenWaitForTeardownThenRetry() async throws {
    let scanner = GatedInventoryScanner()
    let inventory = PortInventoryService(scanner: scanner)
    let first = Task { await inventory.snapshot() }
    try await inventoryEventually { await scanner.calls == 1 }
    first.cancel()
    #expect(await first.value.result.status == .cancelled)
    try await inventoryEventually { await scanner.cancellations == 1 }
    let reopened = Task { await inventory.snapshot() }
    try await inventoryEventually { await inventory.activeConsumerCount == 1 }
    #expect(await scanner.calls == 1)
    await scanner.finish(0)  // Deliberately late successful output from a cancelled scan.
    try await inventoryEventually { await scanner.calls == 2 }
    #expect(await inventory.latestSnapshot() == nil)
    await scanner.finish(1, sockets: [inventorySocket(port: 43124)])
    let fresh = await reopened.value
    #expect(fresh.generation == 2)
    #expect(fresh.result.sockets.map(\.port) == [43124])
    #expect(await inventory.latestSnapshot() == fresh)
  }

  @Test func scopesNeverOverwriteEachOtherEvenWhenTheyCompleteOutOfOrder() async throws {
    let scanner = GatedInventoryScanner()
    let inventory = PortInventoryService(scanner: scanner)
    let full = Task { await inventory.snapshot() }
    try await inventoryEventually { await scanner.calls == 1 }
    let process = Task { await inventory.snapshot(scope: .process(4242)) }
    try await inventoryEventually { await scanner.calls == 2 }
    await scanner.finish(1)
    let processResult = await process.value
    #expect(await inventory.latestSnapshot() == nil)
    await scanner.finish(0, sockets: [inventorySocket(), inventorySocket(port: 43124)])
    let fullResult = await full.value
    #expect(fullResult.generation < processResult.generation)
    #expect(await inventory.latestSnapshot() == fullResult)
    #expect(await inventory.latestSnapshot(scope: .process(4242)) == processResult)
    #expect(fullResult.result.sockets.count == 2)
  }

  @Test func freshFailureNeverReturnsGoodCachedRowsAsActionEvidence() async {
    let scanner = ImmediateInventoryScanner([
      inventoryResult(),
      inventoryResult(sockets: [], status: .failed, issues: [.timedOut], time: 200),
      inventoryResult(
        sockets: [inventorySocket(port: 43124)], status: .partial, issues: [.permissionDenied],
        time: 300),
    ])
    let inventory = PortInventoryService(scanner: scanner)
    let good = await inventory.snapshot()
    let failed = await inventory.snapshot()
    #expect(failed.result.status == .failed)
    #expect(failed.result.sockets.isEmpty)
    #expect(!failed.isStale)
    let display = await inventory.cachedDisplay()
    #expect(display?.isStale == true)
    #expect(display?.result.sockets == good.result.sockets)
    #expect(display?.result.observedAt == good.result.observedAt)
    #expect(display?.result.issues == [.timedOut])
    #expect(display?.result.isReady == false)
    #expect(await inventory.snapshot(refresh: false) == display)
    #expect(await scanner.calls == 2)
    let partial = await inventory.snapshot()
    #expect(await inventory.cachedDisplay() == partial)
    #expect(partial.result.sockets.map(\.port) == [43124])
    #expect(!partial.isStale)
  }

  @Test func invalidScopeAndCancelledCallerDoNotStartScans() async {
    let scanner = ImmediateInventoryScanner()
    let inventory = PortInventoryService(scanner: scanner)
    #expect(await inventory.snapshot(scope: .process(-1)).result.issues == [.invalidScope])
    let cancelled = Task {
      withUnsafeCurrentTask { $0?.cancel() }
      return await inventory.snapshot()
    }
    #expect(await cancelled.value.result.status == .cancelled)
    #expect(await scanner.calls == 0)
  }

  @Test func scannerScopeMismatchIsRejectedAndPublishedAsFailure() async {
    let scanner = ImmediateInventoryScanner([inventoryResult(scope: .port(43123))])
    let inventory = PortInventoryService(scanner: scanner)
    let result = await inventory.snapshot()
    #expect(result.result.scope == .allVisible)
    #expect(result.result.status == .failed)
    #expect(result.result.sockets.isEmpty)
    #expect(result.result.issues == [.invalidScope])
    #expect(await inventory.latestSnapshot() == result)
  }

  @Test func cacheIsBoundedAndLocalQueriesDoNotEvictFullInventory() async {
    let scanner = ImmediateInventoryScanner()
    let inventory = PortInventoryService(scanner: scanner, maximumCachedScopes: 2)
    let full = await inventory.snapshot()
    for port: UInt16 in 43000..<43040 { _ = await inventory.snapshot(scope: .port(port)) }
    #expect(await inventory.cachedScopeCount == 2)
    #expect(await inventory.latestSnapshot() == full)
    #expect(await inventory.latestSnapshot(scope: .port(43000)) == nil)
    #expect(await inventory.latestSnapshot(scope: .port(43039))?.result.isReady == true)
  }

  @Test func boundsConcurrentScopesAndWaitersWithoutLaunchingExtras() async throws {
    let scanner = GatedInventoryScanner()
    let inventory = PortInventoryService(scanner: scanner, maximumConcurrentScopes: 1)
    let first = Task { await inventory.snapshot() }
    try await inventoryEventually { await scanner.calls == 1 }
    let rejected = await inventory.snapshot(scope: .port(43123))
    #expect(rejected.result.status == .failed)
    #expect(await scanner.calls == 1)
    let joined = (0..<127).map { _ in Task { await inventory.snapshot() } }
    try await inventoryEventually { await inventory.activeConsumerCount == 128 }
    let overflow = await inventory.snapshot()
    #expect(overflow.result.status == .failed)
    await scanner.finish(0)
    #expect(await first.value.result.isReady)
    for task in joined { #expect(await task.value.result.isReady) }
    #expect(await scanner.calls == 1)
    #expect(await inventory.activeConsumerCount == 0)
  }
}
